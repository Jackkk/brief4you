import { useCallback, useEffect, useState, type FormEvent } from "react";
import { chapterPromptApi, displaySettingsApi, extensionSettingsApi, podcastPromptApi, promptsApi, topicPodcastPromptApi } from "../api";
import type { DisplaySettings, ExtensionSettings, LibraryView, PodcastPrompt, Prompt, PromptInput } from "../types";
import { publishDisplaySettings } from "../displaySettings";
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
  const { t, lang } = useI18n();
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
      <InstructionEditor
        onError={onError}
        api={podcastPromptApi}
        title={t("podcastPromptTitle")}
        intro={t("podcastPromptIntro")}
        confirmReset={t("confirmResetPodcastPrompt")}
      />
      <InstructionEditor
        onError={onError}
        api={topicPodcastPromptApi}
        title={lang === "fr" ? "Podcasts à la volée (sujet libre)" : "On-the-fly podcasts"}
        intro={lang === "fr"
          ? "Texte optionnel ajouté tout en haut du prompt utilisateur avant l'envoi au modèle. Laissez vide pour n'ajouter aucune consigne."
          : "Optional instruction prepended at the top of the user prompt before sending to the LLM. Leave empty to add nothing."}
        confirmReset={lang === "fr" ? "Vider ce prompt ?" : "Clear this prompt?"}
        allowEmpty
        placeholder={lang === "fr"
          ? "Ex. : Adopte un ton clair et pédagogique, utilise des analogies concrètes et évite le jargon inutile…"
          : "e.g. Keep the tone crisp and engaging, favor concrete analogies, and avoid unnecessary jargon…"}
      />
      <TtsSettingsEditor onError={onError} />
      <InstructionEditor
        onError={onError}
        api={chapterPromptApi}
        title={t("chapterPromptTitle")}
        intro={t("chapterPromptIntro")}
        confirmReset={t("confirmResetChapterPrompt")}
      />
      <DisplaySettingsEditor onError={onError} />
      <ExtensionTextsEditor onError={onError} />
    </>
  );
}

interface InstructionApi {
  get: () => Promise<PodcastPrompt>;
  save: (instruction: string) => Promise<PodcastPrompt>;
  reset: () => Promise<PodcastPrompt>;
}

/** Admin: one shared instruction for Gemini (podcast scripts, video chapters), with "restore default". */
function InstructionEditor({
  onError,
  api,
  title,
  intro,
  confirmReset,
  allowEmpty = false,
  placeholder,
}: Props & { api: InstructionApi; title: string; intro: string; confirmReset: string; allowEmpty?: boolean; placeholder?: string }) {
  const { t, lang } = useI18n();
  const [prompt, setPrompt] = useState<PodcastPrompt | null>(null);
  const [text, setText] = useState("");
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    api
      .get()
      .then((p) => {
        setPrompt(p);
        setText(p.instruction);
      })
      .catch(onError);
  }, [api, onError]);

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
    void save(() => api.save(text.trim()));
  };

  return (
    <section className="podcast-prompt">
      <h2 className="podcast-heading">{title}</h2>
      <p className="muted">{intro}</p>
      {prompt === null ? (
        <p className="muted">{t("loading")}</p>
      ) : (
        <form className="card prompt-form" onSubmit={submit}>
          <textarea
            value={text}
            onChange={(e) => setText(e.target.value)}
            required={!allowEmpty}
            maxLength={8000}
            rows={allowEmpty ? 6 : 14}
            placeholder={placeholder}
            aria-label={title}
          />
          <div className="row">
            <button type="submit" disabled={saving || (!allowEmpty && !text.trim()) || text.trim() === prompt.instruction}>
              {saving ? t("saving") : t("save")}
            </button>
            <button
              type="button"
              className="secondary"
              disabled={saving || prompt.is_default}
              onClick={() => {
                if (confirm(confirmReset)) void save(api.reset);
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

/** Admin: how the library looks by default (everyone can still switch view in their own browser). */
function DisplaySettingsEditor({ onError }: Props) {
  const { t, lang } = useI18n();
  const [settings, setSettings] = useState<DisplaySettings | null>(null);
  const [view, setView] = useState<LibraryView>("thumbnails");
  const [listWidth, setListWidth] = useState(120);
  const [cardWidth, setCardWidth] = useState(280);
  const [saving, setSaving] = useState(false);

  const show = useCallback((s: DisplaySettings) => {
    setSettings(s);
    setView(s.default_library_view);
    setListWidth(s.list_thumbnail_width);
    setCardWidth(s.gallery_card_min_width);
  }, []);

  useEffect(() => {
    displaySettingsApi.get().then(show).catch(onError);
  }, [show, onError]);

  const save = async (action: () => Promise<DisplaySettings>) => {
    setSaving(true);
    try {
      const s = await action();
      show(s);
      publishDisplaySettings(s);
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  const submit = (e: FormEvent) => {
    e.preventDefault();
    void save(() =>
      displaySettingsApi.save({
        default_library_view: view,
        list_thumbnail_width: listWidth,
        gallery_card_min_width: cardWidth,
      }),
    );
  };

  const changed =
    settings !== null &&
    (view !== settings.default_library_view ||
      listWidth !== settings.list_thumbnail_width ||
      cardWidth !== settings.gallery_card_min_width);
  const views: [LibraryView, string][] = [
    ["list", t("viewList")],
    ["thumbnails", t("viewThumbnails")],
    ["gallery", t("viewGallery")],
  ];

  return (
    <section className="podcast-prompt">
      <h2 className="podcast-heading">{t("displayTitle")}</h2>
      <p className="muted">{t("displayIntro")}</p>
      {settings === null ? (
        <p className="muted">{t("loading")}</p>
      ) : (
        <form className="card display-form" onSubmit={submit}>
          <div className="chip-picker" role="group" aria-label={t("displayDefaultView")}>
            <span className="muted">{t("displayDefaultView")}</span>
            {views.map(([value, label]) => (
              <button
                type="button"
                key={value}
                className={view === value ? "chip on" : "chip"}
                aria-pressed={view === value}
                onClick={() => setView(value)}
              >
                {label}
              </button>
            ))}
          </div>
          <label className="range-field">
            <span>{t("displayListWidth")}</span>
            <input type="range" min={60} max={200} step={4} value={listWidth} onChange={(e) => setListWidth(Number(e.target.value))} />
            <output>{listWidth} px</output>
          </label>
          <label className="range-field">
            <span>{t("displayCardWidth")}</span>
            <input type="range" min={160} max={480} step={8} value={cardWidth} onChange={(e) => setCardWidth(Number(e.target.value))} />
            <output>{cardWidth} px</output>
          </label>
          <div className="display-preview" aria-hidden="true">
            <span style={{ width: listWidth }} />
            <span style={{ width: Math.min(cardWidth, 320) }} />
          </div>
          <p className="muted small-text">{t("displayRatioNote")}</p>
          <div className="row">
            <button type="submit" disabled={saving || !changed}>
              {saving ? t("saving") : t("save")}
            </button>
            <button
              type="button"
              className="secondary"
              disabled={saving || settings.is_default}
              onClick={() => void save(displaySettingsApi.reset)}
            >
              {t("resetToDefault")}
            </button>
            <span className="muted small-text push-right">
              {settings.is_default
                ? t("displayDefault")
                : settings.updated_at && t("lastRefresh", { date: new Date(settings.updated_at).toLocaleString(lang) })}
            </span>
          </div>
        </form>
      )}
    </section>
  );
}

type ExtensionTexts = Pick<ExtensionSettings, "podcast_started_text" | "open_link_label" | "about_pitch_text">;

/** Admin: configurable UI texts (Chrome extension podcast notice, link label, and About popup pitch) in EN + FR. */
function ExtensionTextsEditor({ onError }: Props) {
  const { t, lang } = useI18n();
  const [settings, setSettings] = useState<ExtensionSettings | null>(null);
  const [texts, setTexts] = useState<ExtensionTexts | null>(null);
  const [saving, setSaving] = useState(false);

  const show = useCallback((s: ExtensionSettings) => {
    setSettings(s);
    setTexts({
      podcast_started_text: { ...s.podcast_started_text },
      open_link_label: { ...s.open_link_label },
      about_pitch_text: { ...s.about_pitch_text },
    });
  }, []);

  useEffect(() => {
    extensionSettingsApi.get().then(show).catch(onError);
  }, [show, onError]);

  const save = async (action: () => Promise<ExtensionSettings>) => {
    setSaving(true);
    try {
      show(await action());
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  const edit = (key: keyof ExtensionTexts, language: "en" | "fr", value: string) =>
    setTexts((current) => current && { ...current, [key]: { ...current[key], [language]: value } });

  const changed = settings && texts && JSON.stringify(texts) !== JSON.stringify({
    podcast_started_text: settings.podcast_started_text,
    open_link_label: settings.open_link_label,
    about_pitch_text: settings.about_pitch_text,
  });

  return (
    <section className="podcast-prompt">
      <h2 className="podcast-heading">{t("extTextsTitle")}</h2>
      <p className="muted">{t("extTextsIntro")}</p>
      {settings === null || texts === null ? (
        <p className="muted">{t("loading")}</p>
      ) : (
        <form
          className="card prompt-form ext-texts"
          onSubmit={(e: FormEvent) => {
            e.preventDefault();
            void save(() => extensionSettingsApi.save(texts));
          }}
        >
          {(["en", "fr"] as const).map((language) => (
            <fieldset key={language} className="ext-texts-lang">
              <legend>{language === "en" ? "English" : "Français"}</legend>
              <label>
                <span>{t("extStartedText")}</span>
                <textarea
                  rows={2}
                  maxLength={settings.limits.podcast_started_text}
                  value={texts.podcast_started_text[language]}
                  placeholder={settings.defaults.podcast_started_text[language]}
                  onChange={(e) => edit("podcast_started_text", language, e.target.value)}
                />
              </label>
              <label>
                <span>{t("extLinkLabel")}</span>
                <input
                  maxLength={settings.limits.open_link_label}
                  value={texts.open_link_label[language]}
                  placeholder={settings.defaults.open_link_label[language]}
                  onChange={(e) => edit("open_link_label", language, e.target.value)}
                />
              </label>
              <label>
                <span>{lang === "fr" ? "Texte de présentation (À propos)" : "About popup pitch text"}</span>
                <textarea
                  rows={2}
                  maxLength={settings.limits.about_pitch_text}
                  value={texts.about_pitch_text[language]}
                  placeholder={settings.defaults.about_pitch_text[language]}
                  onChange={(e) => edit("about_pitch_text", language, e.target.value)}
                />
              </label>
              <p className="ext-preview small-text" aria-label={t("extPreview")}>
                {texts.podcast_started_text[language] || settings.defaults.podcast_started_text[language]}{" "}
                <span className="link-button">
                  {texts.open_link_label[language] || settings.defaults.open_link_label[language]} →
                </span>
              </p>
            </fieldset>
          ))}
          <p className="muted small-text">{t("extEmptyNote")}</p>
          <div className="row">
            <button type="submit" disabled={saving || !changed}>
              {saving ? t("saving") : t("save")}
            </button>
            <button
              type="button"
              className="secondary"
              disabled={saving || settings.is_default}
              onClick={() => {
                if (confirm(t("confirmResetExtTexts"))) void save(extensionSettingsApi.reset);
              }}
            >
              {t("resetToDefault")}
            </button>
            <span className="muted small-text push-right">
              {settings.is_default
                ? t("podcastPromptDefault")
                : settings.updated_at && t("lastRefresh", { date: new Date(settings.updated_at).toLocaleString(lang) })}
            </span>
          </div>
        </form>
      )}
    </section>
  );
}
