import { useI18n, type Language } from "../i18n";

interface Props {
  onChange?: (lang: Language) => void;
}

/** EN | FR buttons. */
export default function LanguageSwitch({ onChange }: Props) {
  const { lang, setLang } = useI18n();
  return (
    <div className="lang-switch" role="group" aria-label="Language">
      {(["en", "fr"] as const).map((code) => (
        <button
          key={code}
          className={code === lang ? "tab active small" : "tab small"}
          aria-pressed={code === lang}
          onClick={() => {
            setLang(code);
            onChange?.(code);
          }}
        >
          {code.toUpperCase()}
        </button>
      ))}
    </div>
  );
}
