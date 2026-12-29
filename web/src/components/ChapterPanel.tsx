import { useCallback, useEffect, useRef, useState } from "react";
import { ApiError, chaptersApi } from "../api";
import type { Chapters, Link } from "../types";
import { useI18n } from "../i18n";
import { VioletArtisan } from "./MicroDelight";

export const formatTime = (total: number) => {
  const s = Math.max(0, Math.floor(total));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const sec = String(s % 60).padStart(2, "0");
  return h > 0 ? `${h}:${String(m).padStart(2, "0")}:${sec}` : `${m}:${sec}`;
};

const POLL_MS = 3000;
const MAX_POLLS = 70; // a run older than 3 minutes is reported as interrupted by the server

/**
 * Timestamped chapters of a saved video (shared by the web player and the Chrome extension's side panel).
 * `now` is the player's current time (highlights the chapter); `onSeek` jumps the player to a chapter.
 */
export default function ChapterPanel({
  link, isAdmin, now, onSeek, collapsible = false,
}: { link: Link; isAdmin: boolean; now: number; onSeek: (s: number) => void; collapsible?: boolean }) {
  const { t, lang } = useI18n();
  const [data, setData] = useState<Chapters | null>(null);
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const alive = useRef(true);

  const poll = useCallback(async () => {
    for (let i = 0; i < MAX_POLLS && alive.current; i++) {
      await new Promise((r) => setTimeout(r, POLL_MS));
      if (!alive.current) return;
      const next = await chaptersApi.get(link.id);
      setData(next);
      if (next.status !== "pending") return;
    }
  }, [link.id]);

  const build = useCallback(
    async (force = false) => {
      setBusy(true);
      setFailure(null);
      try {
        const result = await chaptersApi.build(link.id, force);
        if (!alive.current) return;
        setData(result);
        if (result.status === "pending") await poll();
      } catch (err) {
        if (!alive.current) return;
        setFailure(err instanceof Error ? err.message : String(err));
        if (err instanceof ApiError && err.status >= 500) {
          chaptersApi.get(link.id).then((d) => alive.current && setData(d)).catch(() => undefined);
        }
      } finally {
        if (alive.current) setBusy(false);
      }
    },
    [link.id, poll],
  );

  useEffect(() => {
    alive.current = true;
    chaptersApi
      .get(link.id)
      .then((d) => {
        if (!alive.current) return;
        setData(d);
        // First view of this video: make the chapters now (saved and shared, so only paid once).
        if (d.status === "none") void build();
        else if (d.status === "pending") {
          setBusy(true);
          void poll().finally(() => alive.current && setBusy(false));
        }
      })
      .catch((err) => alive.current && setFailure(err instanceof Error ? err.message : String(err)));
    return () => {
      alive.current = false;
    };
  }, [link.id, build, poll]);

  const chapters = data?.status === "done" ? data.chapters : [];
  const active = chapters.reduce((found, c, i) => (c.start_seconds <= now + 0.5 ? i : found), -1);
  const working = busy || data?.status === "pending";

  const head = (
    <div className="chapters-head">
      <h3 id={`chapters-${link.id}`}>{t("chaptersTitle")}</h3>
      {data?.status === "done" && (
        <span className={data.source === "creator" ? "badge badge-done" : "badge badge-ai"}>
          {data.source === "creator" ? t("chaptersByCreator") : t("chaptersByAi")}
          {data.translated ? ` · ${t("chaptersTranslated")}` : ""}
        </span>
      )}
      {isAdmin && (data?.status === "done" || data?.status === "unavailable") && (
        <button
          className="secondary small push-right"
          disabled={working}
          onClick={() => {
            if (confirm(t("chaptersRebuildConfirm"))) void build(true);
          }}
        >
          {t("chaptersRebuild")}
        </button>
      )}
    </div>
  );
  const body = working ? (
      <div className="analysis-loading">
        <div className="artisan-progress compact">
          <VioletArtisan work="carving" size={38} />
          <div className="artisan-progress-copy">
            <span className="artisan-step-label">{t("chaptersWorking")}</span>
          </div>
        </div>
      </div>
    ) : failure || data?.status === "error" ? (
      <div className="analysis-row">
        <span className="error analysis-error" role="alert">{failure ?? data?.message}</span>
        <button className="secondary small" onClick={() => void build()}>
          {t("retry")}
        </button>
      </div>
    ) : data?.status === "unavailable" ? (
      <p className="muted">{data.message}</p>
    ) : chapters.length > 0 ? (
      <>
        <ol className="chapter-list">
          {chapters.map((c, i) => (
            <li key={c.start_seconds}>
              <button
                className={i === active ? "chapter on" : "chapter"}
                aria-current={i === active ? "true" : undefined}
                onClick={() => onSeek(c.start_seconds)}
              >
                <time>{formatTime(c.start_seconds)}</time>
                <span>{c.title}</span>
              </button>
            </li>
          ))}
        </ol>
        <p className="muted small-text chapter-note">
          {data?.source === "creator" ? t("chaptersCreatorNote") : t("chaptersAiNote")}
          {data?.generated_at && ` · ${new Date(data.generated_at).toLocaleDateString(lang)}`}
        </p>
      </>
    ) : (
      <p className="muted">{t("loading")}</p>
    );

  // The side panel of the Chrome extension: explicit collapse/expand toggle button.
  if (collapsible) {
    return <CollapsibleChapters head={head} body={body} working={working} />;
  }
  return (
    <section className="chapters" aria-labelledby={`chapters-${link.id}`} aria-busy={working}>
      {head}
      {body}
    </section>
  );
}

function CollapsibleChapters({ head, body, working }: { head: React.ReactNode; body: React.ReactNode; working: boolean }) {
  const { lang } = useI18n();
  const [open, setOpen] = useState(true);
  return (
    <section className="chapters chapters-collapsible" aria-busy={working}>
      <div className="chapters-collapse-bar">
        <div className="chapters-collapse-head">{head}</div>
        <button
          type="button"
          className="secondary small chapters-collapse-btn"
          aria-expanded={open}
          onClick={() => setOpen((v) => !v)}
          title={open ? (lang === "fr" ? "Replier les chapitres" : "Collapse chapters") : lang === "fr" ? "Déplier les chapitres" : "Expand chapters"}
        >
          <span>{open ? "▾" : "▸"}</span>
          <span>{open ? (lang === "fr" ? "Replier" : "Collapse") : lang === "fr" ? "Déplier" : "Expand"}</span>
        </button>
      </div>
      {open && body}
    </section>
  );
}
