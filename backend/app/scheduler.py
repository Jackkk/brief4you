"""In-application background scheduler for RSS feed polling and timezone-aware Podcast Schedules."""
import logging
import os
import threading
from datetime import timedelta
from typing import Optional
from zoneinfo import ZoneInfo

from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from . import feed_service
from .database import SessionLocal
from .models import PodcastSchedule, RssFeed, User, utcnow

logger = logging.getLogger("uvicorn.error")

TICK_SECONDS = 60
FEED_POLL_INTERVAL = timedelta(minutes=30)
SLOT_GRACE_MINUTES = 90  # Catch up if the server restarted around the scheduled minute

_stop_event = threading.Event()
_thread: Optional[threading.Thread] = None


def tick_once(db: Session) -> dict:
    """Run one scheduler pass: poll due RSS feeds and fire any due timezone-local podcast schedules."""
    now = utcnow()
    cutoff = now - FEED_POLL_INTERVAL

    due_feeds = db.scalars(
        select(RssFeed)
        .where(
            RssFeed.enabled.is_(True),
            or_(RssFeed.last_checked_at.is_(None), RssFeed.last_checked_at <= cutoff),
        )
        .limit(25)
    ).all()
    polled = 0
    for feed in due_feeds:
        feed_service.poll_feed(db, feed)
        polled += 1

    schedules = db.scalars(select(PodcastSchedule).where(PodcastSchedule.enabled.is_(True))).all()
    triggered = 0
    for sched in schedules:
        tz = ZoneInfo(feed_service.valid_timezone(sched.timezone))
        local_now = now.astimezone(tz)
        now_minutes = local_now.hour * 60 + local_now.minute
        date_str = local_now.strftime("%Y-%m-%d")

        for slot in (sched.times or []):
            try:
                hh, mm = (int(x) for x in slot.split(":", 1))
            except ValueError:
                continue
            slot_minutes = hh * 60 + mm
            diff = now_minutes - slot_minutes
            slot_key = f"{date_str}T{slot}"
            if 0 <= diff <= SLOT_GRACE_MINUTES and sched.last_slot_ran != slot_key:
                # Claim the slot before running so it cannot double-fire
                sched.last_slot_ran = slot_key
                db.commit()
                user = db.get(User, sched.user_id)
                if user is not None:
                    feed_service.execute_schedule_run(
                        db, user, sched, local_weekday=local_now.weekday(), poll_first=True
                    )
                    triggered += 1
                break

    return {"polled_feeds": polled, "triggered_schedules": triggered}


def _loop() -> None:
    while not _stop_event.wait(TICK_SECONDS):
        try:
            with SessionLocal() as db:
                tick_once(db)
        except Exception:
            logger.exception("RSS/Podcast scheduler tick failed")


def start() -> None:
    global _thread
    if os.environ.get("PYTEST_CURRENT_TEST") or os.environ.get("DISABLE_SCHEDULER") == "1":
        return
    if _thread is not None and _thread.is_alive():
        return
    _stop_event.clear()
    _thread = threading.Thread(target=_loop, name="brief4you-rss-scheduler", daemon=True)
    _thread.start()


def shutdown() -> None:
    _stop_event.set()
