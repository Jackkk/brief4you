import { createContext, useCallback, useContext, useState, type ReactNode } from "react";

export type Language = "en" | "fr";

const en = {
  appTitle: "My Links",
  privacyPolicy: "Privacy policy",
  termsOfUse: "Terms of use",
  tabLinks: "Links",
  tabPrompts: "Prompts",
  tabProfile: "Profile",
  refresh: "Refresh",
  loading: "Loading…",
  loadingSlow: "Loading… (the free server can take up to a minute to wake up)",
  // Sign-in
  signInIntro: "Save links and get an AI summary of YouTube videos.",
  signInGoogle: "Continue with Google",
  signingIn: "Signing in…",
  signInNotConfigured: "Sign-in is not configured on the server yet (NEON_AUTH_URL).",
  sessionExpired: "Your session has expired. Please sign in again.",
  signInFailed: "Sign-in failed. Please try again.",
  signOut: "Sign out",
  // Mobile sign-in page
  mobileTitle: "Sign in to the Links app",
  mobileContinue: "Returning to the app…",
  mobileBadRequest: "This sign-in link is invalid. Open the Links app and try again.",
  tryAgain: "Try again",
  // Links
  addLink: "Add link",
  save: "Save",
  saving: "Saving…",
  cancel: "Cancel",
  edit: "Edit",
  delete: "Delete",
  confirmDelete: "Remove this link from your library?\n\n{url}",
  urlPlaceholder: "https://…",
  titlePlaceholder: "Title (optional)",
  added: "Added {date}",
  noLinks: "No links yet. Share a video from your phone or add one above.",
  alreadySaved: "This video is already in your library: here is its analysis.",
  analysingNew: "Saving and analysing the video (transcript + Gemini)… this takes about 10 seconds.",
  // Analysis
  analysisTitle: "AI analysis",
  analysisFailed: "Analysis failed",
  notAnalysed: "Not analysed",
  analyze: "Analyze",
  reanalyze: "Re-analyze",
  retry: "Retry",
  analysing: "Analysing…",
  analysingWait: "Getting the transcript and asking Gemini… (about 10 s)",
  // Prompts
  promptsIntro:
    "For every YouTube video, Gemini answers each enabled prompt below, in this order. Each answer becomes a section of the analysis. These prompts are shared by all users. Changes apply to new videos and when you press Re-analyze.",
  addPrompt: "Add prompt",
  promptTitlePlaceholder: "Section title, e.g. Key quotes",
  promptInstructionPlaceholder: "Instruction for Gemini, e.g. List the 3 most memorable quotes of the video.",
  noPrompts: "No prompts yet. Add one above.",
  enabled: "Enabled",
  moveUp: "Move up",
  moveDown: "Move down",
  confirmDeletePrompt: 'Delete the prompt "{title}"?',
  // Profile
  profileLanguage: "Language",
  profileLanguageHelp: "Language of this website and of new video analyses.",
  profileUsage: "New analyses today: {count} of {limit}",
  profileUsageUnlimited: "New analyses today: {count} (no limit)",
  profileUsageHelp: "Videos already analysed for someone else are free and don't count.",
  admin: "Admin",
  // Projects
  tabProjects: "Projects",
  projects: "Projects",
  projectsIntro: "Group saved videos into projects. A video can be in several projects. Each project can have an AI summary that combines its videos' analyses.",
  newProjectPlaceholder: "New project name",
  createProject: "Create project",
  noProjects: "No projects yet. Create one above, then add videos from your library.",
  projectCounts: "Items: {count} · Analysed: {analysed}",
  allProjects: "← All projects",
  rename: "Rename",
  confirmDeleteProject: 'Delete the project "{name}"? Its videos stay in your library.',
  projectEmpty: "This project is empty. Add videos from your library below, or choose projects on a link in the Links tab.",
  removeFromProject: "Remove from project",
  addFromLibrary: "Add videos from your library",
  addSelected: "Add selected",
  libraryAllInProject: "Every link of your library is already in this project.",
  summaryTitle: "Project summary",
  generateSummary: "Generate summary",
  updateSummary: "Update summary",
  generatingSummary: "Combining the video analyses with Gemini… (about 10 s)",
  lastRefresh: "Last refresh {date}",
  summaryOutdated: "Outdated",
  summaryOutdatedHelp: "Videos or their analyses changed since this summary was written. Update it to include the changes.",
  summaryFailed: "Summary failed",
  summaryNone: "No summary yet. It combines the saved analyses of this project's videos.",
  summaryBasedOn: "Video analyses used: {count}",
  summaryTruncated: "Long analyses were shortened to fit.",
  summaryNeedsAnalyses: "No video in this project has an analysis yet, so there is nothing to summarise.",
  summarySkipped: "Items without an analysis (skipped): {count}",
  linkProjects: "Projects",
  chooseProjects: "Projects for this link",
  addToProjects: "Add to projects:",
};

type Key = keyof typeof en;

const fr: Record<Key, string> = {
  appTitle: "Mes liens",
  privacyPolicy: "Politique de confidentialité",
  termsOfUse: "Conditions d'utilisation",
  tabLinks: "Liens",
  tabPrompts: "Prompts",
  tabProfile: "Profil",
  refresh: "Actualiser",
  loading: "Chargement…",
  loadingSlow: "Chargement… (le serveur gratuit peut mettre jusqu'à une minute à démarrer)",
  signInIntro: "Enregistrez des liens et obtenez un résumé IA des vidéos YouTube.",
  signInGoogle: "Continuer avec Google",
  signingIn: "Connexion…",
  signInNotConfigured: "La connexion n'est pas encore configurée sur le serveur (NEON_AUTH_URL).",
  sessionExpired: "Votre session a expiré. Veuillez vous reconnecter.",
  signInFailed: "La connexion a échoué. Veuillez réessayer.",
  signOut: "Se déconnecter",
  mobileTitle: "Connexion à l'app Links",
  mobileContinue: "Retour à l'application…",
  mobileBadRequest: "Ce lien de connexion n'est pas valide. Ouvrez l'app Links et réessayez.",
  tryAgain: "Réessayer",
  addLink: "Ajouter",
  save: "Enregistrer",
  saving: "Enregistrement…",
  cancel: "Annuler",
  edit: "Modifier",
  delete: "Supprimer",
  confirmDelete: "Retirer ce lien de votre bibliothèque ?\n\n{url}",
  urlPlaceholder: "https://…",
  titlePlaceholder: "Titre (facultatif)",
  added: "Ajouté le {date}",
  noLinks: "Aucun lien pour l'instant. Partagez une vidéo depuis votre téléphone ou ajoutez-en une ci-dessus.",
  alreadySaved: "Cette vidéo est déjà dans votre bibliothèque : voici son analyse.",
  analysingNew: "Enregistrement et analyse de la vidéo (transcription + Gemini)… environ 10 secondes.",
  analysisTitle: "Analyse IA",
  analysisFailed: "Échec de l'analyse",
  notAnalysed: "Non analysée",
  analyze: "Analyser",
  reanalyze: "Réanalyser",
  retry: "Réessayer",
  analysing: "Analyse…",
  analysingWait: "Récupération de la transcription et interrogation de Gemini… (environ 10 s)",
  promptsIntro:
    "Pour chaque vidéo YouTube, Gemini répond à chaque prompt activé ci-dessous, dans cet ordre. Chaque réponse devient une section de l'analyse. Ces prompts sont communs à tous les utilisateurs. Les modifications s'appliquent aux nouvelles vidéos et quand vous cliquez sur Réanalyser.",
  addPrompt: "Ajouter un prompt",
  promptTitlePlaceholder: "Titre de la section, ex. Citations clés",
  promptInstructionPlaceholder: "Instruction pour Gemini, ex. Liste les 3 citations les plus marquantes de la vidéo.",
  noPrompts: "Aucun prompt. Ajoutez-en un ci-dessus.",
  enabled: "Activé",
  moveUp: "Monter",
  moveDown: "Descendre",
  confirmDeletePrompt: "Supprimer le prompt « {title} » ?",
  profileLanguage: "Langue",
  profileLanguageHelp: "Langue de ce site et des nouvelles analyses de vidéos.",
  profileUsage: "Nouvelles analyses aujourd'hui : {count} sur {limit}",
  profileUsageUnlimited: "Nouvelles analyses aujourd'hui : {count} (sans limite)",
  profileUsageHelp: "Les vidéos déjà analysées pour quelqu'un d'autre sont gratuites et ne comptent pas.",
  admin: "Admin",
  tabProjects: "Projets",
  projects: "Projets",
  projectsIntro: "Regroupez vos vidéos dans des projets. Une vidéo peut être dans plusieurs projets. Chaque projet peut avoir un résumé IA qui combine les analyses de ses vidéos.",
  newProjectPlaceholder: "Nom du nouveau projet",
  createProject: "Créer le projet",
  noProjects: "Aucun projet pour l'instant. Créez-en un ci-dessus, puis ajoutez des vidéos de votre bibliothèque.",
  projectCounts: "Éléments : {count} · Analysés : {analysed}",
  allProjects: "← Tous les projets",
  rename: "Renommer",
  confirmDeleteProject: "Supprimer le projet « {name} » ? Ses vidéos restent dans votre bibliothèque.",
  projectEmpty: "Ce projet est vide. Ajoutez des vidéos de votre bibliothèque ci-dessous, ou choisissez des projets sur un lien dans l'onglet Liens.",
  removeFromProject: "Retirer du projet",
  addFromLibrary: "Ajouter des vidéos de votre bibliothèque",
  addSelected: "Ajouter la sélection",
  libraryAllInProject: "Tous les liens de votre bibliothèque sont déjà dans ce projet.",
  summaryTitle: "Résumé du projet",
  generateSummary: "Générer le résumé",
  updateSummary: "Mettre à jour le résumé",
  generatingSummary: "Gemini combine les analyses des vidéos… (environ 10 s)",
  lastRefresh: "Dernière mise à jour le {date}",
  summaryOutdated: "Pas à jour",
  summaryOutdatedHelp: "Les vidéos ou leurs analyses ont changé depuis ce résumé. Mettez-le à jour pour inclure les changements.",
  summaryFailed: "Échec du résumé",
  summaryNone: "Pas encore de résumé. Il combine les analyses enregistrées des vidéos de ce projet.",
  summaryBasedOn: "Analyses de vidéos utilisées : {count}",
  summaryTruncated: "Les analyses longues ont été raccourcies.",
  summaryNeedsAnalyses: "Aucune vidéo de ce projet n'a encore d'analyse : il n'y a rien à résumer.",
  summarySkipped: "Éléments sans analyse (ignorés) : {count}",
  linkProjects: "Projets",
  chooseProjects: "Projets de ce lien",
  addToProjects: "Ajouter aux projets :",
};

const DICTIONARIES: Record<Language, Record<Key, string>> = { en, fr };
const STORAGE = "linksLanguage";

/** Before sign-in: the last language used in this browser, else the browser's language. */
export function initialLanguage(): Language {
  const saved = localStorage.getItem(STORAGE);
  if (saved === "en" || saved === "fr") return saved;
  return navigator.language.toLowerCase().startsWith("fr") ? "fr" : "en";
}

export type Translate = (key: Key, vars?: Record<string, string | number>) => string;

interface I18n {
  lang: Language;
  setLang: (lang: Language) => void;
  t: Translate;
}

const I18nContext = createContext<I18n | null>(null);

export function I18nProvider({ children }: { children: ReactNode }) {
  const [lang, setLangState] = useState<Language>(initialLanguage);

  const setLang = useCallback((next: Language) => {
    localStorage.setItem(STORAGE, next);
    document.documentElement.lang = next;
    setLangState(next);
  }, []);

  const t = useCallback<Translate>(
    (key, vars) =>
      Object.entries(vars ?? {}).reduce((text, [name, value]) => text.replace(`{${name}}`, String(value)), DICTIONARIES[lang][key]),
    [lang],
  );

  return <I18nContext.Provider value={{ lang, setLang, t }}>{children}</I18nContext.Provider>;
}

export function useI18n(): I18n {
  const value = useContext(I18nContext);
  if (!value) throw new Error("useI18n must be used inside <I18nProvider>");
  return value;
}
