from contextlib import asynccontextmanager
import os
from pathlib import Path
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


app = FastAPI(title="SIAKAD Predictor SQL & Random Forest Engine", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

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
]

# Cache in-memory agar navigasi & refresh dashboard instan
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


def featurize_row(r: Dict[str, Any]) -> List[float]:
    sks_kum = float(r.get("SKSKumulatif") or 0.0)
    total_sks_lulus = float(r.get("TotalSKSLulus") or 144.0)
    rasio_sks = sks_kum / total_sks_lulus if total_sks_lulus > 0 else (sks_kum / 144.0)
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
        float(rasio_sks),
    ]


def format_proba(clf: RandomForestClassifier, X_vec: np.ndarray) -> List[Dict[str, Any]]:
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
    eval_query = """
    WITH MaxSem AS (
        SELECT NIM, MAX(SemesterKe) AS MaxSemesterTempuh
        FROM dbo.EvaluasiSemester
        GROUP BY NIM
    )
    SELECT
        es.IDEvaluasi,
        es.NIM,
        es.IDTahunAkademik,
        m.NamaMahasiswa,
        m.StatusAkademik,
        es.SemesterKe,
        ps.KodeProgramStudi,
        m.Angkatan,
        m.JenisKelamin,
        (m.Angkatan - YEAR(m.TanggalLahir)) AS UsiaSaatMasuk,
        m.JalurMasuk,
        CAST(m.NilaiSeleksiMasuk AS FLOAT) AS NilaiSeleksiMasuk,
        es.SKSSemester,
        es.SKSKumulatif,
        kur.TotalSKSLulus,
        CAST(es.IPS AS FLOAT) AS IPS,
        CAST(es.IPK AS FLOAT) AS IPK,
        es.JumlahMKTidakLulus,
        ta.NomorUrut,
        ISNULL(d.NamaDosen, 'Dosen Wali Akademik') AS DosenWali,
        CASE
            WHEN m.StatusAkademik = 'Lulus' AND ms.MaxSemesterTempuh <= kur.MasaStudiNormal THEN 'Lulus Tepat Waktu'
            WHEN m.StatusAkademik = 'Lulus' AND ms.MaxSemesterTempuh > kur.MasaStudiNormal THEN 'Lulus Terlambat'
            WHEN m.StatusAkademik IN ('DO', 'Mengundurkan Diri') THEN 'DO'
            ELSE NULL
        END AS TargetKelulusan
    FROM dbo.EvaluasiSemester es
    INNER JOIN dbo.Mahasiswa m ON es.NIM = m.NIM
    INNER JOIN dbo.ProgramStudi ps ON m.IDProgramStudi = ps.IDProgramStudi
    INNER JOIN dbo.Kurikulum kur ON m.IDKurikulum = kur.IDKurikulum
    INNER JOIN dbo.TahunAkademik ta ON es.IDTahunAkademik = ta.IDTahunAkademik
    INNER JOIN MaxSem ms ON ms.NIM = es.NIM
    LEFT JOIN dbo.Dosen d ON d.IDDosen = m.IDDosenWali
    """

    akt_query = """
    SELECT
        k.NIM,
        k.IDTahunAkademik,
        COUNT(CASE WHEN dk.StatusPengambilan = 'Mengulang' THEN 1 END) AS JumlahMKMengulang,
        AVG(CAST(p.PersentaseKehadiran AS FLOAT)) AS RataRataKehadiran,
        AVG(CAST(p.NilaiAkhir AS FLOAT)) AS RataRataNilaiAkhir
    FROM dbo.KRS k
    INNER JOIN dbo.DetailKRS dk ON k.IDKRS = dk.IDKRS
    LEFT JOIN dbo.Penilaian p ON dk.IDDetailKRS = p.IDDetailKRS
    WHERE k.StatusKRS = 'Disetujui'
    GROUP BY k.NIM, k.IDTahunAkademik
    OPTION (HASH JOIN)
    """

    cuti_query = """
    SELECT rsa.NIM, ta_r.NomorUrut
    FROM dbo.RiwayatStatusAkademik rsa
    INNER JOIN dbo.TahunAkademik ta_r ON rsa.IDTahunAkademik = ta_r.IDTahunAkademik
    WHERE rsa.StatusAkademik = 'Cuti'
    """

    with get_connection() as conn:
        cur = conn.cursor()
        cur.execute("SELECT DB_NAME()")
        db_name = cur.fetchone()[0]

        cur.execute(cuti_query)
        cuti_by_nim: Dict[str, List[int]] = {}
        for nim_val, nomor_urut in cur.fetchall():
            cuti_by_nim.setdefault(str(nim_val), []).append(int(nomor_urut))

        cur.execute(akt_query)
        akt_map: Dict[Tuple[str, int], Tuple[int, float, float]] = {}
        for nim_val, id_ta, mk_ulang, rata_hadir, rata_nilai in cur.fetchall():
            akt_map[(str(nim_val), int(id_ta))] = (
                int(mk_ulang or 0),
                float(rata_hadir) if rata_hadir is not None else 80.0,
                float(rata_nilai) if rata_nilai is not None else -1.0,
            )

        cur.execute(eval_query)
        cols = [c[0] for c in cur.description]
        all_rows = [dict(zip(cols, row)) for row in cur.fetchall()]

    for r in all_rows:
        nim_str = str(r["NIM"])
        id_ta = int(r["IDTahunAkademik"])
        urut = int(r["NomorUrut"] or 0)
        cuti_list = cuti_by_nim.get(nim_str, [])
        r["TotalSemesterCuti"] = sum(1 for u in cuti_list if u <= urut)

        mk_ulang, rata_hadir, rata_nilai = akt_map.get((nim_str, id_ta), (0, 80.0, -1.0))
        r["JumlahMKMengulang"] = mk_ulang
        r["RataRataKehadiran"] = rata_hadir
        r["RataRataNilaiAkhir"] = rata_nilai if rata_nilai >= 0 else float(r["IPK"] or 0.0) * 22.5

    # 1. Train & Evaluate Random Forest pada data berlabel (historis Lulus / DO)
    labeled_rows = [r for r in all_rows if r["TargetKelulusan"] is not None]
    X_labeled = np.array([featurize_row(r) for r in labeled_rows], dtype=float)
    y_labeled = np.array([r["TargetKelulusan"] for r in labeled_rows])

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

    # Latih model penuh pada seluruh data berlabel untuk inferensi mahasiswa & simulator
    full_clf = RandomForestClassifier(n_estimators=n_estimators, random_state=42)
    full_clf.fit(X_labeled, y_labeled)

    importances = full_clf.feature_importances_
    top_indices = np.argsort(importances)[::-1][:8]
    top_features = [
        {"name": FEATURE_NAMES[i], "weight": round(float(importances[i]) * 100, 1)}
        for i in top_indices
    ]

    # 2. Ambil evaluasi semester terbaru per mahasiswa (360 mahasiswa)
    latest_by_nim: Dict[str, Dict[str, Any]] = {}
    for r in all_rows:
        nim_str = str(r["NIM"])
        prev = latest_by_nim.get(nim_str)
        if prev is None or (int(r["SemesterKe"]), int(r["IDEvaluasi"])) > (
            int(prev["SemesterKe"]),
            int(prev["IDEvaluasi"]),
        ):
            latest_by_nim[nim_str] = r

    latest_rows = list(latest_by_nim.values())
    latest_rows.sort(
        key=lambda r: (
            0 if r["StatusAkademik"] in ("Aktif", "Cuti") else 1,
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
                "statusAkademik": str(r["StatusAkademik"]),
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
                "targetAktual": r["TargetKelulusan"],
                "mlPred": ml_pred,
            }
        )

    ml_analytics = {
        "database": db_name,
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
        with get_connection() as conn:
            cur = conn.cursor()
            cur.execute("SELECT DB_NAME()")
            db_name = cur.fetchone()[0]
        return {"status": "connected", "database": db_name}
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Koneksi SQL Server gagal: {exc}")


@app.get("/api/students")
def get_students(refresh: bool = Query(False, description="Latih ulang model & muat ulang dari SQL")):
    try:
        state = ensure_pipeline(force_refresh=refresh)
        return {
            "count": len(state["students"]),
            "data": state["students"],
            "mlAnalytics": state["mlAnalytics"],
        }
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Gagal mengambil data & melatih model ML: {exc}")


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
            "TotalSKSLulus": 144,
            "JumlahMKTidakLulus": payload.mkGagal,
            "RataRataNilaiAkhir": payload.rataNilai,
            "SKSSemester": min(24, avg_sks_sem),
            "JumlahMKMengulang": payload.mkUlang,
            "RataRataKehadiran": payload.hadir,
            "TotalSemesterCuti": payload.cuti,
            "SemesterKe": payload.sem,
        }
        X_sim = np.array([featurize_row(synthetic_row)], dtype=float)
        pred = format_proba(state["clf"], X_sim)[0]
        return pred
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Gagal menjalankan simulasi ML: {exc}")
