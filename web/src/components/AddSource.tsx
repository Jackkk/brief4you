import { useEffect, useRef, useState, type DragEvent, type FormEvent } from "react";
import { ApiError, documentsApi, projectsApi, rssFeedsApi } from "../api";
import type { Link, LinkInput, Project, RssFeed } from "../types";
import { isYouTubeChannelUrl, isYouTubeUrl } from "../types";
import { useI18n } from "../i18n";
import ProjectPicker from "./ProjectPicker";

interface Props {
  projects?: Project[];
  projectId?: number;
  existingIds: number[];
  onAddLink: (input: LinkInput) => Promise<boolean>;
  onPdfImported: (link: Link, created: boolean) => Promise<void> | void;
  onRssAdded?: (feed: RssFeed) => Promise<void> | void;
  onProjectCreated?: (project: Project) => void;
  onError: (err: unknown) => void;
}

const isPdfUrl = (value: string) => {
  try {
    return new URL(value).pathname.toLowerCase().endsWith(".pdf");
  } catch {
    return value.toLowerCase().split("?")[0].endsWith(".pdf");
  }
};

const looksLikeFeedUrl = (value: string) => {
  if (isYouTubeChannelUrl(value)) return true;
  try {
    const p = new URL(value).pathname.toLowerCase();
    return (
      p.endsWith(".xml") ||
      p.endsWith(".rss") ||
      p.endsWith(".atom") ||
      p.endsWith("/feed") ||
      p.endsWith("/feed/") ||
      p.endsWith("/rss") ||
      p.endsWith("/rss/")
    );
  } catch {
    return false;
  }
};

/** Unified Gemini-Notebook-style "+ Add source" button + modal for YouTube, webpages, PDFs, and RSS/YouTube channels. */
export default function AddSource({ projects, projectId, existingIds, onAddLink, onPdfImported, onRssAdded, onProjectCreated, onError }: Props) {
  const { t, lang } = useI18n();
  const [open, setOpen] = useState(false);
  const [url, setUrl] = useState("");
  const [title, setTitle] = useState("");
  const [file, setFile] = useState<File | null>(null);
  const [projectIds, setProjectIds] = useState<number[]>(projectId ? [projectId] : []);
  const [forcePdfUrl, setForcePdfUrl] = useState(false);
  const [forceRssUrl, setForceRssUrl] = useState(false);
  const [dragging, setDragging] = useState(false);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [creatingProject, setCreatingProject] = useState(false);
  const [newProjectName, setNewProjectName] = useState("");
  const [projectBusy, setProjectBusy] = useState(false);
  const fileInput = useRef<HTMLInputElement>(null);

  const createProject = async () => {
    const name = newProjectName.trim();
    if (!name) return;
    setProjectBusy(true);
    setProblem(null);
    try {
      const created = await projectsApi.create(name);
      onProjectCreated?.(created);
      setProjectIds((prev) => (prev.includes(created.id) ? prev : [...prev, created.id]));
      setNewProjectName("");
      setCreatingProject(false);
    } catch (err) {
      if (err instanceof ApiError && err.status !== 401) {
        setProblem(err.message);
      } else {
        onError(err);
      }
    } finally {
      setProjectBusy(false);
    }
  };

  const trimmedUrl = url.trim();
  const autoFeed = Boolean(trimmedUrl && looksLikeFeedUrl(trimmedUrl));
  const detectedKind: "pdf-file" | "youtube" | "rss" | "pdf-url" | "web" | null = file
    ? "pdf-file"
    : !trimmedUrl
      ? null
      : isYouTubeUrl(trimmedUrl)
        ? "youtube"
        : autoFeed || forceRssUrl
          ? "rss"
          : forcePdfUrl || isPdfUrl(trimmedUrl)
            ? "pdf-url"
            : "web";

  useEffect(() => {
    if (!open) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape" && !busy) setOpen(false);
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [open, busy]);

  const reset = () => {
    setUrl("");
    setTitle("");
    setFile(null);
    setForcePdfUrl(false);
    setForceRssUrl(false);
    setProblem(null);
    setProjectIds(projectId ? [projectId] : []);
    if (fileInput.current) fileInput.current.value = "";
  };

  const close = () => {
    if (busy) return;
    setOpen(false);
    setProblem(null);
  };

  const acceptFile = (next: File | null) => {
    if (!next) return;
    if (!next.name.toLowerCase().endsWith(".pdf") && next.type !== "application/pdf") {
      setProblem(t("pdfOnly"));
      return;
    }
    setFile(next);
    setUrl("");
    setProblem(null);
  };

  const handleDrop = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    setDragging(false);
    acceptFile(e.dataTransfer.files?.[0] ?? null);
  };

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (!detectedKind) return;
    setBusy(true);
    setProblem(null);
    const ids = projectId ? [projectId] : projectIds;
    try {
      if (detectedKind === "pdf-file" && file) {
        const link = await documentsApi.upload(file, ids);
        const created = !existingIds.includes(link.id);
        reset();
        setOpen(false);
        await onPdfImported(link, created);
      } else if (detectedKind === "pdf-url") {
        const link = await documentsApi.fromUrl(trimmedUrl, ids);
        const created = !existingIds.includes(link.id);
        reset();
        setOpen(false);
        await onPdfImported(link, created);
      } else if (detectedKind === "rss") {
        const feed = await rssFeedsApi.create({
          url: trimmedUrl,
          title: title.trim() || null,
          project_ids: ids,
        });
        reset();
        setOpen(false);
        await onRssAdded?.(feed);
      } else {
        const input: LinkInput = { url: trimmedUrl, title: title.trim() || null };
        if (ids.length > 0) input.project_ids = ids;
        const ok = await onAddLink(input);
        if (ok) {
          reset();
          setOpen(false);
        }
      }
    } catch (err) {
      if (err instanceof ApiError && err.status !== 401) {
        setProblem(err.message);
      } else {
        onError(err);
      }
    } finally {
      setBusy(false);
    }
  };

  const copy =
    lang === "fr"
      ? {
          trigger: "Ajouter une source",
          title: "Ajouter une source",
          subtitle: "Collez une vidéo/chaîne YouTube, une page web, un flux RSS ou un PDF — ou déposez un fichier.",
          dropTitle: "Déposez un PDF ici",
          dropSub: "ou cliquez pour choisir un fichier sur votre appareil",
          or: "ou collez un lien / flux RSS",
          forcePdf: "Importer cette URL comme PDF",
          forceRss: "Suivre ce site ou cette chaîne comme flux RSS (découverte auto)",
          titleOptional: "Titre (optionnel)",
          detectedYoutube: "Vidéo YouTube détectée",
          detectedRss: isYouTubeChannelUrl(trimmedUrl) ? "Chaîne YouTube (flux RSS) détectée" : "Flux RSS / Atom détecté",
          detectedPdfUrl: "PDF public détecté",
          detectedWeb: "Page web détectée",
          detectedPdfFile: "Fichier PDF prêt à importer",
          removeFile: "Retirer",
          submitPdf: "Importer le PDF",
          submitRss: "S'abonner au flux RSS",
          submitLink: "Ajouter",
        }
      : {
          trigger: "Add source",
          title: "Add a source",
          subtitle: "Paste a YouTube video/channel, webpage, RSS feed, or PDF URL — or drop a local PDF.",
          dropTitle: "Drop a PDF here",
          dropSub: "or click to browse from your device",
          or: "or paste a link / RSS feed",
          forcePdf: "Import this URL as a PDF document",
          forceRss: "Follow this site or channel as an RSS feed (auto-discover)",
          titleOptional: "Title (optional)",
          detectedYoutube: "YouTube video detected",
          detectedRss: isYouTubeChannelUrl(trimmedUrl) ? "YouTube channel RSS feed detected" : "RSS / Atom feed detected",
          detectedPdfUrl: "Public PDF URL detected",
          detectedWeb: "Webpage link detected",
          detectedPdfFile: "PDF file ready to import",
          removeFile: "Remove",
          submitPdf: "Import PDF",
          submitRss: "Subscribe to RSS feed",
          submitLink: "Add source",
        };

  const detectedLabel =
    detectedKind === "pdf-file"
      ? copy.detectedPdfFile
      : detectedKind === "youtube"
        ? copy.detectedYoutube
        : detectedKind === "rss"
          ? copy.detectedRss
          : detectedKind === "pdf-url"
            ? copy.detectedPdfUrl
            : detectedKind === "web"
              ? copy.detectedWeb
              : null;

  return (
    <>
      <button type="button" className="add-source-trigger" onClick={() => setOpen(true)}>
        <svg width={16} height={16} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2.2} strokeLinecap="round" aria-hidden="true">
          <path d="M12 5v14M5 12h14" />
        </svg>
        <span>{copy.trigger}</span>
      </button>

      {open && (
        <div
          className="ui-modal-backdrop"
          onClick={(e) => {
            if (e.target === e.currentTarget) close();
          }}
        >
          <div className="ui-modal add-source-modal" role="dialog" aria-modal="true" aria-labelledby="add-source-title">
            <button type="button" className="ui-modal-close" aria-label={t("cancel")} onClick={close}>
              <svg width={18} height={18} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round">
                <path d="M18 6 6 18M6 6l12 12" />
              </svg>
            </button>

            <h2 id="add-source-title" className="ui-modal-title">{copy.title}</h2>
            <p className="ui-modal-sub">{copy.subtitle}</p>

            <form onSubmit={(e) => void submit(e)} className="add-source-form">
              <div
                className={`dropzone${dragging ? " dragging" : ""}${file ? " has-file" : ""}`}
                onDragOver={(e) => {
                  e.preventDefault();
                  setDragging(true);
                }}
                onDragLeave={() => setDragging(false)}
                onDrop={handleDrop}
                onClick={() => !file && fileInput.current?.click()}
                role="button"
                tabIndex={0}
                onKeyDown={(e) => {
                  if (!file && (e.key === "Enter" || e.key === " ")) {
                    e.preventDefault();
                    fileInput.current?.click();
                  }
                }}
              >
                <input
                  ref={fileInput}
                  type="file"
                  accept="application/pdf,.pdf"
                  className="visually-hidden"
                  onChange={(e) => acceptFile(e.target.files?.[0] ?? null)}
                />
                {file ? (
                  <div className="dropzone-file">
                    <svg width={20} height={20} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinejoin="round" aria-hidden="true">
                      <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
                      <path d="M14 2v6h6" />
                    </svg>
                    <span className="dropzone-filename">{file.name}</span>
                    <button
                      type="button"
                      className="icon-text-btn"
                      onClick={(e) => {
                        e.stopPropagation();
                        setFile(null);
                        if (fileInput.current) fileInput.current.value = "";
                      }}
                    >
                      {copy.removeFile}
                    </button>
                  </div>
                ) : (
                  <>
                    <svg width={24} height={24} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.7} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" />
                      <polyline points="17 8 12 3 7 8" />
                      <line x1={12} x2={12} y1={3} y2={15} />
                    </svg>
                    <div className="dropzone-title">{copy.dropTitle}</div>
                    <div className="dropzone-sub">{copy.dropSub}</div>
                  </>
                )}
              </div>

              <div className="or-divider"><span>{copy.or}</span></div>

              <input
                type="text"
                inputMode="url"
                placeholder="https://youtube.com/watch?v=...  or  @channel  or  https://.../document.pdf"
                value={url}
                disabled={busy}
                onChange={(e) => {
                  setUrl(e.target.value);
                  if (e.target.value && file) {
                    setFile(null);
                    if (fileInput.current) fileInput.current.value = "";
                  }
                  setProblem(null);
                }}
                aria-label="URL"
              />

              {trimmedUrl && !isYouTubeUrl(trimmedUrl) && (
                <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
                  <label className="checkbox-inline">
                    <input
                      type="checkbox"
                      checked={autoFeed || forceRssUrl}
                      disabled={autoFeed || isPdfUrl(trimmedUrl)}
                      onChange={(e) => {
                        setForceRssUrl(e.target.checked);
                        if (e.target.checked) setForcePdfUrl(false);
                      }}
                    />
                    <span>{copy.forceRss}</span>
                  </label>
                  {!autoFeed && !forceRssUrl && (
                    <label className="checkbox-inline">
                      <input
                        type="checkbox"
                        checked={forcePdfUrl || isPdfUrl(trimmedUrl)}
                        disabled={isPdfUrl(trimmedUrl)}
                        onChange={(e) => setForcePdfUrl(e.target.checked)}
                      />
                      <span>{copy.forcePdf}</span>
                    </label>
                  )}
                </div>
              )}

              {(detectedKind === "youtube" || detectedKind === "web" || detectedKind === "rss") && (
                <input
                  type="text"
                  placeholder={copy.titleOptional}
                  value={title}
                  disabled={busy}
                  onChange={(e) => setTitle(e.target.value)}
                  aria-label="Title"
                />
              )}

              {detectedLabel && (
                <div className="detected-hint">
                  <span className="detected-dot" aria-hidden="true" />
                  <span>{detectedLabel}</span>
                </div>
              )}

              {projects && !projectId && (
                <div className="add-source-projects">
                  {projects.length > 0 && (
                    <ProjectPicker projects={projects} selected={projectIds} onChange={setProjectIds} label={t("addToProjects")} />
                  )}
                  {creatingProject ? (
                    <div className="inline-new-project">
                      <input
                        type="text"
                        placeholder={lang === "fr" ? "Nom du nouveau projet" : "New project name"}
                        value={newProjectName}
                        disabled={projectBusy}
                        onChange={(e) => setNewProjectName(e.target.value)}
                        onKeyDown={(e) => {
                          if (e.key === "Enter") {
                            e.preventDefault();
                            void createProject();
                          }
                        }}
                      />
                      <button type="button" className="small" disabled={projectBusy || !newProjectName.trim()} onClick={() => void createProject()}>
                        {projectBusy ? t("saving") : lang === "fr" ? "Créer" : "Create"}
                      </button>
                      <button type="button" className="secondary small" disabled={projectBusy} onClick={() => setCreatingProject(false)}>
                        {t("cancel")}
                      </button>
                    </div>
                  ) : (
                    <button type="button" className="inline-link-btn" onClick={() => setCreatingProject(true)}>
                      + {lang === "fr" ? "Créer un projet" : "New project"}
                    </button>
                  )}
                </div>
              )}

              {busy && (
                <p className="muted analysis-loading">
                  <span className="spinner" aria-hidden /> {t("saving")}
                </p>
              )}
              {problem && (
                <p className="error" role="alert">{problem}</p>
              )}

              <div className="ui-modal-actions">
                <button type="button" className="secondary" onClick={close} disabled={busy}>
                  {t("cancel")}
                </button>
                <button type="submit" disabled={busy || !detectedKind}>
                  {busy
                    ? t("saving")
                    : detectedKind === "pdf-file" || detectedKind === "pdf-url"
                      ? copy.submitPdf
                      : detectedKind === "rss"
                        ? copy.submitRss
                        : copy.submitLink}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </>
  );
}
