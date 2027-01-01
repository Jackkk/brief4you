import type {
  AdminDashboard, AdminPerfDbProbe, AdminPerformanceSnapshot, AdminUser, ChatHistory, ChatModelsConfig, DashboardPeriod, MessagesResponse, OwnerSettings, PodcastSchedule, PricingConfig,
  RssDiscoveredFeed, RssFeed, RssPolicies, RssPostDetail, RssPostHeader, UserMessage, VersionInfo,
  AppConfig, Chapters, DisplaySettings, ExtensionSettings, Link, PodcastQueue, LinkInput, Me, Podcast, PodcastEstimate, PodcastLanguage, PodcastOptions, PodcastPrompt, PodcastProvider,
  PodcastRequest, Project, Prompt, PromptInput, TokenResponse, TopicPodcastEstimate, TopicPodcastRequest,
  TtsSettings, TtsSettingsResponse,
  UiTextChangeInput, UiTextHistoryItem, UiTextListResponse, UiTextSaveResponse, VoiceEntry,
  SourceTextResponse, VoiceOption,
} from "./types";
import type { Language } from "./i18n";

// Same origin by default (FastAPI serves this UI). Set VITE_API_BASE_URL to call another server.
let BASE_URL: string = import.meta.env.VITE_API_BASE_URL ?? "";
const TOKEN_STORAGE = "linksToken";

interface TokenStorage {
  get: () => string | null;
  set: (token: string) => void;
  clear: () => void;
}

let tokens: TokenStorage = {
  get: () => localStorage.getItem(TOKEN_STORAGE),
  set: (token) => localStorage.setItem(TOKEN_STORAGE, token),
  clear: () => localStorage.removeItem(TOKEN_STORAGE),
};

/** The Chrome extension calls the Render server and keeps its token in chrome.storage. */
export function configureApi(options: { baseUrl?: string; tokens?: TokenStorage }) {
  if (options.baseUrl !== undefined) BASE_URL = options.baseUrl.replace(/\/+$/, "");
  if (options.tokens) tokens = options.tokens;
}

/** The app token given by the backend after Google sign-in (valid 365 days, revoked on sign-out). */
export const tokenStore: TokenStorage = {
  get: () => tokens.get(),
  set: (token) => tokens.set(token),
  clear: () => tokens.clear(),
};

export class ApiError extends Error {
  status: number;
  code: string | null; // machine code, e.g. "pdf_encrypted"
  constructor(status: number, message: string, code: string | null = null) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

function errorMessage(status: number, body: unknown): string {
  const detail = (body as { detail?: unknown } | null)?.detail;
  if (typeof detail === "string") return detail;
  if (Array.isArray(detail) && detail.length > 0) {
    const msg = String(detail[0]?.msg ?? "Invalid input");
    return msg.replace(/^Value error, /, "");
  }
  return `Request failed (HTTP ${status})`;
}

/** `bearer` overrides the stored app token (used with a Neon JWT during sign-in). */
async function request<T>(path: string, init: RequestInit = {}, bearer?: string): Promise<T> {
  const token = bearer ?? tokenStore.get();
  const response = await fetch(`${BASE_URL}${path}`, {
    ...init,
    headers: {
      "Content-Type": "application/json",
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
      ...init.headers,
    },
  });
  if (!response.ok) {
    const body = await response.json().catch(() => null);
    const code = (body as { code?: unknown } | null)?.code;
    throw new ApiError(response.status, errorMessage(response.status, body), typeof code === "string" ? code : null);
  }
  return (response.status === 204 ? undefined : await response.json()) as T;
}

export const configApi = {
  get: () => request<AppConfig>("/api/config"),
};

export const versionApi = {
  get: () => request<VersionInfo>("/api/version"),
};

export const authApi = {
  /** Web: exchange the Neon JWT for an app token. */
  session: (neonJwt: string) => request<TokenResponse>("/api/auth/session", { method: "POST" }, neonJwt),
  /** iPhone sign-in page: get the URL that sends the one-time code back to the app. */
  mobileAuthorize: (neonJwt: string, body: Record<string, string>) =>
    request<{ redirect_url: string }>("/api/auth/mobile/authorize", { method: "POST", body: JSON.stringify(body) }, neonJwt),
  /** Chrome extension: exchange the one-time code (+ PKCE verifier) for an app token. */
  mobileToken: (code: string, codeVerifier: string) =>
    request<TokenResponse>("/api/auth/mobile/token", {
      method: "POST",
      body: JSON.stringify({ code, code_verifier: codeVerifier }),
    }),
  logout: () => request<void>("/api/auth/logout", { method: "POST" }),
  deleteAccount: () => request<void>("/api/me", { method: "DELETE" }),
  me: () => request<Me>("/api/me"),
  updateMe: (
    language: Language,
    preferredLanguages?: string[],
    extras?: { platforms?: string[]; complete_onboarding?: boolean },
  ) =>
    request<Me>("/api/me", {
      method: "PATCH",
      body: JSON.stringify({
        language,
        ...(preferredLanguages ? { preferred_languages: preferredLanguages } : {}),
        ...(extras?.platforms ? { platforms: extras.platforms } : {}),
        ...(extras?.complete_onboarding ? { complete_onboarding: true } : {}),
      }),
    }),
  /** Anonymous ping recording requested UI language by platform (powers Admin → Languages). */
  recordLanguageRequest: (platform: "web" | "ios" | "android" | "extension", lang: string) =>
    fetch(`${BASE_URL}/api/languages/request`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ platform, lang }),
    }).catch(() => undefined),
};

export const linksApi = {
  /** Newest first; `limit` keeps only the latest ones. */
  list: (limit?: number) => request<Link[]>(`/api/links${limit ? `?limit=${limit}` : ""}`),
  get: (id: number, language?: string) =>
    request<Link>(`/api/links/${id}${language ? `?language=${encodeURIComponent(language)}` : ""}`),
  /** Translate an existing brief into `language` (returns cached brief instantly when already available). */
  translate: (id: number, language: string) =>
    request<Link>(`/api/links/${id}/translate`, { method: "POST", body: JSON.stringify({ language }) }),
  /** This page in my library (any YouTube URL form, else the exact URL), or null when not saved yet. */
  lookup: async (url: string) => {
    try {
      return await request<Link>(`/api/links/lookup?${new URLSearchParams({ url })}`);
    } catch (err) {
      if (err instanceof ApiError && err.status === 404) return null;
      throw err;
    }
  },
  create: (input: LinkInput) => request<Link>("/api/links", { method: "POST", body: JSON.stringify(input) }),
  update: (id: number, input: Partial<LinkInput>) =>
    request<Link>(`/api/links/${id}`, { method: "PUT", body: JSON.stringify(input) }),
  remove: (id: number) => request<void>(`/api/links/${id}`, { method: "DELETE" }),
  /** Admin: runs the analysis again with the current prompts. Others: retry after an error (~5-15 s). */
  analyze: (id: number) => request<Link>(`/api/links/${id}/analyze`, { method: "POST" }),
  /** Puts the link in exactly these projects. */
  setProjects: (id: number, projectIds: number[]) =>
    request<Link>(`/api/links/${id}/projects`, { method: "PUT", body: JSON.stringify({ project_ids: projectIds }) }),
  /** Cleaned web article text or PDF Markdown transcription (not available for videos). */
  sourceText: (id: number) => request<SourceTextResponse>(`/api/links/${id}/source-text`),
};

/** PDF documents: imported once, then used like any other library item (projects, summaries, podcasts). */
export const documentsApi = {
  /** Sends the raw file (not a form); the server keeps it privately. The analysis is a separate call. */
  /** `sourceUrl`: where the file came from (the extension, for a PDF behind a login); never downloaded by the server. */
  upload: (file: File, projectIds: number[], sourceUrl?: string) => {
    const query = new URLSearchParams({ filename: file.name });
    if (sourceUrl) query.set("source_url", sourceUrl);
    projectIds.forEach((id) => query.append("project_ids", String(id)));
    return request<Link>(`/api/documents?${query}`, { method: "POST", body: file, headers: { "Content-Type": "application/pdf" } });
  },
  fromUrl: (url: string, projectIds: number[]) =>
    request<Link>("/api/documents/from-url", { method: "POST", body: JSON.stringify({ url, project_ids: projectIds }) }),
  /** The PDF as an in-memory URL for the built-in viewer (revoke it when the viewer closes). */
  blobUrl: async (link: Link) => {
    const token = tokenStore.get();
    const response = await fetch(`${BASE_URL}/api/links/${link.id}/document`, {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    });
    if (!response.ok) {
      const body = await response.json().catch(() => null);
      throw new ApiError(response.status, errorMessage(response.status, body));
    }
    return URL.createObjectURL(await response.blob());
  },
  /** The PDF needs the token, so it is fetched, then opened or saved from memory. */
  open: async (link: Link, download: boolean) => {
    // Open the tab now: browsers block pop-ups opened after an await.
    const tab = download ? null : window.open("", "_blank");
    try {
      const token = tokenStore.get();
      const response = await fetch(`${BASE_URL}/api/links/${link.id}/document${download ? "?download=1" : ""}`, {
        headers: token ? { Authorization: `Bearer ${token}` } : {},
      });
      if (!response.ok) {
        const body = await response.json().catch(() => null);
        throw new ApiError(response.status, errorMessage(response.status, body));
      }
      const url = URL.createObjectURL(await response.blob());
      if (tab) {
        tab.location.href = url;
      } else {
        const a = document.createElement("a");
        a.href = url;
        a.download = link.document?.filename ?? "document.pdf";
        a.click();
      }
      setTimeout(() => URL.revokeObjectURL(url), 60_000);
    } catch (err) {
      tab?.close();
      throw err;
    }
  },
};

export const projectsApi = {
  list: () => request<Project[]>("/api/projects"),
  create: (name: string, language?: string) =>
    request<Project>("/api/projects", {
      method: "POST",
      body: JSON.stringify(language ? { name, language } : { name }),
    }),
  rename: (id: number, name: string, language?: string) =>
    request<Project>(`/api/projects/${id}`, {
      method: "PUT",
      body: JSON.stringify(language ? { name, language } : { name }),
    }),
  remove: (id: number) => request<void>(`/api/projects/${id}`, { method: "DELETE" }),
  links: (id: number) => request<Link[]>(`/api/projects/${id}/links`),
  addLinks: (id: number, linkIds: number[]) =>
    request<Project>(`/api/projects/${id}/links`, { method: "POST", body: JSON.stringify({ link_ids: linkIds }) }),
  removeLink: (id: number, linkId: number) => request<void>(`/api/projects/${id}/links/${linkId}`, { method: "DELETE" }),
  /** Writes the combined summary from the videos' saved analyses (~5-10 s). */
  summarize: (id: number) => request<Project>(`/api/projects/${id}/summary`, { method: "POST" }),
};

export const promptsApi = {
  list: () => request<Prompt[]>("/api/prompts"),
  create: (input: PromptInput) => request<Prompt>("/api/prompts", { method: "POST", body: JSON.stringify(input) }),
  update: (id: number, input: Partial<PromptInput>) =>
    request<Prompt>(`/api/prompts/${id}`, { method: "PUT", body: JSON.stringify(input) }),
  remove: (id: number) => request<void>(`/api/prompts/${id}`, { method: "DELETE" }),
};

export const podcastsApi = {
  options: () => request<PodcastOptions>("/api/podcasts/options"),
  /** Checks the selection and returns the maximum cost; nothing is reserved or generated. */
  estimate: (body: PodcastRequest) =>
    request<PodcastEstimate>("/api/podcasts/estimate", { method: "POST", body: JSON.stringify(body) }),
  /** Starts the job and answers at once (status "queued"); poll get() until "done" or "error". */
  create: (body: PodcastRequest) => request<Podcast>("/api/podcasts", { method: "POST", body: JSON.stringify(body) }),
  list: () => request<Podcast[]>("/api/podcasts"),
  get: (id: number) => request<Podcast>(`/api/podcasts/${id}`),
  /** `acceptPossibleRecharge` is required when the error says a provider may charge again. */
  retry: (id: number, acceptPossibleRecharge = false) =>
    request<Podcast>(`/api/podcasts/${id}/retry`, {
      method: "POST",
      body: JSON.stringify({ accept_possible_recharge: acceptPossibleRecharge }),
    }),
  remove: (id: number) => request<void>(`/api/podcasts/${id}`, { method: "DELETE" }),
  estimateTopic: (body: TopicPodcastRequest) =>
    request<TopicPodcastEstimate>("/api/podcasts/topic/estimate", { method: "POST", body: JSON.stringify(body) }),
  createTopic: (body: TopicPodcastRequest) =>
    request<Podcast>("/api/podcasts/topic", { method: "POST", body: JSON.stringify(body) }),
  /** A private link valid 30 minutes, usable by <audio> and downloads (no header needed). */
  audioUrl: (id: number, download = false) =>
    request<{ url: string; expires_at: string }>(`/api/podcasts/${id}/audio-url?download=${download ? 1 : 0}`, {
      method: "POST",
    }),
};

/** Items picked for the next podcast, from any project (shown ticked on the Podcast page). */
export const podcastQueueApi = {
  get: () => request<PodcastQueue>("/api/podcast-queue"),
  add: (linkIds: number[]) =>
    request<PodcastQueue>("/api/podcast-queue", { method: "POST", body: JSON.stringify({ link_ids: linkIds }) }),
  remove: (linkId: number) => request<PodcastQueue>(`/api/podcast-queue/${linkId}`, { method: "DELETE" }),
  clear: () => request<void>("/api/podcast-queue", { method: "DELETE" }),
};

/** Texts shown by the Chrome extension; admins can change them. */
export const extensionSettingsApi = {
  get: () => request<ExtensionSettings>("/api/extension-settings"),
  save: (body: Partial<Record<"podcast_started_text" | "open_link_label", Partial<Record<Language, string>>>>) =>
    request<ExtensionSettings>("/api/extension-settings", { method: "PUT", body: JSON.stringify(body) }),
  reset: () => request<ExtensionSettings>("/api/extension-settings", { method: "DELETE" }),
};

/** Signed audio links are relative to the API server. */
export const apiUrl = (path: string) => `${BASE_URL}${path}`;

export const podcastPromptApi = {
  get: () => request<PodcastPrompt>("/api/podcast-prompt"),
  save: (instruction: string) =>
    request<PodcastPrompt>("/api/podcast-prompt", { method: "PUT", body: JSON.stringify({ instruction }) }),
  reset: () => request<PodcastPrompt>("/api/podcast-prompt", { method: "DELETE" }),
};

export const topicPodcastPromptApi = {
  get: () => request<PodcastPrompt>("/api/topic-podcast-prompt"),
  save: (instruction: string) =>
    request<PodcastPrompt>("/api/topic-podcast-prompt", { method: "PUT", body: JSON.stringify({ instruction }) }),
  reset: () => request<PodcastPrompt>("/api/topic-podcast-prompt", { method: "DELETE" }),
};

/** Admin: voices, delivery direction and speed sent to the text-to-speech providers. */
export const ttsSettingsApi = {
  get: () => request<TtsSettingsResponse>("/api/podcast-tts-settings"),
  save: (provider: PodcastProvider, language: PodcastLanguage, entry: Partial<VoiceEntry>) =>
    request<TtsSettingsResponse>("/api/podcast-tts-settings", {
      method: "PUT",
      body: JSON.stringify({ [provider]: { [language]: entry } } as Partial<TtsSettings>),
    }),
  reset: (provider: PodcastProvider, language: PodcastLanguage) =>
    request<TtsSettingsResponse>(`/api/podcast-tts-settings?provider=${provider}&language=${language}`, {
      method: "DELETE",
    }),
  voices: (provider: PodcastProvider, language: PodcastLanguage, q: string, official: boolean) =>
    request<{ voices: VoiceOption[]; note: string | null }>(
      `/api/podcast-voices?provider=${provider}&language=${language}&q=${encodeURIComponent(q)}&official=${official}`,
    ),
};

/** Video chapters. GET never costs anything; POST makes them the first time (paid once per video, up to ~1 min). */
export const chaptersApi = {
  get: (linkId: number) => request<Chapters>(`/api/links/${linkId}/chapters`),
  build: async (linkId: number, force = false): Promise<Chapters> => {
    // 202 = someone else is making them: the body is the "pending" status, poll get().
    return request<Chapters>(`/api/links/${linkId}/chapters${force ? "?force=true" : ""}`, { method: "POST" });
  },
};

export const displaySettingsApi = {
  get: () => request<DisplaySettings>("/api/display-settings"),
  save: (body: Partial<Pick<DisplaySettings, "default_library_view" | "list_thumbnail_width" | "gallery_card_min_width">>) =>
    request<DisplaySettings>("/api/display-settings", { method: "PUT", body: JSON.stringify(body) }),
  reset: () => request<DisplaySettings>("/api/display-settings", { method: "DELETE" }),
};

export const chapterPromptApi = {
  get: () => request<PodcastPrompt>("/api/chapter-prompt"),
  save: (instruction: string) =>
    request<PodcastPrompt>("/api/chapter-prompt", { method: "PUT", body: JSON.stringify({ instruction }) }),
  reset: () => request<PodcastPrompt>("/api/chapter-prompt", { method: "DELETE" }),
};

export const adminApi = {
  dashboard: (period: DashboardPeriod) => request<AdminDashboard>(`/api/admin/dashboard?period=${period}`),
  users: () => request<AdminUser[]>("/api/admin/users"),
  setUserRole: (userId: string, role: "user" | "admin") =>
    request<AdminUser>(`/api/admin/users/${encodeURIComponent(userId)}/role`, {
      method: "PATCH",
      body: JSON.stringify({ role }),
    }),
  getOwnerSettings: () => request<OwnerSettings>("/api/admin/owner-settings"),
  saveOwnerSettings: (body: {
    admin_can_see_costs?: boolean;
    pricing?: Partial<PricingConfig>;
    reset_pricing?: boolean;
  }) =>
    request<OwnerSettings>("/api/admin/owner-settings", {
      method: "PUT",
      body: JSON.stringify(body),
    }),
  getRssPolicies: () => request<RssPolicies>("/api/admin/rss-policies"),
  getChatModels: () => request<ChatModelsConfig>("/api/admin/chat-models"),
  saveChatModels: (body: Partial<Record<"free" | "admin" | "owner", string>>) =>
    request<ChatModelsConfig>("/api/admin/chat-models", {
      method: "PUT",
      body: JSON.stringify(body),
    }),
  getConfig: () => request<{ effective: Record<string, string | number>; overrides: Record<string, string | number>; defaults: Record<string, string | number> }>("/api/admin/config"),
  saveConfig: (body: { values?: Record<string, string | number | null>; reset?: boolean }) =>
    request<{ effective: Record<string, string | number>; overrides: Record<string, string | number>; defaults: Record<string, string | number> }>("/api/admin/config", {
      method: "PUT",
      body: JSON.stringify(body),
    }),
  saveRssPolicies: (body: Partial<RssPolicies> | Record<string, unknown>) =>
    request<RssPolicies>("/api/admin/rss-policies", {
      method: "PUT",
      body: JSON.stringify(body),
    }),
  performance: () => request<AdminPerformanceSnapshot>("/api/admin/performance"),
  resetPerformance: () => request<{ ok: boolean }>("/api/admin/performance/reset", { method: "POST" }),
  probePerformance: () => request<AdminPerfDbProbe>("/api/admin/performance/probe", { method: "POST" }),
};

export interface SharedBriefInfo {
  slug: string;
  path: string;
  created_at: string;
}

export interface SharedBriefData {
  slug: string;
  source_type: "youtube" | "web" | "pdf";
  title: string;
  url: string;
  video_id: string | null;
  thumbnail_url: string | null;
  duration_seconds: number | null;
  embeddable: boolean | null;
  language: "en" | "fr";
  analysis: {
    model: string;
    language: "en" | "fr";
    generated_at: string;
    sections: { prompt_id: number; title: string; content: string }[];
  } | null;
  chapters: { start_seconds: number; title: string }[];
}

export const shareApi = {
  get: (linkId: number) => request<SharedBriefInfo | null>(`/api/links/${linkId}/share`),
  create: (linkId: number) => request<SharedBriefInfo>(`/api/links/${linkId}/share`, { method: "POST" }),
  remove: (linkId: number) => request<void>(`/api/links/${linkId}/share`, { method: "DELETE" }),
  readPublic: (slug: string) => request<SharedBriefData>(`/api/share/${encodeURIComponent(slug)}`),
};

export interface RssConfig {
  enabled: boolean;
  feed_url: string | null;
}

export const rssApi = {
  get: () => request<RssConfig>("/api/podcasts/rss-config"),
  enableOrRotate: () => request<RssConfig>("/api/podcasts/rss-config", { method: "POST" }),
  disable: () => request<void>("/api/podcasts/rss-config", { method: "DELETE" }),
};

export interface DemoBriefData {
  available: boolean;
  video_id?: string;
  language?: "en" | "fr";
  thumbnail_url?: string | null;
  duration_seconds?: number | null;
  sections?: { prompt_id: number; title: string; content: string }[];
  chapters?: { start_seconds: number; title: string }[];
}

export const demoBriefApi = {
  get: () => request<DemoBriefData>("/api/demo-brief"),
};

export const rssFeedsApi = {
  discover: (url: string) =>
    request<RssDiscoveredFeed[]>("/api/rss/discover", { method: "POST", body: JSON.stringify({ url }) }),
  list: (projectId?: number) =>
    request<RssFeed[]>(`/api/rss/feeds${projectId != null ? `?project_id=${projectId}` : ""}`),
  create: (body: { url: string; title?: string | null; project_ids?: number[]; priority_weight?: number }) =>
    request<RssFeed>("/api/rss/feeds", { method: "POST", body: JSON.stringify(body) }),
  update: (id: number, body: { title?: string; enabled?: boolean; priority_weight?: number; project_ids?: number[] }) =>
    request<RssFeed>(`/api/rss/feeds/${id}`, { method: "PATCH", body: JSON.stringify(body) }),
  remove: (id: number) => request<void>(`/api/rss/feeds/${id}`, { method: "DELETE" }),
  pollAll: () => request<{ checked_feeds: number; new_posts: number }>("/api/rss/feeds/poll", { method: "POST" }),
  pollOne: (id: number) => request<{ new_posts: number; feed: RssFeed }>(`/api/rss/feeds/${id}/poll`, { method: "POST" }),
  listPosts: (params?: { feedId?: number; projectId?: number; limit?: number }) => {
    const q = new URLSearchParams();
    if (params?.feedId != null) q.set("feed_id", String(params.feedId));
    if (params?.projectId != null) q.set("project_id", String(params.projectId));
    if (params?.limit != null) q.set("limit", String(params.limit));
    const qs = q.toString();
    return request<RssPostHeader[]>(`/api/rss/posts${qs ? `?${qs}` : ""}`);
  },
  getPost: (id: number) => request<RssPostDetail>(`/api/rss/posts/${id}`),
  summarizePost: (id: number) => request<RssPostDetail>(`/api/rss/posts/${id}/summarize`, { method: "POST" }),
};

export const podcastSchedulesApi = {
  list: () => request<PodcastSchedule[]>("/api/podcast-schedules"),
  create: (body: Partial<PodcastSchedule>) =>
    request<PodcastSchedule>("/api/podcast-schedules", { method: "POST", body: JSON.stringify(body) }),
  update: (id: number, body: Partial<PodcastSchedule>) =>
    request<PodcastSchedule>(`/api/podcast-schedules/${id}`, { method: "PUT", body: JSON.stringify(body) }),
  remove: (id: number) => request<void>(`/api/podcast-schedules/${id}`, { method: "DELETE" }),
  runNow: (id: number) =>
    request<{ created_podcast_ids: number[]; skipped_reason: string | null }>(`/api/podcast-schedules/${id}/run-now`, {
      method: "POST",
    }),
};

export const podcastScheduleApi = {
  get: () => request<PodcastSchedule>("/api/podcast-schedule"),
  save: (body: Partial<PodcastSchedule>) =>
    request<PodcastSchedule>("/api/podcast-schedule", { method: "PUT", body: JSON.stringify(body) }),
  remove: () => request<void>("/api/podcast-schedule", { method: "DELETE" }),
  runNow: () =>
    request<{ created_podcast_ids: number[]; skipped_reason: string | null }>("/api/podcast-schedule/run-now", {
      method: "POST",
    }),
};

export const messagesApi = {
  list: () => request<MessagesResponse>("/api/messages"),
  markRead: (id: number) => request<UserMessage>(`/api/messages/${id}/read`, { method: "POST" }),
  markAllRead: () => request<{ ok: boolean }>("/api/messages/read-all", { method: "POST" }),
  remove: (id: number) => request<void>(`/api/messages/${id}`, { method: "DELETE" }),
};

export interface ServerTimeReclaimedWindow {
  window: "month" | "all";
  total_saved_seconds: number;
  brief_count: number;
  brief_original_seconds: number;
  brief_read_seconds: number;
  brief_saved_seconds: number;
  podcast_count: number;
  podcast_source_seconds: number;
  podcast_audio_seconds: number;
  podcast_saved_seconds: number;
  next_milestone_hours: number | null;
  milestone_progress: number;
  reached_milestone_hours: number | null;
}

export interface ServerTimeReclaimedResponse {
  month: ServerTimeReclaimedWindow;
  all: ServerTimeReclaimedWindow;
  computed_at: string;
}

export const statsApi = {
  timeReclaimed: () => request<ServerTimeReclaimedResponse>("/api/stats/time-reclaimed"),
};

export const chatApi = {
  get: (linkId: number) => request<ChatHistory>(`/api/links/${linkId}/chat`),
  send: (linkId: number, message: string) =>
    request<ChatHistory>(`/api/links/${linkId}/chat`, {
      method: "POST",
      body: JSON.stringify({ message }),
    }),
  clear: (linkId: number) => request<void>(`/api/links/${linkId}/chat`, { method: "DELETE" }),
};

export interface UiTextReviewItem {
  key: string;
  platform: string;
  screen: string;
  en: string;
  target: string;
  status: "flagged" | "keep" | "resolved";
  note: string;
  suggestion: string;
  updated_at: string | null;
}

export interface UiTextReviewResponse {
  lang: string;
  total: number;
  resolved: number;
  checked_count?: number;
  skipped_count?: number;
  items: UiTextReviewItem[];
}

export const textsApi = {
  listAdmin: () => request<UiTextListResponse>("/api/admin/texts"),
  saveAdmin: (changes: UiTextChangeInput[]) =>
    request<UiTextSaveResponse>("/api/admin/texts", {
      method: "PUT",
      body: JSON.stringify({ changes }),
    }),
  history: (key: string, platform: string, lang: string) => {
    const q = new URLSearchParams({ key, platform, lang });
    return request<{ items: UiTextHistoryItem[] }>(`/api/admin/texts/history?${q.toString()}`);
  },
  reset: (key: string, platform: string, lang: string) =>
    request<{ updated: number; version: number; value?: string }>("/api/admin/texts/reset", {
      method: "POST",
      body: JSON.stringify({ key, platform, lang }),
    }),
  addLanguage: (lang: string, label: string) =>
    request<{ lang: string; added: number; total: number; version: number }>("/api/admin/texts/languages", {
      method: "POST",
      body: JSON.stringify({ lang, label }),
    }),
  reviewSummaries: () =>
    request<{ summaries: Record<string, { total: number; resolved: number }> }>("/api/admin/texts/reviews"),
  reviewItems: (lang: string) =>
    request<UiTextReviewResponse>(`/api/admin/texts/review/items?lang=${encodeURIComponent(lang)}`),
  reviewLanguage: (lang: string, label: string) =>
    request<UiTextReviewResponse>("/api/admin/texts/review", {
      method: "POST",
      body: JSON.stringify({ lang, label }),
    }),
  reviewProgress: (lang: string) =>
    request<{ checked: number; total: number; percent: number; running?: boolean }>(
      `/api/admin/texts/review/progress?lang=${encodeURIComponent(lang)}`,
    ),
  editReviewItem: (key: string, platform: string, lang: string, value: string) =>
    request<{ value: string; review: UiTextReviewResponse }>("/api/admin/texts/review/edit", {
      method: "POST",
      body: JSON.stringify({ key, platform, lang, value }),
    }),
  setReviewKeep: (key: string, platform: string, lang: string, keep: boolean) =>
    request<UiTextReviewResponse>("/api/admin/texts/review/keep", {
      method: "POST",
      body: JSON.stringify({ key, platform, lang, keep }),
    }),
  translateReviewItem: (key: string, platform: string, lang: string, label: string) =>
    request<{ value: string; review: UiTextReviewResponse }>("/api/admin/texts/review/translate", {
      method: "POST",
      body: JSON.stringify({ key, platform, lang, label }),
    }),
  getReviewSettings: () =>
    request<{
      international_words: string[];
      default_international_words: string[];
      prompt: string;
      default_prompt: string;
      is_default_words: boolean;
      is_default_prompt: boolean;
    }>("/api/admin/texts/review/settings"),
  saveReviewSettings: (body: { international_words?: string[]; prompt?: string }) =>
    request<{
      international_words: string[];
      default_international_words: string[];
      prompt: string;
      default_prompt: string;
      is_default_words: boolean;
      is_default_prompt: boolean;
    }>("/api/admin/texts/review/settings", {
      method: "PUT",
      body: JSON.stringify(body),
    }),
  resetReviewSettings: () =>
    request<{
      international_words: string[];
      default_international_words: string[];
      prompt: string;
      default_prompt: string;
      is_default_words: boolean;
      is_default_prompt: boolean;
    }>("/api/admin/texts/review/settings", { method: "DELETE" }),
};
