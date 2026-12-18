"""Public facts about YouTube videos (thumbnail, length, embeddable), shared by all users.

Sources, cheapest first:
- the TranscriptAPI transcript response (its metadata comes free with the transcript we already pay for);
- YouTube's public oEmbed endpoint (free, no key): fills the thumbnail of videos saved before this existed.
Thumbnails are stored as provider URLs (never images) and only https URLs on YouTube's image hosts are kept.
"""
import logging
import re
import threading
from datetime import timedelta
from typing import Iterable, List, Optional
from urllib.parse import urlparse

import httpx
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .database import SessionLocal
from .models import Link, VideoMeta, utcnow

logger = logging.getLogger("uvicorn.error")

OEMBED_URL = "https://www.youtube.com/oembed"
OEMBED_TIMEOUT_SECONDS = 8
OEMBED_RETRY_AFTER = timedelta(days=7)  # an unknown thumbnail is looked up again after this
MAX_FILL_PER_REQUEST = 12
THUMBNAIL_HOSTS = re.compile(r"^(i\d?\.ytimg\.com|img\.youtube\.com)$")

_in_flight = set()
_lock = threading.Lock()


def clean_thumbnail_url(url) -> Optional[str]:
    """The URL if it is an https image on YouTube's thumbnail hosts, else None."""
    if not isinstance(url, str) or len(url) > 500:
        return None
    try:
        parsed = urlparse(url.strip())
    except ValueError:
        return None
    if parsed.scheme != "https" or not THUMBNAIL_HOSTS.match((parsed.hostname or "").lower()) or parsed.username:
        return None
    return url.strip()


def get_or_create(db: Session, video_id: str) -> VideoMeta:
    meta = db.scalar(select(VideoMeta).where(VideoMeta.video_id == video_id))
    if meta is None:
        meta = VideoMeta(video_id=video_id)
        db.add(meta)
        try:
            db.flush()
        except IntegrityError:  # created at the same moment by another request
            db.rollback()
            meta = db.scalar(select(VideoMeta).where(VideoMeta.video_id == video_id))
    return meta


def record(db: Session, video_id: str, thumbnail_url=None, author_name=None, length_seconds=None,
           embeddable=None, oembed_checked: bool = False) -> None:
    """Save what we learned (only fills or refreshes known values; never erases them). Commits."""
    meta = get_or_create(db, video_id)
    thumbnail = clean_thumbnail_url(thumbnail_url)
    if thumbnail:
        meta.thumbnail_url = thumbnail
    if isinstance(author_name, str) and author_name.strip():
        meta.author_name = author_name.strip()[:200]
    if isinstance(length_seconds, int) and length_seconds > 0:
        meta.length_seconds = length_seconds
    if embeddable is not None:
        meta.embeddable = embeddable
    if oembed_checked:
        meta.oembed_checked_at = utcnow()
    meta.updated_at = utcnow()
    try:
        db.commit()
    except IntegrityError:
        db.rollback()


def fetch_oembed(video_id: str, client: Optional[httpx.Client] = None) -> Optional[dict]:
    """YouTube's public oEmbed answer for this video: {"thumbnail_url", "author_name", "embeddable"}.

    200 -> embeddable; 401/403 -> YouTube refuses to embed it (embedding disabled or private video);
    404 -> unknown video. Returns None when YouTube could not be asked (network problem): try again later.
    """
    params = {"url": f"https://www.youtube.com/watch?v={video_id}", "format": "json"}
    http = client or httpx.Client(timeout=OEMBED_TIMEOUT_SECONDS, follow_redirects=False)
    try:
        response = http.get(OEMBED_URL, params=params)
    except httpx.HTTPError:
        return None
    finally:
        if client is None:
            http.close()
    if response.status_code in (401, 403):
        return {"thumbnail_url": None, "author_name": None, "embeddable": False}
    if response.status_code == 404:
        return {"thumbnail_url": None, "author_name": None, "embeddable": None}
    if response.status_code != 200:
        return None
    try:
        body = response.json()
    except ValueError:
        return None
    if not isinstance(body, dict):
        return None
    return {"thumbnail_url": body.get("thumbnail_url"), "author_name": body.get("author_name"), "embeddable": True}


def needs_oembed(meta: Optional[VideoMeta]) -> bool:
    if meta is None:
        return True
    if meta.thumbnail_url and meta.embeddable is not None:
        return False
    checked = meta.oembed_checked_at
    if checked is not None and checked.tzinfo is None:
        checked = checked.replace(tzinfo=utcnow().tzinfo)
    return checked is None or utcnow() - checked > OEMBED_RETRY_AFTER


def missing_video_ids(links: Iterable[Link]) -> List[str]:
    """Videos of these links whose thumbnail / embeddable status should be looked up (free oEmbed)."""
    ids = []
    for link in links:
        if link.video_id and link.video_id not in ids and needs_oembed(link.video_meta):
            ids.append(link.video_id)
    return ids[:MAX_FILL_PER_REQUEST]


def fill_from_oembed(video_ids: List[str]) -> None:
    """Background task: look up thumbnails with the free oEmbed endpoint. Never raises."""
    with _lock:
        todo = [v for v in video_ids if v not in _in_flight]
        _in_flight.update(todo)
    try:
        with SessionLocal() as db:
            for video_id in todo:
                try:
                    if not needs_oembed(db.scalar(select(VideoMeta).where(VideoMeta.video_id == video_id))):
                        continue
                    info = fetch_oembed(video_id)
                    if info is None:
                        continue
                    record(db, video_id, thumbnail_url=info["thumbnail_url"], author_name=info["author_name"],
                           embeddable=info["embeddable"], oembed_checked=True)
                except Exception:  # one bad video must not stop the others
                    db.rollback()
                    logger.exception("Could not look up the thumbnail of video %s", video_id)
    finally:
        with _lock:
            _in_flight.difference_update(todo)
