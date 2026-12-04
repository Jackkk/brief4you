from datetime import datetime, timezone
from typing import Optional
from urllib.parse import urlparse

from pydantic import BaseModel, ConfigDict, Field, field_serializer, field_validator, model_validator

MAX_URL_LENGTH = 2048
MAX_TITLE_LENGTH = 500


def validate_http_url(value: str) -> str:
    value = value.strip()
    parsed = urlparse(value)
    if parsed.scheme.lower() not in ("http", "https") or not parsed.netloc:
        raise ValueError("url must be a valid http:// or https:// URL")
    if len(value) > MAX_URL_LENGTH:
        raise ValueError(f"url must be at most {MAX_URL_LENGTH} characters")
    return value


def clean_title(value: Optional[str]) -> Optional[str]:
    if value is None:
        return None
    value = value.strip()
    return value or None


class LinkCreate(BaseModel):
    url: str
    title: Optional[str] = Field(default=None, max_length=MAX_TITLE_LENGTH)

    _check_url = field_validator("url")(validate_http_url)
    _check_title = field_validator("title")(clean_title)


class LinkUpdate(BaseModel):
    """Partial update: only the fields present in the request body are changed."""

    url: Optional[str] = None
    title: Optional[str] = Field(default=None, max_length=MAX_TITLE_LENGTH)

    @field_validator("url")
    @classmethod
    def _check_url(cls, value: Optional[str]) -> Optional[str]:
        return None if value is None else validate_http_url(value)

    _check_title = field_validator("title")(clean_title)

    @model_validator(mode="after")
    def _url_not_null(self):
        if "url" in self.model_fields_set and self.url is None:
            raise ValueError("url cannot be null")
        return self


class LinkOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    url: str
    title: Optional[str]
    created_at: datetime
    updated_at: datetime

    @field_serializer("created_at", "updated_at")
    def _iso8601(self, value: datetime) -> str:
        # Always UTC, second precision, "Z" suffix (e.g. 2026-12-04T21:30:00Z):
        # parses with Swift's default .iso8601 decoder and JavaScript's Date.
        if value.tzinfo is None:
            value = value.replace(tzinfo=timezone.utc)
        return value.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
