-- 1. Mengajukan mata kuliah ke KRS
EXEC dbo.sp_AjukanDetailKRS @IDKRS = 1, @IDKelas = 2;

-- 2. Menghitung nilai akhir satu kelas
EXEC dbo.sp_HitungNilaiAkhirKelas @IDKelas = 5;

-- 3. Memproses evaluasi akhir semester (IPS, IPK, Status Evaluasi)
EXEC dbo.sp_ProsesEvaluasiSemester @IDTahunAkademik = 1;

-- 4. Mengubah status mahasiswa menjadi Lulus/Cuti/DO
EXEC dbo.sp_UbahStatusAkademikMahasiswa 
    @NIM = '2572002', 
    @IDTahunAkademik = 2, 
    @StatusBaru = 'Cuti', 
    @Keterangan = 'Cuti akademik resmi sesuai SK Rektor';

-- 5. Menarik dataset training ML hingga semester 4
EXEC dbo.sp_EkstrakDatasetML_BySemester @BatasSemesterKe = 4, @HanyaDataTraining = 1;
