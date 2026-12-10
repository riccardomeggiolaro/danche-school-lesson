import secrets
from datetime import datetime, timedelta, timezone

import bcrypt
import jwt

from .config import get_settings

# Niente caratteri ambigui (0/O, 1/I/L) perché i codici si dettano a voce.
CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"


def hash_password(password: str) -> str:
    return bcrypt.hashpw(password.encode(), bcrypt.gensalt()).decode()


def verify_password(password: str, password_hash: str) -> bool:
    try:
        return bcrypt.checkpw(password.encode(), password_hash.encode())
    except ValueError:
        return False


def create_token(user_id: int) -> str:
    s = get_settings()
    now = datetime.now(timezone.utc)
    payload = {"sub": str(user_id), "iat": now, "exp": now + timedelta(hours=s.jwt_expire_hours)}
    return jwt.encode(payload, s.jwt_secret, algorithm="HS256")


def decode_token(token: str) -> int | None:
    try:
        payload = jwt.decode(token, get_settings().jwt_secret, algorithms=["HS256"])
        return int(payload["sub"])
    except (jwt.PyJWTError, KeyError, ValueError):
        return None


def random_code(length: int) -> str:
    return "".join(secrets.choice(CODE_ALPHABET) for _ in range(length))


def normalize_code(code: str) -> str:
    return code.strip().upper().replace("-", "").replace(" ", "")


def create_file_token(user_id: int, kind: str, object_id: int) -> str:
    """Link a scadenza per aprire un documento senza l'header Authorization."""
    s = get_settings()
    now = datetime.now(timezone.utc)
    payload = {
        "sub": str(user_id),
        "oid": object_id,
        "typ": kind,
        "exp": now + timedelta(hours=1),
    }
    return jwt.encode(payload, s.jwt_secret, algorithm="HS256")


def check_file_token(token: str, kind: str, object_id: int) -> bool:
    try:
        payload = jwt.decode(token, get_settings().jwt_secret, algorithms=["HS256"])
    except jwt.PyJWTError:
        return False
    return payload.get("typ") == kind and payload.get("oid") == object_id


def create_stream_token(user_id: int, lesson_id: int) -> str:
    """Link di riproduzione a scadenza: il player non può mandare l'header Authorization."""
    s = get_settings()
    now = datetime.now(timezone.utc)
    payload = {
        "sub": str(user_id),
        "lid": lesson_id,
        "typ": "stream",
        "exp": now + timedelta(hours=s.stream_link_hours),
    }
    return jwt.encode(payload, s.jwt_secret, algorithm="HS256")


def check_stream_token(token: str, lesson_id: int) -> bool:
    try:
        payload = jwt.decode(token, get_settings().jwt_secret, algorithms=["HS256"])
    except jwt.PyJWTError:
        return False
    return payload.get("typ") == "stream" and payload.get("lid") == lesson_id
