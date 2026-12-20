/* ============================================================================
   10_Create_Trigger.sql — DEFINISI 4 TRIGGER DATABASE SistemAkademik
   Path File : database/dummy/10_Create_Trigger.sql
   (Catatan: 1 trigger tambahan dbo.trg_KomponenKelas_MaxBobot berada di
    database/dummy/01_CreateTables.sql)

   Mekanisme Pemakaian Trigger:
     Trigger TIDAK dipanggil secara eksplisit oleh Python/JS, melainkan berjalan
     OTOMATIS oleh SQL Server saat event INSERT/UPDATE terjadi pada tabel target
     (baik melalui Stored Procedure maupun query DML langsung).

   Ringkasan Pemicu (Trigger Points):
     1. dbo.trg_ValidasiTotalBobotKomponen -> otomatis saat INSERT/UPDATE dbo.KomponenKelas
     2. dbo.trg_AutoCreatePenilaian        -> otomatis saat INSERT dbo.DetailKRS (mis. lewat sp_AjukanDetailKRS)
     3. dbo.trg_ValidasiBatasSKS_KRS       -> otomatis saat INSERT/UPDATE dbo.DetailKRS (mis. lewat sp_AjukanDetailKRS)
     4. dbo.trg_CatatRiwayatStatusOtomatis -> otomatis saat UPDATE StatusAkademik dbo.Mahasiswa
                                              (mis. lewat sp_UbahStatusAkademikMahasiswa / sp_JalankanSiklusAkhirSemester)
   ============================================================================ */

/* ----------------------------------------------------------------------------
   [TRIGGER 1] dbo.trg_ValidasiTotalBobotKomponen
   - Path Definisi : database/dummy/10_Create_Trigger.sql
   - Tabel & Event : ON dbo.KomponenKelas AFTER INSERT, UPDATE
   - Fungsi        : Mencegah total SUM(Bobot) komponen penilaian pada satu
                     kelas melebihi 100.00%. Jika melanggar, RAISERROR & ROLLBACK.
   - Terpicu saat  : DML INSERT/UPDATE ke tabel dbo.KomponenKelas (contohnya saat
                     pengaturan bobot Tugas/UTS/UAS per kelas atau seeding data
                     di database/dummy/03_Data_Kelas.sql).
   ---------------------------------------------------------------------------- */
-- 1. Trigger Validasi Total Bobot Komponen Kelas Tidak Melebihi 100%
CREATE OR ALTER TRIGGER dbo.trg_ValidasiTotalBobotKomponen
ON dbo.KomponenKelas
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT kk.IDKelas
        FROM dbo.KomponenKelas kk
        WHERE kk.IDKelas IN (SELECT DISTINCT IDKelas FROM inserted)
        GROUP BY kk.IDKelas
        HAVING SUM(kk.Bobot) > 100.00
    )
    BEGIN
        RAISERROR('Gagal: Total bobot komponen penilaian dalam satu kelas tidak boleh melebihi 100%%.', 16, 1);
        ROLLBACK TRANSACTION;
        RETURN;
    END
END;
GO

/* ----------------------------------------------------------------------------
   [TRIGGER 2] dbo.trg_AutoCreatePenilaian
   - Path Definisi : database/dummy/10_Create_Trigger.sql
   - Tabel & Event : ON dbo.DetailKRS AFTER INSERT
   - Fungsi        : Membuat baris header awal di dbo.Penilaian secara otomatis
                     (NilaiAkhir=0.00, NilaiHuruf='E', BobotMutu=0.00,
                     PersentaseKehadiran=0.00, StatusKelulusan='Tidak Lulus')
                     setiap kali mahasiswa mengambil mata kuliah di DetailKRS.
   - Terpicu saat  :
       1. Eksekusi SP dbo.sp_AjukanDetailKRS (database/dummy/11_Create_Stored_Procedure.sql,
          bagian INSERT INTO dbo.DetailKRS).
       2. Pengujian SP di database/dummy/12_Testing.sql (EXEC dbo.sp_AjukanDetailKRS).
       3. Setiap INSERT manual ke tabel dbo.DetailKRS.
   ---------------------------------------------------------------------------- */
-- 2. Trigger Pembuatan Otomatis Header Penilaian Saat Tambah DetailKRS
CREATE OR ALTER TRIGGER dbo.trg_AutoCreatePenilaian
ON dbo.DetailKRS
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO dbo.Penilaian (
        IDDetailKRS, 
        NilaiAkhir, 
        NilaiHuruf, 
        BobotMutu, 
        PersentaseKehadiran, 
        StatusKelulusan
    )
    SELECT 
        i.IDDetailKRS,
        0.00,
        'E',
        0.00,
        0.00,
        'Tidak Lulus'
    FROM inserted i
    WHERE NOT EXISTS (
        SELECT 1 FROM dbo.Penilaian p WHERE p.IDDetailKRS = i.IDDetailKRS
    );
END;
GO

/* ----------------------------------------------------------------------------
   [TRIGGER 3] dbo.trg_ValidasiBatasSKS_KRS
   - Path Definisi : database/dummy/10_Create_Trigger.sql
   - Tabel & Event : ON dbo.DetailKRS AFTER INSERT, UPDATE
   - Fungsi        : Menjaga aturan batas maksimal pengambilan SKS per semester
                     berdasarkan IPK terakhir mahasiswa sebelum periode KRS:
                       * IPK < 1.50        -> maks 12 SKS
                       * IPK 1.50 - 1.99   -> maks 15 SKS (13-15 SKS)
                       * IPK 2.00 - 2.49   -> maks 18 SKS (16-18 SKS)
                       * IPK 2.50 - 2.99   -> maks 21 SKS (19-21 SKS)
                       * IPK >= 3.00       -> maks 24 SKS (22-24 SKS)
                       * Sem. 1 (belum IPK)-> maks 20 SKS
                     Jika SUM(mk.SKS) melebihi batas, transaksi langsung di-ROLLBACK.
   ---------------------------------------------------------------------------- */
-- 3. Trigger Validasi Batas Maksimal Pengambilan SKS Berdasarkan IPK
CREATE OR ALTER TRIGGER dbo.trg_ValidasiBatasSKS_KRS
ON dbo.DetailKRS
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @TotalSKS INT,
            @BatasSKS INT,
            @IPKTerakhir DECIMAL(3,2),
            @PesanError NVARCHAR(300);

    ;WITH AffectedKRS AS (
        SELECT DISTINCT IDKRS FROM inserted
    ),
    RekapKRS AS (
        SELECT
            k.IDKRS,
            SUM(mk.SKS) AS TotalSKS,
            eval_prev.IPK AS IPKTerakhir,
            CASE
                WHEN eval_prev.IPK IS NULL THEN 20
                WHEN eval_prev.IPK < 1.50 THEN 12
                WHEN eval_prev.IPK < 2.00 THEN 15
                WHEN eval_prev.IPK < 2.50 THEN 18
                WHEN eval_prev.IPK < 3.00 THEN 21
                ELSE 24
            END AS BatasSKS
        FROM AffectedKRS ak
        INNER JOIN dbo.KRS k ON k.IDKRS = ak.IDKRS
        INNER JOIN dbo.TahunAkademik ta_k ON ta_k.IDTahunAkademik = k.IDTahunAkademik
        INNER JOIN dbo.DetailKRS dk ON dk.IDKRS = k.IDKRS
        INNER JOIN dbo.KelasKuliah kk ON kk.IDKelas = dk.IDKelas
        INNER JOIN dbo.MataKuliah mk ON mk.KodeMK = kk.KodeMK
        OUTER APPLY (
            SELECT TOP 1 e.IPK
            FROM dbo.EvaluasiSemester e
            INNER JOIN dbo.TahunAkademik ta_e ON ta_e.IDTahunAkademik = e.IDTahunAkademik
            WHERE e.NIM = k.NIM
              AND ta_e.NomorUrut < ta_k.NomorUrut
            ORDER BY ta_e.NomorUrut DESC
        ) eval_prev
        GROUP BY k.IDKRS, eval_prev.IPK
    )
    SELECT TOP 1
        @TotalSKS = TotalSKS,
        @BatasSKS = BatasSKS,
        @IPKTerakhir = IPKTerakhir
    FROM RekapKRS
    WHERE TotalSKS > BatasSKS;

    IF @TotalSKS IS NOT NULL
    BEGIN
        IF @IPKTerakhir IS NULL
            SET @PesanError = N'Gagal: Total pengambilan SKS (' + CAST(@TotalSKS AS NVARCHAR(10))
                + N' SKS) melebihi batas maksimal semester pertama (' + CAST(@BatasSKS AS NVARCHAR(10)) + N' SKS).';
        ELSE
            SET @PesanError = N'Gagal: Total pengambilan SKS (' + CAST(@TotalSKS AS NVARCHAR(10))
                + N' SKS) melebihi batas maksimal berdasarkan IPK Anda (IPK '
                + CONVERT(NVARCHAR(10), @IPKTerakhir) + N' -> maks ' + CAST(@BatasSKS AS NVARCHAR(10)) + N' SKS).';

        RAISERROR(@PesanError, 16, 1);
        ROLLBACK TRANSACTION;
        RETURN;
    END
END;
GO

/* ----------------------------------------------------------------------------
   [TRIGGER 4] dbo.trg_CatatRiwayatStatusOtomatis
   - Path Definisi : database/dummy/10_Create_Trigger.sql
   - Tabel & Event : ON dbo.Mahasiswa AFTER UPDATE (khusus kolom StatusAkademik)
   - Fungsi        : Audit trail otomatis. Bila kolom StatusAkademik berubah,
                     otomatis menyisipkan riwayat ('StatusLama -> StatusBaru') ke
                     dbo.RiwayatStatusAkademik pada TahunAkademik aktif (IsAktif=1).
                     Data riwayat status 'Cuti' ini ikut dihitung menjadi fitur ML
                     TotalSemesterCuti di dbo.vw_DatasetML_PrediksiKelulusan.
   - Terpicu saat  :
       1. Eksekusi SP dbo.sp_UbahStatusAkademikMahasiswa
          (database/dummy/11_Create_Stored_Procedure.sql, saat UPDATE dbo.Mahasiswa).
       2. Secara tidak langsung oleh SP dbo.sp_JalankanSiklusAkhirSemester
          (saat meluluskan mahasiswa otomatis via sp_UbahStatusAkademikMahasiswa).
       3. Pengujian SP di database/dummy/12_Testing.sql.
       4. Setiap UPDATE dbo.Mahasiswa SET StatusAkademik = ... secara langsung.
   ---------------------------------------------------------------------------- */
-- 4. Trigger Pencatatan Otomatis Riwayat Perubahan Status Akademik
CREATE OR ALTER TRIGGER dbo.trg_CatatRiwayatStatusOtomatis
ON dbo.Mahasiswa
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF UPDATE(StatusAkademik)
    BEGIN
        DECLARE @IDTahunAktif INT;
        SELECT TOP 1 @IDTahunAktif = IDTahunAkademik 
        FROM dbo.TahunAkademik 
        WHERE IsAktif = 1 
        ORDER BY NomorUrut DESC;

        IF @IDTahunAktif IS NOT NULL
        BEGIN
            INSERT INTO dbo.RiwayatStatusAkademik (
                NIM, 
                IDTahunAkademik, 
                StatusAkademik, 
                TanggalPerubahan, 
                Keterangan
            )
            SELECT 
                i.NIM,
                @IDTahunAktif,
                i.StatusAkademik,
                CAST(GETDATE() AS DATE),
                'Perubahan status otomatis tercatat dari pembaruan master mahasiswa (' + d.StatusAkademik + ' -> ' + i.StatusAkademik + ')'
            FROM inserted i
            INNER JOIN deleted d ON i.NIM = d.NIM
            WHERE i.StatusAkademik <> d.StatusAkademik
              AND NOT EXISTS (
                  SELECT 1 
                  FROM dbo.RiwayatStatusAkademik r
                  WHERE r.NIM = i.NIM 
                    AND r.IDTahunAkademik = @IDTahunAktif
                    AND r.StatusAkademik = i.StatusAkademik
                    AND r.TanggalPerubahan = CAST(GETDATE() AS DATE)
              );
        END
    END
END;
GO
