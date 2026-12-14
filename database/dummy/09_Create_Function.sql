/* ============================================================================
   09_Create_Function.sql — DEFINISI 4 SCALAR FUNCTION DATABASE SistemAkademik
   Path File : database/dummy/09_Create_Function.sql
   (Catatan: 1 scalar function tambahan dbo.fn_TotalBobotKelas berada di
    database/dummy/01_CreateTables.sql)

   Ringkasan Pemakaian Function:
     1. dbo.fn_KonversiNilaiHuruf     -> 11_Create_Stored_Procedure.sql (sp_HitungNilaiAkhirKelas), 12_Testing.sql
     2. dbo.fn_HitungBobotMutu        -> 11_Create_Stored_Procedure.sql (sp_HitungNilaiAkhirKelas), 12_Testing.sql
     3. dbo.fn_CekTotalBobotKelas     -> 11_Create_Stored_Procedure.sql (sp_HitungNilaiAkhirKelas &
                                         sp_JalankanSiklusAkhirSemester), 12_Testing.sql
     4. dbo.fn_HitungSKSKumulatifLulus-> 11_Create_Stored_Procedure.sql (sp_ProsesEvaluasiSemester), 12_Testing.sql
   ============================================================================ */

/* ----------------------------------------------------------------------------
   [FUNCTION 1] dbo.fn_KonversiNilaiHuruf(@NilaiAkhir DECIMAL(5,2)) -> VARCHAR(2)
   - Path Definisi : database/dummy/09_Create_Function.sql
   - Fungsi        : Mengonversi nilai angka skala 0-100 ke Nilai Huruf mutu
                     (>=80: A, >=73: B+, >=67: B, >=61: C+, >=55: C, >=41: D, <41: E).
   - Dipakai di    :
       1. database/dummy/11_Create_Stored_Procedure.sql -> dbo.sp_HitungNilaiAkhirKelas
          (mengisi kolom Penilaian.NilaiHuruf & sebagai input dbo.fn_HitungBobotMutu).
       2. database/dummy/12_Testing.sql (uji pemanggilan scalar function).
   ---------------------------------------------------------------------------- */
-- 1. Function Konversi Nilai Angka ke Nilai Huruf
CREATE OR ALTER FUNCTION dbo.fn_KonversiNilaiHuruf
(
    @NilaiAkhir DECIMAL(5,2)
)
RETURNS VARCHAR(2)
AS
BEGIN
    DECLARE @NilaiHuruf VARCHAR(2);

    SET @NilaiHuruf = CASE 
        WHEN @NilaiAkhir >= 80.00 THEN 'A'
        WHEN @NilaiAkhir >= 73.00 THEN 'B+'
        WHEN @NilaiAkhir >= 67.00 THEN 'B'
        WHEN @NilaiAkhir >= 61.00 THEN 'C+'
        WHEN @NilaiAkhir >= 55.00 THEN 'C'
        WHEN @NilaiAkhir >= 41.00 THEN 'D'
        ELSE 'E'
    END;

    RETURN @NilaiHuruf;
END;
GO

/* ----------------------------------------------------------------------------
   [FUNCTION 2] dbo.fn_HitungBobotMutu(@NilaiHuruf VARCHAR(2)) -> DECIMAL(3,2)
   - Path Definisi : database/dummy/09_Create_Function.sql
   - Fungsi        : Mengonversi Nilai Huruf menjadi Bobot Mutu (skala 0.00-4.00)
                     sebagai dasar perhitungan IPS dan IPK mahasiswa.
   - Dipakai di    :
       1. database/dummy/11_Create_Stored_Procedure.sql -> dbo.sp_HitungNilaiAkhirKelas
          (mengisi kolom Penilaian.BobotMutu saat kalkulasi nilai akhir kelas).
       2. database/dummy/12_Testing.sql (uji pemanggilan scalar function).
   ---------------------------------------------------------------------------- */
-- 2. Function Konversi Nilai Huruf ke Bobot Mutu
CREATE OR ALTER FUNCTION dbo.fn_HitungBobotMutu
(
    @NilaiHuruf VARCHAR(2)
)
RETURNS DECIMAL(3,2)
AS
BEGIN
    DECLARE @BobotMutu DECIMAL(3,2);

    SET @BobotMutu = CASE @NilaiHuruf
        WHEN 'A'  THEN 4.00
        WHEN 'B+' THEN 3.50
        WHEN 'B'  THEN 3.00
        WHEN 'C+' THEN 2.50
        WHEN 'C'  THEN 2.00
        WHEN 'D'  THEN 1.00
        ELSE 0.00
    END;

    RETURN @BobotMutu;
END;
GO

/* ----------------------------------------------------------------------------
   [FUNCTION 3] dbo.fn_CekTotalBobotKelas(@IDKelas INT) -> BIT
   - Path Definisi : database/dummy/09_Create_Function.sql
   - Fungsi        : Memvalidasi apakah total bobot komponen penilaian pada tabel
                     dbo.KomponenKelas untuk @IDKelas tepat = 100.00% (return 1=valid, 0=tidak).
   - Dipakai di    :
       1. database/dummy/11_Create_Stored_Procedure.sql -> dbo.sp_HitungNilaiAkhirKelas
          (validasi sebelum menghitung NilaiAkhir kelas).
       2. database/dummy/11_Create_Stored_Procedure.sql -> dbo.sp_JalankanSiklusAkhirSemester
          (filter cursor cur_Kelas agar hanya kelas dengan bobot 100% yang diproses).
       3. database/dummy/12_Testing.sql (uji pemanggilan scalar function).
   ---------------------------------------------------------------------------- */
-- 3. Function Validasi Total Bobot Komponen Kelas (= 100%)
CREATE OR ALTER FUNCTION dbo.fn_CekTotalBobotKelas
(
    @IDKelas INT
)
RETURNS BIT
AS
BEGIN
    DECLARE @TotalBobot DECIMAL(5,2);

    SELECT @TotalBobot = ISNULL(SUM(Bobot), 0)
    FROM dbo.KomponenKelas
    WHERE IDKelas = @IDKelas;

    IF @TotalBobot = 100.00
        RETURN 1;

    RETURN 0;
END;
GO

/* ----------------------------------------------------------------------------
   [FUNCTION 4] dbo.fn_HitungSKSKumulatifLulus(@NIM VARCHAR(15), @NomorUrutTA INT) -> INT
   - Path Definisi : database/dummy/09_Create_Function.sql
   - Fungsi        : Menghitung total SKS mata kuliah berstatus 'Lulus' dari
                     seluruh KRS berstatus 'Disetujui' sampai periode NomorUrut <= @NomorUrutTA.
   - Dipakai di    :
       1. database/dummy/11_Create_Stored_Procedure.sql -> dbo.sp_ProsesEvaluasiSemester
          (dipanggil di CTE RekapKumulatif untuk mengisi EvaluasiSemester.SKSKumulatif,
          yang selanjutnya menjadi fitur ML F9_SKSKumulatif & F17_RasioSKSKurikulum
          pada dbo.vw_DatasetML_PrediksiKelulusan dan Summary Report frontend).
       2. database/dummy/12_Testing.sql (uji pemanggilan scalar function).
   ---------------------------------------------------------------------------- */
-- 4. Function Hitung Total SKS Kumulatif Lulus Mahasiswa
CREATE OR ALTER FUNCTION dbo.fn_HitungSKSKumulatifLulus
(
    @NIM VARCHAR(15),
    @NomorUrutTA INT
)
RETURNS INT
AS
BEGIN
    DECLARE @TotalSKS INT;

    SELECT @TotalSKS = ISNULL(SUM(mk.SKS), 0)
    FROM dbo.KRS k
    INNER JOIN dbo.TahunAkademik ta ON k.IDTahunAkademik = ta.IDTahunAkademik
    INNER JOIN dbo.DetailKRS dk ON k.IDKRS = dk.IDKRS
    INNER JOIN dbo.KelasKuliah kk ON dk.IDKelas = kk.IDKelas
    INNER JOIN dbo.MataKuliah mk ON kk.KodeMK = mk.KodeMK
    INNER JOIN dbo.Penilaian p ON dk.IDDetailKRS = p.IDDetailKRS
    WHERE k.NIM = @NIM
      AND k.StatusKRS = 'Disetujui'
      AND p.StatusKelulusan = 'Lulus'
      AND ta.NomorUrut <= @NomorUrutTA;

    RETURN @TotalSKS;
END;
GO
