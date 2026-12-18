"""Starts the real links-app backend with fake AI providers, for the podcast part of the real-backend check.

Everything is the real backend (routes, job worker, budget, local storage, MP3 assembly) except the three
calls that would reach Google or Fish Audio: they are replaced by local fakes, so nothing is ever billed.
As a second safety net, any outgoing connection that isn't to this computer is refused.

    python serve_with_fake_voices.py <port>      (run from the folder that contains backend/)

Fakes: the script writer returns a short two-voice script; the voices return a tone. The first Fish Audio
request fails with no answer (an "unknown outcome"), so the retry that may bill again can be checked.

Player and chapters: YouTube oEmbed, the video description (TranscriptAPI metadata), the timestamped transcript
used for chapters and Gemini's chapter answer are fakes too. zjkBMFhNj_g has creator chapters; wjZofJX0v4M can't
be embedded and its first description request fails (a retryable provider error); other videos get AI chapters.
Analyses and project summaries are unchanged (no Gemini key: their failure path stays as before).
"""
import ipaddress
import json
import math
import socket
import sys
import threading
import time

sys.path.insert(0, "backend")

_real_connect = socket.socket.connect


def _local_only(self, address):
    host = address[0] if isinstance(address, tuple) else address
    try:
        allowed = isinstance(host, str) and (host == "localhost" or ipaddress.ip_address(host).is_loopback)
    except ValueError:
        allowed = False
    if not allowed:
        raise ConnectionRefusedError(f"real-backend check: outgoing connection to {host} refused")
    return _real_connect(self, address)


socket.socket.connect = _local_only

from app import chapters, gemini, podcast_routes, podcast_script, tts, video_meta  # noqa: E402
from app.errors import AnalysisError  # noqa: E402
from app.transcript import Transcript, VideoMetadata  # noqa: E402

RATE = 24000
_fish_failures_left = 1
_lock = threading.Lock()


def _tone(seconds: float, freq: float) -> bytes:
    samples = int(RATE * seconds)
    return b"".join(int(6000 * math.sin(2 * math.pi * freq * i / RATE)).to_bytes(2, "little", signed=True)
                    for i in range(samples))


def fake_script(model, request, max_output_tokens, min_segments=0):
    time.sleep(1)
    lines = [("A", "Welcome. Today we compare what these videos say."),
             ("B", "Let's start with the main idea of the first one."),
             ("A", "The second video adds a practical example."),
             ("B", "Three takeaways to remember, and the list of videos we used.")]
    raw = json.dumps({"title": "Fake voices: what the videos agree on",
                      "segments": [{"speaker": s, "text": t} for s, t in lines]})
    return podcast_script.ScriptResult(raw=raw, input_tokens=3000, output_tokens=1200)


def fake_gemini(model, segments, style, language, names):
    time.sleep(1)
    return tts.SpeechResult(pcm=_tone(2.0, 440), rate=RATE, input_tokens=150, output_tokens=50)


def fake_fish(model, segments, style, language, voices=None):
    global _fish_failures_left
    time.sleep(1)
    with _lock:
        if _fish_failures_left > 0:
            _fish_failures_left -= 1
            raise TimeoutError("fake: no answer")
    return tts.SpeechResult(pcm=_tone(2.0, 330), rate=RATE)


_description_failures = {"wjZofJX0v4M": 1}


def fake_oembed(video_id, client=None):
    if video_id == "wjZofJX0v4M":
        return {"thumbnail_url": None, "author_name": None, "embeddable": False}
    return {"thumbnail_url": f"https://i.ytimg.com/vi/{video_id}/hqdefault.jpg", "author_name": "Fake channel",
            "embeddable": True}


def fake_metadata(video_id):
    with _lock:
        if _description_failures.get(video_id, 0) > 0:
            _description_failures[video_id] -= 1
            raise AnalysisError("TranscriptAPI is temporarily unavailable. Try again in a moment.",
                                code="provider_unavailable")
    if video_id == "zjkBMFhNj_g":
        return VideoMetadata(description="Chapters:\n0:00 Intro\n1:42 What is an LLM\n5:04 Training\n\nThanks!")
    return VideoMetadata(description="No chapters in this description.")


def fake_timestamped_transcript(db, video_id):
    segments = [{"start_seconds": 20.0 * i + 0.4, "duration_seconds": 19.0, "text": f"Caption {i} of {video_id}."}
                for i in range(45)]
    return Transcript(text=" ".join(s["text"] for s in segments), language="en", video_title=f"Fake {video_id}",
                      segments=segments, length_seconds=900)


_real_ask = gemini._ask


def fake_ask(request, **options):
    if options.get("schema") is not chapters.RESPONSE_SCHEMA:
        return _real_ask(request, **options)
    # 333 isn't a transcript time: the backend must drop it rather than keep an invented time.
    items = [(0, "Opening"), (180, "Second part"), (333, "Invented time"), (400, "Third part"), (700, "Wrap-up")]
    return json.dumps({"chapters": [{"start_seconds": t, "title": title} for t, title in items]})


video_meta.fetch_oembed = fake_oembed
chapters.fetch_video_metadata = fake_metadata
chapters.get_timestamped_transcript = fake_timestamped_transcript
gemini._ask = fake_ask
chapters.get_gemini_model = lambda: "fake-chapters-model"

podcast_script.call_script_model = fake_script
tts.call_gemini_tts = fake_gemini
tts.call_fish_tts = fake_fish
# No real key exists in this run; the fakes stand in for both providers.
podcast_routes.provider_missing = lambda provider: False

if __name__ == "__main__":
    import uvicorn

    uvicorn.run("app.main:app", host="127.0.0.1", port=int(sys.argv[1]), log_level="info")
