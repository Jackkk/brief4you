import { type FormEvent, useCallback, useEffect, useRef, useState } from "react";
import { documentsApi, linksApi, podcastQueueApi, podcastsApi, projectsApi } from "../../src/api";
import { useI18n } from "../../src/i18n";
import type { ExtensionSettings, Link, Me, Podcast, PodcastOptions, PodcastQueue, Project } from "../../src/types";
import ChapterPanel from "../../src/components/ChapterPanel";
import LinkAnalysis from "../../src/components/LinkAnalysis";
import ProjectPicker from "../../src/components/ProjectPicker";
import { PodcastBuilder } from "../../src/components/PodcastPage";
import { ArtisanProgress, SparkBurst, useAnalysisSteps } from "../../src/components/MicroDelight";
import { IdleArtisan } from "./IdleArtisan";
import { estimateBriefReadSeconds, formatDurationCompact } from "../../src/timeReclaimed";
import {
  analyse as analyseItem,
  canonicalUrlKey,
  getPending,
  isProcessingChange,
  type AddReply,
  type ExtMessage,
  type TimeReply,
  errorText,
  needsLogin,
  upsertPending,
  webAppUrl,
} from "./session";

const MAX_DOWNLOAD_BYTES = 200 * 1024 * 1024;

type ContentKind = "video" | "pdf" | "page";

function detectKind(url?: string, link?: Link | null): ContentKind {
  if (link?.source_type === "pdf") return "pdf";
  if (link?.video_id) return "video";
  if (url) {
    try {
      if (new URL(url).pathname.toLowerCase().endsWith(".pdf")) return "pdf";
    } catch {
      if (url.toLowerCase().includes(".pdf")) return "pdf";
    }
    if (/youtube\.com|youtu\.be/i.test(url)) return "video";
  }
  return "page";
}

export function analyzeLabel(kind: ContentKind, lang: "en" | "fr"): string {
  if (lang === "fr") {
    return kind === "video" ? "Analyser cette vidéo" : kind === "pdf" ? "Analyser ce PDF" : "Analyser cette page";
  }
  return kind === "video" ? "Analyze this video" : kind === "pdf" ? "Analyze this PDF" : "Analyze this page";
}

export function processingMessage(kind: ContentKind, lang: "en" | "fr"): string {
  if (lang === "fr") {
    return kind === "video"
      ? "Cette vidéo est en cours de traitement, vous pouvez quitter cette page si vous le souhaitez."
      : kind === "pdf"
        ? "Ce PDF est en cours de traitement, vous pouvez quitter cette page si vous le souhaitez."
        : "Cette page est en cours de traitement, vous pouvez quitter cette page si vous le souhaitez.";
  }
  return kind === "video"
    ? "This video is being processed, you can leave this page if you want to."
    : kind === "pdf"
      ? "This PDF is being processed, you can leave this page if you want to."
      : "This page is being processed, you can leave this page if you want to.";
}

interface Props {
  url?: string; // the page (YouTube video or PDF)…
  initial?: Link; // …or an item already saved (a PDF imported from the computer)
  tabId: number;
  me: Me;
  projects: Project[];
  onProjectsChange: (projects: Project[]) => void;
  queue: PodcastQueue | null;
  onQueueChange: (queue: PodcastQueue) => void;
  settings: ExtensionSettings | null;
  refreshKey?: number;
  onSaved: () => void;
}

type Phase = "looking" | "unregistered" | "saving" | "check" | "ready" | "login" | "failed";

/**
 * One video or PDF in the side panel: shows the "Analyze this <video/PDF>" button, lets the user
 * attach to a project or podcast queue even before analysis or chapters complete, and links to Brief4you.
 */
export default function ItemView({ url, initial, tabId, me, projects, onProjectsChange, queue, onQueueChange, settings, refreshKey = 0, onSaved }: Props) {
  const { t, lang } = useI18n();
  const [link, setLink] = useState<Link | null>(initial ?? null);
  const [phase, setPhase] = useState<Phase>(initial ? "ready" : "looking");
  const [failure, setFailure] = useState<string | null>(null);
  const [analyzing, setAnalyzing] = useState(false);
  const [processing, setProcessing] = useState(false);
  const [pendingProjectIds, setPendingProjectIds] = useState<number[]>([]);
  const [pendingQueue, setPendingQueue] = useState(false);
  const pendingProjectIdsRef = useRef<number[]>([]);
  const pendingQueueRef = useRef(false);
  const alive = useRef(true);

  pendingProjectIdsRef.current = pendingProjectIds;
  pendingQueueRef.current = pendingQueue;

  const kind = detectKind(url, link);
  const artisanSteps = useAnalysisSteps(kind === "pdf" ? "pdf" : kind === "page" ? "web" : "video");

  // Silent SSE refresh of the currently viewed item (preserves pending project/queue picks).
  useEffect(() => {
    if (refreshKey <= 0 || analyzing || processing) return;
    if (phase !== "ready" && phase !== "unregistered") return;
    let cancelled = false;
    const refresh = async () => {
      try {
        const fresh = url ? await linksApi.lookup(url) : link ? await linksApi.get(link.id) : null;
        if (cancelled || !alive.current) return;
        if (fresh) {
          setLink(fresh);
          if (phase === "unregistered") setPhase("ready");
        }
      } catch {
        // 404 (not saved or deleted) or transient network error — keep current view stable
      }
    };
    void refresh();
    return () => {
      cancelled = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [refreshKey]);

  const celebrate = useCallback(() => {
    setPhase("check");
    window.setTimeout(() => {
      if (!alive.current) return;
      setPhase("ready");
    }, 2500);
  }, []);

  const applyPendingSelections = useCallback(
    async (item: Link): Promise<Link> => {
      let updated = item;
      const pids = pendingProjectIdsRef.current;
      if (pids.length > 0) {
        try {
          const merged = Array.from(new Set([...updated.project_ids, ...pids]));
          updated = await linksApi.setProjects(updated.id, merged);
          if (alive.current) setPendingProjectIds([]);
        } catch (err) {
          if (alive.current) setFailure(errorText(err));
        }
      }
      if (pendingQueueRef.current) {
        try {
          const q = await podcastQueueApi.add([updated.id]);
          if (alive.current) {
            onQueueChange(q);
            setPendingQueue(false);
          }
        } catch (err) {
          if (alive.current) setFailure(errorText(err));
        }
      }
      return updated;
    },
    [onQueueChange],
  );

  const analyse = useCallback(
    async (item: Link) => {
      setAnalyzing(true);
      setProcessing(true);
      setFailure(null);
      try {
        const done = await analyseItem(item.id);
        if (alive.current) setLink(done);
      } catch (err) {
        if (alive.current) setFailure(errorText(err));
      } finally {
        if (alive.current) {
          setAnalyzing(false);
          setProcessing(false);
        }
        onSaved();
      }
    },
    [onSaved],
  );

  const updatePendingProjects = useCallback(
    (ids: number[]) => {
      setPendingProjectIds(ids);
      pendingProjectIdsRef.current = ids;
      if (url) {
        void upsertPending(url, { projectIds: ids, inQueue: pendingQueueRef.current });
      }
    },
    [url],
  );

  const togglePendingQueue = useCallback(() => {
    setPendingQueue((prev) => {
      const next = !prev;
      pendingQueueRef.current = next;
      if (url) {
        void upsertPending(url, { projectIds: pendingProjectIdsRef.current, inQueue: next });
      }
      return next;
    });
  }, [url]);

  const triggerAnalysis = useCallback(async () => {
    setFailure(null);
    setProcessing(true);
    setAnalyzing(true);
    if (link) {
      await analyse(link);
      return;
    }
    if (!url) {
      setAnalyzing(false);
      setProcessing(false);
      return;
    }
    try {
      // Persist current selections and hand the job off to the background service worker
      // so closing the side panel before analysis finishes still applies project & podcast queue!
      await upsertPending(url, {
        projectIds: pendingProjectIdsRef.current,
        inQueue: pendingQueueRef.current,
        startedAt: Date.now(),
      });
      const reply = await new Promise<AddReply>((resolve) => {
        chrome.runtime.sendMessage(
          {
            type: "brief4you:add",
            url,
            projectIds: pendingProjectIdsRef.current,
            inQueue: pendingQueueRef.current,
          } satisfies ExtMessage,
          (res?: AddReply) => {
            if (chrome.runtime.lastError || !res) {
              resolve({ ok: false, error: chrome.runtime.lastError?.message || "Extension error" });
            } else {
              resolve(res);
            }
          },
        );
      });
      if (!alive.current) return;
      if (!reply.ok) {
        const msg = reply.error || "Failed";
        if (/login/i.test(msg)) setPhase("login");
        else {
          setFailure(msg);
          setPhase("unregistered");
        }
        return;
      }
      if (reply.linkId) {
        const savedLink = await linksApi.get(reply.linkId).catch(() => null);
        const refreshedQueue = await podcastQueueApi.get().catch(() => null);
        if (refreshedQueue && alive.current) onQueueChange(refreshedQueue);
        if (savedLink && alive.current) {
          setLink(savedLink);
          setPendingProjectIds([]);
          setPendingQueue(false);
          celebrate();
          onSaved();
        }
      }
    } catch (err) {
      if (!alive.current) return;
      if (needsLogin(err)) {
        setPhase("login");
      } else {
        setFailure(errorText(err));
        setPhase("unregistered");
      }
    } finally {
      if (alive.current) {
        setAnalyzing(false);
        setProcessing(false);
      }
    }
  }, [link, url, analyse, celebrate, onSaved, onQueueChange]);

  // Opening the panel checks if the document is already saved OR currently being processed by the background worker.
  useEffect(() => {
    alive.current = true;
    if (initial || !url) {
      return () => {
        alive.current = false;
      };
    }
    const myKey = canonicalUrlKey(url);
    const syncPending = async () => {
      const pending = await getPending(url);
      if (!alive.current) return;
      if (pending) {
        setPendingProjectIds(pending.projectIds);
        setPendingQueue(pending.inQueue);
        setProcessing(true);
        setAnalyzing(true);
      } else {
        setProcessing(false);
        setAnalyzing(false);
      }
    };
    const onStorageChange = (changes: Record<string, unknown>, area: string) => {
      if (isProcessingChange(changes, area)) void syncPending();
    };
    const onRuntimeMessage = (msg: ExtMessage) => {
      if (msg.type === "brief4you:saved" && canonicalUrlKey(msg.url) === myKey) {
        void Promise.all([
          linksApi.get(msg.linkId).catch(() => null),
          podcastQueueApi.get().catch(() => null),
        ]).then(([savedLink, refreshedQueue]) => {
          if (!alive.current) return;
          if (refreshedQueue) onQueueChange(refreshedQueue);
          if (savedLink) {
            setLink(savedLink);
            setPendingProjectIds([]);
            setPendingQueue(false);
            setAnalyzing(false);
            setProcessing(false);
            celebrate();
            onSaved();
          }
        });
      }
    };
    chrome.storage.onChanged.addListener(onStorageChange);
    chrome.runtime.onMessage.addListener(onRuntimeMessage);

    (async () => {
      try {
        const [found, pending] = await Promise.all([linksApi.lookup(url), getPending(url)]);
        if (!alive.current) return;
        if (pending) {
          setPendingProjectIds(pending.projectIds);
          setPendingQueue(pending.inQueue);
          setProcessing(true);
          setAnalyzing(true);
        }
        if (found) {
          setLink(found);
          setPhase("ready");
          return;
        }
        setPhase("unregistered");
      } catch (err) {
        if (!alive.current) return;
        if (needsLogin(err)) return setPhase("login");
        setFailure(errorText(err));
        setPhase("failed");
      }
    })();
    return () => {
      alive.current = false;
      chrome.storage.onChanged.removeListener(onStorageChange);
      chrome.runtime.onMessage.removeListener(onRuntimeMessage);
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
      setProcessing(true);
      const response = await fetch(url, { credentials: "include" });
      if (!response.ok) throw new Error(t("extDownloadFailed", { status: response.status }));
      if (Number(response.headers.get("content-length") ?? 0) > MAX_DOWNLOAD_BYTES) throw new Error(t("extTooBig"));
      const blob = await response.blob();
      const head = new TextDecoder().decode(await blob.slice(0, 1024).arrayBuffer());
      if (!head.includes("%PDF-")) throw new Error(t("extNotPdf", { type: response.headers.get("content-type") ?? "?" }));
      const name = decodeURIComponent(new URL(url).pathname.split("/").pop() || "document.pdf");
      const file = new File([blob], name.toLowerCase().endsWith(".pdf") ? name : `${name}.pdf`, { type: "application/pdf" });
      const item = await documentsApi.upload(file, pendingProjectIdsRef.current, url);
      const applied = await applyPendingSelections(item);
      if (alive.current) {
        setLink(applied);
        celebrate();
        onSaved();
        if (applied.analysis_status !== "done") {
          void analyse(applied);
        } else {
          setProcessing(false);
        }
      }
    } catch (err) {
      if (!alive.current) return;
      setProcessing(false);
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
  if (phase === "failed") {
    return <p className="error" role="alert">{failure ?? t("loading")}</p>;
  }

  // Document not yet saved in Brief4you: show "Analyze this <video/PDF>", processing message,
  // project + podcast queue assignment (even before analysis/chapters), and link to Brief4you.
  if (phase === "unregistered" || phase === "saving" || !link) {
    const openTarget = webAppUrl("page=links");
    return (
      <section className="ext-analyze-card">
        <div className="ext-page-eyebrow">
          {kind === "pdf" ? "PDF" : kind === "video" ? "YOUTUBE" : (lang === "fr" ? "PAGE WEB" : "WEBPAGE")}
        </div>

        {!(analyzing || processing) ? (
          <button
            type="button"
            className="ext-analyze-btn"
            onClick={() => void triggerAnalysis()}
          >
            <IdleArtisan />
            <span>{analyzeLabel(kind, lang)}</span>
          </button>
        ) : (
          <div className="ext-toast ext-toast-processing" role="status" style={{ display: "flex", flexDirection: "column", gap: 6, alignItems: "flex-start" }}>
            <ArtisanProgress steps={artisanSteps} size={40} compact />
            <span className="small-text">{processingMessage(kind, lang)}</span>
          </div>
        )}

        {failure && <p className="error small-text" role="alert">{failure}</p>}

        <PendingActions
          projects={projects}
          onProjectsChange={onProjectsChange}
          selectedProjectIds={pendingProjectIds}
          onSelectedProjectsChange={updatePendingProjects}
          inQueue={pendingQueue}
          onToggleQueue={togglePendingQueue}
          onError={(err) => setFailure(errorText(err))}
        />

        <a className="ext-go-brief4you" href={openTarget} target="_blank" rel="noreferrer">
          {lang === "fr" ? "Aller sur Brief4you ↗" : "Go to Brief4you ↗"}
        </a>
      </section>
    );
  }

  const openLabel = settings?.open_link_label[lang] ?? t("extOpenLabel");
  const fmtDur = (s: number) => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, "0")}`;
  return (
    <>
      <div className="ext-status-bar" role="status">
        <span className="spark-anchor">
          <span className={phase === "check" ? "ext-saved-pill brief-ready-shimmer" : "ext-saved-pill"}>
            <span aria-hidden="true">✓</span> {phase === "check" ? t("extSaved") : (lang === "fr" ? "Enregistré" : "Saved")}
          </span>
          <SparkBurst active={phase === "check"} tier="subtle" />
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
          <>
            <span className="ext-time-chip">{fmtDur(link.duration_seconds)}</span>
            {link.duration_seconds >= 240 && (
              <span className="ext-contrast-chip">
                {formatDurationCompact(link.duration_seconds)} →{" "}
                {link.analysis
                  ? `${formatDurationCompact(estimateBriefReadSeconds(link))} ${lang === "fr" ? "résumé" : "brief"}`
                  : lang === "fr"
                    ? "~2m résumé"
                    : "~2m brief"}
              </span>
            )}
          </>
        ) : null}
        <span className="ext-source-tag">
          {link.source_type === "pdf" ? "PDF" : link.video_id ? "YOUTUBE" : "ARTICLE"}
        </span>
      </div>

      {link.analysis_status !== "done" && !(analyzing || processing) && (
        <button
          type="button"
          className="ext-analyze-btn"
          onClick={() => void triggerAnalysis()}
        >
          <IdleArtisan />
          <span>{analyzeLabel(kind, lang)}</span>
        </button>
      )}

      {(analyzing || processing) && (
        <div className="ext-toast ext-toast-processing" role="status" style={{ display: "flex", flexDirection: "column", gap: 6, alignItems: "flex-start" }}>
          <ArtisanProgress steps={artisanSteps} size={40} compact />
          <span className="small-text">{processingMessage(kind, lang)}</span>
        </div>
      )}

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

      {link.video_id && !(analyzing || processing) && <Chapters link={link} tabId={tabId} isAdmin={me.is_admin} />}

      {!(analyzing || processing) && (
        <LinkAnalysis
          link={link}
          analyzing={false}
          defaultOpen
          isAdmin={me.is_admin}
          onReanalyze={() => void analyse(link)}
        />
      )}

      <a className="ext-go-brief4you" href={webAppUrl(`link=${link.id}`)} target="_blank" rel="noreferrer">
        {lang === "fr" ? "Aller sur Brief4you ↗" : "Go to Brief4you ↗"}
      </a>
    </>
  );
}

/** Attach to projects & queue for podcast even before the document is analyzed or chapters are created. */
export function PendingActions({
  projects,
  onProjectsChange,
  selectedProjectIds,
  onSelectedProjectsChange,
  inQueue,
  onToggleQueue,
  onError,
}: {
  projects: Project[];
  onProjectsChange: (projects: Project[]) => void;
  selectedProjectIds: number[];
  onSelectedProjectsChange: (ids: number[]) => void;
  inQueue: boolean;
  onToggleQueue: () => void;
  onError: (err: unknown) => void;
}) {
  const { t, lang } = useI18n();
  const [naming, setNaming] = useState(false);
  const [name, setName] = useState("");
  const [projectsOpen, setProjectsOpen] = useState(false);

  const createProject = async (e: FormEvent) => {
    e.preventDefault();
    if (!name.trim()) return;
    try {
      const project = await projectsApi.create(name.trim());
      onProjectsChange([...projects, project]);
      onSelectedProjectsChange([...selectedProjectIds, project.id]);
      setName("");
      setNaming(false);
    } catch (err) {
      onError(err);
    }
  };

  return (
    <section className="ext-actions" aria-label={t("extProjects")}>
      <div className="ext-inline-actions">
        <button
          type="button"
          className={projectsOpen ? "ext-projects-trigger open" : "ext-projects-trigger"}
          aria-expanded={projectsOpen}
          onClick={() => setProjectsOpen((open) => !open)}
        >
          {selectedProjectIds.length > 0
            ? lang === "fr"
              ? `Projets (${selectedProjectIds.length}) ▾`
              : `Projects (${selectedProjectIds.length}) ▾`
            : lang === "fr"
              ? "+ Projet ▾"
              : "+ Project ▾"}
        </button>

        <button
          type="button"
          className={inQueue ? "secondary queue-on ext-queue-inline" : "secondary ext-queue-inline"}
          aria-pressed={inQueue}
          onClick={onToggleQueue}
        >
          {inQueue ? `✓ ${t("queueAdded")}` : t("queueAdd")}
        </button>
      </div>

      {projectsOpen && (
        <div className="ext-projects-panel">
          <ProjectPicker
            projects={projects}
            selected={selectedProjectIds}
            onChange={onSelectedProjectsChange}
            label={t("extProjects")}
          />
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
      )}
    </section>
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

  const setProjects = (ids: number[]) => {
    const previous = link;
    onLink({ ...link, project_ids: ids }); // optimistic instant feedback
    return linksApi
      .setProjects(link.id, ids)
      .then((updated) => onLink(updated.analysis ? updated : { ...link, project_ids: updated.project_ids }))
      .catch((err) => {
        onLink(previous);
        onError(err);
      });
  };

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

  const toggleQueue = () => {
    const prev = queue;
    if (prev) {
      const nextIds = inQueue ? prev.link_ids.filter((id) => id !== link.id) : [...prev.link_ids, link.id];
      const nextItems = inQueue
        ? prev.items.filter((i) => i.link_id !== link.id)
        : [...prev.items, { link_id: link.id, added_at: new Date().toISOString(), link }];
      onQueueChange({ ...prev, link_ids: nextIds, items: nextItems }); // optimistic instant feedback
    }
    return (inQueue ? podcastQueueApi.remove(link.id) : podcastQueueApi.add([link.id]))
      .then(onQueueChange)
      .catch((err) => {
        if (prev) onQueueChange(prev);
        onError(err);
      });
  };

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
