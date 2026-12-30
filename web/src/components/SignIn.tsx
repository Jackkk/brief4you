import { useEffect, useState } from "react";
import { authApi, demoBriefApi, type DemoBriefData } from "../api";
import { languageMeta } from "../languages";
import { LANDING_LANG_KEY } from "./OnboardingModal";
import { signInWithGoogle } from "../auth";
import { useI18n, type Language } from "../i18n";
import { formatTime } from "./ChapterPanel";
import { LegalFooter } from "./LegalPage";
import "./landing.css";

interface Props {
  message: string | null;
}

type PreviewTab = "video" | "doc" | "podcast";
type PodStyle = "two_hosts" | "narrator";

const WAVE_HEIGHTS = [32, 54, 42, 78, 92, 60, 40, 84, 96, 68, 50, 74, 88, 48, 36, 64, 90, 70, 44, 82, 58, 46, 72, 60, 38, 66, 48, 30];

const CHAPTERS = [
  { id: "ch1", time: "00:00", fullTime: "00:00 / 24:10", progress: 6 },
  { id: "ch2", time: "06:14", fullTime: "06:14 / 24:10", progress: 26 },
  { id: "ch3", time: "14:02", fullTime: "14:02 / 24:10", progress: 58 },
  { id: "ch4", time: "19:48", fullTime: "19:48 / 24:10", progress: 82 },
] as const;

const COPY = {
  en: {
    navHow: "How it works",
    navProjects: "Projects & podcasts",
    navEverywhere: "Everywhere",
    signIn: "Sign in",
    register: "Register",
    heroLine1: "Understand more.",
    heroLine2: "Your way.",
    fmtVideos: "Videos",
    fmtDocs: "Documents",
    fmtPodcasts: "Podcasts",
    heroDesc:
      "Save YouTube videos, PDFs, web articles, and feeds from the web, iPhone, or Chrome. Get structured briefs, chat with any source, and listen to private podcasts—in English or French.",
    heroCta: "Try Brief4you free",
    heroSecondary: "See how it works",
    heroNote: "Sign in with Google · Private library · Web, iOS & Chrome",
    tabVideo: "Video",
    tabDoc: "PDF",
    tabPodcast: "Podcast",
    sampleLabel: "Interactive sample",
    sampleVideoTitle: "How long-context reasoning actually changes search",
    ch1: "Why keyword search misses intent",
    ch2: "Chunking vs. full-document retrieval",
    ch3: "Latency trade-offs in production",
    ch4: "Key takeaways and next steps",
    chActive: "Playing",
    sampleDocTitle: "Q4 Energy Storage Briefing.pdf",
    sampleDocMeta: "38 pages · Text & tables extracted",
    privateLabel: "Private",
    secSummary: "Summary",
    docSummaryText:
      "Utility-scale battery deployments rose sharply across grid-constrained regions, shifting planning focus from peak capacity toward multi-hour dispatch reliability.",
    secInsights: "Key ideas",
    docInsight1: "Grid interconnection wait times remain the main deployment bottleneck.",
    docInsight2: "Four-hour storage economics improved faster than two-hour sites in high-solar markets.",
    docInsight3: "Scanned appendices are flagged clearly when visual reading limits apply.",
    secConclusion: "Conclusion",
    docConclusionText:
      "Near-term investment favors co-located sites with existing transmission permits rather than greenfield builds.",
    samplePodTitle: "Morning brief: Search & Storage",
    podSourcesLabel: "Included sources",
    styleTwo: "Two hosts",
    styleNarrator: "Narrator",
    sourcesCount: "2 sources",
    strip1Title: "Save from anywhere",
    strip1Text:
      "Capture YouTube URLs and PDFs in one click from the web app, iOS Share Sheet, or Chrome side panel. Duplicates are recognized automatically.",
    strip2Title: "Get straight to the point",
    strip2Text:
      "Structured summaries, key ideas, conclusions, and timestamped video chapters—always written in your chosen profile language (EN or FR).",
    strip3Title: "Listen instead of skimming",
    strip3Text:
      "Combine videos and documents from one or more projects into a narrated or two-host podcast with clear cost estimates before you generate.",
    wfTitle: "Turn scattered tabs into a briefing you actually finish.",
    wfDesc:
      "Group videos and PDFs into projects for a combined synthesis, or pull items from different projects straight into your podcast queue.",
    wfP1: "One library, multiple projects—deleting a project never removes your saved items.",
    wfP2: "Creator chapters first; timestamped transcript chapters only when reliable data exists.",
    wfP3: "PDF files and analyses stay strictly private to your account.",
    mixerTitle: "Podcast queue",
    mixerHint: "Toggle items to test",
    mx1Title: "Product Strategy Keynote",
    mx1Proj: "Project: Quarterly Planning",
    mx2Title: "Q4 Energy Storage Briefing.pdf",
    mx2Proj: "Project: Research",
    mx3Title: "Systems Design Deep Dive",
    mx3Proj: "Project: Engineering",
    mixerCta: "Create podcast",
    surfTitle: "One library. Three places to use it.",
    surfWebTitle: "Web app",
    surfWebDesc:
      "List, thumbnail, and gallery views. Read full analyses, jump between YouTube chapters, import PDFs, manage projects, and generate podcasts.",
    surfWebTag: "Live in your browser",
    surfIosTitle: "iPhone & Share Sheet",
    surfIosDesc:
      "Send links directly from YouTube or Safari using the iOS Share Extension. Read summaries, watch with chapters, and listen on the go.",
    surfIosTag: "SwiftUI app + Share Extension",
    surfChromeTitle: "Chrome side panel",
    surfChromeDesc:
      "Save the active video or PDF while browsing, browse collapsible chapters to seek YouTube directly, and queue items for your next podcast.",
    surfChromeTag: "Manifest V3 extension",
    closeTitle: "Clear your open tabs.",
    closeDesc: "Start with your first video or PDF in under a minute—using your existing Google account.",
    closeCta: "Register with Google",
    modalSignInTitle: "Welcome back",
    modalSignInDesc: "Sign in with Google to access your library, projects, and podcasts.",
    modalRegisterTitle: "Create your library",
    modalRegisterDesc: "Register with Google in seconds. Your PDFs, projects, and podcasts stay private to your account.",
    modalNote: "We never see your Google password.",
    itemWord: "item",
    itemsWord: "items",
    episodeSuffix: "min episode",
  },
  fr: {
    navHow: "Fonctionnement",
    navProjects: "Projets & podcasts",
    navEverywhere: "Partout",
    signIn: "Connexion",
    register: "Inscription",
    heroLine1: "Comprendre plus.",
    heroLine2: "À votre façon.",
    fmtVideos: "Vidéos",
    fmtDocs: "Documents",
    fmtPodcasts: "Podcasts",
    heroDesc:
      "Enregistrez vos vidéos YouTube, PDF, articles web et flux depuis le web, l'iPhone ou Chrome. Obtenez des résumés structurés, posez vos questions et écoutez vos podcasts privés.",
    heroCta: "Essayer Brief4you",
    heroSecondary: "Voir le fonctionnement",
    heroNote: "Connexion Google · Bibliothèque privée · Web, iOS & Chrome",
    tabVideo: "Vidéo",
    tabDoc: "PDF",
    tabPodcast: "Podcast",
    sampleLabel: "Aperçu interactif",
    sampleVideoTitle: "Comment le contexte long transforme la recherche",
    ch1: "Pourquoi la recherche par mots-clés échoue",
    ch2: "Découpage vs. lecture complète du document",
    ch3: "Compromis de latence en production",
    ch4: "Points clés et suite à donner",
    chActive: "Lecture",
    sampleDocTitle: "Note stockage énergie T4.pdf",
    sampleDocMeta: "38 pages · Texte et tableaux extraits",
    privateLabel: "Privé",
    secSummary: "Résumé",
    docSummaryText:
      "Les déploiements de batteries réseau ont fortement progressé dans les zones contraintes, déplaçant l'attention vers la fiabilité sur plusieurs heures.",
    secInsights: "Idées principales",
    docInsight1: "Les délais de raccordement restent le principal frein au déploiement.",
    docInsight2: "Les sites quatre heures s'améliorent plus vite que les sites deux heures dans les régions très solaires.",
    docInsight3: "Les annexes scannées sont clairement signalées lorsque des limites s'appliquent.",
    secConclusion: "Conclusion",
    docConclusionText:
      "À court terme, les investissements privilégient les sites déjà raccordés plutôt que les nouveaux projets.",
    samplePodTitle: "Brief du matin : Recherche & Énergie",
    podSourcesLabel: "Sources incluses",
    styleTwo: "Deux voix",
    styleNarrator: "Narrateur",
    sourcesCount: "2 sources",
    strip1Title: "Enregistrez partout",
    strip1Text:
      "Sauvegardez vos vidéos YouTube et PDF depuis le web, le partage iOS ou le panneau Chrome. Les doublons sont reconnus automatiquement.",
    strip2Title: "Allez à l'essentiel",
    strip2Text:
      "Résumés structurés, idées clés, conclusions et chapitres horodatés — toujours dans votre langue de profil (FR ou EN).",
    strip3Title: "Écoutez plutôt que survoler",
    strip3Text:
      "Réunissez vidéos et documents issus d'un ou plusieurs projets dans un podcast audio avec estimation de coût avant création.",
    wfTitle: "Transformez vos onglets ouverts en un brief que vous finissez.",
    wfDesc:
      "Organisez vos contenus en projets pour une synthèse combinée, ou sélectionnez plusieurs projets pour votre liste de podcast.",
    wfP1: "Une bibliothèque, plusieurs projets : supprimer un projet ne supprime jamais vos contenus.",
    wfP2: "Chapitres du créateur en priorité ; horodatages de transcription uniquement s'ils sont fiables.",
    wfP3: "Vos PDF et leurs analyses restent strictement privés à votre compte.",
    mixerTitle: "Liste podcast",
    mixerHint: "Cochez pour tester",
    mx1Title: "Keynote stratégie produit",
    mx1Proj: "Projet : Trimestre en cours",
    mx2Title: "Note stockage énergie T4.pdf",
    mx2Proj: "Projet : Recherche",
    mx3Title: "Architecture systèmes",
    mx3Proj: "Projet : Ingénierie",
    mixerCta: "Créer le podcast",
    surfTitle: "Une bibliothèque. Trois accès.",
    surfWebTitle: "Application web",
    surfWebDesc:
      "Vues liste, vignettes et galerie. Consultez les analyses, naviguez par chapitres, importez des PDF et créez vos podcasts.",
    surfWebTag: "Disponible dans le navigateur",
    surfIosTitle: "iPhone & partage iOS",
    surfIosDesc:
      "Envoyez vos liens depuis YouTube ou Safari grâce à l'extension de partage. Lisez, regardez et écoutez en déplacement.",
    surfIosTag: "App SwiftUI + extension de partage",
    surfChromeTitle: "Panneau latéral Chrome",
    surfChromeDesc:
      "Enregistrez la vidéo ou le PDF ouvert, pilotez la vidéo via les chapitres et ajoutez des contenus à votre file de podcast.",
    surfChromeTag: "Extension Manifest V3",
    closeTitle: "Libérez vos onglets.",
    closeDesc: "Commencez avec une première vidéo ou un PDF en moins d'une minute avec votre compte Google.",
    closeCta: "S'inscrire avec Google",
    modalSignInTitle: "Bon retour",
    modalSignInDesc: "Connectez-vous avec Google pour retrouver votre bibliothèque, vos projets et vos podcasts.",
    modalRegisterTitle: "Créer votre bibliothèque",
    modalRegisterDesc: "Inscrivez-vous avec Google en quelques secondes. Vos PDF, projets et podcasts restent privés.",
    modalNote: "Nous ne voyons jamais votre mot de passe Google.",
    itemWord: "contenu",
    itemsWord: "contenus",
    episodeSuffix: "min d'épisode",
  },
} as const;

const MIXER_ITEMS = [
  { id: "m1", titleKey: "mx1Title", projKey: "mx1Proj", type: "YouTube", mins: 4, defaultChecked: true },
  { id: "m2", titleKey: "mx2Title", projKey: "mx2Proj", type: "PDF", mins: 6, defaultChecked: true },
  { id: "m3", titleKey: "mx3Title", projKey: "mx3Proj", type: "YouTube", mins: 5, defaultChecked: false },
] as const;

export default function SignIn({ message }: Props) {
  const { t, lang, setLang } = useI18n();
  const c = COPY[lang];

  const [previewTab, setPreviewTab] = useState<PreviewTab>("video");
  const [activeChapterId, setActiveChapterId] = useState<string>("ch2");
  const [podPlaying, setPodPlaying] = useState(false);
  const [podStyle, setPodStyle] = useState<PodStyle>("two_hosts");
  const [selectedMixer, setSelectedMixer] = useState<Record<string, boolean>>({
    m1: true,
    m2: true,
    m3: false,
  });

  const [modalOpen, setModalOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [demo, setDemo] = useState<DemoBriefData | null>(null);

  // Silently wake up Render free tier, record raw browser language demand, and load a cached real demo brief.
  useEffect(() => {
    fetch("/health").catch(() => undefined);
    if (navigator.language) {
      void authApi.recordLanguageRequest("web", navigator.language);
    }
    try {
      const saved = localStorage.getItem(LANDING_LANG_KEY);
      if (saved === "en" || saved === "fr") setLang(saved);
    } catch {
      // ignore storage errors
    }
    demoBriefApi
      .get()
      .then((res) => {
        if (res?.available && res.chapters && res.chapters.length > 0) setDemo(res);
      })
      .catch(() => undefined);
  }, []);

  useEffect(() => {
    if (!modalOpen) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") setModalOpen(false);
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [modalOpen]);

  const openAuth = (_mode?: string) => {
    setError(null);
    setModalOpen(true);
  };

  const startGoogleAuth = async () => {
    setBusy(true);
    setError(null);
    try {
      await signInWithGoogle(`${window.location.origin}/`); // browser leaves for Google
    } catch (err) {
      setError(err instanceof Error && err.message === "not-configured" ? t("signInNotConfigured") : t("signInFailed"));
      setBusy(false);
    }
  };

  const demoChapters =
    demo?.chapters && demo.chapters.length > 0
      ? demo.chapters.map((ch, idx) => ({
          id: `demo-${idx}`,
          time: formatTime(ch.start_seconds),
          fullTime: `${formatTime(ch.start_seconds)}${demo.duration_seconds ? ` / ${formatTime(demo.duration_seconds)}` : ""}`,
          progress: demo.duration_seconds
            ? Math.min(96, Math.max(4, Math.round((ch.start_seconds / demo.duration_seconds) * 100)))
            : (idx + 1) * 20,
          label: ch.title,
        }))
      : null;

  const activeChapter = demoChapters
    ? demoChapters.find((ch) => ch.id === activeChapterId) ?? demoChapters[0]
    : CHAPTERS.find((ch) => ch.id === activeChapterId) ?? CHAPTERS[1];
  const checkedItems = MIXER_ITEMS.filter((item) => selectedMixer[item.id]);
  const totalMins = checkedItems.reduce((sum, item) => sum + item.mins, 0);
  const podStyleLabel = podStyle === "two_hosts" ? c.styleTwo : c.styleNarrator;

  const switchLang = (next: Language) => setLang(next);

  return (
    <div className="lp-root">
      <header className="lp-topbar">
        <div className="lp-container lp-topbar-inner">
          <a className="lp-brand" href="#top" aria-label="Brief4you">
            <img className="lp-brand-wordmark" src="/logo-wordmark-white.png" alt="Brief4you" height={30} />
          </a>

          <nav className="lp-nav-links" aria-label="Primary">
            <a href="#how">{c.navHow}</a>
            <a href="#workflow">{c.navProjects}</a>
            <a href="#surfaces">{c.navEverywhere}</a>
          </nav>

          <div className="lp-topbar-right">
            <div className="lp-lang-toggle" role="group" aria-label={lang === "fr" ? "Langue" : "Language"}>
              {(["en", "fr"] as const).map((code) => {
                const meta = languageMeta(code);
                return (
                  <button
                    key={code}
                    type="button"
                    aria-pressed={lang === code}
                    title={meta.label}
                    onClick={() => {
                      switchLang(code);
                      try {
                        localStorage.setItem(LANDING_LANG_KEY, code);
                      } catch {
                        // ignore storage errors
                      }
                      void authApi.recordLanguageRequest("web", code);
                    }}
                  >
                    {meta.flag} {meta.shortLabel}
                  </button>
                );
              })}
            </div>
            <button type="button" className="lp-btn lp-btn-primary" onClick={() => openAuth("signin")}>
              {c.signIn}
            </button>
          </div>
        </div>
      </header>

      <main id="top">
        {message && (
          <div className="lp-container">
            <div className="lp-alert" role="alert">
              {message}
            </div>
          </div>
        )}

        {/* Hero */}
        <section className="lp-hero">
          <div className="lp-container lp-hero-grid">
            <div className="lp-hero-copy">
              <div className="lp-hero-mark" aria-hidden="true">
                <img src="/logo-b.png" alt="" width={40} height={40} />
              </div>
              <h1 className="lp-hero-title">
                {c.heroLine1}
                <br />
                <span className="lp-accent-word">{c.heroLine2}</span>
              </h1>
              <p className="lp-hero-formats">
                <span>{c.fmtVideos}</span>
                <span className="lp-dot" aria-hidden="true" />
                <span>{c.fmtDocs}</span>
                <span className="lp-dot" aria-hidden="true" />
                <span className="lp-fmt-podcasts">{c.fmtPodcasts}</span>
              </p>
              <p className="lp-hero-desc">{c.heroDesc}</p>
              <div className="lp-hero-actions">
                <button type="button" className="lp-btn lp-btn-primary lp-btn-lg" onClick={() => openAuth("register")}>
                  <span>{c.heroCta}</span>
                  <svg
                    width={16}
                    height={16}
                    viewBox="0 0 24 24"
                    fill="none"
                    stroke="currentColor"
                    strokeWidth={2.2}
                    strokeLinecap="round"
                    strokeLinejoin="round"
                    aria-hidden="true"
                  >
                    <path d="M5 12h14" />
                    <path d="m12 5 7 7-7 7" />
                  </svg>
                </button>
                <a className="lp-btn lp-btn-outline lp-btn-lg" href="#how">
                  {c.heroSecondary}
                </a>
              </div>
              <p className="lp-hero-note">{c.heroNote}</p>
            </div>

            {/* Interactive preview */}
            <div className="lp-preview-shell" aria-label={c.sampleLabel}>
              <div className="lp-preview-bar">
                <div className="lp-preview-tabs" role="tablist">
                  <button
                    type="button"
                    className="lp-preview-tab"
                    role="tab"
                    aria-selected={previewTab === "video"}
                    onClick={() => setPreviewTab("video")}
                  >
                    <svg viewBox="0 0 24 24" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <polygon points="6 4 20 12 6 20 6 4" />
                    </svg>
                    <span>{c.tabVideo}</span>
                  </button>
                  <button
                    type="button"
                    className="lp-preview-tab"
                    role="tab"
                    aria-selected={previewTab === "doc"}
                    onClick={() => setPreviewTab("doc")}
                  >
                    <svg viewBox="0 0 24 24" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
                      <path d="M14 2v6h6" />
                    </svg>
                    <span>{c.tabDoc}</span>
                  </button>
                  <button
                    type="button"
                    className="lp-preview-tab lp-tab-podcast"
                    role="tab"
                    aria-selected={previewTab === "podcast"}
                    onClick={() => setPreviewTab("podcast")}
                  >
                    <svg viewBox="0 0 24 24" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z" />
                      <path d="M19 10v2a7 7 0 0 1-14 0v-2" />
                      <line x1={12} x2={12} y1={19} y2={22} />
                    </svg>
                    <span>{c.tabPodcast}</span>
                  </button>
                </div>
                <span className="lp-sample-tag">
                  {demoChapters ? (lang === "fr" ? "Exemple réel en cache" : "Live cached brief") : c.sampleLabel}
                </span>
              </div>

              {previewTab === "video" && (
                <div className="lp-preview-panel" role="tabpanel">
                  <div className="lp-video-stage">
                    <div className="lp-video-meta">
                      <div className="lp-video-title">{c.sampleVideoTitle}</div>
                      <div className="lp-video-time lp-tabular">{activeChapter.fullTime}</div>
                    </div>
                    <div className="lp-scrubber" aria-hidden="true">
                      <div className="lp-scrubber-fill" style={{ width: `${activeChapter.progress}%` }} />
                    </div>
                  </div>
                  <ul className="lp-chapter-list">
                    {(demoChapters ?? CHAPTERS.map((ch) => ({ ...ch, label: c[ch.id] }))).map((ch) => {
                      const active = ch.id === activeChapter.id;
                      return (
                        <li key={ch.id}>
                          <button
                            type="button"
                            className="lp-chapter-btn"
                            aria-current={active}
                            onClick={() => setActiveChapterId(ch.id)}
                          >
                            <span className="lp-chapter-ts lp-tabular">{ch.time}</span>
                            <span className="lp-chapter-name">{ch.label}</span>
                            {active && <span className="lp-chapter-state">{c.chActive}</span>}
                          </button>
                        </li>
                      );
                    })}
                  </ul>
                </div>
              )}

              {previewTab === "doc" && (
                <div className="lp-preview-panel" role="tabpanel">
                  <div className="lp-doc-head">
                    <div>
                      <h3 className="lp-doc-title">{c.sampleDocTitle}</h3>
                      <div className="lp-doc-meta lp-tabular">{c.sampleDocMeta}</div>
                    </div>
                    <span className="lp-privacy-pill">
                      <svg
                        width={12}
                        height={12}
                        viewBox="0 0 24 24"
                        fill="none"
                        stroke="currentColor"
                        strokeWidth={2.4}
                        strokeLinecap="round"
                        strokeLinejoin="round"
                        aria-hidden="true"
                      >
                        <rect width={18} height={11} x={3} y={11} rx={2} />
                        <path d="M7 11V7a5 5 0 0 1 10 0v4" />
                      </svg>
                      <span>{c.privateLabel}</span>
                    </span>
                  </div>
                  <div className="lp-doc-sections">
                    <div className="lp-doc-section">
                      <h4>{c.secSummary}</h4>
                      <p>{c.docSummaryText}</p>
                    </div>
                    <div className="lp-doc-section">
                      <h4>{c.secInsights}</h4>
                      <ul>
                        <li>{c.docInsight1}</li>
                        <li>{c.docInsight2}</li>
                        <li>{c.docInsight3}</li>
                      </ul>
                    </div>
                    <div className="lp-doc-section">
                      <h4>{c.secConclusion}</h4>
                      <p>{c.docConclusionText}</p>
                    </div>
                  </div>
                </div>
              )}

              {previewTab === "podcast" && (
                <div className="lp-preview-panel" role="tabpanel">
                  <div>
                    <h3 className="lp-podcast-title">{c.samplePodTitle}</h3>
                    <div className="lp-podcast-sub lp-tabular">
                      {c.sourcesCount} · {podStyleLabel} · 10 min
                    </div>
                  </div>

                  <div className="lp-podcast-controls">
                    <button
                      type="button"
                      className="lp-play-btn"
                      aria-label={podPlaying ? "Pause sample waveform" : "Play sample waveform"}
                      onClick={() => setPodPlaying((p) => !p)}
                    >
                      {podPlaying ? (
                        <svg width={18} height={18} viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
                          <rect x={6} y={4} width={4} height={16} rx={1} />
                          <rect x={14} y={4} width={4} height={16} rx={1} />
                        </svg>
                      ) : (
                        <svg width={18} height={18} viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
                          <polygon points="6 4 20 12 6 20 6 4" />
                        </svg>
                      )}
                    </button>
                    <div className={`lp-wave${podPlaying ? " playing" : ""}`} aria-hidden="true">
                      {WAVE_HEIGHTS.map((h, i) => (
                        <span key={i} className={i < 9 ? "played" : undefined} style={{ height: `${h}%` }} />
                      ))}
                    </div>
                    <span className="lp-podcast-time lp-tabular">02:18</span>
                  </div>

                  <div className="lp-podcast-sources">
                    <div className="lp-sources-label">{c.podSourcesLabel}</div>
                    <div className="lp-source-row">
                      <span>{c.sampleVideoTitle}</span>
                      <span className="lp-source-kind">YouTube</span>
                    </div>
                    <div className="lp-source-row">
                      <span>{c.sampleDocTitle}</span>
                      <span className="lp-source-kind">PDF</span>
                    </div>
                  </div>

                  <div className="lp-podcast-opts">
                    <div className="lp-style-pills" role="group">
                      <button
                        type="button"
                        className="lp-style-pill"
                        aria-pressed={podStyle === "two_hosts"}
                        onClick={() => setPodStyle("two_hosts")}
                      >
                        {c.styleTwo}
                      </button>
                      <button
                        type="button"
                        className="lp-style-pill"
                        aria-pressed={podStyle === "narrator"}
                        onClick={() => setPodStyle("narrator")}
                      >
                        {c.styleNarrator}
                      </button>
                    </div>
                    <span className="lp-sample-tag lp-tabular">Google TTS / Fish Audio</span>
                  </div>
                </div>
              )}
            </div>
          </div>
        </section>

        {/* Three-column strip */}
        <section className="lp-strip" id="how">
          <div className="lp-container lp-strip-grid">
            <div className="lp-strip-item">
              <svg className="lp-strip-icon" viewBox="0 0 24 24" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                <path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z" />
              </svg>
              <h3>{c.strip1Title}</h3>
              <p>{c.strip1Text}</p>
            </div>
            <div className="lp-strip-item">
              <svg className="lp-strip-icon" viewBox="0 0 24 24" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                <line x1={8} y1={6} x2={21} y2={6} />
                <line x1={8} y1={12} x2={21} y2={12} />
                <line x1={8} y1={18} x2={21} y2={18} />
                <line x1={3} y1={6} x2={3.01} y2={6} />
                <line x1={3} y1={12} x2={3.01} y2={12} />
                <line x1={3} y1={18} x2={3.01} y2={18} />
              </svg>
              <h3>{c.strip2Title}</h3>
              <p>{c.strip2Text}</p>
            </div>
            <div className="lp-strip-item podcast-tone">
              <svg className="lp-strip-icon" viewBox="0 0 24 24" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                <path d="M3 18v-6a9 9 0 0 1 18 0v6" />
                <path d="M21 19a2 2 0 0 1-2 2h-1a2 2 0 0 1-2-2v-3a2 2 0 0 1 2-2h3zM3 19a2 2 0 0 0 2 2h1a2 2 0 0 0 2-2v-3a2 2 0 0 0-2-2H3z" />
              </svg>
              <h3>{c.strip3Title}</h3>
              <p>{c.strip3Text}</p>
            </div>
          </div>
        </section>

        {/* Workflow */}
        <section className="lp-workflow" id="workflow">
          <div className="lp-container lp-workflow-grid">
            <div>
              <h2 className="lp-section-title">{c.wfTitle}</h2>
              <p className="lp-section-desc">{c.wfDesc}</p>
              <ul className="lp-workflow-points">
                <li>
                  <svg viewBox="0 0 24 24" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                    <polyline points="20 6 9 17 4 12" />
                  </svg>
                  <span>{c.wfP1}</span>
                </li>
                <li>
                  <svg viewBox="0 0 24 24" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                    <polyline points="20 6 9 17 4 12" />
                  </svg>
                  <span>{c.wfP2}</span>
                </li>
                <li>
                  <svg viewBox="0 0 24 24" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                    <polyline points="20 6 9 17 4 12" />
                  </svg>
                  <span>{c.wfP3}</span>
                </li>
              </ul>
            </div>

            <div className="lp-mixer">
              <div className="lp-mixer-header">
                <strong>{c.mixerTitle}</strong>
                <span>{c.mixerHint}</span>
              </div>
              <div className="lp-mixer-list">
                {MIXER_ITEMS.map((item) => (
                  <label className="lp-mixer-item" key={item.id}>
                    <input
                      type="checkbox"
                      checked={!!selectedMixer[item.id]}
                      onChange={() =>
                        setSelectedMixer((prev) => ({
                          ...prev,
                          [item.id]: !prev[item.id],
                        }))
                      }
                    />
                    <span className="lp-mixer-item-title">
                      <span>{c[item.titleKey]}</span>
                      <span className="lp-mixer-item-sub">{c[item.projKey]}</span>
                    </span>
                    <span className="lp-mixer-item-type">{item.type}</span>
                  </label>
                ))}
              </div>
              <div className="lp-mixer-footer">
                <div className="lp-mixer-summary lp-tabular">
                  <strong>
                    {checkedItems.length} {checkedItems.length === 1 ? c.itemWord : c.itemsWord}
                  </strong>
                  {checkedItems.length > 0 && ` · ~${totalMins} ${c.episodeSuffix}`}
                </div>
                <button type="button" className="lp-btn lp-btn-primary" onClick={() => openAuth("register")}>
                  {c.mixerCta}
                </button>
              </div>
            </div>
          </div>
        </section>

        {/* Surfaces */}
        <section className="lp-surfaces" id="surfaces">
          <div className="lp-container">
            <div className="lp-surfaces-head">
              <h2 className="lp-section-title">{c.surfTitle}</h2>
            </div>
            <div className="lp-surfaces-grid">
              <article className="lp-surface-item">
                <div className="lp-surface-icon tone-web" aria-hidden="true">
                  <svg width={22} height={22} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.9} strokeLinecap="round" strokeLinejoin="round">
                    <circle cx={12} cy={12} r={9} />
                    <path d="M3 12h18" />
                    <path d="M12 3a14 14 0 0 1 0 18 14 14 0 0 1 0-18Z" />
                  </svg>
                </div>
                <h3>{c.surfWebTitle}</h3>
                <p>{c.surfWebDesc}</p>
                <span className="lp-surface-tag">{c.surfWebTag}</span>
              </article>
              <article className="lp-surface-item">
                <div className="lp-surface-icon tone-ios" aria-hidden="true">
                  <svg width={22} height={22} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.9} strokeLinecap="round" strokeLinejoin="round">
                    <rect x={6} y={2} width={12} height={20} rx={3} />
                    <line x1={12} y1={18} x2={12.01} y2={18} strokeWidth={2.4} />
                  </svg>
                </div>
                <h3>{c.surfIosTitle}</h3>
                <p>{c.surfIosDesc}</p>
                <span className="lp-surface-tag">{c.surfIosTag}</span>
              </article>
              <article className="lp-surface-item">
                <div className="lp-surface-icon tone-chrome" aria-hidden="true">
                  <svg width={22} height={22} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.9} strokeLinecap="round" strokeLinejoin="round">
                    <circle cx={12} cy={12} r={9} />
                    <circle cx={12} cy={12} r={3.5} />
                    <line x1={12} y1={8.5} x2={20.5} y2={8.5} />
                    <line x1={9} y1={13.7} x2={4.8} y2={6.3} />
                    <line x1={15} y1={13.7} x2={10.8} y2={21} />
                  </svg>
                </div>
                <h3>{c.surfChromeTitle}</h3>
                <p>{c.surfChromeDesc}</p>
                <a className="lp-btn lp-btn-primary lp-ext-download" href="/downloads/brief4you-chrome-extension.zip" download>
                  <svg width={15} height={15} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2.2} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                    <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" />
                    <polyline points="7 10 12 15 17 10" />
                    <line x1={12} y1={15} x2={12} y2={3} />
                  </svg>
                  <span>{lang === "fr" ? "Télécharger l'extension (.zip)" : "Download extension (.zip)"}</span>
                </a>
                <span className="lp-surface-tag">{c.surfChromeTag}</span>
              </article>
            </div>

            <div className="lp-ext-guide">
              <div>
                <h3>{lang === "fr" ? "Comment installer l'extension Chrome" : "How to install the Chrome extension"}</h3>
                <p className="lp-ext-sub">
                  {lang === "fr"
                    ? "En attendant la publication sur le Chrome Web Store, l'installation manuelle prend moins d'une minute."
                    : "Takes under a minute using Chrome's built-in Developer mode."}
                </p>
              </div>
              <ol className="lp-ext-steps">
                <li>
                  <strong>{lang === "fr" ? "Téléchargez & dézippez" : "Download & unzip"}</strong> —{" "}
                  {lang === "fr"
                    ? "placez le dossier extrait dans un répertoire local fixe (hors OneDrive / iCloud pour éviter les conflits de synchronisation)."
                    : "extract the zip to a permanent local folder (outside OneDrive / iCloud to avoid sync conflicts)."}
                </li>
                <li>
                  <strong>{lang === "fr" ? "Ouvrez Chrome" : "Open Chrome extensions"}</strong> —{" "}
                  {lang === "fr" ? "allez sur " : "navigate to "}
                  <code>chrome://extensions</code>
                </li>
                <li>
                  <strong>{lang === "fr" ? "Activez le mode développeur" : "Enable Developer mode"}</strong> —{" "}
                  {lang === "fr"
                    ? "interrupteur en haut à droite de la page."
                    : "toggle the switch in the top-right corner."}
                </li>
                <li>
                  <strong>{lang === "fr" ? "Chargez l'extension" : "Load unpacked"}</strong> —{" "}
                  {lang === "fr"
                    ? "cliquez sur « Charger l'extension non empaquetée » et sélectionnez le dossier dézippé (contenant manifest.json)."
                    : "click “Load unpacked” and select the unzipped folder containing manifest.json."}
                </li>
              </ol>
            </div>
          </div>
        </section>

        {/* Closing band */}
        <section className="lp-closing">
          <div className="lp-container">
            <div className="lp-closing-box">
              <div>
                <h2>{c.closeTitle}</h2>
                <p>{c.closeDesc}</p>
              </div>
              <button type="button" className="lp-btn lp-btn-white lp-btn-lg" onClick={() => openAuth("register")}>
                {c.closeCta}
              </button>
            </div>
          </div>
        </section>
      </main>

      <footer className="lp-footer">
        <div className="lp-container">
          <LegalFooter />
        </div>
      </footer>

      {/* Sign in / Register modal */}
      {modalOpen && (
        <div
          className="lp-modal-backdrop"
          onClick={(e) => {
            if (e.target === e.currentTarget) setModalOpen(false);
          }}
        >
          <div className="lp-modal" role="dialog" aria-modal="true" aria-labelledby="lp-auth-title">
            <button
              type="button"
              className="lp-modal-close"
              aria-label="Close"
              onClick={() => setModalOpen(false)}
            >
              <svg width={18} height={18} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round">
                <line x1={18} y1={6} x2={6} y2={18} />
                <line x1={6} y1={6} x2={18} y2={18} />
              </svg>
            </button>

            <div className="lp-modal-head">
              <img src="/logo-b.png" alt="" width={30} height={30} />
              <span>{t("appTitle")}</span>
            </div>

            <h3 id="lp-auth-title">{c.modalSignInTitle}</h3>
            <p>{c.modalSignInDesc}</p>

            <button
              type="button"
              className="lp-google-btn"
              disabled={busy}
              onClick={() => void startGoogleAuth()}
            >
              <svg width={18} height={18} viewBox="0 0 24 24" aria-hidden="true">
                <path fill="#4285F4" d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z" />
                <path fill="#34A853" d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z" />
                <path fill="#FBBC05" d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z" />
                <path fill="#EA4335" d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z" />
              </svg>
              <span>{busy ? t("signingIn") : t("signInGoogle")}</span>
            </button>

            {(error || message) && (
              <p className="lp-modal-error" role="alert">
                {error || message}
              </p>
            )}

            <p className="lp-modal-footnote">{c.modalNote}</p>
          </div>
        </div>
      )}
    </div>
  );
}
