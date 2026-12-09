"""Glue: YouTube link -> transcript -> Gemini -> stored in the database."""
import logging
import time

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .config import get_gemini_api_key, get_gemini_model, get_transcript_api_key
from .errors import AnalysisError
from .gemini import PromptSpec, generate_sections
from .models import Link, LinkAnalysis, Prompt, VideoTranscript, utcnow
from .schemas import MAX_TITLE_LENGTH
from .transcript import Transcript, fetch_transcript
from .youtube import youtube_video_id

logger = logging.getLogger("uvicorn.error")


def enabled_prompts(db: Session) -> list:
    rows = db.scalars(select(Prompt).where(Prompt.enabled.is_(True)).order_by(Prompt.position, Prompt.id)).all()
    return [PromptSpec(id=p.id, title=p.title, instruction=p.instruction) for p in rows]


def get_transcript(db: Session, video_id: str) -> Transcript:
    """The stored transcript of this video, or download it from TranscriptAPI and store it."""
    saved = db.scalar(select(VideoTranscript).where(VideoTranscript.video_id == video_id))
    if saved is not None:
        return Transcript(text=saved.text, language=saved.language, video_title=saved.video_title)
    if not get_transcript_api_key():
        raise AnalysisError("TRANSCRIPT_API_KEY is not set on the server (Render → Environment).")
    transcript = fetch_transcript(video_id)
    db.add(VideoTranscript(
        video_id=video_id,
        text=transcript.text,
        language=(transcript.language or None) and transcript.language[:20],
        video_title=(transcript.video_title or None) and transcript.video_title[:500],
    ))
    try:
        db.commit()  # saved right away: kept even if the Gemini step fails
    except IntegrityError:  # the same video was saved at the same moment by another request
        db.rollback()
    return transcript


def analyze_link(db: Session, link: Link) -> None:
    """Analyse a YouTube link and save the result (status "done" or "error"). Never raises AnalysisError."""
    started = time.monotonic()
    sections, error = None, None
    try:
        video_id = youtube_video_id(link.url)
        if video_id is None:
            raise AnalysisError("This link is not a YouTube video.")
        prompts = enabled_prompts(db)
        if not prompts:
            raise AnalysisError("No enabled prompts. Enable at least one prompt on the Prompts page.")
        # Check the Gemini key first so we don't spend a transcript credit for nothing.
        if not get_gemini_api_key():
            raise AnalysisError("GEMINI_API_KEY is not set on the server (Render → Environment).")

        transcript = get_transcript(db, video_id)  # from the database if this video was already fetched
        transcript_seconds = time.monotonic() - started
        if not link.title and transcript.video_title:
            link.title = transcript.video_title.strip()[:MAX_TITLE_LENGTH] or None
        sections = generate_sections(transcript.text, transcript.video_title, prompts)
        logger.info(
            "Analysed link %s: transcript %.1fs (%d chars), total %.1fs",
            link.id, transcript_seconds, len(transcript.text), time.monotonic() - started,
        )
    except AnalysisError as exc:
        error = str(exc)
    except Exception:  # unexpected bug: keep the link, report a generic error
        logger.exception("Unexpected error while analysing link %s", link.id)
        error = "Unexpected server error during the analysis. Try Re-analyze."
    if error:
        logger.warning("Analysis of link %s failed: %s", link.id, error)

    row = link.analysis_row or LinkAnalysis()
    row.status = "error" if error else "done"
    row.error = error
    if not error:
        row.model = get_gemini_model()
        row.sections = sections
        row.generated_at = utcnow()
    elif row.generated_at is None:
        row.sections = []
        row.generated_at = utcnow()
    # On error the previous successful result (if any) is kept, so a failed Re-analyze loses nothing.
    link.analysis_row = row
    db.commit()
    db.refresh(link)
