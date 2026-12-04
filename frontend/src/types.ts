/** A saved link, exactly as returned by the backend. */
export interface Link {
  id: number;
  url: string;
  title: string | null;
  created_at: string; // ISO 8601, UTC
  updated_at: string;
}

export interface LinkInput {
  url: string;
  title?: string | null;
}
