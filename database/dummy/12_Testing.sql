/* ============================================================================
   12_Testing.sql — SKRIP PENGUJIAN VIEW, FUNCTION, STORED PROCEDURE & TRIGGER
   Path File : database/dummy/12_Testing.sql
   Referensi Sumber Definisi Objek SQL:
     - 4 Views             : database/dummy/08_Create_View.sql
     - 4 Scalar Functions  : database/dummy/09_Create_Function.sql (+ fn_TotalBobotKelas di 01_CreateTables.sql)
     - 4 Triggers          : database/dummy/10_Create_Trigger.sql (+ trg_KomponenKelas_MaxBobot di 01_CreateTables.sql)
     - 6 Stored Procedures : database/dummy/11_Create_Stored_Procedure.sql
   ============================================================================ */

-- 1. Menguji 4 View (Definisi: database/dummy/08_Create_View.sql)
SELECT * FROM dbo.vw_TranskripNilaiMahasiswa;    -- Dipakai juga di database/main.py (DB_VIEW_TRANSKRIP)
SELECT * FROM dbo.vw_MonitoringKuotaKelas;       -- Operasional monitoring kuota kelas
SELECT * FROM dbo.vw_DatasetML_PrediksiKelulusan;-- Sumber utama SP ML & database/main.py (DB_VIEW_DATASET)
SELECT * FROM dbo.vw_DashboardEarlyWarningDO;    -- Dipakai di database/dummy/dashboard.py & database/main.py (DB_VIEW_EARLY_WARNING)

-- 2. Menguji 4 Scalar Function (Definisi: database/dummy/09_Create_Function.sql)
SELECT 
    dbo.fn_KonversiNilaiHuruf(82.50) AS NilaiHuruf,                              -- Dipakai di sp_HitungNilaiAkhirKelas
    dbo.fn_HitungBobotMutu(dbo.fn_KonversiNilaiHuruf(82.50)) AS BobotMutu,       -- Dipakai di sp_HitungNilaiAkhirKelas
    dbo.fn_CekTotalBobotKelas(5) AS StatusBobotKelas5,                           -- Dipakai di sp_HitungNilaiAkhirKelas & sp_JalankanSiklusAkhirSemester
    dbo.fn_HitungSKSKumulatifLulus('2572002', 4) AS TotalSKSLulus;               -- Dipakai di sp_ProsesEvaluasiSemester

-- 3. Menguji 5 Stored Procedure Satuan (Definisi: database/dummy/11_Create_Stored_Procedure.sql)
--    * sp_AjukanDetailKRS otomatis memicu Trigger: trg_AutoCreatePenilaian & trg_ValidasiBatasSKS_KRS (10_Create_Trigger.sql)
EXEC dbo.sp_AjukanDetailKRS @IDKRS = 1, @IDKelas = 2;
--    * sp_HitungNilaiAkhirKelas memanggil Function: fn_CekTotalBobotKelas, fn_KonversiNilaiHuruf, fn_HitungBobotMutu (09_Create_Function.sql)
EXEC dbo.sp_HitungNilaiAkhirKelas @IDKelas = 5;
--    * sp_ProsesEvaluasiSemester memanggil Function: fn_HitungSKSKumulatifLulus (09_Create_Function.sql)
EXEC dbo.sp_ProsesEvaluasiSemester @IDTahunAkademik = 1;
--    * sp_UbahStatusAkademikMahasiswa otomatis memicu Trigger: trg_CatatRiwayatStatusOtomatis (10_Create_Trigger.sql)
EXEC dbo.sp_UbahStatusAkademikMahasiswa 
    @NIM = '2572002', 
    @IDTahunAkademik = 2, 
    @StatusBaru = 'Cuti', 
    @Keterangan = 'Cuti akademik resmi sesuai SK Rektor';
--    * sp_EkstrakDatasetML_BySemester membaca View vw_DatasetML_PrediksiKelulusan (08_Create_View.sql)
--      & dipanggil langsung oleh database/main.py serta database/dummy/train_and_predict.py
EXEC dbo.sp_EkstrakDatasetML_BySemester @BatasSemesterKe = 4, @HanyaDataTraining = 1;

-- 4. Menguji Stored Procedure Master Orkestrator (Definisi: database/dummy/11_Create_Stored_Procedure.sql)
--    Menjalankan berurutan: sp_HitungNilaiAkhirKelas -> sp_ProsesEvaluasiSemester -> sp_UbahStatusAkademikMahasiswa -> sp_EkstrakDatasetML_BySemester
EXEC dbo.sp_JalankanSiklusAkhirSemester @IDTahunAkademik = 1, @BatasSemesterML = 4;
