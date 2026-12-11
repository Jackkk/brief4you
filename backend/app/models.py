from datetime import datetime, timezone
from typing import List, Optional

from sqlalchemy import JSON, Boolean, DateTime, ForeignKey, Integer, String, Text, UniqueConstraint, and_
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
    # Profile: language of the web UI and of new analyses ("en" or "fr").
    language: Mapped[str] = mapped_column(String(5), nullable=False, default="en")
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

    @validates("url")
    def _set_video_id(self, _key: str, url: str) -> str:
        self.video_id = youtube_video_id(url) if url else None
        return url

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
    @property
    def analysis_status(self) -> str:
        if self.request_error:
            return "error"
        return self.shared_analysis.status if self.shared_analysis else "none"

    @property
    def analysis_error(self) -> Optional[str]:
        if self.request_error:
            return self.request_error
        return self.shared_analysis.error if self.shared_analysis else None

    @property
    def analysis(self) -> Optional[dict]:
        row = self.shared_analysis
        # Also returned when the latest re-analysis failed: the previous good result is kept.
        if row is None or not row.model:
            return None
        return {"model": row.model, "generated_at": row.generated_at, "language": row.language,
                "sections": row.sections or []}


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
