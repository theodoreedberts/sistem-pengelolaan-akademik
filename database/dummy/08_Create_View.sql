/* ============================================================================
   08_Create_View.sql — DEFINISI 4 VIEW UTAMA DATABASE SistemAkademik
   Path File : database/dummy/08_Create_View.sql
   Ringkasan Pemakaian View di Aplikasi & SQL:
     1. dbo.vw_TranskripNilaiMahasiswa    -> database/main.py, database/.env, 12_Testing.sql
     2. dbo.vw_MonitoringKuotaKelas       -> 12_Testing.sql (operasional kuota kelas)
     3. dbo.vw_DatasetML_PrediksiKelulusan-> 11_Create_Stored_Procedure.sql (sp_EkstrakDatasetML_BySemester),
                                             database/main.py, database/.env, 12_Testing.sql
     4. dbo.vw_DashboardEarlyWarningDO    -> database/main.py, database/.env,
                                             database/dummy/dashboard.py, 12_Testing.sql
   ============================================================================ */

/* ----------------------------------------------------------------------------
   [VIEW 1] dbo.vw_TranskripNilaiMahasiswa
   - Path Definisi : database/dummy/08_Create_View.sql
   - Fungsi        : Menyajikan transkrip nilai & KHS mahasiswa per mata kuliah
                     (join 8 tabel: Mahasiswa, ProgramStudi, KRS, TahunAkademik,
                     DetailKRS, KelasKuliah, MataKuliah, Penilaian) sekaligus
                     menghitung kolom turunan MutuSKS = SKS * BobotMutu.
   - Dipakai di    :
       1. database/.env (didaftarkan sebagai variabel DB_VIEW_TRANSKRIP)
       2. database/main.py -> build_ml_pipeline()
          * Mengambil NamaMahasiswa per NIM.
          * Menghitung agregasi AVG(NilaiAkhir) per (NIM, SemesterKe) sebagai
            fitur ML "F11_RataRataNilaiAkhir" untuk model Random Forest &
            data tampilan Summary Report di frontend HTML.
       3. database/main.py -> health_check() (endpoint GET /api/health)
       4. database/dummy/12_Testing.sql (pengujian query SELECT *)
   ---------------------------------------------------------------------------- */
-- 1. View Transkrip Nilai & KHS Mahasiswa
CREATE OR ALTER VIEW dbo.vw_TranskripNilaiMahasiswa
AS
SELECT 
    m.NIM,
    m.NamaMahasiswa,
    m.Angkatan,
    ps.KodeProgramStudi,
    ps.NamaProgramStudi,
    ta.TahunAjaran,
    ta.Semester,
    k.SemesterKe,
    mk.KodeMK,
    mk.NamaMK,
    mk.SKS,
    mk.JenisMK,
    dk.StatusPengambilan,
    p.PersentaseKehadiran,
    p.NilaiAkhir,
    p.NilaiHuruf,
    p.BobotMutu,
    CAST(mk.SKS * p.BobotMutu AS DECIMAL(5,2)) AS MutuSKS,
    p.StatusKelulusan
FROM dbo.Mahasiswa m
INNER JOIN dbo.ProgramStudi ps 
    ON m.IDProgramStudi = ps.IDProgramStudi
INNER JOIN dbo.KRS k 
    ON m.NIM = k.NIM
INNER JOIN dbo.TahunAkademik ta 
    ON k.IDTahunAkademik = ta.IDTahunAkademik
INNER JOIN dbo.DetailKRS dk 
    ON k.IDKRS = dk.IDKRS
INNER JOIN dbo.KelasKuliah kk 
    ON dk.IDKelas = kk.IDKelas
INNER JOIN dbo.MataKuliah mk 
    ON kk.KodeMK = mk.KodeMK
INNER JOIN dbo.Penilaian p 
    ON dk.IDDetailKRS = p.IDDetailKRS;
GO

/* ----------------------------------------------------------------------------
   [VIEW 2] dbo.vw_MonitoringKuotaKelas
   - Path Definisi : database/dummy/08_Create_View.sql
   - Fungsi        : Memantau kapasitas kelas per tahun akademik (DosenKoordinator,
                     KuotaMaksimal, JumlahTerisi dari KRS berstatus 'Disetujui',
                     SisaKuota, dan StatusKelas: 'Penuh' / 'Tersedia').
   - Dipakai di    :
       1. database/dummy/12_Testing.sql (pengujian query SELECT *)
       2. Operasional monitoring kapasitas kelas di SQL Server / admin akademik
          (tidak dipanggil langsung oleh pipeline ML di main.py/dashboard.py).
   ---------------------------------------------------------------------------- */
-- 2. View Monitoring Kuota & Pengampu Kelas
CREATE OR ALTER VIEW dbo.vw_MonitoringKuotaKelas
AS
SELECT 
    kk.IDKelas,
    ta.TahunAjaran,
    ta.Semester,
    ta.IsAktif AS IsTahunAktif,
    mk.KodeMK,
    mk.NamaMK,
    mk.SKS,
    kk.NamaKelas,
    MAX(CASE WHEN dp.PeranDosen = 'Koordinator' THEN d.NamaDosen END) AS DosenKoordinator,
    kk.Kuota AS KuotaMaksimal,
    COUNT(CASE WHEN k.StatusKRS = 'Disetujui' THEN dk.IDDetailKRS END) AS JumlahTerisi,
    kk.Kuota - COUNT(CASE WHEN k.StatusKRS = 'Disetujui' THEN dk.IDDetailKRS END) AS SisaKuota,
    CASE 
        WHEN (kk.Kuota - COUNT(CASE WHEN k.StatusKRS = 'Disetujui' THEN dk.IDDetailKRS END)) <= 0 
            THEN 'Penuh' 
        ELSE 'Tersedia' 
    END AS StatusKelas
FROM dbo.KelasKuliah kk
INNER JOIN dbo.MataKuliah mk 
    ON kk.KodeMK = mk.KodeMK
INNER JOIN dbo.TahunAkademik ta 
    ON kk.IDTahunAkademik = ta.IDTahunAkademik
LEFT JOIN dbo.DosenPengampu dp 
    ON kk.IDKelas = dp.IDKelas
LEFT JOIN dbo.Dosen d 
    ON dp.IDDosen = d.IDDosen
LEFT JOIN dbo.DetailKRS dk 
    ON kk.IDKelas = dk.IDKelas
LEFT JOIN dbo.KRS k 
    ON dk.IDKRS = k.IDKRS
GROUP BY 
    kk.IDKelas,
    ta.TahunAjaran,
    ta.Semester,
    ta.IsAktif,
    mk.KodeMK,
    mk.NamaMK,
    mk.SKS,
    kk.NamaKelas,
    kk.Kuota;
GO

/* ----------------------------------------------------------------------------
   [VIEW 3] dbo.vw_DatasetML_PrediksiKelulusan  [VIEW UTAMA MACHINE LEARNING]
   - Path Definisi : database/dummy/08_Create_View.sql
   - Fungsi        : Mengekstrak fitur akademik & demografis per (NIM, SemesterKe)
                     dari EvaluasiSemester, Mahasiswa, ProgramStudi, Kurikulum,
                     TahunAkademik, serta 3 sub-query OUTER APPLY (JumlahMKMengulang,
                     RataRataKehadiran, TotalSemesterCuti, MaxSemesterTempuh).
                     Menghitung fitur turunan:
                       * UsiaSaatMasuk     = Angkatan - YEAR(TanggalLahir)
                       * RasioSKSKurikulum = SKSKumulatif / TotalSKSLulus
                       * TargetKelulusan   = 'Lulus Tepat Waktu' (<= MasaStudiNormal),
                                             'Lulus Terlambat' (> MasaStudiNormal),
                                             'DO' (Status DO / Mengundurkan Diri),
                                             atau NULL (mahasiswa Aktif / Cuti).
   - Dipakai di    :
       1. database/dummy/11_Create_Stored_Procedure.sql
          -> Menjadi sumber data utama SP dbo.sp_EkstrakDatasetML_BySemester
             (yang menambahkan fitur window function LAG() TrenPerubahanIPS).
       2. database/.env (didaftarkan sebagai variabel DB_VIEW_DATASET)
       3. database/main.py -> build_ml_pipeline() (via SP sp_EkstrakDatasetML_BySemester
          dan dilaporkan pada metadata mlAnalytics.sourceView -> GET /api/students)
          serta health_check() (GET /api/health).
       4. database/dummy/train_and_predict.py (tidak langsung melalui SP
          dbo.sp_EkstrakDatasetML_BySemester untuk training & prediksi batch).
       5. database/dummy/12_Testing.sql (pengujian query SELECT *)
   ---------------------------------------------------------------------------- */
-- 3. View Ekstraksi Dataset Machine Learning Prediksi Kelulusan
CREATE OR ALTER VIEW dbo.vw_DatasetML_PrediksiKelulusan
AS
SELECT 
    es.NIM,
    es.SemesterKe,
    ps.KodeProgramStudi,
    m.Angkatan,
    m.JenisKelamin,
    (m.Angkatan - YEAR(m.TanggalLahir)) AS UsiaSaatMasuk,
    m.JalurMasuk,
    m.NilaiSeleksiMasuk,
    es.SKSSemester,
    es.SKSKumulatif,
    CAST(es.SKSKumulatif AS DECIMAL(6,2)) / NULLIF(kur.TotalSKSLulus, 0) AS RasioSKSKurikulum,
    es.IPS,
    es.IPK,
    es.JumlahMKTidakLulus,
    ISNULL(aktivitas.JumlahMKMengulang, 0) AS JumlahMKMengulang,
    ISNULL(aktivitas.RataRataKehadiran, 0) AS RataRataKehadiran,
    ISNULL(cuti.TotalSemesterCuti, 0) AS TotalSemesterCuti,
    es.StatusEvaluasi,
    CASE 
        WHEN m.StatusAkademik = 'Lulus' AND maks_sem.MaxSemesterTempuh <= kur.MasaStudiNormal 
            THEN 'Lulus Tepat Waktu'
        WHEN m.StatusAkademik = 'Lulus' AND maks_sem.MaxSemesterTempuh > kur.MasaStudiNormal 
            THEN 'Lulus Terlambat'
        WHEN m.StatusAkademik IN ('DO', 'Mengundurkan Diri') 
            THEN 'DO'
        ELSE NULL
    END AS TargetKelulusan
FROM dbo.EvaluasiSemester es
INNER JOIN dbo.Mahasiswa m 
    ON es.NIM = m.NIM
INNER JOIN dbo.ProgramStudi ps 
    ON m.IDProgramStudi = ps.IDProgramStudi
INNER JOIN dbo.Kurikulum kur 
    ON m.IDKurikulum = kur.IDKurikulum
INNER JOIN dbo.TahunAkademik ta 
    ON es.IDTahunAkademik = ta.IDTahunAkademik
OUTER APPLY (
    SELECT 
        COUNT(CASE WHEN dk.StatusPengambilan = 'Mengulang' THEN 1 END) AS JumlahMKMengulang,
        CAST(AVG(p.PersentaseKehadiran) AS DECIMAL(5,2)) AS RataRataKehadiran
    FROM dbo.KRS k
    INNER JOIN dbo.DetailKRS dk ON k.IDKRS = dk.IDKRS
    LEFT JOIN dbo.Penilaian p ON dk.IDDetailKRS = p.IDDetailKRS
    WHERE k.NIM = es.NIM 
      AND k.IDTahunAkademik = es.IDTahunAkademik
      AND k.StatusKRS = 'Disetujui'
) aktivitas
OUTER APPLY (
    SELECT 
        COUNT(*) AS TotalSemesterCuti
    FROM dbo.RiwayatStatusAkademik rsa
    INNER JOIN dbo.TahunAkademik ta_r ON rsa.IDTahunAkademik = ta_r.IDTahunAkademik
    WHERE rsa.NIM = es.NIM
      AND rsa.StatusAkademik = 'Cuti'
      AND ta_r.NomorUrut <= ta.NomorUrut
) cuti
OUTER APPLY (
    SELECT 
        MAX(es_all.SemesterKe) AS MaxSemesterTempuh
    FROM dbo.EvaluasiSemester es_all
    WHERE es_all.NIM = es.NIM
) maks_sem;
GO

/* ----------------------------------------------------------------------------
   [VIEW 4] dbo.vw_DashboardEarlyWarningDO
   - Path Definisi : database/dummy/08_Create_View.sql
   - Fungsi        : View pelaporan Early Warning System Drop Out yang menggabungkan
                     hasil prediksi ML offline (dbo.HasilPrediksi & dbo.ModelML)
                     dengan identitas mahasiswa, ProgramStudi, Dosen (NamaDosenWali),
                     TahunAkademik, dan EvaluasiSemester (IPKTerkini, SKSKumulatifTerkini,
                     StatusEvaluasiAktual).
   - Dipakai di    :
       1. database/dummy/dashboard.py -> load_data()
          * Sumber data UTAMA untuk seluruh KPI Cards, Pie Chart Risiko DO,
            Bar Chart IPK vs Prediksi IPS, dan Tabel Detail di Streamlit Dashboard
            (datanya diisi terlebih dahulu oleh database/dummy/train_and_predict.py).
       2. database/.env (didaftarkan sebagai variabel DB_VIEW_EARLY_WARNING)
       3. database/main.py -> build_ml_pipeline()
          * Dipakai untuk mengambil NamaDosenWali (dan fallback NamaMahasiswa)
            yang ditampilkan pada Personalized Summary Report di frontend HTML.
       4. database/main.py -> health_check() (endpoint GET /api/health)
       5. database/dummy/12_Testing.sql (pengujian query SELECT *)
   ---------------------------------------------------------------------------- */
-- 4. View Dashboard Early Warning System Drop Out
CREATE OR ALTER VIEW dbo.vw_DashboardEarlyWarningDO
AS
SELECT 
    m.NIM,
    m.NamaMahasiswa,
    m.Angkatan,
    ps.NamaProgramStudi,
    ps.Fakultas,
    d.NamaDosen AS NamaDosenWali,
    ta.TahunAjaran,
    ta.Semester,
    es.SemesterKe,
    es.IPK AS IPKTerkini,
    es.SKSKumulatif AS SKSKumulatifTerkini,
    es.StatusEvaluasi AS StatusEvaluasiAktual,
    mdl.NamaModel,
    mdl.Versi AS VersiModel,
    hp.ProbabilitasDO,
    hp.KategoriRisiko,
    hp.PrediksiIPS,
    hp.TanggalPrediksi
FROM dbo.HasilPrediksi hp
INNER JOIN dbo.ModelML mdl 
    ON hp.IDModel = mdl.IDModel
INNER JOIN dbo.Mahasiswa m 
    ON hp.NIM = m.NIM
INNER JOIN dbo.ProgramStudi ps 
    ON m.IDProgramStudi = ps.IDProgramStudi
INNER JOIN dbo.TahunAkademik ta 
    ON hp.IDTahunAkademik = ta.IDTahunAkademik
LEFT JOIN dbo.Dosen d 
    ON m.IDDosenWali = d.IDDosen
LEFT JOIN dbo.EvaluasiSemester es 
    ON hp.NIM = es.NIM 
   AND hp.IDTahunAkademik = es.IDTahunAkademik;
GO
