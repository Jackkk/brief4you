"""Optional YouTube Data API v3 connector for reliable channel discovery & polling.

Uses only low-cost endpoints (1 quota unit each):
- `channels.list` (once per channel, cached in memory) to resolve handle/id -> `uploads` playlist ID.
- `playlistItems.list` to fetch the latest videos (up to 50 per call).
- `videos.list` (batched, 1 unit for up to 50 IDs) to filter out upcoming/active live streams.

Never calls `search.list` (100 units). Falls back gracefully to RSS XML (`feeds/videos.xml`)
whenever `YOUTUBE_DATA_API_KEY` is unset, quota is exceeded, or the API fails.
"""
import logging
import re
import threading
import time
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Dict, List, Optional, Tuple
from urllib.parse import parse_qs, urlparse

import httpx

from .config import get_youtube_data_api_key

logger = logging.getLogger("uvicorn.error")

API_BASE = "https://www.googleapis.com/youtube/v3"
TIMEOUT_SECONDS = 12.0
QUOTA_COOLDOWN_SECONDS = 15 * 60
CHANNEL_ID_RE = re.compile(r"^UC[\w-]{22}$")
HANDLE_RE = re.compile(r"^@?([A-Za-z0-9._-]{3,30})$")

_lock = threading.Lock()
_channel_cache: Dict[str, "ChannelInfo"] = {}  # keyed by normalized identifier or UC... id
_quota_blocked_until: float = 0.0


@dataclass(frozen=True)
class ChannelInfo:
    channel_id: str
    title: str
    uploads_playlist_id: str
    site_url: str
    feed_url: str


def is_configured() -> bool:
    return bool(get_youtube_data_api_key())


def reset_caches() -> None:
    """Clear in-memory caches (used by tests)."""
    global _quota_blocked_until
    with _lock:
        _channel_cache.clear()
        _quota_blocked_until = 0.0


def _in_quota_cooldown() -> bool:
    with _lock:
        return time.monotonic() < _quota_blocked_until


def _trip_quota_cooldown() -> None:
    global _quota_blocked_until
    with _lock:
        _quota_blocked_until = time.monotonic() + QUOTA_COOLDOWN_SECONDS
    logger.warning("YouTube Data API quota exceeded; falling back to RSS for %d minutes.", QUOTA_COOLDOWN_SECONDS // 60)


def _is_quota_error(response: httpx.Response) -> bool:
    if response.status_code not in (403, 429):
        return False
    try:
        body = response.json()
        errors = body.get("error", {}).get("errors", [])
        reasons = {str(e.get("reason", "")) for e in errors if isinstance(e, dict)}
        return bool(reasons & {"quotaExceeded", "dailyLimitExceeded", "rateLimitExceeded"})
    except ValueError:
        return False


def _api_get(
    endpoint: str,
    params: dict,
    client: Optional[httpx.Client] = None,
) -> Optional[dict]:
    api_key = get_youtube_data_api_key()
    if not api_key or _in_quota_cooldown():
        return None
    full_params = {**params, "key": api_key}
    url = f"{API_BASE}/{endpoint}"
    http = client or httpx.Client(timeout=TIMEOUT_SECONDS)
    try:
        resp = http.get(url, params=full_params)
    except httpx.HTTPError as exc:
        logger.warning("YouTube Data API %s request failed: %s", endpoint, type(exc).__name__)
        return None
    finally:
        if client is None:
            http.close()

    if resp.status_code != 200:
        if _is_quota_error(resp):
            _trip_quota_cooldown()
        else:
            logger.warning("YouTube Data API %s returned HTTP %s", endpoint, resp.status_code)
        return None
    try:
        data = resp.json()
        return data if isinstance(data, dict) else None
    except ValueError:
        return None


def _parse_iso_datetime(raw: Optional[str]) -> Optional[datetime]:
    if not raw or not isinstance(raw, str):
        return None
    try:
        dt = datetime.fromisoformat(raw.replace("Z", "+00:00"))
        return dt.astimezone(timezone.utc) if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
    except ValueError:
        return None


def _compute_week_counts(entries, now: Optional[datetime] = None) -> Dict[str, int]:
    ref = (now or datetime.now(timezone.utc)).astimezone(timezone.utc).date()
    days = {(ref - timedelta(days=offset)).isoformat(): 0 for offset in range(7)}
    for e in entries:
        if e.published_at is not None:
            key = e.published_at.astimezone(timezone.utc).date().isoformat()
            if key in days:
                days[key] += 1
    return days


def extract_lookup_param(url_or_handle: str) -> Optional[Tuple[str, str]]:
    """Return ('id' | 'forHandle' | 'forUsername', value) for a YouTube channel URL or @handle."""
    raw = (url_or_handle or "").strip()
    if not raw:
        return None
    if raw.startswith("@"):
        m = HANDLE_RE.match(raw)
        return ("forHandle", f"@{m.group(1)}") if m else None
    if CHANNEL_ID_RE.fullmatch(raw):
        return ("id", raw)

    candidate = raw if raw.startswith(("http://", "https://")) else f"https://{raw}"
    try:
        parsed = urlparse(candidate)
    except ValueError:
        return None
    host = (parsed.hostname or "").lower()
    if host not in {"youtube.com", "www.youtube.com", "m.youtube.com"}:
        return None

    path = parsed.path or ""
    if path.startswith("/feeds/videos.xml"):
        cid = (parse_qs(parsed.query).get("channel_id") or [None])[0]
        if cid and CHANNEL_ID_RE.fullmatch(cid):
            return ("id", cid)
        return None

    parts = [p for p in path.split("/") if p]
    if not parts:
        return None
    if parts[0].startswith("@"):
        m = HANDLE_RE.match(parts[0])
        return ("forHandle", f"@{m.group(1)}") if m else None
    if len(parts) >= 2 and parts[0] == "channel" and CHANNEL_ID_RE.fullmatch(parts[1]):
        return ("id", parts[1])
    if len(parts) >= 2 and parts[0] == "user":
        return ("forUsername", parts[1])
    if len(parts) >= 2 and parts[0] == "c":
        return ("forHandle", f"@{parts[1]}")
    return None


def resolve_channel(url_or_handle: str, client: Optional[httpx.Client] = None) -> Optional[ChannelInfo]:
    """Resolve a YouTube channel URL or @handle to ChannelInfo (1 quota unit, cached in memory)."""
    if not is_configured() or _in_quota_cooldown():
        return None
    lookup = extract_lookup_param(url_or_handle)
    if lookup is None:
        return None
    param_key, param_val = lookup
    cache_key = f"{param_key}:{param_val.lower()}"
    with _lock:
        cached = _channel_cache.get(cache_key)
    if cached is not None:
        return cached

    body = _api_get(
        "channels",
        {"part": "snippet,contentDetails", param_key: param_val, "maxResults": 1},
        client=client,
    )
    items = (body or {}).get("items") or []
    if not items or not isinstance(items[0], dict):
        return None
    item = items[0]
    cid = str(item.get("id") or "")
    if not CHANNEL_ID_RE.fullmatch(cid):
        return None
    snippet = item.get("snippet") if isinstance(item.get("snippet"), dict) else {}
    content_details = item.get("contentDetails") if isinstance(item.get("contentDetails"), dict) else {}
    related = content_details.get("relatedPlaylists") if isinstance(content_details.get("relatedPlaylists"), dict) else {}
    uploads = str(related.get("uploads") or ("UU" + cid[2:]))
    title = str(snippet.get("title") or cid).strip()[:250]
    info = ChannelInfo(
        channel_id=cid,
        title=title,
        uploads_playlist_id=uploads,
        site_url=f"https://www.youtube.com/channel/{cid}",
        feed_url=f"https://www.youtube.com/feeds/videos.xml?channel_id={cid}",
    )
    with _lock:
        _channel_cache[cache_key] = info
        _channel_cache[f"id:{cid.lower()}"] = info
    return info


def _filter_non_upcoming_ids(video_ids: List[str], client: Optional[httpx.Client] = None) -> set:
    """Return the subset of `video_ids` that are NOT upcoming/un-aired live streams (1 quota unit).

    If the optional `videos.list` enrichment call fails, return all video_ids so polling still works.
    """
    if not video_ids:
        return set()
    body = _api_get(
        "videos",
        {"part": "snippet,liveStreamingDetails", "id": ",".join(video_ids[:50])},
        client=client,
    )
    if not body:
        return set(video_ids)
    items = body.get("items") or []
    allowed = set()
    for item in items:
        if not isinstance(item, dict):
            continue
        vid = str(item.get("id") or "")
        if not vid:
            continue
        snippet = item.get("snippet") if isinstance(item.get("snippet"), dict) else {}
        broadcast = str(snippet.get("liveBroadcastContent") or "none").lower()
        if broadcast == "upcoming":
            continue
        allowed.add(vid)
    return allowed if allowed or not items else set()


def fetch_channel_feed(
    url_or_handle: str,
    max_results: int = 25,
    fallback_title: Optional[str] = None,
    client: Optional[httpx.Client] = None,
):
    """Fetch a YouTube channel's latest videos as a `feed_discovery.ParsedFeed`, or None to trigger RSS fallback."""
    from .feed_discovery import ParsedEntry, ParsedFeed  # avoid circular import

    if not is_configured() or _in_quota_cooldown():
        return None
    lookup = extract_lookup_param(url_or_handle)
    if lookup is None:
        return None

    param_key, param_val = lookup
    # Fast path for polling: if we already have a UC... channel_id, check cache or derive UU... uploads playlist.
    channel_title = (fallback_title or "").strip()[:250]
    if param_key == "id":
        with _lock:
            cached = _channel_cache.get(f"id:{param_val.lower()}")
        if cached is not None:
            info = cached
        elif fallback_title:
            # Skip extra channels.list call on routine polls (saves 1 quota unit per poll)
            info = ChannelInfo(
                channel_id=param_val,
                title=channel_title,
                uploads_playlist_id="UU" + param_val[2:],
                site_url=f"https://www.youtube.com/channel/{param_val}",
                feed_url=f"https://www.youtube.com/feeds/videos.xml?channel_id={param_val}",
            )
        else:
            info = resolve_channel(param_val, client=client)
    else:
        info = resolve_channel(url_or_handle, client=client)

    if info is None:
        return None

    body = _api_get(
        "playlistItems",
        {
            "part": "snippet,contentDetails",
            "playlistId": info.uploads_playlist_id,
            "maxResults": max(1, min(50, int(max_results))),
        },
        client=client,
    )
    if not body:
        return None

    raw_items = body.get("items") or []
    candidates = []
    video_ids: List[str] = []
    for item in raw_items:
        if not isinstance(item, dict):
            continue
        snippet = item.get("snippet") if isinstance(item.get("snippet"), dict) else {}
        cdetails = item.get("contentDetails") if isinstance(item.get("contentDetails"), dict) else {}
        rid = snippet.get("resourceId") if isinstance(snippet.get("resourceId"), dict) else {}
        vid = str(cdetails.get("videoId") or rid.get("videoId") or "").strip()
        if not vid:
            continue
        title = str(snippet.get("title") or "").strip()
        if title in ("Private video", "Deleted video"):
            continue
        desc = str(snippet.get("description") or "").strip()
        pub_raw = cdetails.get("videoPublishedAt") or snippet.get("publishedAt")
        pub_dt = _parse_iso_datetime(pub_raw)
        candidates.append((vid, title or f"https://www.youtube.com/watch?v={vid}", desc, pub_dt))
        video_ids.append(vid)

    allowed_ids = _filter_non_upcoming_ids(video_ids, client=client) if video_ids else set()

    entries: List[ParsedEntry] = []
    for vid, title, desc, pub_dt in candidates:
        if vid not in allowed_ids:
            continue
        excerpt = re.sub(r"\s+", " ", desc)[:260].strip()
        entries.append(
            ParsedEntry(
                guid=f"yt:video:{vid}",
                url=f"https://www.youtube.com/watch?v={vid}",
                title=title[:500],
                published_at=pub_dt,
                video_id=vid,
                content_text=desc,
                summary_excerpt=excerpt,
            )
        )

    return ParsedFeed(
        feed_url=info.feed_url,
        site_url=info.site_url,
        title=info.title or channel_title or "YouTube Channel",
        kind="youtube",
        entries=entries,
        week_counts=_compute_week_counts(entries),
    )
