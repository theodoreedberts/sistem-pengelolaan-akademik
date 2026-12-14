/* 07_Validasi.sql - jalankan setelah semua file data selesai. Kolom "Harapan" menunjukkan hasil yang benar. */
USE SistemAkademik;
GO

-- 1. Jumlah baris per tabel
SELECT 'ProgramStudi' AS Tabel, COUNT(*) AS Jumlah FROM dbo.ProgramStudi UNION ALL
SELECT 'Dosen', COUNT(*) FROM dbo.Dosen UNION ALL
SELECT 'MataKuliah', COUNT(*) FROM dbo.MataKuliah UNION ALL
SELECT 'Kurikulum', COUNT(*) FROM dbo.Kurikulum UNION ALL
SELECT 'KurikulumDetail', COUNT(*) FROM dbo.KurikulumDetail UNION ALL
SELECT 'TahunAkademik', COUNT(*) FROM dbo.TahunAkademik UNION ALL
SELECT 'KomponenPenilaian', COUNT(*) FROM dbo.KomponenPenilaian UNION ALL
SELECT 'Mahasiswa', COUNT(*) FROM dbo.Mahasiswa UNION ALL
SELECT 'KelasKuliah', COUNT(*) FROM dbo.KelasKuliah UNION ALL
SELECT 'DosenPengampu', COUNT(*) FROM dbo.DosenPengampu UNION ALL
SELECT 'KomponenKelas', COUNT(*) FROM dbo.KomponenKelas UNION ALL
SELECT 'KRS', COUNT(*) FROM dbo.KRS UNION ALL
SELECT 'DetailKRS', COUNT(*) FROM dbo.DetailKRS UNION ALL
SELECT 'Penilaian', COUNT(*) FROM dbo.Penilaian UNION ALL
SELECT 'DetailPenilaian', COUNT(*) FROM dbo.DetailPenilaian UNION ALL
SELECT 'RiwayatStatusAkademik', COUNT(*) FROM dbo.RiwayatStatusAkademik UNION ALL
SELECT 'EvaluasiSemester', COUNT(*) FROM dbo.EvaluasiSemester UNION ALL
SELECT 'ModelML (diisi saat training)', COUNT(*) FROM dbo.ModelML UNION ALL
SELECT 'HasilPrediksi (diisi saat prediksi)', COUNT(*) FROM dbo.HasilPrediksi;

-- 2. Total bobot komponen per kelas harus 100. Harapan: 0 baris
--    [PEMANGGILAN FUNCTION] dbo.fn_TotalBobotKelas(IDKelas)
--    - Didefinisikan di : database/dummy/01_CreateTables.sql
--    - Tujuan di sini   : Memverifikasi seluruh kelas hasil seeding (03_Data_Kelas.sql)
--                         memiliki total bobot komponen tepat 100%.
SELECT IDKelas, dbo.fn_TotalBobotKelas(IDKelas) AS TotalBobot
FROM dbo.KelasKuliah WHERE dbo.fn_TotalBobotKelas(IDKelas) <> 100;

-- 3. NilaiAkhir harus sama dengan jumlah (Nilai x Bobot / 100). Harapan: 0
SELECT COUNT(*) AS SelisihNilaiAkhir
FROM dbo.Penilaian p
JOIN (SELECT dp.IDPenilaian, SUM(dp.Nilai * kk.Bobot / 100.0) AS Hitung
      FROM dbo.DetailPenilaian dp
      JOIN dbo.KomponenKelas kk ON kk.IDKomponenKelas = dp.IDKomponenKelas
      GROUP BY dp.IDPenilaian) x ON x.IDPenilaian = p.IDPenilaian
WHERE ABS(p.NilaiAkhir - x.Hitung) > 0.02;

-- 4. IPS pada EvaluasiSemester harus sama dengan hitungan dari Penilaian. Harapan: 0
SELECT COUNT(*) AS SelisihIPS
FROM dbo.EvaluasiSemester e
JOIN (SELECT k.NIM, k.IDTahunAkademik,
             SUM(p.BobotMutu * mk.SKS) * 1.0 / SUM(mk.SKS) AS IPSHitung
      FROM dbo.KRS k
      JOIN dbo.DetailKRS d ON d.IDKRS = k.IDKRS
      JOIN dbo.Penilaian p ON p.IDDetailKRS = d.IDDetailKRS
      JOIN dbo.KelasKuliah kl ON kl.IDKelas = d.IDKelas
      JOIN dbo.MataKuliah mk ON mk.KodeMK = kl.KodeMK
      GROUP BY k.NIM, k.IDTahunAkademik) x
  ON x.NIM = e.NIM AND x.IDTahunAkademik = e.IDTahunAkademik
WHERE ABS(e.IPS - x.IPSHitung) > 0.011;

-- 5. Status akhir mahasiswa per angkatan (label untuk Machine Learning)
SELECT Angkatan,
       COUNT(*) AS Total,
       SUM(CASE WHEN StatusAkademik = 'Lulus' THEN 1 ELSE 0 END) AS Lulus,
       SUM(CASE WHEN StatusAkademik = 'DO' THEN 1 ELSE 0 END) AS DO_,
       SUM(CASE WHEN StatusAkademik = 'Mengundurkan Diri' THEN 1 ELSE 0 END) AS MengundurkanDiri,
       SUM(CASE WHEN StatusAkademik IN ('Aktif','Cuti') THEN 1 ELSE 0 END) AS MasihKuliah
FROM dbo.Mahasiswa GROUP BY Angkatan ORDER BY Angkatan;

-- 6. Distribusi StatusEvaluasi dan rata-rata IPS per semester ke-n
SELECT StatusEvaluasi, COUNT(*) AS Jumlah FROM dbo.EvaluasiSemester GROUP BY StatusEvaluasi;
SELECT SemesterKe, COUNT(*) AS Jumlah, CAST(AVG(IPS) AS DECIMAL(4,2)) AS RataIPS, CAST(AVG(IPK) AS DECIMAL(4,2)) AS RataIPK
FROM dbo.EvaluasiSemester GROUP BY SemesterKe ORDER BY SemesterKe;

-- 7. Pratinjau dataset ML: satu baris per mahasiswa per semester + label DO
SELECT TOP 20
       e.NIM, e.SemesterKe, e.SKSSemester, e.SKSKumulatif, e.IPS, e.IPK, e.JumlahMKTidakLulus,
       m.Angkatan, m.JalurMasuk, m.NilaiSeleksiMasuk,
       CASE WHEN m.StatusAkademik = 'DO' THEN 1 ELSE 0 END AS LabelDO
FROM dbo.EvaluasiSemester e
JOIN dbo.Mahasiswa m ON m.NIM = e.NIM
ORDER BY e.IDEvaluasi;
GO
