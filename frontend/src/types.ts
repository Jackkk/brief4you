/** One answer of the AI analysis (one per enabled prompt). */
export interface AnalysisSection {
  prompt_id: number;
  title: string;
  content: string; // Markdown
}

export interface Analysis {
  model: string;
  generated_at: string; // ISO 8601, UTC
  sections: AnalysisSection[];
}

/** A saved link, exactly as returned by the backend. */
export interface Link {
  id: number;
  url: string;
  title: string | null;
  created_at: string; // ISO 8601, UTC
  updated_at: string;
  analysis_status: "none" | "done" | "error";
  analysis_error: string | null;
  analysis: Analysis | null;
}

export interface LinkInput {
  url: string;
  title?: string | null;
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
