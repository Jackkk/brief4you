import { useRef, useState, type FormEvent } from "react";
import { ApiError, documentsApi } from "../api";
import type { Link, Project } from "../types";
import { useI18n } from "../i18n";
import ProjectPicker from "./ProjectPicker";

interface Props {
  /** Library: lets the user pick projects. Project page: the PDF goes into this project. */
  projects?: Project[];
  projectId?: number;
  /** Called after the file is saved; `created` is false when the same PDF was already in the library. */
  onImported: (link: Link, created: boolean) => Promise<void> | void;
  onError: (err: unknown) => void;
  existingIds: number[];
}

/** Import a PDF from the device or from a public web address. */
export default function PdfImport({ projects, projectId, onImported, onError, existingIds }: Props) {
  const { t } = useI18n();
  const [file, setFile] = useState<File | null>(null);
  const [url, setUrl] = useState("");
  const [projectIds, setProjectIds] = useState<number[]>([]);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const fileInput = useRef<HTMLInputElement>(null);

  const run = async (action: (ids: number[]) => Promise<Link>) => {
    setBusy(true);
    setProblem(null);
    try {
      const ids = projectId ? [projectId] : projectIds;
      const link = await action(ids);
      const created = !existingIds.includes(link.id);
      setFile(null);
      setUrl("");
      setProjectIds([]);
      if (fileInput.current) fileInput.current.value = "";
      setBusy(false);
      await onImported(link, created);
    } catch (err) {
      setBusy(false);
      // Show import problems (scanned, protected, too big…) right here; sign-in problems go to the app.
      if (err instanceof ApiError && err.status !== 401) {
        setProblem(err.message);
      } else {
        onError(err);
      }
    }
  };

  const importFile = (e: FormEvent) => {
    e.preventDefault();
    if (!file) return;
    if (!file.name.toLowerCase().endsWith(".pdf") && file.type !== "application/pdf") {
      setProblem(t("pdfOnly"));
      return;
    }
    void run((ids) => documentsApi.upload(file, ids));
  };

  const importUrl = (e: FormEvent) => {
    e.preventDefault();
    if (url.trim()) void run((ids) => documentsApi.fromUrl(url.trim(), ids));
  };

  return (
    <details className="card pdf-import">
      <summary>{projectId ? t("pdfImportToProject") : t("pdfImportTitle")}</summary>
      <p className="muted small-text">{t("pdfImportHelp")}</p>
      <form className="row" onSubmit={importFile}>
        <label className="file-pick">
          <input
            ref={fileInput}
            type="file"
            accept="application/pdf,.pdf"
            className="visually-hidden"
            onChange={(e) => {
              setFile(e.target.files?.[0] ?? null);
              setProblem(null);
            }}
          />
          <span className="file-pick-button">{t("pdfChooseFile")}</span>
          <span className={file ? "file-pick-name" : "file-pick-name muted"}>{file ? file.name : t("pdfNoFile")}</span>
        </label>
        <button type="submit" disabled={busy || !file}>
          {t("pdfImportFile")}
        </button>
      </form>
      <form className="row" onSubmit={importUrl}>
        <input
          type="url"
          placeholder={t("pdfUrlPlaceholder")}
          aria-label={t("pdfUrlLabel")}
          value={url}
          onChange={(e) => setUrl(e.target.value)}
        />
        <button type="submit" disabled={busy || !url.trim()}>
          {t("pdfImportUrl")}
        </button>
      </form>
      {projects && projects.length > 0 && !projectId && (
        <ProjectPicker projects={projects} selected={projectIds} onChange={setProjectIds} label={t("addToProjects")} />
      )}
      {busy && (
        <p className="muted analysis-loading">
          <span className="spinner" aria-hidden /> {t("pdfUploading")}
        </p>
      )}
      {problem && (
        <p className="error" role="alert">
          {problem}
        </p>
      )}
    </details>
  );
}
