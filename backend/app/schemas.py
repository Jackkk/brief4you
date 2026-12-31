from datetime import datetime, timezone
from typing import List, Literal, Optional
from urllib.parse import urlparse

from pydantic import BaseModel, ConfigDict, Field, field_serializer, field_validator, model_validator

MAX_URL_LENGTH = 2048
MAX_TITLE_LENGTH = 500
MAX_PROMPT_TITLE_LENGTH = 200
MAX_INSTRUCTION_LENGTH = 4000
MAX_PROJECT_NAME_LENGTH = 100


def iso8601(value: datetime) -> str:
    # Always UTC, second precision, "Z" suffix (e.g. 2026-12-04T21:30:00Z):
    # parses with Swift's default .iso8601 decoder and JavaScript's Date.
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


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


def unique_ids(value: List[int]) -> List[int]:
    return list(dict.fromkeys(value))  # duplicates removed, order kept


class LinkCreate(BaseModel):
    url: str
    title: Optional[str] = Field(default=None, max_length=MAX_TITLE_LENGTH)
    # Projects to ADD the saved item to (its other projects are kept).
    project_ids: List[int] = Field(default_factory=list)
    # When True, save immediately and run any needed AI analysis in a background task.
    analyze_in_background: bool = False

    _check_project_ids = field_validator("project_ids")(unique_ids)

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


class SectionOut(BaseModel):
    prompt_id: int
    title: str
    content: str  # Markdown


class AnalysisOut(BaseModel):
    model: str
    generated_at: datetime
    language: str  # "en" or "fr"
    sections: List[SectionOut]

    @field_serializer("generated_at")
    def _iso8601(self, value: datetime) -> str:
        return iso8601(value)


class DocumentOut(BaseModel):
    """An imported PDF (Link.document). The file itself is at GET /api/links/{id}/document."""

    model_config = ConfigDict(from_attributes=True)

    filename: str
    source_url: Optional[str]  # null: uploaded from a device
    size_bytes: int
    page_count: int
    pages_read: int
    pages_without_text: int
    text_chars: int
    text_truncated: bool
    analysis_input_truncated: bool
    text_layer: Literal["full", "partial", "none"]
    analysis_mode: Optional[Literal["text", "pages"]]
    analysis_pages_not_covered: int


class DocumentFromUrlIn(BaseModel):
    url: str
    title: Optional[str] = Field(default=None, max_length=MAX_TITLE_LENGTH)
    project_ids: List[int] = Field(default_factory=list)

    _check_url = field_validator("url")(validate_http_url)
    _check_title = field_validator("title")(clean_title)
    _check_project_ids = field_validator("project_ids")(unique_ids)


class LinkOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    url: str
    title: Optional[str]
    created_at: datetime
    updated_at: datetime
    video_id: Optional[str]  # YouTube video id, null for other links
    language: Optional[str]  # language of the analysis of this entry ("en" / "fr")
    analysis_status: Literal["none", "done", "error"]
    analysis_error: Optional[str]
    analysis: Optional[AnalysisOut]
    project_ids: List[int]  # projects this entry belongs to
    source_type: Literal["web", "youtube", "pdf"]
    document: Optional[DocumentOut] = None  # only for source_type "pdf"
    # YouTube only (null for pdf/web, or while unknown): thumbnail image URL from YouTube's image servers,
    # video length, and whether YouTube allows playing it in an embedded player (None = unknown).
    thumbnail_url: Optional[str] = None
    duration_seconds: Optional[int] = None
    embeddable: Optional[bool] = None
    source_word_count: Optional[int] = None

    @field_serializer("created_at", "updated_at")
    def _iso8601(self, value: datetime) -> str:
        return iso8601(value)


class TranscriptOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    video_id: str
    language: Optional[str]
    video_title: Optional[str]
    text: str
    fetched_at: datetime
    # Timestamped captions [{start_seconds, duration_seconds, text}]; null for transcripts saved before
    # timestamps were requested (they are added the first time chapters are made).
    segments: Optional[List[dict]] = None

    @field_serializer("fetched_at")
    def _iso8601(self, value: datetime) -> str:
        return iso8601(value)


def clean_required_text(value: str) -> str:
    value = value.strip()
    if not value:
        raise ValueError("must not be empty")
    return value


class PromptCreate(BaseModel):
    title: str = Field(max_length=MAX_PROMPT_TITLE_LENGTH)
    instruction: str = Field(max_length=MAX_INSTRUCTION_LENGTH)
    position: Optional[int] = None  # default: added at the end
    enabled: bool = True

    _check_text = field_validator("title", "instruction")(clean_required_text)


class PromptUpdate(BaseModel):
    """Partial update: only the fields present in the request body are changed."""

    title: Optional[str] = Field(default=None, max_length=MAX_PROMPT_TITLE_LENGTH)
    instruction: Optional[str] = Field(default=None, max_length=MAX_INSTRUCTION_LENGTH)
    position: Optional[int] = None
    enabled: Optional[bool] = None

    @field_validator("title", "instruction")
    @classmethod
    def _check_text(cls, value: Optional[str]) -> Optional[str]:
        return None if value is None else clean_required_text(value)

    @model_validator(mode="after")
    def _no_nulls(self):
        for field in self.model_fields_set:
            if getattr(self, field) is None:
                raise ValueError(f"{field} cannot be null")
        return self


class PromptOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    title: str
    instruction: str
    position: int
    enabled: bool


# ---------- Users and sign-in ----------

Language = Literal["en", "fr"]


def _clean_lang_code(value: str) -> str:
    val = (value or "").strip()
    if not val or len(val) > 10:
        raise ValueError("Invalid language code")
    return val


class MeOut(BaseModel):
    id: str
    email: str
    name: Optional[str]
    image: Optional[str]
    language: str
    preferred_languages: List[str] = Field(default_factory=lambda: ["en", "fr"])
    platforms: List[str] = Field(default_factory=list)
    onboarding_completed_at: Optional[datetime] = None
    role: Literal["user", "admin", "owner"] = "user"
    is_admin: bool
    is_owner: bool = False
    can_see_costs: bool = False
    daily_limit: Optional[int]  # null = unlimited
    analyses_today: int
    auto_analyze_on_capture: bool = True

    @field_serializer("onboarding_completed_at")
    def _iso8601_onboarding(self, value: Optional[datetime]) -> Optional[str]:
        return iso8601(value) if value is not None else None


class MeUpdate(BaseModel):
    language: Optional[str] = None
    preferred_languages: Optional[List[str]] = None
    platforms: Optional[List[str]] = None
    complete_onboarding: Optional[bool] = None

    @field_validator("language")
    @classmethod
    def _check_lang(cls, value: Optional[str]) -> Optional[str]:
        return None if value is None else _clean_lang_code(value)

    @field_validator("preferred_languages")
    @classmethod
    def _check_prefs(cls, value: Optional[List[str]]) -> Optional[List[str]]:
        if value is None:
            return None
        out = []
        for code in value:
            cleaned = _clean_lang_code(code)
            if cleaned not in out:
                out.append(cleaned)
        return out or None

    @field_validator("platforms")
    @classmethod
    def _check_platforms(cls, value: Optional[List[str]]) -> Optional[List[str]]:
        if value is None:
            return None
        out = []
        for p in value:
            cleaned = (p or "").strip().lower()[:24]
            if cleaned and cleaned not in out:
                out.append(cleaned)
        return out


class TranslateIn(BaseModel):
    language: str

    @field_validator("language")
    @classmethod
    def _check_lang(cls, value: str) -> str:
        return _clean_lang_code(value)


class TokenOut(BaseModel):
    token: str
    token_type: Literal["Bearer"] = "Bearer"
    expires_at: datetime
    user: MeOut

    @field_serializer("expires_at")
    def _iso8601(self, value: datetime) -> str:
        return iso8601(value)


class MobileAuthorizeIn(BaseModel):
    redirect_uri: str = Field(max_length=500)
    state: str = Field(default="", max_length=500)
    # base64url(SHA256(code_verifier)) without padding: always 43 characters
    code_challenge: str = Field(pattern=r"^[A-Za-z0-9_-]{43}$")
    code_challenge_method: Literal["S256"]


class MobileAuthorizeOut(BaseModel):
    redirect_url: str


class MobileTokenIn(BaseModel):
    code: str = Field(max_length=200)
    code_verifier: str = Field(max_length=200)


class ConfigOut(BaseModel):
    neon_auth_url: Optional[str]
    mobile_redirect_uris: List[str]


# ---------- Projects ----------


class ProjectIn(BaseModel):
    name: str = Field(max_length=MAX_PROJECT_NAME_LENGTH)
    language: Optional[str] = None

    _check_name = field_validator("name")(clean_required_text)

    @field_validator("language")
    @classmethod
    def _check_lang(cls, value: Optional[str]) -> Optional[str]:
        return None if value is None else _clean_lang_code(value)


class ProjectLinksIn(BaseModel):
    link_ids: List[int]

    _check_ids = field_validator("link_ids")(unique_ids)


class LinkProjectsIn(BaseModel):
    project_ids: List[int]

    _check_ids = field_validator("project_ids")(unique_ids)


class ProjectSummaryOut(BaseModel):
    model: str
    generated_at: datetime  # last refresh
    language: str
    content: str  # Markdown
    link_count: int  # number of analyses used (videos and PDF documents)
    input_truncated: bool

    @field_serializer("generated_at")
    def _iso8601(self, value: datetime) -> str:
        return iso8601(value)


class ProjectOut(BaseModel):
    id: int
    name: str
    language: str = "en"
    created_at: datetime
    updated_at: datetime
    link_count: int
    analysed_link_count: int
    # About the summary in the user's current language.
    summary_status: Literal["none", "done", "error"]
    summary_error: Optional[str]
    summary_outdated: bool
    summary: Optional[ProjectSummaryOut]

    @field_serializer("created_at", "updated_at")
    def _iso8601(self, value: datetime) -> str:
        return iso8601(value)


# ---------- Player: chapters, display settings ----------


class ChapterOut(BaseModel):
    start_seconds: int
    title: str


class ChaptersOut(BaseModel):
    link_id: int
    video_id: str
    status: Literal["none", "pending", "done", "unavailable", "error"]
    source: Optional[Literal["creator", "ai"]]
    language: Optional[str]
    model: Optional[str]
    generated_at: Optional[str]
    video_duration_seconds: Optional[int]
    chapters: List[ChapterOut]
    message: Optional[str]
    code: Optional[str]
    retryable: bool
    translated: bool = False  # creator titles translated into the user's language (times unchanged)


class ChapterPromptIn(BaseModel):
    instruction: str = Field(min_length=1, max_length=4000)

    @field_validator("instruction")
    @classmethod
    def _not_blank(cls, value: str) -> str:
        if not value.strip():
            raise ValueError("must not be empty")
        return value


class LocalizedText(BaseModel):
    en: Optional[str] = Field(default=None, max_length=300)
    fr: Optional[str] = Field(default=None, max_length=300)


class ShortLocalizedText(BaseModel):
    en: Optional[str] = Field(default=None, max_length=60)
    fr: Optional[str] = Field(default=None, max_length=60)


class ExtensionSettingsIn(BaseModel):
    """An empty text means "back to the default text"."""
    podcast_started_text: Optional[LocalizedText] = None
    open_link_label: Optional[ShortLocalizedText] = None
    about_pitch_text: Optional[LocalizedText] = None


class DisplaySettingsIn(BaseModel):
    default_library_view: Optional[Literal["list", "thumbnails", "gallery"]] = None
    list_thumbnail_width: Optional[int] = Field(default=None, ge=60, le=200)
    gallery_card_min_width: Optional[int] = Field(default=None, ge=160, le=480)
