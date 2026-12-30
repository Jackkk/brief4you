import os
import tempfile

# Configure the app BEFORE it is imported: throwaway SQLite DB and a known API key.
_tmpdir = tempfile.mkdtemp()
os.environ["DATABASE_URL"] = f"sqlite:///{os.path.join(_tmpdir, 'test.db')}"
os.environ["API_KEY"] = "test-key"
# Fake keys: the real TranscriptAPI / Gemini are never called in tests (see the `fake_ai` fixture).
os.environ["TRANSCRIPT_API_KEY"] = "fake-transcript-key"
os.environ["GEMINI_API_KEY"] = "fake-gemini-key"
os.environ.pop("GEMINI_MODEL", None)
# Fake Neon Auth: tests sign their own JWTs with a throwaway key (see `neon_jwt`).
os.environ["NEON_AUTH_URL"] = "https://auth.test/neondb/auth"
# Podcasts: jobs run inside the request (no threads), audio goes to a temp folder, fake Fish key.
os.environ["PODCAST_WORKER_MODE"] = "inline"
os.environ["PODCAST_LOCAL_STORAGE_DIR"] = os.path.join(_tmpdir, "podcast-audio")
os.environ["FISH_API_KEY"] = "fake-fish-key"
for name in ("S3_BUCKET", "S3_ACCESS_KEY_ID", "S3_SECRET_ACCESS_KEY", "PODCAST_DAILY_LIMIT",
             "PODCAST_MONTHLY_BUDGET_USD", "PODCAST_URL_SECRET"):
    os.environ.pop(name, None)
for name in ("ADMIN_EMAILS", "LEGACY_OWNER_EMAIL", "DAILY_ANALYSIS_LIMIT", "MOBILE_REDIRECT_URIS",
             "EXTENSION_REDIRECT_URIS"):
    os.environ.pop(name, None)

import hashlib  # noqa: E402
import json  # noqa: E402
import re  # noqa: E402
import time  # noqa: E402

import jwt  # noqa: E402
import pytest  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import analysis, auth, chapters, gemini, video_meta  # noqa: E402
from app.database import Base, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.transcript import Transcript, VideoMetadata  # noqa: E402

# The `client` fixture is already signed in as the admin; AUTH adds nothing (kept for readability).
AUTH = {}
ANON = {"Authorization": ""}  # a request without sign-in
ADMIN_EMAIL = "jack.roubaud@gmail.com"
NEON_KEY = Ed25519PrivateKey.generate()


def neon_jwt(email, verified=True, expires_in=900, key=NEON_KEY, **claims):
    now = int(time.time())
    payload = {
        "sub": "u-" + hashlib.sha1(email.encode()).hexdigest()[:12], "email": email, "emailVerified": verified,
        "name": email.split("@")[0], "iss": "https://auth.test", "aud": "https://auth.test",
        "iat": now, "exp": now + expires_in, **claims,
    }
    return jwt.encode(payload, key, algorithm="EdDSA")


def login(client, email=ADMIN_EMAIL, accept_language=None, **claims):
    """Signs in like the web app does. Returns the headers to use for that user."""
    headers = {"Authorization": f"Bearer {neon_jwt(email, **claims)}"}
    if accept_language:
        headers["Accept-Language"] = accept_language
    r = client.post("/api/auth/session", headers=headers)
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['token']}"}


@pytest.fixture(autouse=True)
def fake_neon_keys(monkeypatch):
    monkeypatch.setattr(auth, "get_signing_key", lambda token: NEON_KEY.public_key())


@pytest.fixture()
def client(fake_neon_keys):
    from app import stats_routes

    Base.metadata.drop_all(bind=engine)
    auth.clear_token_cache()
    stats_routes.clear_stats_cache()
    with TestClient(app) as c:  # runs startup -> create tables
        c.headers.update(login(c))
        yield c


class FakeAI:
    """Replaces the network calls. Tests can set `transcript_error` / `gemini_error` or inspect `requests`."""

    def __init__(self):
        self.transcript_error = None
        self.gemini_error = None
        self.gemini_raw = None  # override the raw JSON returned by "Gemini"
        self.video_title = "Fake video title"
        self.requests = []
        self.project_requests = []
        self.transcript_calls = 0
        self.pdfs = []  # PDF files attached to Gemini requests (scanned documents)
        self.system_instructions = []
        # Player: timestamped captions, video description, oEmbed and Gemini chapters
        self.segments = None  # e.g. [{"start_seconds": 0, "duration_seconds": 5, "text": "..."}]
        self.length_seconds = None
        self.thumbnail_url = None
        self.description = ""
        self.metadata_error = None
        self.metadata_calls = 0
        self.oembed = None  # dict returned by fetch_oembed (None = YouTube not reachable)
        self.oembed_calls = []
        self.chapter_requests = []
        self.chapters_raw = None
        self.translate_requests = []
        self.transcript_language = "en"

    def fetch_transcript(self, video_id):
        self.transcript_calls += 1
        if self.transcript_error:
            raise self.transcript_error
        return Transcript(text=f"Transcript of {video_id}", language=self.transcript_language,
                          video_title=self.video_title,
                          segments=self.segments, length_seconds=self.length_seconds,
                          thumbnail_url=self.thumbnail_url)

    def fetch_video_metadata(self, video_id):
        self.metadata_calls += 1
        if self.metadata_error:
            raise self.metadata_error
        return VideoMetadata(description=self.description)

    def fetch_oembed(self, video_id, client=None):
        self.oembed_calls.append(video_id)
        return self.oembed

    def call_gemini(self, request, system_instruction=None, schema=None, pdf=None):
        self.requests.append(request)
        self.system_instructions.append(system_instruction)
        if pdf is not None:
            self.pdfs.append(pdf)
        if self.gemini_error:
            raise self.gemini_error
        if self.gemini_raw is not None:
            return self.gemini_raw
        if schema is chapters.RESPONSE_SCHEMA:
            self.chapter_requests.append(request)
            return self.chapters_raw or json.dumps({"chapters": []})
        if schema is chapters.TRANSLATE_SCHEMA:
            self.translate_requests.append(request)
            titles = json.loads(request.split("<titles>\n")[1].split("\n</titles>")[0])
            return json.dumps({"titles": [f"FR {t}" for t in titles]})
        if schema is gemini.PROJECT_SCHEMA:
            self.project_requests.append(request)
            return json.dumps({"summary": f"Combined summary #{len(self.project_requests)}"})
        ids = re.findall(r"- prompt_id (\d+) \((.*?)\):", request)
        return json.dumps({"sections": [{"prompt_id": int(i), "content": f"**{t}** answer"} for i, t in ids]})


@pytest.fixture(autouse=True)
def fake_ai(monkeypatch):
    fake = FakeAI()
    monkeypatch.setattr(analysis, "fetch_transcript", fake.fetch_transcript)
    monkeypatch.setattr(gemini, "call_gemini", fake.call_gemini)
    monkeypatch.setattr(gemini, "_sleep", lambda _seconds: None)
    monkeypatch.setattr(chapters, "fetch_video_metadata", fake.fetch_video_metadata)
    monkeypatch.setattr(video_meta, "fetch_oembed", fake.fetch_oembed)
    return fake
