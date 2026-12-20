/* ============================================================================
   11_Create_Stored_Procedure.sql — DEFINISI 6 STORED PROCEDURE SistemAkademik
   Path File : database/dummy/11_Create_Stored_Procedure.sql

   Peta Pemakaian Seluruh Stored Procedure:
     1. dbo.sp_AjukanDetailKRS              -> 12_Testing.sql (memicu Trigger 2 & 3 di 10_Create_Trigger.sql)
     2. dbo.sp_HitungNilaiAkhirKelas        -> sp_JalankanSiklusAkhirSemester (file ini), 12_Testing.sql
                                               (memanggil 3 Function di 09_Create_Function.sql)
     3. dbo.sp_ProsesEvaluasiSemester       -> sp_JalankanSiklusAkhirSemester (file ini), 12_Testing.sql
                                               (memanggil 1 Function di 09_Create_Function.sql)
     4. dbo.sp_UbahStatusAkademikMahasiswa  -> sp_JalankanSiklusAkhirSemester (file ini), 12_Testing.sql
                                               (memicu Trigger 4 di 10_Create_Trigger.sql)
     5. dbo.sp_EkstrakDatasetML_BySemester  -> database/main.py (via database/.env DB_SP_EKSTRAK_ML),
                                               database/dummy/train_and_predict.py,
                                               sp_JalankanSiklusAkhirSemester (file ini), 12_Testing.sql
                                               (membaca View 3 di 08_Create_View.sql)
     6. dbo.sp_JalankanSiklusAkhirSemester  -> 12_Testing.sql (Master Orkestrator SP 2, 3, 4, 5)
   ============================================================================ */

/* ----------------------------------------------------------------------------
   [STORED PROCEDURE 1] dbo.sp_AjukanDetailKRS(@IDKRS INT, @IDKelas INT)
   - Path Definisi : database/dummy/11_Create_Stored_Procedure.sql
   - Fungsi        : Menangani pengajuan mata kuliah ke dbo.DetailKRS dengan validasi
                     eksistensi KRS & kelas, validasi kuota kelas, cek prasyarat MK
                     (dbo.KurikulumDetail.KodeMKPrasyarat), serta penentuan otomatis
                     StatusPengambilan ('Mengulang', 'Perbaikan', atau 'Baru').
   - Trigger yang otomatis terpicu saat INSERT INTO dbo.DetailKRS (baris bawah):
       * dbo.trg_AutoCreatePenilaian  (database/dummy/10_Create_Trigger.sql)
       * dbo.trg_ValidasiBatasSKS_KRS (database/dummy/10_Create_Trigger.sql)
   - Dipakai di    :
       1. database/dummy/12_Testing.sql (EXEC dbo.sp_AjukanDetailKRS)
   ---------------------------------------------------------------------------- */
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

    -- [MEMICU TRIGGER OTOMATIS] INSERT ke dbo.DetailKRS akan langsung menjalankan:
    --   1. dbo.trg_AutoCreatePenilaian  (database/dummy/10_Create_Trigger.sql) -> buat baris awal dbo.Penilaian
    --   2. dbo.trg_ValidasiBatasSKS_KRS (database/dummy/10_Create_Trigger.sql) -> cek total SKS <= 24
    INSERT INTO dbo.DetailKRS (IDKRS, IDKelas, StatusPengambilan)
    VALUES (@IDKRS, @IDKelas, @StatusPengambilan);
END;
GO

/* ----------------------------------------------------------------------------
   [STORED PROCEDURE 2] dbo.sp_HitungNilaiAkhirKelas(@IDKelas INT)
   - Path Definisi : database/dummy/11_Create_Stored_Procedure.sql
   - Fungsi        : Menghitung NilaiAkhir = SUM(Nilai * Bobot / 100.0) seluruh
                     mahasiswa dalam satu kelas, mengonversi ke NilaiHuruf &
                     BobotMutu, serta menetapkan StatusKelulusan ('Lulus' jika
                     NilaiAkhir >= 55.00 AND PersentaseKehadiran >= 75.00).
   - Function yang dipanggil di dalam SP ini (database/dummy/09_Create_Function.sql):
       * dbo.fn_CekTotalBobotKelas(@IDKelas)
       * dbo.fn_KonversiNilaiHuruf(kn.NilaiAkhirHitung)
       * dbo.fn_HitungBobotMutu(...)
   - Dipakai di    :
       1. database/dummy/11_Create_Stored_Procedure.sql -> dbo.sp_JalankanSiklusAkhirSemester
       2. database/dummy/12_Testing.sql (EXEC dbo.sp_HitungNilaiAkhirKelas)
   ---------------------------------------------------------------------------- */
-- 2. SP Perhitungan Nilai Akhir, Huruf, Bobot, & Status Kelulusan Kelas
CREATE OR ALTER PROCEDURE dbo.sp_HitungNilaiAkhirKelas
    @IDKelas INT
AS
BEGIN
    SET NOCOUNT ON;

    -- [PEMANGGILAN FUNCTION] dbo.fn_CekTotalBobotKelas (database/dummy/09_Create_Function.sql)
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
        -- [PEMANGGILAN FUNCTION] dbo.fn_KonversiNilaiHuruf & dbo.fn_HitungBobotMutu (database/dummy/09_Create_Function.sql)
        p.NilaiHuruf = dbo.fn_KonversiNilaiHuruf(kn.NilaiAkhirHitung),
        p.BobotMutu = dbo.fn_HitungBobotMutu(dbo.fn_KonversiNilaiHuruf(kn.NilaiAkhirHitung)),
        p.StatusKelulusan = CASE 
            WHEN kn.PersentaseKehadiran < 75.00 THEN 'Tidak Lulus'
            WHEN kn.NilaiAkhirHitung >= 55.00 AND kn.PersentaseKehadiran >= 75.00 THEN 'Lulus'
            ELSE 'Tidak Lulus'
        END
    FROM dbo.Penilaian p
    INNER JOIN KalkulasiNilai kn ON p.IDPenilaian = kn.IDPenilaian;

    -- Pastikan setiap peserta kelas dengan kehadiran < 75% otomatis berstatus 'Tidak Lulus'
    UPDATE p
    SET p.StatusKelulusan = 'Tidak Lulus'
    FROM dbo.Penilaian p
    INNER JOIN dbo.DetailKRS dk ON p.IDDetailKRS = dk.IDDetailKRS
    WHERE dk.IDKelas = @IDKelas
      AND p.PersentaseKehadiran < 75.00;
END;
GO

/* ----------------------------------------------------------------------------
   [STORED PROCEDURE 3] dbo.sp_ProsesEvaluasiSemester(@IDTahunAkademik INT)
   - Path Definisi : database/dummy/11_Create_Stored_Procedure.sql
   - Fungsi        : Merekap evaluasi akhir semester seluruh mahasiswa dengan KRS
                     'Disetujui' (SKSSemester, IPS, SKSKumulatif, IPK, JumlahMKTidakLulus,
                     dan StatusEvaluasi: 'Terancam DO' / 'Peringatan' / 'Normal') lalu
                     menyimpannya (MERGE/UPSERT) ke tabel dbo.EvaluasiSemester.
                     Hasil tabel dbo.EvaluasiSemester ini menjadi fondasi fitur ML
                     pada dbo.vw_DatasetML_PrediksiKelulusan (08_Create_View.sql).
   - Function yang dipanggil di dalam SP ini (database/dummy/09_Create_Function.sql):
       * dbo.fn_HitungSKSKumulatifLulus(rs.NIM, @NomorUrutTA)
   - Dipakai di    :
       1. database/dummy/11_Create_Stored_Procedure.sql -> dbo.sp_JalankanSiklusAkhirSemester
       2. database/dummy/12_Testing.sql (EXEC dbo.sp_ProsesEvaluasiSemester)
   ---------------------------------------------------------------------------- */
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
            -- [PEMANGGILAN FUNCTION] dbo.fn_HitungSKSKumulatifLulus (database/dummy/09_Create_Function.sql)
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

/* ----------------------------------------------------------------------------
   [STORED PROCEDURE 4] dbo.sp_UbahStatusAkademikMahasiswa(...)
   - Path Definisi : database/dummy/11_Create_Stored_Procedure.sql
   - Fungsi        : Memperbarui StatusAkademik (dan TanggalLulus jika 'Lulus')
                     pada dbo.Mahasiswa serta mencatat riwayatnya ke
                     dbo.RiwayatStatusAkademik dalam transaksi atomik (TRY/CATCH).
   - Trigger yang otomatis terpicu saat UPDATE dbo.Mahasiswa:
       * dbo.trg_CatatRiwayatStatusOtomatis (database/dummy/10_Create_Trigger.sql)
   - Dipakai di    :
       1. database/dummy/11_Create_Stored_Procedure.sql -> dbo.sp_JalankanSiklusAkhirSemester
          (meluluskan mahasiswa yang memenuhi TotalSKSLulus & MinIPKLulus).
       2. database/dummy/12_Testing.sql (EXEC dbo.sp_UbahStatusAkademikMahasiswa)
   ---------------------------------------------------------------------------- */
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

        -- [MEMICU TRIGGER OTOMATIS] UPDATE StatusAkademik pada dbo.Mahasiswa memicu
        -- dbo.trg_CatatRiwayatStatusOtomatis (database/dummy/10_Create_Trigger.sql).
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

/* ----------------------------------------------------------------------------
   [STORED PROCEDURE 5] dbo.sp_EkstrakDatasetML_BySemester  [SP UTAMA MACHINE LEARNING]
   - Path Definisi : database/dummy/11_Create_Stored_Procedure.sql
   - Fungsi        : Mengekstrak dataset fitur Machine Learning hingga @BatasSemesterKe
                     dari View dbo.vw_DatasetML_PrediksiKelulusan sekaligus menghitung
                     fitur turunan TrenPerubahanIPS memakai window function LAG().
                     * @HanyaDataTraining = 1 -> data berlabel (TargetKelulusan IS NOT NULL)
                       untuk training & evaluasi model Random Forest.
                     * @HanyaDataTraining = 0 -> data mahasiswa aktif/cuti (TargetKelulusan IS NULL)
                       untuk inferensi / prediksi kelulusan.
   - View yang dikonsumsi SP ini:
       * dbo.vw_DatasetML_PrediksiKelulusan (database/dummy/08_Create_View.sql)
   - Dipakai di    :
       1. database/.env (didaftarkan sebagai variabel DB_SP_EKSTRAK_ML)
       2. database/main.py -> build_ml_pipeline()
          (dipanggil 2x: @HanyaDataTraining=1 & @HanyaDataTraining=0 dengan
           @BatasSemesterKe=14 untuk melatih RandomForestClassifier 200 trees
           yang menyuplai GET /api/students & POST /api/simulate -> Frontend HTML)
       3. database/main.py -> health_check() (GET /api/health)
       4. database/dummy/train_and_predict.py
          (dipanggil 2x: @BatasSemesterKe=4, @HanyaDataTraining=1 & 0 untuk
           melatih RandomForestClassifier & RandomForestRegressor batch ->
           disimpan ke dbo.ModelML & dbo.HasilPrediksi -> Streamlit dashboard.py)
       5. database/dummy/11_Create_Stored_Procedure.sql -> dbo.sp_JalankanSiklusAkhirSemester
       6. database/dummy/12_Testing.sql (EXEC dbo.sp_EkstrakDatasetML_BySemester)
   ---------------------------------------------------------------------------- */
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
    -- [PEMANGGILAN VIEW] dbo.vw_DatasetML_PrediksiKelulusan (database/dummy/08_Create_View.sql)
    FROM dbo.vw_DatasetML_PrediksiKelulusan v
    WHERE v.SemesterKe <= @BatasSemesterKe
      AND (
            (@HanyaDataTraining = 1 AND v.TargetKelulusan IS NOT NULL)
            OR (@HanyaDataTraining = 0 AND v.TargetKelulusan IS NULL)
          )
    ORDER BY v.NIM, v.SemesterKe;
END;
GO

/* ----------------------------------------------------------------------------
   [STORED PROCEDURE 6] dbo.sp_JalankanSiklusAkhirSemester  [MASTER ORKESTRATOR]
   - Path Definisi : database/dummy/11_Create_Stored_Procedure.sql
   - Fungsi        : Menyatukan seluruh rangkaian penutupan semester secara berurutan:
                       Tahap 1: Loop cursor kelas valid (dbo.fn_CekTotalBobotKelas = 1)
                                -> EXEC dbo.sp_HitungNilaiAkhirKelas
                       Tahap 2: Rekap IPS, IPK, SKSKumulatif, StatusEvaluasi
                                -> EXEC dbo.sp_ProsesEvaluasiSemester
                       Tahap 3: Loop mahasiswa aktif yg memenuhi SKS & IPK lulus
                                -> EXEC dbo.sp_UbahStatusAkademikMahasiswa ('Lulus')
                       Tahap 4: Ekstraksi dataset training Machine Learning terbaru
                                -> EXEC dbo.sp_EkstrakDatasetML_BySemester
   - Dipakai di    :
       1. database/dummy/12_Testing.sql (EXEC dbo.sp_JalankanSiklusAkhirSemester)
   ---------------------------------------------------------------------------- */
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

    -- [TAHAP 1] Filter kelas berbobot 100% via Function dbo.fn_CekTotalBobotKelas
    --           (database/dummy/09_Create_Function.sql) lalu hitung nilai akhir via SP 2
    DECLARE cur_Kelas CURSOR LOCAL FAST_FORWARD FOR
        SELECT IDKelas 
        FROM dbo.KelasKuliah 
        WHERE IDTahunAkademik = @IDTahunAkademik
          AND dbo.fn_CekTotalBobotKelas(IDKelas) = 1;

    OPEN cur_Kelas;
    FETCH NEXT FROM cur_Kelas INTO @IDKelasLoop;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        -- [PEMANGGILAN SP 2] dbo.sp_HitungNilaiAkhirKelas (file ini)
        EXEC dbo.sp_HitungNilaiAkhirKelas @IDKelas = @IDKelasLoop;
        FETCH NEXT FROM cur_Kelas INTO @IDKelasLoop;
    END

    CLOSE cur_Kelas;
    DEALLOCATE cur_Kelas;

    -- [TAHAP 2] Rekap Evaluasi Semester via [SP 3] dbo.sp_ProsesEvaluasiSemester (file ini)
    EXEC dbo.sp_ProsesEvaluasiSemester @IDTahunAkademik = @IDTahunAkademik;

    -- [TAHAP 3] Kelulusan otomatis mahasiswa aktif yang memenuhi syarat kurikulum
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
        -- [PEMANGGILAN SP 4] dbo.sp_UbahStatusAkademikMahasiswa (file ini)
        -- (otomatis memicu Trigger dbo.trg_CatatRiwayatStatusOtomatis di 10_Create_Trigger.sql)
        EXEC dbo.sp_UbahStatusAkademikMahasiswa 
            @NIM = @NIMLulus,
            @IDTahunAkademik = @IDTahunAkademik,
            @StatusBaru = 'Lulus',
            @Keterangan = 'Dinyatakan lulus otomatis pada evaluasi akhir semester';

        FETCH NEXT FROM cur_Lulus INTO @NIMLulus;
    END

    CLOSE cur_Lulus;
    DEALLOCATE cur_Lulus;

    -- [TAHAP 4] Ekstrak dataset training ML via [SP 5] dbo.sp_EkstrakDatasetML_BySemester (file ini)
    EXEC dbo.sp_EkstrakDatasetML_BySemester 
        @BatasSemesterKe = @BatasSemesterML, 
        @HanyaDataTraining = 1;
END;
GO

/* ----------------------------------------------------------------------------
   [STORED PROCEDURE 7] dbo.sp_SimpanNilaiKomponenMahasiswa(...)
   - Path Definisi : database/dummy/11_Create_Stored_Procedure.sql
   - Fungsi        : Input atau ubah (UPSERT) nilai komponen penilaian mahasiswa
                     (Tugas, UTS, UAS, Praktikum, Proyek, dll.) pada tabel
                     dbo.DetailPenilaian beserta opsional pembaruan
                     PersentaseKehadiran pada dbo.Penilaian.
                     * Memvalidasi Nilai (0-100) dan PersentaseKehadiran (0-100).
                     * Memvalidasi IDDetailKRS & IDKomponenKelas berada pada
                       IDKelas yang sama.
                     * Membuat baris awal dbo.Penilaian otomatis jika belum ada.
                     * Setelah seluruh nilai komponen disimpan, dosen menjalankan
                       dbo.sp_HitungNilaiAkhirKelas untuk menghitung NilaiAkhir,
                       NilaiHuruf, BobotMutu, dan StatusKelulusan.
   ---------------------------------------------------------------------------- */
-- 7. SP Input & Ubah Nilai Komponen Mahasiswa (Sebelum Hitung Nilai Akhir Kelas)
CREATE OR ALTER PROCEDURE dbo.sp_SimpanNilaiKomponenMahasiswa
    @IDDetailKRS         INT,
    @IDKomponenKelas     INT = NULL,
    @Nilai               DECIMAL(5,2) = NULL,
    @PersentaseKehadiran DECIMAL(5,2) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @IDKomponenKelas IS NULL AND @PersentaseKehadiran IS NULL
    BEGIN
        RAISERROR('Gagal: Minimal isi nilai komponen atau persentase kehadiran.', 16, 1);
        RETURN;
    END

    IF @IDKomponenKelas IS NOT NULL AND (@Nilai IS NULL OR @Nilai < 0 OR @Nilai > 100)
    BEGIN
        RAISERROR('Gagal: Nilai komponen harus berada dalam rentang 0 sampai 100.', 16, 1);
        RETURN;
    END

    IF @PersentaseKehadiran IS NOT NULL AND (@PersentaseKehadiran < 0 OR @PersentaseKehadiran > 100)
    BEGIN
        RAISERROR('Gagal: Persentase kehadiran harus berada dalam rentang 0 sampai 100.', 16, 1);
        RETURN;
    END

    DECLARE @IDKelasDetail   INT,
            @IDKelasKomponen INT,
            @IDPenilaian     INT;

    SELECT @IDKelasDetail = IDKelas
    FROM dbo.DetailKRS
    WHERE IDDetailKRS = @IDDetailKRS;

    IF @IDKelasDetail IS NULL
    BEGIN
        RAISERROR('Gagal: IDDetailKRS tidak ditemukan.', 16, 1);
        RETURN;
    END

    IF @IDKomponenKelas IS NOT NULL
    BEGIN
        SELECT @IDKelasKomponen = IDKelas
        FROM dbo.KomponenKelas
        WHERE IDKomponenKelas = @IDKomponenKelas;

        IF @IDKelasKomponen IS NULL
        BEGIN
            RAISERROR('Gagal: IDKomponenKelas tidak ditemukan.', 16, 1);
            RETURN;
        END

        IF @IDKelasDetail <> @IDKelasKomponen
        BEGIN
            RAISERROR('Gagal: Komponen penilaian tidak sesuai dengan kelas yang diambil mahasiswa.', 16, 1);
            RETURN;
        END
    END

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT @IDPenilaian = IDPenilaian
        FROM dbo.Penilaian
        WHERE IDDetailKRS = @IDDetailKRS;

        IF @IDPenilaian IS NULL
        BEGIN
            INSERT INTO dbo.Penilaian (
                IDDetailKRS,
                NilaiAkhir,
                NilaiHuruf,
                BobotMutu,
                PersentaseKehadiran,
                StatusKelulusan
            )
            VALUES (
                @IDDetailKRS,
                0.00,
                'E',
                0.00,
                ISNULL(@PersentaseKehadiran, 0.00),
                'Tidak Lulus'
            );

            SET @IDPenilaian = SCOPE_IDENTITY();
        END
        ELSE IF @PersentaseKehadiran IS NOT NULL
        BEGIN
            -- Kehadiran di bawah 75% otomatis langsung mengubah StatusKelulusan menjadi 'Tidak Lulus'
            UPDATE dbo.Penilaian
            SET
                PersentaseKehadiran = @PersentaseKehadiran,
                StatusKelulusan = CASE
                    WHEN @PersentaseKehadiran < 75.00 THEN 'Tidak Lulus'
                    ELSE StatusKelulusan
                END
            WHERE IDPenilaian = @IDPenilaian;
        END

        IF @IDKomponenKelas IS NOT NULL
        BEGIN
            IF EXISTS (
                SELECT 1
                FROM dbo.DetailPenilaian
                WHERE IDPenilaian = @IDPenilaian
                  AND IDKomponenKelas = @IDKomponenKelas
            )
            BEGIN
                UPDATE dbo.DetailPenilaian
                SET Nilai = @Nilai
                WHERE IDPenilaian = @IDPenilaian
                  AND IDKomponenKelas = @IDKomponenKelas;
            END
            ELSE
            BEGIN
                INSERT INTO dbo.DetailPenilaian (IDPenilaian, IDKomponenKelas, Nilai)
                VALUES (@IDPenilaian, @IDKomponenKelas, @Nilai);
            END
        END

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO
