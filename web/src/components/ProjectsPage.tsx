import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import Markdown from "react-markdown";
import { projectsApi, rssFeedsApi } from "../api";
import { useI18n } from "../i18n";
import { DEFAULT_BRIEF_LANGUAGES, languageMeta } from "../languages";
import PdfImport from "./PdfImport";
import type { Link, LinkInput, Project, RssFeed } from "../types";
import LinkList from "./LinkList";
import { ArtisanProgress, SparkBurst, useProjectSummarySteps } from "./MicroDelight";
import { RssFeedSection } from "./RssComponents";

interface Props {
  projects: Project[];
  library: Link[];
  isAdmin: boolean;
  queueIds?: number[];
  onToggleQueue?: (id: number, inQueue: boolean) => void;
  onSetProjects?: (id: number, projectIds: number[]) => Promise<boolean>;
  onUpdate?: (id: number, input: LinkInput) => Promise<boolean>;
  onDelete?: (id: number) => Promise<boolean>;
  onProjectCreated?: (project: Project) => void;
  onProjectUpdated?: (project: Project) => void;
  /** Reload the projects and the library (counts, chips, summaries' "outdated" state). */
  onChanged: () => Promise<unknown>;
  onReanalyze: (id: number) => Promise<boolean>;
  onError: (err: unknown) => void;
  preferredLanguages?: string[];
}

/** List of the user's projects, or one project (its summary and its videos). */
export default function ProjectsPage({
  projects, library, isAdmin, queueIds, onToggleQueue, onSetProjects, onUpdate, onDelete, onProjectCreated, onProjectUpdated,
  onChanged, onReanalyze, onError, preferredLanguages,
}: Props) {
  const { t } = useI18n();
  const [openId, setOpenId] = useState<number | null>(null);
  const [name, setName] = useState("");
  const [creating, setCreating] = useState(false);

  const open = projects.find((p) => p.id === openId);
  if (open) {
    return (
      <ProjectDetail
        project={open}
        projects={projects}
        library={library}
        isAdmin={isAdmin}
        queueIds={queueIds}
        onToggleQueue={onToggleQueue}
        onSetProjects={onSetProjects}
        onUpdate={onUpdate}
        onDelete={onDelete}
        onProjectCreated={onProjectCreated}
        onProjectUpdated={onProjectUpdated}
        onBack={() => setOpenId(null)}
        onChanged={onChanged}
        onReanalyze={onReanalyze}
        onError={onError}
        preferredLanguages={preferredLanguages}
      />
    );
  }

  const create = async (e: FormEvent) => {
    e.preventDefault();
    setCreating(true);
    try {
      const project = await projectsApi.create(name.trim());
      setName("");
      await onChanged();
      setOpenId(project.id);
    } catch (err) {
      onError(err);
    } finally {
      setCreating(false);
    }
  };

  return (
    <>
      <form className="card" onSubmit={create}>
        <p className="muted intro">{t("projectsIntro")}</p>
        <div className="row">
          <input
            type="text"
            placeholder={t("newProjectPlaceholder")}
            value={name}
            onChange={(e) => setName(e.target.value)}
            maxLength={100}
            required
            aria-label={t("newProjectPlaceholder")}
          />
          <button type="submit" disabled={creating || !name.trim()}>
            {creating ? t("saving") : t("createProject")}
          </button>
        </div>
      </form>
      {projects.length === 0 ? (
        <p className="muted">{t("noProjects")}</p>
      ) : (
        <ul className="link-list">
          {projects.map((project) => (
            <li key={project.id} className="link-item">
              <div className="link-main">
                <div className="link-info">
                  <button className="link-button link-title" onClick={() => setOpenId(project.id)}>
                    {project.name}
                  </button>
                  <div className="link-date">
                    {t("projectCounts", { count: project.link_count, analysed: project.analysed_link_count })}
                  </div>
                </div>
                <SummaryBadge project={project} />
              </div>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

function SummaryBadge({ project }: { project: Project }) {
  const { t } = useI18n();
  if (project.summary_status === "error") return <span className="badge badge-error">{t("summaryFailed")}</span>;
  if (!project.summary) return null;
  if (project.summary_outdated) return <span className="badge badge-warn">{t("summaryOutdated")}</span>;
  return <span className="badge badge-done">{t("summaryTitle")}</span>;
}

interface DetailProps {
  project: Project;
  projects: Project[];
  library: Link[];
  isAdmin: boolean;
  queueIds?: number[];
  onToggleQueue?: (id: number, inQueue: boolean) => void;
  onSetProjects?: (id: number, projectIds: number[]) => Promise<boolean>;
  onUpdate?: (id: number, input: LinkInput) => Promise<boolean>;
  onDelete?: (id: number) => Promise<boolean>;
  onProjectCreated?: (project: Project) => void;
  onProjectUpdated?: (project: Project) => void;
  onBack: () => void;
  onChanged: () => Promise<unknown>;
  onReanalyze: (id: number) => Promise<boolean>;
  onError: (err: unknown) => void;
  preferredLanguages?: string[];
}

function ProjectDetail({
  project, projects, library, isAdmin, queueIds, onToggleQueue, onSetProjects, onUpdate, onDelete, onProjectCreated, onProjectUpdated,
  onBack, onChanged, onReanalyze, onError, preferredLanguages,
}: DetailProps) {
  const { t, lang } = useI18n();
  const [items, setItems] = useState<Link[] | null>(null);
  const [projectFeeds, setProjectFeeds] = useState<RssFeed[]>([]);
  const [renaming, setRenaming] = useState(false);
  const [newName, setNewName] = useState(project.name);
  const [switchingLang, setSwitchingLang] = useState(false);
  const [summarizing, setSummarizing] = useState(false);
  const [summaryBurst, setSummaryBurst] = useState(false);
  const prevSummarizing = useRef(false);
  const summarySteps = useProjectSummarySteps();
  const [toAdd, setToAdd] = useState<number[]>([]);
  const [summarisingPdf, setSummarisingPdf] = useState(false);

  useEffect(() => {
    if (prevSummarizing.current && !summarizing && project.summary_status === "done") {
      setSummaryBurst(true);
    }
    prevSummarizing.current = summarizing;
  }, [summarizing, project.summary_status]);

  const loadItems = useCallback(async () => {
    try {
      const [lnks, fds] = await Promise.all([
        projectsApi.links(project.id),
        rssFeedsApi.list(project.id).catch(() => []),
      ]);
      setItems(lnks);
      setProjectFeeds(fds);
    } catch (err) {
      onError(err);
    }
  }, [project.id, onError]);

  useEffect(() => {
    void loadItems();
  }, [loadItems]);

  // Every change reloads this project's videos and the projects (counts and "outdated" are computed by the server).
  const act = async (action: () => Promise<unknown>) => {
    try {
      await action();
      await Promise.all([loadItems(), onChanged()]);
      return true;
    } catch (err) {
      onError(err);
      return false;
    }
  };

  const rename = async (e: FormEvent) => {
    e.preventDefault();
    const trimmed = newName.trim();
    if (!trimmed) return;
    setRenaming(false);
    const previous = project;
    onProjectUpdated?.({ ...project, name: trimmed });
    try {
      const updated = await projectsApi.rename(project.id, trimmed);
      onProjectUpdated?.(updated);
      if (!onProjectUpdated) await onChanged();
    } catch (err) {
      onProjectUpdated?.(previous);
      onError(err);
    }
  };

  const switchLanguage = async (code: string) => {
    if (switchingLang || code === (project.language || "en")) return;
    const previous = project;
    setSwitchingLang(true);
    onProjectUpdated?.({ ...project, language: code });
    try {
      const updated = await projectsApi.rename(project.id, project.name, code);
      onProjectUpdated?.(updated);
      const lnks = await projectsApi.links(project.id);
      setItems(lnks);
      if (!onProjectUpdated) await onChanged();
    } catch (err) {
      onProjectUpdated?.(previous);
      onError(err);
    } finally {
      setSwitchingLang(false);
    }
  };

  const remove = async () => {
    if (!confirm(t("confirmDeleteProject", { name: project.name }))) return;
    try {
      await projectsApi.remove(project.id);
      onBack();
      await onChanged();
    } catch (err) {
      onError(err);
    }
  };

  const summarize = async () => {
    setSummarizing(true);
    await act(() => projectsApi.summarize(project.id));
    setSummarizing(false);
  };

  // The PDF is saved into this project first, then summarised (a separate call).
  const pdfImported = async (link: Link) => {
    await Promise.all([loadItems(), onChanged()]);
    if (link.analysis_status === "done") return;
    setSummarisingPdf(true);
    await onReanalyze(link.id);
    await Promise.all([loadItems(), onChanged()]);
    setSummarisingPdf(false);
  };

  const inProject = new Set(items?.map((l) => l.id));
  const addable = library.filter((l) => !inProject.has(l.id));
  const skipped = project.link_count - project.analysed_link_count;
  const { summary } = project;
  const canSummarize = project.analysed_link_count > 0;

  return (
    <>
      <div className="project-head">
        <button className="secondary small" onClick={onBack}>
          {t("allProjects")}
        </button>
        <h2 className="project-name">{project.name}</h2>
        <div className="link-actions">
          <div className="lang-switch" role="group" aria-label="Project language">
            {Array.from(new Set([...DEFAULT_BRIEF_LANGUAGES, project.language || "en"])).map((code) => {
              const meta = languageMeta(code);
              const active = code === (project.language || "en");
              return (
                <button
                  key={code}
                  type="button"
                  className={active ? "tab active small" : "tab small"}
                  aria-pressed={active}
                  disabled={switchingLang && !active}
                  title={meta.label}
                  onClick={() => {
                    if (!active) void switchLanguage(code);
                  }}
                >
                  {meta.flag} {meta.shortLabel}
                </button>
              );
            })}
          </div>
          <button
            className="secondary"
            onClick={() => {
              setNewName(project.name);
              setRenaming(true);
            }}
          >
            {t("rename")}
          </button>
          <button className="danger" onClick={() => void remove()}>
            {t("delete")}
          </button>
        </div>
      </div>

      {renaming && (
        <div
          className="ui-modal-backdrop"
          onClick={(e) => {
            if (e.target === e.currentTarget) setRenaming(false);
          }}
        >
          <div className="ui-modal" role="dialog" aria-modal="true" aria-labelledby="rename-project-title" style={{ width: "min(420px, 100%)", padding: "22px 24px" }}>
            <button type="button" className="ui-modal-close" aria-label={t("cancel")} onClick={() => setRenaming(false)}>
              ✕
            </button>
            <h2 id="rename-project-title" className="ui-modal-title">
              {t("rename")}
            </h2>
            <form className="edit-popup-form" onSubmit={rename}>
              <input
                type="text"
                value={newName}
                onChange={(e) => setNewName(e.target.value)}
                maxLength={100}
                required
                autoFocus
                aria-label={t("rename")}
              />
              <div className="ui-modal-actions">
                <button type="button" className="secondary" onClick={() => setRenaming(false)}>
                  {t("cancel")}
                </button>
                <button type="submit" disabled={!newName.trim()}>{t("save")}</button>
              </div>
            </form>
          </div>
        </div>
      )}

      <section className={summaryBurst ? "card project-summary brief-ready-shimmer" : "card project-summary"} aria-busy={summarizing}>
        <div className="analysis-row">
          <span className="spark-anchor">
            <h3 className="summary-heading">{t("summaryTitle")}</h3>
            <SparkBurst active={summaryBurst} tier="celebration" onDone={() => setSummaryBurst(false)} />
          </span>
          {summary && project.summary_outdated && <span className="badge badge-warn">{t("summaryOutdated")}</span>}
          {summary && (
            <span className="muted small-text">
              {t("lastRefresh", { date: new Date(summary.generated_at).toLocaleString(lang) })}
            </span>
          )}
          <button
            className={summary && !project.summary_outdated ? "secondary small push-right" : "small push-right"}
            onClick={() => void summarize()}
            disabled={summarizing || !canSummarize}
          >
            {summarizing ? t("analysing") : summary ? t("updateSummary") : t("generateSummary")}
          </button>
        </div>
        {summarizing && (
          <div className="analysis-loading">
            <ArtisanProgress steps={summarySteps} size={46} />
          </div>
        )}
        {project.summary_status === "error" && (
          <p className="analysis-row">
            <span className="badge badge-error">{t("summaryFailed")}</span>
            <span className="error analysis-error">{project.summary_error}</span>
          </p>
        )}
        {summary && project.summary_outdated && <p className="muted small-text">{t("summaryOutdatedHelp")}</p>}
        {summary ? (
          <>
            <div className="markdown summary-content">
              <Markdown>{summary.content}</Markdown>
            </div>
            <p className="muted small-text">
              {t("summaryBasedOn", { count: summary.link_count })} · {summary.model}
              {summary.input_truncated && <> · {t("summaryTruncated")}</>}
            </p>
          </>
        ) : (
          !summarizing && <p className="muted">{canSummarize ? t("summaryNone") : t("summaryNeedsAnalyses")}</p>
        )}
        {canSummarize && skipped > 0 && <p className="muted small-text">{t("summarySkipped", { count: skipped })}</p>}
      </section>

      <div className="card" style={{ marginBottom: 16 }}>
        <RssFeedSection
          feeds={projectFeeds}
          projects={projects}
          projectId={project.id}
          showQuickAdd
          onChanged={async () => {
            await Promise.all([loadItems(), onChanged()]);
          }}
          onError={onError}
        />
      </div>

      {items === null ? (
        <p className="muted">{t("loading")}</p>
      ) : (
        <LinkList
          links={items}
          openId={null}
          isAdmin={isAdmin}
          projects={projects}
          preferredLanguages={preferredLanguages}
          targetLanguage={project.language}
          emptyText={t("projectEmpty")}
          queueIds={queueIds}
          onToggleQueue={onToggleQueue}
          onSetProjects={onSetProjects ? async (id, ids) => {
            const ok = await onSetProjects(id, ids);
            await Promise.all([loadItems(), onChanged()]);
            return ok;
          } : undefined}
          onUpdate={onUpdate ? async (id, input) => {
            const ok = await onUpdate(id, input);
            await Promise.all([loadItems(), onChanged()]);
            return ok;
          } : undefined}
          onDelete={onDelete ? async (id) => {
            const ok = await onDelete(id);
            await Promise.all([loadItems(), onChanged()]);
            return ok;
          } : undefined}
          onProjectCreated={onProjectCreated}
          onChanged={async () => {
            await Promise.all([loadItems(), onChanged()]);
          }}
          onReanalyze={async (id) => {
            const ok = await onReanalyze(id);
            await Promise.all([loadItems(), onChanged()]);
            return ok;
          }}
          onRemoveFromProject={(id) => act(() => projectsApi.removeLink(project.id, id))}
          onError={onError}
        />
      )}
      {summarisingPdf && (
        <p className="muted analysis-loading">
          <span className="spinner" aria-hidden /> {t("pdfAnalysingNew")}
        </p>
      )}

      <PdfImport
        projectId={project.id}
        existingIds={library.map((l) => l.id)}
        onImported={pdfImported}
        onError={onError}
      />

      <details className="card add-from-library">
        <summary>{t("addFromLibrary")}</summary>
        {addable.length === 0 ? (
          <p className="muted">{t("libraryAllInProject")}</p>
        ) : (
          <>
            <ul className="pick-list">
              {addable.map((link) => (
                <li key={link.id}>
                  <label>
                    <input
                      type="checkbox"
                      checked={toAdd.includes(link.id)}
                      onChange={(e) =>
                        setToAdd(e.target.checked ? [...toAdd, link.id] : toAdd.filter((id) => id !== link.id))
                      }
                    />
                    <span>
                      {link.source_type === "pdf" && <span className="badge badge-pdf">PDF</span>}{" "}
                      {link.title || link.document?.filename || link.url}
                    </span>
                    {link.analysis_status !== "done" && <span className="badge">{t("notAnalysed")}</span>}
                  </label>
                </li>
              ))}
            </ul>
            <button
              disabled={toAdd.length === 0}
              onClick={async () => {
                if (await act(() => projectsApi.addLinks(project.id, toAdd))) setToAdd([]);
              }}
            >
              {t("addSelected")}
            </button>
          </>
        )}
      </details>
    </>
  );
}
