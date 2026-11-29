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
