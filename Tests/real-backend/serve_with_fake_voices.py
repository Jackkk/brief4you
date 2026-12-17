"""Starts the real links-app backend with fake AI providers, for the podcast part of the real-backend check.

Everything is the real backend (routes, job worker, budget, local storage, MP3 assembly) except the three
calls that would reach Google or Fish Audio: they are replaced by local fakes, so nothing is ever billed.
As a second safety net, any outgoing connection that isn't to this computer is refused.

    python serve_with_fake_voices.py <port>      (run from the folder that contains backend/)

Fakes: the script writer returns a short two-voice script; the voices return a tone. The first Fish Audio
request fails with no answer (an "unknown outcome"), so the retry that may bill again can be checked.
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

from app import podcast_routes, podcast_script, tts  # noqa: E402

RATE = 24000
_fish_failures_left = 1
_lock = threading.Lock()


def _tone(seconds: float, freq: float) -> bytes:
    samples = int(RATE * seconds)
    return b"".join(int(6000 * math.sin(2 * math.pi * freq * i / RATE)).to_bytes(2, "little", signed=True)
                    for i in range(samples))


def fake_script(model, request, max_output_tokens):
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


def fake_fish(model, segments, style, language):
    global _fish_failures_left
    time.sleep(1)
    with _lock:
        if _fish_failures_left > 0:
            _fish_failures_left -= 1
            raise TimeoutError("fake: no answer")
    return tts.SpeechResult(pcm=_tone(2.0, 330), rate=RATE)


podcast_script.call_script_model = fake_script
tts.call_gemini_tts = fake_gemini
tts.call_fish_tts = fake_fish
# No real key exists in this run; the fakes stand in for both providers.
podcast_routes.provider_missing = lambda provider: False

if __name__ == "__main__":
    import uvicorn

    uvicorn.run("app.main:app", host="127.0.0.1", port=int(sys.argv[1]), log_level="info")
