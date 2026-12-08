import { useCallback, useEffect, useState, type FormEvent } from "react";
import { promptsApi } from "../api";
import type { Prompt, PromptInput } from "../types";

interface Props {
  onError: (err: unknown) => void;
}

interface FormProps {
  initial?: PromptInput;
  submitLabel: string;
  onSubmit: (input: PromptInput) => Promise<boolean>;
  onCancel?: () => void;
}

function PromptForm({ initial, submitLabel, onSubmit, onCancel }: FormProps) {
  const [title, setTitle] = useState(initial?.title ?? "");
  const [instruction, setInstruction] = useState(initial?.instruction ?? "");
  const [saving, setSaving] = useState(false);

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setSaving(true);
    const ok = await onSubmit({ title: title.trim(), instruction: instruction.trim() });
    setSaving(false);
    if (ok && !initial) {
      setTitle("");
      setInstruction("");
    }
  };

  return (
    <form className={initial ? "prompt-form" : "card prompt-form"} onSubmit={submit}>
      <input
        type="text"
        placeholder="Section title, e.g. Key quotes"
        value={title}
        onChange={(e) => setTitle(e.target.value)}
        required
        maxLength={200}
        aria-label="Prompt title"
      />
      <textarea
        placeholder="Instruction for Gemini, e.g. List the 3 most memorable quotes of the video."
        value={instruction}
        onChange={(e) => setInstruction(e.target.value)}
        required
        maxLength={4000}
        rows={3}
        aria-label="Prompt instruction"
      />
      <div className="row">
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

/** Add, edit, reorder, enable/disable and delete the prompts sent to Gemini for each video. */
export default function PromptsPage({ onError }: Props) {
  const [prompts, setPrompts] = useState<Prompt[]>([]);
  const [loading, setLoading] = useState(true);
  const [editingId, setEditingId] = useState<number | null>(null);

  const load = useCallback(async () => {
    try {
      setPrompts(await promptsApi.list());
    } catch (err) {
      onError(err);
    } finally {
      setLoading(false);
    }
  }, [onError]);

  useEffect(() => {
    void load();
  }, [load]);

  const run = async (action: () => Promise<unknown>): Promise<boolean> => {
    try {
      await action();
      await load();
      return true;
    } catch (err) {
      onError(err);
      return false;
    }
  };

  // Swap a prompt with its neighbour, then save the new positions (1, 2, 3, …).
  const move = (index: number, delta: number) =>
    run(async () => {
      const order = [...prompts];
      [order[index], order[index + delta]] = [order[index + delta], order[index]];
      const changes = order
        .map((p, i) => ({ p, position: i + 1 }))
        .filter(({ p, position }) => p.position !== position);
      for (const { p, position } of changes) await promptsApi.update(p.id, { position });
    });

  return (
    <>
      <p className="muted">
        For every YouTube video, Gemini answers each <strong>enabled</strong> prompt below, in this order. Each answer
        becomes a section of the analysis. Changes apply to new links and when you press <em>Re-analyze</em>.
      </p>

      <PromptForm submitLabel="Add prompt" onSubmit={(input) => run(() => promptsApi.create(input))} />

      {loading ? (
        <p className="muted">Loading…</p>
      ) : prompts.length === 0 ? (
        <p className="muted">No prompts yet. Add one above.</p>
      ) : (
        <ul className="link-list">
          {prompts.map((prompt, index) => (
            <li key={prompt.id} className={`link-item prompt-item${prompt.enabled ? "" : " disabled"}`}>
              {editingId === prompt.id ? (
                <PromptForm
                  initial={prompt}
                  submitLabel="Save"
                  onCancel={() => setEditingId(null)}
                  onSubmit={async (input) => {
                    const ok = await run(() => promptsApi.update(prompt.id, input));
                    if (ok) setEditingId(null);
                    return ok;
                  }}
                />
              ) : (
                <div className="link-main">
                  <div className="order-buttons">
                    <button className="secondary small" disabled={index === 0} onClick={() => void move(index, -1)} aria-label="Move up">
                      ↑
                    </button>
                    <button
                      className="secondary small"
                      disabled={index === prompts.length - 1}
                      onClick={() => void move(index, 1)}
                      aria-label="Move down"
                    >
                      ↓
                    </button>
                  </div>
                  <div className="link-info">
                    <div className="prompt-title">{prompt.title}</div>
                    <div className="prompt-instruction">{prompt.instruction}</div>
                  </div>
                  <div className="link-actions">
                    <label className="toggle">
                      <input
                        type="checkbox"
                        checked={prompt.enabled}
                        onChange={(e) => void run(() => promptsApi.update(prompt.id, { enabled: e.target.checked }))}
                      />
                      Enabled
                    </label>
                    <button className="secondary" onClick={() => setEditingId(prompt.id)}>
                      Edit
                    </button>
                    <button
                      className="danger"
                      onClick={() => {
                        if (confirm(`Delete the prompt "${prompt.title}"?`)) void run(() => promptsApi.remove(prompt.id));
                      }}
                    >
                      Delete
                    </button>
                  </div>
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
    </>
  );
}
