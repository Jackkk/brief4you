"""Public (cached + ETag) and admin endpoints for editable UI texts and change history."""
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from . import text_service
from .auth import require_admin
from .database import get_db
from .models import User

public_router = APIRouter(prefix="/api", tags=["texts"])
admin_router = APIRouter(prefix="/api/admin/texts", tags=["admin-texts"], dependencies=[Depends(require_admin)])


class TextChangeIn(BaseModel):
    key: str = Field(min_length=1, max_length=320)
    platform: str = Field(min_length=1, max_length=30)
    lang: str = Field(min_length=2, max_length=10)
    value: str = Field(max_length=5000)


class BatchUpdateIn(BaseModel):
    changes: List[TextChangeIn] = Field(default_factory=list, max_length=500)


class ResetTextIn(BaseModel):
    key: str = Field(min_length=1, max_length=320)
    platform: str = Field(min_length=1, max_length=30)
    lang: str = Field(min_length=2, max_length=10)


class LanguageRequestIn(BaseModel):
    platform: str = Field(default="web", max_length=20)
    lang: str = Field(min_length=2, max_length=32)


@public_router.post("/languages/request", status_code=status.HTTP_204_NO_CONTENT)
def record_language_request(payload: LanguageRequestIn, db: Session = Depends(get_db)):
    """Anonymous ping recording requested UI language by platform (powers Admin → Languages)."""
    text_service.record_language_demand(db, payload.platform, payload.lang)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@public_router.get("/admin/languages", dependencies=[Depends(require_admin)])
def admin_language_demand(db: Session = Depends(get_db)):
    """Aggregated language demand by platform and live UI translation coverage."""
    return text_service.get_language_demand_summary(db)


@public_router.get("/texts")
def get_texts(
    request: Request,
    response: Response,
    platform: Optional[str] = Query(default=None),
    lang: Optional[str] = Query(default=None),
    db: Session = Depends(get_db),
):
    """Public, cached override dictionary with ETag support (304 Not Modified when unchanged)."""
    data = text_service.get_public_overrides(db, platform=platform, lang=lang)
    etag = f'"texts-v{data["version"]}-{platform or "all"}-{lang or "all"}"'
    inm = request.headers.get("if-none-match")
    if inm and inm.strip() == etag:
        return Response(status_code=status.HTTP_304_NOT_MODIFIED, headers={"ETag": etag, "Cache-Control": "no-cache"})
    response.headers["ETag"] = etag
    response.headers["Cache-Control"] = "no-cache"
    return data


@admin_router.get("")
def admin_list_texts(db: Session = Depends(get_db)):
    return text_service.list_admin_texts(db)


@admin_router.put("")
def admin_save_texts(
    payload: BatchUpdateIn,
    user: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    actor = user.email or user.name or str(user.id)
    changes = [c.model_dump() for c in payload.changes]
    return text_service.apply_batch_updates(db, changes, actor=actor)


@admin_router.get("/history")
def admin_text_history(
    key: str = Query(min_length=1, max_length=320),
    platform: str = Query(min_length=1, max_length=30),
    lang: str = Query(min_length=2, max_length=10),
    db: Session = Depends(get_db),
):
    return {"items": text_service.get_history(db, key=key, platform=platform, lang=lang)}


@admin_router.post("/reset")
def admin_reset_text(
    payload: ResetTextIn,
    user: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    actor = user.email or user.name or str(user.id)
    res = text_service.reset_text(db, key=payload.key, platform=payload.platform, lang=payload.lang, actor=actor)
    if res.get("updated") == 0 and "value" not in res:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Text entry not found")
    return res
