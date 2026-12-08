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
    return os.getenv("API_KEY", "").strip()


DEFAULT_GEMINI_MODEL = "gemini-3.5-flash-lite"


def get_transcript_api_key() -> str:
    return os.getenv("TRANSCRIPT_API_KEY", "").strip()


def get_gemini_api_key() -> str:
    return os.getenv("GEMINI_API_KEY", "").strip()


def get_gemini_model() -> str:
    return os.getenv("GEMINI_MODEL", "").strip() or DEFAULT_GEMINI_MODEL
