"""Recognise YouTube video URLs and extract the 11-character video id."""
import re
from typing import Optional
from urllib.parse import parse_qs, urlparse

VIDEO_ID = re.compile(r"^[A-Za-z0-9_-]{11}$")
YOUTUBE_HOSTS = {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"}
# youtube.com/<prefix>/<id>  e.g. /shorts/abc, /live/abc, /embed/abc
PATH_PREFIXES = ("shorts", "live", "embed", "v")


def youtube_video_id(url: str) -> Optional[str]:
    """Return the video id if `url` is a YouTube video link, else None."""
    try:
        parsed = urlparse(url.strip())
    except ValueError:
        return None
    host = (parsed.hostname or "").lower()
    parts = [p for p in parsed.path.split("/") if p]
    candidate = None
    if host == "youtu.be" and parts:
        candidate = parts[0]
    elif host in YOUTUBE_HOSTS:
        if parsed.path.rstrip("/") == "/watch":
            candidate = (parse_qs(parsed.query).get("v") or [None])[0]
        elif len(parts) >= 2 and parts[0] in PATH_PREFIXES:
            candidate = parts[1]
    return candidate if candidate and VIDEO_ID.match(candidate) else None


def is_youtube_url(url: str) -> bool:
    return youtube_video_id(url) is not None
