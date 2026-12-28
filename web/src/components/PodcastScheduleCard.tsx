import { useCallback, useEffect, useState, type FormEvent } from "react";
import { podcastScheduleApi, rssFeedsApi } from "../api";
import { useI18n } from "../i18n";
import { PODCAST_LANGUAGES, type PodcastLanguage, type PodcastProvider, type PodcastSchedule, type PodcastStyle, type Project, type RssFeed } from "../types";

interface Props {
  projects: Project[];
  autoOpen?: boolean;
  onPodcastTriggered: () => Promise<unknown> | void;
  onError: (err: unknown) => void;
}

const WEEKDAYS_EN = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const WEEKDAYS_FR = ["Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim"];

const detectTimezone = () => {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
  } catch {
    return "UTC";
  }
};

export default function PodcastScheduleCard({ projects, autoOpen = false, onPodcastTriggered, onError }: Props) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [expanded, setExpanded] = useState(autoOpen);
  const [sched, setSched] = useState<PodcastSchedule | null>(null);
  const [feeds, setFeeds] = useState<RssFeed[]>([]);
  const [newTime, setNewTime] = useState("18:30");
  const [saving, setSaving] = useState(false);
  const [running, setRunning] = useState(false);
  const [savedMsg, setSavedMsg] = useState<string | null>(null);

  useEffect(() => {
    if (autoOpen) setExpanded(true);
  }, [autoOpen]);

  const load = useCallback(async () => {
    try {
      const [s, f] = await Promise.all([podcastScheduleApi.get(), rssFeedsApi.list()]);
      const browserTz = detectTimezone();
      if (s.timezone === "UTC" && browserTz !== "UTC" && !s.last_run_at) {
        s.timezone = browserTz;
      }
      setSched(s);
      setFeeds(f);
    } catch (err) {
      onError(err);
    }
  }, [onError]);

  useEffect(() => {
    void load();
  }, [load]);

  if (!sched) return null;

  const dayNames = fr ? WEEKDAYS_FR : WEEKDAYS_EN;

  const toggleDay = (d: number) => {
    const next = sched.active_days.includes(d)
      ? sched.active_days.filter((x) => x !== d)
      : [...sched.active_days, d].sort();
    setSched({ ...sched, active_days: next });
  };

  const toggleProject = (pid: number) => {
    const next = sched.project_ids.includes(pid)
      ? sched.project_ids.filter((x) => x !== pid)
      : [...sched.project_ids, pid];
    setSched({ ...sched, project_ids: next });
  };

  const toggleDayProject = (day: number, pid: number) => {
    const key = String(day);
    const curr = sched.day_projects[key] ?? [];
    const next = curr.includes(pid) ? curr.filter((x) => x !== pid) : [...curr, pid];
    setSched({ ...sched, day_projects: { ...sched.day_projects, [key]: next } });
  };

  const addTimeSlot = () => {
    if (!newTime || sched.times.includes(newTime) || sched.times.length >= 4) return;
    setSched({ ...sched, times: [...sched.times, newTime].sort() });
  };

  const removeTimeSlot = (slot: string) => {
    if (sched.times.length <= 1) return;
    setSched({ ...sched, times: sched.times.filter((t) => t !== slot) });
  };

  const changeFeedPriority = async (feed: RssFeed, weight: number) => {
    try {
      const updated = await rssFeedsApi.update(feed.id, { priority_weight: weight });
      setFeeds((prev) => prev.map((f) => (f.id === feed.id ? updated : f)));
    } catch (err) {
      onError(err);
    }
  };

  const save = async (e: FormEvent) => {
    e.preventDefault();
    setSaving(true);
    setSavedMsg(null);
    try {
      const updated = await podcastScheduleApi.save(sched);
      setSched(updated);
      setSavedMsg(fr ? "Planification enregistrée ✓" : "Schedule saved ✓");
      window.setTimeout(() => setSavedMsg(null), 2500);
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  const runNow = async () => {
    setRunning(true);
    setSavedMsg(null);
    try {
      await podcastScheduleApi.save(sched);
      const res = await podcastScheduleApi.runNow();
      if (res.created_podcast_ids.length > 0) {
        setSavedMsg(fr ? "Briefing RSS lancé ✓" : "RSS briefing started ✓");
        await onPodcastTriggered();
      } else {
        setSavedMsg(
          fr
            ? "Aucun nouvel article éligible à traiter pour le moment."
            : "No new eligible RSS posts to turn into a podcast right now.",
        );
      }
    } catch (err) {
      onError(err);
    } finally {
      setRunning(false);
    }
  };

  return (
    <section className="card rss-schedule-card">
      <div className="rss-card-head">
        <div>
          <div className="row" style={{ gap: 8, alignItems: "center" }}>
            <h3 className="rss-card-title" style={{ margin: 0 }}>
              {fr ? "Podcasts RSS automatiques (Matin / Soir)" : "Automated RSS Podcast Schedule (Morning / Evening)"}
            </h3>
            <span className={sched.enabled ? "badge badge-done" : "badge"}>
              {sched.enabled ? (fr ? "Activé" : "Active") : fr ? "Désactivé" : "Off"}
            </span>
          </div>
          <p className="muted small-text" style={{ margin: "4px 0 0" }}>
            {fr
              ? "Générez automatiquement un briefing audio à partir des nouveaux articles et vidéos de vos flux RSS, selon votre fuseau horaire."
              : "Automatically generate morning or evening audio briefings from new articles & videos in your RSS feeds, in your local timezone."}
          </p>
        </div>
        <button type="button" className="secondary small" onClick={() => setExpanded((v) => !v)}>
          {expanded ? (fr ? "Masquer" : "Hide") : fr ? "Configurer" : "Configure"}
        </button>
      </div>

      {!sched.plan_allowed && (
        <p className="notice" style={{ marginTop: 10 }}>
          {fr
            ? "La génération automatique de podcasts n'est pas activée pour votre offre actuelle."
            : "Automated podcast schedules are not enabled for your current plan."}
        </p>
      )}

      {expanded && (
        <form className="rss-schedule-form" onSubmit={(e) => void save(e)}>
          <div className="rss-sched-grid">
            <label className="checkbox-inline">
              <input
                type="checkbox"
                checked={sched.enabled}
                disabled={!sched.plan_allowed}
                onChange={(e) => setSched({ ...sched, enabled: e.target.checked })}
              />
              <strong>
                {fr ? "Activer la création automatique de podcasts" : "Enable scheduled auto-podcasts"}
              </strong>
            </label>

            <label className="field-label">
              <span>{fr ? "Fuseau horaire local" : "Local timezone"}</span>
              <div className="row" style={{ gap: 6 }}>
                <input
                  type="text"
                  value={sched.timezone}
                  onChange={(e) => setSched({ ...sched, timezone: e.target.value })}
                />
                <button
                  type="button"
                  className="secondary small"
                  onClick={() => setSched({ ...sched, timezone: detectTimezone() })}
                >
                  {fr ? "Détecter" : "Auto-detect"}
                </button>
              </div>
            </label>
          </div>

          <div className="rss-sched-block">
            <strong>{fr ? "Heures de génération (heure locale)" : "Delivery times (local time)"}</strong>
            <div className="row" style={{ gap: 8, flexWrap: "wrap", marginTop: 6 }}>
              {sched.times.map((slot) => (
                <span key={slot} className="time-slot-pill">
                  <span>⏰ {slot}</span>
                  {sched.times.length > 1 && (
                    <button type="button" onClick={() => removeTimeSlot(slot)} aria-label="Remove time">
                      ✕
                    </button>
                  )}
                </span>
              ))}
              <input
                type="time"
                value={newTime}
                onChange={(e) => setNewTime(e.target.value)}
                style={{ width: 120 }}
              />
              <button type="button" className="secondary small" onClick={addTimeSlot}>
                + {fr ? "Ajouter un horaire" : "Add time"}
              </button>
            </div>
          </div>

          <div className="rss-sched-block">
            <strong>{fr ? "Regroupement des épisodes" : "Episode grouping"}</strong>
            <div className="row" style={{ gap: 12, flexWrap: "wrap", marginTop: 6 }}>
              <label className="radio-card">
                <input
                  type="radio"
                  name="grouping_mode"
                  checked={sched.grouping_mode === "global"}
                  onChange={() => setSched({ ...sched, grouping_mode: "global" })}
                />
                <div>
                  <strong>{fr ? "Podcast global unique" : "Single global briefing"}</strong>
                  <div className="muted small-text">
                    {fr
                      ? "Un seul épisode consolidé couvrant tous les projets sélectionnés."
                      : "One combined episode covering all selected projects."}
                  </div>
                </div>
              </label>
              <label className="radio-card">
                <input
                  type="radio"
                  name="grouping_mode"
                  checked={sched.grouping_mode === "per_project"}
                  onChange={() => setSched({ ...sched, grouping_mode: "per_project" })}
                />
                <div>
                  <strong>{fr ? "Un podcast par projet" : "One podcast per project"}</strong>
                  <div className="muted small-text">
                    {fr
                      ? "Génère un épisode dédié et séparé pour chaque projet actif."
                      : "Generates a separate, topic-focused episode for each active project."}
                  </div>
                </div>
              </label>
            </div>
          </div>

          <div className="rss-sched-block">
            <strong>{fr ? "Choix des projets selon les jours" : "Projects & days of the week"}</strong>
            <div className="row" style={{ gap: 12, marginTop: 6, flexWrap: "wrap" }}>
              <label className="checkbox-inline">
                <input
                  type="radio"
                  name="day_mode"
                  checked={sched.day_mode === "same_every_day"}
                  onChange={() => setSched({ ...sched, day_mode: "same_every_day" })}
                />
                <span>{fr ? "Mêmes projets sur les jours cochés" : "Same projects on selected days"}</span>
              </label>
              <label className="checkbox-inline">
                <input
                  type="radio"
                  name="day_mode"
                  checked={sched.day_mode === "per_day"}
                  onChange={() => setSched({ ...sched, day_mode: "per_day" })}
                />
                <span>{fr ? "Projets spécifiques par jour de la semaine" : "Specific projects per day of week"}</span>
              </label>
            </div>

            {sched.day_mode === "same_every_day" ? (
              <div style={{ marginTop: 10 }}>
                <div className="row" style={{ gap: 6, flexWrap: "wrap", marginBottom: 10 }}>
                  {dayNames.map((label, idx) => (
                    <button
                      key={idx}
                      type="button"
                      className={sched.active_days.includes(idx) ? "chip active" : "chip"}
                      onClick={() => toggleDay(idx)}
                    >
                      {label}
                    </button>
                  ))}
                </div>
                {projects.length > 0 && (
                  <div className="row" style={{ gap: 8, flexWrap: "wrap" }}>
                    {projects.map((p) => (
                      <label key={p.id} className="checkbox-inline">
                        <input
                          type="checkbox"
                          checked={sched.project_ids.includes(p.id)}
                          onChange={() => toggleProject(p.id)}
                        />
                        <span>{p.name}</span>
                      </label>
                    ))}
                    <span className="muted small-text">
                      {sched.project_ids.length === 0
                        ? fr ? "(aucun coché = tous les projets avec flux RSS)" : "(none ticked = all projects with RSS feeds)"
                        : ""}
                    </span>
                  </div>
                )}
              </div>
            ) : (
              <div className="per-day-matrix" style={{ marginTop: 10 }}>
                {dayNames.map((label, idx) => {
                  const chosen = sched.day_projects[String(idx)] ?? [];
                  return (
                    <div key={idx} className="per-day-row">
                      <strong className="per-day-name">{label}</strong>
                      <div className="row" style={{ gap: 8, flexWrap: "wrap" }}>
                        {projects.length === 0 ? (
                          <span className="muted small-text">
                            {fr ? "Créez d'abord un projet" : "Create a project first"}
                          </span>
                        ) : (
                          projects.map((p) => (
                            <label key={p.id} className="checkbox-inline">
                              <input
                                type="checkbox"
                                checked={chosen.includes(p.id)}
                                onChange={() => toggleDayProject(idx, p.id)}
                              />
                              <span>{p.name}</span>
                            </label>
                          ))
                        )}
                      </div>
                    </div>
                  );
                })}
              </div>
            )}
          </div>

          <div className="rss-sched-grid">
            <label className="field-label">
              <span>{fr ? "Moteur audio (TTS)" : "Audio provider"}</span>
              <select
                value={sched.provider}
                onChange={(e) => setSched({ ...sched, provider: e.target.value as PodcastProvider })}
              >
                <option value="google">Google Gemini TTS</option>
                <option value="fish">Fish Audio</option>
              </select>
            </label>

            <label className="field-label">
              <span>{fr ? "Voix" : "Voices"}</span>
              <select
                value={sched.style}
                onChange={(e) => setSched({ ...sched, style: e.target.value as PodcastStyle })}
              >
                <option value="two_hosts">{fr ? "Duo (2 animateurs)" : "Two hosts"}</option>
                <option value="narrator">{fr ? "Narrateur solo" : "Single narrator"}</option>
              </select>
            </label>

            <label className="field-label">
              <span>{fr ? "Durée cible" : "Target length"}</span>
              <select
                value={sched.duration_minutes}
                onChange={(e) => setSched({ ...sched, duration_minutes: Number(e.target.value) as 5 | 10 | 15 | 20 })}
              >
                <option value={5}>5 min</option>
                <option value={10}>10 min</option>
                <option value={15}>15 min</option>
                <option value={20}>20 min</option>
              </select>
            </label>

            <label className="field-label">
              <span>{fr ? "Langue parlée" : "Podcast language"}</span>
              <select
                value={sched.language ?? (fr ? "fr" : "en")}
                onChange={(e) => setSched({ ...sched, language: e.target.value as PodcastLanguage })}
              >
                {PODCAST_LANGUAGES.map((l) => (
                  <option key={l.code} value={l.code}>
                    {fr ? l.labelFr : l.labelEn}
                  </option>
                ))}
              </select>
            </label>
          </div>

          <div className="rss-sched-block">
            <strong>{fr ? "Filtrage & priorisation IA (en cas de fort volume)" : "Filtering & AI Prioritization (when many posts arrive)"}</strong>
            <div className="rss-sched-grid" style={{ marginTop: 8 }}>
              <label className="field-label">
                <span>{fr ? "Ignorer les articles trop courts (< mots)" : "Eliminate short posts (< words)"}</span>
                <input
                  type="number"
                  min={10}
                  max={1000}
                  value={sched.min_post_words}
                  onChange={(e) => setSched({ ...sched, min_post_words: Number(e.target.value) || 80 })}
                />
              </label>
              <label className="field-label">
                <span>{fr ? "Nombre max de sujets par épisode" : "Max stories per episode"}</span>
                <input
                  type="number"
                  min={1}
                  max={20}
                  value={sched.max_posts_per_episode}
                  onChange={(e) => setSched({ ...sched, max_posts_per_episode: Number(e.target.value) || 8 })}
                />
              </label>
            </div>

            {feeds.length > 0 && (
              <div style={{ marginTop: 10 }}>
                <div className="muted small-text" style={{ marginBottom: 6 }}>
                  {fr ? "Priorité par flux RSS :" : "Priority per RSS feed:"}
                </div>
                <div className="feed-priority-list">
                  {feeds.map((f) => (
                    <div key={f.id} className="feed-priority-item">
                      <span>{f.title}</span>
                      <select
                        value={f.priority_weight}
                        onChange={(e) => void changeFeedPriority(f, Number(e.target.value))}
                      >
                        <option value={1}>{fr ? "Basse" : "Low"}</option>
                        <option value={2}>{fr ? "Normale" : "Normal"}</option>
                        <option value={3}>{fr ? "Haute" : "High"}</option>
                      </select>
                    </div>
                  ))}
                </div>
              </div>
            )}

            <label className="field-label" style={{ marginTop: 10 }}>
              <span>
                {fr
                  ? "Consigne de priorisation IA (sur les titres)"
                  : "Custom AI prioritization prompt (applied to post headers)"}
              </span>
              <textarea
                rows={3}
                placeholder={
                  fr
                    ? "Ex : Privilégie les analyses techniques approfondies et l'architecture logicielle ; ignore les levées de fonds et annonces commerciales."
                    : "E.g. Prioritize deep technical architecture and engineering posts; skip fundraising news, rumors, or product promos."
                }
                value={sched.priority_prompt}
                onChange={(e) => setSched({ ...sched, priority_prompt: e.target.value })}
              />
            </label>
          </div>

          <div className="row" style={{ gap: 8, alignItems: "center", flexWrap: "wrap", marginTop: 12 }}>
            <button type="submit" disabled={saving}>
              {saving ? (fr ? "Enregistrement…" : "Saving…") : fr ? "Enregistrer la planification" : "Save schedule"}
            </button>
            <button
              type="button"
              className="secondary"
              disabled={running || !sched.plan_allowed}
              onClick={() => void runNow()}
            >
              {running ? (fr ? "Génération…" : "Starting…") : fr ? "▶ Générer maintenant" : "▶ Run briefing now"}
            </button>
            {savedMsg && <span className="saved-ok">{savedMsg}</span>}
          </div>
        </form>
      )}
    </section>
  );
}
