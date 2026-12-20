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
#   * Tambahan (v2.5)   : 6 Stored Procedure operasional kini dapat dieksekusi langsung
#                         dari Frontend HTML via endpoint /api/sp/* dan /api/sp/options.
# ============================================================================
from contextlib import asynccontextmanager
from decimal import Decimal
from datetime import date, datetime
import os
from pathlib import Path
import re
from typing import Any, Dict, List, Optional, Tuple
from dotenv import load_dotenv
from fastapi import Depends, FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from pydantic import BaseModel
import numpy as np
import pyodbc
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import accuracy_score, confusion_matrix, recall_score
from sklearn.model_selection import train_test_split
from auth import require_roles
from auth_routes import router as auth_router
from portal_routes import router as portal_router

BASE_DIR = Path(__file__).resolve().parent
load_dotenv(BASE_DIR / ".env")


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
app.include_router(auth_router)
app.include_router(portal_router)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/", include_in_schema=False)
@app.get("/login", include_in_schema=False)
@app.get("/portal", include_in_schema=False)
def serve_portal():
    portal_file = BASE_DIR / "siakad_portal_fixed.html"
    if not portal_file.is_file():
        raise HTTPException(status_code=404, detail="Halaman portal tidak ditemukan.")
    return FileResponse(portal_file)


@app.get("/dashboard-admin", include_in_schema=False)
@app.get(
    "/siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html",
    include_in_schema=False,
)
def serve_admin_dashboard():
    dashboard_file = (
        BASE_DIR
        / "siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html"
    )
    if not dashboard_file.is_file():
        raise HTTPException(
            status_code=404, detail="Halaman dashboard admin tidak ditemukan."
        )
    return FileResponse(dashboard_file)


@app.get("/dashboard-mahasiswa", include_in_schema=False)
@app.get("/siakad_mahasiswa_dashboard.html", include_in_schema=False)
def serve_mahasiswa_dashboard():
    mahasiswa_file = BASE_DIR / "siakad_mahasiswa_dashboard.html"
    if not mahasiswa_file.is_file():
        raise HTTPException(
            status_code=404, detail="Halaman dashboard mahasiswa tidak ditemukan."
        )
    return FileResponse(mahasiswa_file)


@app.get("/dashboard-dosen", include_in_schema=False)
@app.get("/siakad_dosen_dashboard.html", include_in_schema=False)
def serve_dosen_dashboard():
    dosen_file = BASE_DIR / "siakad_dosen_dashboard.html"
    if not dosen_file.is_file():
        raise HTTPException(
            status_code=404, detail="Halaman dashboard dosen tidak ditemukan."
        )
    return FileResponse(dosen_file)

# ============================================================================
# [MACHINE LEARNING - ENCODING & DAFTAR 17 FITUR INPUT]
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
        raise ValueError(f"Nama view/SP SQL di .env tidak valid: {identifier}")
    return cleaned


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


def get_sp_objects_config() -> Dict[str, str]:
    return {
        "ajukan_krs": validate_sql_identifier(
            os.getenv("DB_SP_AJUKAN_KRS", "dbo.sp_AjukanDetailKRS")
        ),
        "hitung_nilai": validate_sql_identifier(
            os.getenv("DB_SP_HITUNG_NILAI", "dbo.sp_HitungNilaiAkhirKelas")
        ),
        "evaluasi_semester": validate_sql_identifier(
            os.getenv("DB_SP_EVALUASI_SEMESTER", "dbo.sp_ProsesEvaluasiSemester")
        ),
        "ubah_status": validate_sql_identifier(
            os.getenv("DB_SP_UBAH_STATUS", "dbo.sp_UbahStatusAkademikMahasiswa")
        ),
        "ekstrak_ml": validate_sql_identifier(
            os.getenv("DB_SP_EKSTRAK_ML", "dbo.sp_EkstrakDatasetML_BySemester")
        ),
        "siklus_akhir": validate_sql_identifier(
            os.getenv("DB_SP_SIKLUS_AKHIR", "dbo.sp_JalankanSiklusAkhirSemester")
        ),
        "simpan_nilai": validate_sql_identifier(
            os.getenv("DB_SP_SIMPAN_NILAI", "dbo.sp_SimpanNilaiKomponenMahasiswa")
        ),
    }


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
    return pyodbc.connect(conn_str, timeout=10)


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


def format_proba(
    clf: RandomForestClassifier, X_vec: np.ndarray
) -> List[Dict[str, Any]]:
    proba_matrix = clf.predict_proba(X_vec)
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


def build_ml_pipeline() -> Dict[str, Any]:
    view_dataset, view_transkrip, view_early_warning, sp_ekstrak_ml = (
        get_db_objects_config()
    )
    batas_semester = 14

    with get_connection() as conn:
        cur = conn.cursor()
        cur.execute("SELECT DB_NAME()")
        db_name = cur.fetchone()[0]

        cur.execute(
            f"EXEC {sp_ekstrak_ml} @BatasSemesterKe = ?, @HanyaDataTraining = 1",
            (batas_semester,),
        )
        train_cols = [c[0] for c in cur.description]
        labeled_rows = [dict(zip(train_cols, row)) for row in cur.fetchall()]

        cur.execute(
            f"EXEC {sp_ekstrak_ml} @BatasSemesterKe = ?, @HanyaDataTraining = 0",
            (batas_semester,),
        )
        active_cols = [c[0] for c in cur.description]
        active_rows = [dict(zip(active_cols, row)) for row in cur.fetchall()]

        all_rows = labeled_rows + active_rows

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

    latest_by_nim: Dict[str, Dict[str, Any]] = {}
    for r in all_rows:
        nim_str = str(r["NIM"])
        prev = latest_by_nim.get(nim_str)
        if prev is None or int(r["SemesterKe"] or 0) > int(prev["SemesterKe"] or 0):
            latest_by_nim[nim_str] = r

    latest_rows = list(latest_by_nim.values())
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
            "storedProcedures": get_sp_objects_config(),
        }
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Koneksi SQL Server gagal: {exc}")


@app.get("/api/students")
def get_students(
    refresh: bool = Query(
        False, description="Latih ulang model & muat ulang dari View SQL"
    ),
    user=Depends(require_roles("admin")),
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


@app.post("/api/simulate")
def simulate_student(
    payload: SimulationInput, user=Depends(require_roles("admin"))
):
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


# ============================================================================
# [TAMBAHAN] ENDPOINT OPERASIONAL UNTUK SELURUH 6 STORED PROCEDURE SQL SERVER
#   - GET  /api/sp/options
#   - POST /api/sp/ajukan-detail-krs
#   - POST /api/sp/hitung-nilai-akhir-kelas
#   - POST /api/sp/proses-evaluasi-semester
#   - POST /api/sp/ubah-status-akademik
#   - POST /api/sp/ekstrak-dataset-ml
#   - POST /api/sp/jalankan-siklus-akhir-semester
# ============================================================================
def _serialize_value(val: Any) -> Any:
    if isinstance(val, Decimal):
        return float(val)
    if isinstance(val, (datetime, date)):
        return val.isoformat()
    return val


def _extract_sql_error(exc: Exception) -> str:
    msg = str(exc)
    match = re.search(r"\[SQL Server\](.+?)(?:\(\d+\)|$)", msg)
    if match:
        return match.group(1).strip()
    return msg


def _invalidate_ml_cache() -> None:
    _ML_CACHE.clear()


class AjukanDetailKRSInput(BaseModel):
    IDKRS: int
    IDKelas: int


class HitungNilaiAkhirInput(BaseModel):
    IDKelas: int


class ProsesEvaluasiInput(BaseModel):
    IDTahunAkademik: int


class UbahStatusAkademikInput(BaseModel):
    NIM: str
    IDTahunAkademik: int
    StatusBaru: str
    Keterangan: Optional[str] = None


class EkstrakDatasetMLInput(BaseModel):
    BatasSemesterKe: int = 4
    HanyaDataTraining: bool = True


class SiklusAkhirSemesterInput(BaseModel):
    IDTahunAkademik: int
    BatasSemesterML: int = 4


@app.get("/api/sp/options")
def get_sp_options(user=Depends(require_roles("admin"))):
    try:
        with get_connection() as conn:
            cur = conn.cursor()

            cur.execute("""
                SELECT TOP 200
                    k.IDKRS, k.NIM, m.NamaMahasiswa, k.SemesterKe, k.StatusKRS,
                    ta.TahunAjaran, ta.Semester
                FROM dbo.KRS k
                INNER JOIN dbo.Mahasiswa m ON k.NIM = m.NIM
                INNER JOIN dbo.TahunAkademik ta ON k.IDTahunAkademik = ta.IDTahunAkademik
                ORDER BY k.IDKRS DESC
            """)
            krs_list = [
                {
                    "IDKRS": int(r[0]),
                    "NIM": str(r[1]),
                    "NamaMahasiswa": str(r[2]),
                    "SemesterKe": int(r[3]),
                    "StatusKRS": str(r[4]),
                    "Label": f"#{r[0]} — {r[1]} ({r[2]}) | Sem {r[3]} ({r[5]} {r[6]}) [{r[4]}]",
                }
                for r in cur.fetchall()
            ]

            cur.execute("""
                SELECT TOP 200
                    kk.IDKelas, kk.KodeMK, mk.NamaMK, kk.NamaKelas, mk.SKS,
                    ta.TahunAjaran, ta.Semester
                FROM dbo.KelasKuliah kk
                INNER JOIN dbo.MataKuliah mk ON kk.KodeMK = mk.KodeMK
                INNER JOIN dbo.TahunAkademik ta ON kk.IDTahunAkademik = ta.IDTahunAkademik
                ORDER BY kk.IDKelas DESC
            """)
            kelas_list = [
                {
                    "IDKelas": int(r[0]),
                    "KodeMK": str(r[1]),
                    "NamaMK": str(r[2]),
                    "NamaKelas": str(r[3]),
                    "SKS": int(r[4]),
                    "Label": f"#{r[0]} — {r[1]} {r[2]} ({r[3]}, {r[4]} SKS) | {r[5]} {r[6]}",
                }
                for r in cur.fetchall()
            ]

            cur.execute("""
                SELECT IDTahunAkademik, TahunAjaran, Semester, NomorUrut, IsAktif
                FROM dbo.TahunAkademik
                ORDER BY NomorUrut DESC
            """)
            ta_list = [
                {
                    "IDTahunAkademik": int(r[0]),
                    "TahunAjaran": str(r[1]),
                    "Semester": str(r[2]),
                    "NomorUrut": int(r[3]),
                    "IsAktif": bool(r[4]),
                    "Label": f"#{r[0]} — {r[1]} {r[2]}" + (" (Aktif)" if r[4] else ""),
                }
                for r in cur.fetchall()
            ]

            cur.execute("""
                SELECT TOP 200 NIM, NamaMahasiswa, StatusAkademik, Angkatan
                FROM dbo.Mahasiswa
                ORDER BY Angkatan DESC, NIM ASC
            """)
            mhs_list = [
                {
                    "NIM": str(r[0]),
                    "NamaMahasiswa": str(r[1]),
                    "StatusAkademik": str(r[2]),
                    "Angkatan": int(r[3]),
                    "Label": f"{r[0]} — {r[1]} ({r[3]}) [{r[2]}]",
                }
                for r in cur.fetchall()
            ]

        return {
            "krs": krs_list,
            "kelas": kelas_list,
            "tahunAkademik": ta_list,
            "mahasiswa": mhs_list,
        }
    except Exception as exc:
        raise HTTPException(
            status_code=500, detail=f"Gagal memuat opsi dropdown SP: {_extract_sql_error(exc)}"
        )


@app.post("/api/sp/ajukan-detail-krs")
def run_sp_ajukan_detail_krs(
    payload: AjukanDetailKRSInput, user=Depends(require_roles("admin"))
):
    sp_name = get_sp_objects_config()["ajukan_krs"]
    try:
        with get_connection() as conn:
            cur = conn.cursor()
            cur.execute(
                f"EXEC {sp_name} @IDKRS = ?, @IDKelas = ?",
                (payload.IDKRS, payload.IDKelas),
            )
            conn.commit()
        return {
            "status": "success",
            "storedProcedure": sp_name,
            "message": f"Detail KRS berhasil diajukan (IDKRS={payload.IDKRS}, IDKelas={payload.IDKelas}). Trigger trg_AutoCreatePenilaian & trg_ValidasiBatasSKS_KRS telah dijalankan otomatis oleh SQL Server.",
        }
    except pyodbc.Error as exc:
        raise HTTPException(status_code=400, detail=_extract_sql_error(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc))


@app.post("/api/sp/hitung-nilai-akhir-kelas")
def run_sp_hitung_nilai_akhir_kelas(
    payload: HitungNilaiAkhirInput, user=Depends(require_roles("admin"))
):
    sp_name = get_sp_objects_config()["hitung_nilai"]
    try:
        with get_connection() as conn:
            cur = conn.cursor()
            cur.execute(f"EXEC {sp_name} @IDKelas = ?", (payload.IDKelas,))
            conn.commit()
        _invalidate_ml_cache()
        return {
            "status": "success",
            "storedProcedure": sp_name,
            "message": f"Nilai akhir, nilai huruf, bobot mutu, dan status kelulusan kelas ID {payload.IDKelas} berhasil dihitung ulang.",
        }
    except pyodbc.Error as exc:
        raise HTTPException(status_code=400, detail=_extract_sql_error(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc))


@app.post("/api/sp/proses-evaluasi-semester")
def run_sp_proses_evaluasi_semester(
    payload: ProsesEvaluasiInput, user=Depends(require_roles("admin"))
):
    sp_name = get_sp_objects_config()["evaluasi_semester"]
    try:
        with get_connection() as conn:
            cur = conn.cursor()
            cur.execute(
                f"EXEC {sp_name} @IDTahunAkademik = ?", (payload.IDTahunAkademik,)
            )
            conn.commit()
        _invalidate_ml_cache()
        return {
            "status": "success",
            "storedProcedure": sp_name,
            "message": f"Evaluasi semester (IPS, IPK, SKS kumulatif, StatusEvaluasi) untuk IDTahunAkademik={payload.IDTahunAkademik} berhasil diproses.",
        }
    except pyodbc.Error as exc:
        raise HTTPException(status_code=400, detail=_extract_sql_error(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc))


@app.post("/api/sp/ubah-status-akademik")
def run_sp_ubah_status_akademik(
    payload: UbahStatusAkademikInput, user=Depends(require_roles("admin"))
):
    sp_name = get_sp_objects_config()["ubah_status"]
    try:
        with get_connection() as conn:
            cur = conn.cursor()
            cur.execute(
                f"EXEC {sp_name} @NIM = ?, @IDTahunAkademik = ?, @StatusBaru = ?, @Keterangan = ?",
                (
                    payload.NIM,
                    payload.IDTahunAkademik,
                    payload.StatusBaru,
                    payload.Keterangan,
                ),
            )
            conn.commit()
        _invalidate_ml_cache()
        return {
            "status": "success",
            "storedProcedure": sp_name,
            "message": f"Status akademik NIM {payload.NIM} berhasil diubah menjadi '{payload.StatusBaru}'. Riwayat status telah dicatat otomatis oleh trigger.",
        }
    except pyodbc.Error as exc:
        raise HTTPException(status_code=400, detail=_extract_sql_error(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc))


@app.post("/api/sp/ekstrak-dataset-ml")
def run_sp_ekstrak_dataset_ml(
    payload: EkstrakDatasetMLInput, user=Depends(require_roles("admin"))
):
    sp_name = get_sp_objects_config()["ekstrak_ml"]
    try:
        hanya_training = 1 if payload.HanyaDataTraining else 0
        with get_connection() as conn:
            cur = conn.cursor()
            cur.execute(
                f"EXEC {sp_name} @BatasSemesterKe = ?, @HanyaDataTraining = ?",
                (payload.BatasSemesterKe, hanya_training),
            )
            cols = [c[0] for c in cur.description] if cur.description else []
            rows = [
                {cols[i]: _serialize_value(v) for i, v in enumerate(row)}
                for row in cur.fetchall()
            ]
        return {
            "status": "success",
            "storedProcedure": sp_name,
            "rowCount": len(rows),
            "columns": cols,
            "data": rows,
            "message": f"Dataset ML berhasil diekstrak ({len(rows)} baris, BatasSemesterKe={payload.BatasSemesterKe}, HanyaDataTraining={hanya_training}).",
        }
    except pyodbc.Error as exc:
        raise HTTPException(status_code=400, detail=_extract_sql_error(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc))


@app.post("/api/sp/jalankan-siklus-akhir-semester")
def run_sp_jalankan_siklus_akhir_semester(
    payload: SiklusAkhirSemesterInput, user=Depends(require_roles("admin"))
):
    sp_name = get_sp_objects_config()["siklus_akhir"]
    try:
        cols: List[str] = []
        rows: List[Dict[str, Any]] = []
        with get_connection() as conn:
            cur = conn.cursor()
            cur.execute(
                f"EXEC {sp_name} @IDTahunAkademik = ?, @BatasSemesterML = ?",
                (payload.IDTahunAkademik, payload.BatasSemesterML),
            )
            # SP Master menghasilkan result set dari Tahap 4 (sp_EkstrakDatasetML_BySemester)
            while True:
                if cur.description:
                    cols = [c[0] for c in cur.description]
                    rows = [
                        {cols[i]: _serialize_value(v) for i, v in enumerate(row)}
                        for row in cur.fetchall()
                    ]
                    break
                if not cur.nextset():
                    break
            conn.commit()
        _invalidate_ml_cache()
        return {
            "status": "success",
            "storedProcedure": sp_name,
            "rowCount": len(rows),
            "columns": cols,
            "data": rows,
            "message": f"Siklus akhir semester (IDTahunAkademik={payload.IDTahunAkademik}, BatasSemesterML={payload.BatasSemesterML}) selesai dijalankan. Total dataset ML: {len(rows)} baris.",
        }
    except pyodbc.Error as exc:
        raise HTTPException(status_code=400, detail=_extract_sql_error(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=str(exc))
