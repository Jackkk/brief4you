import { useEffect, useMemo, useRef, useState } from "react";
import { statsApi, type ServerTimeReclaimedResponse, type ServerTimeReclaimedWindow } from "../api";
import { useI18n } from "../i18n";
import {
  computeTimeReclaimed,
  formatDurationCompact,
  shouldShowReclaimedBadge,
  type TimeReclaimedSummary,
  type TimeWindow,
} from "../timeReclaimed";
import type { Link, Podcast } from "../types";
import { SparkBurst } from "./MicroDelight";

function fromServer(w: ServerTimeReclaimedWindow): TimeReclaimedSummary {
  return {
    window: w.window,
    totalSavedSeconds: w.total_saved_seconds,
    briefCount: w.brief_count,
    briefOriginalSeconds: w.brief_original_seconds,
    briefReadSeconds: w.brief_read_seconds,
    briefSavedSeconds: w.brief_saved_seconds,
    podcastCount: w.podcast_count,
    podcastSourceSeconds: w.podcast_source_seconds,
    podcastAudioSeconds: w.podcast_audio_seconds,
    podcastSavedSeconds: w.podcast_saved_seconds,
    nextMilestoneHours: w.next_milestone_hours,
    milestoneProgress: w.milestone_progress,
    reachedMilestoneHours: w.reached_milestone_hours,
  };
}

interface Props {
  links: Link[];
  podcasts: Podcast[];
}

/**
 * Calm pill badge showing Time Reclaimed from both AI summaries and podcasts.
 * Defaults to "This month" (falling back to "All time" if this month is under 5m),
 * and opens a breakdown modal with a month / all-time toggle and milestone progress.
 */
export default function TimeReclaimedBadge({ links, podcasts }: Props) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [open, setOpen] = useState(false);
  const [serverStats, setServerStats] = useState<ServerTimeReclaimedResponse | null>(null);

  // Always prefer the canonical backend calculation so Web & iOS show the exact same number.
  // Skip while both lists are still empty on initial mount so we don't fire twice during sign-in.
  useEffect(() => {
    if (links.length === 0 && podcasts.length === 0) return;
    let cancelled = false;
    statsApi
      .timeReclaimed()
      .then((res) => {
        if (!cancelled) setServerStats(res);
      })
      .catch(() => {
        // Older backend without /api/stats/time-reclaimed falls back to local computation.
      });
    return () => {
      cancelled = true;
    };
  }, [links.length, podcasts.length]);

  const monthSummary = useMemo(
    () => (serverStats ? fromServer(serverStats.month) : computeTimeReclaimed(links, podcasts, "month")),
    [serverStats, links, podcasts],
  );
  const allSummary = useMemo(
    () => (serverStats ? fromServer(serverStats.all) : computeTimeReclaimed(links, podcasts, "all")),
    [serverStats, links, podcasts],
  );

  const initialWindow: TimeWindow = shouldShowReclaimedBadge(monthSummary) ? "month" : "all";
  const [windowMode, setWindowMode] = useState<TimeWindow>(initialWindow);

  const activeSummary = windowMode === "month" ? monthSummary : allSummary;
  const badgeSummary = shouldShowReclaimedBadge(monthSummary) ? monthSummary : allSummary;

  // Pulse slightly when the badge total increases (e.g. live SSE completion).
  const prevTotal = useRef(badgeSummary.totalSavedSeconds);
  const [tickPulse, setTickPulse] = useState(false);
  const prevMilestone = useRef(allSummary.reachedMilestoneHours);
  const [celebrate, setCelebrate] = useState(false);

  useEffect(() => {
    if (badgeSummary.totalSavedSeconds > prevTotal.current && prevTotal.current > 0) {
      setTickPulse(true);
      const id = window.setTimeout(() => setTickPulse(false), 900);
      prevTotal.current = badgeSummary.totalSavedSeconds;
      return () => window.clearTimeout(id);
    }
    prevTotal.current = badgeSummary.totalSavedSeconds;
  }, [badgeSummary.totalSavedSeconds]);

  useEffect(() => {
    if (
      allSummary.reachedMilestoneHours !== null &&
      prevMilestone.current !== null &&
      allSummary.reachedMilestoneHours > prevMilestone.current
    ) {
      setCelebrate(true);
    }
    prevMilestone.current = allSummary.reachedMilestoneHours;
  }, [allSummary.reachedMilestoneHours]);

  if (!shouldShowReclaimedBadge(badgeSummary)) return null;

  const badgeLabel = formatDurationCompact(badgeSummary.totalSavedSeconds);
  const tooltip = fr
    ? "Temps estimé gagné grâce à vos résumés et podcasts"
    : "Estimated time reclaimed from your briefs and podcasts";

  return (
    <>
      <span className="spark-anchor time-reclaimed-anchor">
        <button
          type="button"
          className={tickPulse ? "time-reclaimed-pill pulse" : "time-reclaimed-pill"}
          data-tip={tooltip}
          aria-label={fr ? `${badgeLabel} gagnés` : `${badgeLabel} reclaimed`}
          onClick={() => {
            setWindowMode(shouldShowReclaimedBadge(monthSummary) ? "month" : "all");
            setOpen(true);
          }}
        >
          <svg
            width={13}
            height={13}
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth={2.1}
            strokeLinecap="round"
            strokeLinejoin="round"
            aria-hidden="true"
          >
            <circle cx={12} cy={12} r={9} />
            <polyline points="12 7 12 12 15.5 14" />
          </svg>
          <span>{fr ? `${badgeLabel} gagnés` : `${badgeLabel} reclaimed`}</span>
        </button>
        <SparkBurst active={celebrate} tier="celebration" onDone={() => setCelebrate(false)} />
      </span>

      {open && (
        <div
          className="ui-modal-backdrop"
          role="presentation"
          onClick={(e) => {
            if (e.target === e.currentTarget) setOpen(false);
          }}
        >
          <div className="ui-modal time-reclaimed-modal" role="dialog" aria-modal="true" aria-labelledby="reclaimed-title">
            <button
              type="button"
              className="ui-modal-close"
              aria-label={fr ? "Fermer" : "Close"}
              onClick={() => setOpen(false)}
            >
              ✕
            </button>

            <h2 id="reclaimed-title" className="ui-modal-title">
              {fr ? "Temps gagné" : "Time reclaimed"}
            </h2>

            <div className="time-reclaimed-switch" role="tablist" aria-label={fr ? "Période" : "Time window"}>
              <button
                type="button"
                role="tab"
                aria-selected={windowMode === "month"}
                className={windowMode === "month" ? "active" : undefined}
                onClick={() => setWindowMode("month")}
              >
                {fr ? "Ce mois-ci" : "This month"}
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={windowMode === "all"}
                className={windowMode === "all" ? "active" : undefined}
                onClick={() => setWindowMode("all")}
              >
                {fr ? "Tout" : "All time"}
              </button>
            </div>

            <div className="time-reclaimed-hero">
              <div className="time-reclaimed-value">
                {activeSummary.totalSavedSeconds > 0
                  ? formatDurationCompact(activeSummary.totalSavedSeconds)
                  : "0m"}
              </div>
              <p className="time-reclaimed-sub">
                {windowMode === "month"
                  ? fr
                    ? "économisés ce mois-ci sur vos contenus"
                    : "saved this month across your library"
                  : fr
                    ? "économisés au total dans votre bibliothèque"
                    : "saved across your entire library"}
              </p>
            </div>

            <div className="time-reclaimed-grid">
              <div className="time-reclaimed-stat">
                <span className="stat-label">{fr ? "Résumés IA" : "AI Briefs"}</span>
                <strong className="stat-value">
                  {activeSummary.briefCount}{" "}
                  {fr ? (activeSummary.briefCount > 1 ? "résumés" : "résumé") : activeSummary.briefCount === 1 ? "brief" : "briefs"}
                </strong>
                <span className="stat-meta">
                  {activeSummary.briefSavedSeconds > 0
                    ? fr
                      ? `${formatDurationCompact(activeSummary.briefSavedSeconds)} gagnés`
                      : `${formatDurationCompact(activeSummary.briefSavedSeconds)} saved`
                    : fr
                      ? "Aucun résumé sur la période"
                      : "No briefs in this period"}
                </span>
              </div>
              <div className="time-reclaimed-stat">
                <span className="stat-label">{fr ? "Podcasts privés" : "Private Podcasts"}</span>
                <strong className="stat-value">
                  {activeSummary.podcastCount}{" "}
                  {fr
                    ? activeSummary.podcastCount > 1
                      ? "épisodes"
                      : "épisode"
                    : activeSummary.podcastCount === 1
                      ? "episode"
                      : "episodes"}
                </strong>
                <span className="stat-meta">
                  {activeSummary.podcastCount > 0
                    ? fr
                      ? `${formatDurationCompact(activeSummary.podcastAudioSeconds)} écoutés vs ${formatDurationCompact(activeSummary.podcastSourceSeconds)} de sources`
                      : `${formatDurationCompact(activeSummary.podcastAudioSeconds)} audio vs ${formatDurationCompact(activeSummary.podcastSourceSeconds)} sources`
                    : fr
                      ? "Aucun épisode sur la période"
                      : "No episodes in this period"}
                </span>
              </div>
            </div>

            {activeSummary.nextMilestoneHours !== null && (
              <div className="time-reclaimed-milestone">
                <div className="milestone-head">
                  <span>
                    {fr
                      ? `Prochain cap : ${activeSummary.nextMilestoneHours}h gagnées`
                      : `Next milestone: ${activeSummary.nextMilestoneHours}h reclaimed`}
                  </span>
                  <strong>{Math.round(activeSummary.milestoneProgress * 100)}%</strong>
                </div>
                <div className="milestone-track">
                  <div className="milestone-fill" style={{ width: `${Math.max(4, activeSummary.milestoneProgress * 100)}%` }} />
                </div>
              </div>
            )}

            <p className="time-reclaimed-note">
              {fr
                ? "Estimation basée sur la durée des vidéos, le nombre de pages PDF et une lecture moyenne de ~220 mots/min. Les sources utilisées à la fois en résumé et en podcast ne sont comptées qu’une seule fois."
                : "Estimated from video durations, PDF pages, and ~220 wpm reading speed. Sources used in both a brief and a podcast are counted once."}
            </p>
          </div>
        </div>
      )}
    </>
  );
}
