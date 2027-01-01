"""Background podcast jobs: script -> audio chunks -> one MP3. The state lives in the database.

- Jobs run in background threads of the web server (no paid worker needed). On Render's free plan the
  server can restart or sleep: a job that was running then becomes `error / interrupted` and the user
  presses Retry. Every finished chunk is already stored, so it is never requested (or paid) again.
- Only clear refusals ("busy, try later": HTTP 503/429, nothing billed) are retried automatically, twice,
  after a short pause. If a paid call was in flight when it failed without an answer, it is never re-sent
  automatically: its maximum cost is counted in the budget and the retry needs the user's confirmation.
- Each worker owns its job through `run_token`: if the job was marked interrupted meanwhile, the old
  worker's writes are refused.
"""
import logging
import queue
import threading
import time
import uuid
from datetime import timedelta
from typing import Optional

from sqlalchemy import select, update
from sqlalchemy.orm import Session

from . import budget, events, podcast_costs, podcast_script, podcast_voice, storage, tts, usage as usage_log
from .audio import pcm_to_mp3
from .config import get_podcast_max_concurrent, get_podcast_worker_mode
from .database import SessionLocal
from .models import Podcast, PodcastChunk, StorageOrphan, utcnow
from .podcast_messages import JobError

log = logging.getLogger("uvicorn.error")

HEARTBEAT_SECONDS = 20
STALE_AFTER = timedelta(seconds=120)
SWEEP_SECONDS = 60
# Pauses before re-sending a request the provider clearly refused because it was busy (never billed).
BUSY_RETRY_DELAYS = (3, 10)
BUSY_CODES = {"provider_unavailable", "provider_rate_limited"}


def _call_with_busy_retry(call):
    for delay in (*BUSY_RETRY_DELAYS, None):
        try:
            return call()
        except JobError as exc:
            if exc.uncertain or exc.code not in BUSY_CODES or delay is None:
                raise
            time.sleep(delay)


class LostJob(Exception):
    """This worker no longer owns the job (it was marked interrupted or deleted)."""


_queue: "queue.Queue[int]" = queue.Queue()
_submitted: set = set()
_tokens: set = set()  # run tokens of jobs running in this process
_lock = threading.Lock()
_started = False
_stop = threading.Event()


# ---------- Small helpers ----------

def _owned(db: Session, podcast_id: int, token: str) -> Podcast:
    """Locks the row and checks this worker still owns it."""
    p = db.scalars(select(Podcast).where(Podcast.id == podcast_id).with_for_update()).first()
    if p is None or p.run_token != token or p.status != "running":
        raise LostJob()
    return p


def _settle_step(db: Session, p: Podcast, step_max: int, charge: int, usage: Optional[int], uncertain: bool) -> None:
    """A paid step is over: its maximum leaves the reservation, its (estimated) charge is counted."""
    release = min(step_max, p.reserved_micros)
    budget.settle(db, p.budget_month, release, charge)
    p.reserved_micros -= release
    p.charged_micros += charge
    if usage is not None:
        p.usage_micros = (p.usage_micros or 0) + usage
    if uncertain:
        p.uncertain = True
    p.in_flight_micros = 0


def _release_all(db: Session, p: Podcast) -> None:
    if p.reserved_micros and p.budget_month:
        budget.settle(db, p.budget_month, p.reserved_micros, 0)
    p.reserved_micros = 0


def _fail(db: Session, p: Podcast, code: str, may_recharge: bool = False, detail: Optional[str] = None) -> None:
    _release_all(db, p)
    p.status = "error"
    p.error_code = code
    p.error_detail = detail[:300] if detail else None
    p.may_recharge = may_recharge
    p.run_token = None
    p.in_flight_micros = 0
    p.updated_at = utcnow()


def _abandon(db: Session, p: Podcast, code: str = "interrupted") -> None:
    """The job stopped without an answer for the call in flight: count that call at its maximum."""
    in_flight = p.in_flight_micros or 0
    if in_flight:
        _settle_step(db, p, in_flight, in_flight, None, uncertain=True)
    _fail(db, p, code, may_recharge=bool(in_flight))


def record_orphan(db: Session, prefix: str) -> None:
    db.add(StorageOrphan(prefix=prefix))


def delete_files(prefix: str) -> bool:
    store = storage.get_storage()
    if store is None:
        return False
    try:
        store.delete_prefix(prefix)
        return True
    except storage.StorageError:
        return False


# ---------- The job ----------

def _heartbeat(podcast_id: int, token: str, done: threading.Event) -> None:
    while not done.wait(HEARTBEAT_SECONDS):
        with SessionLocal() as db:
            db.execute(update(Podcast).where(Podcast.id == podcast_id, Podcast.run_token == token)
                       .values(heartbeat_at=utcnow()))
            db.commit()


def _claim(podcast_id: int) -> Optional[tuple]:
    token = str(uuid.uuid4())
    with SessionLocal() as db:
        result = db.execute(
            update(Podcast).where(Podcast.id == podcast_id, Podcast.status == "queued")
            .values(status="running", run_token=token, heartbeat_at=utcnow(), updated_at=utcnow())
            .execution_options(synchronize_session=False))
        db.commit()
        if result.rowcount != 1:
            return None
        user_id = db.scalar(select(Podcast.user_id).where(Podcast.id == podcast_id))
    return (token, user_id)


def process(podcast_id: int) -> None:
    claimed = _claim(podcast_id)
    if claimed is None:
        return
    token, user_id = claimed
    if user_id:
        events.notify(user_id, "podcasts")
    _tokens.add(token)
    done = threading.Event()
    beat = threading.Thread(target=_heartbeat, args=(podcast_id, token, done), daemon=True)
    beat.start()
    try:
        _run(podcast_id, token)
    except LostJob:
        pass
    except Exception as exc:  # noqa: BLE001 - never log script/transcript content
        log.error("podcast %s failed: %s", podcast_id, type(exc).__name__)
        with SessionLocal() as db:
            try:
                p = _owned(db, podcast_id, token)
                _abandon(db, p, "internal_error")
                db.commit()
            except LostJob:
                pass
    finally:
        done.set()
        _tokens.discard(token)
        if user_id:
            events.notify(user_id, "podcasts")


def _run(podcast_id: int, token: str) -> None:
    store = storage.get_storage()
    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        if store is None:
            _fail(db, p, "storage_failed")
            db.commit()
            return
        needs_script = p.script is None
        prefix = p.storage_prefix

    # Check the bucket before paying for anything: otherwise paid audio could be lost for want of a place to save it.
    probe = storage.check(store, f"{prefix}/probe")
    if not probe["ok"]:
        detail = f"storage_{probe['step']}:{probe['detail']}"
        log.error("podcast %s storage check failed: %s", podcast_id, detail)
        with SessionLocal() as db:
            p = _owned(db, podcast_id, token)
            _fail(db, p, "storage_failed", detail=detail)
            db.commit()
        return

    if needs_script and not _script_step(podcast_id, token):
        return

    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        chunks = p.script["chunks"]
        done_indexes = {c.index for c in p.chunks}
        provider, model, style, language = p.provider, p.model, p.style, p.language
        voices = podcast_voice.for_podcast(p)
        p.stage = "audio"
        p.total_chunks = len(chunks)
        p.completed_chunks = len(done_indexes)
        p.updated_at = utcnow()
        db.commit()

    for index, segments in enumerate(chunks):
        if index in done_indexes:
            continue
        if not _chunk_step(podcast_id, token, store, prefix, index, segments, provider, model, style, language,
                           voices):
            return

    _assemble(podcast_id, token, store)


def _script_step(podcast_id: int, token: str) -> bool:
    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        info = dict(p.length_info or {})
        wpm = info.get("words_per_minute") or podcast_script.WORDS_PER_MINUTE
        is_topic = info.get("mode") == "topic"
        use_search = bool(is_topic and info.get("use_search"))
        if is_topic:
            request = podcast_script.build_topic_request(p.source_material or "", p.style, p.duration_minutes,
                                                         p.language, wpm, use_search=use_search,
                                                         admin_prefix=p.prompt_snapshot or "")
        else:
            request = podcast_script.build_request(p.project_name, p.style, p.duration_minutes, p.language,
                                                   p.prompt_snapshot, p.source_material or "", wpm)
        max_out = podcast_script.script_max_output_tokens(p.duration_minutes, wpm)
        step_max = podcast_costs.script_step_max(p.script_model, len(request), max_out) or p.reserved_micros
        model = p.script_model
        topic_text = p.source_material or ""
        topic_prefix = p.prompt_snapshot or ""
        p_style, p_duration, p_language = p.style, p.duration_minutes, p.language
        min_segments = podcast_script.segment_plan(p.style, p.duration_minutes, wpm)[0]
        target_words = podcast_script.target_words(p.duration_minutes, wpm)
        wanted_words = podcast_script.min_words(p.duration_minutes, wpm)
        # Podcasts made before length planning had no extension in their reservation: never extend them.
        can_extend = p.length_info is not None
        p.stage = "script"
        p.in_flight_micros = step_max
        p.updated_at = utcnow()
        db.commit()

    search_fallback = False
    try:
        if is_topic or use_search:
            result = _call_with_busy_retry(
                lambda: podcast_script.write_script(model, request, max_out, min_segments,
                                                    is_topic=is_topic, use_search=use_search))
        else:
            result = _call_with_busy_retry(lambda: podcast_script.write_script(model, request, max_out, min_segments))
        error = None
    except JobError as exc:
        if is_topic and use_search and not exc.uncertain and exc.code in BUSY_CODES:
            # Search grounding hit a quota/rate limit (429/503, nothing billed): retry without web search.
            log.warning("podcast %s search grounding unavailable (%s); falling back to knowledge mode",
                        podcast_id, exc.code)
            search_fallback = True
            use_search = False
            fallback_request = podcast_script.build_topic_request(
                topic_text, p_style, p_duration, p_language, wpm, use_search=False,
                admin_prefix=topic_prefix)
            request = fallback_request
            try:
                result = _call_with_busy_retry(
                    lambda: podcast_script.write_script(model, fallback_request, max_out, min_segments,
                                                        is_topic=True, use_search=False))
                error = None
            except JobError as fallback_exc:
                result, error = None, fallback_exc
        else:
            result, error = None, exc

    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        if error is not None:
            charge = step_max if error.uncertain else 0
            _settle_step(db, p, step_max, charge, None, error.uncertain)
            _fail(db, p, error.code, may_recharge=error.uncertain)
            db.commit()
            return False
        usage = podcast_costs.script_usage(model, result.input_tokens, result.output_tokens)
        charge = usage if usage is not None else step_max
        _settle_step(db, p, step_max, charge, usage, False)
        usage_log.record_usage(
            db, user_id=p.user_id, feature="podcast_script", provider="gemini_llm", model=model,
            units_in=result.input_tokens or 0, units_out=result.output_tokens or 0,
            volume_items=1, cost_micros=charge,
        )
        try:
            script = podcast_script.parse_script(result.raw, p.style, p.language)
        except JobError as exc:
            _fail(db, p, exc.code)
            db.commit()
            return False
        words = podcast_script.word_count(script["segments"])
        extend = can_extend and words < podcast_script.EXTEND_BELOW * target_words
        info.update(first_words=words, script_words=words, expansion="pending" if extend else "not_needed")
        if search_fallback:
            info["use_search"] = False
            info["search_fallback"] = True
            updated_sources = []
            for s in p.sources or []:
                if s.get("source_kind") == "topic" or s.get("type") == "topic":
                    updated_sources.append({**s, "search_grounded": False, "search_fallback": True})
                else:
                    updated_sources.append(s)
            p.sources = updated_sources
        # The first script is saved now: if the server stops during the extension, a retry goes on with it.
        p.script = script
        p.length_info = info
        if not is_topic:
            p.title = script["title"] or p.title
        p.updated_at = utcnow()
        db.commit()
    log.info("podcast %s script: %s words for a target of %s", podcast_id, words, target_words)

    if extend:
        _extend_step(podcast_id, token, request, script, model, max_out, min_segments, wanted_words,
                     is_topic=is_topic, use_search=use_search)
    return _reserve_audio(podcast_id, token)


def _extend_step(podcast_id, token, request, script, model, max_out, min_segments, wanted_words,
                 is_topic: bool = False, use_search: bool = False) -> None:
    """At most ONE extra call when the script is too short. Its failure never fails the podcast."""
    ext_request = podcast_script.build_extend_request(request, script, wanted_words, is_topic=is_topic)
    step_max = podcast_costs.script_step_max(model, len(ext_request), max_out)
    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        if step_max is None or step_max > p.reserved_micros:  # never spend beyond what was reserved
            info = dict(p.length_info)
            info["expansion"] = "failed"
            p.length_info = info
            db.commit()
            return
        p.in_flight_micros = step_max
        db.commit()

    try:
        if is_topic or use_search:
            result = _call_with_busy_retry(
                lambda: podcast_script.write_script(model, ext_request, max_out, min_segments,
                                                    is_topic=is_topic, use_search=use_search))
        else:
            result = _call_with_busy_retry(lambda: podcast_script.write_script(model, ext_request, max_out, min_segments))
        error = None
    except JobError as exc:
        result, error = None, exc

    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        info = dict(p.length_info)
        info["expansion"] = "failed"
        if error is not None:
            _settle_step(db, p, step_max, step_max if error.uncertain else 0, None, error.uncertain)
        else:
            usage = podcast_costs.script_usage(model, result.input_tokens, result.output_tokens)
            _settle_step(db, p, step_max, usage if usage is not None else step_max, usage, False)
            try:
                longer = podcast_script.parse_script(result.raw, p.style, p.language)
            except JobError:
                longer = None
            if longer is not None:
                info["expansion"] = "done"
                words = podcast_script.word_count(longer["segments"])
                if words > info.get("first_words", 0):
                    longer["title"] = longer["title"] or p.script.get("title", "")
                    p.script = longer
                    if not is_topic:
                        p.title = longer["title"] or p.title
                    info["script_words"] = words
        p.length_info = info
        p.updated_at = utcnow()
        db.commit()
    log.info("podcast %s extension: %s", podcast_id, info["expansion"])


def _reserve_audio(podcast_id: int, token: str) -> bool:
    """The exact text is known: adjust the audio reservation to its exact maximum."""
    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        p.source_material = None  # no longer needed; can be long
        p.total_chunks = len(p.script["chunks"])
        needed = podcast_costs.audio_remaining_max(p.provider, p.model, p.style, p.script["chunks"], set(),
                                                   podcast_voice.for_podcast(p))
        if needed is None:
            _fail(db, p, "internal_error")
            db.commit()
            return False
        if needed > p.reserved_micros:
            if not budget.reserve(db, p.budget_month, needed - p.reserved_micros):
                _fail(db, p, "budget_exhausted")
                db.commit()
                return False
        else:
            budget.settle(db, p.budget_month, p.reserved_micros - needed, 0)
        p.reserved_micros = needed
        p.estimated_max_micros = p.charged_micros + needed
        p.updated_at = utcnow()
        db.commit()
    return True


def _chunk_step(podcast_id, token, store, prefix, index, segments, provider, model, style, language, voices) -> bool:
    step_max = podcast_costs.chunk_max(provider, model, segments, style, voices)
    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        if step_max is None:  # the price disappeared (setting removed): never spend without an estimate
            _fail(db, p, "internal_error")
            db.commit()
            return False
        p.in_flight_micros = step_max
        p.updated_at = utcnow()
        db.commit()

    error = None
    try:
        if provider == "fish":
            speech = _call_with_busy_retry(lambda: tts.fish_speech(model, segments, style, language, voices))
        else:
            speech = _call_with_busy_retry(lambda: tts.gemini_speech(model, segments, style, language, voices))
    except JobError as exc:
        speech, error = None, exc

    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        if error is not None:
            _settle_step(db, p, step_max, step_max if error.uncertain else 0, None, error.uncertain)
            _fail(db, p, error.code, may_recharge=error.uncertain)
            db.commit()
            return False
        usage = podcast_costs.chunk_usage(provider, model, segments, style, voices, speech.input_tokens,
                                          speech.output_tokens)
        chunk_charge = usage if usage is not None else step_max
        _settle_step(db, p, step_max, chunk_charge, usage, False)
        db.commit()

    # Paid and counted. If saving fails now, a retry has to request (and pay) this chunk again.
    key = f"{prefix}/chunks/{index:03d}.mp3"
    code, detail = None, None
    try:
        mp3, seconds = pcm_to_mp3(speech.pcm, speech.rate)
    except Exception as exc:  # noqa: BLE001
        code, detail = "internal_error", f"encode:{type(exc).__name__}"
    if code is None:
        try:
            store.put(key, mp3, "audio/mpeg")
        except storage.StorageError as exc:
            code, detail = "storage_failed", f"storage_write:{exc.code}"
        except Exception as exc:  # noqa: BLE001
            code, detail = "storage_failed", f"storage_write:{type(exc).__name__}"
    if code is not None:
        log.error("podcast %s chunk %s not saved: %s", podcast_id, index, detail)
        with SessionLocal() as db:
            p = _owned(db, podcast_id, token)
            _fail(db, p, code, may_recharge=True, detail=detail)
            db.commit()
        return False

    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        db.add(PodcastChunk(podcast_id=p.id, index=index, key=key, size=len(mp3), seconds=seconds))
        p.completed_chunks += 1
        p.updated_at = utcnow()
        db.commit()
        tts_provider = "fish_tts" if provider == "fish" else "gemini_tts"
        units_in = sum(len(s.get("text", "").encode("utf-8")) for s in segments) if provider == "fish" else (speech.input_tokens or 0)
        units_out = 0 if provider == "fish" else (speech.output_tokens or 0)
        usage_log.record_usage(
            db, user_id=p.user_id, feature="podcast_tts", provider=tts_provider, model=model,
            units_in=units_in, units_out=units_out, volume_seconds=int(round(seconds)),
            cost_micros=chunk_charge,
        )
    return True


def _assemble(podcast_id: int, token: str, store) -> None:
    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        p.stage = "assembling"
        p.updated_at = utcnow()
        chunk_keys = [(c.key, c.seconds) for c in p.chunks]
        prefix = p.storage_prefix
        db.commit()
    key = f"{prefix}/audio-{token[:8]}.mp3"
    try:
        data = b"".join(store.get(k) for k, _ in chunk_keys)  # constant-bitrate MP3 frames join cleanly
        store.put(key, data, "audio/mpeg")
    except Exception as exc:  # noqa: BLE001
        detail = f"storage_assemble:{exc.code if isinstance(exc, storage.StorageError) else type(exc).__name__}"
        log.error("podcast %s not assembled: %s", podcast_id, detail)
        with SessionLocal() as db:
            p = _owned(db, podcast_id, token)
            _fail(db, p, "storage_failed", detail=detail)  # chunks are kept: retry costs nothing
            db.commit()
        return
    with SessionLocal() as db:
        p = _owned(db, podcast_id, token)
        p.audio_key = key
        p.audio_size = len(data)
        p.audio_duration = round(sum(seconds for _, seconds in chunk_keys), 1)
        p.status = "done"
        p.stage = "done"
        p.error_code = None
        p.may_recharge = False
        p.completed_at = utcnow()
        p.updated_at = utcnow()
        p.run_token = None
        _release_all(db, p)
        p.chunks.clear()
        db.commit()
        # The chunks are no longer needed; if deleting them fails, the sweeper tries again later.
        if not delete_files(f"{prefix}/chunks"):
            record_orphan(db, f"{prefix}/chunks")
            db.commit()


# ---------- Queue, recovery and shutdown ----------

def submit(podcast_id: int) -> None:
    mode = get_podcast_worker_mode()
    if mode == "inline":
        process(podcast_id)
        return
    if mode == "off":
        return
    start()
    with _lock:
        if podcast_id in _submitted:
            return
        _submitted.add(podcast_id)
    _queue.put(podcast_id)


def _worker() -> None:
    while not _stop.is_set():
        try:
            podcast_id = _queue.get(timeout=1)
        except queue.Empty:
            continue
        try:
            process(podcast_id)
        finally:
            with _lock:
                _submitted.discard(podcast_id)


def recover() -> None:
    """Running jobs whose worker stopped (no heartbeat) become interrupted; queued jobs are resubmitted;
    files whose deletion failed are deleted again."""
    with SessionLocal() as db:
        stale = db.scalars(select(Podcast).where(
            Podcast.status == "running", Podcast.heartbeat_at < utcnow() - STALE_AFTER).with_for_update()).all()
        abandoned_users = set()
        for p in stale:
            if p.run_token not in _tokens:
                _abandon(db, p)
                abandoned_users.add(p.user_id)
        db.commit()
        for uid in abandoned_users:
            events.notify(uid, "podcasts")
        queued = db.scalars(select(Podcast.id).where(Podcast.status == "queued").order_by(Podcast.id)).all()
        orphans = db.scalars(select(StorageOrphan).limit(50)).all()
        for orphan in orphans:
            if delete_files(orphan.prefix):
                db.delete(orphan)
        db.commit()
    if get_podcast_worker_mode() == "thread":
        for podcast_id in queued:
            submit(podcast_id)


def _sweeper() -> None:
    while not _stop.wait(SWEEP_SECONDS):
        try:
            recover()
        except Exception as exc:  # noqa: BLE001
            log.error("podcast sweeper: %s", type(exc).__name__)


def start() -> None:
    global _started
    with _lock:
        if _started or get_podcast_worker_mode() != "thread":
            return
        _started = True
        _stop.clear()
    for _ in range(get_podcast_max_concurrent()):
        threading.Thread(target=_worker, daemon=True, name="podcast-worker").start()
    threading.Thread(target=_sweeper, daemon=True, name="podcast-sweeper").start()


def shutdown() -> None:
    """The server is stopping: jobs running here can't finish, mark them interrupted now."""
    global _started
    _stop.set()
    _started = False
    if not _tokens:
        return
    with SessionLocal() as db:
        running = db.scalars(select(Podcast).where(Podcast.run_token.in_(list(_tokens))).with_for_update()).all()
        for p in running:
            _abandon(db, p)
        db.commit()
