# ============================================================================
# database/main.py — FASTAPI BACKEND + MACHINE LEARNING RANDOM FOREST ENGINE
# ============================================================================
# Path File : database/main.py
# Peran     : Menjembatani SQL Server (SistemAkademik) dengan Frontend Web
#             (database/siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html).
#
# [RINGKASAN OBJEK SQL YANG DIPAKAI DI FILE INI]
#   (Nama objek dikonfigurasi melalui database/.env -> get_db_objects_config())
#   1. Stored Procedure : dbo.sp_EkstrakDatasetML_BySemester
#      - Definisi SQL   : database/dummy/11_Create_Stored_Procedure.sql
#      - Pemakaian      : build_ml_pipeline() (dipanggil 2x: @HanyaDataTraining=1 & 0)
#      - Catatan        : SP ini di dalamnya membaca View dbo.vw_DatasetML_PrediksiKelulusan
#                         (database/dummy/08_Create_View.sql) + menghitung TrenPerubahanIPS (LAG()).
#   2. View 1           : dbo.vw_TranskripNilaiMahasiswa
#      - Definisi SQL   : database/dummy/08_Create_View.sql
#      - Pemakaian      : build_ml_pipeline() -> mengambil NamaMahasiswa & AVG(NilaiAkhir)
#                         per (NIM, SemesterKe) untuk fitur ML F11_RataRataNilaiAkhir.
#   3. View 2           : dbo.vw_DashboardEarlyWarningDO
#      - Definisi SQL   : database/dummy/08_Create_View.sql
#      - Pemakaian      : build_ml_pipeline() -> mengambil NamaDosenWali & fallback NamaMahasiswa.
#   4. View 3           : dbo.vw_DatasetML_PrediksiKelulusan
#      - Definisi SQL   : database/dummy/08_Create_View.sql
#      - Pemakaian      : Diakses lewat SP dbo.sp_EkstrakDatasetML_BySemester &
#                         dilaporkan pada metadata /api/health dan mlAnalytics.sourceView.
#   * Catatan Trigger & Function: Trigger (10_Create_Trigger.sql) dan Scalar Function
#     (09_Create_Function.sql) berjalan di sisi SQL Server saat transaksi KRS/Penilaian/
#     EvaluasiSemester, sehingga data yang dibaca oleh View & SP di sini sudah valid.
#
# [RINGKASAN MACHINE LEARNING DI FILE INI]
#   - Algoritma : RandomForestClassifier (scikit-learn, n_estimators=200, random_state=42)
#   - Target    : 3 Kelas ('Lulus Tepat Waktu', 'Lulus Terlambat', 'DO')
#   - Fitur     : 17 fitur akademik & demografis (lihat FEATURE_NAMES & featurize_row())
#   - Evaluasi  : Stratified 80/20 split -> Accuracy, DO Recall, Confusion Matrix 3x3,
#                 dan Top 8 Feature Importance (dikirim lewat GET /api/students -> Tab Analitik ML).
#   - Inferensi :
#       * GET  /api/students -> prediksi seluruh mahasiswa (semester terakhir) -> KPI, Tabel, Summary Report
#       * POST /api/simulate -> prediksi live What-If Analysis -> Tab Simulator Prediksi di HTML
# ============================================================================
from contextlib import asynccontextmanager
import os
from pathlib import Path
import re
from typing import Any, Dict, List, Tuple
from dotenv import load_dotenv
from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
import numpy as np
import pyodbc
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import accuracy_score, confusion_matrix, recall_score
from sklearn.model_selection import train_test_split

load_dotenv(Path(__file__).resolve().parent / ".env")


@asynccontextmanager
async def lifespan(_app: FastAPI):
    try:
        ensure_pipeline(force_refresh=False)
    except Exception as exc:
        print(f"[Startup] Peringatan warmup pipeline ML: {exc}")
    yield


app = FastAPI(
    title="SIAKAD Predictor SQL View & Random Forest Engine", lifespan=lifespan
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# ============================================================================
# [MACHINE LEARNING - ENCODING & DAFTAR 17 FITUR INPUT]
# Sumber nilai mentah fitur:
#   - F1, F3..F10, F12..F18 : dari SP dbo.sp_EkstrakDatasetML_BySemester
#     (database/dummy/11_Create_Stored_Procedure.sql -> View dbo.vw_DatasetML_PrediksiKelulusan)
#   - F11_RataRataNilaiAkhir: dari agregasi AVG(NilaiAkhir) View dbo.vw_TranskripNilaiMahasiswa
#     (database/dummy/08_Create_View.sql), fallback IPK * 22.5 jika belum ada nilai.
#   - Catatan: F2 (Angkatan) sengaja tidak dimasukkan ke model agar tidak terjadi
#     kebocoran temporal (temporal leakage) terhadap angkatan baru yang belum lulus.
# ============================================================================
PRODI_MAP = {"TI": 0, "IF": 0, "SI": 1, "MN": 2}
JK_MAP = {"L": 0, "P": 1}
JALUR_MAP = {"Reguler": 0, "Mandiri": 1, "Prestasi": 2, "Beasiswa": 3, "Transfer": 4}
CLASSES = ["Lulus Tepat Waktu", "Lulus Terlambat", "DO"]

FEATURE_NAMES = [
    "F1_KodeProgramStudi",
    "F3_JenisKelamin",
    "F4_UsiaSaatMasuk",
    "F5_JalurMasuk",
    "F6_NilaiSeleksiMasuk",
    "F7_IPS",
    "F8_IPK",
    "F9_SKSKumulatif",
    "F10_JumlahMKTidakLulus",
    "F11_RataRataNilaiAkhir",
    "F12_SKSSemester",
    "F13_JumlahMKMengulang",
    "F14_RataRataKehadiran",
    "F15_TotalSemesterCuti",
    "F16_SemesterKe",
    "F17_RasioSKSKurikulum",
    "F18_TrenPerubahanIPS",
]

_ML_CACHE: Dict[str, Any] = {}


class SimulationInput(BaseModel):
    prodi: str = "TI"
    jalur: str = "Reguler"
    angkatan: int = 2023
    ipk: float = 3.15
    ips: float = 3.20
    hadir: float = 88.0
    rataNilai: float = 79.0
    sks: int = 80
    sem: int = 4
    mkGagal: int = 0
    mkUlang: int = 0
    cuti: int = 0
    seleksi: float = 80.0


def validate_sql_identifier(identifier: str) -> str:
    cleaned = identifier.strip()
    if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)?", cleaned):
        raise ValueError(f"Nama view SQL di .env tidak valid: {identifier}")
    return cleaned


# [KONFIGURASI OBJEK SQL DARI .env]
# Membaca nama View & Stored Procedure dari database/.env (tanpa hardcode di query)
# agar aman dan tervalidasi dari SQL injection via validate_sql_identifier().
def get_db_objects_config() -> Tuple[str, str, str, str]:
    view_dataset = os.getenv("DB_VIEW_DATASET", "").strip()
    view_transkrip = os.getenv("DB_VIEW_TRANSKRIP", "").strip()
    view_early_warning = os.getenv("DB_VIEW_EARLY_WARNING", "").strip()
    sp_ekstrak_ml = os.getenv("DB_SP_EKSTRAK_ML", "").strip()
    if (
        not view_dataset
        or not view_transkrip
        or not view_early_warning
        or not sp_ekstrak_ml
    ):
        raise ValueError(
            "Konfigurasi DB_VIEW_DATASET, DB_VIEW_TRANSKRIP, DB_VIEW_EARLY_WARNING, dan DB_SP_EKSTRAK_ML wajib diisi di file .env"
        )
    return (
        validate_sql_identifier(view_dataset),
        validate_sql_identifier(view_transkrip),
        validate_sql_identifier(view_early_warning),
        validate_sql_identifier(sp_ekstrak_ml),
    )


def get_connection() -> pyodbc.Connection:
    driver = os.getenv("DB_DRIVER", "ODBC Driver 17 for SQL Server")
    server = os.getenv("DB_SERVER", "localhost\\SQLEXPRESS")
    database = os.getenv("DB_DATABASE", "SistemAkademik")
    trusted = os.getenv("DB_TRUSTED_CONNECTION", "yes").lower()
    username = os.getenv("DB_USERNAME", "")
    password = os.getenv("DB_PASSWORD", "")

    if trusted in ("yes", "true", "1"):
        conn_str = (
            f"DRIVER={{{driver}}};"
            f"SERVER={server};"
            f"DATABASE={database};"
            f"Trusted_Connection=yes;"
            f"TrustServerCertificate=yes;"
        )
    else:
        conn_str = (
            f"DRIVER={{{driver}}};"
            f"SERVER={server};"
            f"DATABASE={database};"
            f"UID={username};"
            f"PWD={password};"
            f"TrustServerCertificate=yes;"
        )
    return pyodbc.connect(conn_str, timeout=5)


# ============================================================================
# [MACHINE LEARNING - FEATURE VECTOR BUILDER]
# Mengonversi 1 baris data mahasiswa (baik dari SQL SP maupun input Simulator
# POST /api/simulate) menjadi vektor numerik 17 dimensi yang cocok dengan FEATURE_NAMES.
# ============================================================================
def featurize_row(r: Dict[str, Any]) -> List[float]:
    sks_kum = float(r.get("SKSKumulatif") or 0.0)
    rasio_raw = r.get("RasioSKSKurikulum")
    rasio_sks = float(rasio_raw) if rasio_raw is not None else (sks_kum / 144.0)
    return [
        float(PRODI_MAP.get(str(r.get("KodeProgramStudi") or "TI"), 0)),
        float(JK_MAP.get(str(r.get("JenisKelamin") or "L"), 0)),
        float(r.get("UsiaSaatMasuk") or 18.0),
        float(JALUR_MAP.get(str(r.get("JalurMasuk") or "Reguler"), 0)),
        float(r.get("NilaiSeleksiMasuk") or 75.0),
        float(r.get("IPS") or 0.0),
        float(r.get("IPK") or 0.0),
        sks_kum,
        float(r.get("JumlahMKTidakLulus") or 0.0),
        float(r.get("RataRataNilaiAkhir") or 0.0),
        float(r.get("SKSSemester") or 18.0),
        float(r.get("JumlahMKMengulang") or 0.0),
        float(r.get("RataRataKehadiran") or 80.0),
        float(r.get("TotalSemesterCuti") or 0.0),
        float(r.get("SemesterKe") or 4.0),
        rasio_sks,
        float(r.get("TrenPerubahanIPS") or 0.0),
    ]


# ============================================================================
# [MACHINE LEARNING - PERHITUNGAN PROBABILITAS & PENENTUAN STATUS PREDIKSI]
# Fungsi ini menjadi sumber langsung angka probabilitas (probTepat, probTelat, probDO)
# dan status prediksi pada:
#   1. Personalized Summary Report & KPI Cards (via GET /api/students -> HTML initDashboard())
#   2. Simulator Prediksi What-If live (via POST /api/simulate -> HTML runSimulation())
# Cara hitung:
#   - clf.predict_proba(X_vec) menghasilkan proporsi suara dari 200 pohon keputusan.
#   - probTepat & probTelat dibulatkan ke persen 1 desimal; probDO = max(0, 100 - probTepat - probTelat).
#   - status dipilih dari kelas dengan persentase probabilitas tertinggi.
# ============================================================================
def format_proba(
    clf: RandomForestClassifier, X_vec: np.ndarray
) -> List[Dict[str, Any]]:
    proba_matrix = clf.predict_proba(X_vec)  ## Buat laporan prediksi
    class_idx = {cls_name: i for i, cls_name in enumerate(clf.classes_)}
    results = []
    for probs in proba_matrix:
        p_tepat = round(float(probs[class_idx["Lulus Tepat Waktu"]]) * 100, 1)
        p_telat = round(float(probs[class_idx["Lulus Terlambat"]]) * 100, 1)
        p_do = round(max(0.0, 100.0 - p_tepat - p_telat), 1)

        status = "Lulus Terlambat"
        if p_tepat >= p_telat and p_tepat >= p_do:
            status = "Lulus Tepat Waktu"
        elif p_do >= p_tepat and p_do >= p_telat:
            status = "DO"

        results.append(
            {
                "status": status,
                "probTepat": p_tepat,
                "probTelat": p_telat,
                "probDO": p_do,
            }
        )
    return results


# ============================================================================
# [PIPELINE UTAMA: EKSTRAKSI SQL (SP + 3 VIEW) + TRAINING & EVALUASI RANDOM FOREST]
# Dipanggil saat startup (lifespan -> ensure_pipeline) dan saat GET /api/students?refresh=true.
# Hasilnya di-cache di memori (_ML_CACHE) untuk melayani /api/students dan /api/simulate.
# ============================================================================
def build_ml_pipeline() -> Dict[str, Any]:
    view_dataset, view_transkrip, view_early_warning, sp_ekstrak_ml = (
        get_db_objects_config()
    )
    batas_semester = 14

    with get_connection() as conn:
        cur = conn.cursor()
        cur.execute("SELECT DB_NAME()")
        db_name = cur.fetchone()[0]

        # 1A. [PEMANGGILAN STORED PROCEDURE] dbo.sp_EkstrakDatasetML_BySemester (@HanyaDataTraining = 1)
        #     - Definisi SP : database/dummy/11_Create_Stored_Procedure.sql
        #     - View sumber : dbo.vw_DatasetML_PrediksiKelulusan (database/dummy/08_Create_View.sql)
        #     - Menghasilkan data historis berlabel (TargetKelulusan IS NOT NULL) + fitur TrenPerubahanIPS (LAG()).
        cur.execute(
            f"EXEC {sp_ekstrak_ml} @BatasSemesterKe = ?, @HanyaDataTraining = 1",
            (batas_semester,),
        )
        train_cols = [c[0] for c in cur.description]
        labeled_rows = [dict(zip(train_cols, row)) for row in cur.fetchall()]

        # 1B. [PEMANGGILAN STORED PROCEDURE] dbo.sp_EkstrakDatasetML_BySemester (@HanyaDataTraining = 0)
        #     - Definisi SP : database/dummy/11_Create_Stored_Procedure.sql
        #     - Menghasilkan data mahasiswa aktif/cuti (TargetKelulusan IS NULL) untuk diprediksi.
        cur.execute(
            f"EXEC {sp_ekstrak_ml} @BatasSemesterKe = ?, @HanyaDataTraining = 0",
            (batas_semester,),
        )
        active_cols = [c[0] for c in cur.description]
        active_rows = [dict(zip(active_cols, row)) for row in cur.fetchall()]

        all_rows = labeled_rows + active_rows

        # 2. [PEMANGGILAN VIEW] dbo.vw_TranskripNilaiMahasiswa (database/dummy/08_Create_View.sql)
        #    Mengambil NamaMahasiswa & menghitung AVG(NilaiAkhir) per (NIM, SemesterKe)
        #    untuk mengisi fitur F11_RataRataNilaiAkhir dan data tampilan Summary Report.
        cur.execute(f"""
            SELECT
                NIM,
                SemesterKe,
                MAX(NamaMahasiswa) AS NamaMahasiswa,
                AVG(CAST(NilaiAkhir AS FLOAT)) AS RataRataNilaiAkhir
            FROM {view_transkrip}
            GROUP BY NIM, SemesterKe
            """)
        nama_by_nim: Dict[str, str] = {}
        nilai_by_sem: Dict[Tuple[str, int], float] = {}
        for nim_val, sem_val, nama_val, rata_nilai in cur.fetchall():
            nim_s = str(nim_val)
            if nama_val:
                nama_by_nim[nim_s] = str(nama_val)
            if sem_val is not None and rata_nilai is not None:
                nilai_by_sem[(nim_s, int(sem_val))] = float(rata_nilai)

        # 3. [PEMANGGILAN VIEW] dbo.vw_DashboardEarlyWarningDO (database/dummy/08_Create_View.sql)
        #    Mengambil NamaDosenWali (& fallback NamaMahasiswa) untuk ditampilkan di
        #    Personalized Summary Report pada frontend HTML.
        cur.execute(
            f"SELECT DISTINCT NIM, NamaMahasiswa, NamaDosenWali FROM {view_early_warning}"
        )
        dosen_by_nim: Dict[str, str] = {}
        for nim_val, nama_val, dosen_val in cur.fetchall():
            nim_s = str(nim_val)
            if nama_val and nim_s not in nama_by_nim:
                nama_by_nim[nim_s] = str(nama_val)
            if dosen_val:
                dosen_by_nim[nim_s] = str(dosen_val)

    for r in all_rows:
        nim_str = str(r["NIM"])
        sem_ke = int(r["SemesterKe"] or 1)
        ipk_val = float(r["IPK"] or 0.0)
        r["NamaMahasiswa"] = nama_by_nim.get(nim_str, f"Mahasiswa {nim_str}")
        r["DosenWali"] = dosen_by_nim.get(nim_str, "Dosen Wali Akademik")
        r["RataRataNilaiAkhir"] = nilai_by_sem.get((nim_str, sem_ke), ipk_val * 22.5)

    # ========================================================================
    # [MACHINE LEARNING - TRAINING, EVALUASI & FEATURE IMPORTANCE]
    # 1. eval_clf : dilatih pada 80% data berlabel (stratified split), diuji pada
    #               20% data test -> menghasilkan Test Accuracy (acc), Confusion
    #               Matrix 3x3 (cm), dan DO Recall (do_recall) untuk Tab Analitik ML
    #               di frontend HTML (renderAnalyticsCharts()).
    # 2. full_clf : dilatih ulang pada 100% data berlabel (X_labeled, y_labeled)
    #               -> dipakai untuk:
    #               a) Top 8 Feature Importance (feature_importances_ -> Tab Analitik ML)
    #               b) Inferensi seluruh mahasiswa (/api/students -> KPI & Summary Report)
    #               c) Inferensi live Simulator What-If (/api/simulate)
    # ========================================================================
    X_labeled = np.array([featurize_row(r) for r in labeled_rows], dtype=float)
    y_labeled = np.array([str(r["TargetKelulusan"]) for r in labeled_rows])

    n_estimators = 200
    X_train, X_test, y_train, y_test = train_test_split(
        X_labeled, y_labeled, test_size=0.2, random_state=42, stratify=y_labeled
    )
    eval_clf = RandomForestClassifier(n_estimators=n_estimators, random_state=42)
    eval_clf.fit(X_train, y_train)
    y_pred = eval_clf.predict(X_test)

    acc = round(float(accuracy_score(y_test, y_pred)) * 100, 2)
    cm = confusion_matrix(y_test, y_pred, labels=CLASSES).tolist()
    recalls = recall_score(y_test, y_pred, labels=CLASSES, average=None)
    do_recall = round(float(recalls[2]) * 100, 2)

    full_clf = RandomForestClassifier(n_estimators=n_estimators, random_state=42)
    full_clf.fit(X_labeled, y_labeled)

    importances = full_clf.feature_importances_
    top_indices = np.argsort(importances)[::-1][:8]
    top_features = [
        {"name": FEATURE_NAMES[i], "weight": round(float(importances[i]) * 100, 1)}
        for i in top_indices
    ]

    # Ambil evaluasi semester terbaru per mahasiswa dari View SQL
    latest_by_nim: Dict[str, Dict[str, Any]] = {}
    for r in all_rows:
        nim_str = str(r["NIM"])
        prev = latest_by_nim.get(nim_str)
        if prev is None or int(r["SemesterKe"] or 0) > int(prev["SemesterKe"] or 0):
            latest_by_nim[nim_str] = r

    latest_rows = list(latest_by_nim.values())
    # Mahasiswa aktif/cuti (TargetKelulusan NULL di View) ditaruh paling atas
    latest_rows.sort(
        key=lambda r: (
            0 if r.get("TargetKelulusan") is None else 1,
            -int(r["Angkatan"] or 0),
            str(r["NIM"]),
        )
    )

    X_latest = np.array([featurize_row(r) for r in latest_rows], dtype=float)
    preds = format_proba(full_clf, X_latest)

    students = []
    for r, ml_pred in zip(latest_rows, preds):
        students.append(
            {
                "nim": str(r["NIM"]),
                "nama": str(r["NamaMahasiswa"]),
                "prodi": str(r["KodeProgramStudi"]),
                "angkatan": int(r["Angkatan"] or 2022),
                "jalur": str(r["JalurMasuk"] or "Reguler"),
                "dosenWali": str(r["DosenWali"]),
                "sem": int(r["SemesterKe"] or 1),
                "ipk": round(float(r["IPK"] or 0.0), 2),
                "ips": round(float(r["IPS"] or 0.0), 2),
                "sks": int(r["SKSKumulatif"] or 0),
                "hadir": round(float(r["RataRataKehadiran"] or 0.0), 1),
                "rataNilai": round(float(r["RataRataNilaiAkhir"] or 0.0), 1),
                "mkGagal": int(r["JumlahMKTidakLulus"] or 0),
                "mkUlang": int(r["JumlahMKMengulang"] or 0),
                "cuti": int(r["TotalSemesterCuti"] or 0),
                "seleksi": round(float(r["NilaiSeleksiMasuk"] or 75.0), 1),
                "targetAktual": r.get("TargetKelulusan"),
                "mlPred": ml_pred,
            }
        )

    ml_analytics = {
        "database": db_name,
        "sourceView": view_dataset,
        "sourceStoredProcedure": sp_ekstrak_ml,
        "nEstimators": n_estimators,
        "totalSemesterRows": len(all_rows),
        "labeledRows": len(labeled_rows),
        "trainSize": int(len(X_train)),
        "testSize": int(len(X_test)),
        "accuracy": acc,
        "doRecall": do_recall,
        "classes": CLASSES,
        "confusionMatrix": cm,
        "featureImportance": top_features,
    }

    return {
        "clf": full_clf,
        "students": students,
        "mlAnalytics": ml_analytics,
    }


def ensure_pipeline(force_refresh: bool = False) -> Dict[str, Any]:
    if force_refresh or "clf" not in _ML_CACHE:
        _ML_CACHE.clear()
        _ML_CACHE.update(build_ml_pipeline())
    return _ML_CACHE


@app.get("/api/health")
def health_check():
    try:
        view_dataset, view_transkrip, view_early_warning, sp_ekstrak_ml = (
            get_db_objects_config()
        )
        with get_connection() as conn:
            cur = conn.cursor()
            cur.execute("SELECT DB_NAME()")
            db_name = cur.fetchone()[0]
        return {
            "status": "connected",
            "database": db_name,
            "views": {
                "dataset": view_dataset,
                "transkrip": view_transkrip,
                "earlyWarning": view_early_warning,
            },
            "storedProcedures": {
                "ekstrakML": sp_ekstrak_ml,
            },
        }
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Koneksi SQL Server gagal: {exc}")


# ============================================================================
# [ENDPOINT SUMMARY REPORT, KPI & ANALITIK ML]
# Dikonsumsi oleh: database/siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html
#                  -> fungsi initDashboard() via fetch("http://127.0.0.1:8000/api/students")
# Mengembalikan:
#   - data[]      : profil semester terakhir tiap mahasiswa + mlPred (probTepat, probTelat, probDO, status)
#                   untuk mengisi 4 KPI Cards, Tabel Evaluasi, dan Personalized Summary Report.
#   - mlAnalytics : akurasi, DO recall, confusion matrix 3x3, dan top 8 feature importance
#                   untuk Header Telemetry & Tab 3 (Analitik ML).
# ============================================================================
@app.get("/api/students")
def get_students(
    refresh: bool = Query(
        False, description="Latih ulang model & muat ulang dari View SQL"
    )
):
    try:
        state = ensure_pipeline(force_refresh=refresh)
        return {
            "count": len(state["students"]),
            "data": state["students"],
            "mlAnalytics": state["mlAnalytics"],
        }
    except Exception as exc:
        raise HTTPException(
            status_code=500,
            detail=f"Gagal mengambil data dari View SQL & melatih ML: {exc}",
        )


# ============================================================================
# [ENDPOINT SIMULATOR PREDIKSI (WHAT-IF ANALYSIS) — LIVE RANDOM FOREST INFERENCE]
# Dikonsumsi oleh: database/siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html
#                  -> fungsi runSimulation() via POST http://127.0.0.1:8000/api/simulate (debounce 120ms)
# Cara perhitungan simulasi di backend:
#   1. Menerima parameter slider frontend (SimulationInput: prodi, jalur, angkatan,
#      ipk, ips, hadir, rataNilai, sks, sem, mkGagal, mkUlang, cuti, seleksi).
#   2. Menghitung fitur turunan yang tidak punya slider terpisah di UI:
#        - RasioSKSKurikulum = payload.sks / 144.0
#        - SKSSemester       = min(24, max(12, round(payload.sks / max(1, payload.sem))))
#        - TrenPerubahanIPS  = round(payload.ips - payload.ipk, 2)
#        - Default demografis: JenisKelamin="L", UsiaSaatMasuk=18, seleksi=80.0, mkUlang=0
#   3. Mengonversi ke vektor 17 fitur via featurize_row() lalu menjalankan
#      format_proba(state["clf"], X_sim)[0] (Random Forest 200 trees terlatih dari SQL Server).
#   4. Respons JSON {status, probTepat, probTelat, probDO} menggantikan preview heuristik
#      lokal JS, sedangkan estimasi timeline & rekomendasi dihitung ulang di JS frontend.
# ============================================================================
@app.post("/api/simulate")
def simulate_student(payload: SimulationInput):
    try:
        state = ensure_pipeline(force_refresh=False)
        avg_sks_sem = max(12, round(payload.sks / max(1, payload.sem)))
        synthetic_row = {
            "KodeProgramStudi": payload.prodi,
            "JenisKelamin": "L",
            "UsiaSaatMasuk": 18,
            "JalurMasuk": payload.jalur,
            "NilaiSeleksiMasuk": payload.seleksi,
            "IPS": payload.ips,
            "IPK": payload.ipk,
            "SKSKumulatif": payload.sks,
            "RasioSKSKurikulum": payload.sks / 144.0,
            "JumlahMKTidakLulus": payload.mkGagal,
            "RataRataNilaiAkhir": payload.rataNilai,
            "SKSSemester": min(24, avg_sks_sem),
            "JumlahMKMengulang": payload.mkUlang,
            "RataRataKehadiran": payload.hadir,
            "TotalSemesterCuti": payload.cuti,
            "SemesterKe": payload.sem,
            "TrenPerubahanIPS": round(payload.ips - payload.ipk, 2),
        }
        X_sim = np.array([featurize_row(synthetic_row)], dtype=float)
        pred = format_proba(state["clf"], X_sim)[0]
        return pred
    except Exception as exc:
        raise HTTPException(
            status_code=500, detail=f"Gagal menjalankan simulasi ML: {exc}"
        )
