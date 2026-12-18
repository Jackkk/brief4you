import { useState, type CSSProperties } from "react";
import type { LibraryView, Link, LinkInput, Project } from "../types";
import LinkAnalysis from "./LinkAnalysis";
import LinkForm from "./LinkForm";
import ProjectPicker from "./ProjectPicker";
import { useI18n } from "../i18n";
import { documentsApi } from "../api";
import MediaViewer, { formatTime } from "./MediaViewer";
import { useDisplaySettings, useLibraryView } from "../displaySettings";

interface Props {
  links: Link[];
  openId: number | null; // the analysis of this link is shown expanded (e.g. the one just added)
  onReanalyze: (id: number) => Promise<boolean>;
  isAdmin: boolean;
  projects: Project[];
  // Library: edit, delete and choose projects. Project page: only "Remove from project".
  onUpdate?: (id: number, input: LinkInput) => Promise<boolean>;
  onDelete?: (id: number) => Promise<boolean>;
  onSetProjects?: (id: number, projectIds: number[]) => Promise<boolean>;
  onRemoveFromProject?: (id: number) => Promise<boolean>;
  onError?: (err: unknown) => void;
  emptyText?: string;
  // "Add to podcast list": items picked for the next podcast, from any project.
  queueIds?: number[];
  onToggleQueue?: (id: number, inQueue: boolean) => void;
}

const formatSize = (bytes: number) =>
  bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toFixed(1)} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`;

const PlayIcon = () => (
  <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true" focusable="false">
    <path d="M8 5.5v13a1 1 0 0 0 1.5.86l10.2-6.5a1 1 0 0 0 0-1.72L9.5 4.64A1 1 0 0 0 8 5.5Z" fill="currentColor" />
  </svg>
);

const DocIcon = () => (
  <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true" focusable="false">
    <path d="M7 3h7l5 5v12a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1Zm6.5 1.5V9h4.5" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinejoin="round" />
  </svg>
);

/** 16:9 picture (or placeholder) with the play button on top. */
function Thumbnail({ link, onPlay, label }: { link: Link; onPlay?: () => void; label: string }) {
  const [broken, setBroken] = useState(false);
  const isPdf = link.source_type === "pdf";
  const src = !broken ? link.thumbnail_url : null;
  const picture = src ? (
    <img src={src} alt="" loading="lazy" decoding="async" referrerPolicy="no-referrer" onError={() => setBroken(true)} />
  ) : (
    <span className={isPdf ? "thumb-placeholder thumb-pdf" : "thumb-placeholder"} aria-hidden="true">
      {isPdf || link.video_id ? null : new URL(link.url, "https://x").hostname.replace(/^www\./, "").slice(0, 24)}
    </span>
  );
  return (
    <div className="thumb">
      {picture}
      {onPlay && (
        <button className="thumb-play" onClick={onPlay} aria-label={label} title={label}>
          {isPdf ? <DocIcon /> : <PlayIcon />}
        </button>
      )}
      {link.duration_seconds ? <span className="thumb-duration">{formatTime(link.duration_seconds)}</span> : null}
    </div>
  );
}

export default function LinkList(props: Props) {
  const { links, openId, onUpdate, onDelete, onReanalyze, isAdmin, projects, onSetProjects, onRemoveFromProject } = props;
  const { t, lang } = useI18n();
  const formatDate = (iso: string) => new Date(iso).toLocaleString(lang);
  const [editingId, setEditingId] = useState<number | null>(null);
  // Link whose projects are being chosen, and the current choice.
  const [pickingId, setPickingId] = useState<number | null>(null);
  const [picked, setPicked] = useState<number[]>([]);
  const [savingProjects, setSavingProjects] = useState(false);
  const projectName = (id: number) => projects.find((p) => p.id === id)?.name;
  const openPdf = (link: Link, download: boolean) =>
    documentsApi.open(link, download).catch((err) => (props.onError ? props.onError(err) : alert(String(err))));

  const saveProjects = async (id: number) => {
    if (!onSetProjects) return;
    setSavingProjects(true);
    const ok = await onSetProjects(id, picked);
    setSavingProjects(false);
    if (ok) setPickingId(null);
  };
  const [analyzingIds, setAnalyzingIds] = useState<Set<number>>(new Set());
  const [viewingId, setViewingId] = useState<number | null>(null);
  const display = useDisplaySettings();
  const [view, setView] = useLibraryView(display.defaultView);
  const canPlay = (link: Link) => !!link.video_id || link.source_type === "pdf";
  const playLabel = (link: Link) =>
    link.source_type === "pdf"
      ? t("pdfViewerOpen", { title: link.title || link.document?.filename || "PDF" })
      : t("playerPlay", { title: link.title || link.url });
  const toggleViewer = (id: number) => setViewingId((current) => (current === id ? null : id));

  const reanalyze = async (id: number) => {
    setAnalyzingIds((ids) => new Set(ids).add(id));
    await onReanalyze(id);
    setAnalyzingIds((ids) => {
      const next = new Set(ids);
      next.delete(id);
      return next;
    });
  };

  if (links.length === 0) {
    return <p className="muted">{props.emptyText ?? t("noLinks")}</p>;
  }

  const views: [LibraryView, string][] = [
    ["list", t("viewList")],
    ["thumbnails", t("viewThumbnails")],
    ["gallery", t("viewGallery")],
  ];
  const style = {
    "--thumb-w": `${display.listThumbWidth}px`,
    "--card-min": `${display.galleryMinWidth}px`,
  } as CSSProperties;

  return (
    <>
    <div className="view-switch" role="group" aria-label={t("viewLabel")}>
      {views.map(([value, label]) => (
        <button
          key={value}
          className={view === value ? "chip on" : "chip"}
          aria-pressed={view === value}
          onClick={() => setView(value)}
        >
          {label}
        </button>
      ))}
    </div>
    <ul className={`link-list view-${view}`} style={style}>
      {links.map((link) => (
        <li
          key={link.id}
          id={`link-${link.id}`}
          className={[
            "link-item",
            link.id === openId ? "highlight" : "",
            viewingId === link.id ? "viewing" : "",
          ].join(" ").trim()}
        >
          {editingId === link.id && onUpdate ? (
            <LinkForm
              initial={{ url: link.url, title: link.title }}
              titleOnly={link.source_type === "pdf"}
              submitLabel={t("save")}
              onCancel={() => setEditingId(null)}
              onSubmit={async (input) => {
                const ok = await onUpdate(link.id, input);
                if (ok) setEditingId(null);
                return ok;
              }}
            />
          ) : (
            <>
              <div className="link-main">
                {view !== "list" && (
                  <Thumbnail
                    link={link}
                    label={playLabel(link)}
                    onPlay={canPlay(link) ? () => toggleViewer(link.id) : undefined}
                  />
                )}
                <div className="link-info">
                  {link.document ? (
                    <>
                      <button className="link-button link-title" onClick={() => void openPdf(link, false)}>
                        <span className="badge badge-pdf">PDF</span> {link.title || link.document.filename}
                      </button>
                      <div className="link-url">
                        {link.document.filename} · {t("pdfPages", { count: link.document.page_count })} ·{" "}
                        {formatSize(link.document.size_bytes)}
                        {link.document.source_url && (
                          <>
                            {" · "}
                            <a href={link.document.source_url} target="_blank" rel="noopener noreferrer">
                              {t("pdfSource")}
                            </a>
                          </>
                        )}
                      </div>
                    </>
                  ) : (
                    <>
                      <a href={link.url} target="_blank" rel="noopener noreferrer" className="link-title">
                        {link.title || link.url}
                      </a>
                      {link.title && <div className="link-url">{link.url}</div>}
                    </>
                  )}
                  <div className="link-date">{t("added", { date: formatDate(link.created_at) })}</div>
                  {onSetProjects && link.project_ids.length > 0 && pickingId !== link.id && (
                    <ul className="chips" aria-label={t("linkProjects")}>
                      {link.project_ids.map((id) => (
                        <li key={id} className="chip static">{projectName(id) ?? "…"}</li>
                      ))}
                    </ul>
                  )}
                </div>
                <div className="link-actions">
                  {view === "list" && canPlay(link) && (
                    <button
                      className="secondary play-button"
                      onClick={() => toggleViewer(link.id)}
                      aria-label={playLabel(link)}
                      aria-expanded={viewingId === link.id}
                      title={playLabel(link)}
                    >
                      {link.source_type === "pdf" ? <DocIcon /> : <PlayIcon />}
                    </button>
                  )}
                  {props.onToggleQueue && canPlay(link) && (
                    <button
                      className={props.queueIds?.includes(link.id) ? "secondary queue-on" : "secondary"}
                      aria-pressed={props.queueIds?.includes(link.id) ?? false}
                      onClick={() => props.onToggleQueue?.(link.id, props.queueIds?.includes(link.id) ?? false)}
                    >
                      {props.queueIds?.includes(link.id) ? `✓ ${t("queueAdded")}` : t("queueAdd")}
                    </button>
                  )}
                  {link.document && (
                    <button className="secondary" onClick={() => void openPdf(link, true)}>
                      {t("podcastDownload")}
                    </button>
                  )}
                  {onSetProjects && projects.length > 0 && (
                    <button
                      className="secondary"
                      aria-expanded={pickingId === link.id}
                      onClick={() => {
                        setPickingId(pickingId === link.id ? null : link.id);
                        setPicked(link.project_ids);
                      }}
                    >
                      {t("linkProjects")}
                    </button>
                  )}
                  {onUpdate && (
                    <button className="secondary" onClick={() => setEditingId(link.id)}>
                      {t("edit")}
                    </button>
                  )}
                  {onDelete && (
                    <button
                      className="danger"
                      onClick={() => {
                        if (confirm(t("confirmDelete", { url: link.document ? link.title || link.document.filename : link.url }))) void onDelete(link.id);
                      }}
                    >
                      {t("delete")}
                    </button>
                  )}
                  {onRemoveFromProject && (
                    <button className="secondary" onClick={() => void onRemoveFromProject(link.id)}>
                      {t("removeFromProject")}
                    </button>
                  )}
                </div>
              </div>
              {viewingId === link.id && (
                <MediaViewer
                  link={link}
                  isAdmin={isAdmin}
                  onClose={() => setViewingId(null)}
                  onError={(err) => (props.onError ? props.onError(err) : alert(String(err)))}
                />
              )}
              {pickingId === link.id && (
                <div className="project-edit">
                  <ProjectPicker projects={projects} selected={picked} onChange={setPicked} label={t("chooseProjects")} />
                  <div className="row">
                    <button className="small" disabled={savingProjects} onClick={() => void saveProjects(link.id)}>
                      {savingProjects ? t("saving") : t("save")}
                    </button>
                    <button className="secondary small" onClick={() => setPickingId(null)}>
                      {t("cancel")}
                    </button>
                  </div>
                </div>
              )}
              <LinkAnalysis
                link={link}
                analyzing={analyzingIds.has(link.id)}
                isAdmin={isAdmin}
                defaultOpen={openId === link.id}
                onReanalyze={() => void reanalyze(link.id)}
              />
            </>
          )}
        </li>
      ))}
    </ul>
    </>
  );
}
