-- 1. SP Pengajuan Detail KRS (Validasi Kuota, Prasyarat, & Status Pengambilan)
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

    SELECT @NIM = k.NIM, @IDKurikulum = m.IDKurikulum
    FROM dbo.KRS k
    INNER JOIN dbo.Mahasiswa m ON k.NIM = m.NIM
    WHERE k.IDKRS = @IDKRS;

    IF @NIM IS NULL
    BEGIN
        RAISERROR('IDKRS tidak ditemukan.', 16, 1);
        RETURN;
    END

    SELECT @KodeMK = KodeMK, @Kuota = Kuota
    FROM dbo.KelasKuliah
    WHERE IDKelas = @IDKelas;

    IF @KodeMK IS NULL
    BEGIN
        RAISERROR('IDKelas tidak ditemukan.', 16, 1);
        RETURN;
    END

    SELECT @JumlahTerisi = COUNT(*)
    FROM dbo.DetailKRS dk
    INNER JOIN dbo.KRS k ON dk.IDKRS = k.IDKRS
    WHERE dk.IDKelas = @IDKelas AND k.StatusKRS IN ('Diajukan', 'Disetujui');

    IF @JumlahTerisi >= @Kuota
    BEGIN
        RAISERROR('Gagal: Kuota kelas sudah penuh.', 16, 1);
        RETURN;
    END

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

    INSERT INTO dbo.DetailKRS (IDKRS, IDKelas, StatusPengambilan)
    VALUES (@IDKRS, @IDKelas, @StatusPengambilan);
END;
GO

-- 2. SP Perhitungan Nilai Akhir, Huruf, Bobot, & Status Kelulusan Kelas
CREATE OR ALTER PROCEDURE dbo.sp_HitungNilaiAkhirKelas
    @IDKelas INT
AS
BEGIN
    SET NOCOUNT ON;

    IF dbo.fn_CekTotalBobotKelas(@IDKelas) = 0
    BEGIN
        RAISERROR('Gagal: Total bobot komponen penilaian pada kelas ID %d belum tepat 100%%.', 16, 1, @IDKelas);
        RETURN;
    END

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
        p.NilaiHuruf = dbo.fn_KonversiNilaiHuruf(kn.NilaiAkhirHitung),
        p.BobotMutu = dbo.fn_HitungBobotMutu(dbo.fn_KonversiNilaiHuruf(kn.NilaiAkhirHitung)),
        p.StatusKelulusan = CASE 
            WHEN kn.NilaiAkhirHitung >= 55.00 AND kn.PersentaseKehadiran >= 75.00 THEN 'Lulus'
            ELSE 'Tidak Lulus'
        END
    FROM dbo.Penilaian p
    INNER JOIN KalkulasiNilai kn ON p.IDPenilaian = kn.IDPenilaian;
END;
GO

-- 3. SP Rekapitulasi Evaluasi Akademik Akhir Semester (IPS, IPK, SKS, Status)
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
            dbo.fn_HitungSKSKumulatifLulus(rs.NIM, @NomorUrutTA) AS SKSKumulatif,
            ISNULL(kum.IPK, 0.00) AS IPK,
            kur.MinIPKLulus,
            kur.MaksMasaStudi
        FROM RekapSemester rs
        INNER JOIN dbo.Mahasiswa m ON rs.NIM = m.NIM
        INNER JOIN dbo.Kurikulum kur ON m.IDKurikulum = kur.IDKurikulum
        OUTER APPLY (
            SELECT 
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

-- 4. SP Pembaruan Status Akademik & Pencatatan Riwayat Status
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

        UPDATE dbo.Mahasiswa
        SET 
            StatusAkademik = @StatusBaru,
            TanggalLulus = CASE WHEN @StatusBaru = 'Lulus' THEN CAST(GETDATE() AS DATE) ELSE NULL END
        WHERE NIM = @NIM;

        IF @@ROWCOUNT = 0
        BEGIN
            RAISERROR('NIM mahasiswa tidak ditemukan.', 16, 1);
        END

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

-- 5. SP Ekstraksi Dataset Machine Learning per Batas Semester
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

-- 6. SP Master Orkestrator Siklus Akhir Semester (Menyatukan Seluruh Proses)
CREATE OR ALTER PROCEDURE dbo.sp_JalankanSiklusAkhirSemester
    @IDTahunAkademik INT,
    @BatasSemesterML INT = 4
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @IDKelasLoop INT,
            @NomorUrutTA INT,
            @NIMLulus VARCHAR(15);

    SELECT @NomorUrutTA = NomorUrut 
    FROM dbo.TahunAkademik 
    WHERE IDTahunAkademik = @IDTahunAkademik;

    IF @NomorUrutTA IS NULL
    BEGIN
        RAISERROR('IDTahunAkademik tidak valid.', 16, 1);
        RETURN;
    END

    DECLARE cur_Kelas CURSOR LOCAL FAST_FORWARD FOR
        SELECT IDKelas 
        FROM dbo.KelasKuliah 
        WHERE IDTahunAkademik = @IDTahunAkademik
          AND dbo.fn_CekTotalBobotKelas(IDKelas) = 1;

    OPEN cur_Kelas;
    FETCH NEXT FROM cur_Kelas INTO @IDKelasLoop;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        EXEC dbo.sp_HitungNilaiAkhirKelas @IDKelas = @IDKelasLoop;
        FETCH NEXT FROM cur_Kelas INTO @IDKelasLoop;
    END

    CLOSE cur_Kelas;
    DEALLOCATE cur_Kelas;

    EXEC dbo.sp_ProsesEvaluasiSemester @IDTahunAkademik = @IDTahunAkademik;

    DECLARE cur_Lulus CURSOR LOCAL FAST_FORWARD FOR
        SELECT es.NIM
        FROM dbo.EvaluasiSemester es
        INNER JOIN dbo.Mahasiswa m ON es.NIM = m.NIM
        INNER JOIN dbo.Kurikulum kur ON m.IDKurikulum = kur.IDKurikulum
        WHERE es.IDTahunAkademik = @IDTahunAkademik
          AND m.StatusAkademik = 'Aktif'
          AND es.SKSKumulatif >= kur.TotalSKSLulus
          AND es.IPK >= kur.MinIPKLulus;

    OPEN cur_Lulus;
    FETCH NEXT FROM cur_Lulus INTO @NIMLulus;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        EXEC dbo.sp_UbahStatusAkademikMahasiswa 
            @NIM = @NIMLulus,
            @IDTahunAkademik = @IDTahunAkademik,
            @StatusBaru = 'Lulus',
            @Keterangan = 'Dinyatakan lulus otomatis pada evaluasi akhir semester';

        FETCH NEXT FROM cur_Lulus INTO @NIMLulus;
    END

    CLOSE cur_Lulus;
    DEALLOCATE cur_Lulus;

    EXEC dbo.sp_EkstrakDatasetML_BySemester 
        @BatasSemesterKe = @BatasSemesterML, 
        @HanyaDataTraining = 1;
END;
GO
