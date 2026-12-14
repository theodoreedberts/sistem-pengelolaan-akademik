# ============================================================================
# database/dummy/train_and_predict.py — PIPELINE MACHINE LEARNING BATCH (OFFLINE)
# ============================================================================
# Path File : database/dummy/train_and_predict.py
# Peran     : Melatih 2 model Machine Learning dari data SQL Server lalu menyimpan
#             metadata model dan hasil prediksinya kembali ke tabel SQL Server
#             (dbo.ModelML & dbo.HasilPrediksi) agar bisa dibaca oleh View
#             dbo.vw_DashboardEarlyWarningDO dan Streamlit Dashboard.
#
# [OBJEK SQL YANG DIPAKAI DI FILE INI]
#   1. Stored Procedure : dbo.sp_EkstrakDatasetML_BySemester
#      - Definisi SQL   : database/dummy/11_Create_Stored_Procedure.sql
#      - View di balik  : dbo.vw_DatasetML_PrediksiKelulusan (database/dummy/08_Create_View.sql)
#      - Pemakaian      : Dipanggil 2x di Bagian 2 (BATAS_SEMESTER = 4):
#                         * @HanyaDataTraining = 1 -> df_train (data historis berlabel)
#                         * @HanyaDataTraining = 0 -> df_infer (mahasiswa aktif/cuti)
#   2. Tabel Target Output:
#      - dbo.ModelML       (definisi: database/dummy/01_CreateTables.sql) -> MERGE akurasi & versi
#      - dbo.HasilPrediksi (definisi: database/dummy/01_CreateTables.sql) -> MERGE ProbabilitasDO,
#                          KategoriRisiko ('Tinggi'/'Sedang'/'Rendah'), PrediksiIPS
#   3. Konsumen Hasil Prediksi:
#      - View dbo.vw_DashboardEarlyWarningDO (database/dummy/08_Create_View.sql)
#      - Streamlit Dashboard (database/dummy/dashboard.py)
#      - Backend FastAPI (database/main.py -> mengambil NamaDosenWali via vw_DashboardEarlyWarningDO)
#
# [RINGKASAN 2 MODEL MACHINE LEARNING DI FILE INI]
#   - Model 1 (Klasifikasi Risiko DO / Kelulusan):
#     Pipeline(ColumnTransformer[OneHotEncoder + passthrough] -> RandomForestClassifier(n_estimators=100))
#     Target: TargetKelulusan ('Lulus Tepat Waktu', 'Lulus Terlambat', 'DO') -> ambil P(kelas='DO')
#   - Model 2 (Regresi Prediksi IPS Semester Berikutnya):
#     Pipeline(ColumnTransformer[OneHotEncoder + passthrough] -> RandomForestRegressor(n_estimators=100))
#     Target: IPS_Berikutnya = groupby("NIM")["IPS"].shift(-1) -> hasil di-clip 0.00..4.00
# ============================================================================
import pyodbc
import pandas as pd
import numpy as np
from datetime import date
from sklearn.model_selection import train_test_split
from sklearn.preprocessing import OneHotEncoder
from sklearn.compose import ColumnTransformer
from sklearn.pipeline import Pipeline
from sklearn.ensemble import RandomForestClassifier, RandomForestRegressor
from sklearn.metrics import accuracy_score

# ==========================================
# 1. KONFIGURASI KONEKSI SQL SERVER
# ==========================================
SERVER_NAME = "localhost"  # Ganti dengan Server Name di SSMS kamu (misal: DESKTOP-IGL\SQLEXPRESS)
DATABASE_NAME = "SistemAkademik"  # Ganti dengan nama database project kamu

conn_str = (
    f"DRIVER={{ODBC Driver 17 for SQL Server}};"
    f"SERVER={SERVER_NAME};"
    f"DATABASE={DATABASE_NAME};"
    f"Trusted_Connection=yes;"
)

conn = pyodbc.connect(conn_str)
cursor = conn.cursor()

# ==========================================
# 2. EKSTRAKSI DATASET DARI STORED PROCEDURE
#    [PEMANGGILAN SP] dbo.sp_EkstrakDatasetML_BySemester
#    - Path Definisi SP   : database/dummy/11_Create_Stored_Procedure.sql
#    - Path View di balik : database/dummy/08_Create_View.sql (dbo.vw_DatasetML_PrediksiKelulusan)
# ==========================================
BATAS_SEMESTER = 4  # Prediksi berdasarkan data hingga semester 4

# Tarik data training (TargetKelulusan IS NOT NULL)
df_train = pd.read_sql(
    f"EXEC dbo.sp_EkstrakDatasetML_BySemester @BatasSemesterKe = {BATAS_SEMESTER}, @HanyaDataTraining = 1",
    conn,
)

# Tarik data mahasiswa aktif untuk diprediksi (TargetKelulusan IS NULL)
df_infer = pd.read_sql(
    f"EXEC dbo.sp_EkstrakDatasetML_BySemester @BatasSemesterKe = {BATAS_SEMESTER}, @HanyaDataTraining = 0",
    conn,
)

if df_train.empty:
    raise ValueError(
        "Data training kosong! Pastikan ada data dummy mahasiswa berstatus Lulus atau DO."
    )

# ==========================================
# 3. PREPROCESSING & FEATURE ENGINEERING
# ==========================================
fitur_kategorikal = ["KodeProgramStudi", "JenisKelamin", "JalurMasuk", "StatusEvaluasi"]
fitur_numerik = [
    "Angkatan",
    "UsiaSaatMasuk",
    "NilaiSeleksiMasuk",
    "SemesterKe",
    "SKSSemester",
    "SKSKumulatif",
    "RasioSKSKurikulum",
    "IPS",
    "IPK",
    "TrenPerubahanIPS",
    "JumlahMKTidakLulus",
    "JumlahMKMengulang",
    "RataRataKehadiran",
    "TotalSemesterCuti",
]
semua_fitur = fitur_kategorikal + fitur_numerik

# Tangani nilai NULL pada fitur numerik (misal NilaiSeleksiMasuk yang boleh NULL)
for col in fitur_numerik:
    median_val = df_train[col].median()
    df_train[col] = df_train[col].fillna(median_val if not np.isnan(median_val) else 0)
    if not df_infer.empty:
        df_infer[col] = df_infer[col].fillna(
            median_val if not np.isnan(median_val) else 0
        )

preprocessor = ColumnTransformer(
    transformers=[
        ("cat", OneHotEncoder(handle_unknown="ignore"), fitur_kategorikal),
        ("num", "passthrough", fitur_numerik),
    ]
)

# ==========================================
# 4. PELATIHAN MODEL 1: KLASIFIKASI RISIKO DO (RandomForestClassifier)
#    - Split 80% train / 20% test (random_state=42), n_estimators=100.
#    - Output probabilitas kelas 'DO' dipakai di Bagian 7 untuk mengisi kolom
#      dbo.HasilPrediksi.ProbabilitasDO dan dbo.HasilPrediksi.KategoriRisiko.
# ==========================================
X = df_train[semua_fitur]
y_class = df_train[
    "TargetKelulusan"
]  # 'Lulus Tepat Waktu', 'Lulus Terlambat', atau 'DO'

X_train, X_test, y_train, y_test = train_test_split(
    X, y_class, test_size=0.2, random_state=42
)

model_do = Pipeline(
    steps=[
        ("preprocessor", preprocessor),
        ("classifier", RandomForestClassifier(n_estimators=100, random_state=42)),
    ]
)

model_do.fit(X_train, y_train)
akurasi_do = round(accuracy_score(y_test, model_do.predict(X_test)) * 100, 2)
print(f"Model Klasifikasi Kelulusan/DO berhasil dilatih. Akurasi: {akurasi_do}%")

# ==========================================
# 5. PELATIHAN MODEL 2: PREDIKSI IPS BERIKUTNYA (RandomForestRegressor)
#    - Target dibuat dengan menggeser (shift -1) IPS per NIM berdasarkan urutan SemesterKe.
#    - Output prediksi IPS dipakai di Bagian 7 untuk mengisi dbo.HasilPrediksi.PrediksiIPS
#      yang divisualisasikan di Streamlit (database/dummy/dashboard.py).
# ==========================================
# Buat target IPS semester berikutnya dengan menggeser (shift) IPS per NIM
df_train_sorted = df_train.sort_values(["NIM", "SemesterKe"]).copy()
df_train_sorted["IPS_Berikutnya"] = df_train_sorted.groupby("NIM")["IPS"].shift(-1)
df_reg = df_train_sorted.dropna(subset=["IPS_Berikutnya"])

model_ips = Pipeline(
    steps=[
        ("preprocessor", preprocessor),
        ("regressor", RandomForestRegressor(n_estimators=100, random_state=42)),
    ]
)
model_ips.fit(df_reg[semua_fitur], df_reg["IPS_Berikutnya"])

# ==========================================
# 6. SIMPAN METADATA MODEL KE TABEL dbo.ModelML
# ==========================================
nama_model = "Random Forest Classifier & Regressor"
versi_model = "v1.0"
target_model = "DO"

cursor.execute(
    """
    MERGE dbo.ModelML AS target
    USING (SELECT ? AS NamaModel, ? AS Versi) AS src
    ON (target.NamaModel = src.NamaModel AND target.Versi = src.Versi)
    WHEN MATCHED THEN
        UPDATE SET Akurasi = ?, TanggalLatih = ?
    WHEN NOT MATCHED THEN
        INSERT (NamaModel, Target, Versi, Akurasi, TanggalLatih)
        VALUES (?, ?, ?, ?, ?);
""",
    nama_model,
    versi_model,
    akurasi_do,
    date.today(),
    nama_model,
    target_model,
    versi_model,
    akurasi_do,
    date.today(),
)
conn.commit()

# Ambil IDModel yang baru saja disimpan/diperbarui
cursor.execute(
    "SELECT IDModel FROM dbo.ModelML WHERE NamaModel = ? AND Versi = ?",
    nama_model,
    versi_model,
)
id_model = cursor.fetchone()[0]

# ==========================================
# 7. PREDIKSI DATA MAHASISWA & SIMPAN KE dbo.HasilPrediksi
#    Aturan klasifikasi KategoriRisiko (sesuai CHECK constraint di 01_CreateTables.sql):
#      - prob_do >= 0.65 -> 'Tinggi'
#      - prob_do >= 0.35 -> 'Sedang'
#      - prob_do <  0.35 -> 'Rendah'
#    Data yang disimpan di sini langsung tampil di View dbo.vw_DashboardEarlyWarningDO
#    (database/dummy/08_Create_View.sql) dan Streamlit (database/dummy/dashboard.py).
# ==========================================
# Ambil IDTahunAkademik yang sedang aktif untuk pencatatan prediksi
cursor.execute(
    "SELECT TOP 1 IDTahunAkademik FROM dbo.TahunAkademik WHERE IsAktif = 1 ORDER BY NomorUrut DESC"
)
row_ta = cursor.fetchone()
id_ta_aktif = row_ta[0] if row_ta else 1

# Gunakan baris evaluasi semester terakhir dari setiap mahasiswa aktif (atau gabungan jika inference kosong)
data_target = df_infer if not df_infer.empty else df_train
data_terakhir = (
    data_target.sort_values("SemesterKe").groupby("NIM").last().reset_index()
)

X_pred = data_terakhir[semua_fitur]
kelas_model = list(model_do.named_steps["classifier"].classes_)
probabilitas_semua = model_do.predict_proba(X_pred)
prediksi_ips_arr = model_ips.predict(X_pred)

# Indeks kelas 'DO' (jika ada di data latih)
idx_do = kelas_model.index("DO") if "DO" in kelas_model else None

for i, row in data_terakhir.iterrows():
    nim = row["NIM"]
    prob_do = float(probabilitas_semua[i][idx_do]) if idx_do is not None else 0.0
    pred_ips = float(np.clip(prediksi_ips_arr[i], 0.00, 4.00))

    # Tentukan KategoriRisiko sesuai constraint CHECK ('Rendah', 'Sedang', 'Tinggi')
    if prob_do >= 0.65:
        kategori = "Tinggi"
    elif prob_do >= 0.35:
        kategori = "Sedang"
    else:
        kategori = "Rendah"

    cursor.execute(
        """
        MERGE dbo.HasilPrediksi AS target
        USING (SELECT ? AS NIM, ? AS IDTahunAkademik, ? AS IDModel) AS src
        ON (target.NIM = src.NIM AND target.IDTahunAkademik = src.IDTahunAkademik AND target.IDModel = src.IDModel)
        WHEN MATCHED THEN
            UPDATE SET ProbabilitasDO = ?, KategoriRisiko = ?, PrediksiIPS = ?, TanggalPrediksi = GETDATE()
        WHEN NOT MATCHED THEN
            INSERT (NIM, IDTahunAkademik, IDModel, ProbabilitasDO, KategoriRisiko, PrediksiIPS)
            VALUES (?, ?, ?, ?, ?, ?);
    """,
        nim,
        id_ta_aktif,
        id_model,
        round(prob_do, 4),
        kategori,
        round(pred_ips, 2),
        nim,
        id_ta_aktif,
        id_model,
        round(prob_do, 4),
        kategori,
        round(pred_ips, 2),
    )

conn.commit()
print(
    f"Selesai! {len(data_terakhir)} hasil prediksi mahasiswa telah disimpan ke tabel dbo.HasilPrediksi."
)
cursor.close()
conn.close()
