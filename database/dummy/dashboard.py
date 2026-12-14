# ============================================================================
# database/dummy/dashboard.py — STREAMLIT EARLY WARNING DASHBOARD
# ============================================================================
# Path File : database/dummy/dashboard.py
# Peran     : Menampilkan monitoring risiko Drop Out (DO) & Prediksi IPS
#             mahasiswa secara interaktif memakai Streamlit + Plotly.
#
# [SUMBER DATA & ALUR MACHINE LEARNING]
#   1. View SQL yang dikonsumsi : dbo.vw_DashboardEarlyWarningDO
#      - Path Definisi View     : database/dummy/08_Create_View.sql
#      - Pemanggilan            : fungsi load_data() di bawah ini
#   2. Asal Nilai ProbabilitasDO, KategoriRisiko, & PrediksiIPS:
#      - Dihitung & disimpan oleh skrip ML offline: database/dummy/train_and_predict.py
#        (RandomForestClassifier + RandomForestRegressor -> tabel dbo.ModelML & dbo.HasilPrediksi)
#        yang datasetnya diekstrak lewat SP dbo.sp_EkstrakDatasetML_BySemester
#        (database/dummy/11_Create_Stored_Procedure.sql).
#   3. Asal KPI Cards & Grafik Ringkasan di file ini:
#      - Seluruh KPI (Total Mahasiswa, Risiko DO Tinggi, Rata-Rata IPK Aktual,
#        Rata-Rata Prediksi IPS), Pie Chart KategoriRisiko, serta Bar Chart
#        perbandingan mean IPKTerkini vs PrediksiIPS per Prodi dihitung langsung
#        oleh Pandas dari DataFrame df_filtered hasil View dbo.vw_DashboardEarlyWarningDO.
# ============================================================================
import streamlit as st
import pyodbc
import pandas as pd
import plotly.express as px

# ==========================================
# KONFIGURASI HALAMAN & KONEKSI DATABASE
# ==========================================
st.set_page_config(page_title="Dashboard Early Warning Akademik", layout="wide")

SERVER_NAME = "localhost"  # Ganti dengan Server Name di SSMS kamu (misal: DESKTOP-IGL\SQLEXPRESS)
DATABASE_NAME = "SistemAkademik"  # Ganti dengan nama database project kamu


@st.cache_data(ttl=60)
def load_data():
    conn_str = (
        f"DRIVER={{ODBC Driver 17 for SQL Server}};"
        f"SERVER={SERVER_NAME};"
        f"DATABASE={DATABASE_NAME};"
        f"Trusted_Connection=yes;"
    )
    conn = pyodbc.connect(conn_str)
    # [PEMANGGILAN VIEW] dbo.vw_DashboardEarlyWarningDO (definisi: database/dummy/08_Create_View.sql)
    # Data hasil ML di dalam view ini berasal dari dbo.HasilPrediksi yang diisi oleh
    # database/dummy/train_and_predict.py.
    query = "SELECT * FROM dbo.vw_DashboardEarlyWarningDO ORDER BY ProbabilitasDO DESC"
    df = pd.read_sql(query, conn)
    conn.close()
    return df


st.title("🎓 Dashboard Monitoring & Prediksi Risiko Kelulusan Mahasiswa")
st.markdown(
    "Sistem Deteksi Dini Drop Out (DO) dan Prediksi IPS Berbasis Machine Learning"
)

df = load_data()

if df.empty:
    st.warning(
        "Belum ada data di dbo.vw_DashboardEarlyWarningDO. Jalankan skrip train_and_predict.py terlebih dahulu."
    )
    st.stop()

# ==========================================
# SIDEBAR: PENCARIAN & FILTER INTERAKTIF
# ==========================================
st.sidebar.header("🔍 Pencarian & Filter Data")

# 1. Pencarian NRP/NIM atau Nama
search_query = st.sidebar.text_input(
    "Cari NRP / NIM atau Nama Mahasiswa:", placeholder="Contoh: 2572002 atau Theodore"
)

# 2. Filter Program Studi
daftar_prodi = ["Semua Program Studi"] + sorted(
    df["NamaProgramStudi"].dropna().unique().tolist()
)
selected_prodi = st.sidebar.selectbox("Program Studi:", daftar_prodi)

# 3. Filter Status Prediksi (Kategori Risiko DO)
daftar_risiko = ["Semua Status Risiko"] + ["Tinggi", "Sedang", "Rendah"]
selected_risiko = st.sidebar.selectbox("Status Prediksi (Risiko DO):", daftar_risiko)

# 4. Filter Status Evaluasi Akademik Aktual
daftar_evaluasi = ["Semua Status Evaluasi"] + sorted(
    df["StatusEvaluasiAktual"].dropna().unique().tolist()
)
selected_evaluasi = st.sidebar.selectbox("Status Evaluasi Akademik:", daftar_evaluasi)

# ==========================================
# PENERAPAN LOGIKA FILTER PADA DATAFRAME
# ==========================================
df_filtered = df.copy()

if search_query:
    df_filtered = df_filtered[
        df_filtered["NIM"].astype(str).str.contains(search_query, case=False, na=False)
        | df_filtered["NamaMahasiswa"].str.contains(search_query, case=False, na=False)
    ]

if selected_prodi != "Semua Program Studi":
    df_filtered = df_filtered[df_filtered["NamaProgramStudi"] == selected_prodi]

if selected_risiko != "Semua Status Risiko":
    df_filtered = df_filtered[df_filtered["KategoriRisiko"] == selected_risiko]

if selected_evaluasi != "Semua Status Evaluasi":
    df_filtered = df_filtered[df_filtered["StatusEvaluasiAktual"] == selected_evaluasi]

# ==========================================
# RINGKASAN METRIK (KPI CARDS)
# Sumber perhitungan (Pandas dari df_filtered <- View dbo.vw_DashboardEarlyWarningDO):
#   - Total Mahasiswa Ditampilkan : len(df_filtered)
#   - Risiko DO Tinggi            : jumlah baris KategoriRisiko == 'Tinggi' (prob_do >= 0.65 di train_and_predict.py)
#   - Rata-Rata IPK Aktual        : mean(IPKTerkini) dari dbo.EvaluasiSemester
#   - Rata-Rata Prediksi IPS      : mean(PrediksiIPS) dari RandomForestRegressor di train_and_predict.py
# ==========================================
col1, col2, col3, col4 = st.columns(4)
col1.metric("Total Mahasiswa Ditampilkan", len(df_filtered))
col2.metric(
    "Risiko DO Tinggi", len(df_filtered[df_filtered["KategoriRisiko"] == "Tinggi"])
)
col3.metric(
    "Rata-Rata IPK Aktual",
    f"{df_filtered['IPKTerkini'].mean():.2f}" if not df_filtered.empty else "0.00",
)
col4.metric(
    "Rata-Rata Prediksi IPS",
    f"{df_filtered['PrediksiIPS'].mean():.2f}" if not df_filtered.empty else "0.00",
)

st.divider()

# ==========================================
# VISUALISASI GRAFIK
# ==========================================
grafik_kiri, grafik_kanan = st.columns(2)

with grafik_kiri:
    st.subheader("Distribusi Kategori Risiko DO")
    fig_pie = px.pie(
        df_filtered,
        names="KategoriRisiko",
        color="KategoriRisiko",
        color_discrete_map={
            "Tinggi": "#EF553B",
            "Sedang": "#FFA15A",
            "Rendah": "#00CC96",
        },
        hole=0.4,
    )
    st.plotly_chart(fig_pie, use_container_width=True)


with grafik_kanan:
    st.subheader("Perbandingan IPK Aktual vs Prediksi IPS per Prodi")

    # Pastikan kedua kolom bertipe numerik (float) agar Plotly tidak error saat ada nilai NULL
    df_chart = df_filtered.copy()
    df_chart["IPKTerkini"] = pd.to_numeric(
        df_chart["IPKTerkini"], errors="coerce"
    ).fillna(0.0)
    df_chart["PrediksiIPS"] = pd.to_numeric(
        df_chart["PrediksiIPS"], errors="coerce"
    ).fillna(0.0)

    if not df_chart.empty:
        df_prodi_agg = df_chart.groupby("NamaProgramStudi", as_index=False)[
            ["IPKTerkini", "PrediksiIPS"]
        ].mean()
        fig_bar = px.bar(
            df_prodi_agg,
            x="NamaProgramStudi",
            y=["IPKTerkini", "PrediksiIPS"],
            barmode="group",
            labels={"value": "Nilai Indeks Prestasi", "variable": "Metrik"},
        )
        st.plotly_chart(fig_bar, use_container_width=True)
    else:
        st.info("Tidak ada data untuk ditampilkan pada grafik.")

# ==========================================
# TABEL DETAIL MAHASISWA
# ==========================================
st.subheader("📋 Daftar Detail Prediksi Mahasiswa")
kolom_tampil = [
    "NIM",
    "NamaMahasiswa",
    "NamaProgramStudi",
    "Angkatan",
    "NamaDosenWali",
    "SemesterKe",
    "IPKTerkini",
    "SKSKumulatifTerkini",
    "StatusEvaluasiAktual",
    "ProbabilitasDO",
    "KategoriRisiko",
    "PrediksiIPS",
]
st.dataframe(df_filtered[kolom_tampil], use_container_width=True, hide_index=True)
