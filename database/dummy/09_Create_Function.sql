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
