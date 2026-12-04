import { useState, type FormEvent } from "react";
import type { LinkInput } from "../types";

interface Props {
  initial?: LinkInput;
  submitLabel: string;
  onSubmit: (input: LinkInput) => Promise<boolean>;
  onCancel?: () => void;
}

/** Used both to add a new link and to edit an existing one. */
export default function LinkForm({ initial, submitLabel, onSubmit, onCancel }: Props) {
  const [url, setUrl] = useState(initial?.url ?? "");
  const [title, setTitle] = useState(initial?.title ?? "");
  const [saving, setSaving] = useState(false);

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setSaving(true);
    const ok = await onSubmit({ url: url.trim(), title: title.trim() || null });
    setSaving(false);
    if (ok && !initial) {
      setUrl("");
      setTitle("");
    }
  };

  return (
    <form className={initial ? "edit-form" : "card"} onSubmit={submit}>
      <div className="row">
        <input
          type="url"
          placeholder="https://…"
          value={url}
          onChange={(e) => setUrl(e.target.value)}
          required
          aria-label="URL"
        />
        <input
          type="text"
          placeholder="Title (optional)"
          value={title}
          onChange={(e) => setTitle(e.target.value)}
          aria-label="Title"
        />
        <button type="submit" disabled={saving}>
          {saving ? "Saving…" : submitLabel}
        </button>
        {onCancel && (
          <button type="button" className="secondary" onClick={onCancel}>
            Cancel
          </button>
        )}
      </div>
    </form>
  );
}
