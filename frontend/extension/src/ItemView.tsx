import { type FormEvent, useCallback, useEffect, useRef, useState } from "react";
import { documentsApi, linksApi, podcastQueueApi, podcastsApi, projectsApi } from "../../src/api";
import { useI18n } from "../../src/i18n";
import type { ExtensionSettings, Link, Me, Podcast, PodcastOptions, PodcastQueue, Project } from "../../src/types";
import ChapterPanel from "../../src/components/ChapterPanel";
import ChatPanel from "../../src/components/ChatPanel";
import LinkAnalysis from "../../src/components/LinkAnalysis";
import ProjectPicker from "../../src/components/ProjectPicker";
import { PodcastBuilder } from "../../src/components/PodcastPage";
import { analyse as analyseItem, type ExtMessage, type TimeReply, errorText, needsLogin, webAppUrl } from "./session";

const MAX_DOWNLOAD_BYTES = 200 * 1024 * 1024;

interface Props {
  url?: string; // the page to save automatically (YouTube video or PDF)…
  initial?: Link; // …or an item already saved (a PDF imported from the computer)
  tabId: number;
  me: Me;
  projects: Project[];
  onProjectsChange: (projects: Project[]) => void;
  queue: PodcastQueue | null;
  onQueueChange: (queue: PodcastQueue) => void;
  settings: ExtensionSettings | null;
  onSaved: () => void;
}

type Phase = "looking" | "saving" | "check" | "ready" | "login" | "failed";

/**
 * One video or PDF in the side panel: saved automatically, then the action buttons (projects, podcast list,
 * podcast), the chapters (videos) and the analysis, with the same components as the web app.
 */
export default function ItemView({ url, initial, tabId, me, projects, onProjectsChange, queue, onQueueChange, settings, onSaved }: Props) {
  const { t, lang } = useI18n();
  const [link, setLink] = useState<Link | null>(initial ?? null);
  const [phase, setPhase] = useState<Phase>(initial ? "ready" : "looking");
  const [failure, setFailure] = useState<string | null>(null);
  const [analyzing, setAnalyzing] = useState(false);
  const alive = useRef(true);

  const celebrate = useCallback(() => {
    setPhase("check");
    window.setTimeout(() => {
      if (!alive.current) return;
      setPhase("ready");
    }, 3000);
  }, []);

  const analyse = useCallback(
    async (item: Link) => {
      setAnalyzing(true);
      try {
        const done = await analyseItem(item.id);
        if (alive.current) setLink(done);
      } catch (err) {
        if (alive.current) setFailure(errorText(err));
      } finally {
        if (alive.current) setAnalyzing(false);
        onSaved();
      }
    },
    [onSaved],
  );

  const saved = useCallback(
    (item: Link) => {
      setLink(item);
      celebrate();
      onSaved();
      if (me.auto_analyze_on_capture !== false && item.source_type === "pdf" && item.analysis_status === "none") {
        void analyse(item);
      }
    },
    [celebrate, onSaved, analyse, me.auto_analyze_on_capture],
  );

  // Opening the panel on a video or a PDF saves it (unless it is already in the library).
  useEffect(() => {
    alive.current = true;
    if (initial) {
      celebrate();
      if (initial.source_type === "pdf" && initial.analysis_status === "none") void analyse(initial);
    }
    if (!url || initial) {
      return () => {
        alive.current = false;
      };
    }
    (async () => {
      try {
        const found = await linksApi.lookup(url);
        if (!alive.current) return;
        if (found) {
          setLink(found);
          setPhase("ready");
          return;
        }
        setPhase("saving");
        const item = new URL(url).pathname.toLowerCase().endsWith(".pdf")
          ? await documentsApi.fromUrl(url, [])
          : await linksApi.create({ url, project_ids: [] }); // the server analyses a video while saving it
        if (alive.current) saved(item);
      } catch (err) {
        if (!alive.current) return;
        if (needsLogin(err)) return setPhase("login");
        setFailure(errorText(err));
        setPhase("failed");
      }
    })();
    return () => {
      alive.current = false;
    };
    // Runs once per page (the parent gives each page its own ItemView).
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // A PDF behind a login: downloaded here with the browser's session, only after the user's OK, every time.
  const importWithSession = async () => {
    if (!url) return;
    const site = new URL(url).origin;
    setFailure(null);
    try {
      const granted = await chrome.permissions.request({ origins: [`${site}/*`] });
      if (!granted) throw new Error(t("extAccessRefused", { site: new URL(url).host }));
      setPhase("saving");
      const response = await fetch(url, { credentials: "include" });
      if (!response.ok) throw new Error(t("extDownloadFailed", { status: response.status }));
      if (Number(response.headers.get("content-length") ?? 0) > MAX_DOWNLOAD_BYTES) throw new Error(t("extTooBig"));
      const blob = await response.blob();
      const head = new TextDecoder().decode(await blob.slice(0, 1024).arrayBuffer());
      if (!head.includes("%PDF-")) throw new Error(t("extNotPdf", { type: response.headers.get("content-type") ?? "?" }));
      const name = decodeURIComponent(new URL(url).pathname.split("/").pop() || "document.pdf");
      const file = new File([blob], name.toLowerCase().endsWith(".pdf") ? name : `${name}.pdf`, { type: "application/pdf" });
      const item = await documentsApi.upload(file, [], url);
      if (alive.current) saved(item);
    } catch (err) {
      if (!alive.current) return;
      setFailure(errorText(err));
      setPhase("login");
    }
  };

  if (phase === "looking") {
    return (
      <p className="muted analysis-loading">
        <span className="spinner" aria-hidden /> {t("extLoadingPage")}
      </p>
    );
  }
  if (phase === "saving") {
    return (
      <div className="ext-status" role="status">
        <span className="spinner" aria-hidden /> {t("extSaving")}
        <p className="muted small-text">{url && !url.toLowerCase().includes(".pdf") ? t("analysingNew") : ""}</p>
      </div>
    );
  }
  if (phase === "login") {
    const host = url ? new URL(url).host : "";
    return (
      <section className="card ext-login-pdf">
        <h2>{t("extLoginPdfTitle")}</h2>
        <p>{t("extLoginPdfText", { site: host })}</p>
        {failure && <p className="error" role="alert">{failure}</p>}
        <button onClick={() => void importWithSession()}>{t("extLoginPdfConfirm")}</button>
      </section>
    );
  }
  if (phase === "failed" || !link) {
    return <p className="error" role="alert">{failure ?? t("loading")}</p>;
  }

  const openLabel = settings?.open_link_label[lang] ?? t("extOpenLabel");
  const fmtDur = (s: number) => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, "0")}`;
  return (
    <>
      <div className="ext-status-bar" role="status">
        <span className="ext-saved-pill">
          <span aria-hidden="true">✓</span> {phase === "check" ? t("extSaved") : (lang === "fr" ? "Enregistré" : "Saved")}
        </span>
        <a className="ext-open-web" href={webAppUrl(`link=${link.id}`)} target="_blank" rel="noreferrer">
          {openLabel} ↗
        </a>
      </div>

      <h2 className="ext-item-title">
        <a href={webAppUrl(`link=${link.id}`)} target="_blank" rel="noreferrer">
          {link.title || link.document?.filename || link.url}
        </a>
      </h2>

      <div className="ext-meta-row">
        {link.duration_seconds ? (
          <span className="ext-time-chip">{fmtDur(link.duration_seconds)}</span>
        ) : null}
        <span className="ext-source-tag">
          {link.source_type === "pdf" ? "PDF" : link.video_id ? "YOUTUBE" : "ARTICLE"}
        </span>
      </div>

      <Actions
        link={link}
        onLink={setLink}
        me={me}
        projects={projects}
        onProjectsChange={onProjectsChange}
        queue={queue}
        onQueueChange={onQueueChange}
        settings={settings}
        onError={(err) => setFailure(errorText(err))}
      />
      {failure && <p className="error small-text" role="alert">{failure}</p>}

      {link.video_id && <Chapters link={link} tabId={tabId} isAdmin={me.is_admin} />}

      <LinkAnalysis
        link={link}
        analyzing={analyzing}
        defaultOpen
        isAdmin={me.is_admin}
        onReanalyze={() => void analyse(link)}
      />

      <ChatPanel link={link} compact />
    </>
  );
}

/** The chapters follow the video playing in the tab; a click jumps the video there. */
function Chapters({ link, tabId, isAdmin }: { link: Link; tabId: number; isAdmin: boolean }) {
  const [now, setNow] = useState(0);
  useEffect(() => {
    const ask: ExtMessage = { type: "brief4you:time" };
    const timer = window.setInterval(() => {
      chrome.tabs
        .sendMessage(tabId, ask)
        .then((reply: TimeReply) => reply?.videoId === link.video_id && setNow(reply.seconds))
        .catch(() => undefined); // the YouTube page is still loading
    }, 1000);
    return () => window.clearInterval(timer);
  }, [tabId, link.video_id]);
  const seek = (seconds: number) => {
    const message: ExtMessage = { type: "brief4you:seek", seconds };
    void chrome.tabs.sendMessage(tabId, message).catch(() => undefined);
    setNow(seconds);
  };
  return <ChapterPanel link={link} isAdmin={isAdmin} now={now} onSeek={seek} collapsible />;
}

interface ActionProps {
  link: Link;
  onLink: (link: Link) => void;
  me: Me;
  projects: Project[];
  onProjectsChange: (projects: Project[]) => void;
  queue: PodcastQueue | null;
  onQueueChange: (queue: PodcastQueue) => void;
  settings: ExtensionSettings | null;
  onError: (err: unknown) => void;
}

/** Projects, "Add to podcast list" and "Create podcast" (its options open below the button). */
function Actions({ link, onLink, me, projects, onProjectsChange, queue, onQueueChange, settings, onError }: ActionProps) {
  const { t, lang } = useI18n();
  const [naming, setNaming] = useState(false);
  const [name, setName] = useState("");
  const [podcastOpen, setPodcastOpen] = useState(false);
  const [options, setOptions] = useState<PodcastOptions | null>(null);
  const [withThis, setWithThis] = useState(true);
  const [started, setStarted] = useState<Podcast | null>(null);
  const inQueue = !!queue?.link_ids.includes(link.id);

  const setProjects = (ids: number[]) =>
    linksApi
      .setProjects(link.id, ids)
      .then((updated) => onLink(updated.analysis ? updated : { ...link, project_ids: updated.project_ids }))
      .catch(onError);

  const createProject = async (e: FormEvent) => {
    e.preventDefault();
    if (!name.trim()) return;
    try {
      const project = await projectsApi.create(name.trim());
      onProjectsChange([...projects, project]);
      await setProjects([...link.project_ids, project.id]);
      setName("");
      setNaming(false);
    } catch (err) {
      onError(err);
    }
  };

  const toggleQueue = () =>
    (inQueue ? podcastQueueApi.remove(link.id) : podcastQueueApi.add([link.id])).then(onQueueChange).catch(onError);

  const openPodcast = () => {
    setPodcastOpen((open) => !open);
    setStarted(null);
    if (!options) podcastsApi.options().then(setOptions).catch(onError);
  };

  // This item first (unless removed), then the podcast list, which can mix projects.
  const listed = queue?.items.map((i) => i.link) ?? [];
  const items = withThis && !inQueue ? [link, ...listed] : listed;
  const selection: PodcastQueue = {
    link_ids: items.map((l) => l.id),
    items: items.map((l) => ({ link_id: l.id, added_at: "", link: l })),
    max_items: queue?.max_items ?? 20,
  };

  return (
    <section className="ext-actions" aria-label={t("extProjects")}>
      <div className="ext-buttons">
        <button
          type="button"
          className={inQueue ? "secondary queue-on" : "secondary"}
          aria-pressed={inQueue}
          data-tip={
            inQueue
              ? lang === "fr" ? "Dans votre prochain podcast — cliquer pour retirer" : "In your next podcast — click to remove"
              : lang === "fr" ? "Ajouter à votre prochain podcast" : "Add to your next podcast episode"
          }
          onClick={() => void toggleQueue()}
        >
          {inQueue ? `✓ ${t("queueAdded")}` : t("queueAdd")}
        </button>
        <button
          type="button"
          className="secondary"
          aria-expanded={podcastOpen}
          data-tip={lang === "fr" ? "Ouvrir les options pour créer un épisode" : "Open options to create an episode"}
          onClick={openPodcast}
        >
          {podcastOpen ? t("extHidePodcast") : t("extCreatePodcast")}
        </button>
      </div>

      <details className="ext-projects-disclosure">
        <summary>
          {link.project_ids.length > 0
            ? lang === "fr"
              ? `Projets (${link.project_ids.length}) ▾`
              : `Projects (${link.project_ids.length}) ▾`
            : lang === "fr"
              ? "+ Projet ▾"
              : "+ Project ▾"}
        </summary>
        <div className="ext-projects-panel">
          <ProjectPicker projects={projects} selected={link.project_ids} onChange={(ids) => void setProjects(ids)} label={t("extProjects")} />
          {naming ? (
            <form className="ext-new-project" onSubmit={(e) => void createProject(e)}>
              <input
                autoFocus
                value={name}
                maxLength={100}
                placeholder={t("newProjectPlaceholder")}
                aria-label={t("newProjectPlaceholder")}
                onChange={(e) => setName(e.target.value)}
              />
              <button type="submit" className="small">{t("save")}</button>
              <button type="button" className="secondary small" onClick={() => setNaming(false)}>{t("cancel")}</button>
            </form>
          ) : (
            <button type="button" className="chip" onClick={() => setNaming(true)}>{t("extNewProject")}</button>
          )}
        </div>
      </details>

      {podcastOpen && (
        <div className="ext-podcast">
          <PodcastBuilder
            compact
            queue={selection}
            onRemoveFromQueue={(id) => {
              if (id === link.id && !inQueue) setWithThis(false);
              else podcastQueueApi.remove(id).then(onQueueChange).catch(onError);
            }}
            options={options}
            defaultLanguage={me.language}
            onCreated={(podcast) => {
              setStarted(podcast);
              setPodcastOpen(false);
              podcastQueueApi.get().then(onQueueChange).catch(() => undefined); // its items left the list
            }}
            onError={onError}
          />
        </div>
      )}

      {started && (
        <p className="ext-toast ext-toast-podcast" role="status">
          <strong>{t("extPodcastStarting")}</strong> {settings?.podcast_started_text[lang]}{" "}
          <a href={webAppUrl("page=podcasts")} target="_blank" rel="noreferrer">
            {settings?.open_link_label[lang] ?? t("extOpenLabel")}
          </a>
        </p>
      )}
    </section>
  );
}

/** "Import a PDF from my computer" (any page, and the only way for a PDF opened from the computer). */
export function PdfImport({ onImported }: { onImported: (link: Link) => void }) {
  const { t } = useI18n();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const pick = async (file: File | undefined) => {
    if (!file) return;
    setBusy(true);
    setError(null);
    try {
      onImported(await documentsApi.upload(file, [])); // ItemView then analyses it, with its loading state
    } catch (err) {
      setError(errorText(err));
    } finally {
      setBusy(false);
    }
  };
  return (
    <div className="ext-import">
      <label className={busy ? "ext-file busy" : "ext-file"}>
        <input type="file" accept=".pdf,application/pdf" disabled={busy} onChange={(e) => void pick(e.target.files?.[0])} />
        {busy ? (
          <>
            <span className="spinner" aria-hidden /> {t("extImporting")}
          </>
        ) : (
          t("extImportPdf")
        )}
      </label>
      {error && <p className="error small-text" role="alert">{error}</p>}
    </div>
  );
}
