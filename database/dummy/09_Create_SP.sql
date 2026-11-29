CREATE OR ALTER PROCEDURE dbo.sp_AjukanDetailKRS
    @IDKRS INT,
    @IDKelas INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @NIM VARCHAR(15),
            @IDKurikulum INT,
            @KodeMK VARCHAR(10),
            @KodeMKPrasyarat VARCHAR(10),
            @Kuota INT,
            @JumlahTerisi INT,
            @StatusPengambilan VARCHAR(15);

    -- Ambil identitas mahasiswa dan kurikulum dari KRS
    SELECT @NIM = k.NIM, @IDKurikulum = m.IDKurikulum
    FROM dbo.KRS k
    INNER JOIN dbo.Mahasiswa m ON k.NIM = m.NIM
    WHERE k.IDKRS = @IDKRS;

    IF @NIM IS NULL
    BEGIN
        RAISERROR('IDKRS tidak ditemukan.', 16, 1);
        RETURN;
    END

    -- Ambil KodeMK dan Kuota kelas tujuan
    SELECT @KodeMK = KodeMK, @Kuota = Kuota
    FROM dbo.KelasKuliah
    WHERE IDKelas = @IDKelas;

    IF @KodeMK IS NULL
    BEGIN
        RAISERROR('IDKelas tidak ditemukan.', 16, 1);
        RETURN;
    END

    -- 1. Validasi Sisa Kuota Kelas
    SELECT @JumlahTerisi = COUNT(*)
    FROM dbo.DetailKRS dk
    INNER JOIN dbo.KRS k ON dk.IDKRS = k.IDKRS
    WHERE dk.IDKelas = @IDKelas AND k.StatusKRS IN ('Diajukan', 'Disetujui');

    IF @JumlahTerisi >= @Kuota
    BEGIN
        RAISERROR('Gagal: Kuota kelas sudah penuh.', 16, 1);
        RETURN;
    END

    -- 2. Validasi Mata Kuliah Prasyarat berdasarkan Kurikulum mahasiswa
    SELECT @KodeMKPrasyarat = KodeMKPrasyarat
    FROM dbo.KurikulumDetail
    WHERE IDKurikulum = @IDKurikulum AND KodeMK = @KodeMK;

    IF @KodeMKPrasyarat IS NOT NULL
    BEGIN
        IF NOT EXISTS (
            SELECT 1
            FROM dbo.Penilaian p
            INNER JOIN dbo.DetailKRS dk ON p.IDDetailKRS = dk.IDDetailKRS
            INNER JOIN dbo.KRS k ON dk.IDKRS = k.IDKRS
            INNER JOIN dbo.KelasKuliah kk ON dk.IDKelas = kk.IDKelas
            WHERE k.NIM = @NIM 
              AND kk.KodeMK = @KodeMKPrasyarat 
              AND p.StatusKelulusan = 'Lulus'
        )
        BEGIN
            RAISERROR('Gagal: Mahasiswa belum lulus mata kuliah prasyarat (%s).', 16, 1, @KodeMKPrasyarat);
            RETURN;
        END
    END

    -- 3. Penentuan Otomatis StatusPengambilan (Baru / Mengulang / Perbaikan)
    IF EXISTS (
        SELECT 1
        FROM dbo.Penilaian p
        INNER JOIN dbo.DetailKRS dk ON p.IDDetailKRS = dk.IDDetailKRS
        INNER JOIN dbo.KRS k ON dk.IDKRS = k.IDKRS
        INNER JOIN dbo.KelasKuliah kk ON dk.IDKelas = kk.IDKelas
        WHERE k.NIM = @NIM AND kk.KodeMK = @KodeMK AND p.StatusKelulusan = 'Tidak Lulus'
    )
        SET @StatusPengambilan = 'Mengulang';
    ELSE IF EXISTS (
        SELECT 1
        FROM dbo.Penilaian p
        INNER JOIN dbo.DetailKRS dk ON p.IDDetailKRS = dk.IDDetailKRS
        INNER JOIN dbo.KRS k ON dk.IDKRS = k.IDKRS
        INNER JOIN dbo.KelasKuliah kk ON dk.IDKelas = kk.IDKelas
        WHERE k.NIM = @NIM AND kk.KodeMK = @KodeMK AND p.StatusKelulusan = 'Lulus'
    )
        SET @StatusPengambilan = 'Perbaikan';
    ELSE
        SET @StatusPengambilan = 'Baru';

    -- Insert ke DetailKRS
    INSERT INTO dbo.DetailKRS (IDKRS, IDKelas, StatusPengambilan)
    VALUES (@IDKRS, @IDKelas, @StatusPengambilan);
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_HitungNilaiAkhirKelas
    @IDKelas INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @TotalBobot DECIMAL(5,2),
            @TotalBobotStr VARCHAR(10);

    -- Validasi tahap kedua sesuai rancangan: total bobot komponen kelas harus tepat 100%
    SELECT @TotalBobot = ISNULL(SUM(Bobot), 0)
    FROM dbo.KomponenKelas
    WHERE IDKelas = @IDKelas;

    IF @TotalBobot <> 100.00
    BEGIN
        SET @TotalBobotStr = CAST(@TotalBobot AS VARCHAR(10));
        RAISERROR('Gagal: Total bobot komponen penilaian pada kelas ini adalah %s%%. Harus tepat 100%% sebelum nilai akhir dihitung.', 16, 1, @TotalBobotStr);
        RETURN;
    END

    -- Hitung nilai akhir berbobot dan perbarui tabel Penilaian
    ;WITH KalkulasiNilai AS (
        SELECT 
            p.IDPenilaian,
            p.PersentaseKehadiran,
            CAST(SUM(dp.Nilai * (kk.Bobot / 100.0)) AS DECIMAL(5,2)) AS NilaiAkhirHitung
        FROM dbo.Penilaian p
        INNER JOIN dbo.DetailKRS dk ON p.IDDetailKRS = dk.IDDetailKRS
        INNER JOIN dbo.DetailPenilaian dp ON p.IDPenilaian = dp.IDPenilaian
        INNER JOIN dbo.KomponenKelas kk ON dp.IDKomponenKelas = kk.IDKomponenKelas
        WHERE dk.IDKelas = @IDKelas
        GROUP BY p.IDPenilaian, p.PersentaseKehadiran
    )
    UPDATE p
    SET 
        p.NilaiAkhir = kn.NilaiAkhirHitung,
        p.NilaiHuruf = CASE 
            WHEN kn.NilaiAkhirHitung >= 85 THEN 'A'
            WHEN kn.NilaiAkhirHitung >= 80 THEN 'B+'
            WHEN kn.NilaiAkhirHitung >= 70 THEN 'B'
            WHEN kn.NilaiAkhirHitung >= 65 THEN 'C+'
            WHEN kn.NilaiAkhirHitung >= 55 THEN 'C'
            WHEN kn.NilaiAkhirHitung >= 40 THEN 'D'
            ELSE 'E'
        END,
        p.BobotMutu = CASE 
            WHEN kn.NilaiAkhirHitung >= 85 THEN 4.00
            WHEN kn.NilaiAkhirHitung >= 80 THEN 3.50
            WHEN kn.NilaiAkhirHitung >= 70 THEN 3.00
            WHEN kn.NilaiAkhirHitung >= 65 THEN 2.50
            WHEN kn.NilaiAkhirHitung >= 55 THEN 2.00
            WHEN kn.NilaiAkhirHitung >= 40 THEN 1.00
            ELSE 0.00
        END,
        p.StatusKelulusan = CASE 
            WHEN kn.NilaiAkhirHitung >= 55 AND kn.PersentaseKehadiran >= 75.00 THEN 'Lulus'
            ELSE 'Tidak Lulus'
        END
    FROM dbo.Penilaian p
    INNER JOIN KalkulasiNilai kn ON p.IDPenilaian = kn.IDPenilaian;
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_ProsesEvaluasiSemester
    @IDTahunAkademik INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @NomorUrutTA INT;
    SELECT @NomorUrutTA = NomorUrut FROM dbo.TahunAkademik WHERE IDTahunAkademik = @IDTahunAkademik;

    IF @NomorUrutTA IS NULL
    BEGIN
        RAISERROR('IDTahunAkademik tidak ditemukan.', 16, 1);
        RETURN;
    END

    ;WITH RekapSemester AS (
        SELECT 
            k.NIM,
            k.IDTahunAkademik,
            k.SemesterKe,
            SUM(mk.SKS) AS SKSSemester,
            CAST(SUM(mk.SKS * p.BobotMutu) / NULLIF(SUM(mk.SKS), 0) AS DECIMAL(3,2)) AS IPS,
            SUM(CASE WHEN p.StatusKelulusan = 'Tidak Lulus' THEN 1 ELSE 0 END) AS JumlahMKTidakLulus
        FROM dbo.KRS k
        INNER JOIN dbo.DetailKRS dk ON k.IDKRS = dk.IDKRS
        INNER JOIN dbo.KelasKuliah kk ON dk.IDKelas = kk.IDKelas
        INNER JOIN dbo.MataKuliah mk ON kk.KodeMK = mk.KodeMK
        INNER JOIN dbo.Penilaian p ON dk.IDDetailKRS = p.IDDetailKRS
        WHERE k.IDTahunAkademik = @IDTahunAkademik
          AND k.StatusKRS = 'Disetujui'
        GROUP BY k.NIM, k.IDTahunAkademik, k.SemesterKe
    ),
    RekapKumulatif AS (
        SELECT 
            rs.NIM,
            rs.IDTahunAkademik,
            rs.SemesterKe,
            rs.SKSSemester,
            rs.IPS,
            rs.JumlahMKTidakLulus,
            ISNULL(kum.SKSKumulatif, 0) AS SKSKumulatif,
            ISNULL(kum.IPK, 0.00) AS IPK,
            kur.MinIPKLulus,
            kur.MaksMasaStudi
        FROM RekapSemester rs
        INNER JOIN dbo.Mahasiswa m ON rs.NIM = m.NIM
        INNER JOIN dbo.Kurikulum kur ON m.IDKurikulum = kur.IDKurikulum
        OUTER APPLY (
            SELECT 
                SUM(CASE WHEN p2.StatusKelulusan = 'Lulus' THEN mk2.SKS ELSE 0 END) AS SKSKumulatif,
                CAST(SUM(mk2.SKS * p2.BobotMutu) / NULLIF(SUM(mk2.SKS), 0) AS DECIMAL(3,2)) AS IPK
            FROM dbo.KRS k2
            INNER JOIN dbo.TahunAkademik ta2 ON k2.IDTahunAkademik = ta2.IDTahunAkademik
            INNER JOIN dbo.DetailKRS dk2 ON k2.IDKRS = dk2.IDKRS
            INNER JOIN dbo.KelasKuliah kk2 ON dk2.IDKelas = kk2.IDKelas
            INNER JOIN dbo.MataKuliah mk2 ON kk2.KodeMK = mk2.KodeMK
            INNER JOIN dbo.Penilaian p2 ON dk2.IDDetailKRS = p2.IDDetailKRS
            WHERE k2.NIM = rs.NIM
              AND k2.StatusKRS = 'Disetujui'
              AND ta2.NomorUrut <= @NomorUrutTA
        ) kum
    )
    MERGE dbo.EvaluasiSemester AS target
    USING RekapKumulatif AS src
    ON (target.NIM = src.NIM AND target.IDTahunAkademik = src.IDTahunAkademik)
    WHEN MATCHED THEN
        UPDATE SET 
            SemesterKe = src.SemesterKe,
            SKSSemester = src.SKSSemester,
            SKSKumulatif = src.SKSKumulatif,
            IPS = src.IPS,
            IPK = src.IPK,
            JumlahMKTidakLulus = src.JumlahMKTidakLulus,
            StatusEvaluasi = CASE 
                WHEN src.IPK < 1.50 OR src.SemesterKe >= src.MaksMasaStudi THEN 'Terancam DO'
                WHEN src.IPK < src.MinIPKLulus OR src.JumlahMKTidakLulus >= 2 THEN 'Peringatan'
                ELSE 'Normal'
            END,
            TanggalEvaluasi = CAST(GETDATE() AS DATE)
    WHEN NOT MATCHED THEN
        INSERT (NIM, IDTahunAkademik, SemesterKe, SKSSemester, SKSKumulatif, IPS, IPK, JumlahMKTidakLulus, StatusEvaluasi, TanggalEvaluasi)
        VALUES (
            src.NIM, src.IDTahunAkademik, src.SemesterKe, src.SKSSemester, src.SKSKumulatif, src.IPS, src.IPK, src.JumlahMKTidakLulus,
            CASE 
                WHEN src.IPK < 1.50 OR src.SemesterKe >= src.MaksMasaStudi THEN 'Terancam DO'
                WHEN src.IPK < src.MinIPKLulus OR src.JumlahMKTidakLulus >= 2 THEN 'Peringatan'
                ELSE 'Normal'
            END,
            CAST(GETDATE() AS DATE)
        );
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_UbahStatusAkademikMahasiswa
    @NIM VARCHAR(15),
    @IDTahunAkademik INT,
    @StatusBaru VARCHAR(20),
    @Keterangan VARCHAR(500) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    BEGIN TRY
        BEGIN TRANSACTION;

        -- 1. Update tabel Mahasiswa (otomatis mengisi TanggalLulus agar mematuhi CHECK constraint)
        UPDATE dbo.Mahasiswa
        SET 
            StatusAkademik = @StatusBaru,
            TanggalLulus = CASE WHEN @StatusBaru = 'Lulus' THEN CAST(GETDATE() AS DATE) ELSE NULL END
        WHERE NIM = @NIM;

        IF @@ROWCOUNT = 0
        BEGIN
            RAISERROR('NIM mahasiswa tidak ditemukan.', 16, 1);
        END

        -- 2. Catat jejak historis ke tabel RiwayatStatusAkademik
        INSERT INTO dbo.RiwayatStatusAkademik (NIM, IDTahunAkademik, StatusAkademik, TanggalPerubahan, Keterangan)
        VALUES (@NIM, @IDTahunAkademik, @StatusBaru, CAST(GETDATE() AS DATE), @Keterangan);

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

CREATE OR ALTER PROCEDURE dbo.sp_EkstrakDatasetML_BySemester
    @BatasSemesterKe INT,
    @HanyaDataTraining BIT = 1
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        v.NIM,
        v.KodeProgramStudi,
        v.Angkatan,
        v.JenisKelamin,
        v.UsiaSaatMasuk,
        v.JalurMasuk,
        v.NilaiSeleksiMasuk,
        v.SemesterKe,
        v.SKSSemester,
        v.SKSKumulatif,
        v.RasioSKSKurikulum,
        v.IPS,
        v.IPK,
        -- Fitur rekayasa (Feature Engineering): tren perubahan IPS dibanding semester sebelumnya
        CAST(v.IPS - LAG(v.IPS, 1, v.IPS) OVER (PARTITION BY v.NIM ORDER BY v.SemesterKe) AS DECIMAL(4,2)) AS TrenPerubahanIPS,
        v.JumlahMKTidakLulus,
        v.JumlahMKMengulang,
        v.RataRataKehadiran,
        v.TotalSemesterCuti,
        v.StatusEvaluasi,
        v.TargetKelulusan
    FROM dbo.vw_DatasetML_PrediksiKelulusan v
    WHERE v.SemesterKe <= @BatasSemesterKe
      AND (
            (@HanyaDataTraining = 1 AND v.TargetKelulusan IS NOT NULL)
            OR (@HanyaDataTraining = 0 AND v.TargetKelulusan IS NULL)
          )
    ORDER BY v.NIM, v.SemesterKe;
END;
GO
