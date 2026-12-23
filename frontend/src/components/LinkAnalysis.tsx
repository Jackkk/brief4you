import { useState } from "react";
import Markdown from "react-markdown";
import { shareApi } from "../api";
import type { Link } from "../types";
import { useI18n } from "../i18n";
import ChatPanel, { ChatIcon } from "./ChatPanel";
import PdfNotes from "./PdfNotes";

interface Props {
  link: Link;
  analyzing: boolean;
  defaultOpen: boolean;
  onReanalyze: () => void;
  isAdmin: boolean;
  compact?: boolean;
  onOpenModal?: () => void;
}

function buildMarkdown(link: Link): string {
  const title = link.document ? link.title || link.document.filename : link.title || link.url;
  const parts = [`# ${title}`, ""];
  const source = link.document ? link.document.source_url : link.url;
  if (source) parts.push(`Source: ${source}`, "");
  if (link.analysis?.sections?.length) {
    for (const s of link.analysis.sections) {
      parts.push(`## ${s.title}`, "", s.content, "");
    }
  }
  return parts.join("\n").trim();
}

function SummaryUtilityButtons({ link }: { link: Link }) {
  const { lang } = useI18n();
  const [copiedMd, setCopiedMd] = useState(false);
  const [shareMsg, setShareMsg] = useState<string | null>(null);
  const [sharing, setSharing] = useState(false);
  const isPdf = link.source_type === "pdf";

  const copyMarkdown = async () => {
    try {
      await navigator.clipboard.writeText(buildMarkdown(link));
      setCopiedMd(true);
      window.setTimeout(() => setCopiedMd(false), 1600);
    } catch {
      // ignore clipboard errors
    }
  };

  const shareBrief = async () => {
    setSharing(true);
    setShareMsg(null);
    try {
      const info = await shareApi.create(link.id);
      const absUrl = `${window.location.origin}${info.path}`;
      try {
        await navigator.clipboard.writeText(absUrl);
        setShareMsg(lang === "fr" ? "Lien de partage copié ✓" : "Share link copied ✓");
      } catch {
        window.prompt(lang === "fr" ? "Lien de partage" : "Share link", absUrl);
      }
      window.setTimeout(() => setShareMsg(null), 2600);
    } catch {
      setShareMsg(lang === "fr" ? "Erreur de partage" : "Could not share");
    } finally {
      setSharing(false);
    }
  };

  return (
    <span className="summary-utils">
      <button type="button" className="secondary small" onClick={() => void copyMarkdown()}>
        {copiedMd ? (lang === "fr" ? "Copié ✓" : "Copied ✓") : lang === "fr" ? "Copier MD" : "Copy MD"}
      </button>
      {!isPdf && (
        <button type="button" className="secondary small" disabled={sharing} onClick={() => void shareBrief()}>
          {shareMsg || (lang === "fr" ? "Partager" : "Share")}
        </button>
      )}
    </span>
  );
}

/** Shared body used both inline and inside the Gallery summary modal. */
export function AnalysisBody({
  link,
  analyzing,
  onReanalyze,
  isAdmin,
}: {
  link: Link;
  analyzing: boolean;
  onReanalyze: () => void;
  isAdmin: boolean;
}) {
  const { t, lang } = useI18n();
  const [chatOpen, setChatOpen] = useState(false);
  const isPdf = link.source_type === "pdf";
  const isWeb = link.source_type === "web";
  const label =
    link.analysis_status === "none" ? t("analyze") : link.analysis_status === "error" ? t("retry") : t("reanalyze");
  const button = (isAdmin || isPdf || isWeb || link.analysis_status !== "done") && (
    <button type="button" className="secondary small" onClick={onReanalyze} disabled={analyzing}>
      {analyzing ? t("analysing") : label}
    </button>
  );

  if (analyzing) {
    return (
      <p className="muted analysis-loading">
        <span className="spinner" aria-hidden /> {isPdf ? t("pdfAnalysingWait") : t("analysingWait")}
      </p>
    );
  }

  return (
    <>
      {link.analysis_status === "error" && (
        <div className="analysis-row">
          <span className="status-label status-error">{t("analysisFailed")}</span>
          <span className="error analysis-error">{link.analysis_error}</span>
          {button}
        </div>
      )}
      {isPdf && link.document && <PdfNotes doc={link.document} analysed={!!link.analysis} />}
      {link.analysis ? (
        <>
          <div className="analysis-meta-row">
            <span className="muted small-text">
              {link.analysis.model} · {new Date(link.analysis.generated_at).toLocaleString(lang)}
            </span>
            <span className="summary-utils">
              <button
                type="button"
                className={chatOpen ? "chat-toggle-btn active" : "chat-toggle-btn"}
                aria-expanded={chatOpen}
                onClick={() => setChatOpen((o) => !o)}
              >
                <ChatIcon size={13} />
                <span>{lang === "fr" ? "Discuter" : "Chat"}</span>
              </button>
              <SummaryUtilityButtons link={link} />
            </span>
          </div>
          {chatOpen && <ChatPanel link={link} onClose={() => setChatOpen(false)} />}
          {link.analysis.sections.map((section) => (
            <section key={section.prompt_id} className="analysis-section">
              <h3>{section.title}</h3>
              <div className="markdown">
                <Markdown>{section.content}</Markdown>
              </div>
            </section>
          ))}
          {link.analysis_status !== "error" && button}
        </>
      ) : (
        link.analysis_status !== "error" && (
          <div className="analysis-row">
            <span className="status-label">{t("notAnalysed")}</span>
            {button}
          </div>
        )
      )}
    </>
  );
}

/**
 * Calm, unobtrusive summary disclosure for YouTube, PDF, and Web article links.
 */
export default function LinkAnalysis({ link, analyzing, defaultOpen, onReanalyze, isAdmin, compact, onOpenModal }: Props) {
  const { t, lang } = useI18n();
  const [chatOpen, setChatOpen] = useState(false);
  const isPdf = link.source_type === "pdf";
  const isWeb = link.source_type === "web";

  const label =
    link.analysis_status === "none" ? t("analyze") : link.analysis_status === "error" ? t("retry") : t("reanalyze");
  const button = (isAdmin || isPdf || isWeb || link.analysis_status !== "done") && (
    <button type="button" className="secondary small" onClick={onReanalyze} disabled={analyzing}>
      {analyzing ? t("analysing") : label}
    </button>
  );

  if (analyzing) {
    return (
      <div className="analysis">
        <p className="muted analysis-loading">
          <span className="spinner" aria-hidden /> {isPdf ? t("pdfAnalysingWait") : t("analysingWait")}
        </p>
      </div>
    );
  }

  if (compact && onOpenModal) {
    if (link.analysis) {
      return (
        <button type="button" className="summary-trigger" onClick={onOpenModal}>
          <span className="status-dot ready" aria-hidden="true" />
          <span>{t("analysisTitle")}</span>
        </button>
      );
    }
    if (link.analysis_status === "error") {
      return (
        <button type="button" className="summary-trigger error-tone" onClick={onOpenModal}>
          <span className="status-dot error" aria-hidden="true" />
          <span>{t("analysisFailed")}</span>
        </button>
      );
    }
    return button || null;
  }

  const errorRow = link.analysis_status === "error" && (
    <div className="analysis analysis-row">
      <span className="status-label status-error">{t("analysisFailed")}</span>
      <span className="error analysis-error">{link.analysis_error}</span>
      {button}
    </div>
  );

  const notes = isPdf && link.document && <PdfNotes doc={link.document} analysed={!!link.analysis} />;

  if (!link.analysis) {
    return (
      <>
        {errorRow || (
          <div className="analysis analysis-row">
            <span className="status-label">{isWeb ? (lang === "fr" ? "Article web" : "Web article") : t("notAnalysed")}</span>
            {button}
          </div>
        )}
        {notes}
      </>
    );
  }

  const { analysis } = link;
  return (
    <>
      {errorRow}
      {notes}
      <div className="analysis-header-row">
        <details className="analysis" open={defaultOpen}>
          <summary className="analysis-summary">
            <span className="status-dot ready" aria-hidden="true" />
            <span className="analysis-summary-title">{t("analysisTitle")}</span>
            <span className="muted small-text analysis-summary-meta">
              {analysis.model} · {new Date(analysis.generated_at).toLocaleString(lang)}
            </span>
            <button
              type="button"
              className={chatOpen ? "chat-toggle-btn active push-right" : "chat-toggle-btn push-right"}
              aria-expanded={chatOpen}
              onClick={(e) => {
                e.preventDefault();
                e.stopPropagation();
                setChatOpen((o) => !o);
              }}
            >
              <ChatIcon size={13} />
              <span>{lang === "fr" ? "Discuter" : "Chat"}</span>
            </button>
          </summary>
          <div className="analysis-inline-utils">
            <SummaryUtilityButtons link={link} />
            {!errorRow && button}
          </div>
          {analysis.sections.map((section) => (
            <section key={section.prompt_id} className="analysis-section">
              <h3>{section.title}</h3>
              <div className="markdown">
                <Markdown>{section.content}</Markdown>
              </div>
            </section>
          ))}
        </details>
      </div>
      {chatOpen && <ChatPanel link={link} onClose={() => setChatOpen(false)} />}
    </>
  );
}
