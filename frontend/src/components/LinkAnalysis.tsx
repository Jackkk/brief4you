import Markdown from "react-markdown";
import type { Link } from "../types";
import { isYouTubeUrl } from "../types";

interface Props {
  link: Link;
  analyzing: boolean;
  defaultOpen: boolean;
  onReanalyze: () => void;
}

/** Shows the AI analysis of a YouTube link (summary, insights, …) and a Re-analyze button. */
export default function LinkAnalysis({ link, analyzing, defaultOpen, onReanalyze }: Props) {
  if (!isYouTubeUrl(link.url) && link.analysis_status === "none") return null;

  const button = (
    <button className="secondary small" onClick={onReanalyze} disabled={analyzing}>
      {analyzing ? "Analysing…" : link.analysis_status === "none" ? "Analyze" : "Re-analyze"}
    </button>
  );

  if (analyzing) {
    return (
      <div className="analysis">
        <p className="muted analysis-loading">
          <span className="spinner" aria-hidden /> Getting the transcript and asking Gemini… (about 10 s)
        </p>
      </div>
    );
  }

  const errorRow = link.analysis_status === "error" && (
    <div className="analysis analysis-row">
      <span className="badge badge-error">Analysis failed</span>
      <span className="error analysis-error">{link.analysis_error}</span>
      {button}
    </div>
  );

  if (!link.analysis) {
    if (errorRow) return errorRow;
    return (
      <div className="analysis analysis-row">
        <span className="badge">Not analysed</span>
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
          <span className="badge badge-done">AI analysis</span>
          <span className="muted small-text">
            {analysis.model} · {new Date(analysis.generated_at).toLocaleString()}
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
