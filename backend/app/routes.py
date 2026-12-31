import logging
from typing import List, Optional

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Query, Response, status
from sqlalchemy import func, select, update
from sqlalchemy.orm import Session

from .analysis import (analyses_today, attach_web_analyses, daily_limit, ensure_analysis, ensure_web_analysis,
                       has_done_analysis, resolve_link_analyses, resolve_link_analysis, translate_link_analysis)
from . import chapters, documents, events, video_meta
from .auth import current_user, invalidate_user, require_admin
from .auth_routes import me_out
from .database import SessionLocal, get_db
from . import projects as proj
from .podcast_messages import ApiError
from .models import Link, Podcast, Project, ProjectLink, Prompt, User, VideoTranscript, utcnow
from .schemas import (MAX_URL_LENGTH, LinkCreate, LinkOut, LinkProjectsIn, LinkUpdate, MeOut, MeUpdate, ProjectIn,
                      ProjectLinksIn, ProjectOut, PromptCreate, PromptOut, PromptUpdate, TranscriptOut, TranslateIn)
from .errors import AnalysisError
from .users import is_admin
from .youtube import youtube_video_id

logger = logging.getLogger("uvicorn.error")

# Every endpoint here needs a signed-in user (Authorization: Bearer <token>).
router = APIRouter(prefix="/api", dependencies=[Depends(current_user)])


# ---------- Profile ----------


@router.get("/me", response_model=MeOut, tags=["me"])
def get_me(user: User = Depends(current_user), db: Session = Depends(get_db)):
    return me_out(db, user)


@router.patch("/me", response_model=MeOut, tags=["me"])
def update_me(payload: MeUpdate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if payload.language is not None:
        user.language = payload.language
    if payload.preferred_languages is not None:
        prefs = list(payload.preferred_languages)
        if user.language not in prefs:
            prefs.insert(0, user.language)
        user.preferred_languages = prefs
    if payload.platforms is not None:
        user.platforms = list(payload.platforms)
    if payload.complete_onboarding:
        user.onboarding_completed_at = utcnow()
    db.commit()
    invalidate_user(user.id)
    events.notify(user.id, "me", "projects")
    return me_out(db, user)


# ---------- Links (the user's library) ----------


def _get_or_404(db: Session, user: User, link_id: int) -> Link:
    link = db.get(Link, link_id)
    if link is None or link.user_id != user.id:  # other users' links look like they don't exist
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Link not found")
    return link


def _fill_thumbnails(background: BackgroundTasks, links) -> None:
    """Videos saved without a thumbnail: look it up after the answer is sent (free YouTube oEmbed)."""
    missing = video_meta.missing_video_ids(links)
    if missing:
        background.add_task(video_meta.fill_from_oembed, missing)


def _chapters_after_analysis(background: BackgroundTasks, db: Session, link: Link, user: User) -> None:
    """First analysis ready: make the chapters (profile language) right after the answer is sent."""
    if chapters.wanted_after_analysis(db, link, user):
        background.add_task(chapters.build_in_background, link.id, user.id)


def _analyze_link_in_background(link_id: int, user_id: str) -> None:
    """Runs transcript + Gemini analysis after POST /api/links has already returned."""
    db = SessionLocal()
    try:
        link = db.get(Link, link_id)
        user = db.get(User, user_id)
        if link is None or user is None or link.user_id != user.id:
            return
        ensure_analysis(db, link, user)
        if link.video_id:
            db.expire(link, ["video_meta"])
            missing = video_meta.missing_video_ids([link])
            if missing:
                video_meta.fill_from_oembed(missing)
            if chapters.wanted_after_analysis(db, link, user):
                chapters.build_in_background(link.id, user.id)
        events.notify(user.id, "links", "projects", "me")
    except Exception:
        logger.exception("Background analysis failed for link %s", link_id)
    finally:
        db.close()


def _schedule_or_run_analysis(background: BackgroundTasks, db: Session, link: Link, user: User,
                              *, in_background: bool) -> None:
    if not link.video_id:
        return
    language = link.language or user.language
    if in_background and not has_done_analysis(db, link.video_id, language):
        limit = daily_limit(user)
        if limit is not None and analyses_today(db, user) >= limit:
            link.request_error = f"Daily limit of {limit} new analyses reached. Try again tomorrow."
            _fill_thumbnails(background, [link])
            return
        background.add_task(_analyze_link_in_background, link.id, user.id)
        _fill_thumbnails(background, [link])
        return
    ensure_analysis(db, link, user)
    db.expire(link, ["video_meta"])  # the transcript step may have saved the thumbnail
    _fill_thumbnails(background, [link])
    _chapters_after_analysis(background, db, link, user)


def _translate_link_in_background(link_id: int, user_id: str, target_language: str) -> None:
    """Translate an existing brief into a project's language in the background."""
    db = SessionLocal()
    try:
        link = db.get(Link, link_id)
        user = db.get(User, user_id)
        if link is None or user is None or link.user_id != user.id:
            return
        result = translate_link_analysis(db, link, user, target_language)
        if result is not None:
            events.notify(user.id, "links", "projects")
    except Exception:
        logger.exception("Background brief translation failed for link %s (%s)", link_id, target_language)
    finally:
        db.close()


def _schedule_project_translations(background: BackgroundTasks, db: Session, links, projects, user: User) -> None:
    """When links are added to a project with a different language, auto-translate their briefs."""
    for project in projects:
        target = project.language or user.language
        resolved = resolve_link_analyses(db, links, target)
        for link in links:
            if link.id not in resolved and link.analysis:
                background.add_task(_translate_link_in_background, link.id, user.id, target)


@router.get("/links", response_model=List[LinkOut], tags=["links"])
def list_links(background: BackgroundTasks, limit: Optional[int] = Query(default=None, ge=1, le=500),
               user: User = Depends(current_user), db: Session = Depends(get_db)):
    """The user's library, newest first (`limit`: only the N newest, e.g. the extension's footer)."""
    query = select(Link).where(Link.user_id == user.id).order_by(Link.created_at.desc(), Link.id.desc())
    if limit is not None:
        query = query.limit(limit)
    links = db.scalars(query).all()
    attach_web_analyses(db, links, user.language)
    _fill_thumbnails(background, links)
    return links


def _find_video(db: Session, user: User, video_id: str) -> Optional[Link]:
    """This user's saved link for this YouTube video (the newest one)."""
    return db.scalars(
        select(Link).where(Link.user_id == user.id, Link.video_id == video_id).order_by(Link.id.desc()).limit(1)
    ).first()


@router.get("/links/lookup", response_model=LinkOut, tags=["links"])
def lookup_link(url: str = Query(min_length=1, max_length=MAX_URL_LENGTH),
                user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Is this page already in my library? (the Chrome extension asks before saving). 404 = not saved yet.

    A YouTube video matches under any URL form; anything else (e.g. a PDF imported from a URL) by its exact URL.
    """
    video_id = youtube_video_id(url.strip())
    if video_id:
        link = _find_video(db, user, video_id)
    else:
        link = db.scalars(select(Link).where(Link.user_id == user.id, Link.url == url.strip())
                          .order_by(Link.id.desc()).limit(1)).first()
    if link is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Link not found")
    attach_web_analyses(db, [link], user.language)
    return link


@router.post("/links", response_model=LinkOut, status_code=status.HTTP_201_CREATED, tags=["links"])
def create_link(payload: LinkCreate, response: Response, background: BackgroundTasks,
                user: User = Depends(current_user), db: Session = Depends(get_db)):
    projects = proj.owned_projects(db, user, payload.project_ids)  # checked first: 404 = nothing is saved
    video_id = youtube_video_id(payload.url)
    # Same YouTube video already in this library (even under another URL form)? Return it, no duplicate.
    existing = _find_video(db, user, video_id) if video_id else None
    if existing is not None:
        response.status_code = status.HTTP_200_OK
        if existing.language != user.language:  # the profile language changed since: show that language
            existing.language = user.language
            db.commit()
        proj.add_link_to_projects(db, existing, projects)  # added to its other projects, none removed
        _schedule_or_run_analysis(background, db, existing, user, in_background=payload.analyze_in_background)
        _schedule_project_translations(background, db, [existing], projects, user)
        events.notify(user.id, "links", "projects", "me")
        return existing

    link = Link(user_id=user.id, url=payload.url, title=payload.title, language=user.language)
    db.add(link)
    db.commit()
    db.refresh(link)
    proj.add_link_to_projects(db, link, projects)
    # YouTube video: shared analysis if someone already has it, else transcript + Gemini (~5-15 s)
    # synchronously by default, or in a background task when payload.analyze_in_background is True.
    _schedule_or_run_analysis(background, db, link, user, in_background=payload.analyze_in_background)
    _schedule_project_translations(background, db, [link], projects, user)
    events.notify(user.id, "links", "projects", "me")
    return link


@router.get("/links/{link_id}", response_model=LinkOut, tags=["links"])
def get_link(link_id: int, language: Optional[str] = Query(default=None),
             user: User = Depends(current_user), db: Session = Depends(get_db)):
    link = _get_or_404(db, user, link_id)
    attach_web_analyses(db, [link], user.language)
    if language:
        resolved = resolve_link_analysis(db, link, language)
        if resolved is not None:
            link.analysis_override = resolved
    return link


@router.post("/links/{link_id}/translate", response_model=LinkOut, tags=["links"])
def translate_link(link_id: int, payload: TranslateIn, user: User = Depends(current_user),
                   db: Session = Depends(get_db)):
    """Return the brief for `link_id` in `payload.language`, translating and caching it if missing."""
    link = _get_or_404(db, user, link_id)
    attach_web_analyses(db, [link], user.language)
    try:
        result = translate_link_analysis(db, link, user, payload.language)
    except AnalysisError as exc:
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=str(exc)) from None
    if result is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="No analysis available to translate")
    events.notify(user.id, "links", "projects")
    return link


@router.put("/links/{link_id}", response_model=LinkOut, tags=["links"])
def update_link(link_id: int, payload: LinkUpdate, user: User = Depends(current_user),
                db: Session = Depends(get_db)):
    link = _get_or_404(db, user, link_id)
    if link.kind == "pdf":
        if "url" in payload.model_fields_set and payload.url != link.url:
            raise ApiError(400, "pdf_url_readonly", user.language)
        if "title" in payload.model_fields_set:
            link.title = payload.title
    else:
        for field in payload.model_fields_set:
            setattr(link, field, getattr(payload, field))
        link.language = user.language if link.video_id else None
    link.updated_at = utcnow()
    db.commit()
    db.refresh(link)
    attach_web_analyses(db, [link], user.language)
    events.notify(user.id, "links")
    return link


@router.delete("/links/{link_id}", status_code=status.HTTP_204_NO_CONTENT, tags=["links"])
def delete_link(link_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Removes the link from this user's library (the shared analysis and transcript stay).

    For a PDF, its private file is deleted too (after the database rows, so nothing points to a missing file).
    """
    link = _get_or_404(db, user, link_id)
    prefix = link.document.storage_prefix if link.kind == "pdf" and link.document else None
    db.delete(link)
    db.commit()
    if prefix:
        documents.delete_files_later_if_needed(db, prefix)
    events.notify(user.id, "links", "projects", "queue")
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/links/{link_id}/analyze", response_model=LinkOut, tags=["links"])
def reanalyze_link(link_id: int, background: BackgroundTasks, user: User = Depends(current_user),
                   db: Session = Depends(get_db)):
    """Videos - admins: run the analysis again with the current prompts; others: retry only after an error.
    PDFs: the owner may (re)run the analysis of their own document at any time (daily limit applies)."""
    link = _get_or_404(db, user, link_id)
    if link.kind == "pdf" and link.document is not None:
        documents.analyze_document(db, link, user)
        events.notify(user.id, "links", "projects", "me")
        return link
    if not link.video_id:
        admin = is_admin(user)
        ensure_web_analysis(db, link, user, force=admin)
        events.notify(user.id, "links", "projects", "me")
        return link
    admin = is_admin(user)
    if not admin and link.analysis_status == "done":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN,
                            detail="This video is already analysed. Only an admin can re-run the analysis.")
    ensure_analysis(db, link, user, force=admin)
    _chapters_after_analysis(background, db, link, user)
    events.notify(user.id, "links", "projects", "me")
    return link


@router.get("/links/{link_id}/transcript", response_model=TranscriptOut, tags=["links"])
def get_link_transcript(link_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """The saved transcript of the video (kept out of the link JSON because it can be long)."""
    link = _get_or_404(db, user, link_id)
    transcript = None
    if link.video_id:
        transcript = db.scalar(select(VideoTranscript).where(VideoTranscript.video_id == link.video_id))
    if transcript is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="No transcript saved for this link")
    return transcript


@router.get("/links/{link_id}/source-text", tags=["links"])
def get_link_source_text(link_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Return the cleaned text of a web article or Markdown transcription of a PDF (never video transcripts)."""
    from . import article as article_mod
    from .models import WebArticle
    from .pdf_extract import pages_to_markdown

    link = _get_or_404(db, user, link_id)
    if link.video_id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Source text view is not available for videos")

    if link.kind == "pdf" and link.document is not None:
        doc = link.document
        content = doc.markdown_text or pages_to_markdown((doc.text or "").split("\f"))
        if not content:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="No text extracted for this PDF")
        wc = doc.word_count if doc.word_count is not None else len(content.split())
        return {
            "kind": "pdf",
            "title": link.title or doc.filename,
            "filename": doc.filename,
            "format": "markdown",
            "has_images": bool(doc.has_images),
            "word_count": wc,
            "content": content,
        }

    uh = article_mod.url_hash(link.url)
    art = db.scalar(select(WebArticle).where(WebArticle.url_hash == uh))
    if art is None or not (art.text or "").strip():
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="No cleaned text saved for this web page")
    wc = art.word_count if art.word_count is not None else article_mod.count_words(art.text)
    if art.word_count is None:
        art.word_count = wc
        db.commit()
    return {
        "kind": "web",
        "title": link.title or art.title or link.url,
        "url": link.url,
        "format": "text",
        "word_count": wc,
        "content": art.text,
    }


@router.put("/links/{link_id}/projects", response_model=LinkOut, tags=["links"])
def set_link_projects(link_id: int, payload: LinkProjectsIn, background: BackgroundTasks,
                      user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Puts the link in exactly these projects (replaces its list; [] = in no project)."""
    link = _get_or_404(db, user, link_id)
    old_ids = {pl.project_id for pl in link.project_links}
    projects = proj.owned_projects(db, user, payload.project_ids)
    proj.set_link_projects(db, link, projects)
    attach_web_analyses(db, [link], user.language)
    added = [p for p in projects if p.id not in old_ids]
    _schedule_project_translations(background, db, [link], added, user)
    events.notify(user.id, "links", "projects")
    return link


@router.post("/links/{link_id}/projects", response_model=LinkOut, tags=["links"])
def add_link_projects(link_id: int, payload: LinkProjectsIn, background: BackgroundTasks,
                      user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Adds the link to these projects (its other projects are kept). All or nothing; never analyses."""
    link = _get_or_404(db, user, link_id)
    projects = proj.owned_projects(db, user, payload.project_ids)
    proj.add_link_to_projects(db, link, projects)
    attach_web_analyses(db, [link], user.language)
    _schedule_project_translations(background, db, [link], projects, user)
    events.notify(user.id, "links", "projects")
    return link


# ---------- Projects (the user's folders of saved items, with a combined AI summary) ----------


def _project(project: Project, user: User) -> dict:
    return proj.project_out(project, user.language)


@router.get("/projects", response_model=List[ProjectOut], tags=["projects"])
def list_projects(user: User = Depends(current_user), db: Session = Depends(get_db)):
    projects = db.scalars(
        select(Project).options(*proj.lightweight_project_options()).where(Project.user_id == user.id)
    ).all()
    return [_project(p, user) for p in sorted(projects, key=lambda p: (p.name.casefold(), p.id))]


@router.post("/projects", response_model=ProjectOut, status_code=status.HTTP_201_CREATED, tags=["projects"])
def create_project(payload: ProjectIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    proj.check_name_free(db, user, payload.name)
    project = Project(user_id=user.id, name=payload.name, language=payload.language or user.language)
    db.add(project)
    db.commit()
    events.notify(user.id, "projects")
    return _project(project, user)


@router.get("/projects/{project_id}", response_model=ProjectOut, tags=["projects"])
def get_project(project_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    return _project(proj.get_project_light_or_404(db, user, project_id), user)


@router.put("/projects/{project_id}", response_model=ProjectOut, tags=["projects"])
def rename_project(project_id: int, payload: ProjectIn, user: User = Depends(current_user),
                   db: Session = Depends(get_db)):
    project = proj.get_project_light_or_404(db, user, project_id)
    proj.check_name_free(db, user, payload.name, except_id=project.id)
    project.name = payload.name
    if payload.language is not None:
        project.language = payload.language
    project.updated_at = utcnow()
    db.commit()
    events.notify(user.id, "projects")
    return _project(project, user)


@router.delete("/projects/{project_id}", status_code=status.HTTP_204_NO_CONTENT, tags=["projects"])
def delete_project(project_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Deletes the project and its summaries. The saved items stay in the library (and its podcasts)."""
    project = proj.get_project_or_404(db, user, project_id)
    db.execute(update(Podcast).where(Podcast.project_id == project.id).values(project_id=None))
    db.delete(project)
    db.commit()
    events.notify(user.id, "projects", "links")
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/projects/{project_id}/links", response_model=List[LinkOut], tags=["projects"])
def list_project_links(project_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    row = db.execute(
        select(Project.id, Project.language).where(Project.id == project_id, Project.user_id == user.id)
    ).first()
    if row is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Project not found")
    target_lang = row[1] or user.language
    # Query Link directly (not via Project.project_links) so SQLAlchemy batches Link.project_links
    # in one selectin query instead of hitting the selectin recursion guard (which caused N+1 queries).
    links = db.scalars(
        select(Link)
        .join(ProjectLink, ProjectLink.link_id == Link.id)
        .where(ProjectLink.project_id == project_id)
        .order_by(Link.created_at.desc(), Link.id.desc())
    ).all()
    attach_web_analyses(db, links, target_lang)
    resolved_map = resolve_link_analyses(db, links, target_lang)
    for link in links:
        resolved = resolved_map.get(link.id)
        if resolved is not None:
            link.analysis_override = resolved
    return links


@router.post("/projects/{project_id}/links", response_model=ProjectOut, tags=["projects"])
def add_project_links(project_id: int, payload: ProjectLinksIn, background: BackgroundTasks,
                      user: User = Depends(current_user), db: Session = Depends(get_db)):
    project = proj.get_project_or_404(db, user, project_id)
    links = proj.owned_links(db, user, payload.link_ids)
    proj.add_links_to_project(db, project, links)
    _schedule_project_translations(background, db, links, [project], user)
    events.notify(user.id, "projects", "links")
    return _project(project, user)


@router.delete("/projects/{project_id}/links/{link_id}", status_code=status.HTTP_204_NO_CONTENT, tags=["projects"])
def remove_project_link(project_id: int, link_id: int, user: User = Depends(current_user),
                        db: Session = Depends(get_db)):
    """Takes the item out of the project only (it stays in the library)."""
    proj.remove_link_from_project(db, proj.get_project_or_404(db, user, project_id), link_id)
    events.notify(user.id, "projects", "links")
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/projects/{project_id}/summary", response_model=ProjectOut, tags=["projects"])
def generate_project_summary(project_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Writes (or updates) the combined summary from the items' saved analyses, in the project language."""
    project = proj.get_project_or_404(db, user, project_id)
    proj.generate_summary(db, project, project.language or user.language)
    events.notify(user.id, "projects")
    return _project(proj.get_project_or_404(db, user, project_id), user)


# ---------- Prompts (the questions asked to Gemini; admins only) ----------

prompts_router = APIRouter(prefix="/api/prompts", tags=["prompts"], dependencies=[Depends(require_admin)])


def _get_prompt_or_404(db: Session, prompt_id: int) -> Prompt:
    prompt = db.get(Prompt, prompt_id)
    if prompt is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Prompt not found")
    return prompt


@prompts_router.get("", response_model=List[PromptOut])
def list_prompts(db: Session = Depends(get_db)):
    return db.scalars(select(Prompt).order_by(Prompt.position, Prompt.id)).all()


@prompts_router.post("", response_model=PromptOut, status_code=status.HTTP_201_CREATED)
def create_prompt(payload: PromptCreate, db: Session = Depends(get_db)):
    position = payload.position
    if position is None:  # add at the end
        position = (db.scalar(select(func.max(Prompt.position))) or 0) + 1
    prompt = Prompt(title=payload.title, instruction=payload.instruction, position=position, enabled=payload.enabled)
    db.add(prompt)
    db.commit()
    db.refresh(prompt)
    return prompt


@prompts_router.put("/{prompt_id}", response_model=PromptOut)
def update_prompt(prompt_id: int, payload: PromptUpdate, db: Session = Depends(get_db)):
    prompt = _get_prompt_or_404(db, prompt_id)
    for field in payload.model_fields_set:
        setattr(prompt, field, getattr(payload, field))
    db.commit()
    db.refresh(prompt)
    return prompt


@prompts_router.delete("/{prompt_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_prompt(prompt_id: int, db: Session = Depends(get_db)):
    db.delete(_get_prompt_or_404(db, prompt_id))
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
