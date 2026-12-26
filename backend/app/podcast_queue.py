"""The user's podcast list: items to put in the next podcast, from any project.

Filled by "Add to podcast list" (Chrome extension, web); the web Podcast page pre-selects these items.
Creating a podcast removes the items it used from the list. Removing an item from the list never deletes it.
"""
from typing import List

from fastapi import APIRouter, Depends, Response, status
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import delete, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from . import events
from .auth import current_user
from .database import get_db
from .models import Link, PodcastQueueItem, User, utcnow
from .podcast_messages import ApiError
from .podcast_script import MAX_LINKS
from .schemas import LinkOut, iso8601, unique_ids

router = APIRouter(prefix="/api", tags=["podcasts"], dependencies=[Depends(current_user)])

MAX_ITEMS = MAX_LINKS  # a podcast uses at most this many items


class QueueIn(BaseModel):
    link_ids: List[int] = Field(min_length=1, max_length=MAX_ITEMS)
    _check_ids = field_validator("link_ids")(unique_ids)


def _rows(db: Session, user: User):
    return db.execute(
        select(PodcastQueueItem, Link).join(Link, Link.id == PodcastQueueItem.link_id)
        .where(PodcastQueueItem.user_id == user.id, Link.user_id == user.id)
        .order_by(PodcastQueueItem.added_at, PodcastQueueItem.id)
    ).all()


def queue_out(db: Session, user: User) -> dict:
    rows = _rows(db, user)
    return {
        "link_ids": [link.id for _item, link in rows],
        "items": [{"link_id": link.id, "added_at": iso8601(item.added_at),
                   "link": LinkOut.model_validate(link).model_dump(mode="json")} for item, link in rows],
        "max_items": MAX_ITEMS,
    }


def remove_items(db: Session, user: User, link_ids: List[int]) -> None:
    """Called when a podcast is created with these items (no commit: part of the caller's transaction)."""
    db.execute(delete(PodcastQueueItem).where(PodcastQueueItem.user_id == user.id,
                                              PodcastQueueItem.link_id.in_(link_ids)))


@router.get("/podcast-queue")
def get_queue(user: User = Depends(current_user), db: Session = Depends(get_db)):
    return queue_out(db, user)


@router.post("/podcast-queue")
def add_to_queue(body: QueueIn, user: User = Depends(current_user), db: Session = Depends(get_db)):
    """Adds the user's own items (already listed ones are kept as they are). Answers with the whole list."""
    owned = set(db.scalars(select(Link.id).where(Link.id.in_(body.link_ids), Link.user_id == user.id)))
    if len(owned) != len(body.link_ids):
        raise ApiError(404, "not_found", user.language)  # other users' items look like they don't exist
    listed = {link.id for _item, link in _rows(db, user)}
    new = [i for i in body.link_ids if i not in listed]
    if len(listed) + len(new) > MAX_ITEMS:
        raise ApiError(422, "podcast_queue_full", user.language, {"max": MAX_ITEMS}, max_items=MAX_ITEMS)
    for link_id in new:
        db.add(PodcastQueueItem(user_id=user.id, link_id=link_id, added_at=utcnow()))
    try:
        db.commit()
        if new:
            events.notify(user.id, "queue")
    except IntegrityError:  # the same item added at the same moment by another request
        db.rollback()
    return queue_out(db, user)


@router.delete("/podcast-queue/{link_id}")
def remove_from_queue(link_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    remove_items(db, user, [link_id])
    db.commit()
    events.notify(user.id, "queue")
    return queue_out(db, user)


@router.delete("/podcast-queue", status_code=status.HTTP_204_NO_CONTENT)
def clear_queue(user: User = Depends(current_user), db: Session = Depends(get_db)):
    db.execute(delete(PodcastQueueItem).where(PodcastQueueItem.user_id == user.id))
    db.commit()
    events.notify(user.id, "queue")
    return Response(status_code=status.HTTP_204_NO_CONTENT)
