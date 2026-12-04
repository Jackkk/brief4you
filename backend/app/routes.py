from typing import List

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from .auth import require_api_key
from .database import get_db
from .models import Link, utcnow
from .schemas import LinkCreate, LinkOut, LinkUpdate

router = APIRouter(prefix="/api", tags=["links"], dependencies=[Depends(require_api_key)])


def _get_or_404(db: Session, link_id: int) -> Link:
    link = db.get(Link, link_id)
    if link is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Link not found")
    return link


@router.get("/links", response_model=List[LinkOut])
def list_links(db: Session = Depends(get_db)):
    return db.scalars(select(Link).order_by(Link.created_at.desc(), Link.id.desc())).all()


@router.post("/links", response_model=LinkOut, status_code=status.HTTP_201_CREATED)
def create_link(payload: LinkCreate, db: Session = Depends(get_db)):
    link = Link(url=payload.url, title=payload.title)
    db.add(link)
    db.commit()
    db.refresh(link)
    return link


@router.get("/links/{link_id}", response_model=LinkOut)
def get_link(link_id: int, db: Session = Depends(get_db)):
    return _get_or_404(db, link_id)


@router.put("/links/{link_id}", response_model=LinkOut)
def update_link(link_id: int, payload: LinkUpdate, db: Session = Depends(get_db)):
    link = _get_or_404(db, link_id)
    for field in payload.model_fields_set:
        setattr(link, field, getattr(payload, field))
    link.updated_at = utcnow()
    db.commit()
    db.refresh(link)
    return link


@router.delete("/links/{link_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_link(link_id: int, db: Session = Depends(get_db)):
    link = _get_or_404(db, link_id)
    db.delete(link)
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
