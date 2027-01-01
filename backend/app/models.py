from datetime import datetime, timezone
from typing import List, Optional

from sqlalchemy import (JSON, BigInteger, Boolean, DateTime, Float, ForeignKey, Integer, String, Text, UniqueConstraint,
                        and_)
from sqlalchemy.orm import Mapped, foreign, mapped_column, relationship, validates

from .database import Base
from .youtube import youtube_video_id

# Analyses made with the global prompts (Prompts page). Per-user custom prompts can later use
# another prompt_set value (e.g. "user:<id>") in the same table.
STANDARD = "standard"
LANGUAGES = ("en", "fr")


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


class User(Base):
    """A person who signed in with Google (through Neon Auth). `id` is the Neon Auth user id."""

    __tablename__ = "users"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    email: Mapped[str] = mapped_column(String(320), nullable=False, index=True)
    email_verified: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    name: Mapped[Optional[str]] = mapped_column(String(200), nullable=True)
    image: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    # Profile: language of the web UI and of new analyses (e.g. "en" or "fr").
    language: Mapped[str] = mapped_column(String(10), nullable=False, default="en")
    # Quick-access preferred languages (ordered list of codes, e.g. ["fr", "en"]).
    preferred_languages: Mapped[Optional[List[str]]] = mapped_column(JSON, nullable=True)
    # Platforms the user uses (e.g. ["ios", "chrome", "brave"]) for tips & feature announcements.
    platforms: Mapped[Optional[List[str]]] = mapped_column(JSON, nullable=True)
    # When the user finished first-login onboarding (NULL = show onboarding screen).
    onboarding_completed_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    # Role: "user", "admin", or "owner". The OWNER_EMAIL env var always resolves to "owner".
    role: Mapped[str] = mapped_column(String(20), nullable=False, default="user")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class ApiToken(Base):
    """Long-lived sign-in token used by the web app and the iPhone app (only its SHA-256 is stored)."""

    __tablename__ = "api_tokens"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True, nullable=False)
    kind: Mapped[str] = mapped_column(String(20), nullable=False)  # "web" or "mobile"
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    last_used_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)


class MobileAuthCode(Base):
    """One-time code given to the iPhone app after it signed in on /mobile-login (PKCE, 5 minutes)."""

    __tablename__ = "mobile_auth_codes"

    id: Mapped[int] = mapped_column(primary_key=True)
    code_hash: Mapped[str] = mapped_column(String(64), unique=True, nullable=False)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    code_challenge: Mapped[str] = mapped_column(String(128), nullable=False)
    redirect_uri: Mapped[str] = mapped_column(String(500), nullable=False)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    used_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)


class VideoAnalysis(Base):
    """Shared AI analysis of one YouTube video in one language: every user who saves the video gets it."""

    __tablename__ = "video_analyses"
    __table_args__ = (UniqueConstraint("video_id", "language", "prompt_set", name="uq_video_analysis"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    video_id: Mapped[str] = mapped_column(String(20), nullable=False)
    language: Mapped[str] = mapped_column(String(5), nullable=False)
    prompt_set: Mapped[str] = mapped_column(String(80), nullable=False, default=STANDARD)
    status: Mapped[str] = mapped_column(String(20), nullable=False)  # "done" or "error"
    error: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    model: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    generated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    # List of {"prompt_id": int, "title": str, "content": str (Markdown)}
    sections: Mapped[List[dict]] = mapped_column(JSON, default=list, nullable=False)


class AnalysisRun(Base):
    """One new (non-cached) analysis started by a user: used for the daily limit."""

    __tablename__ = "analysis_runs"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(String(64), nullable=False, index=True)
    video_id: Mapped[str] = mapped_column(String(20), nullable=False)
    language: Mapped[str] = mapped_column(String(5), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class VideoMeta(Base):
    """Public facts about one YouTube video, shared by all users: thumbnail, length, creator chapters.

    Filled from TranscriptAPI (transcript metadata, video description) and YouTube's public oEmbed.
    """

    __tablename__ = "video_meta"

    id: Mapped[int] = mapped_column(primary_key=True)
    video_id: Mapped[str] = mapped_column(String(20), unique=True, nullable=False)
    thumbnail_url: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)  # https i.ytimg.com only
    author_name: Mapped[Optional[str]] = mapped_column(String(200), nullable=True)
    length_seconds: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    # From oEmbed: False = YouTube refuses to embed it (embedding disabled or private). None = unknown.
    embeddable: Mapped[Optional[bool]] = mapped_column(Boolean, nullable=True)
    oembed_checked_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    # Creator chapters read from the description: None = description not read yet, [] = it has none.
    creator_chapters: Mapped[Optional[List[dict]]] = mapped_column(JSON, nullable=True)
    description_checked_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class VideoChapters(Base):
    """The chapters of one video for one language (AI titles are written in that language). Shared by all users."""

    __tablename__ = "video_chapters"
    __table_args__ = (UniqueConstraint("video_id", "language", name="uq_video_chapters"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    video_id: Mapped[str] = mapped_column(String(20), nullable=False)
    language: Mapped[str] = mapped_column(String(5), nullable=False)
    status: Mapped[str] = mapped_column(String(20), nullable=False, default="none")  # none/pending/done/unavailable/error
    source: Mapped[Optional[str]] = mapped_column(String(10), nullable=True)  # "creator" or "ai"
    chapters: Mapped[List[dict]] = mapped_column(JSON, default=list, nullable=False)  # [{start_seconds, title}]
    model: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    error_code: Mapped[Optional[str]] = mapped_column(String(50), nullable=True)
    error_provider: Mapped[Optional[str]] = mapped_column(String(20), nullable=True)  # "transcriptapi"/"google"
    generated_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    started_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)  # while pending


class ChapterRun(Base):
    """One paid chapters run started by a user (for the daily limit)."""

    __tablename__ = "chapter_runs"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(String(64), nullable=False, index=True)
    video_id: Mapped[str] = mapped_column(String(20), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class Link(Base):
    """One entry of a user's library (a saved URL). YouTube analyses live in the shared VideoAnalysis table."""

    __tablename__ = "links"

    id: Mapped[int] = mapped_column(primary_key=True)
    # Owner. NULL only for links saved before sign-in existed, until LEGACY_OWNER_EMAIL signs in.
    user_id: Mapped[Optional[str]] = mapped_column(String(64), nullable=True, index=True)
    url: Mapped[str] = mapped_column(Text, nullable=False)
    title: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    # YouTube video id (e.g. "9hE5-98ZeCg"), None for other links. Used to find a video already saved
    # under another URL form (youtu.be/…, watch?v=…&t=…, /shorts/…). Kept in sync with `url` below.
    video_id: Mapped[Optional[str]] = mapped_column(String(20), nullable=True, index=True)
    # Language of the analysis shown for this entry (the user's language when the video was saved).
    language: Mapped[Optional[str]] = mapped_column(String(5), nullable=True)
    # "pdf" for an imported PDF document (see Document), None for a saved web page / YouTube video.
    # Set it BEFORE `url`: a PDF never gets a video id, whatever its address looks like.
    kind: Mapped[Optional[str]] = mapped_column(String(10), nullable=True)

    @validates("url")
    def _set_video_id(self, _key: str, url: str) -> str:
        self.video_id = youtube_video_id(url) if url and self.kind != "pdf" else None
        return url

    @property
    def source_type(self) -> str:
        if self.kind == "pdf":
            return "pdf"
        return "youtube" if self.video_id else "web"

    # The imported PDF (only when kind == "pdf"). Removed with the link; its stored file is deleted by the API.
    document: Mapped[Optional["Document"]] = relationship(
        back_populates="link", cascade="all, delete-orphan", uselist=False, lazy="selectin",
    )

    # The shared standard analysis of (video_id, language). Read-only from here.
    shared_analysis: Mapped[Optional[VideoAnalysis]] = relationship(
        primaryjoin=lambda: and_(
            foreign(Link.video_id) == VideoAnalysis.video_id,
            foreign(Link.language) == VideoAnalysis.language,
            VideoAnalysis.prompt_set == STANDARD,
        ),
        viewonly=True,
        uselist=False,
        lazy="selectin",
    )

    # Set in memory for web links (fetched from WebAnalysis) without touching YouTube's video_id.
    web_analysis_row = None  # type: Optional["WebAnalysis"]
    # Set in memory for web/PDF links so reclaimed-time reflects cleaned source words without loading full text.
    web_word_count = None  # type: Optional[int]
    # Set in memory when displaying a brief in a specific language (e.g. project language or flag switch).
    analysis_override = None  # type: Optional[dict]

    # Public facts about the video (thumbnail, length). Read-only from here.
    video_meta: Mapped[Optional[VideoMeta]] = relationship(
        primaryjoin=lambda: foreign(Link.video_id) == VideoMeta.video_id,
        viewonly=True, uselist=False, lazy="selectin",
    )

    @property
    def thumbnail_url(self) -> Optional[str]:
        return self.video_meta.thumbnail_url if self.video_id and self.video_meta else None

    @property
    def duration_seconds(self) -> Optional[int]:
        return self.video_meta.length_seconds if self.video_id and self.video_meta else None

    @property
    def embeddable(self) -> Optional[bool]:
        return self.video_meta.embeddable if self.video_id and self.video_meta else None

    @property
    def source_word_count(self) -> Optional[int]:
        if self.kind == "pdf" and self.document is not None:
            if self.document.word_count:
                return self.document.word_count
            if self.document.text_chars > 0:
                return max(1, round(self.document.text_chars / 5.5))
            return None
        if not self.video_id and self.web_word_count is not None:
            return self.web_word_count
        return None

    # Set (not saved) when this user's request could not run, e.g. the daily limit was reached.
    request_error = None  # type: Optional[str]

    # Projects this entry belongs to (zero, one or several). Removed with the link.
    project_links: Mapped[List["ProjectLink"]] = relationship(
        back_populates="link", cascade="all, delete-orphan", lazy="selectin",
    )

    @property
    def project_ids(self) -> List[int]:
        return sorted(pl.project_id for pl in self.project_links)

    # The 3 properties below are what the API returns (see schemas.LinkOut).
    # A PDF's analysis is private to its owner (Document); a video's is shared (VideoAnalysis).
    @property
    def analysis_status(self) -> str:
        if self.request_error:
            return "error"
        if self.kind == "pdf":
            return self.document.analysis_status if self.document else "none"
        if not self.video_id:
            return self.web_analysis_row.status if self.web_analysis_row else "none"
        return self.shared_analysis.status if self.shared_analysis else "none"

    @property
    def analysis_error(self) -> Optional[str]:
        if self.request_error:
            return self.request_error
        if self.kind == "pdf":
            return self.document.analysis_error if self.document else None
        if not self.video_id:
            return self.web_analysis_row.error if self.web_analysis_row else None
        return self.shared_analysis.error if self.shared_analysis else None

    @property
    def analysis(self) -> Optional[dict]:
        if self.analysis_override is not None:
            return self.analysis_override
        if self.kind == "pdf":
            return self.document.analysis if self.document else None
        if not self.video_id:
            row = self.web_analysis_row
            if row is None or not row.model:
                return None
            return {"model": row.model, "generated_at": row.generated_at, "language": row.language,
                    "sections": row.sections or []}
        row = self.shared_analysis
        # Also returned when the latest re-analysis failed: the previous good result is kept.
        if row is None or not row.model:
            return None
        return {"model": row.model, "generated_at": row.generated_at, "language": row.language,
                "sections": row.sections or []}


class Document(Base):
    """An imported PDF: the private file in object storage, its extracted text and its private analysis.

    Owned by one user (never shared or de-duplicated across users). One per link with kind == "pdf".
    """

    __tablename__ = "documents"

    id: Mapped[int] = mapped_column(primary_key=True)
    link_id: Mapped[int] = mapped_column(ForeignKey("links.id", ondelete="CASCADE"), nullable=False, unique=True)
    user_id: Mapped[str] = mapped_column(String(64), nullable=False, index=True)
    filename: Mapped[str] = mapped_column(String(200), nullable=False)
    source_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)  # None: uploaded from a device
    storage_key: Mapped[str] = mapped_column(String(300), nullable=False)
    size_bytes: Mapped[int] = mapped_column(BigInteger, nullable=False)
    sha256: Mapped[str] = mapped_column(String(64), nullable=False, index=True)  # same user's duplicates only
    page_count: Mapped[int] = mapped_column(Integer, nullable=False)
    pages_read: Mapped[int] = mapped_column(Integer, nullable=False)
    pages_without_text: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    # Pages separated by "\f". Deferred: never loaded with the library list (it can be long).
    text: Mapped[str] = mapped_column(Text, nullable=False, deferred=True)
    text_chars: Mapped[int] = mapped_column(Integer, nullable=False)
    word_count: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    markdown_text: Mapped[Optional[str]] = mapped_column(Text, nullable=True, deferred=True)
    has_images: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    text_truncated: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)

    # Last analysis attempt ("none", "done" or "error"); the last good result is kept when a re-run fails.
    analysis_status: Mapped[str] = mapped_column(String(20), nullable=False, default="none")
    analysis_error: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    analysis_model: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    analysis_language: Mapped[Optional[str]] = mapped_column(String(5), nullable=True)
    analysis_generated_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    analysis_sections: Mapped[Optional[List[dict]]] = mapped_column(JSON, nullable=True)
    analysis_input_truncated: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    # "text" (extracted text) or "pages" (Gemini read the PDF itself: page images + text, for scans).
    analysis_mode: Mapped[Optional[str]] = mapped_column(String(10), nullable=True)
    # Image pages the last good analysis could not read (text mode on a partly scanned PDF).
    analysis_pages_not_covered: Mapped[int] = mapped_column(Integer, nullable=False, default=0)

    link: Mapped["Link"] = relationship(back_populates="document")

    @property
    def text_layer(self) -> str:
        """"full", "partial" (some pages are images / scans) or "none" (scanned / image-only PDF)."""
        if self.pages_without_text <= 0:
            return "full"
        return "none" if self.pages_without_text >= self.pages_read else "partial"

    @property
    def storage_prefix(self) -> str:
        return self.storage_key.rsplit("/", 1)[0]

    @property
    def analysis(self) -> Optional[dict]:
        if not self.analysis_model:
            return None
        return {"model": self.analysis_model, "generated_at": self.analysis_generated_at,
                "language": self.analysis_language, "sections": self.analysis_sections or []}


class DocumentAnalysis(Base):
    """Per-language analysis or translation of a user's private PDF document."""

    __tablename__ = "document_analyses"
    __table_args__ = (UniqueConstraint("document_id", "language", "prompt_set", name="uq_document_analysis"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    document_id: Mapped[int] = mapped_column(ForeignKey("documents.id", ondelete="CASCADE"), nullable=False, index=True)
    language: Mapped[str] = mapped_column(String(10), nullable=False)
    prompt_set: Mapped[str] = mapped_column(String(80), nullable=False, default=STANDARD)
    status: Mapped[str] = mapped_column(String(20), nullable=False, default="done")
    error: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    model: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    origin: Mapped[str] = mapped_column(String(20), nullable=False, default="analysis")  # "analysis" | "translation"
    generated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    sections: Mapped[List[dict]] = mapped_column(JSON, default=list, nullable=False)


class VideoTranscript(Base):
    """Transcript of one YouTube video from TranscriptAPI, saved so it is never paid for twice.

    Shared by all users. Not returned in the link JSON (it can be long); see GET /api/links/{id}/transcript.
    """

    __tablename__ = "video_transcripts"

    id: Mapped[int] = mapped_column(primary_key=True)
    video_id: Mapped[str] = mapped_column(String(20), unique=True, nullable=False)
    text: Mapped[str] = mapped_column(Text, nullable=False)
    language: Mapped[Optional[str]] = mapped_column(String(20), nullable=True)
    video_title: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)
    fetched_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    # Timestamped captions [{start_seconds, duration_seconds, text}]. NULL for transcripts saved before
    # timestamps were requested: their `text` is kept as it is; chapters add the segments on first use.
    segments: Mapped[Optional[List[dict]]] = mapped_column(JSON, nullable=True, deferred=True)
    length_seconds: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)


class AppMeta(Base):
    """Small key/value table: remembers which one-time data migrations already ran."""

    __tablename__ = "app_meta"

    key: Mapped[str] = mapped_column(String(100), primary_key=True)
    value: Mapped[str] = mapped_column(Text, nullable=False)


class Project(Base):
    """A user's folder of saved items (links). An item can be in several projects."""

    __tablename__ = "projects"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    name: Mapped[str] = mapped_column(String(100), nullable=False)
    # Language of this project (inherits owner's profile language when created; NULL = inherit).
    language: Mapped[Optional[str]] = mapped_column(String(10), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)

    project_links: Mapped[List["ProjectLink"]] = relationship(
        back_populates="project", cascade="all, delete-orphan", lazy="selectin",
    )
    summaries: Mapped[List["ProjectSummary"]] = relationship(cascade="all, delete-orphan", lazy="selectin")


class ProjectLink(Base):
    """Membership: one saved item (link) in one project."""

    __tablename__ = "project_links"
    __table_args__ = (UniqueConstraint("project_id", "link_id", name="uq_project_link"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    project_id: Mapped[int] = mapped_column(ForeignKey("projects.id", ondelete="CASCADE"), nullable=False, index=True)
    link_id: Mapped[int] = mapped_column(ForeignKey("links.id", ondelete="CASCADE"), nullable=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)

    project: Mapped[Project] = relationship(back_populates="project_links")
    link: Mapped[Link] = relationship(back_populates="project_links", lazy="selectin")


class ProjectSummary(Base):
    """Combined AI summary of a project in one language, made on demand from its items' saved analyses."""

    __tablename__ = "project_summaries"
    __table_args__ = (UniqueConstraint("project_id", "language", name="uq_project_summary"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    project_id: Mapped[int] = mapped_column(ForeignKey("projects.id", ondelete="CASCADE"), nullable=False)
    language: Mapped[str] = mapped_column(String(5), nullable=False)
    status: Mapped[str] = mapped_column(String(20), nullable=False)  # "done" or "error" (last attempt)
    error: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    # Last successful result (kept when a later attempt fails). Empty until the first success.
    model: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    content: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    generated_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    link_count: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    input_truncated: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    # Hash of the inputs used (which items, which version of their analyses, language): if the current
    # inputs give another hash, the summary is outdated.
    fingerprint: Mapped[Optional[str]] = mapped_column(String(64), nullable=True)


class Prompt(Base):
    """One question asked to Gemini about each video. Global; editable by admins (Prompts page)."""

    __tablename__ = "prompts"

    id: Mapped[int] = mapped_column(primary_key=True)
    title: Mapped[str] = mapped_column(String(200), nullable=False)
    instruction: Mapped[str] = mapped_column(Text, nullable=False)
    position: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    enabled: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)


DEFAULT_PROMPTS = [
    {
        "title": "Summary",
        "instruction": "Summarize the video in one or two short paragraphs.",
    },
    {
        "title": "Main insights",
        "instruction": "List the main insights and key ideas of the video as a bullet list (3 to 7 bullets).",
    },
    {
        "title": "Conclusion",
        "instruction": "Give the conclusion of the video: what the speaker concludes and the main takeaway for the viewer.",
    },
]


# ---------- Podcasts ----------
# Money is stored in micro-dollars (1 USD = 1_000_000) as integers: no rounding surprises.


class PodcastQueueItem(Base):
    """An item the user wants in their next podcast ("Add to podcast list"); items may come from any project.

    Pre-selected on the web Podcast page; removed when a podcast is created with it (the item itself stays).
    """

    __tablename__ = "podcast_queue_items"
    __table_args__ = (UniqueConstraint("user_id", "link_id", name="uq_podcast_queue_item"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    link_id: Mapped[int] = mapped_column(ForeignKey("links.id", ondelete="CASCADE"), nullable=False, index=True)
    added_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class Podcast(Base):
    """One generated (or being generated) audio episode: a durable background job owned by one user."""

    __tablename__ = "podcasts"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    project_id: Mapped[Optional[int]] = mapped_column(ForeignKey("projects.id", ondelete="SET NULL"), nullable=True)
    project_name: Mapped[str] = mapped_column(String(100), nullable=False, default="")
    title: Mapped[str] = mapped_column(String(300), nullable=False, default="")
    provider: Mapped[str] = mapped_column(String(20), nullable=False)  # "google" or "fish"
    model: Mapped[str] = mapped_column(String(100), nullable=False)  # text-to-speech model
    script_model: Mapped[str] = mapped_column(String(100), nullable=False)
    style: Mapped[str] = mapped_column(String(20), nullable=False)  # "narrator" or "two_hosts"
    duration_minutes: Mapped[int] = mapped_column(Integer, nullable=False)
    language: Mapped[str] = mapped_column(String(5), nullable=False)
    # queued -> running -> done | error   (stage: queued, script, audio, assembling, done)
    status: Mapped[str] = mapped_column(String(20), nullable=False, default="queued", index=True)
    stage: Mapped[str] = mapped_column(String(20), nullable=False, default="queued")
    completed_chunks: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    total_chunks: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    error_code: Mapped[Optional[str]] = mapped_column(String(50), nullable=True)
    error_detail: Mapped[Optional[str]] = mapped_column(String(300), nullable=True)  # short, never a secret
    may_recharge: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)

    # What was used: [{link_id, title, url, video_id, used: [...], truncated}] (kept if links are deleted).
    sources: Mapped[List[dict]] = mapped_column(JSON, default=list, nullable=False)
    # The text sent to the script model; cleared once the script exists (it can be long).
    source_material: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    prompt_snapshot: Mapped[str] = mapped_column(Text, nullable=False, default="")
    # {"title", "speakers": {...}, "segments": [{"speaker", "text"}], "chunks": [[segment index, ...], ...]}
    script: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)
    # Voices/directions sent to the TTS provider (copied at creation): {provider, language, speed, roles: [...]}.
    tts_settings: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)
    # Length planning: {target_words, words_per_minute, source_words, first_words, script_words, expansion}.
    length_info: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)

    storage_prefix: Mapped[str] = mapped_column(String(200), nullable=False)
    audio_key: Mapped[Optional[str]] = mapped_column(String(300), nullable=True)
    audio_size: Mapped[Optional[int]] = mapped_column(BigInteger, nullable=True)
    audio_duration: Mapped[Optional[float]] = mapped_column(Float, nullable=True)

    price_known: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    estimated_max_micros: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)
    reserved_micros: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)  # still held
    budget_month: Mapped[Optional[str]] = mapped_column(String(7), nullable=True)  # month of the reservation
    charged_micros: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)  # counted in the budget
    usage_micros: Mapped[Optional[int]] = mapped_column(BigInteger, nullable=True)  # from provider-reported usage
    uncertain: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)

    run_token: Mapped[Optional[str]] = mapped_column(String(36), nullable=True)  # the worker that owns the job
    heartbeat_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    # Maximum cost of the paid provider call being made right now (0 = none). If the server stops during
    # that call, this amount is counted as spent (we can't know whether the provider billed it).
    in_flight_micros: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    completed_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)

    chunks: Mapped[List["PodcastChunk"]] = relationship(
        cascade="all, delete-orphan", lazy="selectin", order_by="PodcastChunk.index",
    )


class PodcastChunk(Base):
    """One finished piece of audio (a few minutes), stored before the final file is assembled."""

    __tablename__ = "podcast_chunks"
    __table_args__ = (UniqueConstraint("podcast_id", "index", name="uq_podcast_chunk"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    podcast_id: Mapped[int] = mapped_column(ForeignKey("podcasts.id", ondelete="CASCADE"), nullable=False)
    index: Mapped[int] = mapped_column(Integer, nullable=False)
    key: Mapped[str] = mapped_column(String(300), nullable=False)
    size: Mapped[int] = mapped_column(BigInteger, nullable=False)
    seconds: Mapped[float] = mapped_column(Float, nullable=False)


class PodcastBudgetMonth(Base):
    """Shared spending of one calendar month (UTC) for all podcasts: held reservations + counted spend."""

    __tablename__ = "podcast_budget_months"

    month: Mapped[str] = mapped_column(String(7), primary_key=True)  # "2026-12"
    reserved_micros: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)
    spent_micros: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)


class PodcastRun(Base):
    """One podcast created by a user (kept when the podcast is deleted): for the optional daily cap."""

    __tablename__ = "podcast_runs"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(String(64), nullable=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class StorageOrphan(Base):
    """Stored files whose deletion failed; deleted again later so nothing stays in the bucket forever."""

    __tablename__ = "storage_orphans"

    id: Mapped[int] = mapped_column(primary_key=True)
    prefix: Mapped[str] = mapped_column(String(300), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class UsageEvent(Base):
    """One metered provider call or cache hit for admin volume & cost analytics (starts from deployment)."""

    __tablename__ = "usage_events"

    id: Mapped[int] = mapped_column(primary_key=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False, index=True)
    user_id: Mapped[Optional[str]] = mapped_column(String(64), nullable=True, index=True)
    # video_analysis | pdf_analysis | chapters | project_summary | podcast_script | podcast_tts | transcript | video_metadata
    feature: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    # gemini_llm | gemini_tts | fish_tts | transcript_api
    provider: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    model: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    units_in: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)
    units_out: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)
    volume_items: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    volume_pages: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    volume_seconds: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    cost_micros: Mapped[int] = mapped_column(BigInteger, nullable=False, default=0)
    cached: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)


class WebArticle(Base):
    """Extracted readable text of a public web article/blog page, cached by URL hash."""

    __tablename__ = "web_articles"

    id: Mapped[int] = mapped_column(primary_key=True)
    url_hash: Mapped[str] = mapped_column(String(64), unique=True, nullable=False)
    url: Mapped[str] = mapped_column(Text, nullable=False)
    title: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)
    text: Mapped[str] = mapped_column(Text, nullable=False, deferred=True)
    word_count: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    fetched_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class WebAnalysis(Base):
    """Shared AI analysis of a public web article in one language (separate from YouTube VideoAnalysis)."""

    __tablename__ = "web_analyses"
    __table_args__ = (UniqueConstraint("url_hash", "language", "prompt_set", name="uq_web_analysis"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    url_hash: Mapped[str] = mapped_column(String(64), nullable=False, index=True)
    language: Mapped[str] = mapped_column(String(5), nullable=False)
    prompt_set: Mapped[str] = mapped_column(String(80), nullable=False, default=STANDARD)
    status: Mapped[str] = mapped_column(String(20), nullable=False)
    error: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    model: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    generated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    sections: Mapped[List[dict]] = mapped_column(JSON, default=list, nullable=False)


class SharedBrief(Base):
    """Unlisted read-only share link (/s/<slug>) for a YouTube video or web article brief."""

    __tablename__ = "shared_briefs"

    id: Mapped[int] = mapped_column(primary_key=True)
    slug: Mapped[str] = mapped_column(String(32), unique=True, nullable=False, index=True)
    link_id: Mapped[int] = mapped_column(ForeignKey("links.id", ondelete="CASCADE"), nullable=False, unique=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class RssFeed(Base):
    """A user's subscribed RSS/Atom or YouTube channel feed (collects only new posts after watermark_at)."""

    __tablename__ = "rss_feeds"
    __table_args__ = (UniqueConstraint("user_id", "feed_url", name="uq_user_rss_feed"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    feed_url: Mapped[str] = mapped_column(Text, nullable=False)
    site_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    title: Mapped[str] = mapped_column(String(250), nullable=False)
    kind: Mapped[str] = mapped_column(String(20), nullable=False, default="rss")  # "rss" | "youtube"
    enabled: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    # 1 = Low, 2 = Normal, 3 = High (used when prioritizing posts for scheduled podcasts)
    priority_weight: Mapped[int] = mapped_column(Integer, nullable=False, default=2)
    watermark_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    seen_guids: Mapped[List[str]] = mapped_column(JSON, default=list, nullable=False)
    # {"YYYY-MM-DD": count} sampled from XML <pubDate> so the `i` info icon shows 7-day activity immediately
    source_week_counts: Mapped[dict] = mapped_column(JSON, default=dict, nullable=False)
    last_checked_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    last_error: Mapped[Optional[str]] = mapped_column(String(300), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)

    project_feeds: Mapped[List["ProjectRssFeed"]] = relationship(
        back_populates="feed", cascade="all, delete-orphan", lazy="selectin",
    )


class ProjectRssFeed(Base):
    """Links an RssFeed subscription to a Project."""

    __tablename__ = "project_rss_feeds"
    __table_args__ = (UniqueConstraint("project_id", "feed_id", name="uq_project_rss_feed"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    project_id: Mapped[int] = mapped_column(ForeignKey("projects.id", ondelete="CASCADE"), nullable=False, index=True)
    feed_id: Mapped[int] = mapped_column(ForeignKey("rss_feeds.id", ondelete="CASCADE"), nullable=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)

    feed: Mapped[RssFeed] = relationship(back_populates="project_feeds")


class RssPost(Base):
    """One post collected from a user's RssFeed after subscription."""

    __tablename__ = "rss_posts"
    __table_args__ = (UniqueConstraint("feed_id", "guid", name="uq_rss_feed_post_guid"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    feed_id: Mapped[int] = mapped_column(ForeignKey("rss_feeds.id", ondelete="CASCADE"), nullable=False, index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    guid: Mapped[str] = mapped_column(String(500), nullable=False)
    url: Mapped[str] = mapped_column(Text, nullable=False)
    title: Mapped[str] = mapped_column(String(500), nullable=False)
    published_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False, index=True)
    collected_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False, index=True)
    video_id: Mapped[Optional[str]] = mapped_column(String(20), nullable=True)
    summary_excerpt: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    content_text: Mapped[str] = mapped_column(Text, nullable=False, default="", deferred=True)
    word_count: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    analysis_status: Mapped[str] = mapped_column(String(20), nullable=False, default="none")  # none | done | error
    analysis_error: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    analysis_model: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    analysis_language: Mapped[Optional[str]] = mapped_column(String(10), nullable=True)
    analysis_generated_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    analysis_sections: Mapped[Optional[List[dict]]] = mapped_column(JSON, nullable=True)
    podcasted_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)


class PodcastSchedule(Base):
    """Per-user automated RSS podcast schedule (users may own multiple named schedules)."""

    __tablename__ = "podcast_schedules"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    name: Mapped[str] = mapped_column(String(120), nullable=False, default="")
    enabled: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    timezone: Mapped[str] = mapped_column(String(64), nullable=False, default="UTC")
    # Local delivery times ("HH:MM"), e.g. ["07:00"] or ["07:00", "18:30"]
    times: Mapped[List[str]] = mapped_column(JSON, default=lambda: ["07:30"], nullable=False)
    grouping_mode: Mapped[str] = mapped_column(String(20), nullable=False, default="global")  # "global" | "per_project"
    day_mode: Mapped[str] = mapped_column(String(20), nullable=False, default="same_every_day")  # "same_every_day" | "per_day"
    active_days: Mapped[List[int]] = mapped_column(JSON, default=lambda: [0, 1, 2, 3, 4, 5, 6], nullable=False)
    project_ids: Mapped[List[int]] = mapped_column(JSON, default=list, nullable=False)  # empty = all RSS projects
    feed_ids: Mapped[List[int]] = mapped_column(JSON, default=list, nullable=False)  # empty = all enabled RSS feeds
    day_projects: Mapped[dict] = mapped_column(JSON, default=dict, nullable=False)  # {"0": [1, 2], ...}
    provider: Mapped[str] = mapped_column(String(20), nullable=False, default="google")
    style: Mapped[str] = mapped_column(String(20), nullable=False, default="two_hosts")
    duration_minutes: Mapped[int] = mapped_column(Integer, nullable=False, default=10)
    language: Mapped[Optional[str]] = mapped_column(String(10), nullable=True)
    priority_prompt: Mapped[str] = mapped_column(Text, nullable=False, default="")
    min_post_words: Mapped[int] = mapped_column(Integer, nullable=False, default=80)
    max_posts_per_episode: Mapped[int] = mapped_column(Integer, nullable=False, default=8)
    last_slot_ran: Mapped[Optional[str]] = mapped_column(String(40), nullable=True)
    last_run_at: Mapped[Optional[datetime]] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class PodcastSchedulePost(Base):
    """Per-schedule tracking of RSS posts already processed (included or skipped) so schedules stay independent."""

    __tablename__ = "podcast_schedule_posts"
    __table_args__ = (UniqueConstraint("schedule_id", "post_id", name="uq_schedule_post"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    schedule_id: Mapped[int] = mapped_column(ForeignKey("podcast_schedules.id", ondelete="CASCADE"), nullable=False, index=True)
    post_id: Mapped[int] = mapped_column(ForeignKey("rss_posts.id", ondelete="CASCADE"), nullable=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class UserMessage(Base):
    """In-app user inbox message (e.g. RSS overflow prioritization prompt, schedule notifications)."""

    __tablename__ = "user_messages"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    kind: Mapped[str] = mapped_column(String(32), nullable=False, default="rss_overflow")
    title: Mapped[str] = mapped_column(String(300), nullable=False)
    body: Mapped[str] = mapped_column(Text, nullable=False)
    action_target: Mapped[Optional[str]] = mapped_column(String(64), nullable=True)
    meta: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)
    is_read: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False, index=True)


class LinkChatMessage(Base):
    """Persisted document chat turn between a user and the AI for a specific saved link."""

    __tablename__ = "link_chat_messages"

    id: Mapped[int] = mapped_column(primary_key=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    link_id: Mapped[int] = mapped_column(ForeignKey("links.id", ondelete="CASCADE"), nullable=False, index=True)
    role: Mapped[str] = mapped_column(String(20), nullable=False)  # "user" | "assistant"
    content: Mapped[str] = mapped_column(Text, nullable=False)
    model: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class UiText(Base):
    """Editable UI text element organized by platform and screen, stored per language."""

    __tablename__ = "ui_texts"
    __table_args__ = (UniqueConstraint("key", "platform", "lang", name="uq_ui_texts_key_platform_lang"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    key: Mapped[str] = mapped_column(String(320), nullable=False, index=True)
    platform: Mapped[str] = mapped_column(String(30), nullable=False, index=True)  # shared | web | extension | ios | android
    screen: Mapped[str] = mapped_column(String(60), nullable=False, index=True)
    lang: Mapped[str] = mapped_column(String(10), nullable=False, index=True)
    value: Mapped[str] = mapped_column(Text, nullable=False)
    default_value: Mapped[str] = mapped_column(Text, nullable=False)
    max_length: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    updated_by: Mapped[Optional[str]] = mapped_column(String(120), nullable=True)


class UiTextHistory(Base):
    """Previous values of an edited UI text field (pruned to the latest 20 per key/platform/lang)."""

    __tablename__ = "ui_text_history"

    id: Mapped[int] = mapped_column(primary_key=True)
    text_key: Mapped[str] = mapped_column(String(320), nullable=False, index=True)
    platform: Mapped[str] = mapped_column(String(30), nullable=False, index=True)
    lang: Mapped[str] = mapped_column(String(10), nullable=False, index=True)
    value: Mapped[str] = mapped_column(Text, nullable=False)
    changed_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False, index=True)
    changed_by: Mapped[Optional[str]] = mapped_column(String(120), nullable=True)


class LanguageDemand(Base):
    """Anonymous daily-aggregated language demand by platform (no user ID or IP stored)."""

    __tablename__ = "language_demand"
    __table_args__ = (UniqueConstraint("day", "platform", "lang_code", name="uq_language_demand_day_plat_lang"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    day: Mapped[str] = mapped_column(String(10), nullable=False, index=True)  # YYYY-MM-DD (UTC)
    platform: Mapped[str] = mapped_column(String(20), nullable=False, index=True)  # web | ios | android | extension
    lang_code: Mapped[str] = mapped_column(String(16), nullable=False, index=True)
    count: Mapped[int] = mapped_column(Integer, nullable=False, default=1)


class UiTextCheck(Base):
    """Cached AI naturalness review result per (key, platform, lang), including 'keep' overrides."""

    __tablename__ = "ui_text_checks"
    __table_args__ = (UniqueConstraint("text_key", "platform", "lang", name="uq_ui_text_checks_key_plat_lang"),)

    id: Mapped[int] = mapped_column(primary_key=True)
    text_key: Mapped[str] = mapped_column(String(320), nullable=False, index=True)
    platform: Mapped[str] = mapped_column(String(30), nullable=False, index=True)
    lang: Mapped[str] = mapped_column(String(10), nullable=False, index=True)
    content_hash: Mapped[str] = mapped_column(String(64), nullable=False)
    status: Mapped[str] = mapped_column(String(16), nullable=False, default="ok")  # ok | flagged | keep | resolved
    note: Mapped[Optional[str]] = mapped_column(String(300), nullable=True)
    suggestion: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
