/** Country flags and short display labels for supported UI, brief, and podcast language codes. */
export interface LanguageMeta {
  code: string;
  flag: string;
  label: string;
  shortLabel: string;
}

const KNOWN: Record<string, LanguageMeta> = {
  en: { code: "en", flag: "🇺🇸", label: "English (US)", shortLabel: "EN" },
  "en-US": { code: "en-US", flag: "🇺🇸", label: "English (US)", shortLabel: "EN" },
  "en-GB": { code: "en-GB", flag: "🇬🇧", label: "English (UK)", shortLabel: "EN-GB" },
  fr: { code: "fr", flag: "🇫🇷", label: "Français", shortLabel: "FR" },
  "fr-CA": { code: "fr-CA", flag: "🇨🇦", label: "Français (CA)", shortLabel: "FR-CA" },
  es: { code: "es", flag: "🇪🇸", label: "Español", shortLabel: "ES" },
  "es-ES": { code: "es-ES", flag: "🇪🇸", label: "Español (ES)", shortLabel: "ES" },
  "es-LA": { code: "es-LA", flag: "🇲🇽", label: "Español (LatAm)", shortLabel: "ES-LA" },
  "es-MX": { code: "es-MX", flag: "🇲🇽", label: "Español (MX)", shortLabel: "ES-MX" },
  de: { code: "de", flag: "🇩🇪", label: "Deutsch", shortLabel: "DE" },
  it: { code: "it", flag: "🇮🇹", label: "Italiano", shortLabel: "IT" },
  pt: { code: "pt", flag: "🇵🇹", label: "Português", shortLabel: "PT" },
  "pt-BR": { code: "pt-BR", flag: "🇧🇷", label: "Português (BR)", shortLabel: "PT-BR" },
  nl: { code: "nl", flag: "🇳🇱", label: "Nederlands", shortLabel: "NL" },
  "nl-BE": { code: "nl-BE", flag: "🇧🇪", label: "Nederlands (BE)", shortLabel: "NL-BE" },
  sv: { code: "sv", flag: "🇸🇪", label: "Svenska", shortLabel: "SV" },
  pl: { code: "pl", flag: "🇵🇱", label: "Polski", shortLabel: "PL" },
  ja: { code: "ja", flag: "🇯🇵", label: "日本語", shortLabel: "JA" },
  zh: { code: "zh", flag: "🇨🇳", label: "中文", shortLabel: "ZH" },
  ko: { code: "ko", flag: "🇰🇷", label: "한국어", shortLabel: "KO" },
};

export function languageMeta(code: string): LanguageMeta {
  const exact = KNOWN[code];
  if (exact) return exact;
  const base = KNOWN[(code || "").split("-")[0]];
  if (base) return { ...base, code, shortLabel: code.toUpperCase() };
  return { code, flag: "🌐", label: code.toUpperCase(), shortLabel: code.toUpperCase() };
}

export const DEFAULT_BRIEF_LANGUAGES = ["en", "fr"];

/** Standardized language list exposed in Admin -> Texts "Add language" picker. */
export const STANDARD_LANGUAGES: LanguageMeta[] = Object.values(KNOWN).filter(
  (meta, idx, arr) => arr.findIndex((m) => m.code === meta.code) === idx,
);
