import { useEffect, useState, type FormEvent } from "react";
import { adminApi } from "../api";
import { useI18n } from "../i18n";

type ConfigValue = string | number;

interface FieldSpec {
  key: string;
  type: "text" | "number";
  min?: number;
  step?: string;
  labelEn: string;
  labelFr: string;
  hintEn?: string;
  hintFr?: string;
}

const SECTIONS: { titleEn: string; titleFr: string; descEn: string; descFr: string; fields: FieldSpec[] }[] = [
  {
    titleEn: "AI Models & Default Voices",
    titleFr: "Modèles IA & voix par défaut",
    descEn: "Fallback defaults come from Render environment variables. Leave empty to inherit the default.",
    descFr: "Les valeurs par défaut proviennent de Render. Laissez vide pour hériter du défaut.",
    fields: [
      { key: "gemini_model", type: "text", labelEn: "Gemini analysis model", labelFr: "Modèle Gemini d’analyse" },
      { key: "podcast_script_model", type: "text", labelEn: "Podcast script model", labelFr: "Modèle de script podcast" },
      { key: "gemini_tts_model", type: "text", labelEn: "Gemini TTS model", labelFr: "Modèle Gemini TTS" },
      { key: "gemini_tts_voice_narrator", type: "text", labelEn: "Gemini voice (Narrator)", labelFr: "Voix Gemini (Narrateur)" },
      { key: "gemini_tts_voice_host_a", type: "text", labelEn: "Gemini voice (Host A)", labelFr: "Voix Gemini (Hôte A)" },
      { key: "gemini_tts_voice_host_b", type: "text", labelEn: "Gemini voice (Host B)", labelFr: "Voix Gemini (Hôte B)" },
      { key: "fish_model", type: "text", labelEn: "Fish Audio model", labelFr: "Modèle Fish Audio" },
      { key: "fish_voice_narrator", type: "text", labelEn: "Fish voice ID (Narrator)", labelFr: "ID voix Fish (Narrateur)" },
      { key: "fish_voice_host_a", type: "text", labelEn: "Fish voice ID (Host A)", labelFr: "ID voix Fish (Hôte A)" },
      { key: "fish_voice_host_b", type: "text", labelEn: "Fish voice ID (Host B)", labelFr: "ID voix Fish (Hôte B)" },
    ],
  },
  {
    titleEn: "Quotas, Limits & Budgets",
    titleFr: "Quotas, limites & budgets",
    descEn: "Protect paid API spend and control daily per-user limits (0 = unlimited where noted).",
    descFr: "Protégez vos coûts API et ajustez les limites quotidiennes par utilisateur (0 = illimité).",
    fields: [
      { key: "daily_analysis_limit", type: "number", min: 0, labelEn: "Daily analyses / user", labelFr: "Analyses / jour / utilisateur", hintEn: "0 = unlimited", hintFr: "0 = illimité" },
      { key: "daily_chapter_limit", type: "number", min: 0, labelEn: "Daily AI chapters / user", labelFr: "Chapitres IA / jour / utilisateur", hintEn: "0 = unlimited", hintFr: "0 = illimité" },
      { key: "podcast_daily_limit", type: "number", min: 0, labelEn: "Daily podcasts / user", labelFr: "Podcasts / jour / utilisateur", hintEn: "0 = off", hintFr: "0 = désactivé" },
      { key: "podcast_monthly_budget_usd", type: "number", min: 0, step: "0.5", labelEn: "Monthly podcast budget (USD)", labelFr: "Budget mensuel podcasts (USD)" },
      { key: "podcast_max_concurrent", type: "number", min: 1, labelEn: "Max concurrent podcasts", labelFr: "Podcasts simultanés max" },
      { key: "podcast_max_queued", type: "number", min: 1, labelEn: "Max queued podcasts", labelFr: "Podcasts en file d’attente max" },
      { key: "podcast_audio_url_minutes", type: "number", min: 1, labelEn: "Signed audio URL TTL (min)", labelFr: "Durée URL audio signée (min)" },
    ],
  },
  {
    titleEn: "PDF Processing Limits",
    titleFr: "Limites de traitement PDF",
    descEn: "Control accepted PDF sizes and pages sent to Gemini for scans/images.",
    descFr: "Contrôlez la taille maximale des PDF et le nombre de pages scannées envoyées à Gemini.",
    fields: [
      { key: "pdf_max_mb", type: "number", min: 1, labelEn: "Max PDF size (MB)", labelFr: "Taille max PDF (Mo)" },
      { key: "pdf_max_pages", type: "number", min: 1, labelEn: "Max extracted pages", labelFr: "Pages extraites max" },
      { key: "pdf_scan_max_pages", type: "number", min: 0, labelEn: "Max scan/image pages to Gemini", labelFr: "Pages scannées max (Gemini)", hintEn: "0 = disabled", hintFr: "0 = désactivé" },
      { key: "pdf_scan_max_mb", type: "number", min: 0, labelEn: "Max scan/image PDF size (MB)", labelFr: "Taille max PDF scanné (Mo)" },
    ],
  },
];

export default function RuntimeConfigPage({ onError }: { onError: (err: unknown) => void }) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [defaults, setDefaults] = useState<Record<string, ConfigValue>>({});
  const [overrides, setOverrides] = useState<Record<string, ConfigValue>>({});
  const [draft, setDraft] = useState<Record<string, string>>({});
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [statusMsg, setStatusMsg] = useState<string | null>(null);

  const hydrate = (res: { effective: Record<string, ConfigValue>; overrides: Record<string, ConfigValue>; defaults: Record<string, ConfigValue> }) => {
    setDefaults(res.defaults);
    setOverrides(res.overrides);
    const next: Record<string, string> = {};
    for (const section of SECTIONS) {
      for (const f of section.fields) {
        const val = res.overrides[f.key];
        next[f.key] = val !== undefined ? String(val) : "";
      }
    }
    setDraft(next);
  };

  useEffect(() => {
    let cancelled = false;
    adminApi
      .getConfig()
      .then((res) => {
        if (!cancelled) hydrate(res);
      })
      .catch(onError)
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [onError]);

  const handleSave = async (e: FormEvent) => {
    e.preventDefault();
    setSaving(true);
    setStatusMsg(null);
    try {
      const values: Record<string, string | number | null> = {};
      for (const section of SECTIONS) {
        for (const f of section.fields) {
          const raw = (draft[f.key] ?? "").trim();
          if (!raw) {
            values[f.key] = null;
          } else if (f.type === "number") {
            const num = Number(raw);
            values[f.key] = Number.isFinite(num) ? num : null;
          } else {
            values[f.key] = raw;
          }
        }
      }
      const res = await adminApi.saveConfig({ values });
      hydrate(res);
      setStatusMsg(fr ? "Configuration enregistrée ✓" : "Configuration saved ✓");
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  const handleReset = async () => {
    setSaving(true);
    setStatusMsg(null);
    try {
      const res = await adminApi.saveConfig({ reset: true });
      hydrate(res);
      setStatusMsg(fr ? "Réinitialisé aux valeurs Render ✓" : "Reset to Render env defaults ✓");
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  if (loading) {
    return (
      <p className="muted">
        <span className="spinner" aria-hidden /> {fr ? "Chargement de la configuration…" : "Loading configuration…"}
      </p>
    );
  }

  return (
    <form className="admin-section-stack" onSubmit={(e) => void handleSave(e)} style={{ display: "flex", flexDirection: "column", gap: 16 }}>
      <div className="admin-chart-card">
        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", flexWrap: "wrap", gap: 10 }}>
          <div>
            <h3 className="admin-chart-title" style={{ margin: 0 }}>
              {fr ? "Configuration dynamique" : "Runtime Configuration"}
            </h3>
            <p className="muted small-text" style={{ margin: "4px 0 0" }}>
              {fr
                ? "Les secrets (clés API, base de données, R2/S3, auth) restent dans Render. Ces réglages surchargent les valeurs par défaut."
                : "Secrets (API keys, database, R2/S3, auth) stay in Render. These settings override env defaults live."}
            </p>
          </div>
          <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
            <button type="button" className="secondary small" disabled={saving || Object.keys(overrides).length === 0} onClick={() => void handleReset()}>
              {fr ? "Tout réinitialiser" : "Reset all"}
            </button>
            <button type="submit" className="small" disabled={saving}>
              {saving ? (fr ? "Enregistrement…" : "Saving…") : (fr ? "Enregistrer" : "Save")}
            </button>
          </div>
        </div>
        {statusMsg && (
          <p className="small-text" role="status" style={{ color: "var(--success, #15803d)", margin: "8px 0 0", fontWeight: 600 }}>
            {statusMsg}
          </p>
        )}
      </div>

      {SECTIONS.map((section) => (
        <div key={section.titleEn} className="admin-chart-card">
          <h3 className="admin-chart-title" style={{ margin: 0 }}>
            {fr ? section.titleFr : section.titleEn}
          </h3>
          <p className="muted small-text" style={{ margin: "4px 0 12px" }}>
            {fr ? section.descFr : section.descEn}
          </p>
          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fill, minmax(240px, 1fr))", gap: 12 }}>
            {section.fields.map((f) => {
              const defVal = defaults[f.key];
              const isOverridden = overrides[f.key] !== undefined;
              const defDisplay = defVal === "" || defVal === undefined ? (fr ? "vide" : "empty") : String(defVal);
              return (
                <label key={f.key} style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                  <span style={{ fontSize: "0.82rem", fontWeight: 600, display: "flex", alignItems: "center", gap: 6 }}>
                    <span>{fr ? f.labelFr : f.labelEn}</span>
                    {isOverridden && (
                      <span
                        style={{
                          fontSize: "0.68rem",
                          padding: "1px 6px",
                          borderRadius: 999,
                          background: "var(--violet-soft, #f3eeff)",
                          color: "var(--accent-ink, #3b1385)",
                        }}
                      >
                        {fr ? "personnalisé" : "override"}
                      </span>
                    )}
                  </span>
                  <input
                    type={f.type}
                    min={f.min}
                    step={f.step}
                    value={draft[f.key] ?? ""}
                    placeholder={defDisplay}
                    onChange={(e) => setDraft((prev) => ({ ...prev, [f.key]: e.target.value }))}
                  />
                  <span className="muted" style={{ fontSize: "0.72rem" }}>
                    {fr ? `Défaut env : ${defDisplay}` : `Env default: ${defDisplay}`}
                    {f.hintEn ? ` · ${fr ? f.hintFr : f.hintEn}` : ""}
                  </span>
                </label>
              );
            })}
          </div>
        </div>
      ))}
    </form>
  );
}
