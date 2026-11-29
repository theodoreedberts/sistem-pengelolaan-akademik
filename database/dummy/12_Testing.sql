-- 1. Menguji View
SELECT * FROM dbo.vw_TranskripNilaiMahasiswa;
SELECT * FROM dbo.vw_MonitoringKuotaKelas;
SELECT * FROM dbo.vw_DatasetML_PrediksiKelulusan;
SELECT * FROM dbo.vw_DashboardEarlyWarningDO;

-- 2. Menguji Function
SELECT 
    dbo.fn_KonversiNilaiHuruf(82.50) AS NilaiHuruf,
    dbo.fn_HitungBobotMutu(dbo.fn_KonversiNilaiHuruf(82.50)) AS BobotMutu,
    dbo.fn_CekTotalBobotKelas(5) AS StatusBobotKelas5,
    dbo.fn_HitungSKSKumulatifLulus('2572002', 4) AS TotalSKSLulus;

-- 3. Menguji Stored Procedure Satuan
EXEC dbo.sp_AjukanDetailKRS @IDKRS = 1, @IDKelas = 2;
EXEC dbo.sp_HitungNilaiAkhirKelas @IDKelas = 5;
EXEC dbo.sp_ProsesEvaluasiSemester @IDTahunAkademik = 1;
EXEC dbo.sp_UbahStatusAkademikMahasiswa 
    @NIM = '2572002', 
    @IDTahunAkademik = 2, 
    @StatusBaru = 'Cuti', 
    @Keterangan = 'Cuti akademik resmi sesuai SK Rektor';
EXEC dbo.sp_EkstrakDatasetML_BySemester @BatasSemesterKe = 4, @HanyaDataTraining = 1;

-- 4. Menguji Stored Procedure Master Orkestrator
EXEC dbo.sp_JalankanSiklusAkhirSemester @IDTahunAkademik = 1, @BatasSemesterML = 4;
