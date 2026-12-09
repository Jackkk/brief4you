from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .analysis import ensure_analysis
from .auth import current_user, require_admin
from .auth_routes import me_out
from .database import get_db
from .models import Link, Prompt, User, VideoTranscript, utcnow
from .schemas import (LinkCreate, LinkOut, LinkUpdate, MeOut, MeUpdate, PromptCreate, PromptOut, PromptUpdate,
                      TranscriptOut)
from .users import is_admin
from .youtube import youtube_video_id

# Every endpoint here needs a signed-in user (Authorization: Bearer <token>).
router = APIRouter(prefix="/api", dependencies=[Depends(current_user)])


# ---------- Profile ----------


@router.get("/me", response_model=MeOut, tags=["me"])
def get_me(user: User = Depends(current_user), db: Session = Depends(get_db)):
    return me_out(db, user)


@router.patch("/me", response_model=MeOut, tags=["me"])
def update_me(payload: MeUpdate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    user.language = payload.language
    db.commit()
    return me_out(db, user)


# ---------- Links (the user's library) ----------


def _get_or_404(db: Session, user: User, link_id: int) -> Link:
    link = db.get(Link, link_id)
    if link is None or link.user_id != user.id:  # other users' links look like they don't exist
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Link not found")
    return link


@router.get("/links", response_model=List[LinkOut], tags=["links"])
def list_links(user: User = Depends(current_user), db: Session = Depends(get_db)):
    return db.scalars(
        select(Link).where(Link.user_id == user.id).order_by(Link.created_at.desc(), Link.id.desc())
    ).all()


def _find_video(db: Session, user: User, video_id: str) -> Optional[Link]:
    """This user's saved link for this YouTube video (the newest one)."""
    return db.scalars(
        select(Link).where(Link.user_id == user.id, Link.video_id == video_id).order_by(Link.id.desc()).limit(1)
    ).first()


@router.post("/links", response_model=LinkOut, status_code=status.HTTP_201_CREATED, tags=["links"])
def create_link(payload: LinkCreate, response: Response, user: User = Depends(current_user),
                db: Session = Depends(get_db)):
    video_id = youtube_video_id(payload.url)
    # Same YouTube video already in this library (even under another URL form)? Return it, no duplicate.
    existing = _find_video(db, user, video_id) if video_id else None
    if existing is not None:
        response.status_code = status.HTTP_200_OK
        if existing.language != user.language:  # the profile language changed since: show that language
            existing.language = user.language
            db.commit()
        ensure_analysis(db, existing, user)  # instant when the analysis already exists
        return existing

    link = Link(user_id=user.id, url=payload.url, title=payload.title, language=user.language if video_id else None)
    db.add(link)
    db.commit()
    db.refresh(link)
    # YouTube video: shared analysis if someone already has it, else transcript + Gemini now (~5-15 s).
    ensure_analysis(db, link, user)
    return link


@router.get("/links/{link_id}", response_model=LinkOut, tags=["links"])
def get_link(link_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    return _get_or_404(db, user, link_id)


@router.put("/links/{link_id}", response_model=LinkOut, tags=["links"])
def update_link(link_id: int, payload: LinkUpdate, user: User = Depends(current_user),
                db: Session = Depends(get_db)):
    link = _get_or_404(db, user, link_id)
    for field in payload.model_fields_set:
        setattr(link, field, getattr(payload, field))
    link.language = user.language if link.video_id else None
    link.updated_at = utcnow()
    db.commit()
    db.refresh(link)
    return link


@router.delete("/links/{link_id}", status_code=status.HTTP_204_NO_CONTENT, tags=["links"])
def delete_link(link_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Removes the link from this user's library (the shared analysis and transcript stay)."""
    db.delete(_get_or_404(db, user, link_id))
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/links/{link_id}/analyze", response_model=LinkOut, tags=["links"])
def reanalyze_link(link_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Admins: run the analysis again with the current prompts. Others: retry only after an error."""
    link = _get_or_404(db, user, link_id)
    if not link.video_id:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="This link is not a YouTube video")
    admin = is_admin(user)
    if not admin and link.analysis_status == "done":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN,
                            detail="This video is already analysed. Only an admin can re-run the analysis.")
    ensure_analysis(db, link, user, force=admin)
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
