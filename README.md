# SIAKAD Predictor - Sistem Peringatan Dini & Prediksi Kelulusan Mahasiswa

Sistem Informasi Akademik terintegrasi **SQL Server (`SistemAkademik`)**, **FastAPI**, **Scikit-Learn Random Forest**, dan **Dashboard Web Interaktif** untuk memantau performa studi mahasiswa, memprediksi ketepatan waktu kelulusan (`Lulus Tepat Waktu`, `Lulus Terlambat`, `DO`), menyusun *Personalized Summary Report*, serta menjalankan simulasi *What-If* secara *real-time*.

---
**Anggota:**
Theodore Edbert Suryo - 2572002
, Deven Gerrard Kartamihardja - 2572004
, Justin Gabriel Kristianto - 2572011

## Arsitektur Sistem

```
SQL Server (Database: SistemAkademik)
 ├── 19 Tabel Inti (3NF)
 ├── 5 Triggers (Validasi SKS, Bobot, Auto-Penilaian, Audit Status)
 ├── 5 Scalar Functions (Konversi Huruf, Bobot Mutu, Validasi Bobot, SKS Lulus)
 ├── 6 Stored Procedures (KRS, Hitung Nilai, Evaluasi, Siklus Akhir Semester, Ekstrak ML)
 └── 4 Views (vw_DatasetML_PrediksiKelulusan, vw_TranskripNilaiMahasiswa,
              vw_DashboardEarlyWarningDO, vw_MonitoringKuotaKelas)
          │
          ▼ (pyodbc + nama view dikonfigurasi via backend/.env)
FastAPI Backend (backend/main.py — port 8000)
 ├── Training & Evaluasi Random Forest (n_estimators=200, 80/20 stratified split)
 ├── GET  /api/health    -> Cek koneksi SQL Server & daftar view aktif
 ├── GET  /api/students  -> Data mahasiswa + probabilitas ML + Confusion Matrix + Feature Importance
 └── POST /api/simulate  -> Inferensi live Random Forest untuk What-If Simulator
          │
          ▼ (HTTP JSON / Fetch API)
Frontend Dashboard (frontend/siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html)
 ├── Tab 1: Dashboard KPI, Tabel Mahasiswa & Personalized Summary Report (Cetak PDF)
 ├── Tab 2: Simulator Prediksi (What-If Analysis) terhubung langsung ke /api/simulate
 └── Tab 3: Analitik ML (Scatter Plot, Confusion Matrix, Top 8 Feature Importance) & Arsitektur SQL
```

---

## Struktur Folder Project

```text
siakad-connector/
├── backend/
│   ├── .env                # Konfigurasi koneksi SQL Server & nama View SQL
│   ├── main.py             # API FastAPI + Pipeline Random Forest Scikit-Learn
│   └── requirements.txt    # Dependensi Python (FastAPI, Uvicorn, pyodbc, scikit-learn, numpy)
├── frontend/
│   └── siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html
└── README.md
```

---

## Skema Database SQL Server (`SistemAkademik`)

Database **`SistemAkademik`** terdiri dari **19 Tabel Inti**, **4 Views**, **6 Stored Procedures**, **5 Triggers**, dan **5 Scalar Functions**.

### 1. Daftar 19 Tabel Inti

| Kelompok | Tabel | Fungsi Utama |
| :--- | :--- | :--- |
| **A. Data Master & Kurikulum (6 Tabel)** | `ProgramStudi` | Master program studi (`TI` Teknik Informatika, `SI` Sistem Informasi, `MN` Manajemen) |
| | `Dosen` | Master data dosen (NIDN, nama dosen, prodi, status) |
| | `Mahasiswa` | Master data mahasiswa (NIM, angkatan, jalur masuk, nilai seleksi, dosen wali, status akademik) |
| | `MataKuliah` | Master mata kuliah (`KodeMK`, nama, SKS, jenis MK) |
| | `Kurikulum` | Aturan kurikulum (total SKS lulus, minimal IPK, masa studi normal & maksimal) |
| | `KurikulumDetail` | Pemetaan mata kuliah per kurikulum, semester anjuran, sifat MK, dan prasyarat (`KodeMKPrasyarat`) |
| **B. Aktivitas & Evaluasi Semester (7 Tabel)** | `TahunAkademik` | Master periode semester (`TahunAjaran`, `Semester`, `NomorUrut`, `IsAktif`) |
| | `KelasKuliah` | Daftar kelas yang dibuka per tahun akademik beserta kuota maksimal |
| | `DosenPengampu` | Pemetaan dosen pengajar pada kelas kuliah beserta peran (`Koordinator`, dll.) |
| | `KRS` | Header Kartu Rencana Studi mahasiswa per semester (`StatusKRS`: Diajukan/Disetujui) |
| | `DetailKRS` | Daftar kelas yang diambil mahasiswa dalam KRS (`StatusPengambilan`: Baru/Mengulang) |
| | `EvaluasiSemester` | Rekap hasil studi per semester (`SKSSemester`, `SKSKumulatif`, `IPS`, `IPK`, `JumlahMKTidakLulus`, `StatusEvaluasi`) |
| | `RiwayatStatusAkademik` | Audit log perubahan status mahasiswa (`Aktif`, `Cuti`, `Lulus`, `DO`, `Mengundurkan Diri`) |
| **C. Penilaian & ML Store (6 Tabel)** | `KomponenPenilaian` | Master jenis komponen penilaian (Tugas, UTS, UAS, Praktikum, dll.) |
| | `KomponenKelas` | Pengaturan bobot (%) tiap komponen penilaian pada suatu kelas (total wajib 100%) |
| | `Penilaian` | Rekap nilai akhir, huruf mutu, bobot mutu, persentase kehadiran, dan status kelulusan per `DetailKRS` |
| | `DetailPenilaian` | Nilai mentah (skala 0–100) per komponen penilaian kelas |
| | `ModelML` | Metadata model machine learning (nama model, target, versi, akurasi, tanggal latih) |
| | `HasilPrediksi` | Penyimpanan hasil prediksi probabilitas DO, kategori risiko, dan prediksi IPS per mahasiswa |

---

### 2. Views (4 View) & Kegunaannya

Seluruh pengambilan data pada backend `main.py` **langsung mengonsumsi View SQL Server** (nama view dikonfigurasi melalui `backend/.env`, tidak di-*hardcode* di kode Python).

| Nama View | Variabel `.env` | Kegunaan & Kolom Utama |
| :--- | :--- | :--- |
| **`dbo.vw_DatasetML_PrediksiKelulusan`** | `DB_VIEW_DATASET` | **View utama Machine Learning.** Mengekstrak fitur akademik & demografis per semester evaluasi (`NIM`, `SemesterKe`, `KodeProgramStudi`, `Angkatan`, `JenisKelamin`, `UsiaSaatMasuk`, `JalurMasuk`, `NilaiSeleksiMasuk`, `SKSSemester`, `SKSKumulatif`, `RasioSKSKurikulum`, `IPS`, `IPK`, `JumlahMKTidakLulus`, `JumlahMKMengulang`, `RataRataKehadiran`, `TotalSemesterCuti`, `StatusEvaluasi`) serta menghitung otomatis label **`TargetKelulusan`** (`Lulus Tepat Waktu`, `Lulus Terlambat`, `DO`, atau `NULL` untuk mahasiswa aktif/cuti). Digunakan oleh `main.py` untuk *training*, *testing*, dan inferensi Random Forest. |
| **`dbo.vw_TranskripNilaiMahasiswa`** | `DB_VIEW_TRANSKRIP` | Menampilkan transkrip nilai & KHS lengkap mahasiswa per mata kuliah (`NIM`, `NamaMahasiswa`, `KodeMK`, `SKS`, `StatusPengambilan`, `PersentaseKehadiran`, `NilaiAkhir`, `NilaiHuruf`, `BobotMutu`, `MutuSKS`, `StatusKelulusan`). Digunakan oleh `main.py` untuk mengambil `NamaMahasiswa` dan agregasi `RataRataNilaiAkhir` per semester. |
| **`dbo.vw_DashboardEarlyWarningDO`** | `DB_VIEW_EARLY_WARNING` | View khusus pelaporan *Early Warning System Drop Out* yang menggabungkan `HasilPrediksi`, `ModelML`, `Mahasiswa`, `ProgramStudi`, `Dosen`, `TahunAkademik`, dan `EvaluasiSemester` (`IPKTerkini`, `SKSKumulatifTerkini`, `ProbabilitasDO`, `KategoriRisiko`, `PrediksiIPS`, `NamaDosenWali`). Digunakan oleh `main.py` untuk melengkapi informasi `NamaDosenWali`. |
| **`dbo.vw_MonitoringKuotaKelas`** | *(Operasional Akademik)* | Memantau kapasitas kelas kuliah per tahun akademik (`DosenKoordinator`, `KuotaMaksimal`, `JumlahTerisi` dari KRS disetujui, `SisaKuota`, serta `StatusKelas`: `Tersedia` / `Penuh`). |

---

### 3. Stored Procedures (6 SP) & Kegunaannya

| Nama Stored Procedure | Parameter | Kegunaan & Alur Bisnis |
| :--- | :--- | :--- |
| **`dbo.sp_AjukanDetailKRS`** | `@IDKRS INT`, `@IDKelas INT` | Menangani pengajuan mata kuliah pada KRS dengan validasi berlapis: memastikan `IDKRS` & `IDKelas` valid, mengecek sisa kuota kelas (menghitung KRS `Diajukan` & `Disetujui`), memeriksa kelulusan mata kuliah prasyarat kurikulum (`KodeMKPrasyarat`), dan menentukan otomatis `StatusPengambilan` (`Baru` atau `Mengulang`). |
| **`dbo.sp_HitungNilaiAkhirKelas`** | `@IDKelas INT` | Memvalidasi total bobot komponen kelas tepat 100% menggunakan `dbo.fn_CekTotalBobotKelas(@IDKelas)`, menghitung `NilaiAkhir` berbobot dari `DetailPenilaian * (Bobot / 100.0)`, lalu mengisi `NilaiHuruf` (`fn_KonversiNilaiHuruf`), `BobotMutu` (`fn_HitungBobotMutu`), dan `StatusKelulusan` pada tabel `Penilaian`. |
| **`dbo.sp_ProsesEvaluasiSemester`** | `@IDTahunAkademik INT` | Mengagregasi seluruh KRS berstatus `Disetujui` pada tahun akademik terkait untuk menghitung `SKSSemester`, `IPS`, `SKSKumulatif`, `IPK`, `JumlahMKTidakLulus`, dan `StatusEvaluasi`, lalu menyimpannya ke tabel `EvaluasiSemester`. |
| **`dbo.sp_UbahStatusAkademikMahasiswa`** | `@NIM`, `@IDTahunAkademik`, `@StatusBaru`, `@Keterangan = NULL` | Mengubah `StatusAkademik` (dan mengisi `TanggalLulus` otomatis jika statusnya `'Lulus'`) pada tabel `Mahasiswa` sekaligus mencatat riwayatnya ke `RiwayatStatusAkademik` secara atomik (`BEGIN TRANSACTION` / `COMMIT` / `ROLLBACK`). |
| **`dbo.sp_EkstrakDatasetML_BySemester`** | `@BatasSemesterKe INT`, `@HanyaDataTraining BIT = 1` | Mengekstrak fitur dari `dbo.vw_DatasetML_PrediksiKelulusan` hingga batas semester tertentu ditambah fitur turunan `TrenPerubahanIPS` menggunakan *window function* `LAG()`. **Dipanggil langsung secara eksplisit di `backend/main.py`** via `DB_SP_EKSTRAK_ML`: `@HanyaDataTraining = 1` untuk data historis berlabel (*training/testing*) dan `@HanyaDataTraining = 0` untuk data mahasiswa aktif/cuti (*inferensi*). |
| **`dbo.sp_JalankanSiklusAkhirSemester`** | `@IDTahunAkademik INT`, `@BatasSemesterML INT = 4` | **Master Orkestrator Akhir Semester.** Menyatukan rangkaian proses penutupan semester secara berurutan (melakukan *looping cursor* kelas dengan bobot 100% untuk menjalankan `sp_HitungNilaiAkhirKelas`, dilanjutkan `sp_ProsesEvaluasiSemester`, pembaruan status kelulusan, hingga kesiapan ekstraksi dataset ML). |

---

### 4. Triggers (5 Trigger) & Kegunaannya

| Nama Trigger | Tabel & Event | Kegunaan & Aturan Bisnis |
| :--- | :--- | :--- |
| **`dbo.trg_AutoCreatePenilaian`** | `dbo.DetailKRS` (`AFTER INSERT`) | Secara otomatis membuat baris header awal di tabel `dbo.Penilaian` (default `NilaiAkhir = 0.00`, `NilaiHuruf = 'E'`, `BobotMutu = 0.00`, `PersentaseKehadiran = 0.00`, `StatusKelulusan = 'Tidak Lulus'`) setiap kali baris baru masuk ke `DetailKRS` jika belum ada. |
| **`dbo.trg_ValidasiBatasSKS_KRS`** | `dbo.DetailKRS` (`AFTER INSERT, UPDATE`) | Menjaga aturan akademik agar total pengambilan SKS dalam satu `IDKRS` tidak melebihi batas maksimal **24 SKS**. Jika melebihi, transaksi langsung dibatalkan (`RAISERROR` + `ROLLBACK TRANSACTION`). |
| **`dbo.trg_ValidasiTotalBobotKomponen`** | `dbo.KomponenKelas` (`AFTER INSERT, UPDATE`) | Mencegah total `SUM(Bobot)` komponen penilaian dalam satu kelas melebihi **100.00%**. Jika melebihi, transaksi di-`ROLLBACK`. |
| **`dbo.trg_KomponenKelas_MaxBobot`** | `dbo.KomponenKelas` (`AFTER INSERT, UPDATE`) | Validasi tahap awal untuk memastikan total bobot komponen penilaian pada satu kelas tidak lebih dari `100` *(fungsionalitasnya sejalan dengan `trg_ValidasiTotalBobotKomponen`)*. |
| **`dbo.trg_CatatRiwayatStatusOtomatis`** | `dbo.Mahasiswa` (`AFTER UPDATE`) | Mendeteksi perubahan pada kolom `StatusAkademik` (`IF UPDATE(StatusAkademik)`). Jika status berubah, otomatis menyisipkan catatan audit trail (`StatusLama -> StatusBaru`) ke `dbo.RiwayatStatusAkademik` pada tahun akademik yang sedang aktif (`IsAktif = 1`). |

---

### 5. Scalar Functions (5 Function) & Kegunaannya

| Nama Function | Parameter & Return | Kegunaan |
| :--- | :--- | :--- |
| **`dbo.fn_KonversiNilaiHuruf`** | `(@NilaiAkhir DECIMAL(5,2))` → `VARCHAR(2)` | Mengonversi skor nilai akhir (0–100) ke nilai huruf: `>= 80: A`, `>= 73: B+`, `>= 67: B`, `>= 61: C+`, `>= 55: C`, `>= 41: D`, `< 41: E`. |
| **`dbo.fn_HitungBobotMutu`** | `(@NilaiHuruf VARCHAR(2))` → `DECIMAL(3,2)` | Mengonversi nilai huruf ke bobot mutu IPS/IPK: `A = 4.00`, `B+ = 3.50`, `B = 3.00`, `C+ = 2.50`, `C = 2.00`, `D = 1.00`, lainnya `0.00`. |
| **`dbo.fn_CekTotalBobotKelas`** | `(@IDKelas INT)` → `BIT` | Memeriksa apakah total bobot komponen penilaian pada suatu kelas tepat `100.00%` (`1` = valid, `0` = belum 100%). Digunakan oleh `sp_HitungNilaiAkhirKelas` dan `sp_JalankanSiklusAkhirSemester`. |
| **`dbo.fn_TotalBobotKelas`** | `(@IDKelas INT)` → `DECIMAL(6,2)` | Mengembalikan nilai angka total penjumlahan bobot komponen (`SUM(Bobot)`) yang sudah terdaftar pada suatu kelas. |
| **`dbo.fn_HitungSKSKumulatifLulus`** | `(@NIM VARCHAR(15), @NomorUrutTA INT)` → `INT` | Menghitung total SKS mata kuliah yang sudah berstatus `'Lulus'` dari seluruh KRS berstatus `'Disetujui'` sampai nomor urut tahun akademik tertentu. |

---

## Pipeline Machine Learning (`RandomForestClassifier`)

Di dalam `backend/main.py`, model **Random Forest (`scikit-learn`)** dilatih langsung dari data historis SQL Server saat server menyala (*startup warmup* + *in-memory cache*):

- **Sumber Data**: Stored Procedure `dbo.sp_EkstrakDatasetML_BySemester` (yang membaca `dbo.vw_DatasetML_PrediksiKelulusan` + menghitung `TrenPerubahanIPS`) digabung dengan `dbo.vw_TranskripNilaiMahasiswa` dan `dbo.vw_DashboardEarlyWarningDO` (seluruhnya dikonfigurasi lewat `backend/.env`).
- **Fitur Input (17 Fitur Akademik & Demografis)**:
  `F1_KodeProgramStudi`, `F3_JenisKelamin`, `F4_UsiaSaatMasuk`, `F5_JalurMasuk`, `F6_NilaiSeleksiMasuk`, `F7_IPS`, `F8_IPK`, `F9_SKSKumulatif`, `F10_JumlahMKTidakLulus`, `F11_RataRataNilaiAkhir`, `F12_SKSSemester`, `F13_JumlahMKMengulang`, `F14_RataRataKehadiran`, `F15_TotalSemesterCuti`, `F16_SemesterKe`, `F17_RasioSKSKurikulum`, `F18_TrenPerubahanIPS`.
  *(Catatan: `Angkatan` tidak dimasukkan sebagai fitur split agar tidak terjadi kebocoran temporal pada mahasiswa angkatan baru yang belum lulus).*
- **Kelas Target (`TargetKelulusan`)**: `Lulus Tepat Waktu`, `Lulus Terlambat`, `DO`.
- **Evaluasi Model**: *Stratified train-test split* `80% / 20%` (`random_state=42`, `n_estimators=200`) yang menghasilkan metrik **Test Accuracy**, **DO Recall**, **Confusion Matrix 3x3**, dan **Top 8 Feature Importance** secara dinamis untuk ditampilkan di dashboard.

---

## Daftar Endpoint API Backend

| Method & Endpoint | Deskripsi |
| :--- | :--- |
| `GET /api/health` | Mengecek koneksi aktif ke SQL Server (`SELECT DB_NAME()`) dan mengembalikan daftar view yang sedang dipakai dari `.env`. |
| `GET /api/students` | Mengembalikan daftar mahasiswa (evaluasi semester terbaru, diurutkan mahasiswa aktif paling atas), probabilitas prediksi Random Forest (`mlPred`), serta objek `mlAnalytics` (akurasi, DO recall, confusion matrix, feature importance). Tambahkan `?refresh=true` untuk memuat ulang data SQL & melatih ulang model. |
| `POST /api/simulate` | Menerima parameter simulasi (*prodi, jalur, ipk, ips, hadir, rataNilai, sks, sem, mkGagal, cuti*) dari tab **Simulator What-If** dan mengembalikan probabilitas kelas dari model Random Forest secara *real-time*. |

---

## Panduan Instalasi & Cara Menjalankan

### 1. Prasyarat
- **SQL Server** (misal `localhost\SQLEXPRESS`) dengan database `SistemAkademik` beserta seluruh tabel, view, SP, trigger, dan function sudah terpasang.
- **ODBC Driver 17 for SQL Server** (atau versi 18) terinstal di Windows.
- **Python 3.10+**.

### 2. Instalasi Dependensi Backend
```powershell
cd backend
pip install -r requirements.txt
```

### 3. Konfigurasi `backend/.env`
Sesuaikan isi `backend/.env` dengan koneksi SQL Server dan nama View kamu:
```env
DB_DRIVER=ODBC Driver 17 for SQL Server
DB_SERVER=localhost\SQLEXPRESS
DB_DATABASE=SistemAkademik
DB_USERNAME=
DB_PASSWORD=
DB_TRUSTED_CONNECTION=yes
DB_VIEW_DATASET=dbo.vw_DatasetML_PrediksiKelulusan
DB_VIEW_TRANSKRIP=dbo.vw_TranskripNilaiMahasiswa
DB_VIEW_EARLY_WARNING=dbo.vw_DashboardEarlyWarningDO
DB_SP_EKSTRAK_ML=dbo.sp_EkstrakDatasetML_BySemester
```
*(Jika menggunakan SQL Server Authentication seperti user `sa`, ubah `DB_TRUSTED_CONNECTION=no` lalu isi `DB_USERNAME` dan `DB_PASSWORD`.)*

### 4. Jalankan Server FastAPI
```powershell
cd backend
uvicorn main:app --reload --host 127.0.0.1 --port 8000
```
Tunggu hingga muncul `Application startup complete.` di terminal (saat startup pertama, backend akan menarik data dari View SQL dan melatih model Random Forest ke *cache* memori).

### 5. Verifikasi & Buka Dashboard
1. Cek koneksi API di browser: `http://127.0.0.1:8000/api/health`
2. Buka file dashboard di browser:
   `frontend/siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html`

---

## Fitur Dashboard Frontend

1. **Dashboard & Personalized Summary Report**:
   - 4 Kartu KPI dinamis (Total Mahasiswa, % Lulus Tepat Waktu, % Potensi Terlambat, % Risiko DO).
   - Pencarian NIM/Nama serta filter berdasarkan **Program Studi (`TI`, `SI`, `MN`)** dan **Status Prediksi ML**.
   - Panel **Personalized Summary Report** berisi probabilitas 3 kelas, estimasi timeline kelulusan, progres SKS (target 144 SKS), rekomendasi tindakan personal, dan tombol **Cetak**.
2. **Simulator Prediksi (What-If Analysis)**:
   - Slider interaktif untuk mengubah IPK, IPS, Kehadiran, Nilai Akhir, SKS, Semester, MK Gagal, dan Cuti, plus 3 tombol *Preset Cepat* (`Mahasiswa Rajin`, `Terancam Terlambat`, `Risiko Kritis DO`) yang langsung menembak `POST /api/simulate`.
3. **Analitik ML & Arsitektur SQL**:
   - **Scatter Plot Interaktif** (Kehadiran vs IPK dengan garis batas kehadiran 75% dan batas DO IPK 2.00).
   - **Confusion Matrix 3x3** hasil evaluasi data *test* asli dari SQL Server.
   - **Top 8 Feature Importance** langsung dari `feature_importances_` Random Forest.
   - Ringkasan arsitektur skema database `SistemAkademik`.
