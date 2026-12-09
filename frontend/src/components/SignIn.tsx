import { useState } from "react";
import { signInWithGoogle } from "../auth";
import { useI18n } from "../i18n";
import LanguageSwitch from "./LanguageSwitch";
import { LegalFooter } from "./LegalPage";

interface Props {
  message: string | null;
}

export default function SignIn({ message }: Props) {
  const { t } = useI18n();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const start = async () => {
    setBusy(true);
    setError(null);
    try {
      await signInWithGoogle(`${window.location.origin}/`); // the browser leaves for Google
    } catch (err) {
      setError(err instanceof Error && err.message === "not-configured" ? t("signInNotConfigured") : t("signInFailed"));
      setBusy(false);
    }
  };

  return (
    <main className="container">
      <header className="header">
        <h1>{t("appTitle")}</h1>
        <LanguageSwitch />
      </header>
      <div className="card sign-in">
        <p>{t("signInIntro")}</p>
        <button onClick={() => void start()} disabled={busy}>
          {busy ? t("signingIn") : t("signInGoogle")}
        </button>
        {(error || message) && <p className="error" role="alert">{error || message}</p>}
      </div>
      <LegalFooter />
    </main>
  );
}
