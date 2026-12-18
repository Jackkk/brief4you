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
}

/**
 * Shows the AI analysis of a YouTube link or a PDF (summary, insights, …).
 * Video analyses are shared: admins can always re-run them, others only retry after an error.
 * A PDF's analysis is private, so its owner can always run it again (e.g. after changing language).
 */
export default function LinkAnalysis({ link, analyzing, defaultOpen, onReanalyze, isAdmin }: Props) {
  const { t, lang } = useI18n();
  const isPdf = link.source_type === "pdf";
  if (!isPdf && !link.video_id && !isYouTubeUrl(link.url) && link.analysis_status === "none") return null;

  const label =
    link.analysis_status === "none" ? t("analyze") : link.analysis_status === "error" ? t("retry") : t("reanalyze");
  const button = (isAdmin || isPdf || link.analysis_status !== "done") && (
    <button className="secondary small" onClick={onReanalyze} disabled={analyzing}>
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

  const errorRow = link.analysis_status === "error" && (
    <div className="analysis analysis-row">
      <span className="badge badge-error">{t("analysisFailed")}</span>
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
            <span className="badge">{t("notAnalysed")}</span>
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
        <summary>
          <span className="badge badge-done">{t("analysisTitle")}</span>
          <span className="muted small-text">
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
