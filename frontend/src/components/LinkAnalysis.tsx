import Markdown from "react-markdown";
import type { Link } from "../types";
import { isYouTubeUrl } from "../types";
import { useI18n } from "../i18n";

interface Props {
  link: Link;
  analyzing: boolean;
  defaultOpen: boolean;
  onReanalyze: () => void;
  isAdmin: boolean;
}

/**
 * Shows the AI analysis of a YouTube link (summary, insights, …).
 * Admins can always re-run it (it is shared by all users); others can only retry after an error.
 */
export default function LinkAnalysis({ link, analyzing, defaultOpen, onReanalyze, isAdmin }: Props) {
  const { t, lang } = useI18n();
  if (!link.video_id && !isYouTubeUrl(link.url) && link.analysis_status === "none") return null;

  const label =
    link.analysis_status === "none" ? t("analyze") : link.analysis_status === "error" ? t("retry") : t("reanalyze");
  const button = (isAdmin || link.analysis_status !== "done") && (
    <button className="secondary small" onClick={onReanalyze} disabled={analyzing}>
      {analyzing ? t("analysing") : label}
    </button>
  );

  if (analyzing) {
    return (
      <div className="analysis">
        <p className="muted analysis-loading">
          <span className="spinner" aria-hidden /> {t("analysingWait")}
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

  if (!link.analysis) {
    if (errorRow) return errorRow;
    return (
      <div className="analysis analysis-row">
        <span className="badge">{t("notAnalysed")}</span>
        {button}
      </div>
    );
  }

  const { analysis } = link;
  return (
    <>
      {errorRow}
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
