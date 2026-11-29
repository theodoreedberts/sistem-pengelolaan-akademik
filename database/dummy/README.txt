DUMMY DATA SISTEM AKADEMIK - 400 MAHASISWA

Paket ini dibuat berdasarkan DDL yang kamu unggah (01_CreateTables.sql).
Seluruh data mahasiswa/dosen/nilai adalah data sintetis untuk pengujian.

URUTAN MENJALANKAN
1. Buka SQL Server Management Studio (SSMS).
2. Pastikan SQL Server instance sudah aktif.
3. Buka 01_CreateTables.sql dan jalankan untuk membuat database/tabel.
4. Jalankan file 02 sampai 06 secara berurutan.
5. Jalankan 07_Validasi.sql untuk mengecek hasil.

Alternatif: letakkan seluruh file dalam satu folder, buka 00_Jalankan_Semua.sql,
aktifkan Query > SQLCMD Mode, lalu Execute.

RINGKASAN DATA
- Mahasiswa: 400
- Program Studi: 3
- Dosen: 72
- Mata Kuliah: 134
- Kurikulum: 6
- Tahun Akademik: 17 (8 tahun ajaran penuh + 2026/2027 Ganjil berjalan)
- KRS: 2.365
- DetailKRS: 13.620
- Penilaian: 12.638
- DetailPenilaian: 43.586
- EvaluasiSemester: 2.197
- Total seluruh baris: 85.037

Distribusi status akhir mahasiswa:
- Aktif: 168
- Lulus: 164
- DO: 39
- Mengundurkan Diri: 25
- Cuti: 4

Catatan:
- ModelML dan HasilPrediksi sengaja kosong. Tabel ini diisi setelah model dilatih
  dan hasil prediksi dihasilkan.
- Data periode 2026/2027 Ganjil merupakan periode berjalan, sehingga belum
  mempunyai nilai/evaluasi.
- Generator menjalankan pemeriksaan integritas internal dan hasilnya: OK.
- Dataset sintetis ini cocok untuk prototype/demo dan eksperimen awal, bukan
  klaim performa model pada populasi mahasiswa nyata.
