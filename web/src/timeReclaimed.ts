import type { Link, Podcast } from "./types";

export type TimeWindow = "month" | "all";

export interface TimeReclaimedSummary {
  window: TimeWindow;
  totalSavedSeconds: number;
  briefCount: number;
  briefOriginalSeconds: number;
  briefReadSeconds: number;
  briefSavedSeconds: number;
  podcastCount: number;
  podcastSourceSeconds: number;
  podcastAudioSeconds: number;
  podcastSavedSeconds: number;
  nextMilestoneHours: number | null;
  milestoneProgress: number; // 0..1
  reachedMilestoneHours: number | null;
}

const READ_WPM = 220;
const SPOKEN_WPM = 150;
const PDF_CHARS_PER_MIN = 1200;
const PDF_MIN_PER_PAGE = 2;
const DEFAULT_VIDEO_SECONDS = 12 * 60;
const DEFAULT_WEB_SECONDS = 6 * 60;
const MIN_DISPLAY_SECONDS = 5 * 60;
const MIN_BRIEF_SAVED_SECONDS = 2 * 60;
const MIN_BRIEF_SAVED_PCT = 40;
const MILESTONE_HOURS = [1, 5, 10, 25, 50, 100];

export interface BriefReclaimStats {
  originalWords: number | null;
  analysisWords: number;
  originalSeconds: number;
  analysisSeconds: number;
  savedSeconds: number;
  savedPct: number;
  isVideo: boolean;
}

export function countWords(text: string): number {
  const trimmed = text.trim();
  if (!trimmed) return 0;
  return trimmed.split(/\s+/).length;
}

/** Estimate how long it takes to read a generated brief (in seconds). */
export function estimateBriefReadSeconds(link: Link): number {
  const sections = link.analysis?.sections ?? [];
  if (sections.length === 0) return 90;
  const words = sections.reduce((sum, s) => sum + countWords(s.content), 0);
  if (words <= 0) return 90;
  return Math.max(30, Math.round((words / READ_WPM) * 60));
}

/** Estimate how long the original video / PDF / web article takes to consume (in seconds). */
export function estimateOriginalSeconds(link: Link): number {
  if (link.source_type === "youtube") {
    return link.duration_seconds && link.duration_seconds > 0
      ? link.duration_seconds
      : DEFAULT_VIDEO_SECONDS;
  }
  if (link.source_word_count && link.source_word_count > 0) {
    return Math.max(60, Math.round((link.source_word_count / READ_WPM) * 60));
  }
  if (link.source_type === "pdf" && link.document) {
    if (link.document.text_chars > 0) {
      const mins = Math.round(link.document.text_chars / PDF_CHARS_PER_MIN);
      return Math.max(3 * 60, Math.min(mins, 180) * 60);
    }
    const pages = Math.max(1, link.document.page_count || 1);
    return Math.min(pages * PDF_MIN_PER_PAGE, 180) * 60;
  }
  return DEFAULT_WEB_SECONDS;
}

/**
 * Per-brief Time Reclaimed stats shown at the top of an analysis ONLY when the saving is genuinely strong
 * (at least 2 minutes saved AND at least 40% shorter than the cleaned original).
 */
export function computeBriefReclaimStats(link: Link): BriefReclaimStats | null {
  if (link.analysis_status !== "done" || !link.analysis?.sections?.length) return null;
  const isVideo = link.source_type === "youtube";
  const hasRealOriginal = isVideo
    ? Boolean(link.duration_seconds && link.duration_seconds > 0)
    : Boolean(link.source_word_count && link.source_word_count > 0) || Boolean(link.document?.text_chars);
  if (!hasRealOriginal) return null;

  const analysisWords = link.analysis.sections.reduce((sum, s) => sum + countWords(s.content), 0);
  if (analysisWords <= 0) return null;

  const originalSeconds = estimateOriginalSeconds(link);
  const analysisSeconds = Math.max(30, Math.round((analysisWords / READ_WPM) * 60));
  const savedSeconds = originalSeconds - analysisSeconds;
  const savedPct = originalSeconds > 0 ? Math.round((savedSeconds / originalSeconds) * 100) : 0;

  if (savedSeconds < MIN_BRIEF_SAVED_SECONDS || savedPct < MIN_BRIEF_SAVED_PCT) return null;

  const originalWords =
    link.source_word_count && link.source_word_count > 0
      ? link.source_word_count
      : isVideo && link.duration_seconds
        ? Math.round((link.duration_seconds / 60) * SPOKEN_WPM)
        : null;

  return {
    originalWords,
    analysisWords,
    originalSeconds,
    analysisSeconds,
    savedSeconds,
    savedPct,
    isVideo,
  };
}

/** Quick single-video contrast helper for Chrome Extension (`42m -> 2m brief`). */
export function formatDurationCompact(totalSeconds: number): string {
  const mins = Math.max(1, Math.round(totalSeconds / 60));
  if (mins < 60) return `${mins}m`;
  const h = Math.floor(mins / 60);
  const m = mins % 60;
  return m === 0 ? `${h}h` : `${h}h ${m}m`;
}

function isInCurrentMonth(iso: string | null | undefined, now: Date): boolean {
  if (!iso) return false;
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return false;
  return d.getUTCFullYear() === now.getUTCFullYear() && d.getUTCMonth() === now.getUTCMonth();
}

/**
 * Compute Time Reclaimed from both AI summaries and completed podcasts.
 * Avoids double-counting any source link that appears in both a brief and a podcast.
 */
export function computeTimeReclaimed(
  links: Link[],
  podcasts: Podcast[],
  window: TimeWindow,
  now: Date = new Date(),
): TimeReclaimedSummary {
  const linksById = new Map<number, Link>();
  for (const l of links) linksById.set(l.id, l);

  const podcastSourceIds = new Set<number>();
  let podcastCount = 0;
  let podcastSourceSeconds = 0;
  let podcastAudioSeconds = 0;

  for (const p of podcasts) {
    if (p.status !== "done" || !p.audio || p.audio.duration_seconds <= 0) continue;
    if (window === "month" && !isInCurrentMonth(p.completed_at ?? p.created_at, now)) continue;
    let sourceSum = 0;
    for (const s of p.sources ?? []) {
      if (Array.isArray(s.used) && s.used.length === 0) continue;
      if (s.source_kind === "rss" || s.rss_post_id != null) {
        if (s.duration_seconds && s.duration_seconds > 0) {
          sourceSum += s.duration_seconds;
        } else if (s.word_count && s.word_count > 0) {
          sourceSum += Math.max(60, Math.round((s.word_count / READ_WPM) * 60));
        } else if (s.type === "video") {
          sourceSum += DEFAULT_VIDEO_SECONDS;
        }
        continue;
      }
      if (s.source_kind === "topic" || s.type === "topic" || s.link_id === null) {
        continue;
      }
      const linked = linksById.get(s.link_id);
      if (linked && (!s.url || linked.url === s.url)) {
        sourceSum += estimateOriginalSeconds(linked);
        podcastSourceIds.add(linked.id);
      } else {
        sourceSum += s.type === "pdf" ? 12 * 60 : s.type === "web" ? DEFAULT_WEB_SECONDS : DEFAULT_VIDEO_SECONDS;
      }
    }
    if (sourceSum <= 0) continue;
    podcastCount += 1;
    podcastSourceSeconds += sourceSum;
    podcastAudioSeconds += p.audio.duration_seconds;
  }

  let briefCount = 0;
  let briefOriginalSeconds = 0;
  let briefReadSeconds = 0;
  let nonPodcastBriefSaved = 0;

  for (const l of links) {
    if (l.analysis_status !== "done" || !l.analysis) continue;
    const ts = l.analysis.generated_at ?? l.updated_at ?? l.created_at;
    if (window === "month" && !isInCurrentMonth(ts, now)) continue;
    const orig = estimateOriginalSeconds(l);
    const read = estimateBriefReadSeconds(l);
    const saved = Math.max(0, orig - read);
    briefCount += 1;
    briefOriginalSeconds += orig;
    briefReadSeconds += read;
    if (!podcastSourceIds.has(l.id)) {
      nonPodcastBriefSaved += saved;
    }
  }

  const briefSavedSeconds = Math.max(0, briefOriginalSeconds - briefReadSeconds);
  const podcastSavedSeconds = Math.max(0, podcastSourceSeconds - podcastAudioSeconds);
  // Headline avoids double-counting videos that were both briefed and turned into a podcast.
  const totalSavedSeconds = nonPodcastBriefSaved + podcastSavedSeconds;

  const savedHours = totalSavedSeconds / 3600;
  let reachedMilestoneHours: number | null = null;
  let nextMilestoneHours: number | null = null;
  for (const m of MILESTONE_HOURS) {
    if (savedHours >= m) {
      reachedMilestoneHours = m;
    } else {
      nextMilestoneHours = m;
      break;
    }
  }
  const prevBase = reachedMilestoneHours ?? 0;
  const milestoneProgress =
    nextMilestoneHours === null ? 1 : Math.max(0, Math.min(1, (savedHours - prevBase) / (nextMilestoneHours - prevBase)));

  return {
    window,
    totalSavedSeconds,
    briefCount,
    briefOriginalSeconds,
    briefReadSeconds,
    briefSavedSeconds,
    podcastCount,
    podcastSourceSeconds,
    podcastAudioSeconds,
    podcastSavedSeconds,
    nextMilestoneHours,
    milestoneProgress,
    reachedMilestoneHours,
  };
}

export function shouldShowReclaimedBadge(summary: TimeReclaimedSummary): boolean {
  return summary.totalSavedSeconds >= MIN_DISPLAY_SECONDS;
}
