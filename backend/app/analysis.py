"""Glue: YouTube link -> transcript -> Gemini -> shared analysis stored in the database."""
import logging
import time
from datetime import datetime, time as dtime, timezone
from typing import Optional

from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from . import article, gemini, usage
from .config import get_daily_analysis_limit, get_gemini_api_key, get_gemini_model, get_transcript_api_key
from .errors import AnalysisError
from .gemini import PromptSpec, generate_sections
from .models import STANDARD, AnalysisRun, DocumentAnalysis, Link, Prompt, User, VideoAnalysis, VideoTranscript, WebAnalysis, WebArticle, utcnow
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


def has_done_analysis(db: Session, video_id: Optional[str], language: str) -> bool:
    """True when a shared video analysis already exists and succeeded (so ensure_analysis is instant)."""
    if not video_id:
        return False
    row = _shared_row(db, video_id, language)
    return row is not None and row.status == "done"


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
    if link.language is None or force:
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


# ---------- Web article extraction & shared analysis ----------


def get_web_analysis(db: Session, url: str, language: str) -> Optional[WebAnalysis]:
    uhash = article.url_hash(url)
    return db.scalar(select(WebAnalysis).where(
        WebAnalysis.url_hash == uhash,
        WebAnalysis.language == language,
        WebAnalysis.prompt_set == STANDARD,
    ))


def attach_web_analyses(db: Session, links, user_language: str = "en") -> None:
    """Populate in-memory `web_analysis_row` and cleaned `web_word_count` on ordinary web links."""
    web_links = [l for l in links if l.kind != "pdf" and not l.video_id]
    if not web_links:
        return
    hashes = {article.url_hash(l.url) for l in web_links}
    rows = db.scalars(select(WebAnalysis).where(
        WebAnalysis.url_hash.in_(hashes),
        WebAnalysis.prompt_set == STANDARD,
    )).all()
    by_key = {(r.url_hash, r.language): r for r in rows}
    by_hash = {}
    for r in rows:
        by_hash.setdefault(r.url_hash, r)
    art_rows = db.execute(
        select(WebArticle.url_hash, WebArticle.word_count).where(WebArticle.url_hash.in_(hashes))
    ).all()
    word_by_hash = {h: wc for h, wc in art_rows if wc is not None}
    for l in web_links:
        h = article.url_hash(l.url)
        preferred = l.language or user_language
        l.web_analysis_row = by_key.get((h, preferred)) or by_key.get((h, user_language)) or by_hash.get(h)
        l.web_word_count = word_by_hash.get(h)


def resolve_link_analysis(db: Session, link: Link, target_language: str) -> Optional[dict]:
    """Look up a cached analysis/translation for `link` in `target_language` (never mutates DB)."""
    if link.kind == "pdf" and link.document is not None:
        row = db.scalar(select(DocumentAnalysis).where(
            DocumentAnalysis.document_id == link.document.id,
            DocumentAnalysis.language == target_language,
            DocumentAnalysis.prompt_set == STANDARD,
            DocumentAnalysis.status == "done",
        ))
        if row and row.model:
            return {"model": row.model, "generated_at": row.generated_at,
                    "language": row.language, "sections": row.sections or []}
        if link.document.analysis_model and link.document.analysis_language == target_language:
            return link.document.analysis
        return None
    if link.video_id:
        row = _shared_row(db, link.video_id, target_language)
        if row and row.model and row.status == "done":
            return {"model": row.model, "generated_at": row.generated_at,
                    "language": row.language, "sections": row.sections or []}
        return None
    row = get_web_analysis(db, link.url, target_language)
    if row and row.model and row.status == "done":
        return {"model": row.model, "generated_at": row.generated_at,
                "language": row.language, "sections": row.sections or []}
    return None


def resolve_link_analyses(db: Session, links, target_language: str) -> dict:
    """Batch version of `resolve_link_analysis`: resolves cached analyses for all `links` in <= 3 queries."""
    resolved: dict = {}
    if not links:
        return resolved

    pdf_links = [l for l in links if l.kind == "pdf" and l.document is not None]
    yt_links = [l for l in links if l.kind != "pdf" and l.video_id]
    web_links = [l for l in links if l.kind != "pdf" and not l.video_id]

    if pdf_links:
        doc_ids = {l.document.id for l in pdf_links}
        doc_rows = db.scalars(select(DocumentAnalysis).where(
            DocumentAnalysis.document_id.in_(doc_ids),
            DocumentAnalysis.language == target_language,
            DocumentAnalysis.prompt_set == STANDARD,
            DocumentAnalysis.status == "done",
        )).all()
        by_doc = {r.document_id: r for r in doc_rows if r.model}
        for l in pdf_links:
            row = by_doc.get(l.document.id)
            if row is not None:
                resolved[l.id] = {"model": row.model, "generated_at": row.generated_at,
                                  "language": row.language, "sections": row.sections or []}
            elif l.document.analysis_model and l.document.analysis_language == target_language:
                resolved[l.id] = l.document.analysis

    if yt_links:
        video_ids = {l.video_id for l in yt_links}
        vid_rows = db.scalars(select(VideoAnalysis).where(
            VideoAnalysis.video_id.in_(video_ids),
            VideoAnalysis.language == target_language,
            VideoAnalysis.prompt_set == STANDARD,
            VideoAnalysis.status == "done",
        )).all()
        by_vid = {r.video_id: r for r in vid_rows if r.model}
        for l in yt_links:
            row = by_vid.get(l.video_id)
            if row is not None:
                resolved[l.id] = {"model": row.model, "generated_at": row.generated_at,
                                  "language": row.language, "sections": row.sections or []}

    if web_links:
        hashes = {article.url_hash(l.url) for l in web_links}
        web_rows = db.scalars(select(WebAnalysis).where(
            WebAnalysis.url_hash.in_(hashes),
            WebAnalysis.language == target_language,
            WebAnalysis.prompt_set == STANDARD,
            WebAnalysis.status == "done",
        )).all()
        by_hash = {r.url_hash: r for r in web_rows if r.model}
        for l in web_links:
            row = by_hash.get(article.url_hash(l.url))
            if row is not None:
                resolved[l.id] = {"model": row.model, "generated_at": row.generated_at,
                                  "language": row.language, "sections": row.sections or []}

    return resolved


def _source_analysis_for_translation(db: Session, link: Link) -> Optional[dict]:
    """Return the best existing saved analysis for `link` (any language) to translate from."""
    if link.kind == "pdf" and link.document is not None:
        if link.document.analysis_model and link.document.analysis_sections:
            return link.document.analysis
        row = db.scalars(select(DocumentAnalysis).where(
            DocumentAnalysis.document_id == link.document.id,
            DocumentAnalysis.prompt_set == STANDARD,
            DocumentAnalysis.status == "done",
        ).order_by(DocumentAnalysis.generated_at.desc()).limit(1)).first()
        if row and row.model:
            return {"model": row.model, "generated_at": row.generated_at,
                    "language": row.language, "sections": row.sections or []}
        return None
    if link.video_id:
        if link.shared_analysis and link.shared_analysis.model and link.shared_analysis.sections:
            return link.analysis
        row = db.scalars(select(VideoAnalysis).where(
            VideoAnalysis.video_id == link.video_id,
            VideoAnalysis.prompt_set == STANDARD,
            VideoAnalysis.status == "done",
        ).order_by(VideoAnalysis.generated_at.desc()).limit(1)).first()
        if row and row.model:
            return {"model": row.model, "generated_at": row.generated_at,
                    "language": row.language, "sections": row.sections or []}
        return None
    uhash = article.url_hash(link.url)
    row = db.scalars(select(WebAnalysis).where(
        WebAnalysis.url_hash == uhash,
        WebAnalysis.prompt_set == STANDARD,
        WebAnalysis.status == "done",
    ).order_by(WebAnalysis.generated_at.desc()).limit(1)).first()
    if row and row.model:
        return {"model": row.model, "generated_at": row.generated_at,
                "language": row.language, "sections": row.sections or []}
    return None


def translate_link_analysis(db: Session, link: Link, user: User, target_language: str) -> Optional[dict]:
    """Return the brief for `link` in `target_language`, translating and caching it if missing."""
    existing = resolve_link_analysis(db, link, target_language)
    if existing is not None:
        link.analysis_override = existing
        return existing
    source = _source_analysis_for_translation(db, link)
    if not source or not source.get("sections"):
        return None
    if not get_gemini_api_key():
        raise AnalysisError("GEMINI_API_KEY is not set on the server (Render → Environment).",
                            code="provider_not_configured")

    sections = gemini.translate_sections(source["sections"], target_language)
    in_chars = sum(len(s.get("content", "")) for s in source["sections"])
    out_chars = sum(len(s.get("content", "")) for s in sections)
    in_tok, out_tok = gemini.pop_last_usage(in_chars, out_chars)
    model_name = get_gemini_model()
    now = utcnow()
    usage.record_usage(
        db, user_id=user.id, feature="brief_translation", provider="gemini_llm",
        model=model_name, units_in=in_tok, units_out=out_tok, volume_items=1,
    )

    if link.kind == "pdf" and link.document is not None:
        row = db.scalar(select(DocumentAnalysis).where(
            DocumentAnalysis.document_id == link.document.id,
            DocumentAnalysis.language == target_language,
            DocumentAnalysis.prompt_set == STANDARD,
        ))
        if row is None:
            row = DocumentAnalysis(document_id=link.document.id, language=target_language, prompt_set=STANDARD)
            db.add(row)
        row.status = "done"
        row.error = None
        row.model = model_name
        row.origin = "translation"
        row.sections = sections
        row.generated_at = now
        db.commit()
    elif link.video_id:
        row = _shared_row(db, link.video_id, target_language)
        if row is None:
            row = VideoAnalysis(video_id=link.video_id, language=target_language, prompt_set=STANDARD,
                                sections=[], generated_at=now)
            db.add(row)
        row.status = "done"
        row.error = None
        row.model = model_name
        row.sections = sections
        row.generated_at = now
        db.commit()
    else:
        uhash = article.url_hash(link.url)
        row = get_web_analysis(db, link.url, target_language)
        if row is None:
            row = WebAnalysis(url_hash=uhash, language=target_language, prompt_set=STANDARD,
                              sections=[], generated_at=now)
            db.add(row)
        row.status = "done"
        row.error = None
        row.model = model_name
        row.sections = sections
        row.generated_at = now
        db.commit()

    result = {"model": model_name, "generated_at": now, "language": target_language, "sections": sections}
    link.analysis_override = result
    return result


def ensure_web_analysis(db: Session, link: Link, user: User, force: bool = False) -> None:
    """Fetch, cache, and analyze an ordinary web article URL with Gemini."""
    if link.kind == "pdf" or link.video_id:
        return
    language = user.language if (link.language is None or force) else link.language
    link.language = language
    uhash = article.url_hash(link.url)
    existing = get_web_analysis(db, link.url, language)
    if existing is not None and existing.status == "done" and not force:
        link.web_analysis_row = existing
        usage.record_usage(
            db, user_id=user.id, feature="web_analysis", provider="gemini_llm", model=existing.model,
            volume_items=1, cached=True,
        )
        return

    limit = daily_limit(user)
    if limit is not None and analyses_today(db, user) >= limit:
        link.request_error = f"Daily limit of {limit} new analyses reached. Try again tomorrow."
        return

    db.add(AnalysisRun(user_id=user.id, video_id=f"web:{uhash[:16]}", language=language))
    db.commit()

    sections = error = None
    try:
        prompts = enabled_prompts(db)
        if not prompts:
            raise AnalysisError("No enabled prompts. An admin must enable at least one prompt on the Prompts page.")
        if not get_gemini_api_key():
            raise AnalysisError("GEMINI_API_KEY is not set on the server (Render → Environment).")
        saved_art = db.scalar(select(WebArticle).where(WebArticle.url_hash == uhash))
        if saved_art is None or force:
            extracted = article.fetch_article(link.url)
            if saved_art is None:
                saved_art = WebArticle(
                    url_hash=uhash, url=link.url, title=extracted.title,
                    text=extracted.text, word_count=extracted.word_count,
                )
                db.add(saved_art)
            else:
                saved_art.title = extracted.title
                saved_art.text = extracted.text
                saved_art.word_count = extracted.word_count
                saved_art.fetched_at = utcnow()
            try:
                db.commit()
            except IntegrityError:
                db.rollback()
                saved_art = db.scalar(select(WebArticle).where(WebArticle.url_hash == uhash))
            art_title, art_text, art_words = extracted.title, extracted.text, extracted.word_count
        else:
            art_title, art_text = saved_art.title, saved_art.text
            art_words = saved_art.word_count if saved_art.word_count is not None else article.count_words(saved_art.text)
            if saved_art.word_count is None:
                saved_art.word_count = art_words
        link.web_word_count = art_words

        if not link.title and art_title:
            link.title = art_title.strip()[:MAX_TITLE_LENGTH] or None
        request_text, _ = gemini.build_document_request([art_text], link.title or art_title, prompts, language, page_count=1)
        sections = gemini.generate_document_sections(request_text, prompts)
        for s in sections:
            s["title"] = gemini.localize_section_title(s.get("title", ""), language)
        out_chars = sum(len(s.get("content", "")) for s in sections)
        in_tok, out_tok = gemini.pop_last_usage(len(request_text), out_chars)
        usage.record_usage(
            db, user_id=user.id, feature="web_analysis", provider="gemini_llm", model=get_gemini_model(),
            units_in=in_tok, units_out=out_tok, volume_items=1,
        )
    except AnalysisError as exc:
        error = str(exc)
    except Exception:
        logger.exception("Unexpected error while analysing web link %s", link.id)
        error = "Unexpected server error during the analysis. Try again."

    row = get_web_analysis(db, link.url, language)
    if row is None:
        row = WebAnalysis(url_hash=uhash, language=language, prompt_set=STANDARD, sections=[], generated_at=utcnow())
        db.add(row)
    row.status = "error" if error else "done"
    row.error = error
    if not error:
        row.model = get_gemini_model()
        row.sections = sections
        row.generated_at = utcnow()
    db.commit()
    db.refresh(link)
    link.web_analysis_row = row
