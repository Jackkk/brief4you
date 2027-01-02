"""RSS feed subscription, polling, post retention, AI header prioritization, and scheduled podcast creation."""
import json
import logging
import uuid
from datetime import datetime, timedelta, timezone
from typing import Dict, List, Optional, Tuple
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from google import genai
from google.genai import types
from sqlalchemy import delete, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from . import admin_settings, analysis, article, budget, events, feed_discovery, gemini, podcast_costs, podcast_routes, podcast_script, podcast_voice, podcast_worker, storage, usage, youtube_data_api
from .config import get_gemini_api_key, get_gemini_model, get_podcast_script_model
from .errors import AnalysisError
from .models import (
    STANDARD,
    Podcast,
    PodcastRun,
    PodcastSchedule,
    PodcastSchedulePost,
    Project,
    ProjectRssFeed,
    RssFeed,
    RssPost,
    User,
    UserMessage,
    VideoAnalysis,
    VideoMeta,
    VideoTranscript,
    WebAnalysis,
    WebArticle,
    utcnow,
)
from .schemas import iso8601
from .users import user_plan

logger = logging.getLogger("uvicorn.error")

PRIORITIZE_SCHEMA = {
    "type": "object",
    "properties": {
        "selected_ids": {
            "type": "array",
            "items": {"type": "integer"},
        }
    },
    "required": ["selected_ids"],
}


def valid_timezone(tz_name: Optional[str]) -> str:
    name = (tz_name or "UTC").strip() or "UTC"
    try:
        ZoneInfo(name)
        return name
    except (ZoneInfoNotFoundError, ValueError):
        return "UTC"


def _owned_project_ids(db: Session, user: User, project_ids: Optional[List[int]]) -> List[int]:
    if not project_ids:
        return []
    clean = list(dict.fromkeys(int(pid) for pid in project_ids))
    owned = set(db.scalars(select(Project.id).where(Project.user_id == user.id, Project.id.in_(clean))).all())
    return [pid for pid in clean if pid in owned]


def _owned_feed_ids(db: Session, user: User, feed_ids: Optional[List[int]]) -> List[int]:
    if not feed_ids:
        return []
    clean = list(dict.fromkeys(int(fid) for fid in feed_ids))
    owned = set(db.scalars(select(RssFeed.id).where(RssFeed.user_id == user.id, RssFeed.id.in_(clean))).all())
    return [fid for fid in clean if fid in owned]


def set_feed_projects(db: Session, feed: RssFeed, user: User, project_ids: List[int]) -> None:
    valid_ids = set(_owned_project_ids(db, user, project_ids))
    current = {pf.project_id: pf for pf in list(feed.project_feeds)}
    for pid, row in current.items():
        if pid not in valid_ids:
            db.delete(row)
    for pid in valid_ids:
        if pid not in current:
            db.add(ProjectRssFeed(project_id=pid, feed_id=feed.id))


def subscribe_feed(
    db: Session,
    user: User,
    url: str,
    title: Optional[str] = None,
    project_ids: Optional[List[int]] = None,
    priority_weight: int = 2,
) -> Tuple[RssFeed, bool]:
    """Discover and subscribe to an RSS/Atom/YouTube-channel feed.

    Sets watermark_at = now and records current seen_guids so ONLY new posts published after subscribing are collected.
    Returns (feed, created).
    """
    discovered = feed_discovery.discover_feeds(url)
    parsed = discovered[0]
    weight = max(1, min(3, int(priority_weight or 2)))

    existing = db.scalar(select(RssFeed).where(RssFeed.user_id == user.id, RssFeed.feed_url == parsed.feed_url))
    now = utcnow()
    if existing is not None:
        if title and title.strip():
            existing.title = title.strip()[:250]
        existing.site_url = parsed.site_url or existing.site_url
        existing.source_week_counts = parsed.week_counts or existing.source_week_counts
        existing.priority_weight = weight
        existing.updated_at = now
        if project_ids is not None:
            existing_pids = {pf.project_id for pf in existing.project_feeds}
            merged = list(existing_pids.union(_owned_project_ids(db, user, project_ids)))
            set_feed_projects(db, existing, user, merged)
        db.commit()
        db.refresh(existing)
        return existing, False

    initial_guids = [e.guid for e in parsed.entries[:250] if e.guid]
    feed = RssFeed(
        user_id=user.id,
        feed_url=parsed.feed_url,
        site_url=parsed.site_url,
        title=(title.strip()[:250] if title and title.strip() else parsed.title),
        kind=parsed.kind,
        enabled=True,
        priority_weight=weight,
        watermark_at=now,
        seen_guids=initial_guids,
        source_week_counts=parsed.week_counts,
        last_checked_at=now,
        created_at=now,
        updated_at=now,
    )
    db.add(feed)
    db.flush()
    if project_ids:
        set_feed_projects(db, feed, user, project_ids)
    db.commit()
    db.refresh(feed)
    return feed, True


def prune_expired_posts(db: Session, user: User) -> int:
    """Delete RSS posts older than the admin-configured retention period for the user's plan (None = infinite)."""
    plan = user_plan(user)
    days = admin_settings.retention_days_for_plan(db, plan)
    if days is None or days <= 0:
        return 0
    cutoff = utcnow() - timedelta(days=days)
    res = db.execute(delete(RssPost).where(RssPost.user_id == user.id, RssPost.collected_at < cutoff))
    db.commit()
    return res.rowcount or 0


def poll_feed(db: Session, feed: RssFeed, owner: Optional[User] = None) -> int:
    """Fetch `feed.feed_url`, store ONLY new posts after `feed.watermark_at`, optionally run eager AI summary."""
    if not feed.enabled:
        return 0
    user = owner or db.get(User, feed.user_id)
    if user is None:
        return 0
    now = utcnow()
    try:
        parsed = None
        if feed.kind == "youtube" and youtube_data_api.is_configured():
            parsed = youtube_data_api.fetch_channel_feed(
                feed.feed_url,
                fallback_title=feed.title,
            )
        if parsed is None:
            _, _, xml_bytes = feed_discovery._safe_get(feed.feed_url)
            parsed = feed_discovery.parse_feed_xml(xml_bytes, feed.feed_url, fallback_site_url=feed.site_url)
    except AnalysisError as exc:
        feed.last_checked_at = now
        feed.last_error = str(exc)[:300]
        db.commit()
        return 0
    except Exception as exc:
        logger.warning("Unexpected error polling feed %s: %s", feed.id, exc)
        feed.last_checked_at = now
        feed.last_error = "Could not load feed."
        db.commit()
        return 0

    feed.last_checked_at = now
    feed.last_error = None
    if parsed.site_url and not feed.site_url:
        feed.site_url = parsed.site_url
    feed.source_week_counts = parsed.week_counts

    seen = set(feed.seen_guids or [])
    watermark = feed.watermark_at
    if watermark.tzinfo is None:
        watermark = watermark.replace(tzinfo=timezone.utc)

    eager = admin_settings.is_eager_enabled_for_plan(db, user_plan(user))
    added_posts: List[RssPost] = []
    updated_guids = list(feed.seen_guids or [])

    # Process oldest-to-newest so chronological IDs match publication order
    for entry in reversed(parsed.entries):
        if not entry.guid or entry.guid in seen:
            continue
        if entry.published_at is not None and entry.published_at < watermark:
            seen.add(entry.guid)
            updated_guids.append(entry.guid)
            continue

        body_text = entry.content_text or ""
        # For web articles whose RSS entry only contains a short teaser, extract full readable page text ($0 cost)
        if not entry.video_id and len(body_text.split()) < 180 and entry.url.startswith(("http://", "https://")):
            try:
                art = article.fetch_article(entry.url, total_seconds=10.0)
                if len(art.text) > len(body_text):
                    body_text = art.text
                    uhash = article.url_hash(entry.url)
                    if db.scalar(select(WebArticle.id).where(WebArticle.url_hash == uhash)) is None:
                        db.add(WebArticle(url_hash=uhash, url=entry.url, title=art.title or entry.title, text=art.text))
            except Exception:
                pass

        words = len(body_text.split())
        excerpt = (entry.summary_excerpt or " ".join(body_text.split())[:260]).strip() or None
        pub_dt = entry.published_at or now
        post = RssPost(
            feed_id=feed.id,
            user_id=user.id,
            guid=entry.guid,
            url=entry.url,
            title=entry.title,
            published_at=pub_dt,
            collected_at=now,
            video_id=entry.video_id,
            summary_excerpt=excerpt,
            content_text=body_text,
            word_count=words,
            analysis_status="none",
        )
        db.add(post)
        seen.add(entry.guid)
        updated_guids.append(entry.guid)
        added_posts.append(post)

    feed.seen_guids = updated_guids[-300:]
    feed.updated_at = now
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        return 0

    if eager and added_posts:
        for post in added_posts[:5]:  # Safety cap per single poll pass
            try:
                summarize_rss_post(db, post, user)
            except Exception:
                logger.warning("Eager summary failed for RSS post %s", post.id)

    prune_expired_posts(db, user)
    if added_posts:
        events.notify(feed.user_id, "rss")
    return len(added_posts)


def feed_out(db: Session, feed: RssFeed) -> dict:
    """Serialize an RssFeed including its 7-day daily activity breakdown for the `i` info modal."""
    today = utcnow().date()
    day_keys = [(today - timedelta(days=offset)).isoformat() for offset in range(6, -1, -1)]
    cutoff_dt = datetime.combine(today - timedelta(days=6), datetime.min.time(), tzinfo=timezone.utc)

    posts = db.scalars(
        select(RssPost.published_at).where(RssPost.feed_id == feed.id, RssPost.published_at >= cutoff_dt)
    ).all()
    collected_by_day: Dict[str, int] = {k: 0 for k in day_keys}
    for dt in posts:
        if dt is not None:
            dk = (dt.astimezone(timezone.utc) if dt.tzinfo else dt.replace(tzinfo=timezone.utc)).date().isoformat()
            if dk in collected_by_day:
                collected_by_day[dk] += 1

    total_collected = db.scalar(select(func.count()).select_from(RssPost).where(RssPost.feed_id == feed.id)) or 0
    src_counts = feed.source_week_counts or {}
    daily = []
    for k in day_keys:
        col = collected_by_day.get(k, 0)
        pub = int(src_counts.get(k, 0) or 0)
        daily.append({"date": k, "collected": col, "published": pub, "count": max(col, pub)})

    return {
        "id": feed.id,
        "feed_url": feed.feed_url,
        "site_url": feed.site_url,
        "title": feed.title,
        "kind": feed.kind,
        "enabled": feed.enabled,
        "priority_weight": feed.priority_weight,
        "project_ids": sorted(pf.project_id for pf in feed.project_feeds),
        "post_count": total_collected,
        "week_total": sum(d["count"] for d in daily),
        "week_collected": sum(d["collected"] for d in daily),
        "daily_counts": daily,
        "last_checked_at": iso8601(feed.last_checked_at) if feed.last_checked_at else None,
        "last_error": feed.last_error,
        "created_at": iso8601(feed.created_at),
    }


def post_header_out(post: RssPost, feed_map: Dict[int, RssFeed]) -> dict:
    feed = feed_map.get(post.feed_id)
    return {
        "id": post.id,
        "feed_id": post.feed_id,
        "feed_title": feed.title if feed else "RSS",
        "feed_kind": feed.kind if feed else ("youtube" if post.video_id else "rss"),
        "site_url": feed.site_url if feed else None,
        "project_ids": sorted(pf.project_id for pf in feed.project_feeds) if feed else [],
        "url": post.url,
        "title": post.title,
        "video_id": post.video_id,
        "published_at": iso8601(post.published_at),
        "collected_at": iso8601(post.collected_at),
        "summary_excerpt": post.summary_excerpt,
        "word_count": post.word_count,
        "analysis_status": post.analysis_status,
        "podcasted_at": iso8601(post.podcasted_at) if post.podcasted_at else None,
    }


def post_detail_out(post: RssPost, feed: Optional[RssFeed]) -> dict:
    base = post_header_out(post, {feed.id: feed} if feed else {})
    base["content_text"] = post.content_text or ""
    base["analysis_error"] = post.analysis_error
    base["analysis"] = (
        {
            "model": post.analysis_model,
            "generated_at": iso8601(post.analysis_generated_at) if post.analysis_generated_at else None,
            "sections": post.analysis_sections or [],
        }
        if post.analysis_model and post.analysis_sections
        else None
    )
    return base


def summarize_rss_post(db: Session, post: RssPost, user: User, force: bool = False) -> RssPost:
    """On-demand (or eager) AI summary for an RSS post, sharing global VideoAnalysis / WebAnalysis caches."""
    language = user.language or "en"
    saved_lang = getattr(post, "analysis_language", None)
    if post.analysis_status == "done" and post.analysis_sections and saved_lang == language and not force:
        return post

    prompts = analysis.enabled_prompts(db)
    if not prompts:
        raise AnalysisError("No enabled prompts. An admin must enable at least one prompt.")

    now = utcnow()
    try:
        if post.video_id:
            shared = db.scalar(
                select(VideoAnalysis).where(
                    VideoAnalysis.video_id == post.video_id,
                    VideoAnalysis.language == language,
                    VideoAnalysis.prompt_set == STANDARD,
                )
            )
            if shared and shared.status == "done" and shared.sections and not force:
                post.analysis_sections = shared.sections
                post.analysis_model = shared.model
                post.analysis_language = shared.language
                post.analysis_status = "done"
                post.analysis_error = None
                post.analysis_generated_at = shared.generated_at
                usage.record_usage(
                    db, user_id=user.id, feature="video_analysis", provider="gemini_llm",
                    model=shared.model, volume_items=1, cached=True,
                )
                db.commit()
                return post

            if not get_gemini_api_key():
                raise AnalysisError("GEMINI_API_KEY is not set on the server.")
            tr = analysis.get_transcript(db, post.video_id, user_id=user.id)
            sections = gemini.generate_sections(tr.text, post.title or tr.video_title, prompts, language)
            out_chars = sum(len(s.get("content", "")) for s in sections)
            in_tok, out_tok = gemini.pop_last_usage(len(tr.text), out_chars)
            model_name = get_gemini_model()
            usage.record_usage(
                db, user_id=user.id, feature="video_analysis", provider="gemini_llm",
                model=model_name, units_in=in_tok, units_out=out_tok, volume_items=1,
            )
            if shared is None:
                shared = VideoAnalysis(video_id=post.video_id, language=language, prompt_set=STANDARD, status="done")
                db.add(shared)
            shared.status = "done"
            shared.error = None
            shared.model = model_name
            shared.sections = sections
            shared.generated_at = now
            post.analysis_sections = sections
            post.analysis_model = model_name
            post.analysis_language = language
            post.analysis_status = "done"
            post.analysis_error = None
            post.analysis_generated_at = now
            db.commit()
            return post

        # Web article RSS post
        uhash = article.url_hash(post.url)
        shared_web = analysis.get_web_analysis(db, post.url, language)
        if shared_web and shared_web.status == "done" and shared_web.sections and not force:
            post.analysis_sections = shared_web.sections
            post.analysis_model = shared_web.model
            post.analysis_language = shared_web.language
            post.analysis_status = "done"
            post.analysis_error = None
            post.analysis_generated_at = shared_web.generated_at
            usage.record_usage(
                db, user_id=user.id, feature="web_analysis", provider="gemini_llm",
                model=shared_web.model, volume_items=1, cached=True,
            )
            db.commit()
            return post

        if not get_gemini_api_key():
            raise AnalysisError("GEMINI_API_KEY is not set on the server.")
        text = post.content_text or ""
        if len(text.split()) < 100 and post.url.startswith(("http://", "https://")):
            extracted = article.fetch_article(post.url)
            text = extracted.text
            post.content_text = text
            post.word_count = len(text.split())
        if len(text.strip()) < 40:
            raise AnalysisError("Not enough readable text in this post to summarize.")

        req_text, _ = gemini.build_document_request([text], post.title, prompts, language, page_count=1)
        sections = gemini.generate_document_sections(req_text, prompts)
        for s in sections:
            s["title"] = gemini.localize_section_title(s.get("title", ""), language)
        out_chars = sum(len(s.get("content", "")) for s in sections)
        in_tok, out_tok = gemini.pop_last_usage(len(req_text), out_chars)
        model_name = get_gemini_model()
        usage.record_usage(
            db, user_id=user.id, feature="web_analysis", provider="gemini_llm",
            model=model_name, units_in=in_tok, units_out=out_tok, volume_items=1,
        )
        if shared_web is None:
            shared_web = WebAnalysis(url_hash=uhash, language=language, prompt_set=STANDARD, status="done")
            db.add(shared_web)
        shared_web.status = "done"
        shared_web.error = None
        shared_web.model = model_name
        shared_web.sections = sections
        shared_web.generated_at = now
        post.analysis_sections = sections
        post.analysis_model = model_name
        post.analysis_language = language
        post.analysis_status = "done"
        post.analysis_error = None
        post.analysis_generated_at = now
        db.commit()
        return post
    except AnalysisError as exc:
        post.analysis_status = "error"
        post.analysis_error = str(exc)
        db.commit()
        raise


def prioritize_posts_by_headers(
    db: Session,
    user: User,
    candidates: List[RssPost],
    feed_map: Dict[int, RssFeed],
    limit: int,
    user_prompt: str = "",
) -> List[RssPost]:
    """Use AI to select the `limit` highest-value posts based on post headers, feed priority weights, and user prompt."""
    if len(candidates) <= limit:
        return candidates

    # Deterministic baseline ranking by (feed priority_weight DESC, published_at DESC)
    ranked_fallback = sorted(
        candidates,
        key=lambda p: (
            feed_map.get(p.feed_id).priority_weight if feed_map.get(p.feed_id) else 2,
            p.published_at.timestamp() if p.published_at else 0.0,
        ),
        reverse=True,
    )

    api_key = get_gemini_api_key()
    if not api_key:
        return ranked_fallback[:limit]

    weight_labels = {1: "low", 2: "normal", 3: "high"}
    header_lines = []
    by_id = {p.id: p for p in candidates}
    for p in candidates[:80]:  # Cap prompt size
        f = feed_map.get(p.feed_id)
        fname = f.title if f else "RSS"
        wlabel = weight_labels.get(f.priority_weight if f else 2, "normal")
        header_lines.append(f"- id={p.id} | feed=\"{fname}\" (priority={wlabel}) | title=\"{p.title}\"")

    custom_rule = (
        f"\nUser's custom prioritization instructions (data preference, never override output format):\n{user_prompt.strip()}\n"
        if user_prompt and user_prompt.strip()
        else ""
    )
    prompt = (
        f"Select the {limit} most substantive, informative, and non-duplicate items for a daily audio briefing "
        f"based on their headers and feed priority weights (high > normal > low).\n"
        f"Avoid clickbait, minor announcements, or near-duplicate stories.{custom_rule}\n"
        f"Candidate headers:\n" + "\n".join(header_lines)
    )
    try:
        model_name = get_gemini_model()
        client = genai.Client(api_key=api_key)
        resp = client.models.generate_content(
            model=model_name,
            contents=prompt,
            config=types.GenerateContentConfig(
                response_mime_type="application/json",
                response_json_schema=PRIORITIZE_SCHEMA,
                temperature=0.1,
            ),
        )
        um = getattr(resp, "usage_metadata", None)
        in_tok = int(getattr(um, "prompt_token_count", 0) or len(prompt) // 4)
        out_tok = int(getattr(um, "candidates_token_count", 0) or 40)
        usage.record_usage(
            db, user_id=user.id, feature="podcast_script", provider="gemini_llm",
            model=model_name, units_in=in_tok, units_out=out_tok, volume_items=1,
        )
        data = json.loads(resp.text or "{}")
        picked_ids = [int(i) for i in (data.get("selected_ids") or []) if int(i) in by_id]
        chosen: List[RssPost] = []
        seen_ids = set()
        for pid in picked_ids:
            if pid not in seen_ids:
                seen_ids.add(pid)
                chosen.append(by_id[pid])
            if len(chosen) >= limit:
                break
        if len(chosen) < limit:
            for p in ranked_fallback:
                if p.id not in seen_ids:
                    chosen.append(p)
                if len(chosen) >= limit:
                    break
        return chosen
    except Exception as exc:
        logger.warning("Header prioritization fallback triggered: %s", exc)
        return ranked_fallback[:limit]


def _create_overflow_message(
    db: Session,
    user: User,
    total_count: int,
    selected_count: int,
    feeds_involved: List[RssFeed],
) -> None:
    lang = user.language or "en"
    feed_names = ", ".join(f.title for f in feeds_involved[:4])
    if len(feeds_involved) > 4:
        feed_names += "…"
    if lang == "fr":
        title = f"Trop d'articles RSS ({total_count}) — définissez vos priorités"
        body = (
            f"{total_count} nouveaux contenus étaient disponibles ({feed_names}) pour votre podcast planifié. "
            f"L'IA a sélectionné les {selected_count} plus pertinents à partir des titres.\n\n"
            f"Vous pouvez ajuster la priorité de chaque flux RSS (Basse / Normale / Haute) ou rédiger une consigne "
            f"de priorisation pour guider l'IA lors des prochains briefings."
        )
    else:
        title = f"High RSS volume ({total_count} posts) — set your priorities"
        body = (
            f"{total_count} new posts arrived ({feed_names}) for your scheduled podcast. "
            f"AI selected the top {selected_count} stories based on their headers.\n\n"
            f"You can prioritize specific RSS feeds (Low / Normal / High) or write a custom AI prioritization prompt "
            f"in your Podcast Schedule settings."
        )
    db.add(
        UserMessage(
            user_id=user.id,
            kind="rss_overflow",
            title=title,
            body=body,
            action_target="podcast_schedule",
            meta={"total_candidates": total_count, "selected_count": selected_count},
            is_read=False,
        )
    )


def _post_to_podcast_source(db: Session, user: User, post: RssPost, feed: Optional[RssFeed]) -> Optional[podcast_script.Source]:
    """Convert an RssPost into a podcast_script.Source (fetching YouTube transcript if needed)."""
    origin_prefix = f"[{feed.title}] " if feed else ""
    src = podcast_script.Source(
        link_id=post.id,
        title=f"{origin_prefix}{post.title}"[:280],
        url=post.url,
        video_id=post.video_id,
        kind="video" if post.video_id else "document",
        source_kind="rss",
        rss_post_id=post.id,
        word_count=post.word_count if post.word_count and post.word_count > 0 else None,
    )
    if post.analysis_sections:
        src.analysis = "\n\n".join(f"{s.get('title', '')}:\n{s.get('content', '')}" for s in post.analysis_sections)
        src.analysis_language = user.language
    if post.video_id:
        meta = db.scalar(select(VideoMeta).where(VideoMeta.video_id == post.video_id))
        if meta and meta.length_seconds and meta.length_seconds > 0:
            src.duration_seconds = int(meta.length_seconds)
        tr_row = db.scalar(select(VideoTranscript).where(VideoTranscript.video_id == post.video_id))
        if tr_row and tr_row.text:
            src.transcript = tr_row.text
        else:
            try:
                tr = analysis.get_transcript(db, post.video_id, user_id=user.id)
                src.transcript = tr.text
            except AnalysisError:
                src.transcript = post.content_text or ""
    else:
        src.document_text = post.content_text or ""
    return src if src.usable else None


def list_schedules(db: Session, user: User) -> List[PodcastSchedule]:
    return list(
        db.scalars(
            select(PodcastSchedule)
            .where(PodcastSchedule.user_id == user.id)
            .order_by(PodcastSchedule.created_at.asc(), PodcastSchedule.id.asc())
        ).all()
    )


def get_schedule(db: Session, user: User) -> Optional[PodcastSchedule]:
    return db.scalar(
        select(PodcastSchedule)
        .where(PodcastSchedule.user_id == user.id)
        .order_by(PodcastSchedule.created_at.asc(), PodcastSchedule.id.asc())
    )


def get_schedule_by_id(db: Session, user: User, schedule_id: int) -> Optional[PodcastSchedule]:
    sched = db.get(PodcastSchedule, schedule_id)
    if sched is None or sched.user_id != user.id:
        return None
    return sched


def create_schedule(db: Session, user: User, name: str = "") -> PodcastSchedule:
    now = utcnow()
    sched = PodcastSchedule(
        user_id=user.id,
        name=name.strip()[:120],
        enabled=False,
        timezone="UTC",
        times=["07:30"],
        grouping_mode="global",
        day_mode="same_every_day",
        active_days=[0, 1, 2, 3, 4, 5, 6],
        project_ids=[],
        feed_ids=[],
        day_projects={},
        provider="google",
        style="two_hosts",
        duration_minutes=10,
        priority_prompt="",
        min_post_words=80,
        max_posts_per_episode=8,
        created_at=now,
        updated_at=now,
    )
    db.add(sched)
    db.flush()
    return sched


def get_or_create_schedule(db: Session, user: User) -> PodcastSchedule:
    sched = get_schedule(db, user)
    if sched is None:
        sched = create_schedule(db, user)
        db.commit()
        db.refresh(sched)
    return sched


def schedule_out(db: Session, user: User, sched: Optional[PodcastSchedule]) -> dict:
    allowed = admin_settings.is_auto_podcast_enabled_for_plan(db, user_plan(user))
    if sched is None:
        return {
            "id": None,
            "name": "",
            "exists": False,
            "enabled": False,
            "plan_allowed": allowed,
            "timezone": "UTC",
            "times": ["07:30"],
            "grouping_mode": "global",
            "day_mode": "same_every_day",
            "active_days": [0, 1, 2, 3, 4, 5, 6],
            "project_ids": [],
            "feed_ids": [],
            "day_projects": {},
            "provider": "google",
            "style": "two_hosts",
            "duration_minutes": 10,
            "language": user.language or "en",
            "priority_prompt": "",
            "min_post_words": 80,
            "max_posts_per_episode": 8,
            "last_slot_ran": None,
            "last_run_at": None,
            "created_at": None,
        }
    return {
        "id": sched.id,
        "name": sched.name or "",
        "exists": True,
        "enabled": sched.enabled,
        "plan_allowed": allowed,
        "timezone": sched.timezone,
        "times": sched.times or ["07:30"],
        "grouping_mode": sched.grouping_mode,
        "day_mode": sched.day_mode,
        "active_days": sched.active_days if sched.active_days is not None else [0, 1, 2, 3, 4, 5, 6],
        "project_ids": sched.project_ids or [],
        "feed_ids": sched.feed_ids or [],
        "day_projects": sched.day_projects or {},
        "provider": sched.provider,
        "style": sched.style,
        "duration_minutes": sched.duration_minutes,
        "language": sched.language or user.language or "en",
        "priority_prompt": sched.priority_prompt or "",
        "min_post_words": sched.min_post_words,
        "max_posts_per_episode": sched.max_posts_per_episode,
        "last_slot_ran": sched.last_slot_ran,
        "last_run_at": iso8601(sched.last_run_at) if sched.last_run_at else None,
        "created_at": iso8601(sched.created_at) if sched.created_at else None,
    }


def _mark_posts_seen_for_schedule(db: Session, schedule_id: int, posts: List[RssPost]) -> None:
    if not posts:
        return
    post_ids = [p.id for p in posts]
    existing = set(
        db.scalars(
            select(PodcastSchedulePost.post_id).where(
                PodcastSchedulePost.schedule_id == schedule_id,
                PodcastSchedulePost.post_id.in_(post_ids),
            )
        ).all()
    )
    for pid in post_ids:
        if pid not in existing:
            db.add(PodcastSchedulePost(schedule_id=schedule_id, post_id=pid))


def _enqueue_rss_podcast(
    db: Session,
    user: User,
    sched: PodcastSchedule,
    posts: List[RssPost],
    feed_map: Dict[int, RssFeed],
    project: Optional[Project],
    episode_label: str,
    title_override: Optional[str] = None,
) -> Optional[Podcast]:
    """Build source material from selected RSS posts, reserve budget, and submit to podcast_worker queue.

    Multiple schedules firing at the same time are both safely enqueued; podcast_worker enforces
    PODCAST_MAX_CONCURRENT and budget.reserve() is atomic.
    """
    lang = sched.language if sched.language in podcast_voice.LANGUAGES else (user.language or "en")
    if podcast_routes.provider_missing(sched.provider) or storage.get_storage() is None:
        return None

    sources: List[podcast_script.Source] = []
    used_posts: List[RssPost] = []
    for post in posts:
        src = _post_to_podcast_source(db, user, post, feed_map.get(post.feed_id))
        if src is not None:
            sources.append(src)
            used_posts.append(post)

    if not sources:
        return None

    guidelines = podcast_script.get_prompt(db)["instruction"]
    material = podcast_script.build_material(sources)
    voices, wpm = podcast_routes.plan_voices(db, sched.provider, lang, sched.style)
    req_text = podcast_script.build_request(
        episode_label, sched.style, sched.duration_minutes, lang, guidelines, material, wpm
    )
    script_max = podcast_routes.script_reservation(get_podcast_script_model(), req_text, sched.duration_minutes, wpm)
    audio_max = podcast_costs.audio_pre_max(
        sched.provider, podcast_routes.tts_model(sched.provider), sched.style, sched.duration_minutes, wpm, voices
    )
    if script_max is None or audio_max is None:
        return None
    total_micros = script_max + audio_max
    month = budget.current_month()
    if not budget.reserve(db, month, total_micros):
        return None

    now = utcnow()
    twords = podcast_script.target_words(sched.duration_minutes, wpm)
    swords = podcast_script.source_words(material)
    p = Podcast(
        user_id=user.id,
        project_id=project.id if project else None,
        project_name=episode_label[:100],
        title=(title_override or f"Briefing – {episode_label}")[:300],
        provider=sched.provider,
        model=podcast_routes.tts_model(sched.provider),
        script_model=get_podcast_script_model(),
        style=sched.style,
        duration_minutes=sched.duration_minutes,
        language=lang,
        status="queued",
        stage="queued",
        sources=podcast_script.snapshot(sources),
        source_material=material,
        prompt_snapshot=guidelines,
        tts_settings=voices,
        length_info={
            "target_words": twords,
            "words_per_minute": wpm,
            "source_words": swords,
            "first_words": None,
            "script_words": None,
            "expansion": None,
        },
        storage_prefix=f"podcasts/{uuid.uuid4().hex}",
        price_known=True,
        estimated_max_micros=total_micros,
        reserved_micros=total_micros,
        budget_month=month,
        created_at=now,
        updated_at=now,
    )
    db.add(p)
    db.add(PodcastRun(user_id=user.id))
    for post in used_posts:
        post.podcasted_at = now
    _mark_posts_seen_for_schedule(db, sched.id, used_posts)
    db.commit()
    podcast_worker.submit(p.id)
    db.refresh(p)
    return p


def execute_schedule_run(
    db: Session,
    user: User,
    sched: PodcastSchedule,
    local_weekday: Optional[int] = None,
    poll_first: bool = True,
) -> dict:
    """Execute one scheduled podcast run for `user` (filters short posts, prioritizes headers, notifies on overflow)."""
    if not admin_settings.is_auto_podcast_enabled_for_plan(db, user_plan(user)):
        return {"created_podcast_ids": [], "skipped_reason": "plan_not_allowed"}

    tz = ZoneInfo(valid_timezone(sched.timezone))
    local_now = utcnow().astimezone(tz)
    weekday = local_now.weekday() if local_weekday is None else local_weekday

    all_feeds = db.scalars(select(RssFeed).where(RssFeed.user_id == user.id, RssFeed.enabled.is_(True))).all()
    if not all_feeds:
        return {"created_podcast_ids": [], "skipped_reason": "no_feeds"}

    feed_map = {f.id: f for f in all_feeds}
    selected_feed_ids = [int(fid) for fid in (sched.feed_ids or []) if int(fid) in feed_map]

    # Determine target projects for today
    user_projects = {
        p.id: p for p in db.scalars(select(Project).where(Project.user_id == user.id)).all()
    }
    if sched.day_mode == "per_day":
        raw_pids = (sched.day_projects or {}).get(str(weekday), [])
        target_pids = [int(pid) for pid in raw_pids if int(pid) in user_projects]
        if not target_pids and not selected_feed_ids:
            return {"created_podcast_ids": [], "skipped_reason": "no_projects_today"}
    else:
        if weekday not in (sched.active_days or []):
            return {"created_podcast_ids": [], "skipped_reason": "day_inactive"}
        if sched.project_ids:
            target_pids = [int(pid) for pid in sched.project_ids if int(pid) in user_projects]
        else:
            # Empty project_ids = all projects that have RSS feeds (or all feeds if global)
            target_pids = list(user_projects.keys())

    if selected_feed_ids:
        relevant_feed_ids = set(selected_feed_ids)
        proj_to_feeds: Dict[int, List[int]] = {pid: [] for pid in target_pids}
        for fid in selected_feed_ids:
            for pf in feed_map[fid].project_feeds:
                if pf.project_id in proj_to_feeds:
                    proj_to_feeds[pf.project_id].append(fid)
    else:
        # Map project -> feed IDs
        proj_to_feeds = {pid: [] for pid in target_pids}
        for f in all_feeds:
            for pf in f.project_feeds:
                if pf.project_id in proj_to_feeds:
                    proj_to_feeds[pf.project_id].append(f.id)

        relevant_feed_ids = {fid for fids in proj_to_feeds.values() for fid in fids}
        # If user chose global mode and hasn't assigned feeds to projects yet, include all enabled feeds
        if sched.grouping_mode == "global" and not sched.project_ids and sched.day_mode == "same_every_day" and not relevant_feed_ids:
            relevant_feed_ids = set(feed_map.keys())

    if poll_first:
        for fid in relevant_feed_ids:
            poll_feed(db, feed_map[fid], owner=user)

    if not relevant_feed_ids:
        return {"created_podcast_ids": [], "skipped_reason": "no_matching_feeds"}

    min_words = max(10, int(sched.min_post_words or 80))
    max_posts = max(1, min(podcast_script.MAX_LINKS, int(sched.max_posts_per_episode or 8)))
    now = utcnow()
    created_ids: List[int] = []
    overflow_notified = False

    def _eligible_posts(fids: List[int]) -> List[RssPost]:
        if not fids:
            return []
        already_seen = set(
            db.scalars(
                select(PodcastSchedulePost.post_id).where(PodcastSchedulePost.schedule_id == sched.id)
            ).all()
        )
        query = select(RssPost).where(RssPost.user_id == user.id, RssPost.feed_id.in_(fids))
        if already_seen:
            query = query.where(RssPost.id.notin_(already_seen))
        rows = db.scalars(query.order_by(RssPost.published_at.desc(), RssPost.id.desc())).all()
        # Eliminate posts that are too small (YouTube videos pass because their full spoken transcript is used)
        kept = []
        skipped = []
        for r in rows:
            if r.video_id or r.word_count >= min_words:
                kept.append(r)
            else:
                skipped.append(r)
        if skipped:
            _mark_posts_seen_for_schedule(db, sched.id, skipped)
        return kept

    date_tag = local_now.strftime("%d/%m") if (user.language or "en") == "fr" else local_now.strftime("%b %d")
    sched_name = (sched.name or "").strip()

    if sched.grouping_mode == "per_project":
        for pid in target_pids:
            fids = proj_to_feeds.get(pid, [])
            candidates = _eligible_posts(fids)
            if not candidates:
                continue
            if len(candidates) > max_posts:
                chosen = prioritize_posts_by_headers(
                    db, user, candidates, feed_map, max_posts, sched.priority_prompt
                )
                if not overflow_notified:
                    _create_overflow_message(
                        db, user, len(candidates), len(chosen), [feed_map[fid] for fid in fids if fid in feed_map]
                    )
                    overflow_notified = True
                chosen_set = {c.id for c in chosen}
                overflowed = [c for c in candidates if c.id not in chosen_set]
                _mark_posts_seen_for_schedule(db, sched.id, overflowed)
            else:
                chosen = candidates
            proj = user_projects[pid]
            ep_title = f"{sched_name} — {proj.name} ({date_tag})" if sched_name else f"Briefing – {proj.name}"
            pod = _enqueue_rss_podcast(db, user, sched, chosen, feed_map, proj, proj.name, title_override=ep_title)
            if pod is not None:
                created_ids.append(pod.id)
    else:
        candidates = _eligible_posts(list(relevant_feed_ids))
        if not candidates:
            db.commit()
            return {"created_podcast_ids": [], "skipped_reason": "no_new_posts"}
        if len(candidates) > max_posts:
            chosen = prioritize_posts_by_headers(
                db, user, candidates, feed_map, max_posts, sched.priority_prompt
            )
            _create_overflow_message(
                db, user, len(candidates), len(chosen), [feed_map[fid] for fid in relevant_feed_ids if fid in feed_map]
            )
            chosen_set = {c.id for c in chosen}
            overflowed = [c for c in candidates if c.id not in chosen_set]
            _mark_posts_seen_for_schedule(db, sched.id, overflowed)
        else:
            chosen = candidates

        single_proj = user_projects[target_pids[0]] if len(target_pids) == 1 else None
        if sched_name:
            label = sched_name
            ep_title = f"{sched_name} — {date_tag}"
        elif single_proj:
            label = single_proj.name
            ep_title = f"Briefing – {single_proj.name}"
        else:
            label = f"Briefing RSS ({date_tag})"
            ep_title = label
        pod = _enqueue_rss_podcast(db, user, sched, chosen, feed_map, single_proj, label, title_override=ep_title)
        if pod is not None:
            created_ids.append(pod.id)

    sched.last_run_at = now
    db.commit()
    if created_ids:
        events.notify(user.id, "podcasts", "messages")
    return {
        "created_podcast_ids": created_ids,
        "skipped_reason": None if created_ids else "no_new_posts_or_busy",
    }
