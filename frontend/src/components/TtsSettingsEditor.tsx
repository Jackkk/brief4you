import { useEffect, useState, type FormEvent } from "react";
import { ttsSettingsApi } from "../api";
import { useI18n } from "../i18n";
import { PODCAST_LANGUAGES, type PodcastLanguage, type PodcastProvider, type TtsSettingsResponse, type VoiceEntry, type VoiceOption, type VoiceRole } from "../types";

type Lang = PodcastLanguage;
const ROLES: VoiceRole[] = ["narrator", "A", "B"];
const MAX_DIRECTION = 120;

interface Props {
  onError: (err: unknown) => void;
}

const copy = (entry: VoiceEntry): VoiceEntry => JSON.parse(JSON.stringify(entry));
const same = (a: VoiceEntry, b: VoiceEntry) => JSON.stringify(a) === JSON.stringify(b);

/** Admin: the voices, delivery direction and speed sent to each text-to-speech provider, per language. */
export default function TtsSettingsEditor({ onError }: Props) {
  const { t, lang } = useI18n();
  const [data, setData] = useState<TtsSettingsResponse | null>(null);
  const [provider, setProvider] = useState<PodcastProvider>("fish");
  const [language, setLanguage] = useState<Lang>(lang === "fr" ? "fr" : "en");
  const [draft, setDraft] = useState<VoiceEntry | null>(null);
  const [saving, setSaving] = useState(false);
  const [searchRole, setSearchRole] = useState<VoiceRole | null>(null);
  // The raw text of the speed field, so that "0." can be typed on the way to "0.9".
  const [speedText, setSpeedText] = useState("1");

  useEffect(() => {
    ttsSettingsApi.get().then(setData).catch(onError);
  }, [onError]);

  const saved = data?.settings[provider][language];
  useEffect(() => {
    if (saved) {
      setDraft(copy(saved));
      setSpeedText(String(saved.speed ?? 1));
    }
    setSearchRole(null);
  }, [saved]);

  if (!data || !draft || !saved) {
    return (
      <section className="podcast-prompt">
        <h2 className="podcast-heading">{t("ttsTitle")}</h2>
        <p className="muted">{t("loading")}</p>
      </section>
    );
  }

  const defaults = data.defaults[provider][language];
  const changed = !same(draft, saved);
  const isDefault = same(saved, defaults);

  const setRole = (role: VoiceRole, patch: Partial<VoiceEntry["roles"][VoiceRole]>) =>
    setDraft((d) => (d ? { ...d, roles: { ...d.roles, [role]: { ...d.roles[role], ...patch } } } : d));

  const run = async (action: () => Promise<TtsSettingsResponse>) => {
    setSaving(true);
    try {
      setData(await action());
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  const submit = (e: FormEvent) => {
    e.preventDefault();
    const entry: Partial<VoiceEntry> = { roles: draft.roles };
    if (provider === "fish" && draft.speed != null) entry.speed = draft.speed;
    void run(() => ttsSettingsApi.save(provider, language, entry));
  };

  const reset = () => {
    const langEntry = PODCAST_LANGUAGES.find((l) => l.code === language);
    const langName = langEntry ? (lang === "fr" ? langEntry.labelFr : langEntry.labelEn) : language;
    const label = `${provider === "google" ? "Google" : "Fish Audio"} · ${langName}`;
    if (confirm(t("confirmResetTts", { label }))) void run(() => ttsSettingsApi.reset(provider, language));
  };

  const chip = <T extends string>(value: T, current: T, set: (v: T) => void, label: string) => (
    <button
      key={value}
      type="button"
      className={value === current ? "chip on" : "chip"}
      aria-pressed={value === current}
      onClick={() => set(value)}
    >
      {label}
    </button>
  );

  const roleName = (role: VoiceRole) =>
    role === "narrator" ? t("roleNarrator") : role === "A" ? t("roleHostA") : t("roleHostB");
  const rates = data.rates[provider][language];
  const preview = data.previews[provider][language];

  return (
    <section className="podcast-prompt tts-settings">
      <h2 className="podcast-heading">{t("ttsTitle")}</h2>
      <p className="muted">{t("ttsIntro")}</p>
      <div className="card tts-card">
        <div className="tts-pickers">
          <div className="chip-picker" role="group" aria-label={t("ttsProvider")}>
            {chip<PodcastProvider>("google", provider, setProvider, "Google")}
            {chip<PodcastProvider>("fish", provider, setProvider, "Fish Audio")}
          </div>
          <div className="chip-picker" role="group" aria-label={t("podcastLanguage")}>
            <select
              value={language}
              aria-label={t("podcastLanguage")}
              onChange={(e) => setLanguage(e.target.value as Lang)}
            >
              {PODCAST_LANGUAGES.map((l) => (
                <option key={l.code} value={l.code}>
                  {lang === "fr" ? l.labelFr : l.labelEn}
                </option>
              ))}
            </select>
          </div>
        </div>
        <p className="muted small-text tts-note">{t(provider === "google" ? "ttsNoteGoogle" : "ttsNoteFish")}</p>

        <form className="tts-form" onSubmit={submit}>
          {ROLES.map((role) => {
            const value = draft.roles[role];
            return (
              <fieldset key={role} className="tts-role">
                <legend>{roleName(role)}</legend>
                <label className="tts-field">
                  <span className="small-text muted">{t("ttsVoice")}</span>
                  <input
                    value={value.voice_id}
                    onChange={(e) => setRole(role, { voice_id: e.target.value.trim(), label: e.target.value.trim() })}
                    required
                    maxLength={100}
                    pattern="[A-Za-z0-9_.\-]+"
                    spellCheck={false}
                  />
                  {value.label && value.label !== value.voice_id && (
                    <span className="small-text muted">{value.label}</span>
                  )}
                </label>
                <label className="tts-field">
                  <span className="small-text muted">{t("ttsDirection")}</span>
                  <input
                    value={value.style}
                    onChange={(e) => setRole(role, { style: e.target.value })}
                    maxLength={MAX_DIRECTION}
                    placeholder={t("ttsDirectionPlaceholder")}
                  />
                </label>
                <button
                  type="button"
                  className="secondary small tts-find"
                  aria-expanded={searchRole === role}
                  onClick={() => setSearchRole(searchRole === role ? null : role)}
                >
                  {searchRole === role ? t("close") : t("ttsFind")}
                </button>
                {searchRole === role && (
                  <VoiceSearch
                    provider={provider}
                    language={language}
                    onPick={(v) => {
                      setRole(role, { voice_id: v.id, label: voiceLabel(v) });
                      setSearchRole(null);
                    }}
                    onError={onError}
                  />
                )}
              </fieldset>
            );
          })}

          {provider === "fish" && (
            <label className="tts-field tts-speed">
              <span className="small-text muted">{t("ttsSpeed")}</span>
              <input
                type="number"
                min={0.5}
                max={2}
                step={0.05}
                required
                value={speedText}
                onChange={(e) => {
                  setSpeedText(e.target.value);
                  const n = e.target.valueAsNumber;
                  if (!Number.isNaN(n)) setDraft({ ...draft, speed: n });
                }}
              />
              <span className="small-text muted">{t("ttsSpeedHelp")}</span>
            </label>
          )}

          <p className="small-text muted">
            {t("ttsRate", { narrator: rates.narrator, two: rates.two_hosts })}
          </p>
          {data.warnings.map((w) => (
            <p key={w} className="small-text warn-text" role="status">{w}</p>
          ))}

          <div className="row">
            <button type="submit" disabled={saving || !changed}>
              {saving ? t("saving") : t("save")}
            </button>
            <button type="button" className="secondary" disabled={saving || isDefault} onClick={reset}>
              {t("ttsReset")}
            </button>
            {changed && (
              <button
                type="button"
                className="secondary"
                disabled={saving}
                onClick={() => {
                  setDraft(copy(saved));
                  setSpeedText(String(saved.speed ?? 1));
                }}
              >
                {t("cancel")}
              </button>
            )}
            <span className="muted small-text push-right">
              {isDefault
                ? t("ttsDefault")
                : data.updated_at && t("ttsSavedAt", { date: new Date(data.updated_at).toLocaleString(lang) })}
            </span>
          </div>
        </form>

        <details className="tts-preview">
          <summary>{t("ttsSent")}</summary>
          <p className="small-text muted">{changed ? t("ttsSentUnsaved") : t("ttsSentHelp")}</p>
          <h4>{t("styleNarrator")}</h4>
          <pre>{JSON.stringify(preview.narrator, null, 2)}</pre>
          <h4>{t("styleTwoHosts")}</h4>
          <pre>{JSON.stringify(preview.two_hosts, null, 2)}</pre>
        </details>
      </div>
    </section>
  );
}

function voiceLabel(v: VoiceOption) {
  const who = v.official && v.author !== "Google" ? "Fish Official" : v.author;
  const extra = [who, v.languages.join("/")].filter(Boolean).join(", ");
  return (extra ? `${v.name} (${extra})` : v.name).slice(0, 100);
}

interface SearchProps {
  provider: PodcastProvider;
  language: Lang;
  onPick: (v: VoiceOption) => void;
  onError: (err: unknown) => void;
}

/** Free voice listings: Fish Audio's public library, or Google's voices of the language. */
function VoiceSearch({ provider, language, onPick, onError }: SearchProps) {
  const { t } = useI18n();
  const [q, setQ] = useState("");
  const [official, setOfficial] = useState(true);
  const [result, setResult] = useState<{ voices: VoiceOption[]; note: string | null } | null>(null);
  const [loading, setLoading] = useState(false);

  const search = async () => {
    setLoading(true);
    try {
      setResult(await ttsSettingsApi.voices(provider, language, q.trim(), official));
    } catch (err) {
      onError(err);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void search();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [provider, language, official]);

  return (
    <div className="voice-search">
      <div className="row">
        <input
          value={q}
          onChange={(e) => setQ(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter") {
              e.preventDefault();
              void search();
            }
          }}
          placeholder={t("ttsSearchPlaceholder")}
          aria-label={t("ttsFind")}
        />
        <button type="button" className="secondary small" onClick={() => void search()} disabled={loading}>
          {t("ttsSearch")}
        </button>
      </div>
      {provider === "fish" && (
        <label className="toggle small-text">
          <input type="checkbox" checked={official} onChange={(e) => setOfficial(e.target.checked)} />
          {t("ttsOfficialOnly")}
        </label>
      )}
      {loading ? (
        <p className="muted small-text analysis-loading">
          <span className="spinner" aria-hidden /> {t("loading")}
        </p>
      ) : result?.note ? (
        <p className="small-text warn-text">{result.note}</p>
      ) : result && result.voices.length === 0 ? (
        <p className="muted small-text">{t("ttsNoVoices")}</p>
      ) : (
        <ul className="voice-results">
          {result?.voices.map((v) => (
            <li key={v.id}>
              <div className="voice-info">
                <span className="voice-name">{voiceLabel(v)}</span>
                {v.description && <span className="small-text muted voice-description">{v.description}</span>}
                {v.sample_url && (
                  // eslint-disable-next-line jsx-a11y/media-has-caption
                  <audio controls preload="none" src={v.sample_url} />
                )}
              </div>
              <button type="button" className="small" onClick={() => onPick(v)}>
                {t("ttsUse")}
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
