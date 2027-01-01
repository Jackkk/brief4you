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


def get_owner_email() -> str:
    """The single owner account (can never be locked out or demoted)."""
    explicit = os.getenv("OWNER_EMAIL", "").strip().lower()
    if explicit:
        return explicit
    return get_legacy_owner_email()


def get_legacy_owner_email() -> str:
    """The account that receives the links saved before sign-in existed."""
    return os.getenv("LEGACY_OWNER_EMAIL", DEFAULT_OWNER_EMAIL).strip().lower()


def get_daily_analysis_limit() -> int:
    """New Gemini analyses per user per day (0 = unlimited). Admins are never limited."""
    try:
        return max(0, int(os.getenv("DAILY_ANALYSIS_LIMIT", "20")))
    except ValueError:
        return 20


def get_daily_chapter_limit() -> int:
    """Paid chapter runs per user per day (0 = unlimited). Cached chapters are free. Admins are never limited."""
    return _int_env("DAILY_CHAPTER_LIMIT", 20)


def _uris(name: str, default: str) -> set:
    return {u.strip() for u in os.getenv(name, default).split(",") if u.strip()}


# The Chrome extension's fixed ID comes from the public key in extension/manifest.json.
DEFAULT_EXTENSION_REDIRECT = "https://hfpfdchkdmadlckjlgebfddoongpblpp.chromiumapp.org/"


def get_mobile_redirect_uris() -> set:
    """Where the sign-in page may send the one-time code: the iPhone app and the Chrome extension."""
    return _uris("MOBILE_REDIRECT_URIS", "linksapp://auth") | _uris("EXTENSION_REDIRECT_URIS",
                                                                    DEFAULT_EXTENSION_REDIRECT)


DEFAULT_GEMINI_MODEL = "gemini-3.5-flash-lite"


def get_transcript_api_key() -> str:
    return os.getenv("TRANSCRIPT_API_KEY", "").strip()


def get_youtube_data_api_key() -> str:
    return os.getenv("YOUTUBE_DATA_API_KEY", "").strip()


def get_gemini_api_key() -> str:
    return os.getenv("GEMINI_API_KEY", "").strip()


def get_gemini_model() -> str:
    return os.getenv("GEMINI_MODEL", "").strip() or DEFAULT_GEMINI_MODEL


# ---------- Podcasts ----------


def _float_env(name: str, default: float) -> float:
    try:
        return max(0.0, float(os.getenv(name, str(default))))
    except ValueError:
        return default


def _int_env(name: str, default: int, minimum: int = 0) -> int:
    try:
        return max(minimum, int(os.getenv(name, str(default))))
    except ValueError:
        return default


def _str_env(name: str, default: str = "") -> str:
    return os.getenv(name, "").strip() or default


def get_podcast_script_model() -> str:
    return _str_env("PODCAST_SCRIPT_MODEL", get_gemini_model())


def get_gemini_tts_model() -> str:
    return _str_env("GEMINI_TTS_MODEL", "gemini-3.8-flash-tts")


def get_gemini_tts_voices() -> dict:
    # Optional: only when set do they replace the voices of the admin "Voices" settings defaults.
    return {
        "narrator": _str_env("GEMINI_TTS_VOICE_NARRATOR"),
        "A": _str_env("GEMINI_TTS_VOICE_HOST_A"),
        "B": _str_env("GEMINI_TTS_VOICE_HOST_B"),
    }


def get_fish_api_key() -> str:
    return os.getenv("FISH_API_KEY", "").strip()


def get_fish_model() -> str:
    return _str_env("FISH_MODEL", "s3-pro")


def get_fish_voices() -> dict:
    # Optional voice ids from https://fish.audio ("Copy Model Id"); only when set do they replace the defaults.
    return {
        "narrator": _str_env("FISH_VOICE_NARRATOR"),
        "A": _str_env("FISH_VOICE_HOST_A"),
        "B": _str_env("FISH_VOICE_HOST_B"),
    }


def get_podcast_monthly_budget_usd() -> float:
    """Shared monthly cap for ALL users' podcasts, in estimated USD at list prices."""
    return _float_env("PODCAST_MONTHLY_BUDGET_USD", 50.0)


def get_podcast_daily_limit() -> int:
    """Optional cap on new podcasts per user per UTC day. Off by default (0); admins are never limited."""
    return _int_env("PODCAST_DAILY_LIMIT", 0)


def get_podcast_max_concurrent() -> int:
    return _int_env("PODCAST_MAX_CONCURRENT", 1, minimum=1)


def get_podcast_max_queued() -> int:
    return _int_env("PODCAST_MAX_QUEUED", 20, minimum=1)


def get_podcast_worker_mode() -> str:
    """"thread" (default: background threads), "inline" (run in the request, for tests) or "off"."""
    return _str_env("PODCAST_WORKER_MODE", "thread")


def get_podcast_url_minutes() -> int:
    return _int_env("PODCAST_AUDIO_URL_MINUTES", 30, minimum=1)


def get_podcast_url_secret() -> str:
    return os.getenv("PODCAST_URL_SECRET", "").strip()


def get_price_override(name: str):
    """Optional price override (USD per 1M tokens or bytes), e.g. PODCAST_PRICE_FISH_PER_M_BYTES=15."""
    value = os.getenv(name, "").strip()
    if not value:
        return None
    try:
        return max(0.0, float(value))
    except ValueError:
        return None


def get_s3_settings() -> dict:
    return {
        "endpoint_url": os.getenv("S3_ENDPOINT_URL", "").strip(),
        "bucket": os.getenv("S3_BUCKET", "").strip(),
        "access_key": os.getenv("S3_ACCESS_KEY_ID", "").strip(),
        "secret_key": os.getenv("S3_SECRET_ACCESS_KEY", "").strip(),
        "region": _str_env("S3_REGION", "auto"),
    }


def get_local_storage_dir() -> str:
    """Development/tests only: keep podcast audio in this folder instead of S3 (never on Render)."""
    return os.getenv("PODCAST_LOCAL_STORAGE_DIR", "").strip()


# ---------- PDF documents ----------

def get_pdf_max_bytes() -> int:
    """Largest PDF accepted (upload or URL import)."""
    return _int_env("PDF_MAX_MB", 20, minimum=1) * 1024 * 1024


def get_pdf_max_pages() -> int:
    """Text is extracted from at most this many pages."""
    return _int_env("PDF_MAX_PAGES", 500, minimum=1)


def get_pdf_scan_max_pages() -> int:
    """Scanned / partly scanned PDFs: Gemini reads the pages themselves up to this many pages."""
    return _int_env("PDF_SCAN_MAX_PAGES", 100, minimum=0)


def get_pdf_scan_max_bytes() -> int:
    return _int_env("PDF_SCAN_MAX_MB", 14, minimum=0) * 1024 * 1024
