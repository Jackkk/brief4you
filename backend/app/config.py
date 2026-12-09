"""Settings read from environment variables."""
import os
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parent.parent
LOCAL_SQLITE_URL = f"sqlite:///{BACKEND_DIR / 'links.db'}"


def get_database_url() -> str:
    """Return the SQLAlchemy URL: Neon/Postgres if DATABASE_URL is set, else a local SQLite file."""
    url = os.getenv("DATABASE_URL", "").strip()
    if not url:
        return LOCAL_SQLITE_URL
    # Neon/Render give "postgres://" or "postgresql://"; tell SQLAlchemy to use the psycopg (v3) driver.
    for prefix in ("postgres://", "postgresql://"):
        if url.startswith(prefix):
            return "postgresql+psycopg://" + url[len(prefix):]
    return url


def get_api_key() -> str:
    """Old shared key (X-API-Key header). Transition only: delete API_KEY on Render to turn it off."""
    return os.getenv("API_KEY", "").strip()


def get_neon_auth_url() -> str:
    """Neon Auth base URL, e.g. https://ep-xxx.neonauth.eu-central-1.aws.neon.tech/neondb/auth"""
    return os.getenv("NEON_AUTH_URL", "").strip().rstrip("/")


def _email_list(name: str, default: str) -> set:
    return {e.strip().lower() for e in os.getenv(name, default).split(",") if e.strip()}


DEFAULT_OWNER_EMAIL = "jack.roubaud@gmail.com"


def get_admin_emails() -> set:
    return _email_list("ADMIN_EMAILS", DEFAULT_OWNER_EMAIL)


def get_legacy_owner_email() -> str:
    """The account that receives the links saved before sign-in existed."""
    return os.getenv("LEGACY_OWNER_EMAIL", DEFAULT_OWNER_EMAIL).strip().lower()


def get_daily_analysis_limit() -> int:
    """New Gemini analyses per user per day (0 = unlimited). Admins are never limited."""
    try:
        return max(0, int(os.getenv("DAILY_ANALYSIS_LIMIT", "20")))
    except ValueError:
        return 20


def get_mobile_redirect_uris() -> set:
    return {u.strip() for u in os.getenv("MOBILE_REDIRECT_URIS", "linksapp://auth").split(",") if u.strip()}


DEFAULT_GEMINI_MODEL = "gemini-3.5-flash-lite"


def get_transcript_api_key() -> str:
    return os.getenv("TRANSCRIPT_API_KEY", "").strip()


def get_gemini_api_key() -> str:
    return os.getenv("GEMINI_API_KEY", "").strip()


def get_gemini_model() -> str:
    return os.getenv("GEMINI_MODEL", "").strip() or DEFAULT_GEMINI_MODEL
