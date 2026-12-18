import { useEffect, useState, type ReactNode } from "react";
import { versionApi } from "../api";
import { useI18n, type Language } from "../i18n";
import type { VersionInfo } from "../types";
import LanguageSwitch from "./LanguageSwitch";

// Public pages (no sign-in): /privacy and /terms. Google asks for both before an
// OAuth app can be published. Keep them in sync with what the backend really stores.

const CONTACT = "jack.roubaud@gmail.com";
const UPDATED: Record<Language, string> = { en: "Last updated: 9 December 2026", fr: "Dernière mise à jour : 9 décembre 2026" };

const mail = <a href={`mailto:${CONTACT}`}>{CONTACT}</a>;

const PRIVACY: Record<Language, { title: string; body: ReactNode }> = {
  en: {
    title: "Privacy policy",
    body: (
      <>
        <p>
          Links is a small personal app that saves links and summarises YouTube videos with AI. It is run by Jacques Roubaud
          ({mail}). This page explains which data the app stores and why.
        </p>
        <h2>What we store</h2>
        <ul>
          <li>
            <strong>Your Google account basics</strong>: when you sign in with Google we receive your email address, name and
            profile photo URL. We use them only to identify your account. We never see your Google password.
          </li>
          <li>
            <strong>Your settings</strong>: your language (English or French).
          </li>
          <li>
            <strong>Your library</strong>: the links you save (URL, title, dates).
          </li>
          <li>
            <strong>Video transcripts and analyses</strong>: for YouTube videos, the transcript and the AI analysis (summary,
            insights, conclusion). These are about the public video, not about you, and are shared between users who save the
            same video so it is not analysed twice.
          </li>
          <li>
            <strong>Technical data</strong>: sign-in sessions and tokens (stored hashed), and a daily count of new analyses
            per user to enforce the usage limit.
          </li>
        </ul>
        <h2>Services we use</h2>
        <ul>
          <li>
            <strong>Google</strong> for sign-in.
          </li>
          <li>
            <strong>Neon</strong> (database and sign-in service, EU region) and <strong>Render</strong> (web hosting).
          </li>
          <li>
            <strong>TranscriptAPI.com</strong> receives the YouTube video ID to return its transcript.
          </li>
          <li>
            <strong>Google Gemini</strong> receives the video transcript and the analysis instructions to generate the
            analysis. Your email and name are never sent to TranscriptAPI or Gemini.
          </li>
        </ul>
        <p>We do not sell your data, show ads, or use trackers. The browser only stores your sign-in token and language.</p>
        <h2>Your rights and deletion</h2>
        <p>
          You can delete any link from your library at any time in the app. To get a copy of your data or delete your account
          and all your data, email {mail}. We will do it within 30 days. Shared video transcripts and analyses are not personal
          data and may be kept.
        </p>
        <h2>Changes</h2>
        <p>If this policy changes, this page will be updated with a new date.</p>
      </>
    ),
  },
  fr: {
    title: "Politique de confidentialité",
    body: (
      <>
        <p>
          Links est une petite application personnelle qui enregistre des liens et résume des vidéos YouTube avec l'IA. Elle est
          gérée par Jacques Roubaud ({mail}). Cette page explique quelles données l'application conserve et pourquoi.
        </p>
        <h2>Ce que nous conservons</h2>
        <ul>
          <li>
            <strong>Les informations de base de votre compte Google</strong> : à la connexion avec Google, nous recevons votre
            adresse e-mail, votre nom et l'URL de votre photo de profil. Elles servent uniquement à identifier votre compte. Nous
            ne voyons jamais votre mot de passe Google.
          </li>
          <li>
            <strong>Vos réglages</strong> : votre langue (anglais ou français).
          </li>
          <li>
            <strong>Votre bibliothèque</strong> : les liens que vous enregistrez (URL, titre, dates).
          </li>
          <li>
            <strong>Transcriptions et analyses de vidéos</strong> : pour les vidéos YouTube, la transcription et l'analyse IA
            (résumé, idées principales, conclusion). Elles concernent la vidéo publique, pas vous, et sont partagées entre les
            utilisateurs qui enregistrent la même vidéo pour éviter de l'analyser deux fois.
          </li>
          <li>
            <strong>Données techniques</strong> : sessions et jetons de connexion (conservés sous forme chiffrée par hachage), et
            un compteur quotidien de nouvelles analyses par utilisateur pour appliquer la limite d'utilisation.
          </li>
        </ul>
        <h2>Services utilisés</h2>
        <ul>
          <li>
            <strong>Google</strong> pour la connexion.
          </li>
          <li>
            <strong>Neon</strong> (base de données et service de connexion, région UE) et <strong>Render</strong> (hébergement
            du site).
          </li>
          <li>
            <strong>TranscriptAPI.com</strong> reçoit l'identifiant de la vidéo YouTube pour renvoyer sa transcription.
          </li>
          <li>
            <strong>Google Gemini</strong> reçoit la transcription de la vidéo et les consignes d'analyse pour générer l'analyse.
            Votre e-mail et votre nom ne sont jamais envoyés à TranscriptAPI ni à Gemini.
          </li>
        </ul>
        <p>
          Nous ne vendons pas vos données, n'affichons pas de publicité et n'utilisons pas de traceurs. Le navigateur conserve
          seulement votre jeton de connexion et votre langue.
        </p>
        <h2>Vos droits et la suppression</h2>
        <p>
          Vous pouvez supprimer à tout moment un lien de votre bibliothèque dans l'application. Pour obtenir une copie de vos
          données ou supprimer votre compte et toutes vos données, écrivez à {mail}. Ce sera fait sous 30 jours. Les
          transcriptions et analyses de vidéos partagées ne sont pas des données personnelles et peuvent être conservées.
        </p>
        <h2>Modifications</h2>
        <p>Si cette politique change, cette page sera mise à jour avec une nouvelle date.</p>
      </>
    ),
  },
};

const TERMS: Record<Language, { title: string; body: ReactNode }> = {
  en: {
    title: "Terms of use",
    body: (
      <>
        <p>By signing in to Links you agree to these simple terms.</p>
        <ul>
          <li>Links is a free personal project, provided "as is", without any guarantee of availability or accuracy.</li>
          <li>
            Video analyses are generated automatically by AI (Google Gemini) from the video transcript. They can be incomplete or
            wrong: check the original video before relying on them.
          </li>
          <li>
            Use the app only for lawful purposes. Do not try to abuse the service (for example by automating large numbers of
            requests). A daily limit on new analyses applies.
          </li>
          <li>Videos and their content belong to their owners. Analyses are short summaries for personal use.</li>
          <li>Accounts that abuse the service may be suspended. The service may change or stop at any time.</li>
          <li>
            Your data is handled as described in the <a href="/privacy">privacy policy</a>. Questions: {mail}.
          </li>
        </ul>
      </>
    ),
  },
  fr: {
    title: "Conditions d'utilisation",
    body: (
      <>
        <p>En vous connectant à Links, vous acceptez ces conditions simples.</p>
        <ul>
          <li>
            Links est un projet personnel gratuit, fourni « tel quel », sans garantie de disponibilité ni d'exactitude.
          </li>
          <li>
            Les analyses de vidéos sont générées automatiquement par l'IA (Google Gemini) à partir de la transcription. Elles
            peuvent être incomplètes ou fausses : vérifiez la vidéo d'origine avant de vous y fier.
          </li>
          <li>
            Utilisez l'application uniquement à des fins légales. N'essayez pas d'abuser du service (par exemple en automatisant
            un grand nombre de requêtes). Une limite quotidienne de nouvelles analyses s'applique.
          </li>
          <li>
            Les vidéos et leur contenu appartiennent à leurs auteurs. Les analyses sont de courts résumés pour un usage personnel.
          </li>
          <li>
            Les comptes qui abusent du service peuvent être suspendus. Le service peut évoluer ou s'arrêter à tout moment.
          </li>
          <li>
            Vos données sont traitées comme décrit dans la <a href="/privacy">politique de confidentialité</a>. Questions :{" "}
            {mail}.
          </li>
        </ul>
      </>
    ),
  },
};

export default function LegalPage({ kind }: { kind: "privacy" | "terms" }) {
  const { lang, t } = useI18n();
  const page = (kind === "privacy" ? PRIVACY : TERMS)[lang];
  return (
    <main className="container">
      <header className="header">
        <h1>
          <a href="/" className="home-link">
            {t("appTitle")}
          </a>
        </h1>
        <LanguageSwitch />
      </header>
      <article className="card legal">
        <h1>{page.title}</h1>
        <p className="muted">{UPDATED[lang]}</p>
        {page.body}
      </article>
      <LegalFooter />
    </main>
  );
}

export function LegalFooter() {
  const { t } = useI18n();
  return (
    <footer className="legal-footer muted">
      <a href="/privacy">{t("privacyPolicy")}</a> · <a href="/terms">{t("termsOfUse")}</a>
      <VersionLine />
    </footer>
  );
}

// Two lines, so the website and the server can be compared with each other, with GitHub and with
// `git rev-parse HEAD`: "Website 1.0.0 · d3ba5ff" (what this page was built from) and "Server 1.0.0 · d3ba5ff"
// (what the backend runs, reported by Render). Anything not known is shown as such, never guessed.
export function VersionLine({ clientLabel, showReload = true }: { clientLabel?: string; showReload?: boolean }) {
  const { t } = useI18n();
  const [server, setServer] = useState<VersionInfo | null | "unavailable">(null);
  useEffect(() => {
    versionApi.get().then(setServer, () => setServer("unavailable"));
  }, []);
  const short = (sha: string) => (sha === "unknown" ? t("versionCommitUnknown") : sha.slice(0, 7));
  const info = server && server !== "unavailable" ? server : null;
  const repo = info?.repository ?? null;
  const commitLink = (sha: string, label: string) =>
    repo && sha !== "unknown" ? (
      <a href={`https://github.com/${repo}/commit/${sha}`} target="_blank" rel="noreferrer" title={sha}>
        {label}
      </a>
    ) : (
      <code title={sha}>{label}</code>
    );
  const pageOutdated =
    !!info && info.commit !== "unknown" && __BUILD_COMMIT__ !== "unknown" && __BUILD_COMMIT__ !== info.commit;
  return (
    <span className="version-line">
      <span>
        {clientLabel ?? t("versionWebsite")} {__APP_VERSION__} · {commitLink(__BUILD_COMMIT__, short(__BUILD_COMMIT__))}
      </span>
      <span>
        {t("versionServer")}{" "}
        {server === null ? (
          "…"
        ) : server === "unavailable" ? (
          t("versionUnavailable")
        ) : (
          <>
            {server.version} · {commitLink(server.commit, short(server.commit))}
            {server.dirty && ` ${t("versionLocalChanges")}`}
          </>
        )}
      </span>
      {showReload && pageOutdated && (
        <button type="button" className="link-button" onClick={() => window.location.reload()}>
          {t("versionReload")}
        </button>
      )}
    </span>
  );
}
