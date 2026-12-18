"""Library display defaults chosen by an admin (each user's own choice of view is kept on their device)."""
import json
from typing import Optional

from sqlalchemy.orm import Session

from .models import AppMeta, utcnow

KEY = "display_settings"
DEFAULTS = {"default_library_view": "thumbnails", "list_thumbnail_width": 120, "gallery_card_min_width": 280}
RANGES = {"list_thumbnail_width": (60, 200), "gallery_card_min_width": (160, 480)}
VIEWS = ("list", "thumbnails", "gallery")
ASPECT_RATIO = "16:9"  # YouTube thumbnails; images are never stretched


def _saved(db: Session) -> dict:
    row = db.get(AppMeta, KEY)
    try:
        data = json.loads(row.value) if row and row.value else {}
    except ValueError:
        data = {}
    return data if isinstance(data, dict) else {}


def _valid(values: dict) -> dict:
    """Keep only known keys with valid values (a broken saved value falls back to the default)."""
    out = {}
    if values.get("default_library_view") in VIEWS:
        out["default_library_view"] = values["default_library_view"]
    for key, (low, high) in RANGES.items():
        value = values.get(key)
        if isinstance(value, int) and not isinstance(value, bool) and low <= value <= high:
            out[key] = value
    return out


def get_settings(db: Session) -> dict:
    saved = _saved(db)
    current = {**DEFAULTS, **_valid(saved)}
    return {**current, "thumbnail_aspect_ratio": ASPECT_RATIO, "defaults": dict(DEFAULTS),
            "is_default": current == DEFAULTS, "updated_at": saved.get("updated_at")}


def set_settings(db: Session, changes: Optional[dict]) -> dict:
    """changes=None restores the defaults."""
    from .schemas import iso8601

    value = {} if changes is None else {**_valid(_saved(db)), **_valid(changes)}
    value["updated_at"] = iso8601(utcnow())
    row = db.get(AppMeta, KEY)
    if row is None:
        db.add(AppMeta(key=KEY, value=json.dumps(value)))
    else:
        row.value = json.dumps(value)
    db.commit()
    return get_settings(db)
