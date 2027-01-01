"""Sign-in endpoints for the web app and the iPhone app (see README "Sign-in")."""
import base64
import hashlib
import secrets
from datetime import timedelta
from urllib.parse import urlencode

from fastapi import APIRouter, Depends, HTTPException, Response, Security, status
from fastapi.security import HTTPAuthorizationCredentials
from sqlalchemy import delete, select, update
from sqlalchemy.orm import Session

from . import admin_settings
from .analysis import analyses_today, daily_limit
from .auth import (TOKEN_PREFIX, as_utc, bearer, current_user, hash_secret, invalidate_token,
                   invalidate_user, issue_token, neon_user)
from .config import get_mobile_redirect_uris, get_neon_auth_url
from .database import get_db
from .models import ApiToken, MobileAuthCode, User, utcnow
from .schemas import (ConfigOut, MeOut, MobileAuthorizeIn, MobileAuthorizeOut, MobileTokenIn, TokenOut)
from .users import effective_preferred_languages, is_admin, is_owner, user_role

CODE_LIFETIME = timedelta(minutes=5)

public_router = APIRouter(prefix="/api", tags=["auth"])


def me_out(db: Session, user: User) -> MeOut:
    role = user_role(user)
    owner = is_owner(user)
    admin = is_admin(user)
    plan_tier = "owner" if owner else ("admin" if admin else "free")
    can_see_costs = owner or (admin and admin_settings.admin_can_see_costs(db))
    auto_capture = admin_settings.is_auto_analyze_capture_enabled_for_plan(db, plan_tier)
    return MeOut(
        id=user.id, email=user.email, name=user.name, image=user.image, language=user.language,
        preferred_languages=effective_preferred_languages(user),
        platforms=list(user.platforms or []) if isinstance(user.platforms, list) else [],
        onboarding_completed_at=user.onboarding_completed_at,
        role=role, is_admin=admin, is_owner=owner, can_see_costs=can_see_costs,
        daily_limit=daily_limit(user), analyses_today=analyses_today(db, user),
        auto_analyze_on_capture=auto_capture,
    )


@public_router.get("/config", response_model=ConfigOut)
def get_config():
    """Public settings the web app needs before sign-in."""
    return ConfigOut(neon_auth_url=get_neon_auth_url() or None,
                     mobile_redirect_uris=sorted(get_mobile_redirect_uris()))


@public_router.post("/auth/session", response_model=TokenOut)
def create_web_session(user: User = Depends(neon_user), db: Session = Depends(get_db)):
    """Web app: exchange the Neon JWT (Authorization: Bearer <jwt>) for a long-lived app token."""
    token, expires_at = issue_token(db, user, "web")
    return TokenOut(token=token, expires_at=expires_at, user=me_out(db, user))


@public_router.post("/auth/mobile/authorize", response_model=MobileAuthorizeOut)
def mobile_authorize(payload: MobileAuthorizeIn, user: User = Depends(neon_user), db: Session = Depends(get_db)):
    """Called by the /mobile-login page once the user signed in with Google (Bearer = Neon JWT).

    Creates a one-time code for that Neon-verified user and returns the URL that sends it back to the app.
    """
    if payload.redirect_uri not in get_mobile_redirect_uris():  # exact match only
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="redirect_uri is not allowed")
    code = secrets.token_urlsafe(32)
    db.execute(delete(MobileAuthCode).where(MobileAuthCode.expires_at < utcnow() - timedelta(days=1)))
    db.add(MobileAuthCode(
        code_hash=hash_secret(code), user_id=user.id, code_challenge=payload.code_challenge,
        redirect_uri=payload.redirect_uri, expires_at=utcnow() + CODE_LIFETIME,
    ))
    db.commit()
    query = urlencode({"code": code, "state": payload.state})
    return MobileAuthorizeOut(redirect_url=f"{payload.redirect_uri}?{query}")


@public_router.post("/auth/mobile/token", response_model=TokenOut)
def mobile_token(payload: MobileTokenIn, db: Session = Depends(get_db)):
    """iPhone app: exchange the one-time code + PKCE code_verifier for a long-lived app token."""
    invalid = HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid or expired code")
    row = db.scalar(select(MobileAuthCode).where(MobileAuthCode.code_hash == hash_secret(payload.code)))
    if row is None or row.used_at is not None or as_utc(row.expires_at) <= utcnow():
        raise invalid
    challenge = base64.urlsafe_b64encode(hashlib.sha256(payload.code_verifier.encode()).digest()).rstrip(b"=")
    if not secrets.compare_digest(challenge.decode(), row.code_challenge):
        raise invalid
    # Mark it used; the WHERE makes sure two requests at the same moment can't both use it.
    used = db.execute(
        update(MobileAuthCode).where(MobileAuthCode.id == row.id, MobileAuthCode.used_at.is_(None))
        .values(used_at=utcnow())
    )
    db.commit()
    user = db.get(User, row.user_id)
    if used.rowcount != 1 or user is None:
        raise invalid
    token, expires_at = issue_token(db, user, "mobile")
    return TokenOut(token=token, expires_at=expires_at, user=me_out(db, user))


@public_router.post("/auth/logout", status_code=status.HTTP_204_NO_CONTENT)
def logout(
    credentials: HTTPAuthorizationCredentials = Security(bearer),
    _user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    """Revokes the app token used for this request."""
    if credentials is not None and credentials.credentials.startswith(TOKEN_PREFIX):
        thash = hash_secret(credentials.credentials)
        db.execute(delete(ApiToken).where(ApiToken.token_hash == thash))
        db.commit()
        invalidate_token(thash)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@public_router.delete("/me", status_code=status.HTTP_204_NO_CONTENT)
def delete_my_account(
    user: User = Depends(current_user),
    db: Session = Depends(get_db),
):
    """Permanently delete the signed-in user's account and private data (Apple Guideline 5.1.1(v)).

    Shared video transcripts/analyses are preserved (not owned by any single user).
    """
    from .models import (
        AppMeta,
        ChatMessage,
        Link,
        Podcast,
        PodcastQueueItem,
        PodcastSchedule,
        PodcastSchedulePost,
        Project,
        RssFeed,
        UserMessage,
    )

    uid = user.id
    invalidate_user(uid)
    # Remove private podcast RSS token if present.
    db.execute(delete(AppMeta).where(AppMeta.key == f"rss_token:{uid}"))
    # Delete user-owned rows (explicitly for SQLite compatibility and non-FK user_id tables).
    db.execute(delete(ChatMessage).where(ChatMessage.user_id == uid))
    db.execute(delete(PodcastQueueItem).where(PodcastQueueItem.user_id == uid))
    sched_ids = list(db.scalars(select(PodcastSchedule.id).where(PodcastSchedule.user_id == uid)).all())
    if sched_ids:
        db.execute(delete(PodcastSchedulePost).where(PodcastSchedulePost.schedule_id.in_(sched_ids)))
    db.execute(delete(PodcastSchedule).where(PodcastSchedule.user_id == uid))
    db.execute(delete(UserMessage).where(UserMessage.user_id == uid))
    db.execute(delete(RssFeed).where(RssFeed.user_id == uid))
    db.execute(delete(Podcast).where(Podcast.user_id == uid))
    db.execute(delete(Project).where(Project.user_id == uid))
    db.execute(delete(Link).where(Link.user_id == uid))
    db.execute(delete(ApiToken).where(ApiToken.user_id == uid))
    db.execute(delete(MobileAuthCode).where(MobileAuthCode.user_id == uid))
    db.delete(user)
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
