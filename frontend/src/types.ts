/** One answer of the AI analysis (one per enabled prompt). */
export interface AnalysisSection {
  prompt_id: number;
  title: string;
  content: string; // Markdown
}

export interface Analysis {
  model: string;
  generated_at: string; // ISO 8601, UTC
  language: "en" | "fr";
  sections: AnalysisSection[];
}

/** A saved link, exactly as returned by the backend. */
export interface Link {
  id: number;
  url: string;
  title: string | null;
  created_at: string; // ISO 8601, UTC
  updated_at: string;
  video_id: string | null; // YouTube video id, null for other links
  language: "en" | "fr" | null;
  analysis_status: "none" | "done" | "error";
  analysis_error: string | null;
  analysis: Analysis | null;
  project_ids: number[]; // projects this link belongs to
}

export interface LinkInput {
  url: string;
  title?: string | null;
  project_ids?: number[]; // on create: projects to add the link to (its other projects are kept)
}

/** Combined AI summary of a project, made on demand from its videos' saved analyses. */
export interface ProjectSummary {
  model: string;
  generated_at: string; // last refresh, ISO 8601 UTC
  language: "en" | "fr";
  content: string; // Markdown
  link_count: number; // number of video analyses used
  input_truncated: boolean;
}

/** A user's folder of saved links. The summary fields are for the user's current language. */
export interface Project {
  id: number;
  name: string;
  created_at: string;
  updated_at: string;
  link_count: number;
  analysed_link_count: number;
  summary_status: "none" | "done" | "error";
  summary_error: string | null;
  summary_outdated: boolean;
  summary: ProjectSummary | null;
}

/** A question asked to Gemini about every YouTube video. */
export interface Prompt {
  id: number;
  title: string;
  instruction: string;
  position: number;
  enabled: boolean;
}

export interface PromptInput {
  title: string;
  instruction: string;
  position?: number;
  enabled?: boolean;
}

const YOUTUBE = /^https?:\/\/(?:(?:www\.|m\.|music\.)?youtube\.com\/(?:watch\?(?:.*&)?v=|shorts\/|live\/|embed\/)|youtu\.be\/)[\w-]{11}/i;

/** Same rule as the backend (backend/app/youtube.py), used only for display. */
export const isYouTubeUrl = (url: string) => YOUTUBE.test(url.trim());

/** The signed-in user (GET /api/me). */
export interface Me {
  id: string;
  email: string;
  name: string | null;
  image: string | null;
  language: "en" | "fr";
  is_admin: boolean;
  daily_limit: number | null; // null = unlimited
  analyses_today: number;
}

export interface TokenResponse {
  token: string;
  token_type: "Bearer";
  expires_at: string;
  user: Me;
}

export interface AppConfig {
  neon_auth_url: string | null;
  mobile_redirect_uris: string[];
}

// ---------- Podcasts ----------

export type PodcastProvider = "google" | "fish";
export type PodcastStyle = "narrator" | "two_hosts";

export interface PodcastBudget {
  month: string; // "2026-05"
  cap_usd: number;
  spent_usd: number;
  reserved_usd: number;
  remaining_usd: number;
  note: string;
}

export interface PodcastOptions {
  providers: { id: PodcastProvider; available: boolean; model: string; reason: string | null }[];
  durations: number[];
  styles: PodcastStyle[];
  storage_configured: boolean;
  can_generate: boolean;
  budget: PodcastBudget;
}

export interface PodcastRequest {
  project_id: number;
  link_ids: number[];
  provider: PodcastProvider;
  style: PodcastStyle;
  duration_minutes: number;
  language?: "en" | "fr";
}

export interface PodcastEstimate {
  can_generate: boolean;
  code: string | null;
  message: string | null;
  cost: { currency: "USD"; price_known: boolean; estimated_max_usd: number | null };
  sources: { link_id: number; title: string; has_analysis: boolean; has_transcript: boolean; usable: boolean }[];
  missing_link_ids: number[];
  budget: PodcastBudget;
}

export interface Podcast {
  id: number;
  title: string | null;
  project_id: number | null; // null once the project is deleted (the podcast is kept)
  project_name: string;
  provider: PodcastProvider;
  model: string;
  style: PodcastStyle;
  duration_minutes: number;
  language: "en" | "fr";
  status: "queued" | "running" | "done" | "error";
  stage: string;
  progress: { percent: number; completed_chunks: number; total_chunks: number | null };
  queue_position: number | null;
  error: { code: string; message: string; retryable: boolean; may_recharge: boolean; detail?: string | null } | null;
  created_at: string;
  updated_at: string;
  completed_at: string | null;
  audio: { format: "mp3"; content_type: string; size_bytes: number; duration_seconds: number } | null;
  cost: {
    currency: "USD";
    price_known: boolean;
    estimated_max_usd: number | null; // reserved before starting, an upper bound
    usage_based_usd: number | null; // our calculation from usage × public prices, not an invoice
    provider_reported_usd: number | null; // always null today: neither provider reports a charge
    charged_to_budget_usd: number | null;
    uncertain: boolean;
  };
  sources: { link_id: number; title: string; url: string; used: string[]; truncated: boolean }[];
}

export interface PodcastPrompt {
  instruction: string;
  default_instruction: string;
  is_default: boolean;
  updated_at: string | null;
}
