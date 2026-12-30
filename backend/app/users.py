"""Users: created/updated from the Neon Auth sign-in, admin rule, profile language."""
from typing import Optional

from sqlalchemy import update
from sqlalchemy.orm import Session

from .config import get_admin_emails, get_legacy_owner_email, get_owner_email
from .models import LANGUAGES, Link, User


def is_owner(user: User) -> bool:
    return bool(user.email_verified) and user.email.lower() == get_owner_email()


def user_role(user: User) -> str:
    """Effective role: 'owner', 'admin', or 'user'. OWNER_EMAIL is always owner."""
    if is_owner(user):
        return "owner"
    if not user.email_verified:
        return "user"
    if user.role == "admin":
        return "admin"
    if user.role == "user" and user.email.lower() in get_admin_emails():
        return "admin"
    return "user"


def is_admin(user: User) -> bool:
    return user_role(user) in ("owner", "admin")


def user_plan(user: User) -> str:
    """Effective plan tier key for policy lookups: 'owner', 'admin', or 'free'."""
    role = user_role(user)
    return role if role in ("owner", "admin") else "free"


def effective_preferred_languages(user: User) -> list:
    """Ordered list of the user's preferred languages, always including `user.language` first."""
    base = user.language if user.language in LANGUAGES else (user.language or "en")
    raw = user.preferred_languages if isinstance(user.preferred_languages, list) else []
    cleaned = []
    for code in raw:
        val = str(code or "").strip()
        if val and val not in cleaned:
            cleaned.append(val)
    if base not in cleaned:
        cleaned.insert(0, base)
    if not cleaned:
        cleaned = ["en", "fr"]
    elif len(cleaned) == 1 and cleaned[0] in ("en", "fr"):
        other = "fr" if cleaned[0] == "en" else "en"
        cleaned.append(other)
    return cleaned


def language_from_header(accept_language: Optional[str]) -> str:
    """'fr-FR,fr;q=0.9,en;q=0.8' -> 'fr'. Only the first (preferred) language counts."""
    first = (accept_language or "").split(",")[0].strip().lower()
    return "fr" if first.startswith("fr") else "en"


def upsert_user(db: Session, claims: dict, accept_language: Optional[str] = None) -> User:
    """Create the user on first sign-in, refresh email/name/picture on the next ones."""
    user = db.get(User, claims["sub"])
    if user is None:
        user = User(id=claims["sub"], language=language_from_header(accept_language))
        db.add(user)
    user.email = (claims.get("email") or "").strip().lower()
    user.email_verified = bool(claims.get("emailVerified"))
    user.name = claims.get("name") or None
    user.image = claims.get("image") or None
    if user.language not in LANGUAGES:
        user.language = "en"
    if is_owner(user):
        user.role = "owner"
    elif user.role not in ("admin", "user", "demoted"):
        user.role = "admin" if (user.email_verified and user.email in get_admin_emails()) else "user"
    db.commit()
    claim_legacy_links(db, user)
    return user


def claim_legacy_links(db: Session, user: User) -> None:
    """Links saved before sign-in existed (no owner) go to LEGACY_OWNER_EMAIL when that person signs in."""
    if user.email_verified and user.email == get_legacy_owner_email():
        db.execute(update(Link).where(Link.user_id.is_(None)).values(user_id=user.id))
        db.commit()
