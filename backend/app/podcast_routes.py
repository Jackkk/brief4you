"""Podcast API: estimate, create (a background job), follow, play/download, retry, delete; admin prompt."""
import hashlib
import hmac
import re
import secrets
import time
import unicodedata
import uuid
from datetime import datetime, timezone
from typing import List, Literal, Optional

from fastapi import APIRouter, Depends, Request, Response, status
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from . import budget, podcast_costs, podcast_script, podcast_worker, storage
from .auth import current_user, require_admin
from .config import (get_fish_api_key, get_fish_model, get_gemini_api_key, get_gemini_tts_model,
                     get_podcast_daily_limit, get_podcast_max_queued, get_podcast_script_model,
                     get_podcast_url_minutes, get_podcast_url_secret)
from .database import get_db
from .models import AppMeta, Link, Podcast, PodcastRun, Project, ProjectLink, User, utcnow
from .podcast_messages import ApiError, message
from .pricing import MICROS, usd
from .schemas import iso8601
from .users import is_admin

router = APIRouter(prefix="/api", tags=["podcasts"], dependencies=[Depends(current_user)])
admin_router = APIRouter(prefix="/api", tags=["podcasts"], dependencies=[Depends(require_admin)])
public_router = APIRouter(prefix="/api", tags=["podcasts"])

PROVIDERS = ("google", "fish")
STYLES = ("narrator", "two_hosts")
DURATIONS = (5, 10, 15, 20)
ACTIVE = ("queued", "running")
URL_SECRET_KEY = "podcast_url_secret"


class PodcastIn(BaseModel):
    project_id: int
    link_ids: List[int] = Field(min_length=1, max_length=podcast_script.MAX_LINKS)
    provider: Literal["google", "fish"]
    style: Literal["narrator", "two_hosts"]
    duration_minutes: Literal[5, 10, 15, 20]
    language: Optional[Literal["en", "fr"]] = None

    @field_validator("link_ids")
    @classmethod
    def unique(cls, value: List[int]) -> List[int]:
        if len(set(value)) != len(value):
            raise ValueError("link_ids must be unique")
        return value


class RetryIn(BaseModel):
    accept_possible_recharge: bool = False


class PodcastPromptIn(BaseModel):
    instruction: str = Field(min_length=1, max_length=8000)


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
        "sources": [{k: s.get(k) for k in ("link_id", "title", "url", "used", "truncated")} for s in p.sources or []],
        "missing_sources": [],
    }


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
    def __init__(self, project, links, sources, material, script_max, audio_max):
        self.project = project
        self.links = links
        self.sources = sources
        self.material = material
        self.script_max = script_max
        self.audio_max = audio_max

    @property
    def total(self) -> Optional[int]:
        if self.script_max is None or self.audio_max is None:
            return None
        return self.script_max + self.audio_max


def _plan(db: Session, user: User, body: PodcastIn, language: str, guidelines: str) -> Plan:
    """Ownership and membership are checked here (404 / 422). Prices may be None (unknown)."""
    lang = user.language
    project = db.get(Project, body.project_id)
    if project is None or project.user_id != user.id:
        raise ApiError(404, "not_found", lang)
    links = db.scalars(select(Link).where(Link.id.in_(body.link_ids), Link.user_id == user.id)).all()
    if len(links) != len(body.link_ids):
        raise ApiError(404, "not_found", lang)
    members = set(db.scalars(select(ProjectLink.link_id).where(
        ProjectLink.project_id == project.id, ProjectLink.link_id.in_(body.link_ids))))
    outside = [i for i in body.link_ids if i not in members]
    if outside:
        raise ApiError(422, "not_in_project", lang, link_ids=outside)
    by_id = {link.id: link for link in links}
    ordered = [by_id[i] for i in body.link_ids]
    sources = podcast_script.collect_sources(db, ordered, language)
    material = podcast_script.build_material([s for s in sources if s.usable])
    request = podcast_script.build_request(project.name, body.style, body.duration_minutes, language, guidelines,
                                           material)
    max_out = podcast_script.script_max_output_tokens(body.duration_minutes)
    script_max = podcast_costs.script_step_max(get_podcast_script_model(), len(request), max_out)
    audio_max = podcast_costs.audio_pre_max(body.provider, tts_model(body.provider), body.style,
                                            body.duration_minutes)
    return Plan(project, ordered, sources, material, script_max, audio_max)


def _sources_out(plan: Plan) -> List[dict]:
    return [{"link_id": s.link_id, "title": s.title, "has_analysis": bool(s.analysis),
             "has_transcript": bool(s.transcript), "usable": s.usable} for s in plan.sources]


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
                          "styles": list(STYLES), "languages": ["en", "fr"], "reason": reason})
    return {"providers": providers, "durations": list(DURATIONS), "styles": list(STYLES),
            "storage_configured": storage_ok,
            "can_generate": storage_ok and any(p["available"] for p in providers),
            "budget": _budget(db, lang)}


@router.post("/podcasts/estimate")
def estimate(body: PodcastIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    lang = user.language
    language = body.language or user.language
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
    }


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
    language = body.language or user.language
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
        user_id=user.id, project_id=plan.project.id, project_name=plan.project.name,
        title=f"Podcast – {plan.project.name}", provider=body.provider, model=tts_model(body.provider),
        script_model=get_podcast_script_model(), style=body.style, duration_minutes=body.duration_minutes,
        language=language, status="queued", stage="queued",
        sources=podcast_script.snapshot(plan.sources), source_material=plan.material, prompt_snapshot=guidelines,
        storage_prefix=f"podcasts/{uuid.uuid4().hex}", price_known=True,
        estimated_max_micros=plan.total, reserved_micros=plan.total, budget_month=month,
        created_at=now, updated_at=now,
    )
    db.add(p)
    db.add(PodcastRun(user_id=user.id))
    db.commit()
    podcast_worker.submit(p.id)
    db.refresh(p)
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
    if p.script:
        done = {c.index for c in p.chunks}
        needed = podcast_costs.audio_remaining_max(p.provider, p.model, p.style, p.script["chunks"], done)
        missing_price = p.model
    else:
        request = podcast_script.build_request(p.project_name, p.style, p.duration_minutes, p.language,
                                               p.prompt_snapshot, p.source_material or "")
        script_max = podcast_costs.script_step_max(
            p.script_model, len(request), podcast_script.script_max_output_tokens(p.duration_minutes))
        audio_max = podcast_costs.audio_pre_max(p.provider, p.model, p.style, p.duration_minutes)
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
    p.budget_month = month
    p.reserved_micros = needed
    p.estimated_max_micros = p.charged_micros + needed
    p.status, p.stage = "queued", "queued"
    p.error_code, p.error_detail, p.may_recharge = None, None, False
    p.updated_at = utcnow()
    db.commit()
    podcast_worker.submit(p.id)
    db.refresh(p)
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
    size = p.audio_size or 0
    headers = {"Accept-Ranges": "bytes", "Cache-Control": "private, no-store", "Referrer-Policy": "no-referrer"}
    if download:
        name = _filename(p)
        headers["Content-Disposition"] = f'attachment; filename="{name}"'
    start, end, code = 0, size - 1, 200
    range_header = request.headers.get("range")
    if range_header:
        match = re.fullmatch(r"bytes=(\d*)-(\d*)", range_header.strip())
        if not match or (not match.group(1) and not match.group(2)):
            return Response(status_code=416, headers={"Content-Range": f"bytes */{size}"})
        if match.group(1):
            start = int(match.group(1))
            end = min(int(match.group(2)), size - 1) if match.group(2) else size - 1
        else:  # last N bytes
            start = max(0, size - int(match.group(2)))
        if start >= size or start > end:
            return Response(status_code=416, headers={"Content-Range": f"bytes */{size}"})
        code = 206
        headers["Content-Range"] = f"bytes {start}-{end}/{size}"
    headers["Content-Length"] = str(end - start + 1)
    return StreamingResponse(store.iter_range(p.audio_key, start, end), status_code=code,
                             media_type="audio/mpeg", headers=headers)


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


@admin_router.post("/podcast-storage-check")
def podcast_storage_check():
    """Free check of the audio bucket: writes, reads and deletes one tiny throwaway object."""
    store = storage.get_storage()
    if store is None:
        return {"configured": False, "ok": False, "step": None, "detail": None}
    return {"configured": True, **storage.check(store)}
