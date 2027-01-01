"""Podcast API: estimate, create (a background job), follow, play/download, retry, delete; admin prompt."""
import hashlib
import hmac
import re
import secrets
import time
import unicodedata
import uuid
from datetime import datetime, timezone
from typing import Dict, List, Literal, Optional

from fastapi import APIRouter, Depends, Request, Response, status
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from . import admin_settings, budget, events, podcast_costs, podcast_queue, podcast_script, podcast_voice, podcast_worker, storage, tts
from .auth import current_user, require_admin
from .config import (get_fish_api_key, get_fish_model, get_gemini_api_key, get_gemini_tts_model,
                     get_podcast_daily_limit, get_podcast_max_queued, get_podcast_script_model,
                     get_podcast_url_minutes, get_podcast_url_secret)
from .database import get_db
from .models import AppMeta, Link, Podcast, PodcastRun, Project, ProjectLink, User, utcnow
from .file_response import ranged_file_response
from .podcast_messages import ApiError, message
from .pricing import MICROS, usd
from .schemas import iso8601
from .users import is_admin, user_plan

router = APIRouter(prefix="/api", tags=["podcasts"], dependencies=[Depends(current_user)])
admin_router = APIRouter(prefix="/api", tags=["podcasts"], dependencies=[Depends(require_admin)])
public_router = APIRouter(prefix="/api", tags=["podcasts"])

PROVIDERS = ("google", "fish")
STYLES = ("narrator", "two_hosts")
DURATIONS = (5, 10, 15, 20)
SPEEDS = (0.8, 0.9, 1.0, 1.1, 1.2)
ACTIVE = ("queued", "running")
URL_SECRET_KEY = "podcast_url_secret"


PodcastLanguage = Literal["fr", "en-GB", "en", "it", "nl-BE", "pt", "es-ES", "es-LA", "de", "sv", "pl"]


class PodcastIn(BaseModel):
    # A project: every item must be in it. None: the user's own items from any projects ("My selection").
    project_id: Optional[int] = None
    link_ids: List[int] = Field(min_length=1, max_length=podcast_script.MAX_LINKS)
    provider: Literal["google", "fish"]
    style: Literal["narrator", "two_hosts"]
    duration_minutes: Literal[5, 10, 15, 20]
    language: Optional[PodcastLanguage] = None
    speed: Optional[float] = Field(default=None, ge=podcast_voice.SPEED_MIN, le=podcast_voice.SPEED_MAX)

    @field_validator("link_ids")
    @classmethod
    def unique(cls, value: List[int]) -> List[int]:
        if len(set(value)) != len(value):
            raise ValueError("link_ids must be unique")
        return value


class TopicPodcastIn(BaseModel):
    topic: str = Field(min_length=2, max_length=2000)
    provider: Optional[Literal["google", "fish"]] = None
    style: Literal["narrator", "two_hosts"] = "two_hosts"
    duration_minutes: Literal[5, 10, 15, 20] = 5
    language: Optional[PodcastLanguage] = None
    speed: Optional[float] = Field(default=None, ge=podcast_voice.SPEED_MIN, le=podcast_voice.SPEED_MAX)

    @field_validator("topic")
    @classmethod
    def strip_topic(cls, value: str) -> str:
        cleaned = value.strip()
        if len(cleaned) < 2:
            raise ValueError("topic must not be empty")
        return cleaned


class RetryIn(BaseModel):
    accept_possible_recharge: bool = False


class PodcastPromptIn(BaseModel):
    instruction: str = Field(min_length=1, max_length=8000)


class TopicPodcastPromptIn(BaseModel):
    instruction: str = Field(default="", max_length=8000)


class VoiceRoleIn(BaseModel):
    voice_id: str = Field(min_length=1, max_length=100, pattern=r"^[A-Za-z0-9_.\-]+$")
    label: Optional[str] = Field(default=None, max_length=100)
    style: Optional[str] = Field(default="", max_length=300)  # cleaned and cut to 120 characters


class VoiceEntryIn(BaseModel):
    roles: Dict[Literal["narrator", "A", "B"], VoiceRoleIn] = Field(default_factory=dict)
    speed: Optional[float] = Field(default=None, ge=podcast_voice.SPEED_MIN, le=podcast_voice.SPEED_MAX)


TtsSettingsIn = Dict[Literal["google", "fish"], Dict[PodcastLanguage, VoiceEntryIn]]


# ---------- Setup checks ----------

def tts_model(provider: str) -> str:
    return get_fish_model() if provider == "fish" else get_gemini_tts_model()


def provider_missing(provider: str) -> bool:
    # The script is always written by Gemini, so both providers need GEMINI_API_KEY.
    if not get_gemini_api_key():
        return True
    return provider == "fish" and not get_fish_api_key()


def _check_setup(provider: str, lang: str) -> None:
    if provider_missing(provider):
        raise ApiError(503, "provider_not_configured", lang, {"provider": provider})
    if storage.get_storage() is None:
        raise ApiError(503, "storage_not_configured", lang)


# ---------- Output ----------

def _progress(p: Podcast) -> dict:
    if p.status == "done":
        percent = 100
    elif p.stage == "script":
        percent = 5
    elif p.stage == "audio" and p.total_chunks:
        percent = 10 + int(85 * p.completed_chunks / p.total_chunks)
    elif p.stage == "assembling":
        percent = 97
    else:
        percent = 10 if p.script else 0
    return {"percent": percent, "completed_chunks": p.completed_chunks, "total_chunks": p.total_chunks}


def podcast_out(db: Session, p: Podcast, lang: str) -> dict:
    queue_position = None
    if p.status == "queued":
        queue_position = db.scalar(select(func.count()).select_from(Podcast).where(
            Podcast.status == "queued", Podcast.id <= p.id))
    error = None
    if p.status == "error" and p.error_code:
        error = {"code": p.error_code, "message": message(p.error_code, lang, provider=p.provider),
                 "retryable": True, "may_recharge": bool(p.may_recharge), "detail": p.error_detail}
    audio = None
    if p.status == "done" and p.audio_key:
        audio = {"format": "mp3", "content_type": "audio/mpeg", "size_bytes": p.audio_size,
                 "duration_seconds": p.audio_duration}
    return {
        "id": p.id, "title": p.title, "project_id": p.project_id, "project_name": p.project_name,
        "provider": p.provider, "model": p.model, "style": p.style, "duration_minutes": p.duration_minutes,
        "language": p.language, "status": p.status, "stage": p.stage, "progress": _progress(p),
        "queue_position": queue_position, "error": error,
        "created_at": iso8601(p.created_at), "updated_at": iso8601(p.updated_at),
        "completed_at": iso8601(p.completed_at) if p.completed_at else None,
        "audio": audio,
        "cost": {
            "currency": "USD",
            "price_known": bool(p.price_known),
            "estimated_max_usd": usd(p.estimated_max_micros),
            "usage_based_usd": usd(p.usage_micros),
            "provider_reported_usd": None,  # neither Gemini nor Fish Audio returns a charged amount
            "charged_to_budget_usd": usd(p.charged_micros),
            "uncertain": bool(p.uncertain),
        },
        "sources": [{**{k: s.get(k) for k in ("link_id", "title", "url", "used", "truncated")},
                     **{k: s.get(k) for k in ("video_id", "source_kind", "rss_post_id", "word_count", "duration_seconds", "search_grounded", "search_fallback", "prompt") if s.get(k) is not None},
                     "type": s.get("type") or ("video" if s.get("video_id") else "web")} for s in p.sources or []],
        "missing_sources": [],
        "length": length_out(p, lang),
        "voices": voices_out(p.tts_settings),
    }


LENGTH_OK = (0.85, 1.2)


def length_out(p: Podcast, lang: str) -> dict:
    """Requested vs measured length, with the likely reasons of a gap (never a guarantee)."""
    info = p.length_info or {}
    wpm = info.get("words_per_minute")
    target_words = info.get("target_words") or podcast_script.target_words(p.duration_minutes)
    script_words = podcast_script.word_count(p.script["segments"]) if p.script else None
    target_seconds = p.duration_minutes * 60
    actual = p.audio_duration if p.status == "done" and p.audio_duration else None
    ratio = round(actual / target_seconds, 2) if actual else None
    measured = round(script_words / (actual / 60)) if actual and script_words else None
    expansion = info.get("expansion")
    if expansion == "pending":
        expansion = None if p.status in ACTIVE else "failed"
    status_, reasons, text = "pending", [], None
    if ratio is not None:
        status_ = "short" if ratio < LENGTH_OK[0] else "long" if ratio > LENGTH_OK[1] else "ok"
    if status_ in ("short", "long"):
        planned = wpm or podcast_script.WORDS_PER_MINUTE
        if script_words is not None and script_words < LENGTH_OK[0] * target_words:
            reasons.append("script_short")
        if measured and measured > planned * 1.1:
            reasons.append("fast_speech")
        if measured and measured < planned * 0.9:
            reasons.append("slow_speech")
        if info.get("source_words") is not None and info["source_words"] < target_words:
            reasons.append("thin_sources")
        relevant = [r for r in reasons if status_ == "short" and r != "slow_speech"
                    or status_ == "long" and r == "slow_speech"]
        text = message(f"length_{status_}", lang, percent=round(ratio * 100),
                       reasons=", ".join(message(f"reason_{r}", lang) for r in relevant) or message("reason_unknown", lang))
        reasons = relevant
    return {"target_seconds": target_seconds, "actual_seconds": actual, "ratio": ratio, "status": status_,
            "target_words": target_words, "script_words": script_words, "words_per_minute": wpm,
            "measured_words_per_minute": measured, "source_words": info.get("source_words"),
            "expansion": expansion, "reasons": reasons, "message": text}


def voices_out(voices: Optional[dict]) -> Optional[dict]:
    if not voices:
        return None
    return {"provider": voices.get("provider"), "language": voices.get("language"), "speed": voices.get("speed"),
            "roles": [{"role": r["role"], "name": r.get("name"), "voice_id": r.get("voice_id"),
                       "label": r.get("label"), "direction": r.get("style") or ""} for r in voices.get("roles") or []]}


def _budget(db: Session, lang: str) -> dict:
    return budget.status(db, message("budget_note", lang))


def _get_owned(db: Session, user: User, podcast_id: int, lang: str, lock: bool = False) -> Podcast:
    query = select(Podcast).where(Podcast.id == podcast_id, Podcast.user_id == user.id)
    if lock:
        query = query.with_for_update()
    p = db.scalars(query).first()
    if p is None:  # someone else's podcast looks like it doesn't exist
        raise ApiError(404, "not_found", lang)
    return p


# ---------- Planning (shared by estimate and create) ----------

class Plan:
    def __init__(self, project, links, sources, material, script_max, audio_max, voices, wpm, target_words,
                 source_words, name=""):
        self.project = project  # None for a selection from several projects
        self.name = name  # the project's name, or "My selection"
        self.links = links
        self.sources = sources
        self.material = material
        self.script_max = script_max  # first call + the optional extension
        self.audio_max = audio_max
        self.voices = voices
        self.wpm = wpm
        self.target_words = target_words
        self.source_words = source_words

    def length_info(self) -> dict:
        return {"target_words": self.target_words, "words_per_minute": self.wpm, "source_words": self.source_words,
                "first_words": None, "script_words": None, "expansion": None}

    @property
    def total(self) -> Optional[int]:
        if self.script_max is None or self.audio_max is None:
            return None
        return self.script_max + self.audio_max


def script_reservation(model: str, request: str, duration_minutes: int, wpm: int) -> Optional[int]:
    """Maximum of the script call plus the single optional extension call."""
    max_out = podcast_script.script_max_output_tokens(duration_minutes, wpm)
    first = podcast_costs.script_step_max(model, len(request), max_out)
    extend = podcast_costs.extend_step_max(model, len(request), max_out)
    return None if first is None or extend is None else first + extend


def plan_voices(db: Session, provider: str, language: str, style: str,
                speed_override: Optional[float] = None) -> tuple:
    voices = podcast_voice.snapshot(podcast_voice.effective(db), provider, language, style,
                                    podcast_script.speakers(style, language))
    if speed_override is not None:
        voices["speed"] = round(float(speed_override), 2)
    return voices, podcast_voice.planned_rate(db, provider, language, style, voices["speed"])


def _default_provider() -> str:
    if not provider_missing("google"):
        return "google"
    if not provider_missing("fish"):
        return "fish"
    return "google"


def _plan(db: Session, user: User, body: PodcastIn, language: str, guidelines: str) -> Plan:
    """Ownership and membership are checked here (404 / 422). Prices may be None (unknown)."""
    lang = user.language
    project = None
    if body.project_id is not None:
        project = db.get(Project, body.project_id)
        if project is None or project.user_id != user.id:
            raise ApiError(404, "not_found", lang)
    links = db.scalars(select(Link).where(Link.id.in_(body.link_ids), Link.user_id == user.id)).all()
    if len(links) != len(body.link_ids):
        raise ApiError(404, "not_found", lang)
    if project is not None:
        members = set(db.scalars(select(ProjectLink.link_id).where(
            ProjectLink.project_id == project.id, ProjectLink.link_id.in_(body.link_ids))))
        outside = [i for i in body.link_ids if i not in members]
        if outside:
            raise ApiError(422, "not_in_project", lang, link_ids=outside)
    name = project.name if project is not None else message("selection_name", language)
    by_id = {link.id: link for link in links}
    ordered = [by_id[i] for i in body.link_ids]
    sources = podcast_script.collect_sources(db, ordered, language)
    material = podcast_script.build_material([s for s in sources if s.usable])
    voices, wpm = plan_voices(db, body.provider, language, body.style, speed_override=body.speed)
    request = podcast_script.build_request(name, body.style, body.duration_minutes, language, guidelines,
                                           material, wpm)
    script_max = script_reservation(get_podcast_script_model(), request, body.duration_minutes, wpm)
    audio_max = podcast_costs.audio_pre_max(body.provider, tts_model(body.provider), body.style,
                                            body.duration_minutes, wpm, voices)
    return Plan(project, ordered, sources, material, script_max, audio_max, voices, wpm,
                podcast_script.target_words(body.duration_minutes, wpm), podcast_script.source_words(material), name)


def _sources_out(plan: Plan) -> List[dict]:
    return [{"link_id": s.link_id, "title": s.title, "type": s.type, "has_analysis": bool(s.analysis),
             "has_transcript": bool(s.transcript), "has_text": bool(s.raw_text.strip()), "usable": s.usable}
            for s in plan.sources]


# ---------- Endpoints ----------

@router.get("/podcasts/options")
def options(user: User = Depends(current_user), db: Session = Depends(get_db)):
    lang = user.language
    storage_ok = storage.get_storage() is not None
    providers = []
    for provider in PROVIDERS:
        reason = "provider_not_configured" if provider_missing(provider) else None
        if reason is None and podcast_costs.audio_pre_max(provider, tts_model(provider), "two_hosts", 5) is None:
            reason = "pricing_unknown"
        providers.append({"id": provider, "available": reason is None, "model": tts_model(provider),
                          "styles": list(STYLES), "languages": list(podcast_voice.LANGUAGES), "reason": reason})
    return {"providers": providers, "durations": list(DURATIONS), "styles": list(STYLES), "speeds": list(SPEEDS),
            "topic_search_grounded": admin_settings.is_topic_podcast_search_enabled_for_plan(db, user_plan(user)),
            "storage_configured": storage_ok,
            "can_generate": storage_ok and any(p["available"] for p in providers),
            "budget": _budget(db, lang)}


def _default_podcast_language(db: Session, user: User, body: PodcastIn) -> str:
    """Preferred podcast language: explicit choice > single project's language > user profile language."""
    if body.language:
        return body.language
    if body.project_id:
        project = db.get(Project, body.project_id)
        if project is not None and project.user_id == user.id and project.language:
            return project.language
    if body.link_ids:
        links = db.scalars(select(Link).where(Link.id.in_(body.link_ids), Link.user_id == user.id)).all()
        if links:
            sets = [{pl.project_id for pl in link.project_links} for link in links]
            common = set.intersection(*sets) if all(sets) else set()
            if len(common) == 1:
                project = db.get(Project, next(iter(common)))
                if project is not None and project.language:
                    return project.language
    return user.language


@router.post("/podcasts/estimate")
def estimate(body: PodcastIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lang = user.language
    language = _default_podcast_language(db, user, body)
    plan = _plan(db, user, body, language, podcast_script.get_prompt(db)["instruction"])
    missing = [s.link_id for s in plan.sources if not s.usable]
    budget_now = _budget(db, lang)
    code = None
    params = {"provider": body.provider}
    if provider_missing(body.provider):
        code = "provider_not_configured"
    elif storage.get_storage() is None:
        code = "storage_not_configured"
    elif missing:
        code = "missing_sources"
    elif plan.total is None:
        code, params["model"] = "pricing_unknown", (
            get_podcast_script_model() if plan.script_max is None else tts_model(body.provider))
    elif plan.total > round(budget_now["remaining_usd"] * MICROS):
        code = "budget_exhausted"
        params.update(needed=f"{plan.total / MICROS:.2f}", remaining=f"{budget_now['remaining_usd']:.2f}")
    return {
        "can_generate": code is None, "code": code, "message": message(code, lang, **params) if code else None,
        "cost": {"currency": "USD", "price_known": plan.total is not None, "estimated_max_usd": usd(plan.total),
                 "script_usd": usd(plan.script_max), "audio_usd": usd(plan.audio_max)},
        "sources": _sources_out(plan), "missing_link_ids": missing, "budget": budget_now,
        "length": _length_estimate(plan, lang),
        "voices": voices_out(plan.voices),
    }


def _length_estimate(plan: Plan, lang: str) -> dict:
    thin = plan.source_words < plan.target_words
    return {"target_words": plan.target_words, "words_per_minute": plan.wpm, "source_words": plan.source_words,
            "warning": "thin_sources" if thin else None,
            "message": message("thin_sources", lang, source_words=plan.source_words,
                               target_words=plan.target_words) if thin else None}


def _lock_user(db: Session, user: User) -> None:
    """Serialises podcast creation per user (Postgres row lock; SQLite locks the whole DB on write)."""
    db.execute(select(User.id).where(User.id == user.id).with_for_update())


def _check_capacity(db: Session, user: User, lang: str, exclude_id: Optional[int] = None) -> None:
    query = select(Podcast.id).where(Podcast.user_id == user.id, Podcast.status.in_(ACTIVE))
    if exclude_id is not None:
        query = query.where(Podcast.id != exclude_id)
    active = db.scalars(query).first()
    if active is not None:
        raise ApiError(409, "podcast_in_progress", lang, podcast_id=active)
    if db.scalar(select(func.count()).select_from(Podcast).where(Podcast.status.in_(ACTIVE))) >= \
            get_podcast_max_queued():
        raise ApiError(503, "queue_full", lang)


def _reserve_or_402(db: Session, lang: str, amount: int) -> str:
    month = budget.current_month()
    if not budget.reserve(db, month, amount):
        db.rollback()
        b = _budget(db, lang)
        raise ApiError(402, "budget_exhausted", lang,
                       {"needed": f"{amount / MICROS:.2f}", "remaining": f"{b['remaining_usd']:.2f}"},
                       budget=b, estimated_max_usd=usd(amount))
    return month


@router.post("/podcasts", status_code=status.HTTP_202_ACCEPTED)
def create_podcast(body: PodcastIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lang = user.language
    language = _default_podcast_language(db, user, body)
    _check_setup(body.provider, lang)
    guidelines = podcast_script.get_prompt(db)["instruction"]
    plan = _plan(db, user, body, language, guidelines)
    missing = [s.link_id for s in plan.sources if not s.usable]
    if missing:
        raise ApiError(422, "missing_sources", lang, missing_link_ids=missing)
    if plan.total is None:
        model = get_podcast_script_model() if plan.script_max is None else tts_model(body.provider)
        raise ApiError(503, "pricing_unknown", lang, {"model": model})

    _lock_user(db, user)
    _check_capacity(db, user, lang)
    limit = get_podcast_daily_limit()
    if limit and not is_admin(user):
        today = datetime.now(timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0)
        used = db.scalar(select(func.count()).select_from(PodcastRun).where(
            PodcastRun.user_id == user.id, PodcastRun.created_at >= today))
        if used >= limit:
            raise ApiError(429, "daily_limit", lang, {"limit": limit}, limit=limit)
    month = _reserve_or_402(db, lang, plan.total)

    now = utcnow()
    p = Podcast(
        user_id=user.id, project_id=plan.project.id if plan.project else None, project_name=plan.name,
        title=f"Podcast – {plan.name}", provider=body.provider, model=tts_model(body.provider),
        script_model=get_podcast_script_model(), style=body.style, duration_minutes=body.duration_minutes,
        language=language, status="queued", stage="queued",
        sources=podcast_script.snapshot(plan.sources), source_material=plan.material, prompt_snapshot=guidelines,
        tts_settings=plan.voices, length_info=plan.length_info(),
        storage_prefix=f"podcasts/{uuid.uuid4().hex}", price_known=True,
        estimated_max_micros=plan.total, reserved_micros=plan.total, budget_month=month,
        created_at=now, updated_at=now,
    )
    db.add(p)
    db.add(PodcastRun(user_id=user.id))
    podcast_queue.remove_items(db, user, body.link_ids)  # these items are now in a podcast
    db.commit()
    podcast_worker.submit(p.id)
    db.refresh(p)
    events.notify(user.id, "podcasts", "queue")
    return podcast_out(db, p, lang)


def _plan_topic(db: Session, user: User, body: TopicPodcastIn) -> tuple:
    provider = body.provider or _default_provider()
    language = body.language or user.language
    use_search = admin_settings.is_topic_podcast_search_enabled_for_plan(db, user_plan(user))
    admin_prefix = podcast_script.get_topic_prompt(db)["instruction"]
    voices, wpm = plan_voices(db, provider, language, body.style, speed_override=body.speed)
    request = podcast_script.build_topic_request(body.topic, body.style, body.duration_minutes, language,
                                                 wpm, use_search=use_search, admin_prefix=admin_prefix)
    script_max = script_reservation(get_podcast_script_model(), request, body.duration_minutes, wpm)
    audio_max = podcast_costs.audio_pre_max(provider, tts_model(provider), body.style,
                                            body.duration_minutes, wpm, voices)
    total = None if script_max is None or audio_max is None else script_max + audio_max
    target_words = podcast_script.target_words(body.duration_minutes, wpm)
    return provider, language, use_search, admin_prefix, voices, wpm, script_max, audio_max, total, target_words


@router.post("/podcasts/topic/estimate")
def estimate_topic(body: TopicPodcastIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lang = user.language
    provider, _language, use_search, _admin_prefix, voices, wpm, script_max, audio_max, total, target_words = _plan_topic(db, user, body)
    budget_now = _budget(db, lang)
    code = None
    params = {"provider": provider}
    if provider_missing(provider):
        code = "provider_not_configured"
    elif storage.get_storage() is None:
        code = "storage_not_configured"
    elif total is None:
        code, params["model"] = "pricing_unknown", (
            get_podcast_script_model() if script_max is None else tts_model(provider))
    elif total > round(budget_now["remaining_usd"] * MICROS):
        code = "budget_exhausted"
        params.update(needed=f"{total / MICROS:.2f}", remaining=f"{budget_now['remaining_usd']:.2f}")
    return {
        "can_generate": code is None, "code": code, "message": message(code, lang, **params) if code else None,
        "provider": provider,
        "search_grounded": use_search,
        "cost": {"currency": "USD", "price_known": total is not None, "estimated_max_usd": usd(total),
                 "script_usd": usd(script_max), "audio_usd": usd(audio_max)},
        "budget": budget_now,
        "length": {"target_words": target_words, "words_per_minute": wpm, "source_words": 0,
                   "warning": None, "message": None},
        "voices": voices_out(voices),
    }


@router.post("/podcasts/topic", status_code=status.HTTP_202_ACCEPTED)
def create_topic_podcast(body: TopicPodcastIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lang = user.language
    provider, language, use_search, admin_prefix, voices, wpm, script_max, audio_max, total, target_words = _plan_topic(db, user, body)
    _check_setup(provider, lang)
    if total is None:
        model = get_podcast_script_model() if script_max is None else tts_model(provider)
        raise ApiError(503, "pricing_unknown", lang, {"model": model})

    _lock_user(db, user)
    _check_capacity(db, user, lang)
    limit = get_podcast_daily_limit()
    if limit and not is_admin(user):
        today = datetime.now(timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0)
        used = db.scalar(select(func.count()).select_from(PodcastRun).where(
            PodcastRun.user_id == user.id, PodcastRun.created_at >= today))
        if used >= limit:
            raise ApiError(429, "daily_limit", lang, {"limit": limit}, limit=limit)
    month = _reserve_or_402(db, lang, total)

    full_topic = body.topic.strip()
    short_topic = re.sub(r"\s+", " ", full_topic)[:80]
    topic_label = message("topic_name", language)
    now = utcnow()
    p = Podcast(
        user_id=user.id, project_id=None, project_name=topic_label,
        title=short_topic, provider=provider, model=tts_model(provider),
        script_model=get_podcast_script_model(), style=body.style, duration_minutes=body.duration_minutes,
        language=language, status="queued", stage="queued",
        sources=[{"link_id": None, "title": short_topic, "url": "", "video_id": None,
                  "type": "topic", "source_kind": "topic", "used": ["topic"],
                  "truncated": False, "search_grounded": use_search, "prompt": full_topic}],
        source_material=body.topic, prompt_snapshot=admin_prefix,
        tts_settings=voices,
        length_info={"mode": "topic", "use_search": use_search,
                     "target_words": target_words, "words_per_minute": wpm,
                     "source_words": 0, "first_words": None, "script_words": None, "expansion": None},
        storage_prefix=f"podcasts/{uuid.uuid4().hex}", price_known=True,
        estimated_max_micros=total, reserved_micros=total, budget_month=month,
        created_at=now, updated_at=now,
    )
    db.add(p)
    db.add(PodcastRun(user_id=user.id))
    db.commit()
    podcast_worker.submit(p.id)
    db.refresh(p)
    events.notify(user.id, "podcasts")
    return podcast_out(db, p, lang)


@router.get("/podcasts")
def list_podcasts(project_id: Optional[int] = None, user: User = Depends(current_user),
                  db: Session = Depends(get_db)):
    query = select(Podcast).where(Podcast.user_id == user.id)
    if project_id is not None:
        query = query.where(Podcast.project_id == project_id)
    rows = db.scalars(query.order_by(Podcast.created_at.desc(), Podcast.id.desc())).all()
    return [podcast_out(db, p, user.language) for p in rows]


@router.get("/podcasts/{podcast_id}")
def get_podcast(podcast_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    return podcast_out(db, _get_owned(db, user, podcast_id, user.language), user.language)


@router.get("/podcasts/{podcast_id}/script")
def get_script(podcast_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    p = _get_owned(db, user, podcast_id, user.language)
    if not p.script:
        raise ApiError(409, "script_not_ready", user.language)
    names = p.script.get("speakers") or {}
    return {"title": p.script.get("title") or p.title, "language": p.language, "style": p.style,
            "speakers": [{"id": k, "name": v} for k, v in names.items()],
            "segments": p.script["segments"], "word_count": podcast_script.word_count(p.script["segments"])}


@router.post("/podcasts/{podcast_id}/retry", status_code=status.HTTP_202_ACCEPTED)
def retry_podcast(podcast_id: int, body: Optional[RetryIn] = None, user: User = Depends(current_user),
                  db: Session = Depends(get_db)):
    lang = user.language
    body = body or RetryIn()
    p = _get_owned(db, user, podcast_id, lang)
    if p.status != "error":
        raise ApiError(409, "not_retryable", lang)
    if p.may_recharge and not body.accept_possible_recharge:
        raise ApiError(409, "confirmation_required", lang)
    _check_setup(p.provider, lang)
    voices, length_info = p.tts_settings, p.length_info
    if p.script:  # same voices as the chunks already made (old podcasts: the old voices)
        done = {c.index for c in p.chunks}
        needed = podcast_costs.audio_remaining_max(p.provider, p.model, p.style, p.script["chunks"], done,
                                                   podcast_voice.for_podcast(p))
        missing_price = p.model
    else:  # nothing spoken yet: an old podcast gets current voices and length planning
        if voices is None:
            voices, wpm = plan_voices(db, p.provider, p.language, p.style)
        else:
            wpm = podcast_voice.planned_rate(db, p.provider, p.language, p.style, voices.get("speed"))
        if length_info is None:
            material = p.source_material or ""
            length_info = {"target_words": podcast_script.target_words(p.duration_minutes, wpm),
                           "words_per_minute": wpm, "source_words": podcast_script.source_words(material),
                           "first_words": None, "script_words": None, "expansion": None}
        wpm = length_info["words_per_minute"]
        if length_info.get("mode") == "topic":
            request = podcast_script.build_topic_request(p.source_material or "", p.style, p.duration_minutes,
                                                         p.language, wpm, use_search=bool(length_info.get("use_search")),
                                                         admin_prefix=p.prompt_snapshot or "")
        else:
            request = podcast_script.build_request(p.project_name, p.style, p.duration_minutes, p.language,
                                                   p.prompt_snapshot, p.source_material or "", wpm)
        script_max = script_reservation(p.script_model, request, p.duration_minutes, wpm)
        audio_max = podcast_costs.audio_pre_max(p.provider, p.model, p.style, p.duration_minutes, wpm, voices)
        needed = None if script_max is None or audio_max is None else script_max + audio_max
        missing_price = p.script_model if script_max is None else p.model
    if needed is None:
        raise ApiError(503, "pricing_unknown", lang, {"model": missing_price})

    _lock_user(db, user)
    p = _get_owned(db, user, podcast_id, lang, lock=True)
    if p.status != "error":  # retried twice at the same moment
        raise ApiError(409, "not_retryable", lang)
    _check_capacity(db, user, lang, exclude_id=p.id)
    month = _reserve_or_402(db, lang, needed)
    p = _get_owned(db, user, podcast_id, lang, lock=True)
    if not p.script:
        p.tts_settings, p.length_info = voices, length_info
    p.budget_month = month
    p.reserved_micros = needed
    p.estimated_max_micros = p.charged_micros + needed
    p.status, p.stage = "queued", "queued"
    p.error_code, p.error_detail, p.may_recharge = None, None, False
    p.updated_at = utcnow()
    db.commit()
    podcast_worker.submit(p.id)
    db.refresh(p)
    events.notify(user.id, "podcasts")
    return podcast_out(db, p, lang)


@router.delete("/podcasts/{podcast_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_podcast(podcast_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lang = user.language
    p = _get_owned(db, user, podcast_id, lang, lock=True)
    if p.status == "running":
        raise ApiError(409, "podcast_busy", lang)
    if p.reserved_micros and p.budget_month:  # a queued podcast: give its reservation back
        budget.settle(db, p.budget_month, p.reserved_micros, 0)
    prefix = p.storage_prefix
    db.delete(p)
    db.commit()
    if not podcast_worker.delete_files(prefix):
        podcast_worker.record_orphan(db, prefix)  # deleted again later by the sweeper
        db.commit()
    events.notify(user.id, "podcasts")
    return Response(status_code=status.HTTP_204_NO_CONTENT)


# ---------- Audio ----------

def _url_secret(db: Session) -> bytes:
    configured = get_podcast_url_secret()
    if configured:
        return configured.encode()
    row = db.get(AppMeta, URL_SECRET_KEY)
    if row is None:
        db.add(AppMeta(key=URL_SECRET_KEY, value=secrets.token_hex(32)))
        try:
            db.commit()
        except Exception:  # noqa: BLE001 - created at the same moment by another request
            db.rollback()
        row = db.get(AppMeta, URL_SECRET_KEY)
    return row.value.encode()


def _signature(db: Session, p: Podcast, exp: int, download: bool) -> str:
    text = f"{p.id}:{p.user_id}:{p.audio_key}:{exp}:{int(download)}"
    return hmac.new(_url_secret(db), text.encode(), hashlib.sha256).hexdigest()


def _filename(p: Podcast) -> str:
    ascii_title = unicodedata.normalize("NFKD", p.title or "podcast").encode("ascii", "ignore").decode()
    slug = re.sub(r"[^A-Za-z0-9]+", "-", ascii_title).strip("-")[:80] or "podcast"
    return f"{slug}.mp3"


def _audio_response(request: Request, p: Podcast, download: bool, lang: str):
    if p.status != "done" or not p.audio_key:
        raise ApiError(409, "audio_not_ready", lang)
    store = storage.get_storage()
    if store is None:
        raise ApiError(503, "storage_not_configured", lang)
    headers = {}
    if download:
        headers["Content-Disposition"] = f'attachment; filename="{_filename(p)}"'
    return ranged_file_response(request, store, p.audio_key, p.audio_size or 0, "audio/mpeg", headers)


@router.get("/podcasts/{podcast_id}/audio")
def get_audio(podcast_id: int, request: Request, download: bool = False, user: User = Depends(current_user),
              db: Session = Depends(get_db)):
    p = _get_owned(db, user, podcast_id, user.language)
    return _audio_response(request, p, download, user.language)


@router.post("/podcasts/{podcast_id}/audio-url")
def audio_url(podcast_id: int, download: bool = False, user: User = Depends(current_user),
              db: Session = Depends(get_db)):
    p = _get_owned(db, user, podcast_id, user.language)  # ownership is checked when the link is made
    if p.status != "done" or not p.audio_key:
        raise ApiError(409, "audio_not_ready", user.language)
    exp = int(time.time()) + get_podcast_url_minutes() * 60
    sig = _signature(db, p, exp, download)
    url = f"/api/podcast-audio/{p.id}?exp={exp}&sig={sig}" + ("&download=1" if download else "")
    return {"url": url, "expires_at": iso8601(datetime.fromtimestamp(exp, tz=timezone.utc))}


@public_router.get("/podcast-audio/{podcast_id}")
def signed_audio(podcast_id: int, request: Request, exp: int = 0, sig: str = "", download: bool = False,
                 db: Session = Depends(get_db)):
    p = db.get(Podcast, podcast_id)
    if p is None or not p.audio_key or not hmac.compare_digest(_signature(db, p, exp, download), sig):
        raise ApiError(403, "forbidden", "en")
    if exp < time.time():
        raise ApiError(403, "link_expired", "en")
    owner = db.get(User, p.user_id)
    return _audio_response(request, p, download, owner.language if owner else "en")


# ---------- Admin: the podcast script prompt ----------

@admin_router.get("/podcast-prompt")
def get_podcast_prompt(db: Session = Depends(get_db)):
    return podcast_script.get_prompt(db)


@admin_router.put("/podcast-prompt")
def put_podcast_prompt(body: PodcastPromptIn, db: Session = Depends(get_db)):
    return podcast_script.set_prompt(db, body.instruction.strip())


@admin_router.delete("/podcast-prompt")
def reset_podcast_prompt(db: Session = Depends(get_db)):
    return podcast_script.set_prompt(db, None)


@admin_router.get("/topic-podcast-prompt")
def get_topic_podcast_prompt(db: Session = Depends(get_db)):
    return podcast_script.get_topic_prompt(db)


@admin_router.put("/topic-podcast-prompt")
def put_topic_podcast_prompt(body: TopicPodcastPromptIn, db: Session = Depends(get_db)):
    return podcast_script.set_topic_prompt(db, body.instruction)


@admin_router.delete("/topic-podcast-prompt")
def reset_topic_podcast_prompt(db: Session = Depends(get_db)):
    return podcast_script.set_topic_prompt(db, None)


# ---------- Admin: what is sent to the text-to-speech providers ----------

PREVIEW_TEXT = {
    "en": "(text of the podcast)",
    "en-GB": "(text of the podcast)",
    "fr": "(texte du podcast)",
    "it": "(testo del podcast)",
    "nl-BE": "(tekst van de podcast)",
    "pt": "(texto do podcast)",
    "es-ES": "(texto del pódcast)",
    "es-LA": "(texto del pódcast)",
    "de": "(Text des Podcasts)",
    "sv": "(text i podden)",
    "pl": "(tekst podcastu)",
}


def _previews(settings: dict) -> dict:
    """The exact request parameters sent with each chunk, with a placeholder instead of the podcast text."""
    out = {}
    for provider in podcast_voice.PROVIDERS:
        for language in podcast_voice.LANGUAGES:
            for style in STYLES:
                names = podcast_script.speakers(style, language)
                voices = podcast_voice.snapshot(settings, provider, language, style, names)
                text = PREVIEW_TEXT.get(language, PREVIEW_TEXT["en"])
                segments = [{"speaker": "A", "text": text}, {"speaker": "B", "text": text}] \
                    if style == "two_hosts" else [{"speaker": "A", "text": text}]
                if provider == "fish":
                    request = {"url": tts.FISH_URL, "headers": {"model": get_fish_model()},
                               "body": tts.fish_body(segments, style, language, voices)}
                else:
                    request = {"model": get_gemini_tts_model(), **tts.gemini_request(segments, style, language, voices)}
                out.setdefault(provider, {}).setdefault(language, {})[style] = request
    return out


def _rates(db: Session, settings: dict) -> dict:
    return {provider: {language: {style: podcast_voice.planned_rate(db, provider, language, style,
                                                                     settings[provider][language].get("speed"))
                                  for style in STYLES} for language in podcast_voice.LANGUAGES}
            for provider in podcast_voice.PROVIDERS}


def _tts_settings_out(db: Session, warnings: Optional[List[str]] = None) -> dict:
    settings = podcast_voice.effective(db)
    return {"settings": settings, "defaults": podcast_voice.DEFAULTS, "updated_at": podcast_voice.updated_at(db),
            "previews": _previews(settings), "rates": _rates(db, settings), "notes": podcast_voice.NOTES,
            "warnings": warnings or []}


@admin_router.get("/podcast-tts-settings")
def get_tts_settings(db: Session = Depends(get_db)):
    return _tts_settings_out(db)


@admin_router.put("/podcast-tts-settings")
def put_tts_settings(body: TtsSettingsIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lang = user.language
    changes, warnings, checked = {}, [], {}
    for provider, languages in body.items():
        for language, entry in languages.items():
            raw = entry.model_dump(exclude_none=True)
            try:
                clean = podcast_voice.validate_entry(provider, raw)
            except ValueError:
                raise ApiError(422, "invalid_voice", lang, {"provider": provider, "voice_id": ""}) from None
            if provider != "fish":
                clean.pop("speed", None)
            current = podcast_voice.effective(db)[provider][language]["roles"]
            for role, value in clean["roles"].items():
                voice_id = value["voice_id"]
                if current[role]["voice_id"] == voice_id or (provider, voice_id) in checked:
                    continue
                try:
                    exists = podcast_voice.voice_exists(provider, voice_id)
                except podcast_voice.LookupUnavailable:
                    exists = None
                    warnings.append(message("voice_unverified", lang, provider=provider))
                checked[(provider, voice_id)] = exists
                if exists is False:
                    raise ApiError(422, "invalid_voice", lang, {"provider": provider, "voice_id": voice_id},
                                   voice_id=voice_id)
            changes.setdefault(provider, {})[language] = clean
    podcast_voice.save(db, changes)
    return _tts_settings_out(db, sorted(set(warnings)))


@admin_router.delete("/podcast-tts-settings")
def reset_tts_settings(provider: Optional[Literal["google", "fish"]] = None,
                       language: Optional[PodcastLanguage] = None, db: Session = Depends(get_db)):
    podcast_voice.reset(db, provider, language)
    return _tts_settings_out(db)


@admin_router.get("/podcast-voices")
def list_voices(provider: Literal["google", "fish"], language: PodcastLanguage, q: str = "",
                official: bool = False, user: User = Depends(current_user)):
    try:
        voices = podcast_voice.list_voices(provider, language, q.strip()[:100], official)
        note = None
    except podcast_voice.LookupUnavailable:
        voices, note = [], message("voice_unverified", user.language, provider=provider)
    return {"voices": voices, "note": note}


@admin_router.post("/podcast-storage-check")
def podcast_storage_check():
    """Free check of the audio bucket: writes, reads and deletes one tiny throwaway object."""
    store = storage.get_storage()
    if store is None:
        return {"configured": False, "ok": False, "step": None, "detail": None}
    return {"configured": True, **storage.check(store)}
