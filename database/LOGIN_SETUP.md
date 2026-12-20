# Login multi-role SIAKAD

Perubahan login tidak mengubah tabel, kolom, constraint, foreign key, view, stored procedure, ataupun trigger database.

## 1. Struktur akun yang digunakan

Login memakai tabel `dbo.AppUser` yang sudah ada:

- `UserID`
- `Username`
- `PasswordHash`
- `Role` (`admin`, `dosen`, `mahasiswa`)
- `NIM` (diisi untuk akun mahasiswa)
- `IDDosen` (diisi untuk akun dosen)
- `IsActive`
- `CreatedAt`

Akun mahasiswa harus menunjuk `NIM` valid pada `dbo.Mahasiswa`. Akun dosen harus menunjuk `IDDosen` valid pada `dbo.Dosen`. Akun admin tidak memerlukan relasi identitas.

## 2. Hash password

Verifikator menerima hash `scrypt` / `pbkdf2` Werkzeug (format yang terlihat pada contoh screenshot), bcrypt, SHA-256 hex, serta password teks biasa untuk kompatibilitas dengan data lama. Password teks biasa tidak direkomendasikan. Password baru sebaiknya disimpan sebagai hash. Tidak ada kolom atau tabel baru.

Untuk membuat hash scrypt Werkzeug:

```powershell
python -c "from werkzeug.security import generate_password_hash; print(generate_password_hash('PasswordBaru123!'))"
```

Lalu masukkan hasilnya ke kolom `PasswordHash` melalui SSMS. Contoh (gunakan hash yang dihasilkan perintah di atas):

```sql
UPDATE dbo.AppUser
SET PasswordHash = 'PASTE_HASH_DI_SINI'
WHERE Username = 'root';
```

Contoh membuat akun admin bila belum ada (ganti hash dan username sesuai kebutuhan):

```sql
INSERT INTO dbo.AppUser (Username, PasswordHash, Role, NIM, IDDosen, IsActive)
VALUES ('admin', 'PASTE_HASH_DI_SINI', 'admin', NULL, NULL, 1);
```

Untuk mahasiswa / dosen, isi foreign key yang tersedia, dan pastikan ID/NIM terdaftar:

```sql
-- Contoh struktur saja: sesuaikan NIM / IDDosen dan hash sendiri.
INSERT INTO dbo.AppUser (Username, PasswordHash, Role, NIM, IDDosen, IsActive)
VALUES ('NIM_MAHASISWA', 'PASTE_HASH_DI_SINI', 'mahasiswa', 'NIM_MAHASISWA', NULL, 1);

INSERT INTO dbo.AppUser (Username, PasswordHash, Role, NIM, IDDosen, IsActive)
VALUES ('NIDN_ATAU_USERNAME_DOSEN', 'PASTE_HASH_DI_SINI', 'dosen', NULL, 1, 1);
```

## 3. Menjalankan aplikasi

File `main.py` lama tetap menjadi backend utama. Letakkan file tambahan `auth.py`, `auth_routes.py`, dan `portal_routes.py` di folder yang sama (`database`). Tambahkan dua router ke bagian akhir `main.py` (file pendamping menggunakan import absolut untuk cara jalan `uvicorn main:app` dari folder `database`):

```python
from auth_routes import router as auth_router
from portal_routes import router as portal_router
app.include_router(auth_router)
app.include_router(portal_router)
```

**Penting:** jalankan `uvicorn main:app` dari folder `database`, sehingga modul pendamping dapat menemukan `main.py` dan `auth.py` melalui import absolut.

Instal dependensi lama dari `requirements.txt`, lalu jalankan:

```powershell
cd database
uvicorn main:app --reload --host 127.0.0.1 --port 8000
```

Buka `siakad_portal.html` melalui browser. Dashboard admin lama tetap tersedia sebagai `siakad_predictor_dashboard_prediksi_kelulusan_summary_report.html`.

## 4. Role & menu

- Admin: Dashboard admin, monitoring semua mahasiswa, hasil prediksi dan analitik ML. Dashboard lama tetap disediakan.
- Dosen: kelas yang diampu, peserta kelas, nilai dan persentase kehadiran. Data dibatasi berdasarkan `IDDosen` dari sesi.
- Mahasiswa: profil akademik, evaluasi IPK/IPS/SKS, KRS & nilai sendiri, riwayat status akademik. Data dibatasi berdasarkan `NIM` dari sesi.

Endpoint operasional stored procedure lama merupakan hak admin dan harus dipasang dependensi `require_roles('admin')` pada setiap handler. `/api/students` dan `/api/simulate` juga harus dilindungi; endpoint tidak boleh dibiarkan terbuka.

## 5. Catatan keamanan

Sesi dalam paket ini berada di memori proses dan akan hilang saat server restart. Jalankan satu worker untuk sesi ini; untuk deployment multi-worker, gunakan penyimpanan sesi bersama. Gunakan HTTPS, jangan expose SQL Server langsung ke internet, dan jangan simpan password plaintext.
