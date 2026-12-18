"""Player support: video chapters, library display settings, admin chapter instruction."""
from fastapi import APIRouter, Depends, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import chapters, display_settings, extension_settings
from .auth import current_user, require_admin
from .database import get_db
from .models import Link, User
from .podcast_messages import ApiError
from .schemas import ChapterPromptIn, ChaptersOut, DisplaySettingsIn, ExtensionSettingsIn
from .users import is_admin

router = APIRouter(prefix="/api", tags=["player"])
admin_router = APIRouter(prefix="/api", tags=["player"], dependencies=[Depends(require_admin)])

ERROR_STATUS = {"internal_error": 500}


def _video(db: Session, link_id: int, user: User) -> Link:
    link = db.scalar(select(Link).where(Link.id == link_id, Link.user_id == user.id))
    if link is None:
        raise ApiError(404, "not_found", user.language)
    if not link.video_id:
        raise ApiError(409, "not_a_video", user.language)
    return link


@router.get("/links/{link_id}/chapters", response_model=ChaptersOut)
def get_chapters(link_id: int, db: Session = Depends(get_db), user: User = Depends(current_user)):
    """Saved chapters (or their status). Never starts paid work."""
    return chapters.to_out(db, _video(db, link_id, user), user)


@router.post("/links/{link_id}/chapters", response_model=ChaptersOut)
def make_chapters(link_id: int, response: Response, force: bool = False, db: Session = Depends(get_db),
                  user: User = Depends(current_user)):
    """Saved chapters, or make them now (can take up to a minute; paid on first use of a video)."""
    link = _video(db, link_id, user)
    if force and not is_admin(user):
        raise ApiError(403, "forbidden", user.language, message_key="admin_only")
    try:
        row = chapters.build(db, link, user, force=force)
    except chapters.ChaptersBusy:
        response.status_code = 202
        return chapters.to_out(db, link, user)
    except chapters.ChaptersLimit as exc:
        raise ApiError(429, "daily_limit", user.language, params={"limit": exc.limit},
                       message_key="chapters_daily_limit", limit=exc.limit)
    out = chapters.to_out(db, link, user, row)
    if out["status"] == "error":
        raise ApiError(ERROR_STATUS.get(out["code"], 503), out["code"], user.language, retryable=True,
                       message_key=None if out["code"] != "internal_error" else "chapters_failed",
                       params={"provider": row.error_provider or "transcriptapi"})
    return out


@router.get("/display-settings")
def get_display_settings(db: Session = Depends(get_db), _user: User = Depends(current_user)):
    return display_settings.get_settings(db)


@admin_router.put("/display-settings")
def put_display_settings(body: DisplaySettingsIn, db: Session = Depends(get_db)):
    return display_settings.set_settings(db, body.model_dump(exclude_none=True))


@admin_router.delete("/display-settings")
def reset_display_settings(db: Session = Depends(get_db)):
    return display_settings.set_settings(db, None)


@admin_router.get("/chapter-prompt")
def get_chapter_prompt(db: Session = Depends(get_db)):
    return chapters.get_prompt(db)


@admin_router.put("/chapter-prompt")
def put_chapter_prompt(body: ChapterPromptIn, db: Session = Depends(get_db)):
    return chapters.set_prompt(db, body.instruction.strip())


@admin_router.delete("/chapter-prompt")
def reset_chapter_prompt(db: Session = Depends(get_db)):
    return chapters.set_prompt(db, None)


@router.get("/extension-settings")
def get_extension_settings(db: Session = Depends(get_db), _user: User = Depends(current_user)):
    """Texts shown by the Chrome extension (an admin can change them)."""
    return extension_settings.get_settings(db)


@admin_router.put("/extension-settings")
def put_extension_settings(body: ExtensionSettingsIn, db: Session = Depends(get_db)):
    return extension_settings.set_settings(db, body.model_dump(exclude_none=True))


@admin_router.delete("/extension-settings")
def reset_extension_settings(db: Session = Depends(get_db)):
    return extension_settings.set_settings(db, None)
