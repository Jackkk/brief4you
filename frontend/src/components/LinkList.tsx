import { useState } from "react";
import type { Link, LinkInput, Project } from "../types";
import LinkAnalysis from "./LinkAnalysis";
import LinkForm from "./LinkForm";
import ProjectPicker from "./ProjectPicker";
import { useI18n } from "../i18n";
import { documentsApi } from "../api";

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
}

const formatSize = (bytes: number) =>
  bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toFixed(1)} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`;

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

  return (
    <ul className="link-list">
      {links.map((link) => (
        <li key={link.id} id={`link-${link.id}`} className={link.id === openId ? "link-item highlight" : "link-item"}>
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
  );
}
