# SIAKAD — Sistem Informasi Akademik Terintegrasi

SIAKAD adalah sistem informasi akademik berbasis web untuk mengelola data akademik, KRS, penilaian, evaluasi studi, serta menyediakan prediksi risiko kelulusan mahasiswa menggunakan Machine Learning Random Forest.

## Anggota Kelompok
1. Theodore Edbert Suryo — 2572002
2. Deven Gerrard Kartamihardja — 2572004
3. Justin Gabriel Kristianto — 2572011

---

## 1.1 Latar Belakang

Pengelolaan aktivitas akademik melibatkan data yang saling berhubungan, mulai dari data mahasiswa, kurikulum, mata kuliah, KRS, kelas, dosen, penilaian, hingga evaluasi hasil studi. Apabila data tersebut dikelola secara terpisah, proses pemantauan perkembangan akademik dan identifikasi mahasiswa yang mengalami kesulitan studi dapat menjadi kurang efektif.

SIAKAD dikembangkan untuk mengintegrasikan proses tersebut ke dalam satu sistem. Sistem menggunakan Microsoft SQL Server sebagai pusat penyimpanan dan pengolahan data, FastAPI sebagai layanan backend, serta antarmuka web berdasarkan peran pengguna. Selain mendukung kegiatan akademik operasional, sistem mengintegrasikan model Machine Learning untuk memperkirakan kategori kelulusan mahasiswa dan membantu pihak akademik melakukan pemantauan dini.

## 1.2 Deskripsi Sistem

SIAKAD merupakan aplikasi web terintegrasi yang memiliki tiga kelompok fungsi utama:

1. **Pengelolaan akademik:** pengelolaan data master, periode akademik, kelas, KRS, komponen penilaian, nilai, evaluasi semester, dan riwayat status akademik.
2. **Portal berbasis role:** menyediakan akses dan data yang berbeda untuk Admin, Dosen, dan Mahasiswa. Pembatasan akses dilakukan di backend menggunakan token Bearer dan pemeriksaan role.
3. **Prediksi dan analitik akademik:** membangun model `RandomForestClassifier` dari data historis SQL Server untuk memprediksi `Lulus Tepat Waktu`, `Lulus Terlambat`, atau `DO`, menampilkan probabilitas prediksi, analitik model, dan simulasi What-If untuk admin.

Komponen aplikasi pada repository saat ini berada di dalam folder `database/`. Walaupun nama folder tersebut adalah `database`, folder ini juga memuat backend FastAPI, modul autentikasi, route portal, dan halaman frontend.

## 1.3 Tujuan

- Mengintegrasikan data akademik dalam satu basis data relasional.
- Membantu proses pengajuan dan pengelolaan Kartu Rencana Studi (KRS).
- Mendukung pengelolaan kelas, dosen pengampu, komponen penilaian, dan nilai mahasiswa.
- Mengotomatisasi validasi aturan akademik melalui constraint, trigger, function, dan stored procedure.
- Menyediakan rekap IPS, IPK, SKS semester, SKS kumulatif, dan status evaluasi akademik.
- Menyediakan informasi prediksi kelulusan dan indikator risiko sebagai bahan pendukung pemantauan akademik.
- Membatasi akses informasi dan operasi berdasarkan role Admin, Dosen, dan Mahasiswa.

## 1.4 Ruang Lingkup Pengguna

| Role | Ruang lingkup akses |
|---|---|
| **Admin** | Mengakses dashboard prediksi, daftar mahasiswa dan analitik ML, simulasi What-If, opsi data operasional, serta menjalankan proses administratif melalui Stored Procedure. Admin juga memperoleh ringkasan data pada portal admin. |
| **Dosen** | Melihat profil dan kelas yang diampu, melihat peserta serta detail nilai kelas yang menjadi tanggung jawabnya, menyimpan nilai komponen dan kehadiran, serta menghitung nilai akhir kelas. Backend memfilter kelas berdasarkan identitas dosen pada sesi. |
| **Mahasiswa** | Melihat profil dan ringkasan akademik sendiri, kurikulum dan mata kuliah yang dapat diambil, informasi batas SKS berdasarkan IPK, KRS dan riwayat akademik sendiri, serta mengajukan kelas ke KRS. Data dibatasi berdasarkan NIM pada sesi. |

## 1.5 Arsitektur Sistem

### Gambaran arsitektur

```text
Pengguna
  ├── Admin
  ├── Dosen
  └── Mahasiswa
        |
        v
Frontend Web (HTML, CSS, JavaScript)
  ├── siakad_portal_fixed.html
  ├── siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html
  ├── siakad_dosen_dashboard.html
  └── siakad_mahasiswa_dashboard.html
        |
        | HTTP / JSON + Bearer Token
        v
FastAPI Backend (database/main.py)
  ├── Penyajian halaman web
  ├── Authentication Router (auth_routes.py)
  ├── Role Portal Router (portal_routes.py)
  ├── Endpoint akademik dan operasional
  └── Machine Learning Pipeline (scikit-learn)
        |
        | pyodbc + ODBC Driver 17 for SQL Server
        v
Microsoft SQL Server — SistemAkademik
  ├── 20 tabel (19 tabel akademik + AppUser)
  ├── 3 view yang dikonfigurasi untuk pipeline API
  ├── Stored Procedure operasional + ekstraksi ML
  ├── 5 trigger
  └── 5 scalar function
```

### Penjelasan lapisan

1. **Frontend:** halaman HTML berkomunikasi dengan backend menggunakan HTTP dan pertukaran data JSON. Halaman portal mengarahkan pengguna ke dashboard sesuai role.
2. **Backend FastAPI:** `database/main.py` menjadi aplikasi utama. Backend memuat router autentikasi dan portal, mengelola koneksi SQL Server, menyediakan endpoint API, dan menjalankan pipeline ML.
3. **Autentikasi dan otorisasi:** `auth_routes.py` memproses login, pemeriksaan identitas, dan logout. `auth.py` mengelola sesi Bearer Token serta dependency `require_roles`. `portal_routes.py` menerapkan pembatasan berdasarkan role dan identitas NIM/IDDosen.
4. **Database:** SQL Server menyimpan data operasional. Aturan integritas dan proses bisnis dijalankan sedekat mungkin dengan data melalui constraint, trigger, function, dan stored procedure.
5. **Machine Learning:** backend mengambil data melalui Stored Procedure ekstraksi dan tiga view yang dikonfigurasi, melatih model Random Forest, menyimpan model aktif di cache memori proses, lalu menyediakan prediksi untuk dashboard dan simulasi.

### Alur data utama

- **Alur KRS:** Mahasiswa mengajukan kelas → backend memvalidasi identitas dan menjalankan `sp_AjukanDetailKRS` → SQL Server memeriksa prasyarat/kuota dan trigger memvalidasi batas SKS serta membuat header penilaian.
- **Alur penilaian:** Dosen menyimpan nilai komponen dan kehadiran → `sp_SimpanNilaiKomponenMahasiswa` melakukan validasi dan UPSERT → dosen menjalankan perhitungan nilai akhir kelas → function mengonversi nilai dan bobot mutu.
- **Alur evaluasi:** Admin menjalankan evaluasi semester atau siklus akhir semester → sistem menghitung IPS, IPK, SKS kumulatif, status evaluasi, dan status kelulusan yang memenuhi ketentuan.
- **Alur prediksi:** backend mengekstrak data berlabel dan data aktif/cuti → preprocessing fitur → training dan evaluasi Random Forest → prediksi probabilitas untuk data mahasiswa terbaru → dashboard menampilkan hasil.

## 1.6 Struktur Folder Project

Struktur berikut disesuaikan dengan isi branch `main` repository pada saat dokumentasi disusun.

```text
sistem-pengelolaan-akademik/
├── README.md
└── database/
    ├── .env
    ├── LOGIN_SETUP.md
    ├── MAIN_INTEGRATION.md
    ├── auth.py
    ├── auth_routes.py
    ├── ddl.sql
    ├── hash.py
    ├── main.py
    ├── main_auth_patch.py
    ├── portal_routes.py
    ├── requirements.txt
    ├── siakad_portal_fixed.html
    ├── siakad_dosen_dashboard.html
    ├── siakad_mahasiswa_dashboard.html
    ├── siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html
    ├── __pycache__/
    └── dummy/
        ├── 00_Jalankan_Semua.sql
        ├── 01_CreateTables.sql
        ├── 02_Data_Master.sql
        ├── 03_Data_Kelas.sql
        ├── 04_Data_KRS_Penilaian.sql
        ├── 05_Data_DetailPenilaian.sql
        ├── 06_Data_Riwayat_Evaluasi.sql
        ├── 07_Validasi.sql
        ├── 08_Create_View.sql
        ├── 09_Create_Function.sql
        ├── 10_Create_Trigger.sql
        ├── 11_Create_Stored_Procedure.sql
        ├── 12_Testing.sql
        ├── README.txt
        ├── dashboard.py
        ├── main.py
        ├── train_and_predict.py
        ├── siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html
        └── __pycache__/
```

**Keterangan folder dan file:**

- `database/main.py`: aplikasi FastAPI utama, endpoint API, koneksi SQL Server, serta pipeline Random Forest.
- `database/auth.py`: verifikasi password, pembuatan dan validasi sesi, serta pemeriksaan role.
- `database/auth_routes.py`: endpoint login, informasi akun aktif, dan logout.
- `database/portal_routes.py`: endpoint data dan tindakan untuk portal Admin, Dosen, dan Mahasiswa.
- `database/ddl.sql`: pembuatan database dan tabel tambahan `AppUser` untuk akun aplikasi.
- `database/dummy/`: skrip pembentukan tabel, data contoh, view, function, trigger, stored procedure, validasi, dan pengujian.
- File HTML: antarmuka portal umum, dashboard admin/prediksi, dashboard dosen, dan dashboard mahasiswa.
- `database/.env`: konfigurasi koneksi SQL Server serta nama view dan stored procedure yang dipanggil backend.
- `requirements.txt`: daftar dependensi Python.
- `__pycache__/`: cache bytecode Python yang dibuat otomatis; bukan source code utama.

---

# 2. Daftar Entitas

Database `SistemAkademik` memiliki **20 tabel**, yaitu **19 tabel akademik inti** dan **1 tabel akun aplikasi (`AppUser`)**. Untuk memudahkan pemahaman proses bisnis, entitas dikelompokkan ke dalam **6 alur/fungsi data**:

| Kelompok alur | Jumlah tabel | Entitas |
|---|---:|---|
| A. Data master dan kurikulum | 6 | `ProgramStudi`, `Dosen`, `Mahasiswa`, `MataKuliah`, `Kurikulum`, `KurikulumDetail` |
| B. Periode akademik dan KRS | 5 | `TahunAkademik`, `KelasKuliah`, `DosenPengampu`, `KRS`, `DetailKRS` |
| C. Penilaian | 4 | `KomponenPenilaian`, `KomponenKelas`, `Penilaian`, `DetailPenilaian` |
| D. Evaluasi dan riwayat akademik | 2 | `EvaluasiSemester`, `RiwayatStatusAkademik` |
| E. Machine Learning | 2 | `ModelML`, `HasilPrediksi` |
| F. Akun dan autentikasi | 1 | `AppUser` |
| **Total** | **20** | **20 entitas** |

## 2.1 Daftar Entitas (Daftar Tabel)

Atribut di bawah merangkum kolom yang didefinisikan pada skrip pembuatan tabel. Tipe data dan constraint lengkap tetap mengacu pada `database/dummy/01_CreateTables.sql` dan `database/ddl.sql`.

### A. Data Master dan Kurikulum

#### 1. Tabel `ProgramStudi`

| Attribute | Fungsi |
|---|---|
| `IDProgramStudi` (PK) | Identitas unik program studi. |
| `KodeProgramStudi` | Kode singkat program studi. |
| `NamaProgramStudi` | Nama lengkap program studi. |
| `Jenjang` | Jenjang pendidikan (D3/S1/S2/S3). |
| `Fakultas` | Nama fakultas yang menaungi program studi. |

**Fungsi entitas:** Menyimpan data induk program studi dan menjadi referensi bagi data dosen, mahasiswa, dan kurikulum.

---

#### 2. Tabel `Dosen`

| Attribute | Fungsi |
|---|---|
| `IDDosen` (PK) | Identitas unik dosen. |
| `NIDN` | Nomor Induk Dosen Nasional; bersifat unik. |
| `NamaDosen` | Nama dosen. |
| `IDProgramStudi` (FK) | Program studi tempat dosen terdaftar. |
| `StatusDosen` | Status dosen, misalnya Aktif atau Tidak Aktif. |

**Fungsi entitas:** Menyimpan identitas dosen, menghubungkannya dengan program studi, dan menjadi referensi dosen wali maupun dosen pengampu kelas.

---

#### 3. Tabel `Mahasiswa`

| Attribute | Fungsi |
|---|---|
| `NIM` (PK) | Nomor Induk Mahasiswa. |
| `NamaMahasiswa` | Nama lengkap mahasiswa. |
| `IDProgramStudi` (FK) | Program studi mahasiswa. |
| `IDKurikulum` (FK) | Kurikulum yang berlaku bagi mahasiswa. |
| `IDDosenWali` (FK, nullable) | Dosen wali mahasiswa. |
| `Angkatan` | Tahun angkatan mahasiswa. |
| `JenisKelamin` | Jenis kelamin dengan kode L/P. |
| `TanggalLahir` | Tanggal lahir; digunakan untuk memperoleh usia saat masuk pada dataset. |
| `JalurMasuk` | Jalur penerimaan mahasiswa. |
| `NilaiSeleksiMasuk` | Nilai seleksi masuk jika tersedia. |
| `StatusAkademik` | Status Aktif, Cuti, Lulus, DO, atau Mengundurkan Diri. |
| `TanggalLulus` | Tanggal kelulusan; terisi ketika status Lulus. |

**Fungsi entitas:** Menjadi entitas pusat yang menyimpan identitas dan status mahasiswa serta menghubungkan mahasiswa dengan program studi, kurikulum, dosen wali, KRS, penilaian, evaluasi, dan prediksi.

---

#### 4. Tabel `MataKuliah`

| Attribute | Fungsi |
|---|---|
| `KodeMK` (PK) | Kode unik mata kuliah. |
| `NamaMK` | Nama mata kuliah. |
| `SKS` | Bobot Satuan Kredit Semester. |
| `JenisMK` | Jenis mata kuliah: Teori, Praktikum, atau Tugas Akhir. |

**Fungsi entitas:** Menyimpan katalog mata kuliah yang digunakan kurikulum dan pembukaan kelas kuliah.

---

#### 5. Tabel `Kurikulum`

| Attribute | Fungsi |
|---|---|
| `IDKurikulum` (PK) | Identitas unik kurikulum. |
| `IDProgramStudi` (FK) | Program studi pemilik kurikulum. |
| `NamaKurikulum` | Nama kurikulum. |
| `TahunBerlaku` | Tahun mulai berlakunya kurikulum. |
| `TotalSKSLulus` | Total SKS minimum untuk memenuhi kelulusan. |
| `MinIPKLulus` | IPK minimum kelulusan. |
| `MasaStudiNormal` | Durasi studi normal. |
| `MaksMasaStudi` | Batas maksimal masa studi. |
| `IsAktif` | Penanda kurikulum aktif. |

**Fungsi entitas:** Menyimpan aturan akademik dan syarat kelulusan yang digunakan dalam evaluasi serta penentuan kelulusan mahasiswa.

---

#### 6. Tabel `KurikulumDetail`

| Attribute | Fungsi |
|---|---|
| `IDKurikulumDetail` (PK) | Identitas baris detail kurikulum. |
| `IDKurikulum` (FK) | Kurikulum yang memuat mata kuliah. |
| `KodeMK` (FK) | Mata kuliah yang dipetakan. |
| `SemesterAnjuran` | Semester rekomendasi pengambilan mata kuliah. |
| `SifatMK` | Sifat mata kuliah: Wajib atau Pilihan. |
| `KodeMKPrasyarat` (FK, nullable) | Mata kuliah prasyarat jika ada. |

**Fungsi entitas:** Memetakan mata kuliah ke kurikulum, menentukan semester anjuran dan sifat mata kuliah, serta menyediakan informasi prasyarat untuk validasi pengajuan KRS.

---

### B. Periode Akademik dan KRS

#### 7. Tabel `TahunAkademik`

| Attribute | Fungsi |
|---|---|
| `IDTahunAkademik` (PK) | Identitas periode akademik. |
| `TahunAjaran` | Tahun ajaran, misalnya 2026/2027. |
| `Semester` | Semester Ganjil, Genap, atau Pendek. |
| `NomorUrut` | Urutan kronologis periode akademik. |
| `TanggalMulai` | Tanggal mulai periode. |
| `TanggalSelesai` | Tanggal akhir periode. |
| `IsAktif` | Penanda periode akademik aktif. |

**Fungsi entitas:** Menjadi referensi periode untuk kelas, KRS, evaluasi, riwayat status, dan hasil prediksi.

---

#### 8. Tabel `KelasKuliah`

| Attribute | Fungsi |
|---|---|
| `IDKelas` (PK) | Identitas unik kelas kuliah. |
| `KodeMK` (FK) | Mata kuliah yang dibuka. |
| `IDTahunAkademik` (FK) | Periode pembukaan kelas. |
| `NamaKelas` | Nama atau kode paralel kelas. |
| `Kuota` | Kapasitas maksimum peserta kelas. |

**Fungsi entitas:** Menyimpan penawaran kelas pada suatu periode akademik beserta kapasitasnya. Kelas menjadi objek yang dipilih mahasiswa pada KRS.

---

#### 9. Tabel `DosenPengampu`

| Attribute | Fungsi |
|---|---|
| `IDPengampu` (PK) | Identitas penugasan dosen. |
| `IDKelas` (FK) | Kelas yang diajar. |
| `IDDosen` (FK) | Dosen yang ditugaskan. |
| `PeranDosen` | Peran dosen: Koordinator atau Anggota. |

**Fungsi entitas:** Menghubungkan dosen dengan kelas kuliah dan menentukan dosen yang berhak mengakses data kelas serta melakukan aktivitas penilaian sesuai penugasan.

---

#### 10. Tabel `KRS`

| Attribute | Fungsi |
|---|---|
| `IDKRS` (PK) | Identitas dokumen KRS. |
| `NIM` (FK) | Mahasiswa pemilik KRS. |
| `IDTahunAkademik` (FK) | Periode akademik KRS. |
| `SemesterKe` | Semester studi mahasiswa. |
| `TanggalPengisian` | Tanggal pengisian KRS. |
| `StatusKRS` | Status Diajukan, Disetujui, atau Ditolak. |

**Fungsi entitas:** Menjadi header pengambilan mata kuliah mahasiswa untuk satu periode akademik.

---

#### 11. Tabel `DetailKRS`

| Attribute | Fungsi |
|---|---|
| `IDDetailKRS` (PK) | Identitas detail pengambilan mata kuliah. |
| `IDKRS` (FK) | Dokumen KRS induk. |
| `IDKelas` (FK) | Kelas yang dipilih mahasiswa. |
| `StatusPengambilan` | Status Baru, Mengulang, atau Perbaikan. |

**Fungsi entitas:** Menyimpan daftar kelas yang diambil pada satu KRS. Baris baru pada tabel ini juga menjadi pemicu otomatis pembuatan header penilaian melalui trigger.

---

### C. Penilaian

#### 12. Tabel `KomponenPenilaian`

| Attribute | Fungsi |
|---|---|
| `IDKomponen` (PK) | Identitas komponen penilaian. |
| `NamaKomponen` | Nama komponen, misalnya Tugas, UTS, UAS, atau Praktikum. |

**Fungsi entitas:** Menyimpan daftar jenis komponen penilaian yang dapat digunakan pada kelas.

---

#### 13. Tabel `KomponenKelas`

| Attribute | Fungsi |
|---|---|
| `IDKomponenKelas` (PK) | Identitas komponen penilaian pada kelas tertentu. |
| `IDKelas` (FK) | Kelas tempat komponen diterapkan. |
| `IDKomponen` (FK) | Jenis komponen penilaian. |
| `Bobot` | Persentase kontribusi komponen terhadap nilai akhir. |

**Fungsi entitas:** Mengatur komponen dan bobot penilaian untuk setiap kelas. Total bobot komponen satu kelas harus tepat 100% sebelum nilai akhir dihitung; trigger mencegah total melampaui 100%.

---

#### 14. Tabel `Penilaian`

| Attribute | Fungsi |
|---|---|
| `IDPenilaian` (PK) | Identitas rekap penilaian mahasiswa. |
| `IDDetailKRS` (FK, unique) | Detail KRS yang dinilai. |
| `NilaiAkhir` | Nilai akhir numerik mahasiswa. |
| `NilaiHuruf` | Nilai huruf mutu. |
| `BobotMutu` | Bobot mutu numerik untuk perhitungan IPS/IPK. |
| `PersentaseKehadiran` | Persentase kehadiran mahasiswa. |
| `StatusKelulusan` | Status Lulus atau Tidak Lulus untuk mata kuliah. |

**Fungsi entitas:** Menyimpan hasil rekap penilaian per mata kuliah yang diambil mahasiswa. Data ini menjadi dasar transkrip, evaluasi semester, dan sebagian fitur prediksi.

---

#### 15. Tabel `DetailPenilaian`

| Attribute | Fungsi |
|---|---|
| `IDDetailPenilaian` (PK) | Identitas detail nilai komponen. |
| `IDPenilaian` (FK) | Rekap penilaian mahasiswa. |
| `IDKomponenKelas` (FK) | Komponen dan bobot pada kelas. |
| `Nilai` | Nilai mahasiswa pada komponen tersebut (0–100). |

**Fungsi entitas:** Menyimpan nilai mentah tiap komponen penilaian. Nilai-nilai ini dikalikan dengan bobot komponen untuk menghasilkan nilai akhir.

---

### D. Evaluasi dan Riwayat Akademik

#### 16. Tabel `EvaluasiSemester`

| Attribute | Fungsi |
|---|---|
| `IDEvaluasi` (PK) | Identitas evaluasi semester. |
| `NIM` (FK) | Mahasiswa yang dievaluasi. |
| `IDTahunAkademik` (FK) | Periode evaluasi. |
| `SemesterKe` | Semester studi mahasiswa saat evaluasi. |
| `SKSSemester` | Total SKS yang diambil pada semester tersebut. |
| `SKSKumulatif` | Total SKS mata kuliah yang telah lulus secara kumulatif. |
| `IPS` | Indeks Prestasi Semester. |
| `IPK` | Indeks Prestasi Kumulatif. |
| `JumlahMKTidakLulus` | Jumlah mata kuliah tidak lulus. |
| `StatusEvaluasi` | Normal, Peringatan, atau Terancam DO. |
| `TanggalEvaluasi` | Tanggal evaluasi dilakukan. |

**Fungsi entitas:** Menyimpan hasil rekap akademik per mahasiswa dan periode. Data menjadi sumber penting bagi dashboard akademik dan dataset Machine Learning.

---

#### 17. Tabel `RiwayatStatusAkademik`

| Attribute | Fungsi |
|---|---|
| `IDRiwayat` (PK) | Identitas riwayat perubahan status. |
| `NIM` (FK) | Mahasiswa terkait. |
| `IDTahunAkademik` (FK) | Periode perubahan status. |
| `StatusAkademik` | Status yang dicatat. |
| `TanggalPerubahan` | Tanggal perubahan status. |
| `Keterangan` | Catatan tambahan perubahan status. |

**Fungsi entitas:** Menyediakan audit trail status akademik mahasiswa, termasuk status cuti yang dapat dihitung sebagai fitur pada dataset prediksi.

---

### E. Machine Learning

#### 18. Tabel `ModelML`

| Attribute | Fungsi |
|---|---|
| `IDModel` (PK) | Identitas model ML. |
| `NamaModel` | Nama model yang digunakan. |
| `Target` | Target prediksi sesuai domain yang ditentukan tabel. |
| `Versi` | Versi model. |
| `Akurasi` | Nilai akurasi model jika disimpan. |
| `TanggalLatih` | Tanggal pelatihan model. |

**Fungsi entitas:** Menyimpan metadata model Machine Learning untuk pencatatan versi dan metrik model, terutama pada alur prediksi batch yang menyimpan hasil ke database.

---

#### 19. Tabel `HasilPrediksi`

| Attribute | Fungsi |
|---|---|
| `IDPrediksi` (PK) | Identitas hasil prediksi. |
| `NIM` (FK) | Mahasiswa yang diprediksi. |
| `IDTahunAkademik` (FK) | Periode prediksi. |
| `IDModel` (FK) | Model yang menghasilkan prediksi. |
| `ProbabilitasDO` | Probabilitas risiko DO dalam rentang 0–1. |
| `KategoriRisiko` | Kategori Rendah, Sedang, atau Tinggi. |
| `PrediksiIPS` | Estimasi IPS. |
| `TanggalPrediksi` | Waktu prediksi dibuat. |

**Fungsi entitas:** Menyimpan hasil prediksi batch beserta probabilitas risiko dan model yang digunakan. View Early Warning menggabungkan data ini dengan profil dan evaluasi mahasiswa.

---

### F. Akun dan Autentikasi

#### 20. Tabel `AppUser`

| Attribute | Fungsi |
|---|---|
| `UserID` (PK) | Identitas akun aplikasi. |
| `Username` | Nama pengguna yang unik untuk login. |
| `PasswordHash` | Representasi password tersimpan. |
| `Role` | Peran akun: admin, dosen, atau mahasiswa. |
| `NIM` (nullable) | Penghubung akun mahasiswa ke tabel Mahasiswa. |
| `IDDosen` (nullable) | Penghubung akun dosen ke tabel Dosen. |
| `IsActive` | Status aktif akun. |
| `CreatedAt` | Waktu pembuatan akun. |

**Fungsi entitas:** Menyimpan kredensial dan role pengguna aplikasi. Constraint memastikan akun mahasiswa terhubung ke NIM, akun dosen terhubung ke IDDosen, dan akun admin tidak terhubung ke keduanya.

---

# 3. Daftar Views (3 Views) dan Kegunaannya

Backend mengonsumsi tiga view berikut melalui konfigurasi `.env`. View `vw_MonitoringKuotaKelas` juga didefinisikan pada skrip SQL, tetapi tidak termasuk tiga view yang dikonfigurasi sebagai sumber pipeline ML/API utama pada `.env` saat ini.

| Nama View | Variabel `.env` | Kegunaan |
|---|---|---|
| `dbo.vw_DatasetML_PrediksiKelulusan` | `DB_VIEW_DATASET` | Dataset utama prediksi kelulusan pada tingkat mahasiswa-semester. Menggabungkan data identitas dan evaluasi akademik, termasuk prodi, angkatan, jenis kelamin, usia masuk, jalur masuk, nilai seleksi, SKS, IPS, IPK, jumlah mata kuliah tidak lulus/mengulang, kehadiran, cuti, status evaluasi, serta `TargetKelulusan`. Label target dapat bernilai `Lulus Tepat Waktu`, `Lulus Terlambat`, `DO`, atau `NULL` untuk data yang belum memiliki label akhir. |
| `dbo.vw_TranskripNilaiMahasiswa` | `DB_VIEW_TRANSKRIP` | Menyediakan informasi transkrip per mahasiswa dan mata kuliah, seperti NIM, nama mahasiswa, kode/nama mata kuliah, SKS, status pengambilan, kehadiran, nilai akhir, nilai huruf, bobot mutu, mutu SKS, dan status kelulusan. Backend menggunakannya untuk memperoleh nama mahasiswa dan menghitung rata-rata nilai akhir per NIM dan semester. |
| `dbo.vw_DashboardEarlyWarningDO` | `DB_VIEW_EARLY_WARNING` | Menggabungkan hasil prediksi tersimpan dengan data mahasiswa, program studi, dosen wali, tahun akademik, dan evaluasi semester. Menyediakan konteks seperti IPK terkini, SKS kumulatif terkini, status evaluasi, probabilitas DO, kategori risiko, prediksi IPS, versi model, dan tanggal prediksi. Backend menggunakannya antara lain untuk melengkapi nama dosen wali pada data dashboard/personalized report. |

---

# 4. Daftar Stored Procedure dan Kegunaannya

Enam Stored Procedure operasional yang dikonfigurasi pada `.env` adalah:

| Stored Procedure | Variabel `.env` | Parameter utama | Kegunaan |
|---|---|---|---|
| `dbo.sp_AjukanDetailKRS` | `DB_SP_AJUKAN_KRS` | `@IDKRS`, `@IDKelas` | Menambahkan kelas ke detail KRS. Melakukan pemeriksaan data KRS/kelas, kuota kelas, prasyarat mata kuliah, serta status pengambilan Baru/Mengulang/Perbaikan sesuai implementasi SQL. Proses insert ke `DetailKRS` dapat memicu trigger otomatis. |
| `dbo.sp_HitungNilaiAkhirKelas` | `DB_SP_HITUNG_NILAI` | `@IDKelas` | Memastikan konfigurasi bobot kelas valid (100%), menghitung nilai akhir berbobot dari nilai komponen, mengisi nilai huruf dan bobot mutu, serta menentukan status kelulusan dengan mempertimbangkan nilai dan kehadiran. |
| `dbo.sp_ProsesEvaluasiSemester` | `DB_SP_EVALUASI_SEMESTER` | `@IDTahunAkademik` | Merekap hasil KRS yang disetujui untuk menghitung SKS semester, IPS, SKS kumulatif lulus, IPK, jumlah mata kuliah tidak lulus, dan status evaluasi. Hasil disimpan atau diperbarui pada `EvaluasiSemester`. |
| `dbo.sp_UbahStatusAkademikMahasiswa` | `DB_SP_UBAH_STATUS` | `@NIM`, `@IDTahunAkademik`, `@StatusBaru`, `@Keterangan` | Memperbarui status akademik mahasiswa dan tanggal lulus bila status menjadi Lulus, serta mencatat perubahan ke riwayat status melalui mekanisme SQL. |
| `dbo.sp_JalankanSiklusAkhirSemester` | `DB_SP_SIKLUS_AKHIR` | `@IDTahunAkademik`, `@BatasSemesterML` | Orkestrator penutupan semester: memproses nilai akhir kelas dengan bobot valid, menjalankan evaluasi semester, memproses kelulusan mahasiswa yang memenuhi syarat kurikulum, lalu mengekstrak dataset training ML. |
| `dbo.sp_SimpanNilaiKomponenMahasiswa` | `DB_SP_SIMPAN_NILAI` | `@IDDetailKRS`, `@IDKomponenKelas`, `@Nilai`, `@PersentaseKehadiran` | Menyimpan atau memperbarui nilai komponen dan/atau persentase kehadiran. Memvalidasi rentang nilai, kecocokan kelas, dan keberadaan detail KRS. Perhitungan nilai akhir dilakukan terpisah melalui `sp_HitungNilaiAkhirKelas`. |

### Stored Procedure tambahan untuk pipeline Machine Learning

Selain enam SP operasional di atas, backend juga memakai satu SP ekstraksi ML:

| Stored Procedure | Variabel `.env` | Parameter | Kegunaan |
|---|---|---|---|
| `dbo.sp_EkstrakDatasetML_BySemester` | `DB_SP_EKSTRAK_ML` | `@BatasSemesterKe`, `@HanyaDataTraining` | Mengambil data dari `vw_DatasetML_PrediksiKelulusan` hingga batas semester yang ditentukan dan menghitung `TrenPerubahanIPS` menggunakan fungsi window `LAG()`. `@HanyaDataTraining = 1` mengambil data berlabel untuk training/evaluasi, sedangkan `0` mengambil data tanpa label untuk inferensi. |

---

# 5. Daftar Triggers dan Kegunaannya

Trigger berjalan otomatis di SQL Server ketika terjadi operasi `INSERT` atau `UPDATE` pada tabel pemicunya. Trigger tidak perlu dipanggil secara langsung oleh frontend.

## 5.1 Trigger pada tabel `DetailKRS`

| Nama Trigger | Event | Kegunaan |
|---|---|---|
| `trg_AutoCreatePenilaian` | `AFTER INSERT` | Membuat record awal pada tabel `Penilaian` untuk setiap detail KRS baru jika record penilaian belum tersedia. Nilai awal mencakup nilai akhir 0, nilai huruf E, bobot mutu 0, kehadiran 0, dan status Tidak Lulus. |
| `trg_ValidasiBatasSKS_KRS` | `AFTER INSERT, UPDATE` | Menghitung total SKS KRS dan membandingkannya dengan batas berdasarkan IPK evaluasi sebelumnya. Semester pertama tanpa IPK memiliki batas 20 SKS; IPK <1,50 maksimal 12; 1,50–<2,00 maksimal 15; 2,00–<2,50 maksimal 18; 2,50–<3,00 maksimal 21; dan IPK ≥3,00 maksimal 24 SKS. Jika melampaui batas, transaksi dibatalkan. |

**Fungsi kelompok trigger:** Menjaga konsistensi detail pengambilan mata kuliah, membatasi beban SKS, dan memastikan setiap pengambilan mata kuliah memiliki record penilaian awal.

> Catatan nama: nama yang tercantum pada source SQL adalah `trg_ValidasiBatasSKS_KRS` (bukan `trf_ValidasiBatasSKS_KRS`).

## 5.2 Trigger pada tabel `KomponenKelas`

| Nama Trigger | Event | Kegunaan |
|---|---|---|
| `trg_KomponenKelas_MaxBobot` | `AFTER INSERT, UPDATE` | Memvalidasi agar total bobot komponen penilaian pada satu kelas tidak melebihi 100%. |
| `trg_ValidasiTotalBobotKomponen` | `AFTER INSERT, UPDATE` | Memvalidasi total `SUM(Bobot)` per kelas dan membatalkan transaksi jika nilainya lebih dari 100%. |

**Fungsi kelompok trigger:** Mencegah konfigurasi bobot penilaian pada suatu kelas melebihi 100%. Kedua trigger memiliki tujuan validasi yang tumpang tindih; keduanya tetap didokumentasikan karena keduanya didefinisikan pada source SQL.

## 5.3 Trigger pada tabel `Mahasiswa`

| Nama Trigger | Event | Kegunaan |
|---|---|---|
| `trg_CatatRiwayatStatusOtomatis` | `AFTER UPDATE` (khusus perubahan `StatusAkademik`) | Membandingkan status pada tabel `inserted` dan `deleted`. Jika status berubah, trigger mencatat status baru, tanggal perubahan, dan keterangan ke `RiwayatStatusAkademik` menggunakan tahun akademik aktif jika tersedia. |

**Fungsi trigger:** Menyediakan audit trail perubahan status akademik sehingga perubahan status dapat ditelusuri dan riwayat cuti dapat digunakan dalam pengolahan fitur ML.

---

# 6. Functions dan Kegunaannya

| Nama Function | Parameter dan Return | Kegunaan |
|---|---|---|
| `dbo.fn_CekTotalBobotKelas` | `@IDKelas INT` → `BIT` | Mengembalikan 1 jika total bobot komponen pada kelas tepat 100%, dan 0 jika tidak. Digunakan sebagai validasi sebelum perhitungan nilai akhir serta pemilihan kelas pada siklus akhir semester. |
| `dbo.fn_HitungBobotMutu` | `@NilaiHuruf VARCHAR(2)` → `DECIMAL(3,2)` | Mengubah nilai huruf menjadi bobot mutu: A=4,00; B+=3,50; B=3,00; C+=2,50; C=2,00; D=1,00; selain itu 0,00. |
| `dbo.fn_HitungSKSKumulatifLulus` | `@NIM VARCHAR(15)`, `@NomorUrutTA INT` → `INT` | Menjumlahkan SKS mata kuliah yang berstatus Lulus dari KRS yang disetujui sampai urutan tahun akademik tertentu. |
| `dbo.fn_KonversiNilaiHuruf` | `@NilaiAkhir DECIMAL(5,2)` → `VARCHAR(2)` | Mengonversi nilai angka ke nilai huruf: ≥80 A; ≥73 B+; ≥67 B; ≥61 C+; ≥55 C; ≥41 D; dan di bawah 41 E. |
| `dbo.fn_TotalBobotKelas` | `@IDKelas INT` → `DECIMAL(6,2)` | Mengembalikan total bobot seluruh komponen penilaian pada kelas tertentu. Function ini didefinisikan pada `database/dummy/01_CreateTables.sql`, bukan pada `09_Create_Function.sql`. |

---

# 7. Pipeline Machine Learning (`RandomForestClassifier`)

## 7.1 Tujuan pipeline

Pipeline Machine Learning digunakan untuk memperkirakan kategori kelulusan mahasiswa berdasarkan pola data akademik historis. Model menghasilkan tiga kelas target:

- `Lulus Tepat Waktu`
- `Lulus Terlambat`
- `DO`

Hasil prediksi ditampilkan sebagai kategori dominan dan probabilitas untuk masing-masing kelas. Prediksi ini merupakan alat bantu pemantauan, bukan keputusan akademik otomatis.

## 7.2 Sumber data

Pipeline dijalankan dari `database/main.py` melalui fungsi `build_ml_pipeline()` dan menggunakan SQL Server:

1. `DB_SP_EKSTRAK_ML` memanggil `dbo.sp_EkstrakDatasetML_BySemester` dengan batas semester 14.
2. Pemanggilan pertama menggunakan `@HanyaDataTraining = 1` untuk mengambil observasi historis yang memiliki `TargetKelulusan`.
3. Pemanggilan kedua menggunakan `@HanyaDataTraining = 0` untuk mengambil observasi mahasiswa aktif/cuti yang belum memiliki label target.
4. `DB_VIEW_TRANSKRIP` digunakan untuk mengambil nama mahasiswa dan menghitung rata-rata `NilaiAkhir` per NIM dan semester.
5. `DB_VIEW_EARLY_WARNING` digunakan untuk melengkapi nama mahasiswa (fallback) dan nama dosen wali.
6. `DB_VIEW_DATASET` merupakan sumber dataset dasar yang dibaca oleh stored procedure ekstraksi.

## 7.3 Pembentukan fitur

Kode backend membentuk 17 fitur numerik/kategorikal yang telah dikodekan menjadi angka:

| No. | Fitur pada kode | Sumber/makna |
|---:|---|---|
| 1 | `F1_KodeProgramStudi` | Kode prodi; mapping TI/IF=0, SI=1, MN=2. |
| 2 | `F3_JenisKelamin` | Jenis kelamin; L=0, P=1. |
| 3 | `F4_UsiaSaatMasuk` | Usia mahasiswa ketika masuk. |
| 4 | `F5_JalurMasuk` | Jalur masuk; Reguler=0, Mandiri=1, Prestasi=2, Beasiswa=3, Transfer=4. |
| 5 | `F6_NilaiSeleksiMasuk` | Nilai seleksi masuk. |
| 6 | `F7_IPS` | Indeks Prestasi Semester. |
| 7 | `F8_IPK` | Indeks Prestasi Kumulatif. |
| 8 | `F9_SKSKumulatif` | Total SKS mata kuliah yang telah lulus. |
| 9 | `F10_JumlahMKTidakLulus` | Jumlah mata kuliah tidak lulus. |
| 10 | `F11_RataRataNilaiAkhir` | Rata-rata nilai akhir mahasiswa pada semester terkait, dihitung dari view transkrip. |
| 11 | `F12_SKSSemester` | SKS yang diambil pada semester terkait. |
| 12 | `F13_JumlahMKMengulang` | Jumlah mata kuliah berstatus pengambilan Mengulang. |
| 13 | `F14_RataRataKehadiran` | Rata-rata persentase kehadiran. |
| 14 | `F15_TotalSemesterCuti` | Total semester cuti sampai periode evaluasi. |
| 15 | `F16_SemesterKe` | Semester studi mahasiswa. |
| 16 | `F17_RasioSKSKurikulum` | Rasio SKS kumulatif terhadap total SKS lulus kurikulum. Jika tidak tersedia, kode menggunakan fallback `SKSKumulatif / 144`. |
| 17 | `F18_TrenPerubahanIPS` | Perubahan IPS terhadap semester sebelumnya, dihitung di SP menggunakan `LAG()`. |

Nilai kosong pada beberapa fitur diberi nilai fallback di fungsi `featurize_row()` agar vektor input dapat diproses model. Kode tidak memasukkan `Angkatan` sebagai fitur model.

## 7.4 Pemisahan data dan pelatihan model

- Algoritma: `sklearn.ensemble.RandomForestClassifier`.
- Jumlah pohon: `n_estimators = 200`.
- Pemisahan data: 80% training dan 20% testing.
- Metode pemisahan: `train_test_split` dengan `stratify=y_labeled`.
- Seed: `random_state = 42`.
- Model evaluasi dilatih menggunakan subset training, kemudian diuji pada subset testing.
- Setelah evaluasi, model produksi untuk inferensi dilatih kembali menggunakan seluruh data berlabel (`X_labeled`, `y_labeled`).

Dengan demikian, model yang dipakai untuk prediksi dashboard bukan hanya model hasil subset training, melainkan model final yang dilatih menggunakan seluruh data berlabel yang tersedia pada saat pipeline dibangun.

## 7.5 Evaluasi model

Backend menghitung dan menyediakan metrik berikut:

- **Accuracy:** persentase prediksi yang benar pada data testing.
- **DO Recall:** kemampuan model menemukan observasi yang benar-benar berlabel DO.
- **Confusion Matrix:** matriks perbandingan label aktual dan prediksi untuk tiga kelas.
- **Feature Importance:** delapan fitur dengan nilai kepentingan tertinggi dari model final.

Metrik tersebut disediakan pada objek `mlAnalytics` untuk dashboard. Nilainya dihitung ulang ketika pipeline di-refresh dan bergantung pada data berlabel yang tersedia.

## 7.6 Prediksi mahasiswa dan probabilitas

Setelah model final dibangun, backend memilih observasi semester terbaru untuk setiap NIM dari gabungan data historis dan data aktif/cuti. Setiap observasi diubah menjadi vektor 17 fitur, lalu diproses menggunakan `predict_proba()`.

Backend mengembalikan:

- `status`: kelas dengan probabilitas tertinggi.
- `probTepat`: probabilitas Lulus Tepat Waktu dalam persen.
- `probTelat`: probabilitas Lulus Terlambat dalam persen.
- `probDO`: probabilitas DO dalam persen.

Data mahasiswa dan prediksi disediakan melalui `GET /api/students`. Cache pipeline disimpan dalam memori proses; parameter `refresh=true` memaksa pembacaan ulang data dan pelatihan ulang.

## 7.7 What-If Simulator

Endpoint `POST /api/simulate` menerima parameter simulasi seperti prodi, jalur masuk, IPK, IPS, kehadiran, rata-rata nilai, SKS kumulatif, semester, jumlah mata kuliah gagal/mengulang, cuti, dan nilai seleksi. Backend membentuk satu baris fitur sintetis, menggunakan model yang telah tersedia di cache, kemudian mengembalikan probabilitas tiga kelas.

Simulator digunakan untuk mengeksplorasi perubahan probabilitas ketika parameter akademik diubah. Data simulasi tidak otomatis mengubah data akademik mahasiswa di database.

## 7.8 Batasan dan catatan interpretasi

- Kualitas model bergantung pada kelengkapan, konsistensi, dan representativitas data historis.
- Stratified split menjaga proporsi kelas pada pembagian data, tetapi belum dengan sendirinya membuktikan generalisasi temporal ke angkatan yang lebih baru.
- Data dari satu mahasiswa dapat muncul pada beberapa semester; pemisahan acak per baris berpotensi membuat observasi mahasiswa yang sama berada di training dan testing. Evaluasi berbasis pemisahan kelompok mahasiswa atau waktu dapat menjadi pengembangan berikutnya.
- Nilai `feature_importances_` menunjukkan kontribusi relatif dalam model, bukan hubungan sebab-akibat.
- Hasil prediksi perlu ditafsirkan sebagai dukungan keputusan dan ditinjau bersama konteks akademik oleh pihak berwenang.

---

# 8. Daftar Endpoint API Backend

Endpoint di bawah disusun berdasarkan route yang benar-benar didefinisikan pada `database/main.py`, `database/auth_routes.py`, dan `database/portal_routes.py`.

## 8.1 Halaman Web

| Method | Endpoint | Deskripsi |
|---|---|---|
| `GET` | `/` | Menyajikan halaman portal. |
| `GET` | `/login` | Alias halaman portal/login. |
| `GET` | `/portal` | Alias halaman portal. |
| `GET` | `/dashboard-admin` | Menyajikan dashboard admin/prediksi. |
| `GET` | `/siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html` | Alias file dashboard admin/prediksi. |
| `GET` | `/dashboard-mahasiswa` | Menyajikan dashboard mahasiswa. |
| `GET` | `/siakad_mahasiswa_dashboard.html` | Alias file dashboard mahasiswa. |
| `GET` | `/dashboard-dosen` | Menyajikan dashboard dosen. |
| `GET` | `/siakad_dosen_dashboard.html` | Alias file dashboard dosen. |

## 8.2 Autentikasi

| Method | Endpoint | Akses | Deskripsi |
|---|---|---|---|
| `POST` | `/api/auth/login` | Publik | Memeriksa username, status aktif akun, dan password terhadap `AppUser`. Jika valid, membuat sesi dan mengembalikan `access_token`, `token_type`, serta informasi user/role. |
| `GET` | `/api/auth/me` | Pengguna login | Mengembalikan informasi pengguna berdasarkan Bearer Token yang valid. |
| `POST` | `/api/auth/logout` | Bearer Token | Mencabut sesi token dari penyimpanan sesi proses. |

## 8.3 API Utama dan Machine Learning

| Method | Endpoint | Akses | Deskripsi |
|---|---|---|---|
| `GET` | `/api/health` | Publik pada kode saat ini | Memeriksa koneksi SQL Server melalui `SELECT DB_NAME()` dan mengembalikan nama database, tiga view terkonfigurasi, serta konfigurasi stored procedure. |
| `GET` | `/api/students` | Admin | Mengembalikan jumlah dan daftar mahasiswa beserta prediksi ML dan `mlAnalytics`. Parameter query `refresh=true` memuat ulang data dan melatih ulang pipeline. |
| `POST` | `/api/simulate` | Admin | Menjalankan simulasi What-If berdasarkan input akademik dan mengembalikan probabilitas tiga kelas kelulusan. |

## 8.4 API Operasional Stored Procedure

| Method | Endpoint | Akses | Deskripsi |
|---|---|---|---|
| `GET` | `/api/sp/options` | Admin | Mengambil opsi dropdown KRS, kelas, tahun akademik, dan mahasiswa untuk operasi Stored Procedure. |
| `POST` | `/api/sp/ajukan-detail-krs` | Admin | Menjalankan `sp_AjukanDetailKRS` untuk menambahkan kelas ke detail KRS. |
| `POST` | `/api/sp/hitung-nilai-akhir-kelas` | Admin | Menjalankan `sp_HitungNilaiAkhirKelas` untuk menghitung ulang nilai akhir satu kelas dan menginvalidasi cache ML. |
| `POST` | `/api/sp/proses-evaluasi-semester` | Admin | Menjalankan `sp_ProsesEvaluasiSemester` dan menginvalidasi cache ML. |
| `POST` | `/api/sp/ubah-status-akademik` | Admin | Menjalankan `sp_UbahStatusAkademikMahasiswa` untuk mengubah status akademik mahasiswa. |
| `POST` | `/api/sp/ekstrak-dataset-ml` | Admin | Menjalankan `sp_EkstrakDatasetML_BySemester` dan mengembalikan kolom serta baris dataset hasil ekstraksi. |
| `POST` | `/api/sp/jalankan-siklus-akhir-semester` | Admin | Menjalankan orkestrasi akhir semester dan mengembalikan result set ekstraksi ML jika tersedia. |

## 8.5 API Portal Mahasiswa

| Method | Endpoint | Akses | Deskripsi |
|---|---|---|---|
| `GET` | `/api/portal/mahasiswa` | Mahasiswa | Mengembalikan profil, kurikulum, periode aktif, ringkasan akademik, daftar mata kuliah/kelas yang tersedia, KRS, nilai, dan riwayat akademik milik NIM pada sesi. |
| `POST` | `/api/portal/mahasiswa/ajukan-krs` | Mahasiswa | Mengajukan kelas ke KRS milik mahasiswa yang sedang login melalui `sp_AjukanDetailKRS`. NIM diambil dari sesi, bukan dipercaya dari payload klien. |

## 8.6 API Portal Dosen

| Method | Endpoint | Akses | Deskripsi |
|---|---|---|---|
| `GET` | `/api/portal/dosen` | Dosen | Mengembalikan profil dosen, kelas yang diampu, dan data mahasiswa/peserta yang terkait dengan penugasan dosen. |
| `GET` | `/api/portal/dosen/kelas/{id_kelas}/detail-nilai` | Dosen pengampu kelas | Mengambil informasi kelas, komponen penilaian, dan peserta beserta detail nilai. Backend memeriksa bahwa kelas terkait dengan dosen pada sesi. |
| `POST` | `/api/portal/dosen/simpan-nilai` | Dosen pengampu kelas | Menyimpan atau memperbarui nilai komponen dan/atau kehadiran mahasiswa melalui `sp_SimpanNilaiKomponenMahasiswa`. Backend memvalidasi penugasan dosen terhadap kelas dan menginvalidasi cache ML. |
| `POST` | `/api/portal/dosen/hitung-nilai-akhir` | Dosen pengampu kelas | Menjalankan `sp_HitungNilaiAkhirKelas` untuk kelas yang diampu dan menginvalidasi cache ML. |

## 8.7 API Portal Admin

| Method | Endpoint | Akses | Deskripsi |
|---|---|---|---|
| `GET` | `/api/portal/admin` | Admin | Mengembalikan ringkasan dashboard admin, daftar hasil prediksi mahasiswa, dan analitik model dari pipeline ML. |

**Catatan akses:** Endpoint halaman HTML tidak menggantikan otorisasi backend. API yang memerlukan autentikasi menggunakan Bearer Token dan dependency role. Endpoint `/api/health` pada implementasi saat ini tidak memasang dependency autentikasi.

---

# 9. Konfigurasi `database/.env`

Berikut konfigurasi yang sesuai dengan file `database/.env` pada repository saat dokumentasi dibuat. Nilai username dan password pada file saat ini kosong karena koneksi menggunakan Windows Trusted Connection.

```env
# Koneksi SQL Server
DB_DRIVER=ODBC Driver 17 for SQL Server
DB_SERVER=localhost\\SQLEXPRESS
DB_DATABASE=SistemAkademik
DB_USERNAME=
DB_PASSWORD=
DB_TRUSTED_CONNECTION=yes

# Views yang digunakan backend
DB_VIEW_DATASET=dbo.vw_DatasetML_PrediksiKelulusan
DB_VIEW_TRANSKRIP=dbo.vw_TranskripNilaiMahasiswa
DB_VIEW_EARLY_WARNING=dbo.vw_DashboardEarlyWarningDO

# Stored Procedure ekstraksi dataset ML
DB_SP_EKSTRAK_ML=dbo.sp_EkstrakDatasetML_BySemester

# Stored Procedure operasional
DB_SP_AJUKAN_KRS=dbo.sp_AjukanDetailKRS
DB_SP_HITUNG_NILAI=dbo.sp_HitungNilaiAkhirKelas
DB_SP_EVALUASI_SEMESTER=dbo.sp_ProsesEvaluasiSemester
DB_SP_UBAH_STATUS=dbo.sp_UbahStatusAkademikMahasiswa
DB_SP_SIKLUS_AKHIR=dbo.sp_JalankanSiklusAkhirSemester
DB_SP_SIMPAN_NILAI=dbo.sp_SimpanNilaiKomponenMahasiswa
```

### Penjelasan variabel

| Variabel | Kegunaan |
|---|---|
| `DB_DRIVER` | Nama driver ODBC yang digunakan untuk menghubungkan Python ke SQL Server. |
| `DB_SERVER` | Nama host dan instance SQL Server. Contoh saat ini `localhost\SQLEXPRESS`; sesuaikan dengan instance yang dipakai. |
| `DB_DATABASE` | Nama database yang digunakan aplikasi, yaitu `SistemAkademik`. |
| `DB_USERNAME` | Username SQL Server Authentication; tidak dipakai ketika Trusted Connection aktif. |
| `DB_PASSWORD` | Password SQL Server Authentication; jangan mengisi password produksi ke repository publik. |
| `DB_TRUSTED_CONNECTION` | `yes` untuk Windows Authentication; `no` untuk SQL Server Authentication. |
| `DB_VIEW_DATASET` | Nama view sumber dataset prediksi. |
| `DB_VIEW_TRANSKRIP` | Nama view transkrip untuk nama mahasiswa dan agregasi rata-rata nilai akhir. |
| `DB_VIEW_EARLY_WARNING` | Nama view Early Warning untuk konteks dosen wali dan informasi prediksi tersimpan. |
| `DB_SP_EKSTRAK_ML` | Nama SP ekstraksi data berlabel dan data inferensi untuk pipeline ML. |
| `DB_SP_AJUKAN_KRS` | Nama SP pengajuan detail KRS. |
| `DB_SP_HITUNG_NILAI` | Nama SP perhitungan nilai akhir kelas. |
| `DB_SP_EVALUASI_SEMESTER` | Nama SP rekap evaluasi semester. |
| `DB_SP_UBAH_STATUS` | Nama SP pembaruan status akademik. |
| `DB_SP_SIKLUS_AKHIR` | Nama SP orkestrasi akhir semester. |
| `DB_SP_SIMPAN_NILAI` | Nama SP penyimpanan nilai komponen dan kehadiran. |

### Jika menggunakan SQL Server Developer instance

Contoh jika instance yang digunakan adalah default instance lokal:

```env
DB_SERVER=localhost
```

Jika memakai named instance, isi sesuai nama instance, misalnya:

```env
DB_SERVER=localhost\\NAMA_INSTANCE
```

Driver ODBC tetap harus terpasang pada komputer yang menjalankan backend. Setelah mengubah `.env`, restart proses FastAPI agar konfigurasi dimuat ulang.

---

# 10. Fitur Sistem Berdasarkan Role

## 10.1 Admin

1. **Dashboard prediksi kelulusan:** melihat KPI jumlah mahasiswa, distribusi prediksi kelulusan, potensi keterlambatan, dan risiko DO.
2. **Daftar mahasiswa:** melihat data mahasiswa dan hasil prediksi, dengan pencarian serta filter yang disediakan antarmuka.
3. **Personalized Summary Report:** melihat probabilitas tiga kelas, progres SKS, ringkasan akademik, rekomendasi tindak lanjut, dan mencetak ringkasan.
4. **What-If Simulator:** mengubah parameter simulasi seperti IPK, IPS, kehadiran, rata-rata nilai, SKS, semester, mata kuliah gagal/mengulang, dan cuti untuk melihat perubahan probabilitas.
5. **Analitik Machine Learning:** melihat akurasi, DO Recall, confusion matrix, serta delapan feature importance tertinggi.
6. **Operasi akademik melalui Stored Procedure:** memuat opsi data, mengajukan detail KRS, menghitung nilai akhir kelas, memproses evaluasi semester, mengubah status akademik, mengekstrak dataset ML, dan menjalankan siklus akhir semester.
7. **Portal admin:** melihat ringkasan data dan analitik ML melalui endpoint portal admin.

## 10.2 Dosen

1. **Profil dosen:** melihat informasi dosen yang sedang login.
2. **Daftar kelas yang diampu:** melihat kelas yang terkait dengan penugasan dosen.
3. **Daftar peserta kelas:** melihat mahasiswa yang mengambil kelas yang diampu.
4. **Detail penilaian:** melihat komponen penilaian, bobot, nilai peserta, dan informasi kehadiran.
5. **Input dan pembaruan nilai:** menyimpan nilai setiap komponen (0–100) dan persentase kehadiran.
6. **Perhitungan nilai akhir:** menjalankan proses hitung nilai akhir untuk kelas yang diampu.

Backend membatasi data kelas dan tindakan dosen berdasarkan `IDDosen` yang tersimpan pada sesi login. Dosen tidak seharusnya dapat mengakses kelas dosen lain hanya dengan mengganti ID kelas pada request.

## 10.3 Mahasiswa

1. **Profil mahasiswa:** melihat identitas, program studi, angkatan, status akademik, dan dosen wali.
2. **Informasi kurikulum:** melihat kurikulum, total SKS kelulusan, IPK minimum, dan daftar mata kuliah.
3. **Informasi periode akademik:** melihat tahun akademik aktif.
4. **Pengajuan KRS:** memilih kelas yang tersedia dan mengajukan kelas ke KRS.
5. **Batas pengambilan SKS:** melihat batas SKS yang dihitung dari IPK terakhir. Aturan pada backend: tanpa IPK/semester pertama maksimal 20 SKS; IPK <1,50 maksimal 12; 1,50–<2,00 maksimal 15; 2,00–<2,50 maksimal 18; 2,50–<3,00 maksimal 21; dan IPK ≥3,00 maksimal 24 SKS.
6. **Ringkasan akademik:** melihat evaluasi IPS, IPK, SKS, nilai, serta status akademik.
7. **Riwayat akademik:** melihat catatan KRS, nilai, dan riwayat status milik sendiri.

Backend mengambil NIM dari sesi login sehingga mahasiswa hanya memperoleh data akademik yang terhubung dengan akun tersebut.

---

# 11. Instalasi dan Menjalankan Sistem

## 11.1 Prasyarat

- Microsoft SQL Server (Express atau Developer) dan SQL Server Management Studio.
- ODBC Driver 17 for SQL Server sesuai konfigurasi `.env` (atau sesuaikan `DB_DRIVER` dengan driver yang terpasang).
- Python yang kompatibel dengan dependensi pada `database/requirements.txt`.
- Database `SistemAkademik` beserta tabel, data, view, function, trigger, dan stored procedure yang diperlukan.

## 11.2 Menyiapkan database

Gunakan skrip pada `database/dummy/` sesuai urutan yang disediakan, dimulai dari `00_Jalankan_Semua.sql` atau jalankan skrip pembentukan secara berurutan sesuai petunjuk file. Pastikan objek SQL berhasil dibuat sebelum menjalankan backend. `database/ddl.sql` juga mendefinisikan tabel `AppUser` untuk autentikasi; perhatikan komentar dan urutan eksekusi agar tabel akun dibuat pada database yang benar.

## 11.3 Menyiapkan backend

```powershell
cd database
python -m venv .venv
.\.venv\Scripts\activate
pip install -r requirements.txt
```

Sesuaikan `database/.env` dengan instance SQL Server yang digunakan.

## 11.4 Menjalankan FastAPI

```powershell
cd database
uvicorn main:app --reload --host 127.0.0.1 --port 8000
```

Saat startup, aplikasi mencoba melakukan warm-up pipeline ML. Jika proses warm-up gagal, backend mencetak peringatan dan tetap melanjutkan startup; endpoint yang membutuhkan pipeline tetap memerlukan database dan konfigurasi ML yang valid.

## 11.5 Mengakses aplikasi

- Portal/login: `http://127.0.0.1:8000/`
- Health check: `http://127.0.0.1:8000/api/health`
- Dokumentasi API FastAPI: `http://127.0.0.1:8000/docs`
- Dashboard admin: `http://127.0.0.1:8000/dashboard-admin`
- Dashboard dosen: `http://127.0.0.1:8000/dashboard-dosen`
- Dashboard mahasiswa: `http://127.0.0.1:8000/dashboard-mahasiswa`

---

# 12. Catatan Implementasi dan Pengembangan

1. **Jumlah objek:** database memiliki 20 tabel pada definisi saat ini (19 tabel akademik inti dan satu `AppUser`). Ada tiga view yang dikonfigurasi pada `.env` untuk backend; skrip SQL juga mendefinisikan view monitoring kuota kelas yang tidak termasuk konfigurasi tiga view tersebut.
2. **Stored Procedure ML:** selain enam SP operasional yang diminta, `sp_EkstrakDatasetML_BySemester` tetap diperlukan oleh pipeline dan dikonfigurasi melalui `DB_SP_EKSTRAK_ML`.
3. **Nama trigger:** source SQL menggunakan `trg_ValidasiBatasSKS_KRS`; ejaan `trf_...` tidak ditemukan pada definisi trigger yang dibaca.
4. **Sesi autentikasi:** token disimpan di memori proses dan memiliki masa berlaku 8 jam. Sesi hilang ketika proses backend restart. Implementasi ini sesuai untuk proyek/pengujian satu proses; deployment multi-worker memerlukan penyimpanan sesi bersama.
5. **Password:** fungsi autentikasi saat ini mendukung pemeriksaan beberapa format legacy dan pembuatan hash SHA-256 untuk password baru. Untuk deployment nyata, sebaiknya gunakan password hashing adaptif seperti Argon2id atau bcrypt dengan konfigurasi yang tepat, serta migrasikan hash lama secara terencana.
6. **CORS:** konfigurasi backend saat ini mengizinkan semua origin (`*`). Untuk deployment, batasi origin ke domain frontend yang dipercaya.
7. **Health endpoint:** `/api/health` tidak memerlukan login pada kode saat ini. Hindari mengekspos informasi konfigurasi internal secara publik pada deployment produksi.
8. **Cache ML:** model dan data mahasiswa disimpan di cache memori proses. Setelah perubahan data yang relevan, endpoint tertentu menginvalidasi cache; refresh `GET /api/students?refresh=true` juga memaksa pembangunan ulang pipeline.
9. **Batasan evaluasi ML:** pertimbangkan evaluasi berbasis waktu atau group split per mahasiswa untuk mengurangi potensi kebocoran antarsemester pada individu yang sama.
10. **Dokumentasi dan implementasi:** isi dokumen ini disusun dari file source yang tersedia di branch `main` saat diperiksa. Jika source code atau konfigurasi berubah, README perlu diperbarui kembali agar tetap sinkron.

---

