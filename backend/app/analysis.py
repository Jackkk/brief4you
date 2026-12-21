"""Glue: YouTube link -> transcript -> Gemini -> shared analysis stored in the database."""
import logging
import time
from datetime import datetime, time as dtime, timezone
from typing import Optional

from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from . import gemini, usage
from .config import get_daily_analysis_limit, get_gemini_api_key, get_gemini_model, get_transcript_api_key
from .errors import AnalysisError
from .gemini import PromptSpec, generate_sections
from .models import STANDARD, AnalysisRun, Link, Prompt, User, VideoAnalysis, VideoTranscript, utcnow
from .schemas import MAX_TITLE_LENGTH
from .transcript import Transcript, fetch_transcript
from .users import is_admin

logger = logging.getLogger("uvicorn.error")


def enabled_prompts(db: Session) -> list:
    rows = db.scalars(select(Prompt).where(Prompt.enabled.is_(True)).order_by(Prompt.position, Prompt.id)).all()
    return [PromptSpec(id=p.id, title=p.title, instruction=p.instruction) for p in rows]


def _record_video_meta(db: Session, video_id: str, transcript: Transcript) -> None:
    from . import video_meta  # thumbnail/author/length come free with the transcript

    try:
        video_meta.record(db, video_id, thumbnail_url=transcript.thumbnail_url, author_name=transcript.author_name,
                          length_seconds=transcript.length_seconds)
    except Exception:  # only display information: never fail the analysis for it
        db.rollback()


def get_transcript(db: Session, video_id: str, user_id: Optional[str] = None) -> Transcript:
    """The stored transcript of this video, or download it from TranscriptAPI and store it."""
    saved = db.scalar(select(VideoTranscript).where(VideoTranscript.video_id == video_id))
    if saved is not None:
        return Transcript(text=saved.text, language=saved.language, video_title=saved.video_title,
                          length_seconds=saved.length_seconds)
    if not get_transcript_api_key():
        raise AnalysisError("TRANSCRIPT_API_KEY is not set on the server (Render → Environment).",
                            code="provider_not_configured")
    transcript = fetch_transcript(video_id)
    db.add(VideoTranscript(
        video_id=video_id,
        text=transcript.text,
        language=(transcript.language or None) and transcript.language[:20],
        video_title=(transcript.video_title or None) and transcript.video_title[:500],
        segments=transcript.segments,
        length_seconds=transcript.length_seconds,
    ))
    try:
        db.commit()  # saved right away: kept even if the Gemini step fails
    except IntegrityError:  # the same video was saved at the same moment by another request
        db.rollback()
    usage.record_usage(
        db, user_id=user_id, feature="transcript", provider="transcript_api",
        units_in=1, volume_seconds=transcript.length_seconds or 0,
    )
    _record_video_meta(db, video_id, transcript)
    return transcript


def get_timestamped_transcript(db: Session, video_id: str) -> Transcript:
    """Like get_transcript, but with timestamped segments.

    Transcripts saved before timestamps were requested are downloaded once more (1 credit) to add the
    segments; their saved text is kept unchanged. Raises AnalysisError (with a code).
    """
    saved = db.scalar(select(VideoTranscript).where(VideoTranscript.video_id == video_id))
    if saved is not None and saved.segments:
        return Transcript(text=saved.text, language=saved.language, video_title=saved.video_title,
                          segments=saved.segments, length_seconds=saved.length_seconds)
    if saved is None:
        return get_transcript(db, video_id)
    if not get_transcript_api_key():
        raise AnalysisError("TRANSCRIPT_API_KEY is not set on the server (Render → Environment).",
                            code="provider_not_configured")
    fresh = fetch_transcript(video_id)
    if fresh.segments:
        saved.segments = fresh.segments
    if fresh.length_seconds:
        saved.length_seconds = fresh.length_seconds
    db.commit()
    _record_video_meta(db, video_id, fresh)
    return Transcript(text=saved.text, language=saved.language, video_title=saved.video_title,
                      segments=saved.segments, length_seconds=saved.length_seconds)


def analyses_today(db: Session, user: User) -> int:
    start_of_day = datetime.combine(utcnow().date(), dtime.min, tzinfo=timezone.utc)
    return db.scalar(
        select(func.count()).select_from(AnalysisRun)
        .where(AnalysisRun.user_id == user.id, AnalysisRun.created_at >= start_of_day)
    ) or 0


def daily_limit(user: User) -> Optional[int]:
    """None = unlimited (admins, or DAILY_ANALYSIS_LIMIT=0)."""
    limit = get_daily_analysis_limit()
    return None if is_admin(user) or limit == 0 else limit


def _shared_row(db: Session, video_id: str, language: str) -> Optional[VideoAnalysis]:
    return db.scalar(select(VideoAnalysis).where(
        VideoAnalysis.video_id == video_id, VideoAnalysis.language == language, VideoAnalysis.prompt_set == STANDARD,
    ))


def _run(db: Session, link: Link, video_id: str, language: str, user_id: Optional[str] = None):
    """Transcript + Gemini. Returns (sections, error)."""
    started = time.monotonic()
    try:
        prompts = enabled_prompts(db)
        if not prompts:
            raise AnalysisError("No enabled prompts. An admin must enable at least one prompt on the Prompts page.")
        # Check the Gemini key first so we don't spend a transcript credit for nothing.
        if not get_gemini_api_key():
            raise AnalysisError("GEMINI_API_KEY is not set on the server (Render → Environment).")
        transcript = get_transcript(db, video_id, user_id=user_id)  # from the database if this video was already fetched
        transcript_seconds = time.monotonic() - started
        if not link.title and transcript.video_title:
            link.title = transcript.video_title.strip()[:MAX_TITLE_LENGTH] or None
        sections = generate_sections(transcript.text, transcript.video_title, prompts, language)
        out_chars = sum(len(s.get("content", "")) for s in sections)
        in_tok, out_tok = gemini.pop_last_usage(len(transcript.text), out_chars)
        usage.record_usage(
            db, user_id=user_id, feature="video_analysis", provider="gemini_llm", model=get_gemini_model(),
            units_in=in_tok, units_out=out_tok, volume_items=1, volume_seconds=transcript.length_seconds or 0,
        )
        logger.info(
            "Analysed video %s (%s): transcript %.1fs (%d chars), total %.1fs",
            video_id, language, transcript_seconds, len(transcript.text), time.monotonic() - started,
        )
        return sections, None
    except AnalysisError as exc:
        error = str(exc)
    except Exception:  # unexpected bug: keep the link, report a generic error
        logger.exception("Unexpected error while analysing video %s", video_id)
        error = "Unexpected server error during the analysis. Try again."
    logger.warning("Analysis of video %s (%s) failed: %s", video_id, language, error)
    return None, error


def _save(db: Session, video_id: str, language: str, sections, error) -> None:
    for attempt in range(2):
        row = _shared_row(db, video_id, language)
        if row is None:
            row = VideoAnalysis(video_id=video_id, language=language, prompt_set=STANDARD,
                                sections=[], generated_at=utcnow())
            db.add(row)
        row.status = "error" if error else "done"
        row.error = error
        if not error:
            row.model = get_gemini_model()
            row.sections = sections
            row.generated_at = utcnow()
        # On error the previous successful result (if any) is kept, so a failed re-run loses nothing.
        try:
            db.commit()
            return
        except IntegrityError:  # another request created the row at the same moment: update it instead
            db.rollback()
    raise RuntimeError("Could not save the analysis")


def ensure_analysis(db: Session, link: Link, user: User, force: bool = False) -> None:
    """Make sure the link's video has a standard analysis in the link's language.

    Reuses the shared analysis when it exists (instant, free). Otherwise checks the user's daily limit,
    then runs transcript + Gemini and stores the result for everyone. Never raises AnalysisError.
    """
    video_id = link.video_id
    if video_id is None:
        return
    if link.language is None:
        link.language = user.language
        db.commit()
    language = link.language
    existing = _shared_row(db, video_id, language)
    if existing is not None and existing.status == "done" and not force:
        usage.record_usage(
            db, user_id=user.id, feature="video_analysis", provider="gemini_llm", model=existing.model,
            volume_items=1, cached=True,
        )
        db.refresh(link)
        return

    limit = daily_limit(user)
    if limit is not None and analyses_today(db, user) >= limit:
        db.refresh(link)
        link.request_error = f"Daily limit of {limit} new analyses reached. Try again tomorrow."
        return

    db.add(AnalysisRun(user_id=user.id, video_id=video_id, language=language))
    db.commit()
    sections, error = _run(db, link, video_id, language, user_id=user.id)
    _save(db, video_id, language, sections, error)
    db.refresh(link)
