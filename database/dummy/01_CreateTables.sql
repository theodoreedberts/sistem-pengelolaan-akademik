/* =====================================================================
   01_CreateTables.sql
   Sistem Pengelolaan Akademik - SQL Server (T-SQL)
   19 tabel: 17 tabel inti + ModelML + HasilPrediksi
   Jalankan di SSMS / Azure Data Studio. Aman dijalankan ulang (DROP IF EXISTS).
   ===================================================================== */
IF DB_ID(N'SistemAkademik') IS NULL
    CREATE DATABASE SistemAkademik;
GO
USE SistemAkademik;
GO

/* ---------- Hapus objek lama (urutan terbalik dari ketergantungan FK) ---------- */
DROP FUNCTION IF EXISTS dbo.fn_TotalBobotKelas;
DROP TABLE IF EXISTS dbo.HasilPrediksi;
DROP TABLE IF EXISTS dbo.ModelML;
DROP TABLE IF EXISTS dbo.EvaluasiSemester;
DROP TABLE IF EXISTS dbo.RiwayatStatusAkademik;
DROP TABLE IF EXISTS dbo.DetailPenilaian;
DROP TABLE IF EXISTS dbo.Penilaian;
DROP TABLE IF EXISTS dbo.DetailKRS;
DROP TABLE IF EXISTS dbo.KRS;
DROP TABLE IF EXISTS dbo.KomponenKelas;
DROP TABLE IF EXISTS dbo.DosenPengampu;
DROP TABLE IF EXISTS dbo.KelasKuliah;
DROP TABLE IF EXISTS dbo.KomponenPenilaian;
DROP TABLE IF EXISTS dbo.TahunAkademik;
DROP TABLE IF EXISTS dbo.KurikulumDetail;
DROP TABLE IF EXISTS dbo.Mahasiswa;
DROP TABLE IF EXISTS dbo.Kurikulum;
DROP TABLE IF EXISTS dbo.MataKuliah;
DROP TABLE IF EXISTS dbo.Dosen;
DROP TABLE IF EXISTS dbo.ProgramStudi;
GO

/* =========================== A. DATA MASTER =========================== */
CREATE TABLE dbo.ProgramStudi (
    IDProgramStudi   INT IDENTITY(1,1) NOT NULL,
    KodeProgramStudi VARCHAR(10)  NOT NULL,
    NamaProgramStudi VARCHAR(100) NOT NULL,
    Jenjang          VARCHAR(5)   NOT NULL,
    Fakultas         VARCHAR(100) NOT NULL,
    CONSTRAINT PK_ProgramStudi PRIMARY KEY (IDProgramStudi),
    CONSTRAINT UQ_ProgramStudi_Kode UNIQUE (KodeProgramStudi),
    CONSTRAINT CK_ProgramStudi_Jenjang CHECK (Jenjang IN ('D3','S1','S2','S3'))
);
GO

CREATE TABLE dbo.Dosen (
    IDDosen        INT IDENTITY(1,1) NOT NULL,
    NIDN           VARCHAR(15)  NOT NULL,
    NamaDosen      VARCHAR(100) NOT NULL,
    IDProgramStudi INT          NOT NULL,
    StatusDosen    VARCHAR(20)  NOT NULL CONSTRAINT DF_Dosen_Status DEFAULT 'Aktif',
    CONSTRAINT PK_Dosen PRIMARY KEY (IDDosen),
    CONSTRAINT UQ_Dosen_NIDN UNIQUE (NIDN),
    CONSTRAINT FK_Dosen_ProgramStudi FOREIGN KEY (IDProgramStudi) REFERENCES dbo.ProgramStudi (IDProgramStudi),
    CONSTRAINT CK_Dosen_Status CHECK (StatusDosen IN ('Aktif','Tidak Aktif'))
);
GO

CREATE TABLE dbo.MataKuliah (
    KodeMK  VARCHAR(10)  NOT NULL,
    NamaMK  VARCHAR(100) NOT NULL,
    SKS     INT          NOT NULL,
    JenisMK VARCHAR(20)  NOT NULL,
    CONSTRAINT PK_MataKuliah PRIMARY KEY (KodeMK),
    CONSTRAINT CK_MataKuliah_SKS CHECK (SKS BETWEEN 1 AND 8),
    CONSTRAINT CK_MataKuliah_Jenis CHECK (JenisMK IN ('Teori','Praktikum','Tugas Akhir'))
);
GO

CREATE TABLE dbo.Kurikulum (
    IDKurikulum     INT IDENTITY(1,1) NOT NULL,
    IDProgramStudi  INT           NOT NULL,
    NamaKurikulum   VARCHAR(100)  NOT NULL,
    TahunBerlaku    INT           NOT NULL,
    TotalSKSLulus   INT           NOT NULL,
    MinIPKLulus     DECIMAL(3,2)  NOT NULL,
    MasaStudiNormal INT           NOT NULL,
    MaksMasaStudi   INT           NOT NULL,
    IsAktif         BIT           NOT NULL CONSTRAINT DF_Kurikulum_IsAktif DEFAULT 1,
    CONSTRAINT PK_Kurikulum PRIMARY KEY (IDKurikulum),
    CONSTRAINT FK_Kurikulum_ProgramStudi FOREIGN KEY (IDProgramStudi) REFERENCES dbo.ProgramStudi (IDProgramStudi),
    CONSTRAINT CK_Kurikulum_IPK CHECK (MinIPKLulus BETWEEN 0 AND 4),
    CONSTRAINT CK_Kurikulum_Masa CHECK (MaksMasaStudi >= MasaStudiNormal AND MasaStudiNormal > 0)
);
GO

CREATE TABLE dbo.Mahasiswa (
    NIM               VARCHAR(15)  NOT NULL,
    NamaMahasiswa     VARCHAR(100) NOT NULL,
    IDProgramStudi    INT          NOT NULL,
    IDKurikulum       INT          NOT NULL,
    IDDosenWali       INT          NULL,
    Angkatan          INT          NOT NULL,
    JenisKelamin      CHAR(1)      NOT NULL,
    TanggalLahir      DATE         NOT NULL,
    JalurMasuk        VARCHAR(30)  NOT NULL,
    NilaiSeleksiMasuk DECIMAL(5,2) NULL,
    StatusAkademik    VARCHAR(20)  NOT NULL CONSTRAINT DF_Mahasiswa_Status DEFAULT 'Aktif',
    TanggalLulus      DATE         NULL,
    CONSTRAINT PK_Mahasiswa PRIMARY KEY (NIM),
    CONSTRAINT FK_Mahasiswa_ProgramStudi FOREIGN KEY (IDProgramStudi) REFERENCES dbo.ProgramStudi (IDProgramStudi),
    CONSTRAINT FK_Mahasiswa_Kurikulum    FOREIGN KEY (IDKurikulum)    REFERENCES dbo.Kurikulum (IDKurikulum),
    CONSTRAINT FK_Mahasiswa_DosenWali    FOREIGN KEY (IDDosenWali)    REFERENCES dbo.Dosen (IDDosen),
    CONSTRAINT CK_Mahasiswa_JK CHECK (JenisKelamin IN ('L','P')),
    CONSTRAINT CK_Mahasiswa_Jalur CHECK (JalurMasuk IN ('Reguler','Mandiri','Prestasi','Beasiswa','Transfer')),
    CONSTRAINT CK_Mahasiswa_Seleksi CHECK (NilaiSeleksiMasuk IS NULL OR NilaiSeleksiMasuk BETWEEN 0 AND 100),
    CONSTRAINT CK_Mahasiswa_Status CHECK (StatusAkademik IN ('Aktif','Cuti','Lulus','DO','Mengundurkan Diri')),
    CONSTRAINT CK_Mahasiswa_TglLulus CHECK ((StatusAkademik = 'Lulus' AND TanggalLulus IS NOT NULL)
                                         OR (StatusAkademik <> 'Lulus' AND TanggalLulus IS NULL))
);
GO

CREATE TABLE dbo.KurikulumDetail (
    IDKurikulumDetail INT IDENTITY(1,1) NOT NULL,
    IDKurikulum       INT         NOT NULL,
    KodeMK            VARCHAR(10) NOT NULL,
    SemesterAnjuran   INT         NOT NULL,
    SifatMK           VARCHAR(10) NOT NULL CONSTRAINT DF_KurikulumDetail_Sifat DEFAULT 'Wajib',
    KodeMKPrasyarat   VARCHAR(10) NULL,
    CONSTRAINT PK_KurikulumDetail PRIMARY KEY (IDKurikulumDetail),
    CONSTRAINT UQ_KurikulumDetail UNIQUE (IDKurikulum, KodeMK),
    CONSTRAINT FK_KurikulumDetail_Kurikulum  FOREIGN KEY (IDKurikulum)     REFERENCES dbo.Kurikulum (IDKurikulum),
    CONSTRAINT FK_KurikulumDetail_MK         FOREIGN KEY (KodeMK)          REFERENCES dbo.MataKuliah (KodeMK),
    CONSTRAINT FK_KurikulumDetail_Prasyarat  FOREIGN KEY (KodeMKPrasyarat) REFERENCES dbo.MataKuliah (KodeMK),
    CONSTRAINT CK_KurikulumDetail_Sifat CHECK (SifatMK IN ('Wajib','Pilihan')),
    CONSTRAINT CK_KurikulumDetail_Sem CHECK (SemesterAnjuran BETWEEN 1 AND 14),
    CONSTRAINT CK_KurikulumDetail_Pra CHECK (KodeMKPrasyarat IS NULL OR KodeMKPrasyarat <> KodeMK)
);
GO

/* ================= B. AKTIVITAS AKADEMIK PER SEMESTER ================= */
CREATE TABLE dbo.TahunAkademik (
    IDTahunAkademik INT IDENTITY(1,1) NOT NULL,
    TahunAjaran     VARCHAR(9)  NOT NULL,
    Semester        VARCHAR(10) NOT NULL,
    NomorUrut       INT         NOT NULL,
    TanggalMulai    DATE        NOT NULL,
    TanggalSelesai  DATE        NOT NULL,
    IsAktif         BIT         NOT NULL CONSTRAINT DF_TahunAkademik_IsAktif DEFAULT 0,
    CONSTRAINT PK_TahunAkademik PRIMARY KEY (IDTahunAkademik),
    CONSTRAINT UQ_TahunAkademik UNIQUE (TahunAjaran, Semester),
    CONSTRAINT CK_TahunAkademik_Semester CHECK (Semester IN ('Ganjil','Genap','Pendek')),
    CONSTRAINT CK_TahunAkademik_Tanggal CHECK (TanggalSelesai > TanggalMulai)
);
GO

CREATE TABLE dbo.KomponenPenilaian (
    IDKomponen   INT IDENTITY(1,1) NOT NULL,
    NamaKomponen VARCHAR(50) NOT NULL,
    CONSTRAINT PK_KomponenPenilaian PRIMARY KEY (IDKomponen),
    CONSTRAINT UQ_KomponenPenilaian_Nama UNIQUE (NamaKomponen)
);
GO

CREATE TABLE dbo.KelasKuliah (
    IDKelas         INT IDENTITY(1,1) NOT NULL,
    KodeMK          VARCHAR(10) NOT NULL,
    IDTahunAkademik INT         NOT NULL,
    NamaKelas       VARCHAR(5)  NOT NULL,
    Kuota           INT         NOT NULL,
    CONSTRAINT PK_KelasKuliah PRIMARY KEY (IDKelas),
    CONSTRAINT UQ_KelasKuliah UNIQUE (KodeMK, IDTahunAkademik, NamaKelas),
    CONSTRAINT FK_KelasKuliah_MK FOREIGN KEY (KodeMK) REFERENCES dbo.MataKuliah (KodeMK),
    CONSTRAINT FK_KelasKuliah_TA FOREIGN KEY (IDTahunAkademik) REFERENCES dbo.TahunAkademik (IDTahunAkademik),
    CONSTRAINT CK_KelasKuliah_Kuota CHECK (Kuota > 0)
);
GO

CREATE TABLE dbo.DosenPengampu (
    IDPengampu INT IDENTITY(1,1) NOT NULL,
    IDKelas    INT         NOT NULL,
    IDDosen    INT         NOT NULL,
    PeranDosen VARCHAR(20) NOT NULL,
    CONSTRAINT PK_DosenPengampu PRIMARY KEY (IDPengampu),
    CONSTRAINT UQ_DosenPengampu UNIQUE (IDKelas, IDDosen),
    CONSTRAINT FK_DosenPengampu_Kelas FOREIGN KEY (IDKelas) REFERENCES dbo.KelasKuliah (IDKelas),
    CONSTRAINT FK_DosenPengampu_Dosen FOREIGN KEY (IDDosen) REFERENCES dbo.Dosen (IDDosen),
    CONSTRAINT CK_DosenPengampu_Peran CHECK (PeranDosen IN ('Koordinator','Anggota'))
);
GO

CREATE TABLE dbo.KRS (
    IDKRS            INT IDENTITY(1,1) NOT NULL,
    NIM              VARCHAR(15) NOT NULL,
    IDTahunAkademik  INT         NOT NULL,
    SemesterKe       INT         NOT NULL,
    TanggalPengisian DATE        NOT NULL,
    StatusKRS        VARCHAR(20) NOT NULL CONSTRAINT DF_KRS_Status DEFAULT 'Diajukan',
    CONSTRAINT PK_KRS PRIMARY KEY (IDKRS),
    CONSTRAINT UQ_KRS UNIQUE (NIM, IDTahunAkademik),
    CONSTRAINT FK_KRS_Mahasiswa FOREIGN KEY (NIM) REFERENCES dbo.Mahasiswa (NIM),
    CONSTRAINT FK_KRS_TA FOREIGN KEY (IDTahunAkademik) REFERENCES dbo.TahunAkademik (IDTahunAkademik),
    CONSTRAINT CK_KRS_Sem CHECK (SemesterKe >= 1),
    CONSTRAINT CK_KRS_Status CHECK (StatusKRS IN ('Diajukan','Disetujui','Ditolak'))
);
GO

CREATE TABLE dbo.DetailKRS (
    IDDetailKRS       INT IDENTITY(1,1) NOT NULL,
    IDKRS             INT         NOT NULL,
    IDKelas           INT         NOT NULL,
    StatusPengambilan VARCHAR(15) NOT NULL CONSTRAINT DF_DetailKRS_Status DEFAULT 'Baru',
    CONSTRAINT PK_DetailKRS PRIMARY KEY (IDDetailKRS),
    CONSTRAINT UQ_DetailKRS UNIQUE (IDKRS, IDKelas),
    CONSTRAINT FK_DetailKRS_KRS   FOREIGN KEY (IDKRS)   REFERENCES dbo.KRS (IDKRS),
    CONSTRAINT FK_DetailKRS_Kelas FOREIGN KEY (IDKelas) REFERENCES dbo.KelasKuliah (IDKelas),
    CONSTRAINT CK_DetailKRS_Status CHECK (StatusPengambilan IN ('Baru','Mengulang','Perbaikan'))
);
GO

/* ============================ C. PENILAIAN ============================ */
CREATE TABLE dbo.Penilaian (
    IDPenilaian         INT IDENTITY(1,1) NOT NULL,
    IDDetailKRS         INT          NOT NULL,
    NilaiAkhir          DECIMAL(5,2) NOT NULL,
    NilaiHuruf          VARCHAR(2)   NOT NULL,
    BobotMutu           DECIMAL(3,2) NOT NULL,
    PersentaseKehadiran DECIMAL(5,2) NOT NULL,
    StatusKelulusan     VARCHAR(15)  NOT NULL,
    CONSTRAINT PK_Penilaian PRIMARY KEY (IDPenilaian),
    CONSTRAINT UQ_Penilaian_DetailKRS UNIQUE (IDDetailKRS),
    CONSTRAINT FK_Penilaian_DetailKRS FOREIGN KEY (IDDetailKRS) REFERENCES dbo.DetailKRS (IDDetailKRS),
    CONSTRAINT CK_Penilaian_Nilai CHECK (NilaiAkhir BETWEEN 0 AND 100),
    CONSTRAINT CK_Penilaian_Huruf CHECK (NilaiHuruf IN ('A','B+','B','C+','C','D','E')),
    CONSTRAINT CK_Penilaian_Bobot CHECK (BobotMutu BETWEEN 0 AND 4),
    CONSTRAINT CK_Penilaian_Hadir CHECK (PersentaseKehadiran BETWEEN 0 AND 100),
    CONSTRAINT CK_Penilaian_Status CHECK (StatusKelulusan IN ('Lulus','Tidak Lulus'))
);
GO

CREATE TABLE dbo.KomponenKelas (
    IDKomponenKelas INT IDENTITY(1,1) NOT NULL,
    IDKelas         INT          NOT NULL,
    IDKomponen      INT          NOT NULL,
    Bobot           DECIMAL(5,2) NOT NULL,
    CONSTRAINT PK_KomponenKelas PRIMARY KEY (IDKomponenKelas),
    CONSTRAINT UQ_KomponenKelas UNIQUE (IDKelas, IDKomponen),
    CONSTRAINT FK_KomponenKelas_Kelas    FOREIGN KEY (IDKelas)    REFERENCES dbo.KelasKuliah (IDKelas),
    CONSTRAINT FK_KomponenKelas_Komponen FOREIGN KEY (IDKomponen) REFERENCES dbo.KomponenPenilaian (IDKomponen),
    CONSTRAINT CK_KomponenKelas_Bobot CHECK (Bobot > 0 AND Bobot <= 100)
);
GO

CREATE TABLE dbo.DetailPenilaian (
    IDDetailPenilaian INT IDENTITY(1,1) NOT NULL,
    IDPenilaian       INT          NOT NULL,
    IDKomponenKelas   INT          NOT NULL,
    Nilai             DECIMAL(5,2) NOT NULL,
    CONSTRAINT PK_DetailPenilaian PRIMARY KEY (IDDetailPenilaian),
    CONSTRAINT UQ_DetailPenilaian UNIQUE (IDPenilaian, IDKomponenKelas),
    CONSTRAINT FK_DetailPenilaian_Penilaian FOREIGN KEY (IDPenilaian)     REFERENCES dbo.Penilaian (IDPenilaian),
    CONSTRAINT FK_DetailPenilaian_Komponen  FOREIGN KEY (IDKomponenKelas) REFERENCES dbo.KomponenKelas (IDKomponenKelas),
    CONSTRAINT CK_DetailPenilaian_Nilai CHECK (Nilai BETWEEN 0 AND 100)
);
GO

/* ======================== D. EVALUASI AKADEMIK ======================== */
CREATE TABLE dbo.RiwayatStatusAkademik (
    IDRiwayat        INT IDENTITY(1,1) NOT NULL,
    NIM              VARCHAR(15)  NOT NULL,
    IDTahunAkademik  INT          NOT NULL,
    StatusAkademik   VARCHAR(20)  NOT NULL,
    TanggalPerubahan DATE         NOT NULL,
    Keterangan       VARCHAR(500) NULL,
    CONSTRAINT PK_RiwayatStatusAkademik PRIMARY KEY (IDRiwayat),
    CONSTRAINT FK_Riwayat_Mahasiswa FOREIGN KEY (NIM) REFERENCES dbo.Mahasiswa (NIM),
    CONSTRAINT FK_Riwayat_TA FOREIGN KEY (IDTahunAkademik) REFERENCES dbo.TahunAkademik (IDTahunAkademik),
    CONSTRAINT CK_Riwayat_Status CHECK (StatusAkademik IN ('Aktif','Cuti','Non-Aktif','Lulus','DO','Mengundurkan Diri'))
);
GO

CREATE TABLE dbo.EvaluasiSemester (
    IDEvaluasi         INT IDENTITY(1,1) NOT NULL,
    NIM                VARCHAR(15)  NOT NULL,
    IDTahunAkademik    INT          NOT NULL,
    SemesterKe         INT          NOT NULL,
    SKSSemester        INT          NOT NULL,
    SKSKumulatif       INT          NOT NULL,
    IPS                DECIMAL(3,2) NOT NULL,
    IPK                DECIMAL(3,2) NOT NULL,
    JumlahMKTidakLulus INT          NOT NULL,
    StatusEvaluasi     VARCHAR(30)  NOT NULL,
    TanggalEvaluasi    DATE         NOT NULL,
    CONSTRAINT PK_EvaluasiSemester PRIMARY KEY (IDEvaluasi),
    CONSTRAINT UQ_EvaluasiSemester UNIQUE (NIM, IDTahunAkademik),
    CONSTRAINT FK_Evaluasi_Mahasiswa FOREIGN KEY (NIM) REFERENCES dbo.Mahasiswa (NIM),
    CONSTRAINT FK_Evaluasi_TA FOREIGN KEY (IDTahunAkademik) REFERENCES dbo.TahunAkademik (IDTahunAkademik),
    CONSTRAINT CK_Evaluasi_IPS CHECK (IPS BETWEEN 0 AND 4),
    CONSTRAINT CK_Evaluasi_IPK CHECK (IPK BETWEEN 0 AND 4),
    CONSTRAINT CK_Evaluasi_SKS CHECK (SKSSemester >= 0 AND SKSKumulatif >= 0 AND JumlahMKTidakLulus >= 0),
    CONSTRAINT CK_Evaluasi_Status CHECK (StatusEvaluasi IN ('Normal','Peringatan','Terancam DO'))
);
GO

/* =================== E. HASIL PREDIKSI MACHINE LEARNING =================== */
CREATE TABLE dbo.ModelML (
    IDModel      INT IDENTITY(1,1) NOT NULL,
    NamaModel    VARCHAR(100) NOT NULL,
    Target       VARCHAR(30)  NOT NULL,
    Versi        VARCHAR(20)  NOT NULL,
    Akurasi      DECIMAL(5,2) NULL,
    TanggalLatih DATE         NOT NULL,
    CONSTRAINT PK_ModelML PRIMARY KEY (IDModel),
    CONSTRAINT UQ_ModelML UNIQUE (NamaModel, Versi),
    CONSTRAINT CK_ModelML_Target CHECK (Target IN ('Kinerja','DO')),
    CONSTRAINT CK_ModelML_Akurasi CHECK (Akurasi IS NULL OR Akurasi BETWEEN 0 AND 100)
);
GO

CREATE TABLE dbo.HasilPrediksi (
    IDPrediksi      INT IDENTITY(1,1) NOT NULL,
    NIM             VARCHAR(15)  NOT NULL,
    IDTahunAkademik INT          NOT NULL,
    IDModel         INT          NOT NULL,
    ProbabilitasDO  DECIMAL(5,4) NULL,
    KategoriRisiko  VARCHAR(20)  NULL,
    PrediksiIPS     DECIMAL(3,2) NULL,
    TanggalPrediksi DATETIME     NOT NULL CONSTRAINT DF_HasilPrediksi_Tgl DEFAULT GETDATE(),
    CONSTRAINT PK_HasilPrediksi PRIMARY KEY (IDPrediksi),
    CONSTRAINT UQ_HasilPrediksi UNIQUE (NIM, IDTahunAkademik, IDModel),
    CONSTRAINT FK_HasilPrediksi_Mahasiswa FOREIGN KEY (NIM) REFERENCES dbo.Mahasiswa (NIM),
    CONSTRAINT FK_HasilPrediksi_TA FOREIGN KEY (IDTahunAkademik) REFERENCES dbo.TahunAkademik (IDTahunAkademik),
    CONSTRAINT FK_HasilPrediksi_Model FOREIGN KEY (IDModel) REFERENCES dbo.ModelML (IDModel),
    CONSTRAINT CK_HasilPrediksi_Prob CHECK (ProbabilitasDO IS NULL OR ProbabilitasDO BETWEEN 0 AND 1),
    CONSTRAINT CK_HasilPrediksi_Risiko CHECK (KategoriRisiko IS NULL OR KategoriRisiko IN ('Rendah','Sedang','Tinggi')),
    CONSTRAINT CK_HasilPrediksi_IPS CHECK (PrediksiIPS IS NULL OR PrediksiIPS BETWEEN 0 AND 4)
);
GO

/* ============================== INDEKS BANTU ============================== */
CREATE INDEX IX_Mahasiswa_Prodi_Angkatan ON dbo.Mahasiswa (IDProgramStudi, Angkatan);
CREATE INDEX IX_Mahasiswa_Status         ON dbo.Mahasiswa (StatusAkademik);
CREATE INDEX IX_KelasKuliah_TA           ON dbo.KelasKuliah (IDTahunAkademik);
CREATE INDEX IX_DetailKRS_Kelas          ON dbo.DetailKRS (IDKelas);
CREATE INDEX IX_DetailPenilaian_Komponen ON dbo.DetailPenilaian (IDKomponenKelas);
CREATE INDEX IX_Riwayat_NIM              ON dbo.RiwayatStatusAkademik (NIM, IDTahunAkademik);
CREATE INDEX IX_Evaluasi_TA              ON dbo.EvaluasiSemester (IDTahunAkademik);
GO

/* ============================================================================
   VALIDASI BOBOT KOMPONEN KELAS (SCALAR FUNCTION & TRIGGER TAHAP AWAL)
   File Definisi : database/dummy/01_CreateTables.sql
   ============================================================================ */

/* ----------------------------------------------------------------------------
   [FUNCTION] dbo.fn_TotalBobotKelas(@IDKelas INT) -> DECIMAL(6,2)
   - Path Definisi : database/dummy/01_CreateTables.sql
   - Fungsi        : Menghitung total penjumlahan bobot (SUM(Bobot)) komponen
                     penilaian pada tabel dbo.KomponenKelas untuk satu kelas.
   - Dipakai di    :
       1. database/dummy/07_Validasi.sql (cek integritas data dummy: memastikan
          tidak ada kelas yang total bobot komponennya <> 100).
   - Catatan       : Versi validasi boolean (BIT = 1 jika tepat 100%) tersedia di
                     dbo.fn_CekTotalBobotKelas (database/dummy/09_Create_Function.sql).
   ---------------------------------------------------------------------------- */
CREATE FUNCTION dbo.fn_TotalBobotKelas (@IDKelas INT)
RETURNS DECIMAL(6,2)
AS
BEGIN
    RETURN (SELECT ISNULL(SUM(Bobot), 0) FROM dbo.KomponenKelas WHERE IDKelas = @IDKelas);
END;
GO

/* ----------------------------------------------------------------------------
   [TRIGGER] dbo.trg_KomponenKelas_MaxBobot
   - Path Definisi : database/dummy/01_CreateTables.sql
   - Tabel & Event : ON dbo.KomponenKelas AFTER INSERT, UPDATE
   - Fungsi        : Validasi tahap awal agar total SUM(Bobot) komponen penilaian
                     dalam satu kelas tidak melebihi 100%. Jika > 100, transaksi
                     otomatis di-ROLLBACK.
   - Terpicu saat  : Setiap INSERT/UPDATE pada tabel dbo.KomponenKelas (misal
                     saat seeding di database/dummy/03_Data_Kelas.sql atau input
                     bobot komponen kelas oleh dosen/admin).
   - Catatan       : Fungsionalitasnya sejalan dengan dbo.trg_ValidasiTotalBobotKomponen
                     di database/dummy/10_Create_Trigger.sql.
   ---------------------------------------------------------------------------- */
CREATE TRIGGER dbo.trg_KomponenKelas_MaxBobot
ON dbo.KomponenKelas
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1
               FROM dbo.KomponenKelas k
               WHERE k.IDKelas IN (SELECT IDKelas FROM inserted)
               GROUP BY k.IDKelas
               HAVING SUM(k.Bobot) > 100)
    BEGIN
        RAISERROR (N'Total bobot komponen dalam satu kelas tidak boleh melebihi 100.', 16, 1);
        ROLLBACK TRANSACTION;
    END
END;
GO

PRINT 'Selesai: 19 tabel, indeks, function, dan trigger berhasil dibuat.';
GO
