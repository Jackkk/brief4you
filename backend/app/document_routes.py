"""API for PDF documents: import from the device or a public URL, and private download.

Analysis, projects, summaries and podcasts use the existing link endpoints (a PDF is a link with
source_type "pdf").
"""
import unicodedata
from typing import List, Optional
from urllib.parse import quote

from fastapi import APIRouter, Depends, Query, Request, Response, status
from fastapi.concurrency import run_in_threadpool
from fastapi import HTTPException
from sqlalchemy.orm import Session

from . import events, projects as proj
from . import storage
from .auth import current_user
from .config import get_pdf_max_bytes
from .database import get_db
from .documents import import_pdf, looks_like_pdf
from .file_response import ranged_file_response
from .models import Link, User
from .podcast_messages import ApiError
from .safe_fetch import FetchError, fetch_pdf
from .schemas import MAX_TITLE_LENGTH, MAX_URL_LENGTH, DocumentFromUrlIn, LinkOut, clean_title, validate_http_url

router = APIRouter(prefix="/api", dependencies=[Depends(current_user)], tags=["documents"])

UPLOAD_TYPES = {"application/pdf", "application/x-pdf", "application/octet-stream"}
FETCH_STATUS = {"url_not_allowed": 400, "too_many_redirects": 400, "pdf_too_large": 413, "url_not_pdf": 422,
                "url_requires_login": 422, "download_failed": 502}


def _max_mb() -> int:
    return get_pdf_max_bytes() // (1024 * 1024)


def _owned_projects(db: Session, user: User, project_ids: List[int]):
    try:
        return proj.owned_projects(db, user, list(dict.fromkeys(project_ids)))
    except HTTPException:
        raise ApiError(404, "not_found", user.language) from None


@router.post("/documents", response_model=LinkOut, status_code=status.HTTP_201_CREATED)
async def upload_document(
    request: Request, response: Response,
    filename: Optional[str] = Query(default=None, max_length=500),
    title: Optional[str] = Query(default=None, max_length=MAX_TITLE_LENGTH),
    project_ids: List[int] = Query(default=[]),
    source_url: Optional[str] = Query(default=None, max_length=MAX_URL_LENGTH),
    user: User = Depends(current_user), db: Session = Depends(get_db),
):
    """The raw PDF file is the request body (Content-Type: application/pdf, Content-Length required).

    `source_url`: the web address the file came from (the Chrome extension downloads login-protected PDFs
    with the user's browser session), so the same page is recognised later. It is never downloaded here.
    """
    lang = user.language
    if source_url is not None:
        try:
            source_url = validate_http_url(source_url)
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from None
    mime = request.headers.get("content-type", "").split(";", 1)[0].strip().lower()
    if mime not in UPLOAD_TYPES:
        raise ApiError(415, "not_pdf", lang)
    declared = request.headers.get("content-length", "")
    if not declared.isdigit():
        raise ApiError(411, "length_required", lang)
    max_bytes = get_pdf_max_bytes()
    if int(declared) > max_bytes:
        raise ApiError(413, "pdf_too_large", lang, {"max_mb": _max_mb()})
    projects = await run_in_threadpool(_owned_projects, db, user, project_ids)  # 404 before reading the file

    data = bytearray()
    async for chunk in request.stream():
        data.extend(chunk)
        if len(data) > max_bytes:
            raise ApiError(413, "pdf_too_large", lang, {"max_mb": _max_mb()})
    if source_url and not looks_like_pdf(bytes(data)):
        raise ApiError(415, "not_pdf", lang)
    link, created = await run_in_threadpool(
        import_pdf, db, user, bytes(data), filename, clean_title(title), source_url, projects)
    if not created:
        response.status_code = status.HTTP_200_OK
    events.notify(user.id, "links", "projects")
    return link


@router.post("/documents/from-url", response_model=LinkOut, status_code=status.HTTP_201_CREATED)
def import_document_from_url(payload: DocumentFromUrlIn, response: Response, user: User = Depends(current_user),
                             db: Session = Depends(get_db)):
    """Download a public PDF (protected against requests to private servers) and import it."""
    projects = _owned_projects(db, user, payload.project_ids)
    db.commit()  # no transaction stays open during the download
    try:
        fetched = fetch_pdf(payload.url, get_pdf_max_bytes())
    except FetchError as exc:
        params = {"max_mb": _max_mb()} if exc.code == "pdf_too_large" else None
        raise ApiError(FETCH_STATUS.get(exc.code, 502), exc.code, user.language, params) from None
    link, created = import_pdf(db, user, fetched.data, fetched.filename, payload.title, payload.url, projects)
    if not created:
        response.status_code = status.HTTP_200_OK
    events.notify(user.id, "links", "projects")
    return link


def _content_disposition(kind: str, filename: str) -> str:
    fallback = unicodedata.normalize("NFKD", filename).encode("ascii", "ignore").decode().replace('"', "")
    fallback = fallback.strip() or "document.pdf"
    return f"{kind}; filename=\"{fallback}\"; filename*=UTF-8''{quote(filename, safe='')}"


@router.get("/links/{link_id}/document")
def download_document(link_id: int, request: Request, download: bool = False, user: User = Depends(current_user),
                      db: Session = Depends(get_db)):
    """The original PDF file, for its owner only (Range requests supported)."""
    link = db.get(Link, link_id)
    if link is None or link.user_id != user.id or link.kind != "pdf" or link.document is None:
        raise ApiError(404, "not_found", user.language)
    doc = link.document
    store = storage.get_storage()
    if store is None:
        raise ApiError(503, "storage_not_configured", user.language, message_key="doc_storage_not_configured")
    disposition = _content_disposition("attachment" if download else "inline", doc.filename)
    return ranged_file_response(request, store, doc.storage_key, doc.size_bytes, "application/pdf",
                                {"Content-Disposition": disposition})
