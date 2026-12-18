"""Get the transcript of a YouTube video from TranscriptAPI.com.

Docs: https://transcriptapi.com/docs/api/
"""
from dataclasses import dataclass
from typing import List, Optional

import httpx

from .config import get_transcript_api_key
from .errors import AnalysisError

TRANSCRIPT_URL = "https://transcriptapi.com/api/v2/youtube/transcript"
METADATA_URL = "https://transcriptapi.com/api/v2/youtube/video/metadata"
TIMEOUT_SECONDS = 30

# TranscriptAPI returns a machine-readable "code" with every 404.
NOT_FOUND_MESSAGES = {
    "no_captions": "This video has no captions/transcript, so it cannot be analysed.",
    "video_unavailable": "This video is private, members-only or no longer available.",
    "age_restricted": "This video is age-restricted: YouTube gives no transcript for it.",
    "live_not_started": "This live stream has not aired yet. Try Re-analyze after it has aired.",
}


# 404 codes that mean "this video can't have a transcript" (not worth retrying).
UNAVAILABLE_CODES = {"no_captions": "no_captions", "video_unavailable": "video_unavailable",
                     "age_restricted": "video_unavailable", "live_not_started": "video_unavailable"}


@dataclass
class Transcript:
    text: str
    language: Optional[str] = None
    video_title: Optional[str] = None
    # Timestamped captions: [{"start_seconds": 12.4, "duration_seconds": 3.1, "text": "..."}].
    # None for transcripts saved before timestamps were requested.
    segments: Optional[List[dict]] = None
    length_seconds: Optional[int] = None
    thumbnail_url: Optional[str] = None
    author_name: Optional[str] = None


def _detail(response: httpx.Response):
    try:
        body = response.json()
    except ValueError:
        return None, None
    if not isinstance(body, dict):
        return None, None
    return body.get("detail"), body.get("code")


def _error_code(response: httpx.Response) -> str:
    status = response.status_code
    if status in (401, 402, 403):
        return "provider_rejected"
    if status == 404:
        return UNAVAILABLE_CODES.get(_detail(response)[1], "video_unavailable")
    if status == 429:
        return "provider_rate_limited"
    if status == 408:
        return "provider_timeout"
    if status == 422:
        return "video_unavailable"
    return "provider_unavailable"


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


def _number(value) -> Optional[float]:
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return number if number >= 0 and number == number and number != float("inf") else None


def parse_segments(items) -> List[dict]:
    """Keep only well-formed caption segments, in time order. Times are never invented."""
    segments = []
    for item in items if isinstance(items, list) else []:
        if not isinstance(item, dict):
            continue
        text = " ".join(str(item.get("text") or "").split())
        start = _number(item.get("start"))
        if not text or start is None:
            continue
        segments.append({"start_seconds": round(start, 2), "duration_seconds": round(_number(item.get("duration")) or 0, 2),
                         "text": text})
    segments.sort(key=lambda seg: seg["start_seconds"])
    return segments


def _get(path_url: str, params: dict, client: Optional[httpx.Client]) -> dict:
    """GET a TranscriptAPI endpoint. Raises AnalysisError (with a code) on any problem."""
    api_key = get_transcript_api_key()
    if not api_key:
        raise AnalysisError("TRANSCRIPT_API_KEY is not set on the server (Render → Environment).",
                            code="provider_not_configured")
    headers = {"Authorization": f"Bearer {api_key}"}
    http = client or httpx.Client(timeout=TIMEOUT_SECONDS)
    try:
        response = http.get(path_url, params=params, headers=headers)
    except httpx.TimeoutException:
        raise AnalysisError(f"TranscriptAPI did not answer within {TIMEOUT_SECONDS} s. Try Re-analyze.",
                            code="provider_timeout") from None
    except httpx.HTTPError as exc:
        raise AnalysisError(f"Could not reach TranscriptAPI ({type(exc).__name__}).",
                            code="provider_unavailable") from None
    finally:
        if client is None:
            http.close()

    if response.status_code != 200:
        raise AnalysisError(_error_message(response), code=_error_code(response))
    try:
        body = response.json()
    except ValueError:
        body = None
    if not isinstance(body, dict):
        raise AnalysisError("TranscriptAPI returned an invalid response.", code="provider_unavailable")
    return body


def fetch_transcript(video_id: str, client: Optional[httpx.Client] = None) -> Transcript:
    """Download the timestamped transcript (1 credit). Raises AnalysisError with a readable message."""
    params = {"video_url": video_id, "format": "json", "include_timestamp": "true", "send_metadata": "true"}
    body = _get(TRANSCRIPT_URL, params, client)
    raw = body.get("transcript")
    segments = None
    if isinstance(raw, list):  # JSON format: list of segments
        segments = parse_segments(raw)
        text = " ".join(seg["text"] for seg in segments)
        if not segments:  # segments without usable times: keep the text, never invent times
            text = " ".join(" ".join(str(seg.get("text") or "").split()) for seg in raw if isinstance(seg, dict))
            segments = None
    else:
        text = raw if isinstance(raw, str) else ""
    text = text.strip()
    if not text:
        raise AnalysisError(NOT_FOUND_MESSAGES["no_captions"], code="no_captions")
    metadata = body.get("metadata") if isinstance(body.get("metadata"), dict) else {}
    length = _number(body.get("length_seconds"))
    return Transcript(
        text=text, language=body.get("language"), video_title=metadata.get("title"), segments=segments,
        length_seconds=int(length) if length else None,
        thumbnail_url=metadata.get("thumbnail_url") if isinstance(metadata.get("thumbnail_url"), str) else None,
        author_name=metadata.get("author_name") if isinstance(metadata.get("author_name"), str) else None,
    )


@dataclass
class VideoMetadata:
    description: str
    title: Optional[str] = None
    channel_name: Optional[str] = None


def fetch_video_metadata(video_id: str, client: Optional[httpx.Client] = None) -> VideoMetadata:
    """The video description (where creators write their chapters). 1 credit. Raises AnalysisError."""
    body = _get(METADATA_URL, {"video_url": video_id}, client)
    description = body.get("description")
    channel = body.get("channel") if isinstance(body.get("channel"), dict) else {}
    return VideoMetadata(
        description=description if isinstance(description, str) else "",
        title=body.get("title") if isinstance(body.get("title"), str) else None,
        channel_name=channel.get("name") if isinstance(channel.get("name"), str) else None,
    )
