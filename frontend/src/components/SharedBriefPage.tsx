import { useEffect, useState } from "react";
import Markdown from "react-markdown";
import { shareApi, tokenStore, type SharedBriefData } from "../api";
import { formatTime } from "./ChapterPanel";
import "./landing.css";

interface Props {
  slug: string;
}

function toMarkdown(data: SharedBriefData): string {
  const parts = [`# ${data.title}`, "", `Source: ${data.url}`, ""];
  if (data.analysis?.sections?.length) {
    for (const s of data.analysis.sections) {
      parts.push(`## ${s.title}`, "", s.content, "");
    }
  }
  if (data.chapters?.length) {
    parts.push("## Chapters", "");
    for (const c of data.chapters) {
      parts.push(`- ${formatTime(c.start_seconds)} — ${c.title}`);
    }
    parts.push("");
  }
  parts.push("_Briefed with Brief4you_");
  return parts.join("\n");
}

export default function SharedBriefPage({ slug }: Props) {
  const [data, setData] = useState<SharedBriefData | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [startSec, setStartSec] = useState(0);
  const [copied, setCopied] = useState(false);
  const isSignedIn = Boolean(tokenStore.get());

  useEffect(() => {
    shareApi
      .readPublic(slug)
      .then(setData)
      .catch(() => setError("This shared brief was not found or has been revoked."));
  }, [slug]);

  const copyMd = async () => {
    if (!data) return;
    try {
      await navigator.clipboard.writeText(toMarkdown(data));
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    } catch {
      // ignore clipboard errors
    }
  };

  return (
    <div className="lp-root">
      <header className="lp-topbar">
        <div className="lp-container lp-topbar-inner">
          <a className="lp-brand" href="/" aria-label="Brief4you">
            <img className="lp-brand-wordmark" src="/logo-wordmark-white.png" alt="Brief4you" height={30} />
          </a>
          <div className="lp-topbar-right">
            <a className="lp-btn lp-btn-primary" href="/">
              {isSignedIn ? "Open Brief4you" : "Log in"}
            </a>
          </div>
        </div>
      </header>

      <main className="lp-container shared-brief-main">
        {error ? (
          <div className="card shared-brief-card">
            <h1 className="shared-brief-title">Brief unavailable</h1>
            <p className="muted">{error}</p>
            <a className="lp-btn lp-btn-primary" href="/">
              Go to Brief4you
            </a>
          </div>
        ) : !data ? (
          <p className="muted">Loading brief…</p>
        ) : (
          <article className="card shared-brief-card">
            <div className="shared-brief-head">
              <div>
                <div className="shared-brief-meta">
                  <span>{data.video_id ? "YouTube" : "Web article"}</span>
                  {data.duration_seconds ? <span>· {formatTime(data.duration_seconds)}</span> : null}
                </div>
                <h1 className="shared-brief-title">{data.title}</h1>
                <a className="shared-brief-source" href={data.url} target="_blank" rel="noopener noreferrer">
                  Open original source ↗
                </a>
              </div>
              <button type="button" className="secondary small" onClick={() => void copyMd()}>
                {copied ? "Copied Markdown ✓" : "Copy Markdown"}
              </button>
            </div>

            {data.video_id && data.embeddable !== false && (
              <div className="shared-brief-player">
                <iframe
                  title={data.title}
                  src={`https://www.youtube-nocookie.com/embed/${encodeURIComponent(data.video_id)}?start=${startSec}&rel=0`}
                  allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture"
                  allowFullScreen
                />
              </div>
            )}

            {data.chapters.length > 0 && (
              <section className="shared-brief-section">
                <h2>Chapters</h2>
                <div className="shared-chapters">
                  {data.chapters.map((ch) => (
                    <button
                      key={`${ch.start_seconds}-${ch.title}`}
                      type="button"
                      className={startSec === ch.start_seconds ? "shared-ch active" : "shared-ch"}
                      onClick={() => setStartSec(ch.start_seconds)}
                    >
                      <span className="lp-tabular">{formatTime(ch.start_seconds)}</span>
                      <span>{ch.title}</span>
                    </button>
                  ))}
                </div>
              </section>
            )}

            {data.analysis?.sections?.map((sec) => (
              <section key={sec.prompt_id} className="shared-brief-section">
                <h2>{sec.title}</h2>
                <div className="markdown">
                  <Markdown>{sec.content}</Markdown>
                </div>
              </section>
            ))}

            <div className="shared-brief-cta">
              <div>
                <strong>{isSignedIn ? "Saved in Brief4you" : "Understand more. Your way."}</strong>
                <div className="muted small-text">
                  {isSignedIn
                    ? "Open your library to manage projects, chapters, and podcasts."
                    : "Save YouTube videos, PDFs, and web articles—or turn them into podcasts."}
                </div>
              </div>
              <a className="lp-btn lp-btn-primary" href="/">
                {isSignedIn ? "Open my library" : "Log in with Google"}
              </a>
            </div>
          </article>
        )}
      </main>
    </div>
  );
}
