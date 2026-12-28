import type { PdfDocument } from "../types";
import { useI18n } from "../i18n";

/** Says honestly what a PDF's text and analysis cover (scanned pages, shortened or partial reading). */
export default function PdfNotes({ doc, analysed }: { doc: PdfDocument; analysed: boolean }) {
  const { t } = useI18n();
  const notes: { text: string; warn?: boolean }[] = [];
  if (analysed && doc.analysis_pages_not_covered > 0) {
    notes.push({ text: t("pdfNotCovered", { count: doc.analysis_pages_not_covered }), warn: true });
  }
  if (analysed && doc.analysis_mode === "pages") notes.push({ text: t("pdfReadPages") });
  if (!analysed && doc.text_layer === "none") notes.push({ text: t("pdfScanned") });
  if (!analysed && doc.text_layer === "partial") notes.push({ text: t("pdfPartial", { count: doc.pages_without_text }) });
  if (doc.text_truncated) notes.push({ text: t("pdfTextTruncated", { read: doc.pages_read, total: doc.page_count }) });
  if (analysed && doc.analysis_input_truncated) notes.push({ text: t("pdfInputTruncated") });
  if (notes.length === 0) return null;
  return (
    <ul className="pdf-notes">
      {notes.map((note) => (
        <li key={note.text} className={note.warn ? "notice" : "muted small-text"}>
          {note.text}
        </li>
      ))}
    </ul>
  );
}
