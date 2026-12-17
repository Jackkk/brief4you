import { useCallback, useEffect, useState, type FormEvent } from "react";
import { podcastPromptApi, promptsApi } from "../api";
import type { PodcastPrompt, Prompt, PromptInput } from "../types";
import TtsSettingsEditor from "./TtsSettingsEditor";
import { useI18n } from "../i18n";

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
  const { t } = useI18n();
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
        placeholder={t("promptTitlePlaceholder")}
        value={title}
        onChange={(e) => setTitle(e.target.value)}
        required
        maxLength={200}
        aria-label="Prompt title"
      />
      <textarea
        placeholder={t("promptInstructionPlaceholder")}
        value={instruction}
        onChange={(e) => setInstruction(e.target.value)}
        required
        maxLength={4000}
        rows={3}
        aria-label="Prompt instruction"
      />
      <div className="row">
        <button type="submit" disabled={saving}>
          {saving ? t("saving") : submitLabel}
        </button>
        {onCancel && (
          <button type="button" className="secondary" onClick={onCancel}>
            {t("cancel")}
          </button>
        )}
      </div>
    </form>
  );
}

/** Add, edit, reorder, enable/disable and delete the prompts sent to Gemini for each video. */
export default function PromptsPage({ onError }: Props) {
  const { t } = useI18n();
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
      <p className="muted">{t("promptsIntro")}</p>

      <PromptForm submitLabel={t("addPrompt")} onSubmit={(input) => run(() => promptsApi.create(input))} />

      {loading ? (
        <p className="muted">{t("loading")}</p>
      ) : prompts.length === 0 ? (
        <p className="muted">{t("noPrompts")}</p>
      ) : (
        <ul className="link-list">
          {prompts.map((prompt, index) => (
            <li key={prompt.id} className={`link-item prompt-item${prompt.enabled ? "" : " disabled"}`}>
              {editingId === prompt.id ? (
                <PromptForm
                  initial={prompt}
                  submitLabel={t("save")}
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
                    <button className="secondary small" disabled={index === 0} onClick={() => void move(index, -1)} aria-label={t("moveUp")}>
                      ↑
                    </button>
                    <button
                      className="secondary small"
                      disabled={index === prompts.length - 1}
                      onClick={() => void move(index, 1)}
                      aria-label={t("moveDown")}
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
                      {t("enabled")}
                    </label>
                    <button className="secondary" onClick={() => setEditingId(prompt.id)}>
                      {t("edit")}
                    </button>
                    <button
                      className="danger"
                      onClick={() => {
                        if (confirm(t("confirmDeletePrompt", { title: prompt.title }))) void run(() => promptsApi.remove(prompt.id));
                      }}
                    >
                      {t("delete")}
                    </button>
                  </div>
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
      <PodcastPromptEditor onError={onError} />
      <TtsSettingsEditor onError={onError} />
    </>
  );
}

/** Admin: the guidelines Gemini follows when it writes a podcast script (one prompt for all podcasts). */
function PodcastPromptEditor({ onError }: Props) {
  const { t, lang } = useI18n();
  const [prompt, setPrompt] = useState<PodcastPrompt | null>(null);
  const [text, setText] = useState("");
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    podcastPromptApi
      .get()
      .then((p) => {
        setPrompt(p);
        setText(p.instruction);
      })
      .catch(onError);
  }, [onError]);

  const save = async (action: () => Promise<PodcastPrompt>) => {
    setSaving(true);
    try {
      const p = await action();
      setPrompt(p);
      setText(p.instruction);
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  const submit = (e: FormEvent) => {
    e.preventDefault();
    void save(() => podcastPromptApi.save(text.trim()));
  };

  return (
    <section className="podcast-prompt">
      <h2 className="podcast-heading">{t("podcastPromptTitle")}</h2>
      <p className="muted">{t("podcastPromptIntro")}</p>
      {prompt === null ? (
        <p className="muted">{t("loading")}</p>
      ) : (
        <form className="card prompt-form" onSubmit={submit}>
          <textarea
            value={text}
            onChange={(e) => setText(e.target.value)}
            required
            maxLength={8000}
            rows={14}
            aria-label={t("podcastPromptTitle")}
          />
          <div className="row">
            <button type="submit" disabled={saving || !text.trim() || text.trim() === prompt.instruction}>
              {saving ? t("saving") : t("save")}
            </button>
            <button
              type="button"
              className="secondary"
              disabled={saving || prompt.is_default}
              onClick={() => {
                if (confirm(t("confirmResetPodcastPrompt"))) void save(podcastPromptApi.reset);
              }}
            >
              {t("resetToDefault")}
            </button>
            <span className="muted small-text push-right">
              {prompt.is_default
                ? t("podcastPromptDefault")
                : prompt.updated_at && t("lastRefresh", { date: new Date(prompt.updated_at).toLocaleString(lang) })}
            </span>
          </div>
        </form>
      )}
    </section>
  );
}
