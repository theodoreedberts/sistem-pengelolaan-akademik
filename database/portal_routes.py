"""Role-specific SIAKAD portal endpoints (Mahasiswa KRS, Dosen, Admin)."""
from typing import List, Optional
import pyodbc
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from auth import get_current_user, require_roles


def get_connection():
    from main import get_connection as func
    return func()


def ensure_pipeline(*args, **kwargs):
    from main import ensure_pipeline as func
    return func(*args, **kwargs)


def _serialize_value(*args, **kwargs):
    from main import _serialize_value as func
    return func(*args, **kwargs)


def _extract_sql_error(exc: Exception) -> str:
    from main import _extract_sql_error as func
    return func(exc)


def get_sp_objects_config():
    from main import get_sp_objects_config as func
    return func()


def _invalidate_ml_cache():
    from main import _invalidate_ml_cache as func
    return func()


class AjukanKRSMahasiswaInput(BaseModel):
    IDKelas: int


class HitungNilaiDosenInput(BaseModel):
    IDKelas: int


class NilaiKomponenItem(BaseModel):
    IDKomponenKelas: int
    Nilai: float = Field(ge=0.0, le=100.0)


class SimpanNilaiMahasiswaInput(BaseModel):
    IDKelas: int
    IDDetailKRS: int
    PersentaseKehadiran: Optional[float] = Field(default=None, ge=0.0, le=100.0)
    KomponenNilai: List[NilaiKomponenItem] = Field(default_factory=list)


def _get_sks_quota_by_ipk(ipk: Optional[float]) -> dict:
    if ipk is None:
        return {
            "maxSKS": 20,
            "rentangSKS": "Maks. 20 SKS (Semester 1)",
            "tierKode": "SEM1",
            "ipkAcuan": None,
        }
    val = round(float(ipk), 2)
    if val < 1.50:
        return {"maxSKS": 12, "rentangSKS": "Maks. 12 SKS", "tierKode": "TIER1", "ipkAcuan": val}
    if val < 2.00:
        return {"maxSKS": 15, "rentangSKS": "13–15 SKS", "tierKode": "TIER2", "ipkAcuan": val}
    if val < 2.50:
        return {"maxSKS": 18, "rentangSKS": "16–18 SKS", "tierKode": "TIER3", "ipkAcuan": val}
    if val < 3.00:
        return {"maxSKS": 21, "rentangSKS": "19–21 SKS", "tierKode": "TIER4", "ipkAcuan": val}
    return {"maxSKS": 24, "rentangSKS": "22–24 SKS", "tierKode": "TIER5", "ipkAcuan": val}


router = APIRouter(prefix="/api/portal", tags=["Role Portals"])


@router.get("/mahasiswa")
def student_portal(user=Depends(require_roles("mahasiswa"))):
    nim = user["nim"]
    try:
        with get_connection() as conn:
            cur = conn.cursor()

            # 1. Profil mahasiswa + kurikulum
            cur.execute("""
                SELECT m.NIM, m.NamaMahasiswa, ps.KodeProgramStudi, ps.NamaProgramStudi,
                       m.Angkatan, m.StatusAkademik, d.NamaDosen AS DosenWali,
                       m.IDKurikulum, kur.NamaKurikulum, kur.TotalSKSLulus, kur.MinIPKLulus
                FROM dbo.Mahasiswa m
                JOIN dbo.ProgramStudi ps ON ps.IDProgramStudi = m.IDProgramStudi
                JOIN dbo.Kurikulum kur ON kur.IDKurikulum = m.IDKurikulum
                LEFT JOIN dbo.Dosen d ON d.IDDosen = m.IDDosenWali
                WHERE m.NIM = ?
            """, (nim,))
            p = cur.fetchone()
            if not p:
                raise HTTPException(status_code=404, detail="Data mahasiswa tidak ditemukan.")

            id_kurikulum = int(p[7])

            # 2. Tahun Akademik Aktif
            cur.execute("""
                SELECT TOP 1 IDTahunAkademik, TahunAjaran, Semester, NomorUrut
                FROM dbo.TahunAkademik
                WHERE IsAktif = 1
                ORDER BY NomorUrut DESC
            """)
            ta_row = cur.fetchone()
            active_term = None
            nomor_urut_aktif = 9999
            id_ta_aktif = None
            if ta_row:
                id_ta_aktif = int(ta_row[0])
                nomor_urut_aktif = int(ta_row[3])
                active_term = {
                    "idTahunAkademik": id_ta_aktif,
                    "tahunAjaran": str(ta_row[1]),
                    "semester": str(ta_row[2]),
                    "nomorUrut": nomor_urut_aktif,
                }

            # 3. [SCALAR FUNCTION] dbo.fn_HitungSKSKumulatifLulus
            cur.execute(
                "SELECT dbo.fn_HitungSKSKumulatifLulus(?, ?)",
                (nim, nomor_urut_aktif),
            )
            sks_lulus_fn = int(cur.fetchone()[0] or 0)

            profile = {
                "nim": str(p[0]),
                "nama": str(p[1]),
                "kodeProdi": str(p[2]),
                "programStudi": str(p[3]),
                "angkatan": int(p[4]),
                "status": str(p[5]),
                "dosenWali": str(p[6]) if p[6] else "—",
                "idKurikulum": id_kurikulum,
                "namaKurikulum": str(p[8]),
                "totalSKSLulus": int(p[9]),
                "minIPKLulus": float(p[10]),
                "sksKumulatifLulus": sks_lulus_fn,
            }

            # 4. Evaluasi Semester Terakhir
            cur.execute("""
                SELECT TOP 1 e.SemesterKe, e.SKSSemester, e.SKSKumulatif, e.IPS, e.IPK,
                             e.JumlahMKTidakLulus, e.StatusEvaluasi, ta.TahunAjaran, ta.Semester
                FROM dbo.EvaluasiSemester e
                JOIN dbo.TahunAkademik ta ON ta.IDTahunAkademik = e.IDTahunAkademik
                WHERE e.NIM = ?
                ORDER BY ta.NomorUrut DESC
            """, (nim,))
            r = cur.fetchone()
            academic = None if not r else {
                "semesterKe": int(r[0]),
                "sksSemester": int(r[1]),
                "sksKumulatif": int(r[2]),
                "ips": float(r[3]),
                "ipk": float(r[4]),
                "mkTidakLulus": int(r[5]),
                "statusEvaluasi": str(r[6]),
                "tahunAjaran": str(r[7]),
                "semester": str(r[8]),
            }

            # 5. [VIEW 1] dbo.vw_TranskripNilaiMahasiswa (Transkrip & KHS mahasiswa)
            cur.execute("""
                SELECT TahunAjaran, Semester, SemesterKe, KodeMK, NamaMK, SKS, JenisMK,
                       StatusPengambilan, PersentaseKehadiran, NilaiAkhir, NilaiHuruf,
                       BobotMutu, MutuSKS, StatusKelulusan
                FROM dbo.vw_TranskripNilaiMahasiswa
                WHERE NIM = ?
                ORDER BY SemesterKe DESC, KodeMK ASC
            """, (nim,))
            t_cols = [x[0] for x in cur.description]
            transcript = [
                {t_cols[i]: _serialize_value(v) for i, v in enumerate(row)}
                for row in cur.fetchall()
            ]

            passed_mk = {
                str(row["KodeMK"])
                for row in transcript
                if str(row.get("StatusKelulusan") or "") == "Lulus"
            }
            failed_mk = {
                str(row["KodeMK"])
                for row in transcript
                if str(row.get("StatusKelulusan") or "") == "Tidak Lulus"
            }

            # 6. KRS Aktif Mahasiswa (semester berjalan) + Batas SKS berdasarkan IPK terakhir
            cur.execute("""
                SELECT TOP 1 e.IPK
                FROM dbo.EvaluasiSemester e
                JOIN dbo.TahunAkademik ta ON ta.IDTahunAkademik = e.IDTahunAkademik
                WHERE e.NIM = ? AND ta.NomorUrut < ?
                ORDER BY ta.NomorUrut DESC
            """, (nim, nomor_urut_aktif))
            prev_ipk_row = cur.fetchone()
            ipk_acuan = float(prev_ipk_row[0]) if prev_ipk_row and prev_ipk_row[0] is not None else None
            sks_quota = _get_sks_quota_by_ipk(ipk_acuan)
            max_sks_mhs = sks_quota["maxSKS"]

            active_krs = None
            enrolled_kelas_ids = set()
            enrolled_kode_mk = set()
            if id_ta_aktif is not None:
                cur.execute("""
                    SELECT k.IDKRS, k.SemesterKe, k.TanggalPengisian, k.StatusKRS
                    FROM dbo.KRS k
                    WHERE k.NIM = ? AND k.IDTahunAkademik = ?
                """, (nim, id_ta_aktif))
                k_row = cur.fetchone()
                if k_row:
                    id_krs_aktif = int(k_row[0])
                    cur.execute("""
                        SELECT dk.IDDetailKRS, dk.IDKelas, mk.KodeMK, mk.NamaMK, mk.SKS,
                               kk.NamaKelas, dk.StatusPengambilan,
                               v.DosenKoordinator, pn.IDPenilaian, pn.StatusKelulusan
                        FROM dbo.DetailKRS dk
                        JOIN dbo.KelasKuliah kk ON kk.IDKelas = dk.IDKelas
                        JOIN dbo.MataKuliah mk ON mk.KodeMK = kk.KodeMK
                        LEFT JOIN dbo.vw_MonitoringKuotaKelas v ON v.IDKelas = kk.IDKelas
                        LEFT JOIN dbo.Penilaian pn ON pn.IDDetailKRS = dk.IDDetailKRS
                        WHERE dk.IDKRS = ?
                        ORDER BY mk.KodeMK ASC
                    """, (id_krs_aktif,))
                    krs_items = []
                    total_sks_aktif = 0
                    for it in cur.fetchall():
                        sks_val = int(it[4])
                        total_sks_aktif += sks_val
                        enrolled_kelas_ids.add(int(it[1]))
                        enrolled_kode_mk.add(str(it[2]))
                        krs_items.append({
                            "idDetailKRS": int(it[0]),
                            "idKelas": int(it[1]),
                            "kodeMK": str(it[2]),
                            "namaMK": str(it[3]),
                            "sks": sks_val,
                            "namaKelas": str(it[5]),
                            "statusPengambilan": str(it[6]),
                            "dosenKoordinator": str(it[7]) if it[7] else "—",
                            "penilaianCreated": it[8] is not None,
                            "statusKelulusan": str(it[9]) if it[9] else None,
                        })
                    active_krs = {
                        "idKRS": id_krs_aktif,
                        "semesterKe": int(k_row[1]),
                        "tanggalPengisian": _serialize_value(k_row[2]),
                        "statusKRS": str(k_row[3]),
                        "totalSKS": total_sks_aktif,
                        "maxSKS": max_sks_mhs,
                        "sisaSKS": max(0, max_sks_mhs - total_sks_aktif),
                        "rentangSKS": sks_quota["rentangSKS"],
                        "tierKode": sks_quota["tierKode"],
                        "ipkAcuan": sks_quota["ipkAcuan"],
                        "items": krs_items,
                    }

            # 7. [VIEW 2] dbo.vw_MonitoringKuotaKelas (Daftar kelas dibuka untuk kurikulum mahasiswa)
            cur.execute("""
                SELECT v.IDKelas, v.TahunAjaran, v.Semester, v.KodeMK, v.NamaMK, v.SKS,
                       v.NamaKelas, v.DosenKoordinator, v.KuotaMaksimal, v.JumlahTerisi,
                       v.SisaKuota, v.StatusKelas,
                       kd.SemesterAnjuran, kd.SifatMK, kd.KodeMKPrasyarat,
                       ISNULL(q_all.TotalAktif, 0) AS TotalDiajukanDanDisetujui
                FROM dbo.vw_MonitoringKuotaKelas v
                INNER JOIN dbo.KurikulumDetail kd
                    ON kd.KodeMK = v.KodeMK AND kd.IDKurikulum = ?
                OUTER APPLY (
                    SELECT COUNT(*) AS TotalAktif
                    FROM dbo.DetailKRS dk2
                    INNER JOIN dbo.KRS k2 ON k2.IDKRS = dk2.IDKRS
                    WHERE dk2.IDKelas = v.IDKelas
                      AND k2.StatusKRS IN ('Diajukan', 'Disetujui')
                ) q_all
                WHERE v.IsTahunAktif = 1
                ORDER BY kd.SemesterAnjuran ASC, v.KodeMK ASC, v.NamaKelas ASC
            """, (id_kurikulum,))
            available_classes = []
            for c_row in cur.fetchall():
                id_kelas = int(c_row[0])
                kode_mk = str(c_row[3])
                kuota_maks = int(c_row[8])
                terisi_disetujui = int(c_row[9])
                terisi_total = int(c_row[15])
                sisa_efektif = max(0, kuota_maks - terisi_total)
                status_efektif = "Penuh" if sisa_efektif <= 0 else "Tersedia"
                prasyarat = str(c_row[14]) if c_row[14] else None
                prasyarat_ok = True if not prasyarat else (prasyarat in passed_mk)
                if kode_mk in failed_mk:
                    est_status = "Mengulang"
                elif kode_mk in passed_mk:
                    est_status = "Perbaikan"
                else:
                    est_status = "Baru"
                available_classes.append({
                    "idKelas": id_kelas,
                    "tahunAjaran": str(c_row[1]),
                    "semester": str(c_row[2]),
                    "kodeMK": kode_mk,
                    "namaMK": str(c_row[4]),
                    "sks": int(c_row[5]),
                    "namaKelas": str(c_row[6]),
                    "dosenKoordinator": str(c_row[7]) if c_row[7] else "—",
                    "kuotaMaksimal": kuota_maks,
                    "jumlahTerisi": terisi_total,
                    "jumlahDisetujuiView": terisi_disetujui,
                    "sisaKuota": sisa_efektif,
                    "statusKelas": status_efektif,
                    "semesterAnjuran": int(c_row[12]),
                    "sifatMK": str(c_row[13]),
                    "kodeMKPrasyarat": prasyarat,
                    "prasyaratTerpenuhi": prasyarat_ok,
                    "estimasiPengambilan": est_status,
                    "sudahDiambilKelas": id_kelas in enrolled_kelas_ids,
                    "sudahDiambilMK": kode_mk in enrolled_kode_mk,
                })

            # 8. Riwayat KRS & Status Akademik (kompatibilitas)
            cur.execute("""
                SELECT ta.TahunAjaran, ta.Semester, mk.KodeMK, mk.NamaMK, mk.SKS, kk.NamaKelas,
                       dp.NamaDosen, pn.NilaiAkhir, pn.NilaiHuruf, pn.PersentaseKehadiran, pn.StatusKelulusan, k.StatusKRS
                FROM dbo.KRS k
                JOIN dbo.TahunAkademik ta ON ta.IDTahunAkademik = k.IDTahunAkademik
                JOIN dbo.DetailKRS dk ON dk.IDKRS = k.IDKRS
                JOIN dbo.KelasKuliah kk ON kk.IDKelas = dk.IDKelas
                JOIN dbo.MataKuliah mk ON mk.KodeMK = kk.KodeMK
                LEFT JOIN dbo.Penilaian pn ON pn.IDDetailKRS = dk.IDDetailKRS
                OUTER APPLY (
                    SELECT TOP 1 d.NamaDosen
                    FROM dbo.DosenPengampu dpo
                    JOIN dbo.Dosen d ON d.IDDosen = dpo.IDDosen
                    WHERE dpo.IDKelas = kk.IDKelas
                    ORDER BY dpo.IDPengampu
                ) dp
                WHERE k.NIM = ?
                ORDER BY ta.NomorUrut DESC, mk.KodeMK
            """, (nim,))
            cols = [x[0] for x in cur.description]
            courses = [
                {cols[i]: _serialize_value(v) for i, v in enumerate(row)}
                for row in cur.fetchall()
            ]

            cur.execute("""
                SELECT TOP 8 ta.TahunAjaran, ta.Semester, r.StatusAkademik, r.TanggalPerubahan, r.Keterangan
                FROM dbo.RiwayatStatusAkademik r
                JOIN dbo.TahunAkademik ta ON ta.IDTahunAkademik = r.IDTahunAkademik
                WHERE r.NIM = ?
                ORDER BY ta.NomorUrut DESC, r.TanggalPerubahan DESC
            """, (nim,))
            history = [
                {
                    "tahunAjaran": x[0],
                    "semester": x[1],
                    "status": x[2],
                    "tanggal": _serialize_value(x[3]),
                    "keterangan": x[4],
                }
                for x in cur.fetchall()
            ]

        return {
            "profile": profile,
            "activeTerm": active_term,
            "activeKrs": active_krs,
            "availableClasses": available_classes,
            "transcript": transcript,
            "latestEvaluation": academic,
            "courses": courses,
            "statusHistory": history,
            "sqlObjects": {
                "views": [
                    "dbo.vw_MonitoringKuotaKelas",
                    "dbo.vw_TranskripNilaiMahasiswa",
                ],
                "functions": ["dbo.fn_HitungSKSKumulatifLulus"],
                "storedProcedures": [get_sp_objects_config()["ajukan_krs"]],
                "triggers": [
                    "dbo.trg_ValidasiBatasSKS_KRS",
                    "dbo.trg_AutoCreatePenilaian",
                ],
            },
        }
    except HTTPException:
        raise
    except Exception as exc:
        raise HTTPException(
            status_code=500, detail=f"Gagal memuat portal mahasiswa: {exc}"
        )


@router.post("/mahasiswa/ajukan-krs")
def student_submit_krs(
    payload: AjukanKRSMahasiswaInput,
    user=Depends(require_roles("mahasiswa")),
):
    nim = user["nim"]
    sp_name = get_sp_objects_config()["ajukan_krs"]
    try:
        with get_connection() as conn:
            cur = conn.cursor()

            # Pastikan status mahasiswa aktif
            cur.execute(
                "SELECT StatusAkademik FROM dbo.Mahasiswa WHERE NIM = ?", (nim,)
            )
            m_row = cur.fetchone()
            if not m_row:
                raise HTTPException(
                    status_code=404, detail="Data mahasiswa tidak ditemukan."
                )
            if str(m_row[0]) != "Aktif":
                raise HTTPException(
                    status_code=400,
                    detail=f"Pengajuan KRS ditolak: status akademik Anda saat ini '{m_row[0]}' (hanya mahasiswa berstatus Aktif yang dapat mengajukan KRS).",
                )

            # Ambil TahunAkademik aktif & IDKRS milik mahasiswa sendiri (dari sesi NIM)
            cur.execute("""
                SELECT TOP 1 ta.IDTahunAkademik, ta.NomorUrut, k.IDKRS, k.StatusKRS
                FROM dbo.TahunAkademik ta
                LEFT JOIN dbo.KRS k
                    ON k.IDTahunAkademik = ta.IDTahunAkademik AND k.NIM = ?
                WHERE ta.IsAktif = 1
                ORDER BY ta.NomorUrut DESC
            """, (nim,))
            ta_krs = cur.fetchone()
            if not ta_krs:
                raise HTTPException(
                    status_code=400,
                    detail="Belum ada Tahun Akademik aktif untuk pengajuan KRS.",
                )
            id_ta_aktif = int(ta_krs[0])
            nomor_urut_aktif = int(ta_krs[1])
            id_krs = int(ta_krs[2]) if ta_krs[2] is not None else None
            if id_krs is None:
                raise HTTPException(
                    status_code=400,
                    detail="Header KRS semester aktif Anda belum tersedia. Hubungi bagian akademik.",
                )

            cur.execute("""
                SELECT TOP 1 e.IPK
                FROM dbo.EvaluasiSemester e
                JOIN dbo.TahunAkademik ta ON ta.IDTahunAkademik = e.IDTahunAkademik
                WHERE e.NIM = ? AND ta.NomorUrut < ?
                ORDER BY ta.NomorUrut DESC
            """, (nim, nomor_urut_aktif))
            prev_ipk_r = cur.fetchone()
            sks_quota = _get_sks_quota_by_ipk(
                float(prev_ipk_r[0]) if prev_ipk_r and prev_ipk_r[0] is not None else None
            )
            max_sks_mhs = sks_quota["maxSKS"]

            # Pastikan kelas yang dipilih berasal dari TahunAkademik aktif
            cur.execute("""
                SELECT kk.IDKelas, kk.IDTahunAkademik, mk.KodeMK, mk.NamaMK, mk.SKS, kk.NamaKelas
                FROM dbo.KelasKuliah kk
                JOIN dbo.MataKuliah mk ON mk.KodeMK = kk.KodeMK
                WHERE kk.IDKelas = ?
            """, (payload.IDKelas,))
            kls = cur.fetchone()
            if not kls:
                raise HTTPException(status_code=404, detail="Kelas tidak ditemukan.")
            if int(kls[1]) != id_ta_aktif:
                raise HTTPException(
                    status_code=400,
                    detail="Kelas yang dipilih bukan bagian dari Tahun Akademik aktif.",
                )

            kode_mk = str(kls[2])
            nama_mk = str(kls[3])
            sks_mk = int(kls[4])
            nama_kelas = str(kls[5])

            # Cek duplikasi kelas atau mata kuliah yang sama pada KRS aktif
            cur.execute("""
                SELECT TOP 1 kk.NamaKelas
                FROM dbo.DetailKRS dk
                JOIN dbo.KelasKuliah kk ON kk.IDKelas = dk.IDKelas
                WHERE dk.IDKRS = ? AND kk.KodeMK = ?
            """, (id_krs, kode_mk))
            dup = cur.fetchone()
            if dup:
                raise HTTPException(
                    status_code=400,
                    detail=f"Mata kuliah {kode_mk} ({nama_mk}) sudah terdaftar pada KRS aktif Anda (Kelas {dup[0]}).",
                )

            # [STORED PROCEDURE] dbo.sp_AjukanDetailKRS
            # Otomatis menjalankan validasi kuota, prasyarat, StatusPengambilan, serta:
            #   - Trigger dbo.trg_ValidasiBatasSKS_KRS (maks 24 SKS)
            #   - Trigger dbo.trg_AutoCreatePenilaian (buat baris awal dbo.Penilaian)
            cur.execute(
                f"EXEC {sp_name} @IDKRS = ?, @IDKelas = ?",
                (id_krs, payload.IDKelas),
            )
            conn.commit()

            # Ambil StatusPengambilan yang ditetapkan oleh SP & total SKS terbaru
            cur.execute("""
                SELECT dk.StatusPengambilan, pn.IDPenilaian
                FROM dbo.DetailKRS dk
                LEFT JOIN dbo.Penilaian pn ON pn.IDDetailKRS = dk.IDDetailKRS
                WHERE dk.IDKRS = ? AND dk.IDKelas = ?
            """, (id_krs, payload.IDKelas))
            inserted_info = cur.fetchone()
            status_pengambilan = str(inserted_info[0]) if inserted_info else "Baru"
            penilaian_created = bool(inserted_info and inserted_info[1] is not None)

            cur.execute("""
                SELECT ISNULL(SUM(mk.SKS), 0)
                FROM dbo.DetailKRS dk
                JOIN dbo.KelasKuliah kk ON kk.IDKelas = dk.IDKelas
                JOIN dbo.MataKuliah mk ON mk.KodeMK = kk.KodeMK
                WHERE dk.IDKRS = ?
            """, (id_krs,))
            total_sks_baru = int(cur.fetchone()[0] or 0)

        return {
            "status": "success",
            "storedProcedure": sp_name,
            "triggersExecuted": [
                "dbo.trg_ValidasiBatasSKS_KRS",
                "dbo.trg_AutoCreatePenilaian",
            ],
            "idKRS": id_krs,
            "idKelas": payload.IDKelas,
            "kodeMK": kode_mk,
            "namaMK": nama_mk,
            "namaKelas": nama_kelas,
            "sks": sks_mk,
            "statusPengambilan": status_pengambilan,
            "penilaianAutoCreated": penilaian_created,
            "totalSKSAktif": total_sks_baru,
            "maxSKS": max_sks_mhs,
            "message": (
                f"Mata kuliah {kode_mk} — {nama_mk} (Kelas {nama_kelas}, {sks_mk} SKS) "
                f"berhasil diajukan dengan status '{status_pengambilan}'. "
                f"Total SKS semester aktif: {total_sks_baru}/{max_sks_mhs} SKS "
                f"({sks_quota['rentangSKS']})."
            ),
        }
    except HTTPException:
        raise
    except pyodbc.Error as exc:
        raise HTTPException(status_code=400, detail=_extract_sql_error(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Gagal mengajukan KRS: {exc}")

@router.get("/dosen")
def lecturer_portal(user=Depends(require_roles("dosen"))):
    did = user["idDosen"]
    try:
        with get_connection() as conn:
            cur = conn.cursor()
            cur.execute("""
                SELECT d.IDDosen, d.NIDN, d.NamaDosen, d.IDProgramStudi, ps.KodeProgramStudi,
                       ps.NamaProgramStudi, d.StatusDosen
                FROM dbo.Dosen d
                LEFT JOIN dbo.ProgramStudi ps ON ps.IDProgramStudi = d.IDProgramStudi
                WHERE d.IDDosen = ?
            """, (did,))
            d = cur.fetchone()
            if not d:
                raise HTTPException(status_code=404, detail="Data dosen tidak ditemukan.")
            profile = {
                "idDosen": int(d[0]),
                "nidn": str(d[1]),
                "nama": str(d[2]),
                "idProgramStudi": int(d[3]),
                "kodeProdi": str(d[4]) if d[4] else "",
                "programStudi": str(d[5]) if d[5] else "—",
                "status": str(d[6]),
            }

            # Ambil seluruh komponen bobot untuk kelas yang diampu dosen
            cur.execute("""
                SELECT kc.IDKelas, kc.IDKomponenKelas, kp.NamaKomponen, kc.Bobot
                FROM dbo.DosenPengampu dp
                JOIN dbo.KomponenKelas kc ON kc.IDKelas = dp.IDKelas
                JOIN dbo.KomponenPenilaian kp ON kp.IDKomponen = kc.IDKomponen
                WHERE dp.IDDosen = ?
                ORDER BY kc.IDKelas, kp.IDKomponen
            """, (did,))
            komponen_by_kelas = {}
            for k_id, id_kk, nama_komp, bobot in cur.fetchall():
                komponen_by_kelas.setdefault(int(k_id), []).append({
                    "idKomponenKelas": int(id_kk),
                    "namaKomponen": str(nama_komp),
                    "bobot": float(bobot),
                })

            # [SCALAR FUNCTIONS] dbo.fn_TotalBobotKelas & dbo.fn_CekTotalBobotKelas
            cur.execute("""
                SELECT kk.IDKelas, mk.KodeMK, mk.NamaMK, mk.SKS, kk.NamaKelas,
                       ta.TahunAjaran, ta.Semester, ta.IsAktif, dp.PeranDosen,
                       COUNT(DISTINCT CASE WHEN k.StatusKRS = 'Disetujui' THEN k.NIM END) AS JumlahMahasiswa,
                       kk.Kuota,
                       dbo.fn_TotalBobotKelas(kk.IDKelas) AS TotalBobot,
                       dbo.fn_CekTotalBobotKelas(kk.IDKelas) AS BobotValid,
                       AVG(CAST(pn.NilaiAkhir AS FLOAT)) AS RataRataNilai,
                       SUM(CASE WHEN pn.StatusKelulusan = 'Lulus' THEN 1 ELSE 0 END) AS JumlahLulus,
                       SUM(CASE WHEN pn.StatusKelulusan = 'Tidak Lulus' THEN 1 ELSE 0 END) AS JumlahTidakLulus
                FROM dbo.DosenPengampu dp
                JOIN dbo.KelasKuliah kk ON kk.IDKelas = dp.IDKelas
                JOIN dbo.MataKuliah mk ON mk.KodeMK = kk.KodeMK
                JOIN dbo.TahunAkademik ta ON ta.IDTahunAkademik = kk.IDTahunAkademik
                LEFT JOIN dbo.DetailKRS dk ON dk.IDKelas = kk.IDKelas
                LEFT JOIN dbo.KRS k ON k.IDKRS = dk.IDKRS
                LEFT JOIN dbo.Penilaian pn ON pn.IDDetailKRS = dk.IDDetailKRS
                WHERE dp.IDDosen = ?
                GROUP BY kk.IDKelas, mk.KodeMK, mk.NamaMK, mk.SKS, kk.NamaKelas,
                         ta.TahunAjaran, ta.Semester, ta.IsAktif, ta.NomorUrut,
                         dp.PeranDosen, kk.Kuota
                ORDER BY ta.NomorUrut DESC, kk.IDKelas DESC
            """, (did,))
            classes = []
            for r in cur.fetchall():
                id_kelas = int(r[0])
                classes.append({
                    "idKelas": id_kelas,
                    "kodeMK": str(r[1]),
                    "namaMK": str(r[2]),
                    "sks": int(r[3]),
                    "kelas": str(r[4]),
                    "tahunAjaran": str(r[5]),
                    "semester": str(r[6]),
                    "isAktif": bool(r[7]),
                    "peranDosen": str(r[8]),
                    "jumlahMahasiswa": int(r[9] or 0),
                    "kuota": int(r[10]),
                    "totalBobot": float(r[11] or 0.0),
                    "bobotValid": bool(r[12]),
                    "rataRataNilai": round(float(r[13]), 2) if r[13] is not None else None,
                    "jumlahLulus": int(r[14] or 0),
                    "jumlahTidakLulus": int(r[15] or 0),
                    "komponen": komponen_by_kelas.get(id_kelas, []),
                })

            cur.execute("""
                SELECT TOP 1000
                       kk.IDKelas, m.NIM, m.NamaMahasiswa, m.Angkatan, m.StatusAkademik,
                       mk.KodeMK, mk.NamaMK, kk.NamaKelas,
                       ta.TahunAjaran, ta.Semester, k.StatusKRS,
                       pn.NilaiAkhir, pn.NilaiHuruf, pn.BobotMutu,
                       pn.PersentaseKehadiran, pn.StatusKelulusan
                FROM dbo.DosenPengampu dp
                JOIN dbo.KelasKuliah kk ON kk.IDKelas = dp.IDKelas
                JOIN dbo.MataKuliah mk ON mk.KodeMK = kk.KodeMK
                JOIN dbo.TahunAkademik ta ON ta.IDTahunAkademik = kk.IDTahunAkademik
                JOIN dbo.DetailKRS dk ON dk.IDKelas = kk.IDKelas
                JOIN dbo.KRS k ON k.IDKRS = dk.IDKRS
                JOIN dbo.Mahasiswa m ON m.NIM = k.NIM
                LEFT JOIN dbo.Penilaian pn ON pn.IDDetailKRS = dk.IDDetailKRS
                WHERE dp.IDDosen = ?
                ORDER BY ta.NomorUrut DESC, kk.IDKelas DESC, m.NIM ASC
            """, (did,))
            cols = [x[0] for x in cur.description]
            students = [
                {cols[i]: _serialize_value(v) for i, v in enumerate(row)}
                for row in cur.fetchall()
            ]

        return {"profile": profile, "classes": classes, "students": students}
    except HTTPException:
        raise
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Gagal memuat portal dosen: {exc}")


@router.post("/dosen/hitung-nilai-akhir")
def lecturer_calculate_class_grades(
    payload: HitungNilaiDosenInput,
    user=Depends(require_roles("dosen")),
):
    did = user["idDosen"]
    sp_name = get_sp_objects_config()["hitung_nilai"]
    try:
        with get_connection() as conn:
            cur = conn.cursor()

            # Pastikan dosen memang mengampu kelas yang diminta
            cur.execute("""
                SELECT kk.IDKelas, mk.KodeMK, mk.NamaMK, kk.NamaKelas, ta.TahunAjaran, ta.Semester
                FROM dbo.DosenPengampu dp
                JOIN dbo.KelasKuliah kk ON kk.IDKelas = dp.IDKelas
                JOIN dbo.MataKuliah mk ON mk.KodeMK = kk.KodeMK
                JOIN dbo.TahunAkademik ta ON ta.IDTahunAkademik = kk.IDTahunAkademik
                WHERE dp.IDDosen = ? AND dp.IDKelas = ?
            """, (did, payload.IDKelas))
            kls = cur.fetchone()
            if not kls:
                raise HTTPException(
                    status_code=403,
                    detail="Anda tidak memiliki akses untuk menghitung nilai kelas tersebut karena tidak terdaftar sebagai dosen pengampu.",
                )

            # [STORED PROCEDURE] dbo.sp_HitungNilaiAkhirKelas
            # Di dalamnya memanggil 3 Scalar Functions:
            #   - dbo.fn_CekTotalBobotKelas(@IDKelas)
            #   - dbo.fn_KonversiNilaiHuruf(@NilaiAkhir)
            #   - dbo.fn_HitungBobotMutu(@NilaiHuruf)
            cur.execute(f"EXEC {sp_name} @IDKelas = ?", (payload.IDKelas,))
            conn.commit()

            cur.execute("""
                SELECT COUNT(pn.IDPenilaian) AS TotalPeserta,
                       SUM(CASE WHEN pn.StatusKelulusan = 'Lulus' THEN 1 ELSE 0 END) AS JumlahLulus,
                       SUM(CASE WHEN pn.StatusKelulusan = 'Tidak Lulus' THEN 1 ELSE 0 END) AS JumlahTidakLulus,
                       AVG(CAST(pn.NilaiAkhir AS FLOAT)) AS RataRataNilai
                FROM dbo.DetailKRS dk
                JOIN dbo.Penilaian pn ON pn.IDDetailKRS = dk.IDDetailKRS
                WHERE dk.IDKelas = ?
            """, (payload.IDKelas,))
            stat = cur.fetchone()
            total_peserta = int(stat[0] or 0)
            jml_lulus = int(stat[1] or 0)
            jml_tidak_lulus = int(stat[2] or 0)
            rata_nilai = round(float(stat[3]), 2) if stat[3] is not None else 0.0

        _invalidate_ml_cache()
        return {
            "status": "success",
            "storedProcedure": sp_name,
            "functionsUsed": [
                "dbo.fn_CekTotalBobotKelas",
                "dbo.fn_KonversiNilaiHuruf",
                "dbo.fn_HitungBobotMutu",
            ],
            "idKelas": payload.IDKelas,
            "kodeMK": str(kls[1]),
            "namaMK": str(kls[2]),
            "namaKelas": str(kls[3]),
            "tahunAjaran": str(kls[4]),
            "semester": str(kls[5]),
            "totalPeserta": total_peserta,
            "jumlahLulus": jml_lulus,
            "jumlahTidakLulus": jml_tidak_lulus,
            "rataRataNilai": rata_nilai,
            "message": (
                f"Nilai akhir kelas #{payload.IDKelas} — {kls[1]} {kls[2]} (Kelas {kls[3]}, {kls[4]} {kls[5]}) "
                f"berhasil dihitung ulang melalui {sp_name}. "
                f"Ringkasan: {total_peserta} peserta ({jml_lulus} Lulus, {jml_tidak_lulus} Tidak Lulus, rata-rata {rata_nilai:.2f})."
            ),
        }
    except HTTPException:
        raise
    except pyodbc.Error as exc:
        raise HTTPException(status_code=400, detail=_extract_sql_error(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Gagal menghitung nilai akhir kelas: {exc}")


@router.get("/dosen/kelas/{id_kelas}/detail-nilai")
def lecturer_class_grade_details(
    id_kelas: int,
    user=Depends(require_roles("dosen")),
):
    did = user["idDosen"]
    try:
        with get_connection() as conn:
            cur = conn.cursor()

            # Pastikan dosen mengampu kelas ini
            cur.execute("""
                SELECT kk.IDKelas, mk.KodeMK, mk.NamaMK, kk.NamaKelas, mk.SKS,
                       ta.TahunAjaran, ta.Semester,
                       dbo.fn_TotalBobotKelas(kk.IDKelas) AS TotalBobot,
                       dbo.fn_CekTotalBobotKelas(kk.IDKelas) AS BobotValid
                FROM dbo.DosenPengampu dp
                JOIN dbo.KelasKuliah kk ON kk.IDKelas = dp.IDKelas
                JOIN dbo.MataKuliah mk ON mk.KodeMK = kk.KodeMK
                JOIN dbo.TahunAkademik ta ON ta.IDTahunAkademik = kk.IDTahunAkademik
                WHERE dp.IDDosen = ? AND dp.IDKelas = ?
            """, (did, id_kelas))
            kls = cur.fetchone()
            if not kls:
                raise HTTPException(
                    status_code=403,
                    detail="Anda tidak terdaftar sebagai dosen pengampu kelas tersebut.",
                )

            kelas_info = {
                "idKelas": int(kls[0]),
                "kodeMK": str(kls[1]),
                "namaMK": str(kls[2]),
                "namaKelas": str(kls[3]),
                "sks": int(kls[4]),
                "tahunAjaran": str(kls[5]),
                "semester": str(kls[6]),
                "totalBobot": float(kls[7] or 0.0),
                "bobotValid": bool(kls[8]),
            }

            cur.execute("""
                SELECT kc.IDKomponenKelas, kc.IDKomponen, kp.NamaKomponen, kc.Bobot
                FROM dbo.KomponenKelas kc
                JOIN dbo.KomponenPenilaian kp ON kp.IDKomponen = kc.IDKomponen
                WHERE kc.IDKelas = ?
                ORDER BY kc.IDKomponen ASC
            """, (id_kelas,))
            komponen = [
                {
                    "idKomponenKelas": int(r[0]),
                    "idKomponen": int(r[1]),
                    "namaKomponen": str(r[2]),
                    "bobot": float(r[3]),
                }
                for r in cur.fetchall()
            ]

            cur.execute("""
                SELECT dk.IDDetailKRS, m.NIM, m.NamaMahasiswa, k.StatusKRS,
                       pn.IDPenilaian, pn.PersentaseKehadiran, pn.NilaiAkhir,
                       pn.NilaiHuruf, pn.BobotMutu, pn.StatusKelulusan
                FROM dbo.DetailKRS dk
                JOIN dbo.KRS k ON k.IDKRS = dk.IDKRS
                JOIN dbo.Mahasiswa m ON m.NIM = k.NIM
                LEFT JOIN dbo.Penilaian pn ON pn.IDDetailKRS = dk.IDDetailKRS
                WHERE dk.IDKelas = ?
                ORDER BY m.NIM ASC
            """, (id_kelas,))
            peserta_rows = cur.fetchall()

            cur.execute("""
                SELECT dk.IDDetailKRS, dp.IDKomponenKelas, dp.Nilai
                FROM dbo.DetailKRS dk
                JOIN dbo.Penilaian pn ON pn.IDDetailKRS = dk.IDDetailKRS
                JOIN dbo.DetailPenilaian dp ON dp.IDPenilaian = pn.IDPenilaian
                WHERE dk.IDKelas = ?
            """, (id_kelas,))
            nilai_map = {}
            for id_dk, id_kk, nilai_val in cur.fetchall():
                nilai_map.setdefault(int(id_dk), {})[str(int(id_kk))] = float(nilai_val)

            peserta = []
            for r in peserta_rows:
                id_dk = int(r[0])
                peserta.append({
                    "idDetailKRS": id_dk,
                    "nim": str(r[1]),
                    "namaMahasiswa": str(r[2]),
                    "statusKRS": str(r[3]),
                    "idPenilaian": int(r[4]) if r[4] is not None else None,
                    "persentaseKehadiran": float(r[5]) if r[5] is not None else None,
                    "nilaiAkhir": float(r[6]) if r[6] is not None else None,
                    "nilaiHuruf": str(r[7]) if r[7] is not None else None,
                    "bobotMutu": float(r[8]) if r[8] is not None else None,
                    "statusKelulusan": str(r[9]) if r[9] is not None else None,
                    "nilaiKomponen": nilai_map.get(id_dk, {}),
                })

        return {"kelas": kelas_info, "komponen": komponen, "peserta": peserta}
    except HTTPException:
        raise
    except Exception as exc:
        raise HTTPException(
            status_code=500, detail=f"Gagal memuat detail nilai kelas: {exc}"
        )


@router.post("/dosen/simpan-nilai")
def lecturer_save_component_grades(
    payload: SimpanNilaiMahasiswaInput,
    user=Depends(require_roles("dosen")),
):
    did = user["idDosen"]
    sp_name = get_sp_objects_config()["simpan_nilai"]
    try:
        with get_connection() as conn:
            cur = conn.cursor()

            # Pastikan dosen mengampu kelas ini
            cur.execute("""
                SELECT 1
                FROM dbo.DosenPengampu
                WHERE IDDosen = ? AND IDKelas = ?
            """, (did, payload.IDKelas))
            if not cur.fetchone():
                raise HTTPException(
                    status_code=403,
                    detail="Anda tidak memiliki akses untuk mengubah nilai pada kelas tersebut.",
                )

            # Pastikan IDDetailKRS benar-benar milik kelas ini
            cur.execute("""
                SELECT dk.IDDetailKRS, k.NIM, m.NamaMahasiswa
                FROM dbo.DetailKRS dk
                JOIN dbo.KRS k ON k.IDKRS = dk.IDKRS
                JOIN dbo.Mahasiswa m ON m.NIM = k.NIM
                WHERE dk.IDDetailKRS = ? AND dk.IDKelas = ?
            """, (payload.IDDetailKRS, payload.IDKelas))
            mhs_row = cur.fetchone()
            if not mhs_row:
                raise HTTPException(
                    status_code=400,
                    detail="Peserta (IDDetailKRS) tidak terdaftar pada kelas yang dipilih.",
                )

            if not payload.KomponenNilai and payload.PersentaseKehadiran is None:
                raise HTTPException(
                    status_code=400,
                    detail="Isi minimal satu nilai komponen atau persentase kehadiran sebelum menyimpan.",
                )

            # Jalankan SP dbo.sp_SimpanNilaiKomponenMahasiswa
            if payload.KomponenNilai:
                for idx, item in enumerate(payload.KomponenNilai):
                    hadir_param = payload.PersentaseKehadiran if idx == 0 else None
                    cur.execute(
                        f"EXEC {sp_name} @IDDetailKRS = ?, @IDKomponenKelas = ?, @Nilai = ?, @PersentaseKehadiran = ?",
                        (
                            payload.IDDetailKRS,
                            item.IDKomponenKelas,
                            item.Nilai,
                            hadir_param,
                        ),
                    )
            else:
                cur.execute(
                    f"EXEC {sp_name} @IDDetailKRS = ?, @IDKomponenKelas = NULL, @Nilai = NULL, @PersentaseKehadiran = ?",
                    (payload.IDDetailKRS, payload.PersentaseKehadiran),
                )
            conn.commit()

            cur.execute("""
                SELECT PersentaseKehadiran, StatusKelulusan
                FROM dbo.Penilaian
                WHERE IDDetailKRS = ?
            """, (payload.IDDetailKRS,))
            pn_after = cur.fetchone()
            hadir_after = float(pn_after[0]) if pn_after and pn_after[0] is not None else None
            status_after = str(pn_after[1]) if pn_after and pn_after[1] else None
            auto_tidak_lulus = hadir_after is not None and hadir_after < 75.0

        pesan = (
            f"Nilai komponen & kehadiran untuk {mhs_row[1]} ({mhs_row[2]}) berhasil disimpan melalui {sp_name}. "
        )
        if auto_tidak_lulus:
            pesan += (
                f"Karena kehadiran ({hadir_after:.1f}%) di bawah 75%, status kelulusan otomatis ditetapkan menjadi TIDAK LULUS. "
            )
        pesan += "Klik 'Hitung Nilai Akhir Kelas' untuk menghitung ulang Nilai Akhir dan Huruf Mutu."

        return {
            "status": "success",
            "storedProcedure": sp_name,
            "idKelas": payload.IDKelas,
            "idDetailKRS": payload.IDDetailKRS,
            "nim": str(mhs_row[1]),
            "namaMahasiswa": str(mhs_row[2]),
            "jumlahKomponenDisimpan": len(payload.KomponenNilai),
            "persentaseKehadiran": hadir_after,
            "statusKelulusan": status_after,
            "autoTidakLulus": auto_tidak_lulus,
            "message": pesan,
        }
    except HTTPException:
        raise
    except pyodbc.Error as exc:
        raise HTTPException(status_code=400, detail=_extract_sql_error(exc))
    except Exception as exc:
        raise HTTPException(
            status_code=500, detail=f"Gagal menyimpan nilai komponen: {exc}"
        )

@router.get("/admin")
def admin_portal(user=Depends(require_roles("admin"))):
    try:
        state=ensure_pipeline(False)
        return {"user":user,"count":len(state["students"]),"data":state["students"],"mlAnalytics":state["mlAnalytics"]}
    except Exception as exc: raise HTTPException(status_code=500,detail=f"Gagal memuat dashboard admin: {exc}")
