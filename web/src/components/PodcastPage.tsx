import { useCallback, useEffect, useRef, useState } from "react";
import { apiUrl, podcastQueueApi, podcastsApi, projectsApi, rssApi, type RssConfig } from "../api";
import { useI18n, type Language, type Translate } from "../i18n";
import {
  PODCAST_LANGUAGES,
  type Link,
  type Podcast,
  type PodcastEstimate,
  type PodcastLanguage,
  type PodcastOptions,
  type PodcastProvider,
  type PodcastQueue,
  type PodcastRequest,
  type PodcastStyle,
  type PodcastVoices,
  type Project,
} from "../types";

import PodcastScheduleCard from "./PodcastScheduleCard";
import { SparkBurst, VioletArtisan, type ArtisanWork } from "./MicroDelight";

interface Props {
  projects: Project[];
  defaultLanguage: Language;
  autoOpenSchedule?: boolean;
  refreshKey?: number;
  onQueueChange?: (linkIds: number[]) => void;
  onError: (err: unknown) => void;
}

function RssFeedCard({ onError }: { onError: (err: unknown) => void }) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [rss, setRss] = useState<RssConfig | null>(null);
  const [busy, setBusy] = useState(false);
  const [copied, setCopied] = useState(false);

  useEffect(() => {
    rssApi.get().then(setRss).catch(() => undefined);
  }, []);

  const enableOrRotate = async () => {
    setBusy(true);
    try {
      setRss(await rssApi.enableOrRotate());
    } catch (err) {
      onError(err);
    } finally {
      setBusy(false);
    }
  };

  const disable = async () => {
    setBusy(true);
    try {
      await rssApi.disable();
      setRss({ enabled: false, feed_url: null });
    } catch (err) {
      onError(err);
    } finally {
      setBusy(false);
    }
  };

  const copy = async () => {
    if (!rss?.feed_url) return;
    try {
      await navigator.clipboard.writeText(rss.feed_url);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    } catch {
      window.prompt(fr ? "URL du flux RSS privé" : "Private RSS feed URL", rss.feed_url);
    }
  };

  return (
    <section className="card rss-card">
      <div className="rss-card-head">
        <div>
          <h3 className="rss-card-title">{fr ? "Flux podcast privé" : "Private Podcast Feed"}</h3>
          <p className="muted small-text" style={{ margin: "2px 0 0" }}>
            {fr
              ? "Ajoutez cette URL secrète dans votre application de podcast préférée pour écouter vos épisodes partout."
              : "Paste this secret link into your favorite podcast app to listen anywhere."}
          </p>
        </div>
        {!rss?.enabled && (
          <button
            type="button"
            className="small"
            disabled={busy}
            data-tip={fr ? "Créer une URL privée pour vos épisodes" : "Create a private feed link for your episodes"}
            onClick={() => void enableOrRotate()}
          >
            {fr ? "Activer le flux" : "Enable feed"}
          </button>
        )}
      </div>

      {rss?.enabled && rss.feed_url && (
        <div className="rss-card-body">
          <input type="text" readOnly value={rss.feed_url} aria-label="Private Podcast Feed URL" />
          <div className="rss-actions">
            <button
              type="button"
              className="small"
              data-tip={fr ? "Copier l'URL secrète du flux podcast" : "Copy your private podcast feed link"}
              onClick={() => void copy()}
            >
              {copied ? (fr ? "Copié ✓" : "Copied ✓") : fr ? "Copier l'URL" : "Copy URL"}
            </button>
            <button
              type="button"
              className="secondary small"
              disabled={busy}
              data-tip={fr ? "Générer une nouvelle URL (révoque l'ancienne)" : "Generate a new link and invalidate the old one"}
              onClick={() => void enableOrRotate()}
            >
              {fr ? "Régénérer" : "Rotate"}
            </button>
            <button
              type="button"
              className="danger small"
              disabled={busy}
              data-tip={fr ? "Désactiver ce flux podcast privé" : "Turn off this private podcast feed"}
              onClick={() => void disable()}
            >
              {fr ? "Révoquer" : "Revoke"}
            </button>
          </div>
        </div>
      )}
    </section>
  );
}

const PROVIDERS: PodcastProvider[] = ["google", "fish"];
const ACTIVE = new Set(["queued", "running"]);

const money = (value: number | null | undefined) => (value == null ? "?" : `$${value.toFixed(2)}`);

function minutes(seconds: number) {
  const s = Math.round(seconds);
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
}

/** "Camille: Clémence (Fish Official, French)" for each speaker. */
function voiceList(voices: PodcastVoices | null | undefined, withNames: boolean) {
  if (!voices) return null;
  return voices.roles
    .map((r) => (withNames ? `${r.name}: ${r.label || r.voice_id}` : r.label || r.voice_id))
    .join(" · ");
}

/** Opens the private download link; the server answers with "attachment", so the page stays put. */
async function download(id: number) {
  const { url } = await podcastsApi.audioUrl(id, true);
  const a = document.createElement("a");
  a.href = apiUrl(url);
  a.rel = "noreferrer";
  document.body.appendChild(a);
  a.click();
  a.remove();
}

/** My podcast list or a project → pick videos → create; plus the user's podcasts (followed until ready). */
export default function PodcastPage({ projects, defaultLanguage, autoOpenSchedule = false, refreshKey = 0, onQueueChange, onError }: Props) {
  const { t } = useI18n();
  const [options, setOptions] = useState<PodcastOptions | null>(null);
  const [podcasts, setPodcasts] = useState<Podcast[] | null>(null);
  const [openId, setOpenId] = useState<number | "queue" | null>(null);
  const [podTab, setPodTab] = useState<"episodes" | "create" | "schedule">(autoOpenSchedule ? "schedule" : "episodes");
  const [queue, setQueue] = useState<PodcastQueue | null>(null);
  const [ready, setReady] = useState<Podcast | null>(null); // fallback when the browser blocks the auto-download
  const waiting = useRef(new Set<number>()); // created here: download them when they are done

  const loadList = useCallback(async () => {
    try {
      const list = await podcastsApi.list();
      setPodcasts(list);
      for (const p of list) {
        if (!waiting.current.has(p.id) || ACTIVE.has(p.status)) continue;
        waiting.current.delete(p.id);
        if (p.status === "done") {
          setReady(p);
        }
      }
    } catch (err) {
      onError(err);
    }
  }, [onError]);

  const loadOptions = useCallback(() => podcastsApi.options().then(setOptions).catch(onError), [onError]);

  const showQueue = useCallback(
    (q: PodcastQueue) => {
      setQueue(q);
      onQueueChange?.(q.link_ids);
    },
    [onQueueChange],
  );

  useEffect(() => {
    void loadOptions();
    void loadList();
    // Items added to "my podcast list" are ticked as soon as the page opens.
    podcastQueueApi
      .get()
      .then((q) => {
        showQueue(q);
        if (q.items.length > 0) setOpenId((current) => current ?? "queue");
      })
      .catch(() => setQueue(null)); // an older server has no podcast list
    // Runs once when the page opens.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [loadOptions, loadList]);

  useEffect(() => {
    if (refreshKey <= 0) return;
    void loadList();
    void loadOptions();
    podcastQueueApi.get().then(showQueue).catch(() => undefined);
  }, [refreshKey, loadList, loadOptions, showQueue]);

  const removeFromQueue = (linkId: number) => podcastQueueApi.remove(linkId).then(showQueue).catch(onError);
  const clearQueue = () =>
    podcastQueueApi
      .clear()
      .then(() => showQueue({ link_ids: [], items: [], max_items: queue?.max_items ?? 20 }))
      .catch(onError);

  // Follow running podcasts. Generation continues on the server even if this page is closed.
  const anyActive = podcasts?.some((p) => ACTIVE.has(p.status)) ?? false;
  useEffect(() => {
    if (!anyActive) return;
    const timer = window.setInterval(() => void loadList(), 4000);
    return () => window.clearInterval(timer);
  }, [anyActive, loadList]);

  // The budget changes when a podcast finishes.
  const activeCount = podcasts?.filter((p) => ACTIVE.has(p.status)).length ?? 0;
  useEffect(() => {
    if (activeCount === 0) void loadOptions();
  }, [activeCount, loadOptions]);

  const created = (p: Podcast) => {
    waiting.current.add(p.id);
    setPodcasts((all) => [p, ...(all ?? []).filter((x) => x.id !== p.id)]);
    void loadOptions();
    podcastQueueApi.get().then(showQueue).catch(() => undefined); // its items left the list
  };

  const { lang } = useI18n();
  const fr = lang === "fr";
  const project = openId === "queue" ? undefined : projects.find((p) => p.id === openId);
  const queueOpen = openId === "queue" && queue !== null;
  const shown = (podcasts ?? []).filter((p) => !project || p.project_id === project.id);
  const queueCount = queue?.items.length ?? 0;

  return (
    <>
      {ready && (
        <p className="notice podcast-ready" role="status">
          <span>{t("podcastReady", { title: ready.title ?? t("podcastUntitled") })}</span>
          <button
            className="small"
            data-tip={fr ? "Télécharger le fichier MP3" : "Download the MP3 file"}
            onClick={() => void download(ready.id).catch(onError)}
          >
            {t("podcastDownload")}
          </button>
          <button
            className="secondary small"
            data-tip={fr ? "Fermer la notification" : "Dismiss this notice"}
            onClick={() => setReady(null)}
            aria-label={t("close")}
          >
            ×
          </button>
        </p>
      )}

      <div className="podcast-subtabs" role="tablist" aria-label={t("tabPodcasts")}>
        <button
          type="button"
          role="tab"
          aria-selected={podTab === "episodes"}
          className={podTab === "episodes" ? "podcast-subtab active" : "podcast-subtab"}
          data-tip={fr ? "Écouter vos épisodes et gérer votre flux privé" : "Listen to episodes and copy your private feed link"}
          onClick={() => setPodTab("episodes")}
        >
          {fr ? "Épisodes" : "Episodes"}
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={podTab === "create"}
          className={podTab === "create" ? "podcast-subtab active" : "podcast-subtab"}
          data-tip={fr ? "Créer un nouvel épisode à partir de vos briefs" : "Create a new episode from your selected briefs"}
          onClick={() => setPodTab("create")}
        >
          {fr ? `Créer (${queueCount})` : `Create (${queueCount})`}
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={podTab === "schedule"}
          className={podTab === "schedule" ? "podcast-subtab active" : "podcast-subtab"}
          data-tip={fr ? "Automatiser la génération quotidienne" : "Automate recurring episode generation"}
          onClick={() => setPodTab("schedule")}
        >
          {fr ? "Planification" : "Schedule"}
        </button>
      </div>

      {podTab === "create" && (
        queueOpen ? (
          <PodcastBuilder
            key="queue"
            queue={queue}
            onRemoveFromQueue={removeFromQueue}
            options={options}
            defaultLanguage={defaultLanguage}
            onBack={() => setOpenId(null)}
            onCreated={(p) => {
              created(p);
              setPodTab("episodes");
            }}
            onError={onError}
          />
        ) : project ? (
          <PodcastBuilder
            key={project.id}
            project={project}
            options={options}
            defaultLanguage={defaultLanguage}
            onBack={() => setOpenId(null)}
            onCreated={(p) => {
              created(p);
              setPodTab("episodes");
            }}
            onError={onError}
          />
        ) : (
          <section className="card">
            <p className="muted intro">{t("podcastIntro")}</p>
            {options && !options.can_generate && (
              <p className="error small-text">{t("podcastNotReady")}</p>
            )}
            {queue && (
              <div className="queue-card">
                <div>
                  <div className="podcast-project-name">{t("queueTitle")}</div>
                  <span className="muted small-text">
                    {queue.items.length > 0 ? t("queueCount", { count: queue.items.length }) : t("queueEmpty")}
                  </span>
                </div>
                {queue.items.length > 0 && (
                  <div className="row push-right">
                    <button
                      className="small"
                      data-tip={fr ? "Ouvrir la sélection pour créer l'épisode" : "Open your selection to build this episode"}
                      onClick={() => setOpenId("queue")}
                    >
                      {t("queueOpen")}
                    </button>
                    <button
                      className="secondary small"
                      data-tip={fr ? "Vider la sélection de podcast" : "Clear all items from your podcast queue"}
                      onClick={() => void clearQueue()}
                    >
                      {t("queueClear")}
                    </button>
                  </div>
                )}
              </div>
            )}
            {queue && projects.length > 0 && <p className="muted small-text">{t("queueFromProjects")}</p>}
            {projects.length === 0 ? (
              <p className="muted">{t("podcastNoProjects")}</p>
            ) : (
              <ul className="podcast-projects">
                {projects.map((p) => (
                  <li key={p.id}>
                    <button
                      className="secondary podcast-project"
                      data-tip={fr ? `Choisir les sources du projet « ${p.name} »` : `Pick sources from “${p.name}”`}
                      onClick={() => setOpenId(p.id)}
                    >
                      <span className="podcast-project-name">{p.name}</span>
                      <span className="muted small-text">{t("podcastVideoCount", { count: p.link_count })}</span>
                    </button>
                  </li>
                ))}
              </ul>
            )}
          </section>
        )
      )}

      {podTab === "schedule" && (
        <PodcastScheduleCard
          projects={projects}
          autoOpen
          onPodcastTriggered={() => {
            void loadList();
            setPodTab("episodes");
          }}
          onError={onError}
        />
      )}

      {podTab === "episodes" && (
        <>
          <h2 className="podcast-heading">{project ? t("podcastsOfProject") : t("yourPodcasts")}</h2>
          {podcasts === null ? (
            <p className="muted">{t("loading")}</p>
          ) : shown.length === 0 ? (
            <div className="card" style={{ textAlign: "center", padding: "28px 20px" }}>
              <p className="muted" style={{ marginTop: 0 }}>{t("noPodcasts")}</p>
              <button
                type="button"
                data-tip={fr ? "Sélectionner des contenus pour créer un épisode" : "Pick briefs to create your first episode"}
                onClick={() => setPodTab("create")}
              >
                {fr ? "Créer un épisode" : "Create an episode"}
              </button>
            </div>
          ) : (
            <ul className="link-list">
              {shown.map((p) => (
                <PodcastItem key={p.id} podcast={p} showProject={!project} onChanged={loadList} onError={onError} />
              ))}
            </ul>
          )}

          <RssFeedCard onError={onError} />
        </>
      )}
      {options && <BudgetLine options={options} t={t} />}
    </>
  );
}

function BudgetLine({ options, t }: { options: PodcastOptions; t: Translate }) {
  const b = options.budget;
  return (
    <p className="muted small-text podcast-budget">
      {t("podcastBudget", { remaining: money(b.remaining_usd), cap: money(b.cap_usd) })} {b.note}
    </p>
  );
}

interface BuilderProps {
  project?: Project; // a project's items...
  queue?: PodcastQueue; // ...or "my podcast list" (items from several projects, all ticked at first)
  onRemoveFromQueue?: (linkId: number) => void;
  options: PodcastOptions | null;
  defaultLanguage: Language;
  onBack?: () => void;
  onCreated: (p: Podcast) => void;
  onError: (err: unknown) => void;
  compact?: boolean; // the Chrome extension's side panel: no page heading
}

/** Choose items, style, length and language, see the estimates and start a podcast (web page and extension). */
export function PodcastBuilder({
  project, queue, onRemoveFromQueue, options, defaultLanguage, onBack, onCreated, onError, compact = false,
}: BuilderProps) {
  const { t, lang } = useI18n();
  const [projectVideos, setProjectVideos] = useState<Link[] | null>(null);
  const videos = queue ? queue.items.map((i) => i.link) : projectVideos;
  const [selected, setSelected] = useState<number[]>(() => queue?.link_ids ?? []);
  const projectId = project?.id ?? null;
  const [style, setStyle] = useState<PodcastStyle>("two_hosts");
  const [duration, setDuration] = useState(10);
  const [language, setLanguage] = useState<PodcastLanguage>(defaultLanguage);
  const [estimates, setEstimates] = useState<Partial<Record<PodcastProvider, PodcastEstimate>>>({});
  const [creating, setCreating] = useState<PodcastProvider | null>(null);

  useEffect(() => {
    if (projectId !== null) projectsApi.links(projectId).then(setProjectVideos).catch(onError);
  }, [projectId, onError]);

  // An item removed from the list is unticked too.
  const queueIds = queue?.link_ids.join(",");
  useEffect(() => {
    if (queueIds === undefined) return;
    const ids = queueIds ? queueIds.split(",").map(Number) : [];
    setSelected((current) => current.filter((id) => ids.includes(id)));
  }, [queueIds]);

  // Re-estimate both providers when the choice changes (nothing is reserved by an estimate).
  const request = useCallback(
    (provider: PodcastProvider): PodcastRequest => ({
      project_id: projectId, link_ids: selected, provider, style, duration_minutes: duration, language,
    }),
    [projectId, selected, style, duration, language],
  );
  useEffect(() => {
    setEstimates({});
    if (selected.length === 0) return;
    let stale = false;
    const timer = window.setTimeout(() => {
      Promise.all(PROVIDERS.map((p) => podcastsApi.estimate(request(p))))
        .then(([google, fish]) => !stale && setEstimates({ google, fish }))
        .catch(onError);
    }, 350);
    return () => {
      stale = true;
      window.clearTimeout(timer);
    };
  }, [request, selected.length, onError]);

  const toggle = (id: number) => {
    if (selected.includes(id)) {
      setSelected((ids) => ids.filter((x) => x !== id));
      if (queue && onRemoveFromQueue) {
        onRemoveFromQueue(id);
      }
    } else {
      setSelected((ids) => [...ids, id]);
    }
  };
  const allIds = videos?.map((v) => v.id) ?? [];
  const allSelected = allIds.length > 0 && selected.length === allIds.length;
  // Web pages never have an analysis or a transcript; the estimate confirms videos and PDFs.
  const missing = new Set([
    ...(videos ?? []).filter((v) => !v.video_id && v.source_type !== "pdf").map((v) => v.id),
    ...(estimates.google?.missing_link_ids ?? []),
  ]);
  // The same problem (missing videos, budget) is shown once, not under each button.
  const sharedMessage =
    estimates.google?.message && estimates.google.message === estimates.fish?.message ? estimates.google.message : null;
  const anyEstimate = estimates.google ?? estimates.fish;
  // "Not enough material for this length" (the same videos for both providers: shown once).
  const thinSources = [estimates.google, estimates.fish].find((e) => e?.length?.warning)?.length?.message ?? null;

  const create = async (provider: PodcastProvider) => {
    setCreating(provider);
    try {
      onCreated(await podcastsApi.create(request(provider)));
      setSelected([]);
    } catch (err) {
      onError(err);
    } finally {
      setCreating(null);
    }
  };

  const choice = <T extends string | number>(value: T, current: T, set: (v: T) => void, label: string) => (
    <button
      key={String(value)}
      type="button"
      className={value === current ? "chip on" : "chip"}
      aria-pressed={value === current}
      onClick={() => set(value)}
    >
      {label}
    </button>
  );

  return (
    <>
      {!compact && (
        <div className="project-head">
          <button className="secondary small" onClick={onBack}>
            {t("allProjects")}
          </button>
          <h2 className="project-name">{project ? project.name : t("queueTitle")}</h2>
        </div>
      )}

      <section className={compact ? "podcast-builder compact" : "card podcast-builder"}>
        <div className="analysis-row">
          <h3 className="summary-heading">{t("podcastPickVideos")}</h3>
          {allIds.length > 0 && (
            <button
              type="button"
              className="secondary small push-right"
              onClick={() => setSelected(allSelected ? [] : allIds)}
            >
              {allSelected ? t("selectNone") : t("selectAll")}
            </button>
          )}
        </div>
        {videos === null ? (
          <p className="muted">{t("loading")}</p>
        ) : videos.length === 0 ? (
          <p className="muted">{queue ? t("queueEmpty") : t("podcastEmptyProject")}</p>
        ) : (
          <ul className="pick-list">
            {videos.map((v) => (
              <li key={v.id}>
                <label>
                  <input type="checkbox" checked={selected.includes(v.id)} onChange={() => toggle(v.id)} />
                  <span>
                    {v.source_type === "pdf" && <span className="badge badge-pdf">PDF</span>}{" "}
                    {v.title || v.document?.filename || v.url}
                    {missing.has(v.id) && <span className="error small-text"> · {t("podcastNoSource")}</span>}
                    {!missing.has(v.id) && v.analysis_status !== "done" && (
                      <span className="muted small-text"> · {t("podcastNoAnalysis")}</span>
                    )}
                  </span>
                </label>
                {onRemoveFromQueue && (
                  <button
                    type="button"
                    className="secondary small push-right"
                    onClick={() => onRemoveFromQueue(v.id)}
                    aria-label={t("queueRemoveItem", { title: v.title || v.document?.filename || v.url })}
                    title={t("queueRemoveItem", { title: v.title || v.document?.filename || v.url })}
                  >
                    ×
                  </button>
                )}
              </li>
            ))}
          </ul>
        )}

        <div className="podcast-options">
          <div className="chip-picker" role="group" aria-label={t("podcastStyle")}>
            <span className="muted small-text">{t("podcastStyle")}</span>
            {choice<PodcastStyle>("narrator", style, setStyle, t("styleNarrator"))}
            {choice<PodcastStyle>("two_hosts", style, setStyle, t("styleTwoHosts"))}
          </div>
          <div className="chip-picker" role="group" aria-label={t("podcastLength")}>
            <span className="muted small-text">{t("podcastLength")}</span>
            {(options?.durations ?? [5, 10, 15, 20]).map((d) =>
              choice(d, duration, setDuration, t("minutesShort", { count: d })),
            )}
          </div>
          <div className="chip-picker" role="group" aria-label={t("podcastLanguage")}>
            <span className="muted small-text">{t("podcastLanguage")}</span>
            <select
              value={language}
              aria-label={t("podcastLanguage")}
              onChange={(e) => setLanguage(e.target.value as PodcastLanguage)}
            >
              {PODCAST_LANGUAGES.map((l) => (
                <option key={l.code} value={l.code}>
                  {lang === "fr" ? l.labelFr : l.labelEn}
                </option>
              ))}
            </select>
          </div>
        </div>

        {selected.length === 0 ? (
          <p className="muted small-text">{t("podcastSelectFirst")}</p>
        ) : !anyEstimate ? (
          <p className="muted small-text analysis-loading">
            <span className="spinner" aria-hidden /> {t("podcastEstimating")}
          </p>
        ) : null}

        <div className="podcast-create">
          {PROVIDERS.map((provider) => {
            const estimate = estimates[provider];
            const info = options?.providers.find((p) => p.id === provider);
            const unavailable = info && !info.available;
            return (
              <div key={provider} className="podcast-create-option">
                <button
                  onClick={() => void create(provider)}
                  disabled={creating !== null || !estimate?.can_generate}
                >
                  {creating === provider
                    ? t("podcastStarting")
                    : provider === "google" ? t("createWithGoogle") : t("createWithFish")}
                </button>
                <span className="small-text muted">
                  {unavailable
                    ? t(provider === "google" ? "googleUnavailable" : "fishUnavailable")
                    : estimate?.cost.estimated_max_usd != null
                      ? t("podcastUpTo", { amount: money(estimate.cost.estimated_max_usd) })
                      : null}
                </span>
                {estimate?.voices && !unavailable && (
                  <span className="small-text muted">
                    {t(estimate.voices.roles.length > 1 ? "podcastVoices" : "podcastVoice", {
                      list: voiceList(estimate.voices, false) ?? "",
                    })}
                  </span>
                )}
                {estimate?.message && !unavailable && !sharedMessage && (
                  <span className="error small-text">{estimate.message}</span>
                )}
              </div>
            );
          })}
        </div>
        {sharedMessage && <p className="error small-text" role="alert">{sharedMessage}</p>}
        {thinSources && <p className="warn-text small-text" role="status">{thinSources}</p>}
        <p className="muted small-text">{t("podcastCostHelp")}</p>
      </section>
    </>
  );
}

interface ItemProps {
  podcast: Podcast;
  showProject: boolean;
  onChanged: () => Promise<unknown>;
  onError: (err: unknown) => void;
}

function PodcastItem({ podcast: p, showProject, onChanged, onError }: ItemProps) {
  const { t, lang } = useI18n();
  const [src, setSrc] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const act = async (action: () => Promise<unknown>) => {
    setBusy(true);
    try {
      await action();
      await onChanged();
    } catch (err) {
      onError(err);
    } finally {
      setBusy(false);
    }
  };

  const play = () =>
    act(async () => {
      const { url } = await podcastsApi.audioUrl(p.id);
      setSrc(apiUrl(url));
    });

  const retry = () => {
    const accept = p.error?.may_recharge ?? false;
    if (accept && !confirm(t("confirmRecharge"))) return;
    void act(() => podcastsApi.retry(p.id, accept));
  };

  const remove = () => {
    if (confirm(t("confirmDeletePodcast", { title: p.title ?? t("podcastUntitled") }))) {
      void act(() => podcastsApi.remove(p.id));
    }
  };

  const meta = [
    p.style === "two_hosts" ? t("styleTwoHosts") : t("styleNarrator"),
    p.audio
      ? t("podcastLengthOf", { actual: minutes(p.audio.duration_seconds), target: p.duration_minutes })
      : t("minutesShort", { count: p.duration_minutes }),
    p.language.toUpperCase(),
    p.provider === "google" ? "Google" : "Fish Audio",
    new Date(p.created_at).toLocaleDateString(lang),
  ];
  const active = ACTIVE.has(p.status);
  const prevStatus = useRef(p.status);
  const [celebrate, setCelebrate] = useState(false);

  useEffect(() => {
    if (ACTIVE.has(prevStatus.current) && p.status === "done") {
      setCelebrate(true);
    }
    prevStatus.current = p.status;
  }, [p.status]);

  const artisanWork: ArtisanWork =
    p.status === "queued"
      ? "digging"
      : p.stage === "script"
        ? "writing"
        : p.stage === "assembling"
          ? "assembling"
          : "recording";

  return (
    <li className={celebrate ? "link-item podcast-item brief-ready-shimmer" : "link-item podcast-item"} aria-busy={active}>
      <div className="link-main">
        <div className="link-info">
          <div className="prompt-title">{p.title ?? t("podcastUntitled")}</div>
          {showProject && <div className="link-url">{p.project_name}</div>}
          <div className="link-date">{meta.join(" · ")}</div>
          {p.voices && (
            <div className="link-date">
              {t(p.voices.roles.length > 1 ? "podcastVoices" : "podcastVoice", {
                list: voiceList(p.voices, p.voices.roles.length > 1) ?? "",
              })}
            </div>
          )}
        </div>
        <span className="spark-anchor">
          <StatusBadge podcast={p} t={t} />
          <SparkBurst active={celebrate} tier="celebration" onDone={() => setCelebrate(false)} />
        </span>
      </div>

      {active && (
        <div className="podcast-progress">
          <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
            <VioletArtisan work={artisanWork} size={40} />
            <div style={{ flex: 1, minWidth: 0 }}>
              <div
                className="progress"
                role="progressbar"
                aria-valuemin={0}
                aria-valuemax={100}
                aria-valuenow={p.progress.percent}
                aria-label={t("podcastProgress")}
              >
                <span style={{ width: `${Math.max(p.progress.percent, 3)}%` }} />
              </div>
              <span className="muted small-text" style={{ display: "block", marginTop: 4 }}>
                {p.status === "queued"
                  ? t("stageQueued", { position: p.queue_position ?? 1 })
                  : p.stage === "script"
                    ? t("stageScript")
                    : p.stage === "assembling"
                      ? t("stageAssembling")
                      : t("stageAudio", { done: p.progress.completed_chunks, total: p.progress.total_chunks ?? "?" })}
              </span>
            </div>
          </div>
        </div>
      )}

      {p.status === "done" && p.length?.message && (
        <p className="warn-text small-text podcast-length-note">{p.length.message}</p>
      )}

      {p.error && (
        <p className="analysis-error error">
          {p.error.message}
          {p.error.detail && <span className="error-detail"> ({p.error.detail})</span>}
        </p>
      )}

      {src && (
        // eslint-disable-next-line jsx-a11y/media-has-caption
        <audio className="podcast-player" controls autoPlay src={src} />
      )}

      <div className="podcast-footer">
        <CostLine podcast={p} t={t} />
        <div className="link-actions push-right">
          {p.status === "done" && !src && (
            <button className="small" onClick={() => void play()} disabled={busy}>
              ▶ {t("play")}
            </button>
          )}
          {p.status === "done" && (
            <button className="secondary small" onClick={() => void act(() => download(p.id))} disabled={busy}>
              {t("podcastDownload")}
            </button>
          )}
          {p.status === "error" && p.error?.retryable && (
            <button className="small" onClick={retry} disabled={busy}>
              {t("retry")}
            </button>
          )}
          {!active && (
            <button className="danger small" onClick={remove} disabled={busy}>
              {t("delete")}
            </button>
          )}
        </div>
      </div>
    </li>
  );
}

function StatusBadge({ podcast: p, t }: { podcast: Podcast; t: Translate }) {
  if (p.status === "done") return <span className="badge badge-done">{t("podcastStatusDone")}</span>;
  if (p.status === "error") return <span className="badge badge-error">{t("podcastStatusError")}</span>;
  return (
    <span className="badge">
      {p.status === "queued" ? t("podcastStatusQueued") : t("podcastStatusRunning")} {p.progress.percent}%
    </span>
  );
}

/** Never shows our estimate as what the provider billed. */
function CostLine({ podcast: p, t }: { podcast: Podcast; t: Translate }) {
  const c = p.cost;
  if (!c.price_known) return <span className="muted small-text">{t("costUnknown")}</span>;
  const parts = [];
  if (p.status === "done" || p.status === "error") {
    parts.push(t("costUsage", { amount: money(c.usage_based_usd ?? 0) }));
    if (c.uncertain) parts.push(t("costUncertain", { amount: money(c.charged_to_budget_usd) }));
  } else {
    parts.push(t("podcastUpTo", { amount: money(c.estimated_max_usd) }));
  }
  parts.push(c.provider_reported_usd != null ? t("costReported", { amount: money(c.provider_reported_usd) }) : t("costNotReported"));
  return <span className="muted small-text podcast-cost">{parts.join(" · ")}</span>;
}
