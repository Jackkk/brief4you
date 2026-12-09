from datetime import datetime, timezone
from typing import List, Optional

from sqlalchemy import JSON, Boolean, DateTime, ForeignKey, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column, relationship, validates

from .database import Base
from .youtube import youtube_video_id


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


class Link(Base):
    __tablename__ = "links"

    id: Mapped[int] = mapped_column(primary_key=True)
    url: Mapped[str] = mapped_column(Text, nullable=False)
    title: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    # YouTube video id (e.g. "9hE5-98ZeCg"), None for other links. Used to find a video already saved
    # under another URL form (youtu.be/…, watch?v=…&t=…, /shorts/…). Kept in sync with `url` below.
    video_id: Mapped[Optional[str]] = mapped_column(String(20), nullable=True, index=True)

    @validates("url")
    def _set_video_id(self, _key: str, url: str) -> str:
        self.video_id = youtube_video_id(url) if url else None
        return url

    # The AI analysis of the video (none for non-YouTube links). Deleted together with the link.
    analysis_row: Mapped[Optional["LinkAnalysis"]] = relationship(
        back_populates="link", cascade="all, delete-orphan", uselist=False, lazy="selectin"
    )

    # The 3 properties below are what the API returns (see schemas.LinkOut).
    @property
    def analysis_status(self) -> str:
        return self.analysis_row.status if self.analysis_row else "none"

    @property
    def analysis_error(self) -> Optional[str]:
        return self.analysis_row.error if self.analysis_row else None

    @property
    def analysis(self) -> Optional[dict]:
        row = self.analysis_row
        # Also returned when the latest re-analysis failed: the previous good result is kept.
        if row is None or not row.model:
            return None
        return {"model": row.model, "generated_at": row.generated_at, "sections": row.sections or []}


class LinkAnalysis(Base):
    """Result of the transcript + Gemini analysis of one link (kept in its own table: no migration needed)."""

    __tablename__ = "link_analyses"

    id: Mapped[int] = mapped_column(primary_key=True)
    link_id: Mapped[int] = mapped_column(ForeignKey("links.id", ondelete="CASCADE"), unique=True, nullable=False)
    status: Mapped[str] = mapped_column(String(20), nullable=False)  # "done" or "error"
    error: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    model: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    generated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)
    # List of {"prompt_id": int, "title": str, "content": str (Markdown)}
    sections: Mapped[List[dict]] = mapped_column(JSON, default=list, nullable=False)

    link: Mapped[Link] = relationship(back_populates="analysis_row")


class VideoTranscript(Base):
    """Transcript of one YouTube video from TranscriptAPI, saved so it is never paid for twice.

    Not returned in the link JSON (it can be long); see GET /api/links/{id}/transcript.
    """

    __tablename__ = "video_transcripts"

    id: Mapped[int] = mapped_column(primary_key=True)
    video_id: Mapped[str] = mapped_column(String(20), unique=True, nullable=False)
    text: Mapped[str] = mapped_column(Text, nullable=False)
    language: Mapped[Optional[str]] = mapped_column(String(20), nullable=True)
    video_title: Mapped[Optional[str]] = mapped_column(String(500), nullable=True)
    fetched_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow, nullable=False)


class Prompt(Base):
    """One question asked to Gemini about each video. Editable from the UI (Prompts page)."""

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
