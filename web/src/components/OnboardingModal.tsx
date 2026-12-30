import { useEffect, useState } from "react";
import { authApi } from "../api";
import { useI18n, type Language } from "../i18n";
import { languageMeta } from "../languages";
import type { Me } from "../types";

export const LANDING_LANG_KEY = "brief4youLandingLang";

const SELECTABLE_LANGUAGES = ["en", "fr", "es", "de", "it", "pt", "nl", "sv", "pl", "ja", "zh", "ko"];

const MOBILE_PLATFORMS = [
  { id: "ios", label: "iOS" },
  { id: "android", label: "Android" },
];

const DESKTOP_BROWSERS = [
  { id: "chrome", label: "Chrome" },
  { id: "safari", label: "Safari" },
  { id: "edge", label: "Edge" },
  { id: "brave", label: "Brave" },
  { id: "firefox", label: "Firefox" },
  { id: "opera", label: "Opera" },
  { id: "arc", label: "Arc" },
  { id: "vivaldi", label: "Vivaldi" },
];

function detectCurrentPlatforms(): string[] {
  const ua = (navigator.userAgent || "").toLowerCase();
  const detected: string[] = [];
  if (/iphone|ipad|ipod/.test(ua)) detected.push("ios");
  else if (/android/.test(ua)) detected.push("android");

  if (ua.includes("edg/")) detected.push("edge");
  else if (ua.includes("opr/") || ua.includes("opera")) detected.push("opera");
  else if (ua.includes("vivaldi")) detected.push("vivaldi");
  else if (ua.includes("firefox")) detected.push("firefox");
  else if (ua.includes("safari") && !ua.includes("chrome") && !ua.includes("chromium")) detected.push("safari");
  else if (ua.includes("chrome")) detected.push("chrome");
  return detected;
}

interface Props {
  me: Me;
  onComplete: (updated: Me) => void;
}

/** Single-screen first-login onboarding: languages (1 default + preferred) and platforms (multi-select). */
export default function OnboardingModal({ me, onComplete }: Props) {
  const { setLang } = useI18n();
  const savedLanding = (() => {
    try {
      return localStorage.getItem(LANDING_LANG_KEY);
    } catch {
      return null;
    }
  })();
  const initialDefault = (savedLanding || me.language || "en").split("-")[0];
  const [defaultLang, setDefaultLang] = useState<string>(initialDefault === "fr" ? "fr" : "en");
  const [preferred, setPreferred] = useState<string[]>(() => {
    const base = new Set<string>(me.preferred_languages || [initialDefault]);
    base.add(initialDefault === "fr" ? "fr" : "en");
    return Array.from(base);
  });
  const [platforms, setPlatforms] = useState<string[]>(() =>
    me.platforms && me.platforms.length > 0 ? me.platforms : detectCurrentPlatforms(),
  );
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    // Async Brave browser detection (Brave hides itself in the UA string).
    const nav = navigator as Navigator & { brave?: { isBrave?: () => Promise<boolean> } };
    if (nav.brave?.isBrave) {
      void nav.brave.isBrave().then((isBrave) => {
        if (isBrave) {
          setPlatforms((prev) => Array.from(new Set([...prev.filter((p) => p !== "chrome"), "brave"])));
        }
      });
    }
  }, []);

  const fr = defaultLang === "fr";

  const togglePreferred = (code: string) => {
    setPreferred((prev) => {
      if (prev.includes(code)) {
        if (code === defaultLang) return prev; // default must stay selected
        return prev.filter((c) => c !== code);
      }
      return [...prev, code];
    });
  };

  const selectDefault = (code: string) => {
    setDefaultLang(code);
    setPreferred((prev) => (prev.includes(code) ? prev : [code, ...prev]));
    if (code === "en" || code === "fr") setLang(code as Language);
  };

  const togglePlatform = (id: string) => {
    setPlatforms((prev) => (prev.includes(id) ? prev.filter((p) => p !== id) : [...prev, id]));
  };

  const save = async () => {
    setSaving(true);
    setError(null);
    try {
      const uiLang: Language = defaultLang === "fr" ? "fr" : "en";
      const ordered = [defaultLang, ...preferred.filter((c) => c !== defaultLang)];
      // Report any non-UI-supported preferred languages as demand.
      for (const code of ordered) {
        if (code !== "en" && code !== "fr") {
          void authApi.recordLanguageRequest("web", code);
        }
      }
      const updated = await authApi.updateMe(uiLang, ordered, {
        platforms,
        complete_onboarding: true,
      });
      setLang(updated.language);
      onComplete(updated);
    } catch (err) {
      setError(err instanceof Error ? err.message : fr ? "Impossible d'enregistrer." : "Could not save.");
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="ui-modal-backdrop" role="dialog" aria-modal="true" aria-labelledby="onboarding-title">
      <div className="ui-modal" style={{ width: "min(560px, 100%)", padding: "26px 28px", maxHeight: "90vh", overflowY: "auto" }}>
        <h2 id="onboarding-title" className="ui-modal-title" style={{ marginBottom: 6 }}>
          {fr ? "Bienvenue sur Brief4you" : "Welcome to Brief4you"}
        </h2>
        <p className="muted" style={{ marginTop: 0, marginBottom: 20 }}>
          {fr
            ? "Deux réglages rapides pour adapter l’app à vos habitudes."
            : "Two quick settings to tailor the app to how you read and listen."}
        </p>

        <div style={{ marginBottom: 20 }}>
          <h3 style={{ fontSize: "0.95rem", margin: "0 0 6px" }}>
            {fr ? "Langues préférées" : "Preferred languages"}
          </h3>
          <p className="muted" style={{ fontSize: "0.85rem", margin: "0 0 10px" }}>
            {fr
              ? "La langue par défaut définit l'interface (menus…) et les nouveaux contenus. Vous pouvez créer ou traduire un brief dans n'importe quelle langue préférée à tout moment."
              : "Your default language drives the UI (menus…) and newly created content. You can create or translate briefs into any of your preferred languages anytime."}
          </p>
          <div style={{ display: "flex", flexWrap: "wrap", gap: 6, marginBottom: 10 }}>
            {SELECTABLE_LANGUAGES.map((code) => {
              const meta = languageMeta(code);
              const selected = preferred.includes(code);
              const isDefault = code === defaultLang;
              return (
                <button
                  key={code}
                  type="button"
                  className={isDefault ? "tab active small" : selected ? "secondary small" : "tab small"}
                  style={selected && !isDefault ? { borderColor: "var(--accent)", fontWeight: 600 } : undefined}
                  aria-pressed={selected}
                  title={meta.label}
                  onClick={() => (selected && !isDefault ? togglePreferred(code) : togglePreferred(code))}
                  onDoubleClick={() => selectDefault(code)}
                >
                  {meta.flag} {meta.shortLabel}
                  {isDefault ? " ★" : ""}
                </button>
              );
            })}
          </div>
          <label style={{ display: "flex", alignItems: "center", gap: 8, fontSize: "0.85rem" }}>
            <span>{fr ? "Langue par défaut :" : "Default language:"}</span>
            <select value={defaultLang} onChange={(e) => selectDefault(e.target.value)}>
              {preferred.map((code) => {
                const meta = languageMeta(code);
                return (
                  <option key={code} value={code}>
                    {meta.flag} {meta.label}
                  </option>
                );
              })}
            </select>
          </label>
        </div>

        <div style={{ marginBottom: 20 }}>
          <h3 style={{ fontSize: "0.95rem", margin: "0 0 6px" }}>
            {fr ? "Vos plateformes" : "Your platforms"}
          </h3>
          <p className="muted" style={{ fontSize: "0.85rem", margin: "0 0 10px" }}>
            {fr
              ? "Pour vous partager des astuces et nouveautés adaptées à vos appareils. Plusieurs choix possibles."
              : "So we can share tips and new features relevant to your devices. Select as many as you use."}
          </p>
          <div style={{ marginBottom: 8 }}>
            <div className="muted" style={{ fontSize: "0.75rem", marginBottom: 4 }}>
              {fr ? "Mobile" : "Mobile"}
            </div>
            <div style={{ display: "flex", flexWrap: "wrap", gap: 6 }}>
              {MOBILE_PLATFORMS.map((p) => {
                const active = platforms.includes(p.id);
                return (
                  <button
                    key={p.id}
                    type="button"
                    className={active ? "tab active small" : "tab small"}
                    aria-pressed={active}
                    onClick={() => togglePlatform(p.id)}
                  >
                    {p.label}
                  </button>
                );
              })}
            </div>
          </div>
          <div>
            <div className="muted" style={{ fontSize: "0.75rem", marginBottom: 4 }}>
              {fr ? "Navigateurs bureau" : "Desktop browsers"}
            </div>
            <div style={{ display: "flex", flexWrap: "wrap", gap: 6 }}>
              {DESKTOP_BROWSERS.map((p) => {
                const active = platforms.includes(p.id);
                return (
                  <button
                    key={p.id}
                    type="button"
                    className={active ? "tab active small" : "tab small"}
                    aria-pressed={active}
                    onClick={() => togglePlatform(p.id)}
                  >
                    {p.label}
                  </button>
                );
              })}
            </div>
          </div>
        </div>

        {error && <p className="error">{error}</p>}
        <div className="ui-modal-actions" style={{ justifyContent: "flex-end" }}>
          <button type="button" onClick={() => void save()} disabled={saving}>
            {saving ? (fr ? "Enregistrement…" : "Saving…") : fr ? "Commencer" : "Get started"}
          </button>
        </div>
      </div>
    </div>
  );
}
