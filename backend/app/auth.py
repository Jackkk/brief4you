"""Sign-in.

1. The user signs in with Google through Neon Auth (in the web page). Neon gives a short JWT (15 min).
2. The backend checks that JWT with Neon's public keys (JWKS) and gives back its own long-lived
   app token ("lk_…", 365 days). Web and iPhone apps send it as `Authorization: Bearer lk_…`.
Only a SHA-256 hash of each app token is stored, so a database leak doesn't leak tokens.
"""
import hashlib
import secrets
import threading
import time
from datetime import datetime, timedelta, timezone
from functools import lru_cache
from typing import Optional
from urllib.parse import urlparse

import jwt
from fastapi import Depends, HTTPException, Request, Security, status
from fastapi.security import APIKeyHeader, HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import select
from sqlalchemy.orm import Session, make_transient_to_detached

from .config import get_api_key, get_legacy_owner_email, get_neon_auth_url
from .database import get_db
from .models import ApiToken, User, utcnow
from .users import is_admin, is_owner, upsert_user

TOKEN_PREFIX = "lk_"
TOKEN_LIFETIME = timedelta(days=365)
TOKEN_CACHE_TTL_SECONDS = 60.0

_token_cache_lock = threading.Lock()
# token_hash -> (monotonic_expire_at, token_expires_at, user_snapshot_dict)
_token_cache: dict[str, tuple[float, datetime, dict]] = {}
_USER_SNAPSHOT_FIELDS = (
    "id", "email", "email_verified", "name", "image", "language",
    "preferred_languages", "platforms", "onboarding_completed_at", "role", "created_at",
)


def _snapshot_user(user: User) -> dict:
    return {field: getattr(user, field) for field in _USER_SNAPSHOT_FIELDS}


def invalidate_token(token_hash: str) -> None:
    with _token_cache_lock:
        _token_cache.pop(token_hash, None)


def invalidate_user(user_id: str) -> None:
    with _token_cache_lock:
        stale = [h for h, (_exp, _texp, snap) in _token_cache.items() if snap.get("id") == user_id]
        for h in stale:
            _token_cache.pop(h, None)


def clear_token_cache() -> None:
    with _token_cache_lock:
        _token_cache.clear()

bearer = HTTPBearer(auto_error=False)
api_key_header = APIKeyHeader(name="X-API-Key", auto_error=False)


def unauthorized(detail: str = "Please sign in") -> HTTPException:
    return HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail=detail,
                         headers={"WWW-Authenticate": "Bearer"})


def as_utc(value: datetime) -> datetime:
    # SQLite gives back naive datetimes (always UTC here); Postgres gives aware ones.
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value


def hash_secret(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


# ---------- Neon JWT ----------


def neon_origin() -> str:
    parsed = urlparse(get_neon_auth_url())
    return f"{parsed.scheme}://{parsed.netloc}"


@lru_cache(maxsize=4)
def _jwks_client(jwks_url: str) -> jwt.PyJWKClient:
    return jwt.PyJWKClient(jwks_url, cache_keys=True, lifespan=3600, timeout=10)


def get_signing_key(token: str):
    """Neon's public key that signed this JWT (downloaded from the JWKS URL, then cached)."""
    return _jwks_client(f"{get_neon_auth_url()}/.well-known/jwks.json").get_signing_key_from_jwt(token).key


def verify_neon_jwt(token: str) -> dict:
    """Claims of a valid Neon Auth JWT, else 401."""
    if not get_neon_auth_url():
        raise unauthorized("Sign-in is not configured on the server (NEON_AUTH_URL is missing)")
    try:
        claims = jwt.decode(
            token,
            get_signing_key(token),
            algorithms=["EdDSA"],
            issuer=neon_origin(),
            audience=neon_origin(),
            leeway=30,
            options={"require": ["exp", "sub", "iss", "aud"]},
        )
    except jwt.PyJWKClientError:
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                            detail="Could not reach the sign-in service. Try again.")
    except jwt.InvalidTokenError:
        raise unauthorized("Invalid or expired sign-in. Please sign in again.")
    if not claims.get("email"):
        raise unauthorized("Your account has no email address")
    # Google always verifies emails. Refusing unverified ones stops anyone from posing as another email address
    # (e.g. if email/password sign-up is ever enabled in Neon Auth).
    if claims.get("emailVerified") is not True:
        raise unauthorized("Please verify your email address, then sign in again.")
    return claims


def neon_user(
    request: Request,
    credentials: Optional[HTTPAuthorizationCredentials] = Security(bearer),
    db: Session = Depends(get_db),
) -> User:
    """The user of a fresh Neon JWT (used only by the sign-in endpoints)."""
    if credentials is None or credentials.credentials.startswith(TOKEN_PREFIX):
        raise unauthorized("A Neon Auth sign-in token is required")
    claims = verify_neon_jwt(credentials.credentials)
    return upsert_user(db, claims, request.headers.get("accept-language"))


# ---------- App tokens ----------


def issue_token(db: Session, user: User, kind: str) -> tuple:
    """Returns (token, expires_at). The token itself is shown once and never stored."""
    token = TOKEN_PREFIX + secrets.token_urlsafe(32)
    expires_at = utcnow() + TOKEN_LIFETIME
    db.add(ApiToken(user_id=user.id, token_hash=hash_secret(token), kind=kind, expires_at=expires_at))
    db.commit()
    return token, expires_at


def _user_from_app_token(db: Session, token: str) -> User:
    token_hash = hash_secret(token)
    now = utcnow()
    mono = time.monotonic()

    with _token_cache_lock:
        cached = _token_cache.get(token_hash)
    if cached is not None:
        mono_exp, token_exp, snap = cached
        if mono < mono_exp and as_utc(token_exp) > now:
            detached = User(**snap)
            make_transient_to_detached(detached)
            return db.merge(detached, load=False)
        invalidate_token(token_hash)

    row = db.scalar(select(ApiToken).where(ApiToken.token_hash == token_hash))
    if row is None or as_utc(row.expires_at) <= now:
        raise unauthorized("Your session has expired. Please sign in again.")
    if now - as_utc(row.last_used_at) > timedelta(hours=1):  # don't write on every request
        row.last_used_at = now
        db.commit()
    user = db.get(User, row.user_id)
    if user is None:
        raise unauthorized()
    with _token_cache_lock:
        if len(_token_cache) >= 512:
            _token_cache.clear()
        _token_cache[token_hash] = (mono + TOKEN_CACHE_TTL_SECONDS, as_utc(row.expires_at), _snapshot_user(user))
    return user


def current_user(
    request: Request,
    credentials: Optional[HTTPAuthorizationCredentials] = Security(bearer),
    _api_key: Optional[str] = Security(api_key_header),
    db: Session = Depends(get_db),
) -> User:
    if credentials is not None:
        token = credentials.credentials
        if token.startswith(TOKEN_PREFIX):
            return _user_from_app_token(db, token)
        # Also accept a Neon JWT directly (handy for tests with curl).
        return upsert_user(db, verify_neon_jwt(token), request.headers.get("accept-language"))

    # Legacy shared X-API-Key fallback disabled for App Store / public release security.
    raise unauthorized()


def require_admin(user: User = Depends(current_user)) -> User:
    if not is_admin(user):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Admins only")
    return user


def require_owner(user: User = Depends(current_user)) -> User:
    if not is_owner(user):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Owner only")
    return user
