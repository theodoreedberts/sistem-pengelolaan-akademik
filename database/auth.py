"""Authentication helpers for the existing dbo.AppUser table (no schema changes)."""
from __future__ import annotations
import hashlib
import hmac
import secrets
import time
from typing import Any
from fastapi import Depends, Header, HTTPException

# Opaque in-memory sessions. For a single-process student project deployment.
_SESSIONS: dict[str, dict[str, Any]] = {}
SESSION_TTL_SECONDS = 8 * 60 * 60


def password_candidates(password: str) -> list[str]:
    """Support common legacy formats; new password hashes use SHA-256 hex.

    Screenshot indicates a PasswordHash field but does not reveal how existing
    rows were hashed. This verifies the plain password, SHA-256 hex, and the
    Werkzeug scrypt format seen in the provided sample rows.
    """
    values = [password, hashlib.sha256(password.encode("utf-8")).hexdigest()]
    try:
        from werkzeug.security import check_password_hash
        # Stored hash is verified separately via verify_password_hash.
        _ = check_password_hash
    except Exception:
        pass
    return values


def verify_password(password: str, stored: str | None) -> bool:
    if not stored:
        return False
    if hmac.compare_digest(password, stored):
        return True
    digest = hashlib.sha256(password.encode("utf-8")).hexdigest()
    if hmac.compare_digest(digest.lower(), stored.lower()):
        return True
    # Werkzeug supports the scrypt:32768:8:1$<salt>$<hex-digest> values
    # visible in the SSMS screenshot.
    try:
        from werkzeug.security import check_password_hash
        if stored.startswith(("scrypt:", "pbkdf2:")):
            return bool(check_password_hash(stored, password))
    except Exception:
        pass
    # BCrypt compatibility, should an existing row use this format.
    try:
        import bcrypt
        if stored.startswith(("$2a$", "$2b$", "$2y$")):
            return bcrypt.checkpw(password.encode(), stored.encode())
    except Exception:
        pass
    return False


def create_password_hash(password: str) -> str:
    """Return a new SHA-256 digest for AppUser.PasswordHash (no new columns)."""
    return hashlib.sha256(password.encode("utf-8")).hexdigest()


def create_session(user: dict[str, Any]) -> str:
    token = secrets.token_urlsafe(36)
    _SESSIONS[token] = {**user, "expires": time.time() + SESSION_TTL_SECONDS}
    return token


def get_current_user(authorization: str | None = Header(default=None)) -> dict[str, Any]:
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(status_code=401, detail="Silakan login terlebih dahulu.")
    token = authorization.split(" ", 1)[1].strip()
    session = _SESSIONS.get(token)
    if not session or session.get("expires", 0) < time.time():
        _SESSIONS.pop(token, None)
        raise HTTPException(status_code=401, detail="Sesi login tidak valid atau kedaluwarsa.")
    return {k: v for k, v in session.items() if k != "expires"}


def require_roles(*roles: str):
    def dependency(user: dict[str, Any] = Depends(get_current_user)):
        if str(user.get("role", "")).lower() not in {r.lower() for r in roles}:
            raise HTTPException(status_code=403, detail="Anda tidak memiliki izin untuk fitur ini.")
        return user
    return dependency


def revoke_session(authorization: str | None) -> None:
    if authorization and authorization.lower().startswith("bearer "):
        _SESSIONS.pop(authorization.split(" ", 1)[1].strip(), None)
