import Markdown from "react-markdown";
import type { Link } from "../types";
import { isYouTubeUrl } from "../types";
import { useI18n } from "../i18n";
import PdfNotes from "./PdfNotes";

interface Props {
  link: Link;
  analyzing: boolean;
  defaultOpen: boolean;
  onReanalyze: () => void;
  isAdmin: boolean;
  /** Gallery mode opens the summary in a centered modal via this callback instead of expanding inline. */
  compact?: boolean;
  onOpenModal?: () => void;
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
  const isPdf = link.source_type === "pdf";
  const label =
    link.analysis_status === "none" ? t("analyze") : link.analysis_status === "error" ? t("retry") : t("reanalyze");
  const button = (isAdmin || isPdf || link.analysis_status !== "done") && (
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
          <div className="muted small-text analysis-meta">
            {link.analysis.model} · {new Date(link.analysis.generated_at).toLocaleString(lang)}
          </div>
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
 * Calm, unobtrusive summary disclosure for YouTube links and PDFs.
 * Replaces the bright green pill with a subtle status dot + clean toggle.
 */
export default function LinkAnalysis({ link, analyzing, defaultOpen, onReanalyze, isAdmin, compact, onOpenModal }: Props) {
  const { t, lang } = useI18n();
  const isPdf = link.source_type === "pdf";
  if (!isPdf && !link.video_id && !isYouTubeUrl(link.url) && link.analysis_status === "none") return null;

  const label =
    link.analysis_status === "none" ? t("analyze") : link.analysis_status === "error" ? t("retry") : t("reanalyze");
  const button = (isAdmin || isPdf || link.analysis_status !== "done") && (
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

  // Gallery compact footer trigger (opens clean centered modal)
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
            <span className="status-label">{t("notAnalysed")}</span>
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
      <details className="analysis" open={defaultOpen}>
        <summary className="analysis-summary">
          <span className="status-dot ready" aria-hidden="true" />
          <span className="analysis-summary-title">{t("analysisTitle")}</span>
          <span className="muted small-text analysis-summary-meta">
            {analysis.model} · {new Date(analysis.generated_at).toLocaleString(lang)}
          </span>
        </summary>
        {analysis.sections.map((section) => (
          <section key={section.prompt_id} className="analysis-section">
            <h3>{section.title}</h3>
            <div className="markdown">
              <Markdown>{section.content}</Markdown>
            </div>
          </section>
        ))}
        {!errorRow && button}
      </details>
    </>
  );
}
