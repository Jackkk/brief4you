"""PDF documents: import (device upload or public URL), private storage, analysis and file cleanup.

A PDF is a normal library item (a Link with kind "pdf") plus a Document row. The file lives in the private
bucket; its extracted text and its analysis live in the database. Everything belongs to one user: nothing is
shared or de-duplicated across users.
"""
import hashlib
import logging
import re
import time
import unicodedata
import uuid
from typing import List, Optional, Tuple

from sqlalchemy import select
from sqlalchemy.orm import Session

from . import gemini, podcast_worker, storage, usage
from . import projects as proj
from .analysis import analyses_today, daily_limit, enabled_prompts
from .config import (get_gemini_api_key, get_gemini_model, get_pdf_max_pages,
                     get_pdf_scan_max_bytes, get_pdf_scan_max_pages)
from .errors import AnalysisError
from .models import STANDARD, AnalysisRun, Document, DocumentAnalysis, Link, Project, User, utcnow
from .pdf_extract import PdfError, extract, pages_to_markdown
from .podcast_messages import ApiError, message
from .schemas import MAX_TITLE_LENGTH

logger = logging.getLogger("uvicorn.error")

PDF_SIGNATURE = b"%PDF-"
SIGNATURE_WINDOW = 1024
MAX_FILENAME = 150


def sanitize_filename(name: Optional[str]) -> str:
    """A safe display / download name that always ends with .pdf."""
    name = unicodedata.normalize("NFKC", name or "")
    name = re.split(r"[/\\]", name)[-1]  # no folders
    name = re.sub(r"[\x00-\x1f\x7f\"'`<>|:*?;%]", "", name)
    name = re.sub(r"\s+", " ", name).strip(" .")
    stem = re.sub(r"\.pdf$", "", name, flags=re.IGNORECASE).strip(" .")
    stem = stem[: MAX_FILENAME - 4].rstrip(" .") or "document"
    return f"{stem}.pdf"


def looks_like_pdf(data: bytes) -> bool:
    return PDF_SIGNATURE in data[:SIGNATURE_WINDOW]


def _title(title: Optional[str], extracted: Optional[str], filename: str) -> str:
    value = (title or extracted or filename[:-4] or "PDF").strip()
    return value[:MAX_TITLE_LENGTH]


def import_pdf(db: Session, user: User, data: bytes, filename: Optional[str], title: Optional[str],
               source_url: Optional[str], projects: List[Project]) -> Tuple[Link, bool]:
    """Store and register a PDF. Returns (link, created). Raises ApiError (nothing is kept on error).

    The caller has already checked the size and that the projects belong to the user.
    """
    lang = user.language
    if not looks_like_pdf(data):
        raise ApiError(422 if source_url else 415, "url_not_pdf" if source_url else "not_pdf", lang)
    digest = hashlib.sha256(data).hexdigest()

    # The same user imported the very same file before: reuse it (never another user's file).
    existing = db.scalars(select(Document).where(Document.user_id == user.id, Document.sha256 == digest)
                          .order_by(Document.id).limit(1)).first()
    if existing is not None:
        proj.add_link_to_projects(db, existing.link, projects)
        db.refresh(existing.link)
        return existing.link, False

    store = storage.get_storage()
    if store is None:
        raise ApiError(503, "storage_not_configured", lang, message_key="doc_storage_not_configured")
    try:
        extraction = extract(data, get_pdf_max_pages())
    except PdfError as exc:
        raise ApiError(422, exc.code, lang) from None

    name = sanitize_filename(filename)
    key = f"documents/{uuid.uuid4().hex}/document.pdf"
    try:
        store.put(key, data, "application/pdf")
    except Exception as exc:  # noqa: BLE001 - StorageError or a connection error: nothing was saved
        logger.warning("PDF upload to storage failed: %s", getattr(exc, "code", type(exc).__name__))
        raise ApiError(503, "storage_failed", lang, message_key="doc_storage_failed") from None

    try:
        link = Link(kind="pdf", user_id=user.id, title=_title(title, extraction.title, name), language=lang)
        link.url = source_url or "/api/links/0/document"
        initial_md = extraction.markdown or None
        initial_words = len((initial_md or extraction.text).split()) if (initial_md or extraction.text) else 0
        link.document = Document(
            user_id=user.id, filename=name, source_url=source_url, storage_key=key, size_bytes=len(data),
            sha256=digest, page_count=extraction.page_count, pages_read=extraction.pages_read,
            pages_without_text=extraction.pages_without_text, text=extraction.text,
            text_chars=len(extraction.text), word_count=initial_words,
            markdown_text=None if extraction.has_images else initial_md,
            has_images=extraction.has_images, text_truncated=extraction.text_truncated,
        )
        db.add(link)
        db.flush()
        if not source_url:
            link.url = f"/api/links/{link.id}/document"
        db.commit()
    except Exception:
        db.rollback()
        _discard(db, key)
        raise
    logger.info("Imported PDF link %s: %d pages, %d without text, %d bytes",
                link.id, extraction.page_count, extraction.pages_without_text, len(data))
    proj.add_link_to_projects(db, link, projects)
    db.refresh(link)
    return link, True


def _discard(db: Session, key: str) -> None:
    """The database refused the new document: remove its file, or remember to remove it later."""
    prefix = key.rsplit("/", 1)[0]
    if podcast_worker.delete_files(prefix):
        return
    try:
        podcast_worker.record_orphan(db, prefix)
        db.commit()
    except Exception:  # noqa: BLE001 - database down: nothing more can be done now
        db.rollback()
        logger.error("Could not delete or record the stored file of a failed PDF import")


def delete_files_later_if_needed(db: Session, prefix: str) -> None:
    """After the rows are deleted: delete the stored PDF; if that fails, the startup sweeper retries."""
    if podcast_worker.delete_files(prefix):
        return
    podcast_worker.record_orphan(db, prefix)
    db.commit()


# ---------- Analysis ----------


def analysis_plan(doc: Document) -> Tuple[str, Optional[str], dict]:
    """How to read this PDF: ("text" | "pages" | "error", error_code, error_params)."""
    if doc.text_layer == "full":
        return "text", None, {}
    max_pages, max_bytes = get_pdf_scan_max_pages(), get_pdf_scan_max_bytes()
    if max_pages > 0 and max_bytes > 0 and doc.page_count <= max_pages and doc.size_bytes <= max_bytes:
        return "pages", None, {}
    if doc.text_layer == "partial":
        return "text", None, {}  # the image pages are left out, and that is reported
    if max_pages <= 0 or max_bytes <= 0:
        return "error", "pdf_scan_disabled", {}
    return "error", "pdf_scan_too_long", {
        "pages": doc.page_count, "mb": round(doc.size_bytes / 1_048_576, 1),
        "max_pages": max_pages, "max_mb": round(max_bytes / 1_048_576)}


def analyze_document(db: Session, link: Link, user: User) -> None:
    """Analyse the user's PDF with the enabled prompts, in the user's language. Never raises AnalysisError.

    A failed run keeps the previous good result. Each Gemini call counts toward the daily analysis limit.
    """
    doc = link.document
    language = user.language
    limit = daily_limit(user)
    if limit is not None and analyses_today(db, user) >= limit:
        link.request_error = f"Daily limit of {limit} new analyses reached. Try again tomorrow."
        return

    mode, error_code, params = analysis_plan(doc)
    sections = error = None
    shortened = False
    not_covered = 0
    started = time.monotonic()
    try:
        prompts = enabled_prompts(db)
        if not prompts:
            raise AnalysisError("No enabled prompts. An admin must enable at least one prompt on the Prompts page.")
        if not get_gemini_api_key():
            raise AnalysisError("GEMINI_API_KEY is not set on the server (Render → Environment).")
        if mode == "error":
            raise AnalysisError(message(error_code, language, **params))
        pdf_bytes = None
        notes = []
        if doc.text_truncated:
            notes.append(f"only the first {doc.pages_read} of {doc.page_count} pages could be extracted as text.")
        if mode == "pages":
            store = storage.get_storage()
            try:
                if store is None:
                    raise storage.StorageError("NotConfigured")
                pdf_bytes = store.get(doc.storage_key)
            except Exception:  # noqa: BLE001 - the file can't be read now: report it, try again later
                raise AnalysisError(message("doc_file_unavailable", language)) from None
            request, shortened = gemini.build_document_request(
                [], link.title, prompts, language, page_count=doc.page_count, with_text=False)
        else:
            pages = doc.text.split("\f")
            if doc.text_layer == "partial":
                not_covered = doc.pages_without_text
                notes.append(f"{not_covered} page(s) contain only images or scans: their content is not "
                             "available here. Do not guess it.")
            request, shortened = gemini.build_document_request(
                pages, link.title, prompts, language, page_count=doc.page_count, notes=notes)
        db.add(AnalysisRun(user_id=user.id, video_id=f"pdf:{doc.id}", language=language))
        db.commit()  # counted before the call; no transaction stays open during the slow Gemini call
        sections = gemini.generate_document_sections(request, prompts, pdf=pdf_bytes, language=language)
        for s in sections:
            s["title"] = gemini.localize_section_title(s.get("title", ""), language)
        out_chars = sum(len(s.get("content", "")) for s in sections)
        in_tok, out_tok = gemini.pop_last_usage(len(request), out_chars)
        usage.record_usage(
            db, user_id=user.id, feature="pdf_analysis", provider="gemini_llm", model=get_gemini_model(),
            units_in=in_tok, units_out=out_tok, volume_items=1, volume_pages=doc.page_count,
        )
        logger.info("Analysed PDF link %s (%s, mode %s, %d pages) in %.1fs",
                    link.id, language, mode, doc.page_count, time.monotonic() - started)

        # Ensure rich Markdown transcript is saved for PDFs (including OCR/descriptions for embedded images).
        if not doc.markdown_text:
            if doc.has_images or mode == "pages":
                max_pages, max_bytes = get_pdf_scan_max_pages(), get_pdf_scan_max_bytes()
                if max_pages > 0 and max_bytes > 0 and doc.page_count <= max_pages and doc.size_bytes <= max_bytes:
                    if pdf_bytes is None:
                        store = storage.get_storage()
                        if store is not None:
                            try:
                                pdf_bytes = store.get(doc.storage_key)
                            except Exception:  # noqa: BLE001 - best-effort Markdown transcription
                                pdf_bytes = None
                    if pdf_bytes is not None:
                        try:
                            md = gemini.transcribe_pdf_to_markdown(pdf_bytes, link.title, doc.page_count)
                            if md:
                                doc.markdown_text = md
                                doc.word_count = len(md.split())
                                in_tok_m, out_tok_m = gemini.pop_last_usage(len(pdf_bytes) // 8, len(md))
                                usage.record_usage(
                                    db, user_id=user.id, feature="pdf_markdown", provider="gemini_llm",
                                    model=get_gemini_model(), units_in=in_tok_m, units_out=out_tok_m,
                                    volume_items=1, volume_pages=doc.page_count,
                                )
                        except Exception:  # noqa: BLE001 - never fail the analysis if MD transcription fails
                            logger.warning("PDF Markdown transcription skipped for link %s", link.id)
            else:
                md = pages_to_markdown(doc.text.split("\f"))
                if md:
                    doc.markdown_text = md
                    doc.word_count = len(md.split())
    except AnalysisError as exc:
        error = str(exc)
    except Exception:  # unexpected bug: keep the document, report a generic error
        logger.exception("Unexpected error while analysing PDF link %s", link.id)
        error = "Unexpected server error during the analysis. Try again."

    doc.analysis_status = "error" if error else "done"
    doc.analysis_error = error
    if not error:  # on error the previous good result is kept
        model_name = get_gemini_model()
        now = utcnow()
        doc.analysis_model = model_name
        doc.analysis_language = language
        doc.analysis_generated_at = now
        doc.analysis_sections = sections
        doc.analysis_input_truncated = shortened
        doc.analysis_mode = mode
        doc.analysis_pages_not_covered = not_covered
        link.language = language
        da = db.scalar(select(DocumentAnalysis).where(
            DocumentAnalysis.document_id == doc.id,
            DocumentAnalysis.language == language,
            DocumentAnalysis.prompt_set == STANDARD,
        ))
        if da is None:
            da = DocumentAnalysis(document_id=doc.id, language=language, prompt_set=STANDARD)
            db.add(da)
        da.status = "done"
        da.error = None
        da.model = model_name
        da.origin = "analysis"
        da.sections = sections
        da.generated_at = now
    else:
        logger.warning("Analysis of PDF link %s failed", link.id)
    db.commit()
    db.refresh(link)
