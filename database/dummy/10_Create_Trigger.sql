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

-- 3. Trigger Validasi Batas Maksimal Pengambilan 24 SKS per Semester
CREATE OR ALTER TRIGGER dbo.trg_ValidasiBatasSKS_KRS
ON dbo.DetailKRS
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT dk.IDKRS
        FROM dbo.DetailKRS dk
        INNER JOIN dbo.KelasKuliah kk ON dk.IDKelas = kk.IDKelas
        INNER JOIN dbo.MataKuliah mk ON kk.KodeMK = mk.KodeMK
        WHERE dk.IDKRS IN (SELECT DISTINCT IDKRS FROM inserted)
        GROUP BY dk.IDKRS
        HAVING SUM(mk.SKS) > 24
    )
    BEGIN
        RAISERROR('Gagal: Total pengambilan SKS dalam satu semester melebihi batas maksimal (24 SKS).', 16, 1);
        ROLLBACK TRANSACTION;
        RETURN;
    END
END;
GO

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
