"""Login routes for dbo.AppUser, whose existing columns are not modified."""
from typing import Optional
from fastapi import APIRouter, Depends, Header, HTTPException
from pydantic import BaseModel, Field
from auth import create_session, verify_password, get_current_user, revoke_session

def get_connection():
    from main import get_connection as main_get_connection
    return main_get_connection()

router = APIRouter(prefix="/api/auth", tags=["Authentication"])

class LoginInput(BaseModel):
    username: str = Field(min_length=1, max_length=100)
    password: str = Field(min_length=1, max_length=200)

@router.post("/login")
def login(payload: LoginInput):
    try:
        with get_connection() as conn:
            cur = conn.cursor()
            cur.execute("""
                SELECT UserID, Username, PasswordHash, Role, NIM, IDDosen, IsActive
                FROM dbo.AppUser
                WHERE Username = ?
            """, (payload.username.strip(),))
            row = cur.fetchone()
        if not row or not bool(row[6]) or not verify_password(payload.password, str(row[2] or "")):
            raise HTTPException(status_code=401, detail="Username atau password salah, atau akun tidak aktif.")
        role = str(row[3] or "").strip().lower()
        if role not in {"admin", "dosen", "mahasiswa"}:
            raise HTTPException(status_code=403, detail="Role akun tidak dikenal.")
        user = {
            "userID": int(row[0]), "username": str(row[1]), "role": role,
            "nim": str(row[4]) if row[4] is not None else None,
            "idDosen": int(row[5]) if row[5] is not None else None,
        }
        if role == "mahasiswa" and not user["nim"]:
            raise HTTPException(status_code=403, detail="Akun mahasiswa belum terhubung ke NIM.")
        if role == "dosen" and user["idDosen"] is None:
            raise HTTPException(status_code=403, detail="Akun dosen belum terhubung ke IDDosen.")
        token = create_session(user)
        return {"access_token": token, "token_type": "bearer", "user": user}
    except HTTPException:
        raise
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Login gagal: {exc}")

@router.get("/me")
def me(user=Depends(get_current_user)):
    return {"user": user}

@router.post("/logout")
def logout(authorization: Optional[str] = Header(default=None)):
    revoke_session(authorization)
    return {"status": "success", "message": "Logout berhasil."}
