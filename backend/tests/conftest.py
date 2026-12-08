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

import json  # noqa: E402
import re  # noqa: E402

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app import analysis, gemini  # noqa: E402
from app.database import Base, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.transcript import Transcript  # noqa: E402

AUTH = {"X-API-Key": "test-key"}


@pytest.fixture()
def client():
    Base.metadata.drop_all(bind=engine)
    with TestClient(app) as c:  # runs startup -> create tables
        yield c


class FakeAI:
    """Replaces the network calls. Tests can set `transcript_error` / `gemini_error` or inspect `requests`."""

    def __init__(self):
        self.transcript_error = None
        self.gemini_error = None
        self.gemini_raw = None  # override the raw JSON returned by "Gemini"
        self.video_title = "Fake video title"
        self.requests = []
        self.transcript_calls = 0

    def fetch_transcript(self, video_id):
        self.transcript_calls += 1
        if self.transcript_error:
            raise self.transcript_error
        return Transcript(text=f"Transcript of {video_id}", language="en", video_title=self.video_title)

    def call_gemini(self, request):
        self.requests.append(request)
        if self.gemini_error:
            raise self.gemini_error
        if self.gemini_raw is not None:
            return self.gemini_raw
        ids = re.findall(r"- prompt_id (\d+) \((.*?)\):", request)
        return json.dumps({"sections": [{"prompt_id": int(i), "content": f"**{t}** answer"} for i, t in ids]})


@pytest.fixture(autouse=True)
def fake_ai(monkeypatch):
    fake = FakeAI()
    monkeypatch.setattr(analysis, "fetch_transcript", fake.fetch_transcript)
    monkeypatch.setattr(gemini, "call_gemini", fake.call_gemini)
    return fake
