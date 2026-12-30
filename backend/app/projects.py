"""Projects: a user's folders of saved items, and their combined AI summary (made on demand)."""
import hashlib
from typing import Callable, Iterable, List, Optional

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, defer, selectinload

from . import gemini, usage
from .config import get_gemini_model
from .errors import AnalysisError
from .models import Document, Link, Project, ProjectLink, ProjectSummary, User, VideoAnalysis, utcnow


def lightweight_project_options():
    """Loader options that skip fetching large analysis Markdown `sections` blobs when only metadata is needed."""
    return (
        selectinload(Project.project_links)
        .selectinload(ProjectLink.link)
        .selectinload(Link.shared_analysis)
        .defer(VideoAnalysis.sections),
        selectinload(Project.project_links)
        .selectinload(ProjectLink.link)
        .selectinload(Link.document)
        .defer(Document.analysis_sections),
    )


def get_project_or_404(db: Session, user: User, project_id: int) -> Project:
    project = db.get(Project, project_id)
    if project is None or project.user_id != user.id:  # other users' projects look like they don't exist
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Project not found")
    return project


def get_project_light_or_404(db: Session, user: User, project_id: int) -> Project:
    """Like `get_project_or_404`, but defers heavy analysis `sections` JSON columns."""
    project = db.scalar(
        select(Project)
        .options(*lightweight_project_options())
        .where(Project.id == project_id, Project.user_id == user.id)
    )
    if project is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Project not found")
    return project


def owned_projects(db: Session, user: User, project_ids: Iterable[int]) -> List[Project]:
    """All the projects, or 404 if any of them is missing / someone else's (then nothing is changed)."""
    ids = list(project_ids)
    if not ids:
        return []
    found = db.scalars(select(Project).where(Project.id.in_(ids), Project.user_id == user.id)).all()
    if len(found) != len(ids):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Project not found")
    return list(found)


def owned_links(db: Session, user: User, link_ids: Iterable[int]) -> List[Link]:
    ids = list(link_ids)
    if not ids:
        return []
    found = db.scalars(select(Link).where(Link.id.in_(ids), Link.user_id == user.id)).all()
    if len(found) != len(ids):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Link not found")
    return list(found)


def check_name_free(db: Session, user: User, name: str, except_id: Optional[int] = None) -> None:
    target = name.casefold()
    rows = db.execute(select(Project.id, Project.name).where(Project.user_id == user.id)).all()
    for pid, pname in rows:
        if pid != except_id and pname.casefold() == target:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT,
                                detail="You already have a project with this name")


def _commit_with_retry(db: Session, apply: Callable[[], None]) -> None:
    """Apply the changes and commit. If a parallel request made the same change first (unique constraint),
    start again from the fresh database state once."""
    for _ in range(2):
        apply()
        try:
            db.commit()
            return
        except IntegrityError:
            db.rollback()
            db.expire_all()
    raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="The project changed meanwhile, try again")


def _add(project: Project, link: Link) -> None:
    if not any(pl.link_id == link.id for pl in project.project_links):
        project.project_links.append(ProjectLink(link=link))
        project.updated_at = utcnow()


def add_links_to_project(db: Session, project: Project, links: List[Link]) -> None:
    _commit_with_retry(db, lambda: [_add(project, link) for link in links])


def add_link_to_projects(db: Session, link: Link, projects: List[Project]) -> None:
    """Adds the link to these projects; its other projects are kept."""
    _commit_with_retry(db, lambda: [_add(project, link) for project in projects])


def set_link_projects(db: Session, link: Link, projects: List[Project]) -> None:
    """The link ends up in exactly these projects (one commit: all or nothing)."""
    wanted = {p.id for p in projects}

    def apply():
        for membership in list(link.project_links):
            if membership.project_id not in wanted:
                membership.project.updated_at = utcnow()
                link.project_links.remove(membership)
        db.flush()
        for project in projects:
            _add(project, link)

    _commit_with_retry(db, apply)


def remove_link_from_project(db: Session, project: Project, link_id: int) -> None:
    for membership in list(project.project_links):
        if membership.link_id == link_id:
            project.project_links.remove(membership)
            project.updated_at = utcnow()
    db.commit()


# ---------- Summary ----------


def _links(project: Project) -> List[Link]:
    links = [pl.link for pl in project.project_links]
    return sorted(links, key=lambda link: (link.created_at, link.id))


def _link_analysis_meta(link: Link) -> Optional[tuple]:
    """Return `(language, generated_at)` if `link` has an analysis, without touching deferred `sections` JSON."""
    if link.analysis_override is not None:
        return (link.analysis_override.get("language"), link.analysis_override.get("generated_at"))
    if link.kind == "pdf":
        doc = link.document
        if doc is None or not doc.analysis_model:
            return None
        return (doc.analysis_language, doc.analysis_generated_at)
    if not link.video_id:
        row = link.web_analysis_row
        if row is None or not row.model:
            return None
        return (row.language, row.generated_at)
    row = link.shared_analysis
    if row is None or not row.model:
        return None
    return (row.language, row.generated_at)


def fingerprint(project: Project, language: str) -> str:
    """Changes whenever the summary's inputs change: items added/removed, an item's analysis regenerated,
    or another output language."""
    parts = [language]
    for link in _links(project):
        meta = _link_analysis_meta(link)
        version = f"{meta[0]}@{meta[1].isoformat()}" if meta and meta[1] else "-"
        parts.append(f"{link.id}:{link.video_id or ''}:{version}")
    return hashlib.sha256("|".join(parts).encode()).hexdigest()


def _summary_row(project: Project, language: str) -> Optional[ProjectSummary]:
    return next((s for s in project.summaries if s.language == language), None)


def project_out(project: Project, language: str) -> dict:
    """The Project JSON (schemas.ProjectOut), with the summary in the project's effective language."""
    effective_lang = project.language or language
    links = _links(project)
    row = _summary_row(project, effective_lang)
    has_result = row is not None and bool(row.content)
    return {
        "id": project.id,
        "name": project.name,
        "language": effective_lang,
        "created_at": project.created_at,
        "updated_at": project.updated_at,
        "link_count": len(links),
        "analysed_link_count": sum(1 for link in links if _link_analysis_meta(link) is not None),
        "summary_status": row.status if row else "none",
        "summary_error": row.error if row else None,
        "summary_outdated": has_result and row.fingerprint != fingerprint(project, effective_lang),
        "summary": {
            "model": row.model, "generated_at": row.generated_at, "language": row.language,
            "content": row.content, "link_count": row.link_count, "input_truncated": row.input_truncated,
        } if has_result else None,
    }


def generate_summary(db: Session, project: Project, language: str) -> None:
    """Combine the saved analyses of the project's items with Gemini and store the result.

    Items without a saved analysis are skipped (never analysed here). The fingerprint is taken BEFORE the
    Gemini call, so anything that changes during the call makes the saved summary show as outdated.
    """
    items = []
    for link in _links(project):
        analysis = link.analysis
        if analysis:
            text = "\n\n".join(f"### {s['title']}\n{s['content']}" for s in analysis["sections"])
            kind = "document" if link.kind == "pdf" else "video"
            doc = link.document if link.kind == "pdf" else None
            if doc is not None and doc.analysis_pages_not_covered:
                text += (f"\n\n(Note: {doc.analysis_pages_not_covered} of {doc.page_count} pages are scanned images "
                         "that this analysis did not read.)")
            title = link.title or (link.document.filename if link.document else link.url)
            items.append(gemini.ProjectItem(title=title, text=text, kind=kind))
    if not items:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST,
                            detail="No video or document in this project has an analysis yet, "
                                   "so there is nothing to summarise.")
    inputs = fingerprint(project, language)
    project_id = project.id
    db.commit()  # don't keep a transaction open during the slow Gemini call

    error = content = None
    truncated = False
    try:
        content, truncated = gemini.generate_project_summary(project.name, items, language)
        in_chars = sum(len(i.text) for i in items)
        in_tok, out_tok = gemini.pop_last_usage(in_chars, len(content or ""))
        usage.record_usage(
            db, user_id=project.user_id, feature="project_summary", provider="gemini_llm",
            model=get_gemini_model(), units_in=in_tok, units_out=out_tok, volume_items=1,
        )
    except AnalysisError as exc:
        error = str(exc)

    for _ in range(2):
        db.expire_all()  # read the current state, not the one from before the Gemini call
        if db.get(Project, project_id) is None:  # deleted meanwhile
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Project not found")
        row = db.scalar(select(ProjectSummary).where(ProjectSummary.project_id == project_id,
                                                     ProjectSummary.language == language))
        if row is None:
            row = ProjectSummary(project_id=project_id, language=language)
            db.add(row)
        row.status = "error" if error else "done"
        row.error = error
        if not error:  # on error the previous successful summary is kept
            row.model = get_gemini_model()
            row.content = content
            row.generated_at = utcnow()
            row.link_count = len(items)
            row.input_truncated = truncated
            row.fingerprint = inputs
        try:
            db.commit()
            db.expire_all()
            return
        except IntegrityError:  # another request created the row at the same moment: update it instead
            db.rollback()
    raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="The project changed meanwhile, try again")
