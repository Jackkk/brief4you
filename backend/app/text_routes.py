"""Public (cached + ETag) and admin endpoints for editable UI texts and change history."""
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from . import text_ai_service, text_service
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


class AddLanguageIn(BaseModel):
    lang: str = Field(min_length=2, max_length=10)
    label: str = Field(default="", max_length=60)


class ReviewLangIn(BaseModel):
    lang: str = Field(min_length=2, max_length=10)
    label: str = Field(default="", max_length=60)


class ReviewKeepIn(BaseModel):
    key: str = Field(min_length=1, max_length=320)
    platform: str = Field(min_length=1, max_length=30)
    lang: str = Field(min_length=2, max_length=10)
    keep: bool


class ReviewTranslateIn(BaseModel):
    key: str = Field(min_length=1, max_length=320)
    platform: str = Field(min_length=1, max_length=30)
    lang: str = Field(min_length=2, max_length=10)
    label: str = Field(default="", max_length=60)


class ReviewEditIn(BaseModel):
    key: str = Field(min_length=1, max_length=320)
    platform: str = Field(min_length=1, max_length=30)
    lang: str = Field(min_length=2, max_length=10)
    value: str = Field(max_length=5000)


class ReviewSettingsIn(BaseModel):
    international_words: Optional[List[str]] = None
    prompt: Optional[str] = Field(default=None, max_length=8000)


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


@admin_router.post("/languages")
def admin_add_language(
    payload: AddLanguageIn,
    user: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    """Add a new UI language by AI-translating all English strings in batches."""
    actor = user.email or user.name or str(user.id)
    try:
        return text_ai_service.add_language_with_ai(db, payload.lang, payload.label, actor=actor)
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from None
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=str(exc)) from None


@admin_router.get("/reviews")
def admin_get_reviews(db: Session = Depends(get_db)):
    """Cached `{lang: {total, resolved}}` summaries for the Review X/Y badges."""
    return {"summaries": text_ai_service.get_all_review_summaries(db)}


@admin_router.get("/review/items")
def admin_get_review_items(lang: str = Query(min_length=2, max_length=10), db: Session = Depends(get_db)):
    """Instant DB-only load of flagged/reviewed items for a language (zero LLM calls)."""
    return text_ai_service._review_items_for_lang(db, text_ai_service._clean_lang_code(lang))


@admin_router.get("/review/settings")
def admin_get_review_settings(db: Session = Depends(get_db)):
    """Return configurable INTERNATIONAL_WORDS and check prompt."""
    return text_ai_service.get_check_settings(db)


@admin_router.put("/review/settings")
def admin_put_review_settings(payload: ReviewSettingsIn, db: Session = Depends(get_db)):
    return text_ai_service.set_check_settings(
        db,
        international_words=payload.international_words,
        prompt=payload.prompt,
    )


@admin_router.delete("/review/settings")
def admin_reset_review_settings(db: Session = Depends(get_db)):
    return text_ai_service.reset_check_settings(db)


@admin_router.get("/review/progress")
def admin_get_review_progress(lang: str = Query(min_length=2, max_length=10)):
    """Live progress percentage while a language review is running."""
    prog = text_ai_service.get_review_progress(lang)
    return prog or {"checked": 0, "total": 0, "percent": 0, "running": False}


@admin_router.post("/review/edit")
def admin_review_edit(
    payload: ReviewEditIn,
    user: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    """Save a manual edit inside the Review modal and auto-mark the row as 'resolved' (Reviewed)."""
    actor = user.email or user.name or str(user.id)
    try:
        return text_ai_service.save_manual_review_edit(
            db, payload.key, payload.platform, payload.lang, payload.value, actor=actor
        )
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from None


@admin_router.post("/review")
def admin_review_language(payload: ReviewLangIn, db: Session = Depends(get_db)):
    """Smart delta AI naturalness check for one language (skips unchanged ok/keep rows)."""
    try:
        return text_ai_service.review_language_texts(db, payload.lang, payload.label)
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from None
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=str(exc)) from None


@admin_router.post("/review/keep")
def admin_review_keep(payload: ReviewKeepIn, db: Session = Depends(get_db)):
    """Toggle `keep` on a flagged review row (persisted in DB)."""
    try:
        return text_ai_service.set_review_keep(db, payload.key, payload.platform, payload.lang, payload.keep)
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from None


@admin_router.post("/review/translate")
def admin_review_translate(
    payload: ReviewTranslateIn,
    user: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    """Apply pre-computed AI suggestion (instant) or fallback to Gemini translate, saving history."""
    actor = user.email or user.name or str(user.id)
    try:
        return text_ai_service.translate_review_item(
            db, payload.key, payload.platform, payload.lang, payload.label, actor=actor
        )
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from None
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(status_code=status.HTTP_502_BAD_GATEWAY, detail=str(exc)) from None
