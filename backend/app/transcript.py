"""Get the transcript of a YouTube video from TranscriptAPI.com.

Docs: https://transcriptapi.com/docs/api/
"""
from dataclasses import dataclass
from typing import Optional

import httpx

from .config import get_transcript_api_key
from .errors import AnalysisError

TRANSCRIPT_URL = "https://transcriptapi.com/api/v2/youtube/transcript"
TIMEOUT_SECONDS = 30

# TranscriptAPI returns a machine-readable "code" with every 404.
NOT_FOUND_MESSAGES = {
    "no_captions": "This video has no captions/transcript, so it cannot be analysed.",
    "video_unavailable": "This video is private, members-only or no longer available.",
    "age_restricted": "This video is age-restricted: YouTube gives no transcript for it.",
    "live_not_started": "This live stream has not aired yet. Try Re-analyze after it has aired.",
}


@dataclass
class Transcript:
    text: str
    language: Optional[str] = None
    video_title: Optional[str] = None


def _detail(response: httpx.Response):
    try:
        body = response.json()
    except ValueError:
        return None, None
    if not isinstance(body, dict):
        return None, None
    return body.get("detail"), body.get("code")


def _error_message(response: httpx.Response) -> str:
    status = response.status_code
    detail, code = _detail(response)
    if status == 401:
        return "TranscriptAPI rejected the API key. Check TRANSCRIPT_API_KEY in Render → Environment."
    if status == 402:
        message = detail.get("message") if isinstance(detail, dict) else None
        return f"TranscriptAPI: no credits left. {message or 'Check your plan on transcriptapi.com/billing.'}"
    if status == 404:
        return NOT_FOUND_MESSAGES.get(code) or f"No transcript available for this video ({detail or 'not found'})."
    if status == 429:
        wait = response.headers.get("Retry-After")
        return f"TranscriptAPI rate limit reached. Try again in {wait or 'a few'} seconds."
    if status in (408, 503):
        return f"TranscriptAPI is temporarily unavailable (HTTP {status}). Try Re-analyze in a few seconds."
    if status == 422:
        return "TranscriptAPI did not accept this video URL."
    return f"TranscriptAPI error (HTTP {status}){': ' + str(detail) if detail else ''}."


def fetch_transcript(video_id: str, client: Optional[httpx.Client] = None) -> Transcript:
    """Download the plain-text transcript. Raises AnalysisError with a readable message on any problem."""
    api_key = get_transcript_api_key()
    if not api_key:
        raise AnalysisError("TRANSCRIPT_API_KEY is not set on the server (Render → Environment).")

    params = {"video_url": video_id, "format": "text", "include_timestamp": "false", "send_metadata": "true"}
    headers = {"Authorization": f"Bearer {api_key}"}
    http = client or httpx.Client(timeout=TIMEOUT_SECONDS)
    try:
        response = http.get(TRANSCRIPT_URL, params=params, headers=headers)
    except httpx.TimeoutException:
        raise AnalysisError(f"TranscriptAPI did not answer within {TIMEOUT_SECONDS} s. Try Re-analyze.") from None
    except httpx.HTTPError as exc:
        raise AnalysisError(f"Could not reach TranscriptAPI ({type(exc).__name__}).") from None
    finally:
        if client is None:
            http.close()

    if response.status_code != 200:
        raise AnalysisError(_error_message(response))

    try:
        body = response.json()
    except ValueError:
        raise AnalysisError("TranscriptAPI returned an invalid response.") from None
    transcript = body.get("transcript")
    if isinstance(transcript, list):  # JSON format: list of segments
        transcript = " ".join(str(seg.get("text", "")) for seg in transcript if isinstance(seg, dict))
    text = (transcript or "").strip() if isinstance(transcript, str) else ""
    if not text:
        raise AnalysisError(NOT_FOUND_MESSAGES["no_captions"])
    metadata = body.get("metadata") or {}
    return Transcript(text=text, language=body.get("language"), video_title=metadata.get("title"))
