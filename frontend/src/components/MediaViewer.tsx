import { useCallback, useEffect, useRef, useState } from "react";
import { ApiError, chaptersApi, documentsApi } from "../api";
import type { Chapters, Link } from "../types";
import { useI18n } from "../i18n";

/* Minimal typing of YouTube's official IFrame Player API (https://developers.google.com/youtube/iframe_api_reference). */
interface YTPlayer {
  seekTo: (seconds: number, allowSeekAhead: boolean) => void;
  playVideo: () => void;
  getCurrentTime: () => number;
  destroy: () => void;
}
interface YTNamespace {
  Player: new (
    element: HTMLElement,
    options: {
      host?: string;
      videoId: string;
      playerVars?: Record<string, number | string>;
      events?: { onReady?: () => void; onError?: (event: { data: number }) => void };
    },
  ) => YTPlayer;
}
declare global {
  interface Window {
    YT?: YTNamespace;
    onYouTubeIframeAPIReady?: () => void;
  }
}

let youtubeApi: Promise<YTNamespace> | null = null;

function loadYouTubeApi(): Promise<YTNamespace> {
  if (window.YT?.Player) return Promise.resolve(window.YT);
  if (!youtubeApi) {
    youtubeApi = new Promise<YTNamespace>((resolve, reject) => {
      const previous = window.onYouTubeIframeAPIReady;
      window.onYouTubeIframeAPIReady = () => {
        previous?.();
        if (window.YT) resolve(window.YT);
      };
      const script = document.createElement("script");
      script.src = "https://www.youtube.com/iframe_api";
      script.async = true;
      script.onerror = () => {
        youtubeApi = null;
        reject(new Error("YouTube player could not load"));
      };
      document.head.appendChild(script);
      setTimeout(() => reject(new Error("YouTube player timeout")), 15_000);
    });
  }
  return youtubeApi;
}

export const formatTime = (total: number) => {
  const s = Math.max(0, Math.floor(total));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const sec = String(s % 60).padStart(2, "0");
  return h > 0 ? `${h}:${String(m).padStart(2, "0")}:${sec}` : `${m}:${sec}`;
};

const watchUrl = (videoId: string, start = 0) =>
  `https://www.youtube.com/watch?v=${encodeURIComponent(videoId)}${start > 0 ? `&t=${Math.floor(start)}s` : ""}`;

const POLL_MS = 3000;
const MAX_POLLS = 70; // a run older than 3 minutes is reported as interrupted by the server

interface Props {
  link: Link;
  isAdmin: boolean;
  onClose: () => void;
  onError: (err: unknown) => void;
}

export default function MediaViewer(props: Props) {
  return props.link.source_type === "pdf" ? <PdfViewer {...props} /> : <VideoPlayer {...props} />;
}

function VideoPlayer({ link, isAdmin, onClose }: Props) {
  const { t } = useI18n();
  const videoId = link.video_id ?? "";
  const holder = useRef<HTMLDivElement>(null);
  const player = useRef<YTPlayer | null>(null);
  const [embedFailed, setEmbedFailed] = useState(link.embeddable === false);
  const [fallbackStart, setFallbackStart] = useState<number | null>(null); // plain iframe if the API can't load
  const [now, setNow] = useState(0);

  useEffect(() => {
    if (embedFailed || !holder.current) return;
    let cancelled = false;
    const target = document.createElement("div");
    holder.current.replaceChildren(target);
    loadYouTubeApi()
      .then((YT) => {
        if (cancelled) return;
        player.current = new YT.Player(target, {
          host: "https://www.youtube-nocookie.com",
          videoId,
          playerVars: { rel: 0, playsinline: 1, autoplay: 1, origin: window.location.origin },
          events: {
            // 101 / 150: the owner doesn't allow embedded playback.
            onError: (event) => (event.data === 101 || event.data === 150 ? setEmbedFailed(true) : undefined),
          },
        });
      })
      .catch(() => !cancelled && setFallbackStart(0));
    return () => {
      cancelled = true;
      player.current?.destroy();
      player.current = null;
    };
  }, [videoId, embedFailed]);

  useEffect(() => {
    const timer = setInterval(() => {
      const time = player.current?.getCurrentTime?.();
      if (typeof time === "number") setNow(time);
    }, 1000);
    return () => clearInterval(timer);
  }, []);

  const seek = useCallback(
    (seconds: number) => {
      if (embedFailed) {
        window.open(watchUrl(videoId, seconds), "_blank", "noopener");
      } else if (player.current?.seekTo) {
        player.current.seekTo(seconds, true);
        player.current.playVideo();
        setNow(seconds);
      } else {
        setFallbackStart(seconds);
      }
    },
    [embedFailed, videoId],
  );

  return (
    <div className="viewer" role="region" aria-label={t("playerTitle", { title: link.title || link.url })}>
      <div className="viewer-stage">
        {embedFailed ? (
          <div className="viewer-blocked">
            <p>{t("playerNotEmbeddable")}</p>
            <a className="button-link" href={watchUrl(videoId)} target="_blank" rel="noopener noreferrer">
              {t("playerOpenYouTube")}
            </a>
          </div>
        ) : fallbackStart !== null ? (
          <iframe
            key={fallbackStart}
            src={`https://www.youtube-nocookie.com/embed/${encodeURIComponent(videoId)}?rel=0&playsinline=1&autoplay=1&start=${Math.floor(fallbackStart)}`}
            title={link.title || "YouTube"}
            allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
            allowFullScreen
          />
        ) : (
          <div ref={holder} className="viewer-holder" />
        )}
      </div>
      <ChapterPanel link={link} isAdmin={isAdmin} now={now} onSeek={seek} />
      <div className="viewer-bar">
        <a href={watchUrl(videoId, now)} target="_blank" rel="noopener noreferrer" className="small-text">
          {t("playerOpenYouTube")}
        </a>
        <button className="secondary small push-right" onClick={onClose}>
          {t("playerClose")}
        </button>
      </div>
    </div>
  );
}

function ChapterPanel({ link, isAdmin, now, onSeek }: { link: Link; isAdmin: boolean; now: number; onSeek: (s: number) => void }) {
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

  return (
    <section className="chapters" aria-labelledby={`chapters-${link.id}`} aria-busy={working}>
      <div className="chapters-head">
        <h3 id={`chapters-${link.id}`}>{t("chaptersTitle")}</h3>
        {data?.status === "done" && (
          <span className={data.source === "creator" ? "badge badge-done" : "badge badge-ai"}>
            {data.source === "creator" ? t("chaptersByCreator") : t("chaptersByAi")}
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
      {working ? (
        <p className="muted analysis-loading">
          <span className="spinner" aria-hidden /> {t("chaptersWorking")}
        </p>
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
      )}
    </section>
  );
}

function PdfViewer({ link, onClose, onError }: Props) {
  const { t } = useI18n();
  const [url, setUrl] = useState<string | null>(null);
  const [failure, setFailure] = useState<string | null>(null);

  useEffect(() => {
    let created: string | null = null;
    let cancelled = false;
    documentsApi
      .blobUrl(link)
      .then((u) => {
        created = u;
        if (cancelled) URL.revokeObjectURL(u);
        else setUrl(u);
      })
      .catch((err) => !cancelled && setFailure(err instanceof Error ? err.message : String(err)));
    return () => {
      cancelled = true;
      if (created) URL.revokeObjectURL(created);
    };
  }, [link]);

  const name = link.title || link.document?.filename || "PDF";
  return (
    <div className="viewer" role="region" aria-label={t("pdfViewerTitle", { title: name })}>
      <div className="viewer-stage viewer-pdf">
        {failure ? (
          <div className="viewer-blocked">
            <p className="error" role="alert">{failure}</p>
          </div>
        ) : url ? (
          <iframe src={url} title={name} />
        ) : (
          <p className="muted analysis-loading viewer-blocked">
            <span className="spinner" aria-hidden /> {t("loading")}
          </p>
        )}
      </div>
      <div className="viewer-bar">
        {url && (
          <a href={url} target="_blank" rel="noopener noreferrer" className="small-text">
            {t("pdfOpenTab")}
          </a>
        )}
        <button
          className="secondary small"
          onClick={() => void documentsApi.open(link, true).catch(onError)}
        >
          {t("podcastDownload")}
        </button>
        <button className="secondary small push-right" onClick={onClose}>
          {t("playerClose")}
        </button>
      </div>
    </div>
  );
}
