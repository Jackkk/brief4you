import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { podcastSchedulesApi, rssFeedsApi } from "../api";
import { useI18n } from "../i18n";
import { VioletArtisan } from "./MicroDelight";
import {
  PODCAST_LANGUAGES,
  type PodcastLanguage,
  type PodcastProvider,
  type PodcastSchedule,
  type PodcastStyle,
  type Project,
  type RssFeed,
} from "../types";

interface Props {
  projects: Project[];
  autoOpen?: boolean;
  refreshKey?: number;
  onPodcastTriggered: () => Promise<unknown> | void;
  onError: (err: unknown) => void;
}

type SourceMode = "all_feeds" | "selected_feeds" | "by_project";

const WEEKDAYS_EN = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const WEEKDAYS_FR = ["Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim"];

const detectTimezone = () => {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
  } catch {
    return "UTC";
  }
};

function inferSourceMode(s: PodcastSchedule): SourceMode {
  if (s.feed_ids && s.feed_ids.length > 0) return "selected_feeds";
  if (s.day_mode === "per_day" || s.grouping_mode === "per_project" || (s.project_ids && s.project_ids.length > 0)) {
    return "by_project";
  }
  return "all_feeds";
}

function makeEmptyDraft(lang: PodcastLanguage, feeds: RssFeed[], planAllowed: boolean): PodcastSchedule {
  return {
    id: null,
    name: "",
    exists: false,
    enabled: planAllowed,
    plan_allowed: planAllowed,
    timezone: detectTimezone(),
    times: ["07:30"],
    grouping_mode: "global",
    day_mode: "same_every_day",
    active_days: [0, 1, 2, 3, 4, 5, 6],
    project_ids: [],
    feed_ids: feeds.filter((f) => f.enabled).map((f) => f.id),
    day_projects: {},
    provider: "google",
    style: "two_hosts",
    duration_minutes: 10,
    language: lang,
    priority_prompt: "",
    min_post_words: 80,
    max_posts_per_episode: 8,
    last_slot_ran: null,
    last_run_at: null,
  };
}

function formatDays(days: number[], fr: boolean): string {
  const sorted = [...new Set(days)].sort();
  if (sorted.length === 7) return fr ? "Tous les jours" : "Every day";
  if (sorted.length === 5 && sorted.every((d, i) => d === i)) return fr ? "Lun – Ven" : "Mon – Fri";
  if (sorted.length === 2 && sorted[0] === 5 && sorted[1] === 6) return fr ? "Week-end" : "Weekends";
  if (sorted.length === 0) return fr ? "Aucun jour" : "No days";
  const names = fr ? WEEKDAYS_FR : WEEKDAYS_EN;
  return sorted.map((d) => names[d]).join(", ");
}

function formatLastRun(iso: string | null, fr: boolean): string {
  if (!iso) return fr ? "Pas encore exécuté" : "Not yet run";
  try {
    const dt = new Date(iso);
    return new Intl.DateTimeFormat(fr ? "fr-FR" : "en-US", {
      dateStyle: "medium",
      timeStyle: "short",
    }).format(dt);
  } catch {
    return iso;
  }
}

/* Crisp inline stroke SVGs matching Brief4you design system */
const IconPlay = () => (
  <svg width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
    <path d="M8 5.14v14l11-7-11-7z" />
  </svg>
);

const IconEdit = () => (
  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M12 20h9" />
    <path d="M16.5 3.5a2.12 2.12 0 1 1 3 3L7 19l-4 1 1-4Z" />
  </svg>
);

const IconTrash = () => (
  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M3 6h18" />
    <path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6" />
    <path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2" />
  </svg>
);

const IconClose = () => (
  <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" aria-hidden="true">
    <path d="M18 6 6 18M6 6l12 12" />
  </svg>
);

const IconPlus = () => (
  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.1" strokeLinecap="round" aria-hidden="true">
    <path d="M12 5v14M5 12h14" />
  </svg>
);

const IconClock = () => (
  <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <circle cx="12" cy="12" r="9" />
    <path d="M12 7v5l3 2" />
  </svg>
);

const IconChevron = () => (
  <svg className="sched-chevron" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="m6 9 6 6 6-6" />
  </svg>
);

export default function PodcastScheduleCard({
  projects,
  refreshKey = 0,
  onPodcastTriggered,
  onError,
}: Props) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const dayNames = fr ? WEEKDAYS_FR : WEEKDAYS_EN;

  const [schedules, setSchedules] = useState<PodcastSchedule[]>([]);
  const [feeds, setFeeds] = useState<RssFeed[]>([]);
  const [loading, setLoading] = useState(true);
  const [editingId, setEditingId] = useState<number | "new" | null>(null);
  const [draft, setDraft] = useState<PodcastSchedule | null>(null);
  const [sourceMode, setSourceMode] = useState<SourceMode>("selected_feeds");
  const [confirmDelete, setConfirmDelete] = useState<PodcastSchedule | null>(null);
  const [newTime, setNewTime] = useState("18:30");
  const [saving, setSaving] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [runningId, setRunningId] = useState<number | null>(null);
  const [feedback, setFeedback] = useState<{ id: number | "global"; text: string; tone: "ok" | "info" } | null>(null);
  const editingRef = useRef(editingId);
  editingRef.current = editingId;

  const showFeedback = useCallback((id: number | "global", text: string, tone: "ok" | "info" = "ok") => {
    setFeedback({ id, text, tone });
    window.setTimeout(() => {
      setFeedback((curr) => (curr?.id === id && curr?.text === text ? null : curr));
    }, 3200);
  }, []);

  const load = useCallback(
    async (silent = false) => {
      if (!silent) setLoading(true);
      try {
        const [list, f] = await Promise.all([podcastSchedulesApi.list(), rssFeedsApi.list()]);
        setSchedules(
          list.map((s) => ({
            ...s,
            feed_ids: s.feed_ids ?? [],
            project_ids: s.project_ids ?? [],
            day_projects: s.day_projects ?? {},
          })),
        );
        setFeeds(f);
      } catch (err) {
        if (!silent) onError(err);
      } finally {
        if (!silent) setLoading(false);
      }
    },
    [onError],
  );

  useEffect(() => {
    void load(false);
  }, [load]);

  useEffect(() => {
    if (refreshKey > 0) void load(true);
  }, [refreshKey, load]);

  const feedMap = useMemo(() => new Map(feeds.map((f) => [f.id, f])), [feeds]);
  const projectMap = useMemo(() => new Map(projects.map((p) => [p.id, p])), [projects]);
  const planAllowed = schedules[0]?.plan_allowed ?? true;

  const startCreate = () => {
    const empty = makeEmptyDraft(fr ? "fr" : "en", feeds, planAllowed);
    setDraft(empty);
    setSourceMode(feeds.length > 0 ? "selected_feeds" : "all_feeds");
    setEditingId("new");
    setFeedback(null);
  };

  const startEdit = (s: PodcastSchedule) => {
    if (s.id == null) return;
    setDraft({
      ...s,
      feed_ids: s.feed_ids ?? [],
      project_ids: s.project_ids ?? [],
      day_projects: s.day_projects ?? {},
    });
    setSourceMode(inferSourceMode(s));
    setEditingId(s.id);
    setFeedback(null);
  };

  const cancelEditing = () => {
    setDraft(null);
    setEditingId(null);
  };

  /* Optimistic active/paused toggle per schedule */
  const toggleEnabledQuick = async (s: PodcastSchedule) => {
    if (s.id == null || !s.plan_allowed) return;
    const prev = schedules;
    const nextEnabled = !s.enabled;
    setSchedules((all) => all.map((x) => (x.id === s.id ? { ...x, enabled: nextEnabled } : x)));
    try {
      const updated = await podcastSchedulesApi.update(s.id, { enabled: nextEnabled });
      setSchedules((all) => all.map((x) => (x.id === s.id ? updated : x)));
      showFeedback(
        s.id,
        updated.enabled
          ? fr
            ? "Planification activée"
            : "Schedule activated"
          : fr
            ? "Planification en pause"
            : "Schedule paused",
      );
    } catch (err) {
      setSchedules(prev);
      onError(err);
    }
  };

  const handleSave = async (e: FormEvent) => {
    e.preventDefault();
    if (!draft) return;
    setSaving(true);

    const payload: Partial<PodcastSchedule> = {
      name: (draft.name ?? "").trim(),
      enabled: draft.enabled,
      timezone: draft.timezone,
      times: draft.times,
      provider: draft.provider,
      style: draft.style,
      duration_minutes: draft.duration_minutes,
      language: draft.language,
      priority_prompt: draft.priority_prompt,
      min_post_words: draft.min_post_words,
      max_posts_per_episode: draft.max_posts_per_episode,
    };

    if (sourceMode === "all_feeds") {
      payload.feed_ids = [];
      payload.project_ids = [];
      payload.day_mode = "same_every_day";
      payload.grouping_mode = "global";
      payload.active_days = draft.active_days;
    } else if (sourceMode === "selected_feeds") {
      payload.feed_ids = draft.feed_ids;
      payload.project_ids = [];
      payload.day_mode = "same_every_day";
      payload.grouping_mode = "global";
      payload.active_days = draft.active_days;
    } else {
      payload.feed_ids = [];
      payload.project_ids = draft.project_ids;
      payload.day_mode = draft.day_mode;
      payload.grouping_mode = draft.grouping_mode;
      payload.active_days = draft.active_days;
      payload.day_projects = draft.day_projects;
    }

    try {
      if (editingId === "new") {
        const created = await podcastSchedulesApi.create(payload);
        setSchedules((all) => [...all, created]);
        setEditingId(null);
        setDraft(null);
        if (created.id != null) showFeedback(created.id, fr ? "Planification créée" : "Schedule created");
      } else if (editingId != null) {
        const updated = await podcastSchedulesApi.update(editingId, payload);
        setSchedules((all) => all.map((x) => (x.id === editingId ? updated : x)));
        setEditingId(null);
        setDraft(null);
        showFeedback(editingId, fr ? "Planification enregistrée" : "Schedule saved");
      }
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  const handleDelete = async () => {
    if (!confirmDelete || confirmDelete.id == null) return;
    const targetId = confirmDelete.id;
    setDeleting(true);
    try {
      await podcastSchedulesApi.remove(targetId);
      setSchedules((all) => all.filter((x) => x.id !== targetId));
      setConfirmDelete(null);
      if (editingId === targetId) {
        setEditingId(null);
        setDraft(null);
      }
      showFeedback("global", fr ? "Planification supprimée" : "Schedule deleted", "info");
    } catch (err) {
      onError(err);
    } finally {
      setDeleting(false);
    }
  };

  const handleRunNow = async (s: PodcastSchedule) => {
    if (s.id == null) return;
    setRunningId(s.id);
    try {
      const res = await podcastSchedulesApi.runNow(s.id);
      if (res.created_podcast_ids.length > 0) {
        showFeedback(s.id, fr ? "Briefing audio lancé" : "Audio briefing started");
        await onPodcastTriggered();
      } else {
        showFeedback(
          s.id,
          fr ? "Aucun nouvel article éligible pour le moment." : "No new eligible RSS posts right now.",
          "info",
        );
      }
      void load(true);
    } catch (err) {
      onError(err);
    } finally {
      setRunningId(null);
    }
  };

  const changeFeedPriority = async (feed: RssFeed, weight: number) => {
    const prevWeight = feed.priority_weight;
    setFeeds((prev) => prev.map((f) => (f.id === feed.id ? { ...f, priority_weight: weight } : f)));
    try {
      const updated = await rssFeedsApi.update(feed.id, { priority_weight: weight });
      setFeeds((prev) => prev.map((f) => (f.id === feed.id ? updated : f)));
    } catch (err) {
      setFeeds((prev) => prev.map((f) => (f.id === feed.id ? { ...f, priority_weight: prevWeight } : f)));
      onError(err);
    }
  };

  const toggleDay = (d: number) => {
    if (!draft) return;
    const next = draft.active_days.includes(d)
      ? draft.active_days.filter((x) => x !== d)
      : [...draft.active_days, d].sort();
    setDraft({ ...draft, active_days: next });
  };

  const toggleFeed = (fid: number) => {
    if (!draft) return;
    const curr = draft.feed_ids ?? [];
    const next = curr.includes(fid) ? curr.filter((x) => x !== fid) : [...curr, fid];
    setDraft({ ...draft, feed_ids: next });
  };

  const toggleProject = (pid: number) => {
    if (!draft) return;
    const next = draft.project_ids.includes(pid)
      ? draft.project_ids.filter((x) => x !== pid)
      : [...draft.project_ids, pid];
    setDraft({ ...draft, project_ids: next });
  };

  const toggleDayProject = (day: number, pid: number) => {
    if (!draft) return;
    const key = String(day);
    const curr = draft.day_projects[key] ?? [];
    const next = curr.includes(pid) ? curr.filter((x) => x !== pid) : [...curr, pid];
    setDraft({ ...draft, day_projects: { ...draft.day_projects, [key]: next } });
  };

  const addTimeSlot = () => {
    if (!draft || !newTime || draft.times.includes(newTime) || draft.times.length >= 4) return;
    setDraft({ ...draft, times: [...draft.times, newTime].sort() });
  };

  const removeTimeSlot = (slot: string) => {
    if (!draft || draft.times.length <= 1) return;
    setDraft({ ...draft, times: draft.times.filter((t) => t !== slot) });
  };

  if (loading && schedules.length === 0) {
    return (
      <section className="card sched-shell">
        <p className="muted small-text" style={{ margin: 0 }}>
          {fr ? "Chargement des planifications…" : "Loading schedules…"}
        </p>
      </section>
    );
  }

  return (
    <div className="sched-wrapper">
      {/* Top toolbar when at least one schedule exists */}
      {schedules.length > 0 && (
        <div className="sched-toolbar">
          <div>
            <h3 className="sched-title" style={{ margin: 0 }}>
              {fr
                ? `Planifications automatiques (${schedules.length})`
                : `Automated schedules (${schedules.length})`}
            </h3>
            <p className="muted small-text" style={{ margin: "2px 0 0" }}>
              {fr
                ? "Chaque planification a ses propres horaires, flux RSS et format audio."
                : "Each schedule runs independently with its own times, RSS feeds, and audio format."}
            </p>
          </div>
          {editingId === null && (
            <button
              type="button"
              className="small"
              disabled={!planAllowed}
              data-tip={fr ? "Créer une nouvelle planification indépendante" : "Create another independent schedule"}
              onClick={startCreate}
            >
              <IconPlus />
              <span>{fr ? "Nouvelle planification" : "New schedule"}</span>
            </button>
          )}
        </div>
      )}

      {feedback?.id === "global" && (
        <span className={feedback.tone === "ok" ? "sched-feedback ok" : "sched-feedback"}>{feedback.text}</span>
      )}

      {/* ---------- EMPTY STATE ---------- */}
      {schedules.length === 0 && editingId === null && (
        <section className="card sched-shell">
          <div className="sched-empty">
            <div className="sched-empty-icon" aria-hidden="true">
              <IconClock />
            </div>
            <h3 className="sched-title" style={{ margin: 0 }}>
              {fr ? "Podcasts automatiques" : "Automated podcasts"}
            </h3>
            <p className="muted small-text sched-empty-desc">
              {fr
                ? "Créez une ou plusieurs planifications (ex. « YouTube IA » le soir, « News » le matin), chacune avec ses propres flux RSS et horaires."
                : "Create one or more schedules (e.g. “AI YouTube” in the evening, “News” every morning), each with its own RSS feeds and delivery times."}
            </p>
            {!planAllowed ? (
              <p className="notice" style={{ margin: "4px 0 0" }}>
                {fr
                  ? "La génération automatique n'est pas activée pour votre offre actuelle."
                  : "Automated podcast schedules are not enabled for your current plan."}
              </p>
            ) : (
              <button
                type="button"
                data-tip={fr ? "Configurer une première planification" : "Create your first schedule"}
                onClick={startCreate}
              >
                <IconPlus />
                <span>{fr ? "Créer une planification" : "Create a schedule"}</span>
              </button>
            )}
          </div>
        </section>
      )}

      {/* ---------- EDITOR (new or existing) ---------- */}
      {editingId !== null && draft && (
        <section className="card sched-shell">
          <form className="sched-editor" onSubmit={(e) => void handleSave(e)}>
            <div className="sched-head">
              <div>
                <h3 className="sched-title" style={{ margin: 0 }}>
                  {editingId === "new"
                    ? fr
                      ? "Nouvelle planification"
                      : "New schedule"
                    : fr
                      ? "Modifier la planification"
                      : "Edit schedule"}
                </h3>
                <p className="muted small-text" style={{ margin: "4px 0 0" }}>
                  {fr
                    ? "Donnez-lui un nom, définissez ses horaires, choisissez ses flux RSS et son format audio."
                    : "Name it, set delivery times, select its RSS feeds, and pick the audio format."}
                </p>
              </div>
              <button
                type="button"
                className="secondary small"
                data-tip={fr ? "Annuler les modifications" : "Discard changes"}
                onClick={cancelEditing}
              >
                {fr ? "Annuler" : "Cancel"}
              </button>
            </div>

            {/* Name */}
            <div className="sched-section">
              <label className="sched-field">
                <span className="sched-label">{fr ? "Nom de la planification" : "Schedule name"}</span>
                <input
                  type="text"
                  maxLength={120}
                  value={draft.name ?? ""}
                  onChange={(e) => setDraft({ ...draft, name: e.target.value })}
                  placeholder={fr ? "Ex. : YouTube IA, News du matin…" : "e.g. AI YouTube, Morning News…"}
                  autoFocus={editingId === "new"}
                />
              </label>
            </div>

            {/* Section 1: Cadence */}
            <div className="sched-section">
              <h4 className="sched-section-title">{fr ? "Rythme" : "Cadence"}</h4>

              <div className="sched-field">
                <span className="sched-label">{fr ? "Heures de génération" : "Delivery times"}</span>
                <div className="row" style={{ gap: 8, flexWrap: "wrap", alignItems: "center" }}>
                  {draft.times.map((slot) => (
                    <span key={slot} className="sched-time-pill tabular">
                      <span>{slot}</span>
                      {draft.times.length > 1 && (
                        <button
                          type="button"
                          className="sched-pill-remove"
                          aria-label={fr ? `Retirer ${slot}` : `Remove ${slot}`}
                          data-tip={fr ? "Retirer cet horaire" : "Remove this time"}
                          onClick={() => removeTimeSlot(slot)}
                        >
                          <IconClose />
                        </button>
                      )}
                    </span>
                  ))}
                  <div className="row" style={{ gap: 6, alignItems: "center" }}>
                    <input
                      type="time"
                      value={newTime}
                      onChange={(e) => setNewTime(e.target.value)}
                      aria-label={fr ? "Nouvel horaire" : "New time"}
                      className="sched-time-input tabular"
                    />
                    <button
                      type="button"
                      className="secondary small"
                      disabled={draft.times.length >= 4 || draft.times.includes(newTime)}
                      data-tip={fr ? "Ajouter un horaire (max 4)" : "Add delivery time (max 4)"}
                      onClick={addTimeSlot}
                    >
                      <IconPlus />
                      <span>{fr ? "Ajouter" : "Add"}</span>
                    </button>
                  </div>
                </div>
              </div>

              <div className="sched-two-col">
                {sourceMode !== "by_project" || draft.day_mode === "same_every_day" ? (
                  <div className="sched-field">
                    <span className="sched-label">{fr ? "Jours actifs" : "Active days"}</span>
                    <div className="sched-day-strip">
                      {dayNames.map((label, idx) => {
                        const active = draft.active_days.includes(idx);
                        return (
                          <button
                            key={idx}
                            type="button"
                            aria-pressed={active}
                            data-tip={label}
                            className={active ? "sched-day-chip active" : "sched-day-chip"}
                            onClick={() => toggleDay(idx)}
                          >
                            {label}
                          </button>
                        );
                      })}
                    </div>
                  </div>
                ) : (
                  <div className="sched-field">
                    <span className="sched-label">{fr ? "Jours actifs" : "Active days"}</span>
                    <span className="muted small-text">
                      {fr ? "Définis par la grille des projets ci-dessous." : "Controlled by the per-day project grid below."}
                    </span>
                  </div>
                )}

                <label className="sched-field">
                  <span className="sched-label">{fr ? "Fuseau horaire" : "Timezone"}</span>
                  <div className="row" style={{ gap: 6 }}>
                    <input
                      type="text"
                      value={draft.timezone}
                      onChange={(e) => setDraft({ ...draft, timezone: e.target.value })}
                    />
                    <button
                      type="button"
                      className="secondary small"
                      data-tip={fr ? "Utiliser le fuseau horaire du navigateur" : "Use your browser timezone"}
                      onClick={() => setDraft({ ...draft, timezone: detectTimezone() })}
                    >
                      {fr ? "Détecter" : "Detect"}
                    </button>
                  </div>
                </label>
              </div>
            </div>

            {/* Section 2: Sources */}
            <div className="sched-section">
              <div className="sched-section-head">
                <h4 className="sched-section-title" style={{ margin: 0 }}>
                  {fr ? "Sources" : "Sources"}
                </h4>
                <div className="sched-seg" role="tablist" aria-label={fr ? "Mode de sélection des sources" : "Source selection mode"}>
                  <button
                    type="button"
                    role="tab"
                    aria-selected={sourceMode === "all_feeds"}
                    className={sourceMode === "all_feeds" ? "sched-seg-btn active" : "sched-seg-btn"}
                    data-tip={fr ? "Inclure automatiquement tous vos flux RSS actifs" : "Automatically include all enabled RSS feeds"}
                    onClick={() => setSourceMode("all_feeds")}
                  >
                    {fr ? "Tous les flux" : "All feeds"}
                  </button>
                  <button
                    type="button"
                    role="tab"
                    aria-selected={sourceMode === "selected_feeds"}
                    className={sourceMode === "selected_feeds" ? "sched-seg-btn active" : "sched-seg-btn"}
                    data-tip={fr ? "Choisir précisément quels flux RSS utiliser" : "Pick exact RSS feeds to include"}
                    onClick={() => {
                      setSourceMode("selected_feeds");
                      if ((draft.feed_ids ?? []).length === 0 && feeds.length > 0) {
                        setDraft({ ...draft, feed_ids: feeds.filter((f) => f.enabled).map((f) => f.id) });
                      }
                    }}
                  >
                    {fr ? "Flux choisis" : "Selected feeds"}
                  </button>
                  <button
                    type="button"
                    role="tab"
                    aria-selected={sourceMode === "by_project"}
                    className={sourceMode === "by_project" ? "sched-seg-btn active" : "sched-seg-btn"}
                    data-tip={fr ? "Regrouper et filtrer par projet" : "Group and filter by project"}
                    onClick={() => setSourceMode("by_project")}
                  >
                    {fr ? "Par projet" : "By project"}
                  </button>
                </div>
              </div>

              {sourceMode === "all_feeds" && (
                <p className="muted small-text" style={{ margin: 0 }}>
                  {feeds.length > 0
                    ? fr
                      ? `Les ${feeds.filter((f) => f.enabled).length} flux RSS actifs seront inclus automatiquement.`
                      : `All ${feeds.filter((f) => f.enabled).length} enabled RSS feeds will be included automatically.`
                    : fr
                      ? "Vous n'avez pas encore de flux RSS abonné. Ajoutez-en depuis l'onglet Flux."
                      : "You don't have any RSS feeds yet. Add some from the Feeds tab."}
                </p>
              )}

              {sourceMode === "selected_feeds" && (
                <div>
                  {feeds.length === 0 ? (
                    <p className="muted small-text" style={{ margin: 0 }}>
                      {fr
                        ? "Aucun flux RSS disponible. Abonnez-vous à un flux ou une chaîne YouTube dans l'onglet Flux."
                        : "No RSS feeds available yet. Subscribe to a site or YouTube channel in the Feeds tab."}
                    </p>
                  ) : (
                    <>
                      <div className="sched-list-bar">
                        <span className="muted small-text tabular">
                          {fr
                            ? `${draft.feed_ids.length} / ${feeds.length} sélectionné${draft.feed_ids.length > 1 ? "s" : ""}`
                            : `${draft.feed_ids.length} / ${feeds.length} selected`}
                        </span>
                        <div className="row" style={{ gap: 10 }}>
                          <button
                            type="button"
                            className="sched-link-btn"
                            data-tip={fr ? "Cocher tous les flux disponibles" : "Select all available feeds"}
                            onClick={() => setDraft({ ...draft, feed_ids: feeds.map((f) => f.id) })}
                          >
                            {fr ? "Tout sélectionner" : "Select all"}
                          </button>
                          <button
                            type="button"
                            className="sched-link-btn"
                            data-tip={fr ? "Décocher tous les flux" : "Clear feed selection"}
                            onClick={() => setDraft({ ...draft, feed_ids: [] })}
                          >
                            {fr ? "Aucun" : "Clear"}
                          </button>
                        </div>
                      </div>

                      <div className="sched-feed-list" role="group" aria-label={fr ? "Flux RSS disponibles" : "Available RSS feeds"}>
                        {feeds.map((f) => {
                          const checked = draft.feed_ids.includes(f.id);
                          return (
                            <div key={f.id} className={checked ? "sched-feed-row selected" : "sched-feed-row"}>
                              <label className="sched-feed-check">
                                <input type="checkbox" checked={checked} onChange={() => toggleFeed(f.id)} />
                                <span className="sched-feed-name">{f.title}</span>
                                <span className="sched-feed-kind">{f.kind === "youtube" ? "YouTube" : "RSS"}</span>
                                {!f.enabled && (
                                  <span className="muted small-text">({fr ? "inactif" : "paused"})</span>
                                )}
                              </label>
                              <select
                                aria-label={fr ? `Priorité de ${f.title}` : `Priority for ${f.title}`}
                                value={f.priority_weight}
                                onChange={(e) => void changeFeedPriority(f, Number(e.target.value))}
                                className="sched-priority-select"
                              >
                                <option value={1}>{fr ? "Basse" : "Low"}</option>
                                <option value={2}>{fr ? "Normale" : "Normal"}</option>
                                <option value={3}>{fr ? "Haute" : "High"}</option>
                              </select>
                            </div>
                          );
                        })}
                      </div>
                    </>
                  )}
                </div>
              )}

              {sourceMode === "by_project" && (
                <div style={{ display: "grid", gap: 12 }}>
                  <div className="row" style={{ gap: 16, flexWrap: "wrap" }}>
                    <label className="checkbox-inline">
                      <input
                        type="radio"
                        name="grouping_mode"
                        checked={draft.grouping_mode === "global"}
                        onChange={() => setDraft({ ...draft, grouping_mode: "global" })}
                      />
                      <span>{fr ? "Un épisode global" : "Single global episode"}</span>
                    </label>
                    <label className="checkbox-inline">
                      <input
                        type="radio"
                        name="grouping_mode"
                        checked={draft.grouping_mode === "per_project"}
                        onChange={() => setDraft({ ...draft, grouping_mode: "per_project" })}
                      />
                      <span>{fr ? "Un épisode par projet" : "One episode per project"}</span>
                    </label>
                  </div>

                  <div className="row" style={{ gap: 16, flexWrap: "wrap" }}>
                    <label className="checkbox-inline">
                      <input
                        type="radio"
                        name="day_mode"
                        checked={draft.day_mode === "same_every_day"}
                        onChange={() => setDraft({ ...draft, day_mode: "same_every_day" })}
                      />
                      <span>{fr ? "Mêmes projets sur les jours cochés" : "Same projects on selected days"}</span>
                    </label>
                    <label className="checkbox-inline">
                      <input
                        type="radio"
                        name="day_mode"
                        checked={draft.day_mode === "per_day"}
                        onChange={() => setDraft({ ...draft, day_mode: "per_day" })}
                      />
                      <span>{fr ? "Projets spécifiques par jour" : "Specific projects per day"}</span>
                    </label>
                  </div>

                  {projects.length === 0 ? (
                    <p className="muted small-text" style={{ margin: 0 }}>
                      {fr ? "Créez d'abord un projet ou utilisez « Flux choisis »." : "Create a project first, or switch to Selected feeds."}
                    </p>
                  ) : draft.day_mode === "same_every_day" ? (
                    <div className="row" style={{ gap: 12, flexWrap: "wrap" }}>
                      {projects.map((p) => (
                        <label key={p.id} className="checkbox-inline">
                          <input
                            type="checkbox"
                            checked={draft.project_ids.includes(p.id)}
                            onChange={() => toggleProject(p.id)}
                          />
                          <span>{p.name}</span>
                        </label>
                      ))}
                      {draft.project_ids.length === 0 && (
                        <span className="muted small-text">
                          {fr ? "(aucun coché = tous les projets avec flux RSS)" : "(none selected = all projects with RSS feeds)"}
                        </span>
                      )}
                    </div>
                  ) : (
                    <div className="sched-per-day">
                      {dayNames.map((label, idx) => {
                        const chosen = draft.day_projects[String(idx)] ?? [];
                        return (
                          <div key={idx} className="sched-per-day-row">
                            <strong className="sched-per-day-name">{label}</strong>
                            <div className="row" style={{ gap: 10, flexWrap: "wrap" }}>
                              {projects.map((p) => (
                                <label key={p.id} className="checkbox-inline">
                                  <input
                                    type="checkbox"
                                    checked={chosen.includes(p.id)}
                                    onChange={() => toggleDayProject(idx, p.id)}
                                  />
                                  <span>{p.name}</span>
                                </label>
                              ))}
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  )}
                </div>
              )}
            </div>

            {/* Section 3: Audio format */}
            <div className="sched-section">
              <h4 className="sched-section-title">{fr ? "Format audio" : "Audio format"}</h4>
              <div className="sched-audio-grid">
                <label className="sched-field">
                  <span className="sched-label">{fr ? "Langue" : "Language"}</span>
                  <select
                    value={draft.language ?? (fr ? "fr" : "en")}
                    onChange={(e) => setDraft({ ...draft, language: e.target.value as PodcastLanguage })}
                  >
                    {PODCAST_LANGUAGES.map((l) => (
                      <option key={l.code} value={l.code}>
                        {fr ? l.labelFr : l.labelEn}
                      </option>
                    ))}
                  </select>
                </label>

                <label className="sched-field">
                  <span className="sched-label">{fr ? "Durée" : "Duration"}</span>
                  <select
                    value={draft.duration_minutes}
                    onChange={(e) => setDraft({ ...draft, duration_minutes: Number(e.target.value) as 5 | 10 | 15 | 20 })}
                  >
                    <option value={5}>5 min</option>
                    <option value={10}>10 min</option>
                    <option value={15}>15 min</option>
                    <option value={20}>20 min</option>
                  </select>
                </label>

                <label className="sched-field">
                  <span className="sched-label">{fr ? "Voix" : "Voices"}</span>
                  <select
                    value={draft.style}
                    onChange={(e) => setDraft({ ...draft, style: e.target.value as PodcastStyle })}
                  >
                    <option value="two_hosts">{fr ? "Duo (2 animateurs)" : "Two hosts"}</option>
                    <option value="narrator">{fr ? "Narrateur solo" : "Single narrator"}</option>
                  </select>
                </label>

                <label className="sched-field">
                  <span className="sched-label">{fr ? "Moteur TTS" : "Audio engine"}</span>
                  <select
                    value={draft.provider}
                    onChange={(e) => setDraft({ ...draft, provider: e.target.value as PodcastProvider })}
                  >
                    <option value="google">Google Gemini TTS</option>
                    <option value="fish">Fish Audio</option>
                  </select>
                </label>
              </div>
            </div>

            {/* Section 4: Progressive disclosure for advanced filtering */}
            <details className="sched-advanced">
              <summary>
                <span>{fr ? "Options avancées & priorisation IA" : "Advanced filtering & AI prioritization"}</span>
                <IconChevron />
              </summary>
              <div className="sched-advanced-body">
                <div className="sched-two-col">
                  <label className="sched-field">
                    <span className="sched-label">{fr ? "Ignorer les articles trop courts (< mots)" : "Skip short posts (< words)"}</span>
                    <input
                      type="number"
                      min={10}
                      max={1000}
                      value={draft.min_post_words}
                      onChange={(e) => setDraft({ ...draft, min_post_words: Number(e.target.value) || 80 })}
                    />
                  </label>
                  <label className="sched-field">
                    <span className="sched-label">{fr ? "Max sujets par épisode" : "Max stories per episode"}</span>
                    <input
                      type="number"
                      min={1}
                      max={20}
                      value={draft.max_posts_per_episode}
                      onChange={(e) => setDraft({ ...draft, max_posts_per_episode: Number(e.target.value) || 8 })}
                    />
                  </label>
                </div>
                <label className="sched-field">
                  <span className="sched-label">
                    {fr
                      ? "Consigne de priorisation IA (appliquée aux titres)"
                      : "Custom AI prioritization prompt (applied to post headers)"}
                  </span>
                  <textarea
                    rows={3}
                    placeholder={
                      fr
                        ? "Ex : Privilégie les analyses techniques approfondies ; ignore les annonces commerciales."
                        : "E.g. Prioritize deep technical architecture posts; skip fundraising news or promos."
                    }
                    value={draft.priority_prompt}
                    onChange={(e) => setDraft({ ...draft, priority_prompt: e.target.value })}
                  />
                </label>
              </div>
            </details>

            <div className="sched-editor-footer">
              <label className="checkbox-inline">
                <input
                  type="checkbox"
                  checked={draft.enabled}
                  disabled={!planAllowed}
                  onChange={(e) => setDraft({ ...draft, enabled: e.target.checked })}
                />
                <span>{fr ? "Activer dès l'enregistrement" : "Active on save"}</span>
              </label>
              <div className="row" style={{ gap: 8, alignItems: "center" }}>
                <button
                  type="button"
                  className="secondary small"
                  data-tip={fr ? "Annuler les modifications" : "Discard changes"}
                  onClick={cancelEditing}
                >
                  {fr ? "Annuler" : "Cancel"}
                </button>
                <button
                  type="submit"
                  disabled={saving || (sourceMode === "selected_feeds" && feeds.length > 0 && draft.feed_ids.length === 0)}
                  data-tip={fr ? "Sauvegarder cette planification" : "Save this schedule"}
                >
                  {saving ? (fr ? "Enregistrement…" : "Saving…") : fr ? "Enregistrer" : "Save schedule"}
                </button>
              </div>
            </div>
          </form>
        </section>
      )}

      {/* ---------- LIST OF SAVED SCHEDULES ---------- */}
      {schedules.map((s) => {
        if (s.id == null || s.id === editingId) return null;
        const mode = inferSourceMode(s);
        const selectedFeedNames = (s.feed_ids ?? [])
          .map((id) => feedMap.get(id)?.title)
          .filter((x): x is string => Boolean(x));
        const selectedProjectNames = (s.project_ids ?? [])
          .map((id) => projectMap.get(id)?.name)
          .filter((x): x is string => Boolean(x));
        const langMeta = PODCAST_LANGUAGES.find((l) => l.code === (s.language ?? (fr ? "fr" : "en")));
        const langLabel = langMeta ? (fr ? langMeta.labelFr : langMeta.labelEn) : s.language ?? "";
        const displayName = s.name?.trim() || (fr ? "Podcast automatique" : "Automated podcast");
        const isRunning = runningId === s.id;

        return (
          <section key={s.id} className="card sched-shell">
            <div className="sched-head">
              <div className="sched-head-info">
                <div className="row" style={{ gap: 10, alignItems: "center", flexWrap: "wrap" }}>
                  <h4 className="sched-title" style={{ margin: 0 }}>
                    {displayName}
                  </h4>
                  <span className={s.enabled ? "sched-status active" : "sched-status"}>
                    {s.enabled ? (fr ? "Actif" : "Active") : fr ? "En pause" : "Paused"}
                  </span>
                </div>
                <p className="muted small-text" style={{ margin: "4px 0 0" }}>
                  {s.enabled
                    ? fr
                      ? "Génération automatique activée selon votre fuseau horaire."
                      : "Automatic briefing generation is running in your timezone."
                    : fr
                      ? "Planification conservée mais en pause."
                      : "Saved and currently paused."}
                </p>
              </div>

              <button
                type="button"
                role="switch"
                aria-checked={s.enabled}
                aria-label={fr ? `Activer ou mettre en pause ${displayName}` : `Toggle ${displayName}`}
                data-tip={s.enabled ? (fr ? "Mettre en pause" : "Pause schedule") : fr ? "Activer" : "Activate"}
                disabled={!s.plan_allowed}
                className={s.enabled ? "sched-switch on" : "sched-switch"}
                onClick={() => void toggleEnabledQuick(s)}
              >
                <span className="sched-switch-thumb" />
              </button>
            </div>

            <dl className="sched-summary-grid">
              <div className="sched-summary-item">
                <dt>{fr ? "Horaires" : "Cadence"}</dt>
                <dd>
                  <div className="sched-time-row">
                    {s.times.map((t) => (
                      <span key={t} className="sched-time-pill tabular">
                        {t}
                      </span>
                    ))}
                  </div>
                  <span className="muted small-text">
                    {s.day_mode === "per_day"
                      ? fr
                        ? "Par jour de la semaine"
                        : "Custom per day"
                      : formatDays(s.active_days, fr)}{" "}
                    · {s.timezone}
                  </span>
                </dd>
              </div>

              <div className="sched-summary-item">
                <dt>{fr ? "Sources" : "Sources"}</dt>
                <dd>
                  {mode === "selected_feeds" ? (
                    <>
                      <strong>
                        {selectedFeedNames.length > 0
                          ? fr
                            ? `${selectedFeedNames.length} flux RSS sélectionné${selectedFeedNames.length > 1 ? "s" : ""}`
                            : `${selectedFeedNames.length} selected RSS feed${selectedFeedNames.length > 1 ? "s" : ""}`
                          : fr
                            ? "Flux sélectionnés indisponibles"
                            : "Selected feeds unavailable"}
                      </strong>
                      {selectedFeedNames.length > 0 && (
                        <span className="muted small-text sched-truncate-lines">
                          {selectedFeedNames.slice(0, 4).join(", ")}
                          {selectedFeedNames.length > 4 ? ` +${selectedFeedNames.length - 4}` : ""}
                        </span>
                      )}
                    </>
                  ) : mode === "by_project" ? (
                    <>
                      <strong>
                        {s.grouping_mode === "per_project"
                          ? fr
                            ? "Un épisode par projet"
                            : "One episode per project"
                          : fr
                            ? "Projets sélectionnés"
                            : "Selected projects"}
                      </strong>
                      <span className="muted small-text sched-truncate-lines">
                        {selectedProjectNames.length > 0
                          ? selectedProjectNames.join(", ")
                          : fr
                            ? "Tous les projets avec flux RSS"
                            : "All projects with RSS feeds"}
                      </span>
                    </>
                  ) : (
                    <>
                      <strong>{fr ? "Tous les flux RSS actifs" : "All enabled RSS feeds"}</strong>
                      <span className="muted small-text">
                        {fr
                          ? `${feeds.filter((f) => f.enabled).length} flux inclus`
                          : `${feeds.filter((f) => f.enabled).length} feeds included`}
                      </span>
                    </>
                  )}
                </dd>
              </div>

              <div className="sched-summary-item">
                <dt>{fr ? "Format" : "Format"}</dt>
                <dd>
                  <strong>
                    {s.duration_minutes} min ·{" "}
                    {s.style === "two_hosts" ? (fr ? "Duo" : "Two hosts") : fr ? "Narrateur solo" : "Single narrator"}
                  </strong>
                  <span className="muted small-text">
                    {langLabel} · {s.provider === "fish" ? "Fish Audio" : "Google Gemini TTS"}
                  </span>
                </dd>
              </div>

              <div className="sched-summary-item">
                <dt>{fr ? "Dernier lancement" : "Last run"}</dt>
                <dd>
                  <strong>{formatLastRun(s.last_run_at, fr)}</strong>
                  <span className="muted small-text">
                    {fr
                      ? `Max ${s.max_posts_per_episode} sujets · ≥ ${s.min_post_words} mots`
                      : `Max ${s.max_posts_per_episode} stories · ≥ ${s.min_post_words} words`}
                  </span>
                </dd>
              </div>
            </dl>

            <div className="sched-actions-bar">
              <div className="row" style={{ gap: 8, flexWrap: "wrap", alignItems: "center" }}>
                <button
                  type="button"
                  className="small"
                  style={isRunning ? { cursor: "wait" } : undefined}
                  disabled={isRunning || !s.plan_allowed}
                  data-tip={fr ? "Lancer immédiatement cette planification" : "Run this schedule right now"}
                  onClick={() => void handleRunNow(s)}
                >
                  <IconPlay />
                  <span>{isRunning ? (fr ? "Lancement…" : "Starting…") : fr ? "Générer maintenant" : "Run now"}</span>
                </button>
                <button
                  type="button"
                  className="secondary small"
                  disabled={isRunning}
                  data-tip={fr ? "Modifier cette planification" : "Edit this schedule"}
                  onClick={() => startEdit(s)}
                >
                  <IconEdit />
                  <span>{fr ? "Modifier" : "Edit"}</span>
                </button>
                {isRunning && (
                  <span
                    role="status"
                    style={{
                      display: "inline-flex",
                      alignItems: "center",
                      gap: 8,
                      fontSize: "0.84rem",
                      color: "var(--muted)",
                    }}
                  >
                    <VioletArtisan work="digging" size={32} />
                    <span>
                      {fr
                        ? "Vérification des nouveautés & récupération des transcriptions…"
                        : "Checking latest posts & fetching transcripts…"}
                    </span>
                  </span>
                )}
                {!isRunning && feedback?.id === s.id && (
                  <span className={feedback.tone === "ok" ? "sched-feedback ok" : "sched-feedback"}>
                    {feedback.text}
                  </span>
                )}
              </div>

              <button
                type="button"
                className="sched-delete-btn small"
                data-tip={fr ? "Supprimer cette planification" : "Delete this schedule"}
                onClick={() => setConfirmDelete(s)}
              >
                <IconTrash />
                <span>{fr ? "Supprimer" : "Delete"}</span>
              </button>
            </div>
          </section>
        );
      })}

      {/* ---------- IN-APP DELETE CONFIRMATION DIALOG ---------- */}
      {confirmDelete && (
        <div
          className="modal-backdrop"
          role="alertdialog"
          aria-modal="true"
          aria-labelledby="sched-del-title"
          onClick={() => !deleting && setConfirmDelete(null)}
        >
          <div className="modal card sched-confirm" onClick={(e) => e.stopPropagation()}>
            <h3 id="sched-del-title" style={{ margin: 0 }}>
              {fr
                ? `Supprimer « ${confirmDelete.name?.trim() || "Podcast automatique"} » ?`
                : `Delete “${confirmDelete.name?.trim() || "Automated podcast"}”?`}
            </h3>
            <p className="muted small-text" style={{ margin: "8px 0 18px" }}>
              {fr
                ? "Les générations automatiques de cette planification seront arrêtées. Vos épisodes déjà créés et vos flux RSS resteront intacts."
                : "Automatic generation for this schedule will stop. Your existing episodes and RSS feeds will not be deleted."}
            </p>
            <div className="row" style={{ justifyContent: "flex-end", gap: 8 }}>
              <button type="button" className="secondary small" disabled={deleting} onClick={() => setConfirmDelete(null)}>
                {fr ? "Annuler" : "Cancel"}
              </button>
              <button type="button" className="danger small" disabled={deleting} onClick={() => void handleDelete()}>
                {deleting ? (fr ? "Suppression…" : "Deleting…") : fr ? "Supprimer" : "Delete"}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
