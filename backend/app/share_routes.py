"""Unlisted shareable Video/Web Briefs (/s/<slug>) and public cached demo brief endpoint."""
import secrets

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import events
from .auth import current_user
from .database import get_db
from .models import STANDARD, Link, SharedBrief, User, VideoAnalysis, VideoChapters, VideoMeta
from .schemas import iso8601

router = APIRouter(prefix="/api", tags=["share"], dependencies=[Depends(current_user)])
public_router = APIRouter(prefix="/api", tags=["share"])


def _owned_link(db: Session, user: User, link_id: int) -> Link:
    link = db.get(Link, link_id)
    if link is None or link.user_id != user.id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Link not found")
    return link


def _share_out(row: SharedBrief) -> dict:
    return {"slug": row.slug, "path": f"/s/{row.slug}", "created_at": iso8601(row.created_at)}


@router.get("/links/{link_id}/share")
def get_share(link_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    _owned_link(db, user, link_id)
    row = db.scalar(select(SharedBrief).where(SharedBrief.link_id == link_id))
    return _share_out(row) if row else None


@router.post("/links/{link_id}/share", status_code=status.HTTP_201_CREATED)
def create_share(link_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Create (or return existing) unlisted read-only link for a video or web brief (PDFs stay private)."""
    link = _owned_link(db, user, link_id)
    if link.kind == "pdf":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Private PDFs cannot be publicly shared.",
        )
    existing = db.scalar(select(SharedBrief).where(SharedBrief.link_id == link_id))
    if existing is not None:
        return _share_out(existing)
    row = SharedBrief(slug=secrets.token_urlsafe(9), link_id=link.id, user_id=user.id)
    db.add(row)
    db.commit()
    db.refresh(row)
    events.notify(user.id, "links")
    return _share_out(row)


@router.delete("/links/{link_id}/share", status_code=status.HTTP_204_NO_CONTENT)
def delete_share(link_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    _owned_link(db, user, link_id)
    row = db.scalar(select(SharedBrief).where(SharedBrief.link_id == link_id))
    if row is not None:
        db.delete(row)
        db.commit()
        events.notify(user.id, "links")
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@public_router.get("/share/{slug}")
def read_shared_brief(slug: str, db: Session = Depends(get_db)):
    """Public read-only view of a shared Video or Web brief (zero owner personal info)."""
    row = db.scalar(select(SharedBrief).where(SharedBrief.slug == slug))
    if row is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Shared brief not found")
    link = db.get(Link, row.link_id)
    if link is None or link.kind == "pdf":
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Shared brief not found")

    analysis_out = None
    chapters_out = []
    if link.video_id:
        lang = link.language or "en"
        va = db.scalar(select(VideoAnalysis).where(
            VideoAnalysis.video_id == link.video_id,
            VideoAnalysis.language == lang,
            VideoAnalysis.prompt_set == STANDARD,
        ))
        if va and va.model:
            analysis_out = {
                "model": va.model,
                "language": va.language,
                "generated_at": iso8601(va.generated_at),
                "sections": va.sections or [],
            }
        vc = db.scalar(select(VideoChapters).where(
            VideoChapters.video_id == link.video_id,
            VideoChapters.language == lang,
        ))
        if vc and vc.status == "done":
            chapters_out = vc.chapters or []
    else:
        from .analysis import get_web_analysis
        wa = get_web_analysis(db, link.url, link.language or "en")
        if wa and wa.model:
            analysis_out = {
                "model": wa.model,
                "language": wa.language,
                "generated_at": iso8601(wa.generated_at),
                "sections": wa.sections or [],
            }

    return {
        "slug": row.slug,
        "source_type": link.source_type,
        "title": link.title or link.url,
        "url": link.url,
        "video_id": link.video_id,
        "thumbnail_url": link.thumbnail_url,
        "duration_seconds": link.duration_seconds,
        "embeddable": link.embeddable,
        "language": link.language or "en",
        "analysis": analysis_out,
        "chapters": chapters_out,
    }


@public_router.get("/demo-brief")
def get_demo_brief(db: Session = Depends(get_db)):
    """Returns one real cached video analysis & chapters for the landing page preview (zero LLM cost)."""
    va = db.scalars(
        select(VideoAnalysis)
        .where(VideoAnalysis.status == "done", VideoAnalysis.prompt_set == STANDARD)
        .order_by(VideoAnalysis.generated_at.desc())
        .limit(1)
    ).first()
    if va is None or not va.sections:
        return {"available": False}
    meta = db.scalar(select(VideoMeta).where(VideoMeta.video_id == va.video_id))
    vc = db.scalar(select(VideoChapters).where(
        VideoChapters.video_id == va.video_id,
        VideoChapters.language == va.language,
        VideoChapters.status == "done",
    ))
    return {
        "available": True,
        "video_id": va.video_id,
        "language": va.language,
        "thumbnail_url": meta.thumbnail_url if meta else None,
        "duration_seconds": meta.length_seconds if meta else None,
        "sections": va.sections[:3],
        "chapters": (vc.chapters or [])[:5] if vc else [],
    }
