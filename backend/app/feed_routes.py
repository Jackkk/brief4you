"""API routes for RSS feeds, 'From my RSS' posts, Podcast Schedules, and User Inbox Messages."""
import re
from typing import Dict, List, Literal, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from . import events, feed_discovery, feed_service, podcast_routes
from .auth import current_user
from .database import get_db
from .errors import AnalysisError
from .models import ProjectRssFeed, RssFeed, RssPost, User, UserMessage, utcnow
from .schemas import iso8601

router = APIRouter(prefix="/api", tags=["rss"], dependencies=[Depends(current_user)])

TIME_RE = re.compile(r"^([01]\d|2[0-3]):([0-5]\d)$")


class DiscoverIn(BaseModel):
    url: str = Field(min_length=3, max_length=2048)


class FeedCreateIn(BaseModel):
    url: str = Field(min_length=3, max_length=2048)
    title: Optional[str] = Field(default=None, max_length=250)
    project_ids: Optional[List[int]] = None
    priority_weight: int = Field(default=2, ge=1, le=3)


class FeedUpdateIn(BaseModel):
    title: Optional[str] = Field(default=None, max_length=250)
    enabled: Optional[bool] = None
    priority_weight: Optional[int] = Field(default=None, ge=1, le=3)
    project_ids: Optional[List[int]] = None


class ScheduleUpdateIn(BaseModel):
    name: Optional[str] = Field(default=None, max_length=120)
    enabled: Optional[bool] = None
    timezone: Optional[str] = Field(default=None, max_length=64)
    times: Optional[List[str]] = None
    grouping_mode: Optional[Literal["global", "per_project"]] = None
    day_mode: Optional[Literal["same_every_day", "per_day"]] = None
    active_days: Optional[List[int]] = None
    project_ids: Optional[List[int]] = None
    feed_ids: Optional[List[int]] = None
    day_projects: Optional[Dict[str, List[int]]] = None
    provider: Optional[Literal["google", "fish"]] = None
    style: Optional[Literal["narrator", "two_hosts"]] = None
    duration_minutes: Optional[Literal[5, 10, 15, 20]] = None
    language: Optional[podcast_routes.PodcastLanguage] = None
    priority_prompt: Optional[str] = Field(default=None, max_length=2000)
    min_post_words: Optional[int] = Field(default=None, ge=10, le=2000)
    max_posts_per_episode: Optional[int] = Field(default=None, ge=1, le=20)

    @field_validator("times")
    @classmethod
    def validate_times(cls, val: Optional[List[str]]) -> Optional[List[str]]:
        if val is None:
            return None
        cleaned = []
        for item in val[:4]:
            s = item.strip()
            if not TIME_RE.match(s):
                raise ValueError("Times must be in HH:MM 24-hour format (e.g. 07:30)")
            if s not in cleaned:
                cleaned.append(s)
        return cleaned or ["07:30"]


def _owned_feed(db: Session, user: User, feed_id: int) -> RssFeed:
    feed = db.get(RssFeed, feed_id)
    if feed is None or feed.user_id != user.id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="RSS feed not found")
    return feed


def _owned_post(db: Session, user: User, post_id: int) -> RssPost:
    post = db.get(RssPost, post_id)
    if post is None or post.user_id != user.id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="RSS post not found")
    return post


# ---------- Feed Discovery & CRUD ----------

@router.post("/rss/discover")
def discover_rss(body: DiscoverIn):
    """Discover RSS / Atom / YouTube channel feeds from any website, YouTube channel, or XML URL."""
    try:
        found = feed_discovery.discover_feeds(body.url)
    except AnalysisError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from None
    return [
        {
            "feed_url": f.feed_url,
            "site_url": f.site_url,
            "title": f.title,
            "kind": f.kind,
            "recent_items": len(f.entries),
            "week_total": sum(f.week_counts.values()),
        }
        for f in found
    ]


@router.get("/rss/feeds")
def list_feeds(
    project_id: Optional[int] = Query(default=None),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    query = select(RssFeed).where(RssFeed.user_id == user.id)
    if project_id is not None:
        query = query.join(ProjectRssFeed, ProjectRssFeed.feed_id == RssFeed.id).where(
            ProjectRssFeed.project_id == project_id
        )
    feeds = db.scalars(query.order_by(RssFeed.created_at.desc(), RssFeed.id.desc())).all()
    return [feed_service.feed_out(db, f) for f in feeds]


@router.post("/rss/feeds", status_code=status.HTTP_201_CREATED)
def create_feed(
    body: FeedCreateIn,
    response: Response,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    try:
        feed, created = feed_service.subscribe_feed(
            db,
            user,
            url=body.url,
            title=body.title,
            project_ids=body.project_ids,
            priority_weight=body.priority_weight,
        )
    except AnalysisError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from None
    if not created:
        response.status_code = status.HTTP_200_OK
    events.notify(user.id, "rss")
    return feed_service.feed_out(db, feed)


@router.patch("/rss/feeds/{feed_id}")
def update_feed(
    feed_id: int,
    body: FeedUpdateIn,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    feed = _owned_feed(db, user, feed_id)
    if body.title is not None and body.title.strip():
        feed.title = body.title.strip()[:250]
    if body.enabled is not None:
        feed.enabled = body.enabled
    if body.priority_weight is not None:
        feed.priority_weight = body.priority_weight
    if body.project_ids is not None:
        feed_service.set_feed_projects(db, feed, user, body.project_ids)
    feed.updated_at = utcnow()
    db.commit()
    db.refresh(feed)
    events.notify(user.id, "rss")
    return feed_service.feed_out(db, feed)


@router.delete("/rss/feeds/{feed_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_feed(feed_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    feed = _owned_feed(db, user, feed_id)
    db.delete(feed)
    db.commit()
    events.notify(user.id, "rss")
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/rss/feeds/poll")
def poll_all_feeds(user: User = Depends(current_user), db: Session = Depends(get_db)):
    feeds = db.scalars(select(RssFeed).where(RssFeed.user_id == user.id, RssFeed.enabled.is_(True))).all()
    new_posts = sum(feed_service.poll_feed(db, f, owner=user) for f in feeds)
    events.notify(user.id, "rss")
    return {"checked_feeds": len(feeds), "new_posts": new_posts}


@router.post("/rss/feeds/{feed_id}/poll")
def poll_one_feed(feed_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    feed = _owned_feed(db, user, feed_id)
    new_posts = feed_service.poll_feed(db, feed, owner=user)
    db.refresh(feed)
    events.notify(user.id, "rss")
    return {"new_posts": new_posts, "feed": feed_service.feed_out(db, feed)}


# ---------- "From my RSS" & Feed Posts ----------

@router.get("/rss/posts")
def list_posts(
    feed_id: Optional[int] = Query(default=None),
    project_id: Optional[int] = Query(default=None),
    limit: int = Query(default=100, ge=1, le=300),
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    feeds = db.scalars(select(RssFeed).where(RssFeed.user_id == user.id)).all()
    feed_map = {f.id: f for f in feeds}
    query = select(RssPost).where(RssPost.user_id == user.id)
    if feed_id is not None:
        query = query.where(RssPost.feed_id == feed_id)
    if project_id is not None:
        matching_fids = [f.id for f in feeds if any(pf.project_id == project_id for pf in f.project_feeds)]
        if not matching_fids:
            return []
        query = query.where(RssPost.feed_id.in_(matching_fids))
    posts = db.scalars(query.order_by(RssPost.published_at.desc(), RssPost.id.desc()).limit(limit)).all()
    return [feed_service.post_header_out(p, feed_map) for p in posts]


@router.get("/rss/posts/{post_id}")
def get_post(post_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    post = _owned_post(db, user, post_id)
    feed = db.get(RssFeed, post.feed_id)
    return feed_service.post_detail_out(post, feed)


@router.post("/rss/posts/{post_id}/summarize")
def summarize_post(post_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    post = _owned_post(db, user, post_id)
    feed = db.get(RssFeed, post.feed_id)
    try:
        feed_service.summarize_rss_post(db, post, user)
    except AnalysisError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from None
    db.refresh(post)
    events.notify(user.id, "rss")
    return feed_service.post_detail_out(post, feed)


def _apply_schedule_update(db: Session, user: User, sched, body: ScheduleUpdateIn) -> None:
    if body.name is not None:
        sched.name = body.name.strip()[:120]
    if body.enabled is not None:
        sched.enabled = body.enabled
    if body.timezone is not None:
        sched.timezone = feed_service.valid_timezone(body.timezone)
    if body.times is not None:
        sched.times = body.times
    if body.grouping_mode is not None:
        sched.grouping_mode = body.grouping_mode
    if body.day_mode is not None:
        sched.day_mode = body.day_mode
    if body.active_days is not None:
        sched.active_days = sorted({int(d) for d in body.active_days if 0 <= int(d) <= 6})
    if body.project_ids is not None:
        sched.project_ids = feed_service._owned_project_ids(db, user, body.project_ids)
    if body.feed_ids is not None:
        sched.feed_ids = feed_service._owned_feed_ids(db, user, body.feed_ids)
    if body.day_projects is not None:
        cleaned_dp: Dict[str, List[int]] = {}
        for k, pids in body.day_projects.items():
            if k in {"0", "1", "2", "3", "4", "5", "6"}:
                cleaned_dp[k] = feed_service._owned_project_ids(db, user, pids)
        sched.day_projects = cleaned_dp
    if body.provider is not None:
        sched.provider = body.provider
    if body.style is not None:
        sched.style = body.style
    if body.duration_minutes is not None:
        sched.duration_minutes = body.duration_minutes
    if body.language is not None:
        sched.language = body.language
    if body.priority_prompt is not None:
        sched.priority_prompt = body.priority_prompt.strip()
    if body.min_post_words is not None:
        sched.min_post_words = body.min_post_words
    if body.max_posts_per_episode is not None:
        sched.max_posts_per_episode = body.max_posts_per_episode
    sched.updated_at = utcnow()


def _owned_schedule(db: Session, user: User, schedule_id: int):
    sched = feed_service.get_schedule_by_id(db, user, schedule_id)
    if sched is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Podcast schedule not found")
    return sched


# ---------- Podcast Schedules (multi-schedule CRUD) ----------

@router.get("/podcast-schedules")
def list_podcast_schedules(user: User = Depends(current_user), db: Session = Depends(get_db)):
    rows = feed_service.list_schedules(db, user)
    return [feed_service.schedule_out(db, user, s) for s in rows]


@router.post("/podcast-schedules", status_code=status.HTTP_201_CREATED)
def create_podcast_schedule(
    body: ScheduleUpdateIn,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    sched = feed_service.create_schedule(db, user, name=body.name or "")
    _apply_schedule_update(db, user, sched, body)
    db.commit()
    db.refresh(sched)
    events.notify(user.id, "podcasts")
    return feed_service.schedule_out(db, user, sched)


@router.put("/podcast-schedules/{schedule_id}")
def update_podcast_schedule_by_id(
    schedule_id: int,
    body: ScheduleUpdateIn,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    sched = _owned_schedule(db, user, schedule_id)
    _apply_schedule_update(db, user, sched, body)
    db.commit()
    db.refresh(sched)
    events.notify(user.id, "podcasts")
    return feed_service.schedule_out(db, user, sched)


@router.delete("/podcast-schedules/{schedule_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_podcast_schedule_by_id(
    schedule_id: int,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    sched = _owned_schedule(db, user, schedule_id)
    db.delete(sched)
    db.commit()
    events.notify(user.id, "podcasts")
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/podcast-schedules/{schedule_id}/run-now")
def run_podcast_schedule_by_id(
    schedule_id: int,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    sched = _owned_schedule(db, user, schedule_id)
    res = feed_service.execute_schedule_run(db, user, sched, poll_first=True)
    events.notify(user.id, "podcasts", "messages", "rss")
    return res


# ---------- Legacy singular Podcast Schedule endpoints (compat) ----------

@router.get("/podcast-schedule")
def get_podcast_schedule(user: User = Depends(current_user), db: Session = Depends(get_db)):
    sched = feed_service.get_schedule(db, user)
    return feed_service.schedule_out(db, user, sched)


@router.put("/podcast-schedule")
def update_podcast_schedule(
    body: ScheduleUpdateIn,
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    sched = feed_service.get_or_create_schedule(db, user)
    _apply_schedule_update(db, user, sched, body)
    db.commit()
    db.refresh(sched)
    events.notify(user.id, "podcasts")
    return feed_service.schedule_out(db, user, sched)


@router.delete("/podcast-schedule", status_code=status.HTTP_204_NO_CONTENT)
def delete_podcast_schedule(user: User = Depends(current_user), db: Session = Depends(get_db)):
    sched = feed_service.get_schedule(db, user)
    if sched is not None:
        db.delete(sched)
        db.commit()
        events.notify(user.id, "podcasts")
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/podcast-schedule/run-now")
def run_podcast_schedule_now(user: User = Depends(current_user), db: Session = Depends(get_db)):
    sched = feed_service.get_or_create_schedule(db, user)
    res = feed_service.execute_schedule_run(db, user, sched, poll_first=True)
    events.notify(user.id, "podcasts", "messages", "rss")
    return res


# ---------- User Inbox Messages ----------

def _msg_out(m: UserMessage) -> dict:
    return {
        "id": m.id,
        "kind": m.kind,
        "title": m.title,
        "body": m.body,
        "action_target": m.action_target,
        "meta": m.meta,
        "is_read": m.is_read,
        "created_at": iso8601(m.created_at),
    }


@router.get("/messages")
def list_messages(user: User = Depends(current_user), db: Session = Depends(get_db)):
    rows = db.scalars(
        select(UserMessage)
        .where(UserMessage.user_id == user.id)
        .order_by(UserMessage.created_at.desc(), UserMessage.id.desc())
        .limit(100)
    ).all()
    unread = db.scalar(
        select(func.count()).select_from(UserMessage).where(UserMessage.user_id == user.id, UserMessage.is_read.is_(False))
    ) or 0
    return {"unread_count": unread, "messages": [_msg_out(m) for m in rows]}


@router.post("/messages/{message_id}/read")
def mark_message_read(message_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    m = db.get(UserMessage, message_id)
    if m is None or m.user_id != user.id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Message not found")
    m.is_read = True
    db.commit()
    events.notify(user.id, "messages")
    return _msg_out(m)


@router.post("/messages/read-all")
def mark_all_messages_read(user: User = Depends(current_user), db: Session = Depends(get_db)):
    rows = db.scalars(
        select(UserMessage).where(UserMessage.user_id == user.id, UserMessage.is_read.is_(False))
    ).all()
    for r in rows:
        r.is_read = True
    db.commit()
    events.notify(user.id, "messages")
    return {"ok": True}


@router.delete("/messages/{message_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_message(message_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    m = db.get(UserMessage, message_id)
    if m is None or m.user_id != user.id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Message not found")
    db.delete(m)
    db.commit()
    events.notify(user.id, "messages")
    return Response(status_code=status.HTTP_204_NO_CONTENT)
