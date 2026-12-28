import { useCallback, useEffect, useRef, useState } from "react";
import { documentsApi } from "../api";
import type { Link } from "../types";
import { useI18n } from "../i18n";
import ChapterPanel from "./ChapterPanel";

export { formatTime } from "./ChapterPanel";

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

const watchUrl = (videoId: string, start = 0) =>
  `https://www.youtube.com/watch?v=${encodeURIComponent(videoId)}${start > 0 ? `&t=${Math.floor(start)}s` : ""}`;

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
