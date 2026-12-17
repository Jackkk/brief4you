"""Text-to-speech: Google Gemini TTS or Fish Audio. Each returns raw 16-bit mono PCM for one chunk.

Each chunk is ONE request, never retried automatically (a retry could be billed twice).
"""
import base64
from dataclasses import dataclass
from typing import Dict, List, Optional

import httpx
from google import genai
from google.genai import types

from .audio import SAMPLE_RATE, pcm_rate, strip_wav_header
from .config import get_fish_api_key, get_fish_voices, get_gemini_api_key, get_gemini_tts_voices
from .podcast_messages import JobError
from .podcast_script import google_job_error

TTS_TIMEOUT_SECONDS = 300
FISH_URL = "https://api.fish.audio/v1/tts"
GEMINI_LANGUAGES = {"en": "en-US", "fr": "fr-FR"}


@dataclass
class SpeechResult:
    pcm: bytes
    rate: int
    input_tokens: Optional[int] = None  # Gemini only (reported by Google)
    output_tokens: Optional[int] = None


def chunk_text_bytes(segments: List[dict], style: str) -> int:
    """UTF-8 bytes Fish Audio bills for this chunk (the exact text we send)."""
    return len(fish_text(segments, style).encode("utf-8"))


# ---------- Google Gemini TTS ----------

def call_gemini_tts(model: str, segments: List[dict], style: str, language: str, names: Dict[str, str]) -> SpeechResult:
    """One Gemini TTS request (Interactions API). Kept separate so tests can replace it."""
    voices = get_gemini_tts_voices()
    client = genai.Client(
        api_key=get_gemini_api_key(),
        http_options=types.HttpOptions(api_version="v1beta", timeout=TTS_TIMEOUT_SECONDS * 1000,
                                       retry_options=types.HttpRetryOptions(attempts=1)),
    )
    lang = GEMINI_LANGUAGES.get(language, language)
    if style == "two_hosts":
        content = [{"type": "text", "text": s["text"],
                    "annotations": [{"type": "speech_metadata", "speaker": names[s["speaker"]]}]}
                   for s in segments]
        speech = [{"speaker": names["A"], "voice": voices["A"], "language": lang},
                  {"speaker": names["B"], "voice": voices["B"], "language": lang}]
    else:
        content = [{"type": "text", "text": " ".join(s["text"] for s in segments)}]
        speech = [{"voice": voices["narrator"], "language": lang}]
    response = client.interactions.create(
        model=model,
        store=False,
        input=[{"type": "user_input", "content": content}],
        response_format={"type": "audio", "mime_type": "audio/l16"},
        generation_config={"speech_config": speech},
    )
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


def gemini_speech(model: str, segments: List[dict], style: str, language: str, names: Dict[str, str]) -> SpeechResult:
    try:
        return call_gemini_tts(model, segments, style, language, names)
    except JobError:
        raise
    except Exception as exc:  # noqa: BLE001 - classified, never logged with content
        raise google_job_error(exc, "provider_rejected") from None


# ---------- Fish Audio ----------

def fish_text(segments: List[dict], style: str) -> str:
    if style == "two_hosts":
        return "\n".join(f"<|speaker:{0 if s['speaker'] == 'A' else 1}|>{s['text']}" for s in segments)
    return " ".join(s["text"] for s in segments)


def call_fish_tts(model: str, segments: List[dict], style: str, language: str) -> SpeechResult:
    """One Fish Audio request. Kept separate so tests can replace it."""
    voices = get_fish_voices()
    body = {"text": fish_text(segments, style), "format": "pcm", "sample_rate": SAMPLE_RATE,
            "normalize": True, "latency": "normal", "language": language}
    if style == "two_hosts":
        body["reference_id"] = [voices["A"], voices["B"]]
    elif voices["narrator"]:
        body["reference_id"] = voices["narrator"]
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


def fish_speech(model: str, segments: List[dict], style: str, language: str) -> SpeechResult:
    try:
        return call_fish_tts(model, segments, style, language)
    except JobError:
        raise
    except Exception:  # noqa: BLE001
        raise JobError("provider_timeout", uncertain=True) from None
