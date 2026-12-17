"""Shared monthly podcast budget: reserve the maximum possible cost BEFORE spending, settle each step after.

All changes are single conditional UPDATE statements, so two requests at the same time can never reserve
more than the cap together (the database serialises updates of the same month row).
Amounts are app estimates at list prices (see pricing.py), never a provider invoice.
"""
from datetime import datetime, timezone

from sqlalchemy import update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .config import get_podcast_monthly_budget_usd
from .models import PodcastBudgetMonth
from .pricing import MICROS, usd


def current_month() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m")


def cap_micros() -> int:
    return int(round(get_podcast_monthly_budget_usd() * MICROS))


def _ensure_month(db: Session, month: str) -> None:
    if db.get(PodcastBudgetMonth, month) is not None:
        return
    try:
        with db.begin_nested():
            db.add(PodcastBudgetMonth(month=month, reserved_micros=0, spent_micros=0))
    except IntegrityError:
        pass  # created at the same moment by another request


def reserve(db: Session, month: str, amount: int) -> bool:
    """Holds `amount` if reserved + spent + amount stays within the cap. Caller commits."""
    _ensure_month(db, month)
    if amount <= 0:
        return True
    m = PodcastBudgetMonth
    result = db.execute(
        update(m)
        .where(m.month == month, m.reserved_micros + m.spent_micros + amount <= cap_micros())
        .values(reserved_micros=m.reserved_micros + amount)
        .execution_options(synchronize_session=False)
    )
    return result.rowcount == 1


def settle(db: Session, month: str, release_amount: int, charge: int) -> None:
    """Moves `release_amount` out of the reservation and counts `charge` as spent. Caller commits."""
    _ensure_month(db, month)
    m = PodcastBudgetMonth
    db.execute(
        update(m)
        .where(m.month == month)
        .values(reserved_micros=m.reserved_micros - release_amount, spent_micros=m.spent_micros + charge)
        .execution_options(synchronize_session=False)
    )


def status(db: Session, note: str = "") -> dict:
    month = current_month()
    row = db.get(PodcastBudgetMonth, month)
    if row is not None:
        db.refresh(row)
    reserved = row.reserved_micros if row else 0
    spent = row.spent_micros if row else 0
    cap = cap_micros()
    return {
        "month": month,
        "cap_usd": usd(cap),
        "spent_usd": usd(spent),
        "reserved_usd": usd(reserved),
        "remaining_usd": usd(max(0, cap - spent - reserved)),
        "note": note,
    }
