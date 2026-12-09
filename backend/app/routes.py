from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .analysis import analyze_link
from .auth import require_api_key
from .database import get_db
from .models import Link, Prompt, VideoTranscript, utcnow
from .schemas import LinkCreate, LinkOut, LinkUpdate, PromptCreate, PromptOut, PromptUpdate, TranscriptOut
from .youtube import is_youtube_url, youtube_video_id

router = APIRouter(prefix="/api", dependencies=[Depends(require_api_key)])


def _get_or_404(db: Session, link_id: int) -> Link:
    link = db.get(Link, link_id)
    if link is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Link not found")
    return link


# ---------- Links ----------


@router.get("/links", response_model=List[LinkOut], tags=["links"])
def list_links(db: Session = Depends(get_db)):
    return db.scalars(select(Link).order_by(Link.created_at.desc(), Link.id.desc())).all()


def _find_video(db: Session, video_id: str) -> Optional[Link]:
    """The saved link for this YouTube video: preferably one with a successful analysis, else the newest."""
    links = db.scalars(select(Link).where(Link.video_id == video_id).order_by(Link.id.desc())).all()
    return next((link for link in links if link.analysis_status == "done"), links[0] if links else None)


@router.post("/links", response_model=LinkOut, status_code=status.HTTP_201_CREATED, tags=["links"])
def create_link(payload: LinkCreate, response: Response, db: Session = Depends(get_db)):
    # Same YouTube video already saved (even under another URL form)? Return it instead of a duplicate:
    # instant if it was already analysed (no TranscriptAPI / Gemini call), else analyse it now.
    video_id = youtube_video_id(payload.url)
    existing = _find_video(db, video_id) if video_id else None
    if existing is not None:
        response.status_code = status.HTTP_200_OK
        if existing.analysis_status != "done":
            analyze_link(db, existing)
        return existing

    link = Link(url=payload.url, title=payload.title)
    db.add(link)
    db.commit()
    db.refresh(link)
    # YouTube video: get the transcript + Gemini analysis now (takes ~5-15 s), so the answer contains it.
    if is_youtube_url(link.url):
        analyze_link(db, link)
    return link


@router.get("/links/{link_id}", response_model=LinkOut, tags=["links"])
def get_link(link_id: int, db: Session = Depends(get_db)):
    return _get_or_404(db, link_id)


@router.put("/links/{link_id}", response_model=LinkOut, tags=["links"])
def update_link(link_id: int, payload: LinkUpdate, db: Session = Depends(get_db)):
    link = _get_or_404(db, link_id)
    if "url" in payload.model_fields_set and payload.url != link.url:
        link.analysis_row = None  # the old analysis was for another video
    for field in payload.model_fields_set:
        setattr(link, field, getattr(payload, field))
    link.updated_at = utcnow()
    db.commit()
    db.refresh(link)
    return link


@router.delete("/links/{link_id}", status_code=status.HTTP_204_NO_CONTENT, tags=["links"])
def delete_link(link_id: int, db: Session = Depends(get_db)):
    link = _get_or_404(db, link_id)
    db.delete(link)
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/links/{link_id}/analyze", response_model=LinkOut, tags=["links"])
def reanalyze_link(link_id: int, db: Session = Depends(get_db)):
    """Run the analysis again with the current prompts."""
    link = _get_or_404(db, link_id)
    if not is_youtube_url(link.url):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="This link is not a YouTube video")
    analyze_link(db, link)
    return link


@router.get("/links/{link_id}/transcript", response_model=TranscriptOut, tags=["links"])
def get_link_transcript(link_id: int, db: Session = Depends(get_db)):
    """The saved transcript of the video (kept out of the link JSON because it can be long)."""
    link = _get_or_404(db, link_id)
    transcript = None
    if link.video_id:
        transcript = db.scalar(select(VideoTranscript).where(VideoTranscript.video_id == link.video_id))
    if transcript is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="No transcript saved for this link")
    return transcript


# ---------- Prompts (the questions asked to Gemini) ----------


def _get_prompt_or_404(db: Session, prompt_id: int) -> Prompt:
    prompt = db.get(Prompt, prompt_id)
    if prompt is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Prompt not found")
    return prompt


@router.get("/prompts", response_model=List[PromptOut], tags=["prompts"])
def list_prompts(db: Session = Depends(get_db)):
    return db.scalars(select(Prompt).order_by(Prompt.position, Prompt.id)).all()


@router.post("/prompts", response_model=PromptOut, status_code=status.HTTP_201_CREATED, tags=["prompts"])
def create_prompt(payload: PromptCreate, db: Session = Depends(get_db)):
    position = payload.position
    if position is None:  # add at the end
        position = (db.scalar(select(func.max(Prompt.position))) or 0) + 1
    prompt = Prompt(title=payload.title, instruction=payload.instruction, position=position, enabled=payload.enabled)
    db.add(prompt)
    db.commit()
    db.refresh(prompt)
    return prompt


@router.put("/prompts/{prompt_id}", response_model=PromptOut, tags=["prompts"])
def update_prompt(prompt_id: int, payload: PromptUpdate, db: Session = Depends(get_db)):
    prompt = _get_prompt_or_404(db, prompt_id)
    for field in payload.model_fields_set:
        setattr(prompt, field, getattr(payload, field))
    db.commit()
    db.refresh(prompt)
    return prompt


@router.delete("/prompts/{prompt_id}", status_code=status.HTTP_204_NO_CONTENT, tags=["prompts"])
def delete_prompt(prompt_id: int, db: Session = Depends(get_db)):
    db.delete(_get_prompt_or_404(db, prompt_id))
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
