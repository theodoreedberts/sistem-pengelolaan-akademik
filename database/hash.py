import re
from werkzeug.security import generate_password_hash
from main import get_connection

SHA256_RE = re.compile(r"^[0-9a-fA-F]{64}$")


def is_already_hashed(value: str) -> bool:
    if value.startswith(("scrypt:", "pbkdf2:", "$2a$", "$2b$", "$2y$")):
        return True
    if SHA256_RE.fullmatch(value):
        return True
    return False


def main():
    updated = 0
    skipped = 0

    with get_connection() as conn:
        cur = conn.cursor()
        cur.execute("SELECT UserID, Username, PasswordHash FROM dbo.AppUser")
        rows = cur.fetchall()

        for user_id, username, stored in rows:
            stored_str = str(stored or "")
            if not stored_str or is_already_hashed(stored_str):
                skipped += 1
                continue

            hashed = generate_password_hash(stored_str)
            cur.execute(
                "UPDATE dbo.AppUser SET PasswordHash = ? WHERE UserID = ?",
                (hashed, user_id),
            )
            print(f"[HASHED] UserID={user_id} Username={username}")
            updated += 1

        conn.commit()

    print(f"Selesai. Di-hash: {updated}, Dilewati (sudah hash/kosong): {skipped}")


if __name__ == "__main__":
    main()
