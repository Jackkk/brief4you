"""Admin & Owner endpoints: usage/cost dashboard, user roles, owner pricing & visibility settings."""
from typing import Literal, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import admin_settings, perf, runtime_config, usage
from .auth import invalidate_user, require_admin, require_owner
from .config import get_podcast_monthly_budget_usd
from .database import get_db
from .models import User
from .schemas import iso8601
from .users import is_owner, user_role

router = APIRouter(prefix="/api/admin", tags=["admin"], dependencies=[Depends(require_admin)])
owner_router = APIRouter(prefix="/api/admin", tags=["owner"], dependencies=[Depends(require_owner)])


class RoleUpdateIn(BaseModel):
    role: Literal["user", "admin"]


class PricingUpdateIn(BaseModel):
    gemini_llm_input_per_m: Optional[float] = Field(default=None, ge=0, le=1000)
    gemini_llm_output_per_m: Optional[float] = Field(default=None, ge=0, le=1000)
    gemini_tts_input_per_m: Optional[float] = Field(default=None, ge=0, le=1000)
    gemini_tts_output_per_m: Optional[float] = Field(default=None, ge=0, le=1000)
    fish_tts_per_m_bytes: Optional[float] = Field(default=None, ge=0, le=1000)
    transcript_api_per_credit: Optional[float] = Field(default=None, ge=0, le=10)
    s3_gb_month: Optional[float] = Field(default=None, ge=0, le=100)


class OwnerSettingsUpdateIn(BaseModel):
    admin_can_see_costs: Optional[bool] = None
    pricing: Optional[PricingUpdateIn] = None
    reset_pricing: bool = False


class RssPoliciesUpdateIn(BaseModel):
    eager_mode_allowed: Optional[bool] = None
    eager_plans: Optional[dict] = None
    retention_days: Optional[dict] = None
    auto_podcast_plans: Optional[dict] = None
    auto_analyze_capture_plans: Optional[dict] = None


class ChatModelsUpdateIn(BaseModel):
    free: Optional[str] = Field(default=None, max_length=100)
    admin: Optional[str] = Field(default=None, max_length=100)
    owner: Optional[str] = Field(default=None, max_length=100)


class RuntimeConfigUpdateIn(BaseModel):
    values: Optional[dict] = None
    reset: bool = False


def _user_row(u: User) -> dict:
    return {
        "id": u.id,
        "email": u.email,
        "name": u.name,
        "image": u.image,
        "role": user_role(u),
        "language": u.language,
        "created_at": iso8601(u.created_at),
    }


@router.get("/dashboard")
def get_dashboard(
    period: usage.Period = Query(default="month"),
    user: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    """Volume and (when permitted) cost analytics by day / week / month / year."""
    owner = is_owner(user)
    include_costs = owner or admin_settings.admin_can_see_costs(db)
    return usage.build_dashboard(db, period=period, include_costs=include_costs, include_users=owner)


@router.get("/users")
def list_users(db: Session = Depends(get_db)):
    """All signed-up users with their effective role (owner / admin / user)."""
    users = db.scalars(select(User).order_by(User.created_at.asc())).all()
    return [_user_row(u) for u in users]


@owner_router.patch("/users/{user_id}/role")
def update_user_role(user_id: str, payload: RoleUpdateIn, db: Session = Depends(get_db)):
    """Owner only: promote a user to admin or demote an admin back to user."""
    target = db.get(User, user_id)
    if target is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="User not found")
    if is_owner(target):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Cannot change the owner's role")
    # Store "demoted" when demoting an email listed in ADMIN_EMAILS so the env list does not re-promote them.
    target.role = "admin" if payload.role == "admin" else "demoted"
    db.commit()
    invalidate_user(target.id)
    db.refresh(target)
    return _user_row(target)


@owner_router.get("/owner-settings")
def get_owner_settings(db: Session = Depends(get_db)):
    """Owner only: cost visibility toggle for admins and editable unit pricing."""
    return {
        "admin_can_see_costs": admin_settings.admin_can_see_costs(db),
        "pricing": admin_settings.get_effective_pricing(db),
        "default_pricing": admin_settings.default_pricing(),
        "monthly_budget_usd": get_podcast_monthly_budget_usd(),
    }


@owner_router.put("/owner-settings")
def update_owner_settings(payload: OwnerSettingsUpdateIn, db: Session = Depends(get_db)):
    """Owner only: save admin cost visibility toggle and/or provider unit pricing."""
    if payload.admin_can_see_costs is not None:
        admin_settings.set_admin_can_see_costs(db, payload.admin_can_see_costs)
    if payload.reset_pricing:
        admin_settings.set_pricing_overrides(db, None)
    elif payload.pricing is not None:
        values = {k: getattr(payload.pricing, k) for k in payload.pricing.model_fields_set}
        admin_settings.set_pricing_overrides(db, values)
    return {
        "admin_can_see_costs": admin_settings.admin_can_see_costs(db),
        "pricing": admin_settings.get_effective_pricing(db),
        "default_pricing": admin_settings.default_pricing(),
        "monthly_budget_usd": get_podcast_monthly_budget_usd(),
    }


@router.get("/rss-policies")
def get_rss_policies(db: Session = Depends(get_db)):
    """Admin & Owner: RSS eager summarization, retention period (days or infinite), and auto-podcast plan rules."""
    return admin_settings.get_rss_policies(db)


@router.put("/rss-policies")
def update_rss_policies(payload: RssPoliciesUpdateIn, db: Session = Depends(get_db)):
    """Admin & Owner: update RSS eager mode, retention per plan, and auto-podcast plan access."""
    updates = {k: getattr(payload, k) for k in payload.model_fields_set}
    return admin_settings.set_rss_policies(db, updates)


@router.get("/chat-models")
def get_chat_models(db: Session = Depends(get_db)):
    """Admin & Owner: Gemini model configured for document chat per plan tier (free / admin / owner)."""
    from .config import get_gemini_model

    return {
        "models": admin_settings.get_chat_models(db),
        "default_model": get_gemini_model(),
    }


@router.put("/chat-models")
def update_chat_models(payload: ChatModelsUpdateIn, db: Session = Depends(get_db)):
    """Admin & Owner: update the Gemini model used for document chat per plan tier."""
    from .config import get_gemini_model

    updates = {k: getattr(payload, k) for k in payload.model_fields_set}
    return {
        "models": admin_settings.set_chat_models(db, updates),
        "default_model": get_gemini_model(),
    }


@router.get("/performance")
def get_performance(db: Session = Depends(get_db)):
    """Admin & Owner: live API latency, SQL query counts, DB ping RTT, pool & memory diagnostics."""
    return perf.build_snapshot(db)


@router.post("/performance/reset")
def reset_performance():
    """Admin & Owner: clear in-memory performance samples and slow-request log."""
    perf.reset()
    return {"ok": True}


@router.post("/performance/probe")
def probe_performance(db: Session = Depends(get_db)):
    """Admin & Owner: run a live 5-ping DB round-trip & table count probe."""
    return perf.run_db_probe(db, pings=5)


@router.get("/config")
def get_runtime_config(db: Session = Depends(get_db)):
    """Admin & Owner: tunable runtime configuration (models, voices, quotas, budgets, PDF limits)."""
    return runtime_config.get_payload(db)


@router.put("/config")
def update_runtime_config(payload: RuntimeConfigUpdateIn, db: Session = Depends(get_db)):
    """Admin & Owner: update runtime config overrides in AppMeta (env vars stay as defaults)."""
    return runtime_config.update_overrides(db, payload.values, reset=payload.reset)
