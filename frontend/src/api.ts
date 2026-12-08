import type { Link, LinkInput, Prompt, PromptInput } from "./types";

// Same origin by default (FastAPI serves this UI). Set VITE_API_BASE_URL to call another server.
const BASE_URL: string = import.meta.env.VITE_API_BASE_URL ?? "";
const KEY_STORAGE = "linksApiKey";

export const apiKeyStore = {
  get: (): string | null => localStorage.getItem(KEY_STORAGE),
  set: (key: string) => localStorage.setItem(KEY_STORAGE, key),
  clear: () => localStorage.removeItem(KEY_STORAGE),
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

async function request<T>(path: string, init: RequestInit = {}): Promise<T> {
  const response = await fetch(`${BASE_URL}${path}`, {
    ...init,
    headers: {
      "Content-Type": "application/json",
      "X-API-Key": apiKeyStore.get() ?? "",
      ...init.headers,
    },
  });
  if (!response.ok) {
    const body = await response.json().catch(() => null);
    throw new ApiError(response.status, errorMessage(response.status, body));
  }
  return (response.status === 204 ? undefined : await response.json()) as T;
}

export const linksApi = {
  list: () => request<Link[]>("/api/links"),
  create: (input: LinkInput) => request<Link>("/api/links", { method: "POST", body: JSON.stringify(input) }),
  update: (id: number, input: Partial<LinkInput>) =>
    request<Link>(`/api/links/${id}`, { method: "PUT", body: JSON.stringify(input) }),
  remove: (id: number) => request<void>(`/api/links/${id}`, { method: "DELETE" }),
  /** Runs the transcript + Gemini analysis again with the current prompts (takes ~5-15 s). */
  analyze: (id: number) => request<Link>(`/api/links/${id}/analyze`, { method: "POST" }),
};

export const promptsApi = {
  list: () => request<Prompt[]>("/api/prompts"),
  create: (input: PromptInput) => request<Prompt>("/api/prompts", { method: "POST", body: JSON.stringify(input) }),
  update: (id: number, input: Partial<PromptInput>) =>
    request<Prompt>(`/api/prompts/${id}`, { method: "PUT", body: JSON.stringify(input) }),
  remove: (id: number) => request<void>(`/api/prompts/${id}`, { method: "DELETE" }),
};
