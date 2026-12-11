import type { AppConfig, Link, LinkInput, Me, Project, Prompt, PromptInput, TokenResponse } from "./types";
import type { Language } from "./i18n";

// Same origin by default (FastAPI serves this UI). Set VITE_API_BASE_URL to call another server.
const BASE_URL: string = import.meta.env.VITE_API_BASE_URL ?? "";
const TOKEN_STORAGE = "linksToken";

/** The app token given by the backend after Google sign-in (valid 365 days, revoked on sign-out). */
export const tokenStore = {
  get: (): string | null => localStorage.getItem(TOKEN_STORAGE),
  set: (token: string) => localStorage.setItem(TOKEN_STORAGE, token),
  clear: () => localStorage.removeItem(TOKEN_STORAGE),
};

export class ApiError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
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
    throw new ApiError(response.status, errorMessage(response.status, body));
  }
  return (response.status === 204 ? undefined : await response.json()) as T;
}

export const configApi = {
  get: () => request<AppConfig>("/api/config"),
};

export const authApi = {
  /** Web: exchange the Neon JWT for an app token. */
  session: (neonJwt: string) => request<TokenResponse>("/api/auth/session", { method: "POST" }, neonJwt),
  /** iPhone sign-in page: get the URL that sends the one-time code back to the app. */
  mobileAuthorize: (neonJwt: string, body: Record<string, string>) =>
    request<{ redirect_url: string }>("/api/auth/mobile/authorize", { method: "POST", body: JSON.stringify(body) }, neonJwt),
  logout: () => request<void>("/api/auth/logout", { method: "POST" }),
  me: () => request<Me>("/api/me"),
  updateMe: (language: Language) => request<Me>("/api/me", { method: "PATCH", body: JSON.stringify({ language }) }),
};

export const linksApi = {
  list: () => request<Link[]>("/api/links"),
  create: (input: LinkInput) => request<Link>("/api/links", { method: "POST", body: JSON.stringify(input) }),
  update: (id: number, input: Partial<LinkInput>) =>
    request<Link>(`/api/links/${id}`, { method: "PUT", body: JSON.stringify(input) }),
  remove: (id: number) => request<void>(`/api/links/${id}`, { method: "DELETE" }),
  /** Admin: runs the analysis again with the current prompts. Others: retry after an error (~5-15 s). */
  analyze: (id: number) => request<Link>(`/api/links/${id}/analyze`, { method: "POST" }),
  /** Puts the link in exactly these projects. */
  setProjects: (id: number, projectIds: number[]) =>
    request<Link>(`/api/links/${id}/projects`, { method: "PUT", body: JSON.stringify({ project_ids: projectIds }) }),
};

export const projectsApi = {
  list: () => request<Project[]>("/api/projects"),
  create: (name: string) => request<Project>("/api/projects", { method: "POST", body: JSON.stringify({ name }) }),
  rename: (id: number, name: string) =>
    request<Project>(`/api/projects/${id}`, { method: "PUT", body: JSON.stringify({ name }) }),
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
