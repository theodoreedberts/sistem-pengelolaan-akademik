# Integrasi wajib ke `database/main.py`

Tambahkan setelah deklarasi `app = FastAPI(...)`:

```python
from auth_routes import router as auth_router
from portal_routes import router as portal_router
app.include_router(auth_router)
app.include_router(portal_router)
```

Import `Depends` dan helper dependency di bagian import:

```python
from fastapi import Depends
from auth import require_roles
```

Untuk menjaga endpoint lama tetap utuh tetapi tertutup untuk role lain, tambahkan dependency `user=Depends(require_roles("admin"))` pada parameter fungsi di endpoint berikut:

| Endpoint | Fungsi yang ada |
|---|---|
| `GET /api/students` | `get_students` |
| `POST /api/simulate` | `simulate_student` |
| `GET /api/sp/options` | `get_sp_options` |
| `POST /api/sp/ajukan-detail-krs` | `run_sp_ajukan_detail_krs` |
| `POST /api/sp/hitung-nilai-akhir-kelas` | `run_sp_hitung_nilai_akhir_kelas` |
| `POST /api/sp/proses-evaluasi-semester` | `run_sp_proses_evaluasi_semester` |
| `POST /api/sp/ubah-status-akademik` | `run_sp_ubah_status_akademik` |
| `POST /api/sp/ekstrak-dataset-ml` | `run_sp_ekstrak_dataset_ml` |
| `POST /api/sp/jalankan-siklus-akhir-semester` | `run_sp_jalankan_siklus_akhir_semester` |

Contoh perubahan signature:

```python
@app.get("/api/students")
def get_students(refresh: bool = Query(False), user=Depends(require_roles("admin"))):
    ...  # isi fungsi lama tetap sama
```

Jangan ubah isi algoritma, query, struktur tabel, maupun objek SQL lama. Data portal mahasiswa dan dosen tersedia melalui endpoint read-only baru:

- `GET /api/portal/mahasiswa` — hanya baris berdasarkan NIM di akun.
- `GET /api/portal/dosen` — hanya kelas/mahasiswa dari IDDosen di akun.
- `GET /api/portal/admin` — ringkasan ML admin.

**Jangan gunakan autentikasi hanya di JavaScript.** Dependency server-side di atas penting untuk memastikan endpoint admin tidak dapat dipanggil langsung oleh pengguna mahasiswa/dosen.
