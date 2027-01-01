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
  source_type: "web" | "youtube" | "pdf";
  document: PdfDocument | null; // only for PDFs
  // YouTube only (null for PDFs, web pages, or while unknown). Older servers don't send them.
  thumbnail_url?: string | null; // https image on YouTube's thumbnail servers
  duration_seconds?: number | null;
  embeddable?: boolean | null; // false: YouTube refuses the embedded player (open on YouTube instead)
  source_word_count?: number | null; // cleaned word count for web pages / PDFs
}

export interface SourceTextResponse {
  kind: "web" | "pdf";
  title: string;
  url?: string;
  filename?: string;
  format: "text" | "markdown";
  has_images?: boolean;
  word_count: number;
  content: string;
}

export type LibraryView = "list" | "thumbnails" | "gallery";

/** Admin defaults for the library (each person's own choice of view stays in their browser). */
export interface DisplaySettings {
  default_library_view: LibraryView;
  list_thumbnail_width: number; // px, 60-200
  gallery_card_min_width: number; // px, 160-480
  thumbnail_aspect_ratio: "16:9";
  defaults: { default_library_view: LibraryView; list_thumbnail_width: number; gallery_card_min_width: number };
  is_default: boolean;
  updated_at: string | null;
}

export interface Chapter {
  start_seconds: number;
  title: string;
}

/** GET/POST /api/links/{id}/chapters */
export interface Chapters {
  link_id: number;
  video_id: string;
  status: "none" | "pending" | "done" | "unavailable" | "error";
  source: "creator" | "ai" | null; // creator = from the video description; ai = Gemini, from the captions
  language: string | null;
  model: string | null;
  generated_at: string | null;
  video_duration_seconds: number | null;
  chapters: Chapter[];
  message: string | null;
  code: string | null;
  retryable: boolean;
  translated?: boolean; // creator chapter titles translated into the profile language
}

/** An imported PDF, stored privately. Its analysis is private to its owner. */
export interface PdfDocument {
  filename: string;
  source_url: string | null; // null when uploaded from the device
  size_bytes: number;
  page_count: number;
  pages_read: number; // pages whose text was extracted
  pages_without_text: number; // image or scanned pages
  text_chars: number;
  text_truncated: boolean; // only the first pages / characters were kept
  analysis_input_truncated: boolean; // the last analysis read a shortened text, spread over the whole document
  text_layer: "full" | "partial" | "none"; // none = scanned / image-only
  analysis_mode: "text" | "pages" | null; // pages = Gemini read the PDF pages themselves
  analysis_pages_not_covered: number; // image pages the last analysis could not read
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

/** A user's folder of saved links. The summary fields are for the project's language. */
export interface Project {
  id: number;
  name: string;
  language?: string;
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

export type UserRole = "user" | "admin" | "owner";

/** The signed-in user (GET /api/me). */
export interface Me {
  id: string;
  email: string;
  name: string | null;
  image: string | null;
  language: "en" | "fr";
  preferred_languages?: string[];
  platforms?: string[];
  onboarding_completed_at?: string | null;
  role?: UserRole;
  is_admin: boolean;
  is_owner?: boolean;
  can_see_costs?: boolean;
  daily_limit: number | null; // null = unlimited
  analyses_today: number;
  auto_analyze_on_capture?: boolean;
}

export type DashboardPeriod = "day" | "week" | "month" | "year";

export interface DashboardSeriesPoint {
  bucket: string;
  label: string;
  videos: number;
  pdfs: number;
  podcasts: number;
  other: number;
  cost_by_provider?: Record<string, number>;
  total_cost_usd?: number;
}

export interface DashboardProviderRow {
  provider: string;
  calls: number;
  units_in: number;
  units_out: number;
  cost_usd?: number;
}

export interface DashboardFeatureRow {
  feature: string;
  calls: number;
  items: number;
  cache_hits: number;
  cost_usd?: number;
}

export interface DashboardUserRow {
  user_id: string;
  email: string;
  name: string | null;
  calls: number;
  cost_usd?: number;
}

export interface AdminDashboard {
  period: DashboardPeriod;
  can_see_costs: boolean;
  includes_s3_cost: boolean;
  totals: {
    events: number;
    items_processed: number;
    videos: number;
    pdfs: number;
    podcasts: number;
    summaries: number;
    pages: number;
    video_minutes: number;
    podcast_minutes: number;
    cache_hits: number;
    storage_bytes: number;
    storage_gb: number;
    total_cost_usd?: number;
    storage_monthly_cost_usd?: number;
    monthly_budget_usd?: number;
    month_spent_usd?: number;
  };
  series: DashboardSeriesPoint[];
  by_provider: DashboardProviderRow[];
  by_feature: DashboardFeatureRow[];
  top_users: DashboardUserRow[] | null;
}

export interface AdminUser {
  id: string;
  email: string;
  name: string | null;
  image: string | null;
  role: UserRole;
  language: "en" | "fr";
  created_at: string;
}

export interface PricingConfig {
  gemini_llm_input_per_m: number;
  gemini_llm_output_per_m: number;
  gemini_tts_input_per_m: number;
  gemini_tts_output_per_m: number;
  fish_tts_per_m_bytes: number;
  transcript_api_per_credit: number;
  s3_gb_month: number;
}

export interface OwnerSettings {
  admin_can_see_costs: boolean;
  pricing: PricingConfig;
  default_pricing: PricingConfig;
  monthly_budget_usd: number;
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
export type PodcastLanguage = "fr" | "en-GB" | "en" | "it" | "nl-BE" | "pt" | "es-ES" | "es-LA" | "de" | "sv" | "pl";

export const PODCAST_LANGUAGES: { code: PodcastLanguage; labelEn: string; labelFr: string }[] = [
  { code: "fr", labelEn: "French", labelFr: "Français" },
  { code: "en-GB", labelEn: "English (Great Britain)", labelFr: "Anglais (Royaume-Uni)" },
  { code: "en", labelEn: "English (USA)", labelFr: "Anglais (États-Unis)" },
  { code: "it", labelEn: "Italian", labelFr: "Italien" },
  { code: "nl-BE", labelEn: "Flemish", labelFr: "Flamand" },
  { code: "pt", labelEn: "Portuguese", labelFr: "Portugais" },
  { code: "es-ES", labelEn: "Spanish (Spain)", labelFr: "Espagnol (Espagne)" },
  { code: "es-LA", labelEn: "Spanish (South America)", labelFr: "Espagnol (Amérique du Sud)" },
  { code: "de", labelEn: "German", labelFr: "Allemand" },
  { code: "sv", labelEn: "Swedish", labelFr: "Suédois" },
  { code: "pl", labelEn: "Polish", labelFr: "Polonais" },
];

export interface PodcastBudget {
  month: string; // "2026-05"
  cap_usd: number;
  spent_usd: number;
  reserved_usd: number;
  remaining_usd: number;
  note: string;
}

export const PODCAST_SPEEDS = [0.8, 0.9, 1, 1.1, 1.2] as const;

export interface PodcastOptions {
  providers: { id: PodcastProvider; available: boolean; model: string; reason: string | null }[];
  durations: number[];
  styles: PodcastStyle[];
  speeds?: number[];
  topic_search_grounded?: boolean;
  storage_configured: boolean;
  can_generate: boolean;
  budget: PodcastBudget;
}

export interface PodcastRequest {
  project_id: number | null; // null: the user's own items from several projects ("My selection")
  link_ids: number[];
  provider: PodcastProvider;
  style: PodcastStyle;
  duration_minutes: number;
  language?: PodcastLanguage;
  speed?: number;
}

export interface TopicPodcastRequest {
  topic: string;
  provider?: PodcastProvider;
  style: PodcastStyle;
  duration_minutes: number;
  language?: PodcastLanguage;
  speed?: number;
}

export interface TopicPodcastEstimate {
  can_generate: boolean;
  code: string | null;
  message: string | null;
  provider: PodcastProvider;
  search_grounded: boolean;
  cost: { currency: "USD"; price_known: boolean; estimated_max_usd: number | null };
  budget: PodcastBudget;
  voices?: PodcastVoices | null;
}

export interface PodcastEstimate {
  can_generate: boolean;
  code: string | null;
  message: string | null;
  cost: { currency: "USD"; price_known: boolean; estimated_max_usd: number | null };
  sources: {
    link_id: number;
    title: string;
    type?: "video" | "pdf" | "web";
    has_analysis: boolean;
    has_transcript: boolean;
    has_text?: boolean; // transcript or document text
    usable: boolean;
  }[];
  missing_link_ids: number[];
  budget: PodcastBudget;
  length?: {
    target_words: number;
    words_per_minute: number;
    source_words: number;
    warning: "thin_sources" | null;
    message: string | null;
  };
  voices?: PodcastVoices | null;
}

export type VoiceRole = "narrator" | "A" | "B";

/** The voices a podcast was (or will be) spoken with. `direction` is the delivery style sent to the provider. */
export interface PodcastVoices {
  provider: PodcastProvider;
  language: PodcastLanguage;
  speed: number | null;
  roles: { role: VoiceRole; name: string; voice_id: string; label: string; direction: string }[];
}

/** Requested vs measured length. Never a guarantee: speech speed varies and nothing is invented. */
export interface PodcastLength {
  target_seconds: number;
  actual_seconds: number | null;
  ratio: number | null;
  status: "pending" | "ok" | "short" | "long";
  target_words: number;
  script_words: number | null;
  words_per_minute: number | null;
  measured_words_per_minute: number | null;
  source_words: number | null;
  expansion: "not_needed" | "done" | "failed" | null;
  reasons: ("script_short" | "fast_speech" | "slow_speech" | "thin_sources")[];
  message: string | null;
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
  language: PodcastLanguage;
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
  sources: {
    link_id: number | null;
    title: string;
    url: string;
    video_id?: string | null;
    type?: "video" | "pdf" | "web" | "topic";
    used: string[];
    truncated: boolean;
    source_kind?: "link" | "rss" | "topic";
    search_grounded?: boolean;
    search_fallback?: boolean;
    prompt?: string;
    rss_post_id?: number | null;
    word_count?: number | null;
    duration_seconds?: number | null;
  }[];
  length?: PodcastLength;
  voices?: PodcastVoices | null; // null for podcasts made before voice settings
}

export interface PodcastPrompt {
  instruction: string;
  default_instruction: string;
  is_default: boolean;
  updated_at: string | null;
}

// ---------- Admin: text-to-speech voices ----------

export interface VoiceRoleSetting {
  voice_id: string;
  label: string;
  style: string; // delivery direction, max 120 characters
}

export interface VoiceEntry {
  roles: Record<VoiceRole, VoiceRoleSetting>;
  speed: number | null; // Fish Audio only
}

export type TtsSettings = Record<PodcastProvider, Record<PodcastLanguage, VoiceEntry>>;

export interface TtsSettingsResponse {
  settings: TtsSettings;
  defaults: TtsSettings;
  updated_at: string | null;
  previews: Record<PodcastProvider, Record<PodcastLanguage, Record<PodcastStyle, unknown>>>;
  rates: Record<PodcastProvider, Record<PodcastLanguage, Record<PodcastStyle, number>>>;
  notes: Record<PodcastProvider, string>;
  warnings: string[];
}

export interface VoiceOption {
  id: string;
  name: string;
  languages: string[];
  gender: string | null;
  description: string;
  author: string | null;
  official: boolean;
  sample_url: string | null;
}

/** GET /api/version: which code the server runs. */
export interface VersionInfo {
  version: string;
  commit: string; // full SHA or "unknown"
  commit_short: string;
  commit_source: "render" | "env" | "local-git" | "unknown";
  branch: string | null;
  dirty: boolean | null;
  repository: string | null;
  commit_url: string | null;
}

export interface PodcastQueue {
  link_ids: number[];
  items: { link_id: number; added_at: string; link: Link }[];
  max_items: number;
}

type Localized = Record<"en" | "fr", string>;

export interface ExtensionSettings {
  podcast_started_text: Localized;
  open_link_label: Localized;
  about_pitch_text: Localized;
  defaults: { podcast_started_text: Localized; open_link_label: Localized; about_pitch_text: Localized };
  limits: { podcast_started_text: number; open_link_label: number; about_pitch_text: number };
  is_default: boolean;
  updated_at: string | null;
}

// ---------- RSS Feeds, Posts, Schedules & Inbox Messages ----------

const YT_BARE_HANDLE_RE = /^@[A-Za-z0-9._-]{3,30}$/;

export const isYouTubeChannelUrl = (value: string): boolean => {
  const trimmed = value.trim();
  if (YT_BARE_HANDLE_RE.test(trimmed)) return true;
  try {
    const u = new URL(trimmed);
    const host = u.hostname.toLowerCase();
    if (host !== "youtube.com" && host !== "www.youtube.com" && host !== "m.youtube.com") return false;
    const p = u.pathname;
    if (p.startsWith("/feeds/videos.xml")) return true;
    if (p.startsWith("/@") && p.length > 2) return true;
    return p.startsWith("/channel/") || p.startsWith("/c/") || p.startsWith("/user/");
  } catch {
    return false;
  }
};

export interface RssDailyCount {
  date: string; // YYYY-MM-DD
  collected: number;
  published: number;
  count: number;
}

export interface RssFeed {
  id: number;
  feed_url: string;
  site_url: string | null;
  title: string;
  kind: "rss" | "youtube";
  enabled: boolean;
  priority_weight: number; // 1 = Low, 2 = Normal, 3 = High
  project_ids: number[];
  post_count: number;
  week_total: number;
  week_collected: number;
  daily_counts: RssDailyCount[];
  last_checked_at: string | null;
  last_error: string | null;
  created_at: string;
}

export interface RssDiscoveredFeed {
  feed_url: string;
  site_url: string | null;
  title: string;
  kind: "rss" | "youtube";
  recent_items: number;
  week_total: number;
}

export interface RssPostHeader {
  id: number;
  feed_id: number;
  feed_title: string;
  feed_kind: "rss" | "youtube";
  site_url: string | null;
  project_ids: number[];
  url: string;
  title: string;
  video_id: string | null;
  published_at: string;
  collected_at: string;
  summary_excerpt: string | null;
  word_count: number;
  analysis_status: "none" | "done" | "error";
  podcasted_at: string | null;
}

export interface RssPostDetail extends RssPostHeader {
  content_text: string;
  analysis_error: string | null;
  analysis: {
    model: string;
    generated_at: string | null;
    sections: { prompt_id: number; title: string; content: string }[];
  } | null;
}

export interface PodcastSchedule {
  id?: number | null;
  name?: string;
  exists?: boolean;
  enabled: boolean;
  plan_allowed: boolean;
  timezone: string;
  times: string[];
  grouping_mode: "global" | "per_project";
  day_mode: "same_every_day" | "per_day";
  active_days: number[]; // 0=Mon .. 6=Sun
  project_ids: number[];
  feed_ids: number[];
  day_projects: Record<string, number[]>;
  provider: PodcastProvider;
  style: PodcastStyle;
  duration_minutes: 5 | 10 | 15 | 20;
  language?: PodcastLanguage;
  priority_prompt: string;
  min_post_words: number;
  max_posts_per_episode: number;
  last_slot_ran: string | null;
  last_run_at: string | null;
  created_at?: string | null;
}

export interface UserMessage {
  id: number;
  kind: string;
  title: string;
  body: string;
  action_target: string | null;
  meta: Record<string, unknown> | null;
  is_read: boolean;
  created_at: string;
}

export interface MessagesResponse {
  unread_count: number;
  messages: UserMessage[];
}

export type PlanTier = "free" | "admin" | "owner";

export interface RssPolicies {
  eager_mode_allowed: boolean;
  eager_plans: Record<PlanTier, boolean>;
  retention_days: Record<PlanTier, number | null>;
  auto_podcast_plans: Record<PlanTier, boolean>;
  auto_analyze_capture_plans?: Record<PlanTier, boolean>;
}

export interface ChatMessage {
  id: number;
  role: "user" | "assistant";
  content: string;
  model: string | null;
  created_at: string;
}

export interface ChatHistory {
  model: string;
  messages: ChatMessage[];
}

export interface ChatModelsConfig {
  models: Record<PlanTier, string>;
  default_model: string;
}

export type TextPlatform = "shared" | "web" | "extension" | "ios" | "android";

export interface UiTextItem {
  key: string;
  platform: TextPlatform;
  screen: string;
  max_length: number | null;
  values: Record<string, string>;
  defaults: Record<string, string>;
  modified: Record<string, boolean>;
  history_counts: Record<string, number>;
  placeholders: string[];
  updated_at: string | null;
  updated_by: string | null;
}

export interface UiTextListResponse {
  version: number;
  languages: string[];
  platforms: TextPlatform[];
  items: UiTextItem[];
}

export interface UiTextChangeInput {
  key: string;
  platform: string;
  lang: string;
  value: string;
}

export interface UiTextPlaceholderWarning {
  key: string;
  platform: string;
  lang: string;
  missing: string[];
}

export interface UiTextSaveResponse {
  updated: number;
  version: number;
  warnings: UiTextPlaceholderWarning[];
}

export interface UiTextHistoryItem {
  id: number;
  value: string;
  changed_at: string;
  changed_by: string | null;
}

export interface AdminPerfDbProbe {
  pings: number;
  min_ms: number;
  avg_ms: number;
  max_ms: number;
  counts_ms: number;
  table_counts: Record<string, number>;
}

export interface AdminPerfEndpoint {
  method: string;
  route: string;
  count: number;
  avg_ms: number;
  p50_ms: number;
  p95_ms: number;
  max_ms: number;
  avg_sql_count: number;
  max_sql_count: number;
  avg_sql_ms: number;
  avg_bytes: number;
}

export interface AdminPerfSlowRequest {
  ts: string;
  method: string;
  route: string;
  status: number;
  total_ms: number;
  sql_count: number;
  sql_ms: number;
  response_bytes: number;
}

export interface AdminPerformanceSnapshot {
  process: {
    uptime_seconds: number;
    rss_mb: number;
    python_version: string;
    db_dialect: string;
    db_pool: {
      type?: string;
      size?: number;
      checked_in?: number;
      checked_out?: number;
      overflow?: number;
    };
    sse_subscribers: number;
  };
  db_probe: AdminPerfDbProbe;
  summary: {
    sample_count: number;
    max_samples: number;
    slow_threshold_ms: number;
    slow_count: number;
    avg_ms: number;
    p50_ms: number;
    p95_ms: number;
    avg_sql_count: number;
    avg_sql_ms: number;
  };
  hints: { severity: "ok" | "warn"; area: string; en: string; fr: string }[];
  endpoints: AdminPerfEndpoint[];
  slow_requests: AdminPerfSlowRequest[];
}
