"""Canonical Time Reclaimed stats computed once on the server so Web, iOS, and Chrome match exactly."""

from datetime import datetime, timezone
import threading
import time
from typing import Any, Dict, List, Optional, Set, Tuple

from fastapi import APIRouter, Depends
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.orm import Session

from .analysis import attach_web_analyses
from .auth import current_user as get_current_user
from .database import get_db
from .models import Link, Podcast, User

router = APIRouter(prefix="/api/stats", tags=["stats"])

STATS_CACHE_TTL_SECONDS = 60.0
_stats_cache_lock = threading.Lock()
_stats_cache: Dict[str, Tuple[float, Any]] = {}


def clear_stats_cache(user_id: Optional[str] = None) -> None:
    with _stats_cache_lock:
        if user_id is None:
            _stats_cache.clear()
        else:
            _stats_cache.pop(user_id, None)

READ_WPM = 220.0
PDF_CHARS_PER_MIN = 1200.0
PDF_MIN_PER_PAGE = 2
DEFAULT_VIDEO_SECONDS = 12 * 60
DEFAULT_WEB_SECONDS = 6 * 60
MILESTONE_HOURS = [1, 5, 10, 25, 50, 100]


class TimeReclaimedWindowStats(BaseModel):
    window: str  # "month" | "all"
    total_saved_seconds: int
    brief_count: int
    brief_original_seconds: int
    brief_read_seconds: int
    brief_saved_seconds: int
    podcast_count: int
    podcast_source_seconds: int
    podcast_audio_seconds: int
    podcast_saved_seconds: int
    next_milestone_hours: Optional[int]
    milestone_progress: float
    reached_milestone_hours: Optional[int]


class TimeReclaimedResponse(BaseModel):
    month: TimeReclaimedWindowStats
    all: TimeReclaimedWindowStats
    computed_at: datetime


def _count_words(sections: Optional[List[dict]]) -> int:
    if not sections:
        return 0
    total = 0
    for s in sections:
        content = s.get("content") if isinstance(s, dict) else None
        if isinstance(content, str):
            total += len(content.split())
    return total


def _estimate_read_seconds(sections: Optional[List[dict]]) -> int:
    words = _count_words(sections)
    if words <= 0:
        return 90
    return max(30, round((words / READ_WPM) * 60))


def _estimate_original_seconds(link: Link) -> int:
    if link.source_type == "youtube":
        if link.video_meta and link.video_meta.length_seconds and link.video_meta.length_seconds > 0:
            return int(link.video_meta.length_seconds)
        return DEFAULT_VIDEO_SECONDS
    if link.source_type == "pdf" and link.document is not None:
        if link.document.text_chars and link.document.text_chars > 0:
            mins = max(3, min(180, round(link.document.text_chars / PDF_CHARS_PER_MIN)))
            return int(mins * 60)
        pages = max(1, link.document.page_count or 1)
        return int(min(180, pages * PDF_MIN_PER_PAGE) * 60)
    return DEFAULT_WEB_SECONDS


def _analysis_row(link: Link):
    """Returns (status, generated_at, sections) for the link's canonical analysis."""
    if link.kind == "pdf":
        doc = link.document
        if doc and doc.analysis_status == "done" and doc.analysis_sections:
            return "done", doc.analysis_generated_at or doc.created_at, doc.analysis_sections
        return "none", None, None
    if link.video_id:
        row = link.shared_analysis
        if row and row.status == "done" and row.sections:
            return "done", row.generated_at, row.sections
        return "none", None, None
    row = link.web_analysis_row
    if row and row.status == "done" and row.sections:
        return "done", row.generated_at, row.sections
    return "none", None, None


def _in_current_month(dt: Optional[datetime], now: datetime) -> bool:
    if dt is None:
        return False
    aware = dt if dt.tzinfo is not None else dt.replace(tzinfo=timezone.utc)
    aware = aware.astimezone(timezone.utc)
    return aware.year == now.year and aware.month == now.month


def _compute_window(links: List[Link], podcasts: List[Podcast], window: str, now: datetime) -> TimeReclaimedWindowStats:
    links_by_id: Dict[int, Link] = {l.id: l for l in links}
    podcast_source_ids: Set[int] = set()

    podcast_count = 0
    podcast_source_seconds = 0
    podcast_audio_seconds = 0

    for p in podcasts:
        if p.status != "done" or not p.audio_duration or p.audio_duration <= 0:
            continue
        if window == "month" and not _in_current_month(p.completed_at or p.created_at, now):
            continue
        source_sum = 0
        for s in (p.sources or []):
            if not isinstance(s, dict):
                continue
            link_id = s.get("link_id")
            if isinstance(link_id, int) and link_id in links_by_id:
                source_sum += _estimate_original_seconds(links_by_id[link_id])
                podcast_source_ids.add(link_id)
            else:
                stype = s.get("type")
                source_sum += 12 * 60 if stype == "pdf" else DEFAULT_WEB_SECONDS if stype == "web" else DEFAULT_VIDEO_SECONDS
        if source_sum <= 0:
            continue
        podcast_count += 1
        podcast_source_seconds += source_sum
        podcast_audio_seconds += round(p.audio_duration)

    brief_count = 0
    brief_original_seconds = 0
    brief_read_seconds = 0
    non_podcast_brief_saved = 0

    for link in links:
        status, generated_at, sections = _analysis_row(link)
        if status != "done":
            continue
        if window == "month" and not _in_current_month(generated_at or link.updated_at or link.created_at, now):
            continue
        orig = _estimate_original_seconds(link)
        read = _estimate_read_seconds(sections)
        saved = max(0, orig - read)
        brief_count += 1
        brief_original_seconds += orig
        brief_read_seconds += read
        if link.id not in podcast_source_ids:
            non_podcast_brief_saved += saved

    brief_saved_seconds = max(0, brief_original_seconds - brief_read_seconds)
    podcast_saved_seconds = max(0, podcast_source_seconds - podcast_audio_seconds)
    total_saved_seconds = non_podcast_brief_saved + podcast_saved_seconds

    saved_hours = total_saved_seconds / 3600.0
    reached: Optional[int] = None
    next_ms: Optional[int] = None
    for m in MILESTONE_HOURS:
        if saved_hours >= m:
            reached = m
        else:
            next_ms = m
            break
    base = float(reached or 0)
    progress = 1.0 if next_ms is None else max(0.0, min(1.0, (saved_hours - base) / (next_ms - base)))

    return TimeReclaimedWindowStats(
        window=window,
        total_saved_seconds=total_saved_seconds,
        brief_count=brief_count,
        brief_original_seconds=brief_original_seconds,
        brief_read_seconds=brief_read_seconds,
        brief_saved_seconds=brief_saved_seconds,
        podcast_count=podcast_count,
        podcast_source_seconds=podcast_source_seconds,
        podcast_audio_seconds=podcast_audio_seconds,
        podcast_saved_seconds=podcast_saved_seconds,
        next_milestone_hours=next_ms,
        milestone_progress=round(progress, 4),
        reached_milestone_hours=reached,
    )


@router.get("/time-reclaimed", response_model=TimeReclaimedResponse)
def get_time_reclaimed(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Exact, deduplicated Time Reclaimed stats for the signed-in user (both this month and all time)."""
    mono = time.monotonic()
    with _stats_cache_lock:
        cached = _stats_cache.get(user.id)
    if cached is not None and mono < cached[0]:
        return cached[1]
    links = list(db.scalars(select(Link).where(Link.user_id == user.id)))
    attach_web_analyses(db, links)
    podcasts = list(db.scalars(select(Podcast).where(Podcast.user_id == user.id)))
    now = datetime.now(timezone.utc)
    result = TimeReclaimedResponse(
        month=_compute_window(links, podcasts, "month", now),
        all=_compute_window(links, podcasts, "all", now),
        computed_at=now,
    )
    with _stats_cache_lock:
        if len(_stats_cache) >= 512:
            _stats_cache.clear()
        _stats_cache[user.id] = (mono + STATS_CACHE_TTL_SECONDS, result)
    return result
