"""Text-to-speech: Google Gemini TTS or Fish Audio. Each returns raw 16-bit mono PCM for one chunk.

The voices/directions come from the podcast's settings snapshot (see podcast_voice).
Each chunk is ONE request, never retried automatically (a retry could be billed twice).
"""
import base64
from dataclasses import dataclass
from typing import List, Optional

import httpx
from google import genai
from google.genai import types

from .audio import SAMPLE_RATE, pcm_rate, strip_wav_header
from .config import get_fish_api_key, get_gemini_api_key
from .podcast_messages import JobError
from .podcast_script import google_job_error
from .podcast_voice import FISH_LOCALES, GOOGLE_LOCALES, clean_spoken, clean_style, role_map

TTS_TIMEOUT_SECONDS = 300
FISH_URL = "https://api.fish.audio/v1/tts"
GEMINI_LANGUAGES = GOOGLE_LOCALES


@dataclass
class SpeechResult:
    pcm: bytes
    rate: int
    input_tokens: Optional[int] = None  # Gemini only (reported by Google)
    output_tokens: Optional[int] = None


def chunk_text_bytes(segments: List[dict], style: str, voices: dict) -> int:
    """UTF-8 bytes Fish Audio bills for this chunk (the exact text we send, directions included)."""
    return len(fish_text(segments, style, voices).encode("utf-8"))


# ---------- Google Gemini TTS ----------

def _pace_hint(speed: Optional[float]) -> str:
    """Translate a numeric speed multiplier into a gentle delivery cue for Gemini TTS (no numeric API field)."""
    if speed is None or abs(speed - 1.0) < 0.05:
        return ""
    if speed <= 0.85:
        return "slow, deliberate pace"
    if speed < 1.0:
        return "slightly slower, relaxed pace"
    if speed >= 1.15:
        return "brisk, energetic pace"
    return "slightly brisk pace"


def gemini_request(segments: List[dict], style: str, language: str, voices: dict) -> dict:
    """The `input` and `generation_config` of one Gemini TTS request (shown to the admin as a preview)."""
    roles = role_map(voices)
    lang = GEMINI_LANGUAGES.get(language, language)
    pace = "" if voices.get("legacy") else _pace_hint(voices.get("speed"))

    def item(text: str, role: dict, with_speaker: bool) -> dict:
        meta = {"type": "speech_metadata"}
        if with_speaker:
            meta["speaker"] = role["name"]
        base_style = clean_style(role.get("style"))
        combined_style = ", ".join(part for part in (base_style, pace) if part)
        if combined_style:
            meta["style"] = combined_style
        out = {"type": "text", "text": text}
        if len(meta) > 1:
            out["annotations"] = [meta]
        return out

    if style == "two_hosts":
        content = [item(clean_spoken(s["text"]), roles[s["speaker"]], True) for s in segments]
        speech = {"speakers": [{"speaker": roles[r]["name"], "voice": roles[r]["voice_id"], "language": lang}
                               for r in ("A", "B")]}
    else:
        narrator = roles["narrator"]
        content = [item(" ".join(clean_spoken(s["text"]) for s in segments), narrator, False)]
        speech = [{"voice": narrator["voice_id"], "language": lang}]
    return {"input": [{"type": "user_input", "content": content}],
            "response_format": {"type": "audio", "mime_type": "audio/l16"},
            "generation_config": {"speech_config": speech}}


def call_gemini_tts(model: str, segments: List[dict], style: str, language: str, voices: dict) -> SpeechResult:
    """One Gemini TTS request (Interactions API). Kept separate so tests can replace it."""
    client = genai.Client(
        api_key=get_gemini_api_key(),
        http_options=types.HttpOptions(api_version="v1beta", timeout=TTS_TIMEOUT_SECONDS * 1000,
                                       retry_options=types.HttpRetryOptions(attempts=1)),
    )
    response = client.interactions.create(model=model, store=False,
                                          **gemini_request(segments, style, language, voices))
    audio = response.output_audio
    if audio is None or not audio.data:
        raise JobError("provider_unavailable", uncertain=True)  # answered without audio: may still be billed
    data = audio.data
    pcm = base64.b64decode(data) if isinstance(data, str) else bytes(data)
    usage = response.usage
    return SpeechResult(
        pcm=pcm, rate=pcm_rate(getattr(audio, "mime_type", "") or ""),
        input_tokens=getattr(usage, "total_input_tokens", None) if usage else None,
        output_tokens=getattr(usage, "total_output_tokens", None) if usage else None,
    )


def gemini_speech(model: str, segments: List[dict], style: str, language: str, voices: dict) -> SpeechResult:
    try:
        return call_gemini_tts(model, segments, style, language, voices)
    except JobError:
        raise
    except Exception as exc:  # noqa: BLE001 - classified, never logged with content
        raise google_job_error(exc, "provider_rejected") from None


# ---------- Fish Audio ----------

def fish_text(segments: List[dict], style: str, voices: dict) -> str:
    """The text sent to Fish: the admin's [direction] (not read aloud) before each paragraph or turn."""
    roles = role_map(voices)

    def turn(s: dict, role: dict) -> str:
        direction = f"[{clean_style(role.get('style'))}] " if clean_style(role.get("style")) else ""
        return direction + clean_spoken(s["text"])

    if style == "two_hosts":
        return "\n".join(f"<|speaker:{0 if s['speaker'] == 'A' else 1}|>{turn(s, roles[s['speaker']])}"
                         for s in segments)
    return " ".join(turn(s, roles["narrator"]) for s in segments)


def fish_body(segments: List[dict], style: str, language: str, voices: dict) -> dict:
    """The JSON body of one Fish Audio request (shown to the admin as a preview)."""
    roles = role_map(voices)
    body = {"text": fish_text(segments, style, voices), "format": "pcm", "sample_rate": SAMPLE_RATE,
            "normalize": True, "latency": "normal", "language": FISH_LOCALES.get(language, language)}
    if style == "two_hosts":
        body["reference_id"] = [roles["A"]["voice_id"], roles["B"]["voice_id"]]
    elif roles["narrator"]["voice_id"]:
        body["reference_id"] = roles["narrator"]["voice_id"]
    if voices.get("speed") and not voices.get("legacy"):
        body["prosody"] = {"speed": voices["speed"]}
    return body


def call_fish_tts(model: str, segments: List[dict], style: str, language: str, voices: dict) -> SpeechResult:
    """One Fish Audio request. Kept separate so tests can replace it."""
    body = fish_body(segments, style, language, voices)
    headers = {"Authorization": f"Bearer {get_fish_api_key()}", "model": model}
    try:
        response = httpx.post(FISH_URL, json=body, headers=headers,
                              timeout=httpx.Timeout(TTS_TIMEOUT_SECONDS, connect=15))
    except (httpx.ConnectError, httpx.ConnectTimeout):
        raise JobError("provider_unavailable") from None  # never sent
    except httpx.HTTPError:
        raise JobError("provider_timeout", uncertain=True) from None
    if response.status_code == 429:
        raise JobError("provider_rate_limited")
    if response.status_code in (401, 402, 403):
        raise JobError("provider_rejected")
    if response.status_code >= 500:
        raise JobError("provider_unavailable")
    if response.status_code >= 400:
        raise JobError("provider_rejected")
    pcm = strip_wav_header(response.content)
    if not pcm:
        raise JobError("provider_unavailable")
    return SpeechResult(pcm=pcm, rate=SAMPLE_RATE)


def fish_speech(model: str, segments: List[dict], style: str, language: str, voices: dict) -> SpeechResult:
    try:
        return call_fish_tts(model, segments, style, language, voices)
    except JobError:
        raise
    except Exception:  # noqa: BLE001
        raise JobError("provider_timeout", uncertain=True) from None
