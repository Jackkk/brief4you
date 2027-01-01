"""Small, safe database upgrades run at every start (they do nothing when already done).

`create_all` creates missing tables but never adds columns to existing ones, so new columns are added here.
Nothing is ever deleted: the old `link_analyses` table is kept as a backup.
"""
import logging
import re

from sqlalchemy import JSON, DateTime, inspect, select, text, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .database import engine
from .models import STANDARD, AppMeta, Link, VideoAnalysis, VideoTranscript
from .youtube import youtube_video_id

logger = logging.getLogger("uvicorn.error")

LINK_COLUMNS = {"video_id": "VARCHAR(20)", "user_id": "VARCHAR(64)", "language": "VARCHAR(5)", "kind": "VARCHAR(10)"}


def add_link_columns() -> None:
    columns = {c["name"] for c in inspect(engine).get_columns("links")}
    with engine.begin() as conn:
        for name, sql_type in LINK_COLUMNS.items():
            if name not in columns:
                conn.execute(text(f"ALTER TABLE links ADD COLUMN {name} {sql_type}"))
            conn.execute(text(f"CREATE INDEX IF NOT EXISTS ix_links_{name} ON links ({name})"))
        # Backfill: compute the id of every YouTube link that doesn't have one yet.
        for link_id, url in conn.execute(select(Link.id, Link.url).where(Link.video_id.is_(None), Link.kind.is_(None))).all():
            video_id = youtube_video_id(url)
            if video_id:
                conn.execute(update(Link).where(Link.id == link_id).values(video_id=video_id))


PODCAST_COLUMNS = ("tts_settings", "length_info")


def add_podcast_columns() -> None:
    """New JSON columns of `podcasts` (NULL for podcasts made before: they keep their old behaviour)."""
    if not inspect(engine).has_table("podcasts"):
        return
    columns = {c["name"] for c in inspect(engine).get_columns("podcasts")}
    json_type = JSON().compile(dialect=engine.dialect)
    with engine.begin() as conn:
        for name in PODCAST_COLUMNS:
            if name not in columns:
                conn.execute(text(f"ALTER TABLE podcasts ADD COLUMN {name} {json_type}"))


def add_user_columns() -> None:
    """Add `role`, `preferred_languages`, `platforms`, and `onboarding_completed_at` columns on `users`."""
    if not inspect(engine).has_table("users"):
        return
    columns = {c["name"] for c in inspect(engine).get_columns("users")}
    json_type = JSON().compile(dialect=engine.dialect)
    dt_type = DateTime(timezone=True).compile(dialect=engine.dialect)
    with engine.begin() as conn:
        if "role" not in columns:
            conn.execute(text("ALTER TABLE users ADD COLUMN role VARCHAR(20) NOT NULL DEFAULT 'user'"))
        if "preferred_languages" not in columns:
            conn.execute(text(f"ALTER TABLE users ADD COLUMN preferred_languages {json_type}"))
        if "platforms" not in columns:
            conn.execute(text(f"ALTER TABLE users ADD COLUMN platforms {json_type}"))
        if "onboarding_completed_at" not in columns:
            conn.execute(text(f"ALTER TABLE users ADD COLUMN onboarding_completed_at {dt_type}"))


def add_project_columns() -> None:
    """Add `language` column on existing `projects` tables (NULL = inherit owner's language)."""
    if not inspect(engine).has_table("projects"):
        return
    columns = {c["name"] for c in inspect(engine).get_columns("projects")}
    if "language" not in columns:
        with engine.begin() as conn:
            conn.execute(text("ALTER TABLE projects ADD COLUMN language VARCHAR(10)"))


def add_rss_columns() -> None:
    """Add `analysis_language` column on existing `rss_posts` tables."""
    if not inspect(engine).has_table("rss_posts"):
        return
    columns = {c["name"] for c in inspect(engine).get_columns("rss_posts")}
    if "analysis_language" not in columns:
        with engine.begin() as conn:
            conn.execute(text("ALTER TABLE rss_posts ADD COLUMN analysis_language VARCHAR(10)"))


def add_schedule_columns() -> None:
    """Add `language`, `feed_ids`, `name`, `created_at` on `podcast_schedules` and drop legacy unique user_id."""
    if not inspect(engine).has_table("podcast_schedules"):
        return
    inspector = inspect(engine)
    columns = {c["name"] for c in inspector.get_columns("podcast_schedules")}
    json_type = JSON().compile(dialect=engine.dialect)
    dt_type = DateTime(timezone=True).compile(dialect=engine.dialect)
    with engine.begin() as conn:
        if "language" not in columns:
            conn.execute(text("ALTER TABLE podcast_schedules ADD COLUMN language VARCHAR(10)"))
        if "feed_ids" not in columns:
            conn.execute(text(f"ALTER TABLE podcast_schedules ADD COLUMN feed_ids {json_type} NOT NULL DEFAULT '[]'"))
        if "name" not in columns:
            conn.execute(text("ALTER TABLE podcast_schedules ADD COLUMN name VARCHAR(120) NOT NULL DEFAULT ''"))
        if "created_at" not in columns:
            conn.execute(text(f"ALTER TABLE podcast_schedules ADD COLUMN created_at {dt_type}"))
            conn.execute(text("UPDATE podcast_schedules SET created_at = updated_at WHERE created_at IS NULL"))
        # Drop legacy unique constraint on user_id (Postgres & SQLite) so users can create multiple schedules.
        if engine.dialect.name == "postgresql":
            for uq in inspector.get_unique_constraints("podcast_schedules"):
                if uq.get("column_names") == ["user_id"] and uq.get("name"):
                    conn.execute(text(f'ALTER TABLE podcast_schedules DROP CONSTRAINT IF EXISTS "{uq["name"]}"'))
            conn.execute(text("CREATE INDEX IF NOT EXISTS ix_podcast_schedules_user_id ON podcast_schedules (user_id)"))
        else:
            # SQLite auto-creates sqlite_autoindex_* for inline UNIQUE; rebuild table only if unique index exists.
            has_unique_user = any(
                idx.get("unique") and idx.get("column_names") == ["user_id"]
                for idx in inspector.get_indexes("podcast_schedules")
            ) or any(
                uq.get("column_names") == ["user_id"]
                for uq in inspector.get_unique_constraints("podcast_schedules")
            )
            if has_unique_user:
                conn.execute(text("ALTER TABLE podcast_schedules RENAME TO _podcast_schedules_old"))
                conn.execute(text(
                    "CREATE TABLE podcast_schedules ("
                    "id INTEGER PRIMARY KEY, "
                    "user_id VARCHAR NOT NULL REFERENCES users(id) ON DELETE CASCADE, "
                    "name VARCHAR(120) NOT NULL DEFAULT '', "
                    "enabled BOOLEAN NOT NULL DEFAULT 0, "
                    "timezone VARCHAR(64) NOT NULL DEFAULT 'UTC', "
                    "times JSON NOT NULL DEFAULT '[\"07:30\"]', "
                    "grouping_mode VARCHAR(20) NOT NULL DEFAULT 'global', "
                    "day_mode VARCHAR(20) NOT NULL DEFAULT 'same_every_day', "
                    "active_days JSON NOT NULL DEFAULT '[0,1,2,3,4,5,6]', "
                    "project_ids JSON NOT NULL DEFAULT '[]', "
                    "feed_ids JSON NOT NULL DEFAULT '[]', "
                    "day_projects JSON NOT NULL DEFAULT '{}', "
                    "provider VARCHAR(20) NOT NULL DEFAULT 'google', "
                    "style VARCHAR(20) NOT NULL DEFAULT 'two_hosts', "
                    "duration_minutes INTEGER NOT NULL DEFAULT 10, "
                    "language VARCHAR(10), "
                    "priority_prompt TEXT NOT NULL DEFAULT '', "
                    "min_post_words INTEGER NOT NULL DEFAULT 80, "
                    "max_posts_per_episode INTEGER NOT NULL DEFAULT 8, "
                    "last_slot_ran VARCHAR(40), "
                    "last_run_at DATETIME, "
                    "created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP, "
                    "updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP)"
                ))
                conn.execute(text(
                    "INSERT INTO podcast_schedules ("
                    "id, user_id, name, enabled, timezone, times, grouping_mode, day_mode, active_days, "
                    "project_ids, feed_ids, day_projects, provider, style, duration_minutes, language, "
                    "priority_prompt, min_post_words, max_posts_per_episode, last_slot_ran, last_run_at, "
                    "created_at, updated_at) "
                    "SELECT id, user_id, name, enabled, timezone, times, grouping_mode, day_mode, active_days, "
                    "project_ids, feed_ids, day_projects, provider, style, duration_minutes, language, "
                    "priority_prompt, min_post_words, max_posts_per_episode, last_slot_ran, last_run_at, "
                    "COALESCE(created_at, updated_at), updated_at FROM _podcast_schedules_old"
                ))
                conn.execute(text("DROP TABLE _podcast_schedules_old"))
                conn.execute(text("CREATE INDEX IF NOT EXISTS ix_podcast_schedules_user_id ON podcast_schedules (user_id)"))


def add_transcript_columns() -> None:
    """Timestamped captions and video length on saved transcripts (NULL for the ones saved before)."""
    if not inspect(engine).has_table("video_transcripts"):
        return
    columns = {c["name"] for c in inspect(engine).get_columns("video_transcripts")}
    new = {"segments": JSON().compile(dialect=engine.dialect), "length_seconds": "INTEGER"}
    with engine.begin() as conn:
        for name, sql_type in new.items():
            if name not in columns:
                conn.execute(text(f"ALTER TABLE video_transcripts ADD COLUMN {name} {sql_type}"))


def add_source_text_columns() -> None:
    """Cleaned word counts and PDF Markdown transcript columns on existing tables."""
    inspector = inspect(engine)
    if inspector.has_table("web_articles"):
        cols = {c["name"] for c in inspector.get_columns("web_articles")}
        if "word_count" not in cols:
            with engine.begin() as conn:
                conn.execute(text("ALTER TABLE web_articles ADD COLUMN word_count INTEGER"))
    if inspector.has_table("documents"):
        cols = {c["name"] for c in inspector.get_columns("documents")}
        with engine.begin() as conn:
            if "word_count" not in cols:
                conn.execute(text("ALTER TABLE documents ADD COLUMN word_count INTEGER"))
            if "markdown_text" not in cols:
                conn.execute(text("ALTER TABLE documents ADD COLUMN markdown_text TEXT"))
            if "has_images" not in cols:
                bool_default = "FALSE" if engine.dialect.name == "postgresql" else "0"
                conn.execute(text(f"ALTER TABLE documents ADD COLUMN has_images BOOLEAN NOT NULL DEFAULT {bool_default}"))


FRENCH_WORDS = {"le", "la", "les", "des", "est", "et", "une", "un", "du", "pour", "dans", "que", "qui", "pas", "sur"}
ENGLISH_WORDS = {"the", "and", "is", "of", "to", "a", "in", "that", "for", "it", "with", "on", "this", "are", "be"}


def guess_language(transcript_language, sections) -> str:
    """'fr' or 'en' for an old analysis (written in the language of the video)."""
    lang = (transcript_language or "").strip().lower()
    if lang.startswith("fr") or lang.startswith("french"):
        return "fr"
    if lang.startswith("en"):
        return "en"
    words = re.findall(r"[a-zà-ÿ]+", " ".join(s.get("content", "") for s in sections or []).lower())
    french = sum(w in FRENCH_WORDS for w in words)
    english = sum(w in ENGLISH_WORDS for w in words)
    return "fr" if french > english else "en"


MIGRATION_KEY = "legacy_link_analyses_copied"


def copy_legacy_analyses() -> None:
    """Old analyses were stored per link (table link_analyses). Copy them once into the shared table."""
    if not inspect(engine).has_table("link_analyses"):
        return
    with Session(engine) as db:
        if db.get(AppMeta, MIGRATION_KEY) is not None:
            return
        rows = db.execute(
            text("SELECT l.id, l.video_id, a.status, a.error, a.model, a.generated_at, a.sections "
                 "FROM link_analyses a JOIN links l ON l.id = a.link_id "
                 "WHERE a.model IS NOT NULL AND l.video_id IS NOT NULL ORDER BY a.generated_at DESC")
            .columns(generated_at=DateTime(timezone=True), sections=JSON)
        ).all()
        copied = 0
        for link_id, video_id, status, error, model, generated_at, sections in rows:
            transcript = db.scalar(select(VideoTranscript).where(VideoTranscript.video_id == video_id))
            language = guess_language(transcript.language if transcript else None, sections)
            link = db.get(Link, link_id)
            if link.language is None:
                link.language = language
            exists = db.scalar(select(VideoAnalysis).where(
                VideoAnalysis.video_id == video_id, VideoAnalysis.language == language,
                VideoAnalysis.prompt_set == STANDARD,
            ))
            if exists is None:  # newest first: the most recent result of a video wins
                db.add(VideoAnalysis(
                    video_id=video_id, language=language, prompt_set=STANDARD, status="done",
                    error=None, model=model, generated_at=generated_at, sections=sections or [],
                ))
                copied += 1
            db.flush()
        db.add(AppMeta(key=MIGRATION_KEY, value=str(copied)))
        try:
            db.commit()
            logger.info("Copied %d old analyses into video_analyses", copied)
        except IntegrityError:  # another server instance did it at the same moment
            db.rollback()
