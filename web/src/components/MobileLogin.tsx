import { useEffect, useState } from "react";
import { authApi, configApi } from "../api";
import { getNeonJwt, signInWithGoogle } from "../auth";
import { useI18n } from "../i18n";

const ATTEMPT = "mobileLoginAttempt";

/**
 * /mobile-login: opened by the iPhone app (ASWebAuthenticationSession). Signs in with Google, then sends a
 * one-time code back to the app: linksapp://auth?code=…&state=…  (see README "Sign-in on iPhone").
 */
export default function MobileLogin() {
  const { t } = useI18n();
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    const redirectUri = params.get("redirect_uri") ?? "";
    const state = params.get("state") ?? "";
    const challenge = params.get("code_challenge") ?? "";
    const method = params.get("code_challenge_method") ?? "";

    let allowed = false;
    // Send an error back to the app, but only to an allowed redirect URI (never to any URL).
    const fail = (code: string, description: string) => {
      setError(description);
      if (allowed) {
        const query = new URLSearchParams({ error: code, error_description: description, state });
        window.location.href = `${redirectUri}?${query}`;
      }
    };

    const run = async () => {
      const config = await configApi.get();
      allowed = config.mobile_redirect_uris.includes(redirectUri);
      if (!allowed) return setError(t("mobileBadRequest"));
      if (!challenge || method !== "S256") return fail("invalid_request", t("mobileBadRequest"));
      const jwt = await getNeonJwt();
      if (!jwt) {
        // Not signed in yet: go to Google once, coming back to this same page (same parameters).
        const lastTry = Number(sessionStorage.getItem(ATTEMPT) ?? 0);
        if (Date.now() - lastTry < 2 * 60 * 1000) {
          sessionStorage.removeItem(ATTEMPT);
          return fail("access_denied", t("signInFailed"));
        }
        sessionStorage.setItem(ATTEMPT, String(Date.now()));
        await signInWithGoogle(window.location.href);
        return;
      }
      sessionStorage.removeItem(ATTEMPT);
      const { redirect_url } = await authApi.mobileAuthorize(jwt, {
        redirect_uri: redirectUri,
        state,
        code_challenge: challenge,
        code_challenge_method: method,
      });
      window.location.href = redirect_url;
    };

    run().catch(() => fail("server_error", t("signInFailed")));
    // Runs once on page load.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  return (
    <main className="container">
      <h1>{t("mobileTitle")}</h1>
      {error ? (
        <div className="card">
          <p className="error" role="alert">{error}</p>
          <button
            onClick={() => {
              sessionStorage.removeItem(ATTEMPT);
              window.location.reload();
            }}
          >{t("tryAgain")}</button>
        </div>
      ) : (
        <p className="muted analysis-loading">
          <span className="spinner" aria-hidden /> {t("signingIn")}
        </p>
      )}
    </main>
  );
}
