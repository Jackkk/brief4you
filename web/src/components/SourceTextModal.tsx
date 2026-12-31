import { useEffect, useState } from "react";
import Markdown from "react-markdown";
import { linksApi } from "../api";
import { useI18n } from "../i18n";
import type { Link, SourceTextResponse } from "../types";

export function SourceTextModal({ link, onClose }: { link: Link; onClose: () => void }) {
  const { lang } = useI18n();
  const [data, setData] = useState<SourceTextResponse | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);

  useEffect(() => {
    let cancelled = false;
    setData(null);
    setError(null);
    linksApi
      .sourceText(link.id)
      .then((res) => {
        if (!cancelled) setData(res);
      })
      .catch((err) => {
        if (!cancelled) setError(err instanceof Error ? err.message : lang === "fr" ? "Impossible de charger le texte." : "Could not load source text.");
      });
    return () => {
      cancelled = true;
    };
  }, [link.id, lang]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
    };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [onClose]);

  const copyContent = async () => {
    if (!data?.content) return;
    try {
      await navigator.clipboard.writeText(data.content);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    } catch {
      // ignore clipboard errors
    }
  };

  const heading =
    link.source_type === "pdf"
      ? lang === "fr" ? "Markdown du PDF" : "PDF Markdown"
      : lang === "fr" ? "Texte nettoyé de la page" : "Cleaned page text";

  return (
    <div className="modal-backdrop" role="presentation" onClick={onClose}>
      <div
        className="modal-card source-text-modal"
        role="dialog"
        aria-modal="true"
        aria-label={heading}
        onClick={(e) => e.stopPropagation()}
      >
        <div className="source-text-head">
          <div>
            <h3>{heading}</h3>
            <p className="muted small-text">{link.title || link.document?.filename || link.url}</p>
          </div>
          <div className="source-text-actions">
            {data && (
              <>
                <span className="time-chip">
                  {data.word_count.toLocaleString()} {lang === "fr" ? "mots" : "words"}
                </span>
                <button type="button" className="secondary small" onClick={() => void copyContent()}>
                  {copied
                    ? lang === "fr" ? "Copié ✓" : "Copied ✓"
                    : data.format === "markdown"
                      ? lang === "fr" ? "Copier MD" : "Copy MD"
                      : lang === "fr" ? "Copier" : "Copy"}
                </button>
              </>
            )}
            <button type="button" className="secondary small" onClick={onClose} aria-label={lang === "fr" ? "Fermer" : "Close"}>
              ✕
            </button>
          </div>
        </div>
        <div className="source-text-body">
          {!data && !error && (
            <p className="muted">
              <span className="spinner" aria-hidden /> {lang === "fr" ? "Chargement…" : "Loading…"}
            </p>
          )}
          {error && <p className="error">{error}</p>}
          {data && data.format === "markdown" && (
            <div className="markdown">
              <Markdown>{data.content}</Markdown>
            </div>
          )}
          {data && data.format === "text" && (
            <div className="source-text-plain">
              {data.content.split(/\n{2,}/).map((para, i) => (
                <p key={i}>{para}</p>
              ))}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
