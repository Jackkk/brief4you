import { useEffect, useRef, useState, type ReactNode } from "react";
import Markdown from "react-markdown";
import { linksApi, shareApi } from "../api";
import { DEFAULT_BRIEF_LANGUAGES, languageMeta } from "../languages";
import type { Link } from "../types";
import { useI18n } from "../i18n";
import ChatPanel, { ChatIcon } from "./ChatPanel";
import InsightCardModal from "./InsightCardModal";
import {
  ArtisanProgress,
  SadArtisan,
  SparkBurst,
  friendlyUnreadableMessage,
  isUnreadablePageError,
  useAnalysisSteps,
} from "./MicroDelight";
import PdfNotes from "./PdfNotes";
import { SourceTextModal } from "./SourceTextModal";
import { computeBriefReclaimStats, formatDurationCompact } from "../timeReclaimed";

function ReclaimedBriefPill({ link }: { link: Link }) {
  const { lang } = useI18n();
  const stats = computeBriefReclaimStats(link);
  if (!stats) return null;
  const savedLabel = formatDurationCompact(stats.savedSeconds);
  const origTime = formatDurationCompact(stats.originalSeconds);
  const briefTime = formatDurationCompact(stats.analysisSeconds);
  const tip =
    lang === "fr"
      ? stats.isVideo
        ? `Vidéo : ${origTime}${stats.originalWords ? ` (~${stats.originalWords.toLocaleString()} mots)` : ""} · Brief : ${stats.analysisWords.toLocaleString()} mots (${briefTime}) · Temps gagné : ~${savedLabel} (${stats.savedPct}% plus court)`
        : `Document nettoyé : ${stats.originalWords ? `${stats.originalWords.toLocaleString()} mots` : origTime} (${origTime}) · Brief : ${stats.analysisWords.toLocaleString()} mots (${briefTime}) · Temps gagné : ~${savedLabel} (${stats.savedPct}% plus court)`
      : stats.isVideo
        ? `Video: ${origTime}${stats.originalWords ? ` (~${stats.originalWords.toLocaleString()} words)` : ""} · Brief: ${stats.analysisWords.toLocaleString()} words (${briefTime}) · Time reclaimed: ~${savedLabel} (${stats.savedPct}% shorter)`
        : `Cleaned original: ${stats.originalWords ? `${stats.originalWords.toLocaleString()} words` : origTime} (${origTime}) · Brief: ${stats.analysisWords.toLocaleString()} words (${briefTime}) · Time reclaimed: ~${savedLabel} (${stats.savedPct}% shorter)`;
  return (
    <span className="reclaimed-brief-pill" data-tip={tip} aria-label={tip}>
      <span aria-hidden="true">⏱</span>
      <span>{lang === "fr" ? `~${savedLabel} gagnées` : `~${savedLabel} saved`}</span>
    </span>
  );
}

function FriendlyErrorBlock({
  error,
  lang,
  fallbackLabel,
  action,
}: {
  error: string | null;
  lang: "en" | "fr";
  fallbackLabel: string;
  action: ReactNode;
}) {
  const unreadable = isUnreadablePageError(error);
  if (unreadable) {
    return (
      <div className="sad-artisan-card" role="status">
        <SadArtisan size={42} />
        <div className="sad-artisan-copy">
          <strong>{lang === "fr" ? "Oups…" : "Oops…"}</strong>
          <span>{friendlyUnreadableMessage(unreadable, lang)}</span>
        </div>
        {action}
      </div>
    );
  }
  return (
    <div className="analysis-row">
      <span className="status-label status-error">{fallbackLabel}</span>
      <span className="error analysis-error">{error}</span>
      {action}
    </div>
  );
}

const BriefIcon = ({ size = 13 }: { size?: number }) => (
  <svg
    viewBox="0 0 24 24"
    width={size}
    height={size}
    fill="none"
    stroke="currentColor"
    strokeWidth={2}
    strokeLinecap="round"
    strokeLinejoin="round"
    aria-hidden="true"
  >
    <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8Z" />
    <path d="M14 2v6h6" />
    <line x1="8" y1="13" x2="16" y2="13" />
    <line x1="8" y1="17" x2="13" y2="17" />
  </svg>
);

const SECTION_TITLE_MAP: Record<string, { en: string; fr: string }> = {
  summary: { en: "Summary", fr: "Résumé" },
  "main insights": { en: "Main insights", fr: "Points clés" },
  conclusion: { en: "Conclusion", fr: "Conclusion" },
};

export function localizeSectionTitle(title: string, lang: "en" | "fr"): string {
  const mapped = SECTION_TITLE_MAP[title.trim().toLowerCase()];
  return mapped ? mapped[lang] : title;
}

interface Props {
  link: Link;
  analyzing: boolean;
  defaultOpen: boolean;
  onReanalyze: () => void;
  isAdmin: boolean;
  compact?: boolean;
  onOpenModal?: () => void;
  /** Optional extra pill button rendered in the action badge row (e.g. "Remove from project"). */
  extraAction?: ReactNode;
  /** User's preferred languages for flag buttons. */
  preferredLanguages?: string[];
  /** When inside a project, lazily translate to this language when the brief is opened. */
  targetLanguage?: string;
}

/** Shared brief translation state used by both inline `LinkAnalysis` and modal `AnalysisBody`. */
function useBriefTranslation(
  link: Link,
  options: { open: boolean; preferredLanguages?: string[]; targetLanguage?: string },
) {
  const { lang } = useI18n();
  const [translatedLink, setTranslatedLink] = useState<Link | null>(null);
  const [translatingLang, setTranslatingLang] = useState<string | null>(null);
  const [translateError, setTranslateError] = useState<string | null>(null);
  const autoAttemptedRef = useRef<string | null>(null);

  const activeLink = translatedLink && translatedLink.id === link.id ? translatedLink : link;
  const activeLang = activeLink.analysis?.language || activeLink.language || lang;

  const flagCodes = Array.from(
    new Set([
      ...(options.preferredLanguages && options.preferredLanguages.length > 0
        ? options.preferredLanguages
        : DEFAULT_BRIEF_LANGUAGES),
      ...(options.targetLanguage ? [options.targetLanguage] : []),
      activeLang,
    ]),
  );

  const switchBriefLanguage = async (target: string) => {
    if (target === activeLang || translatingLang || !link.analysis) return;
    setTranslatingLang(target);
    setTranslateError(null);
    try {
      const updated = await linksApi.translate(link.id, target);
      setTranslatedLink(updated);
    } catch (err) {
      setTranslateError(
        err instanceof Error ? err.message : lang === "fr" ? "Traduction échouée." : "Translation failed.",
      );
    } finally {
      setTranslatingLang(null);
    }
  };

  // Lazy translation: when a brief is opened inside a project whose language differs, translate on demand.
  useEffect(() => {
    const target = options.targetLanguage;
    if (!options.open || !target || !link.analysis || translatingLang) return;
    if (activeLang === target) return;
    const key = `${link.id}:${target}`;
    if (autoAttemptedRef.current === key) return;
    autoAttemptedRef.current = key;
    void switchBriefLanguage(target);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [options.open, options.targetLanguage, link.id, activeLang, link.analysis]);

  const translateSteps = [
    {
      work: "writing" as const,
      label:
        lang === "fr"
          ? `Traduction du brief (${translatingLang ? languageMeta(translatingLang).label : ""})…`
          : `Translating brief (${translatingLang ? languageMeta(translatingLang).label : ""})…`,
      durationMs: 2200,
    },
    {
      work: "carving" as const,
      label: lang === "fr" ? "Mise en forme et mise en cache…" : "Polishing & caching…",
      durationMs: 4000,
    },
  ];

  const flagButtons = (
    <span className="lang-switch" role="group" aria-label={lang === "fr" ? "Langue du brief" : "Brief language"}>
      {flagCodes.map((code) => {
        const meta = languageMeta(code);
        return (
          <button
            key={code}
            type="button"
            className={code === activeLang ? "tab active small" : "tab small"}
            aria-pressed={code === activeLang}
            title={meta.label}
            disabled={!!translatingLang}
            onClick={() => void switchBriefLanguage(code)}
          >
            {meta.flag} {meta.shortLabel}
          </button>
        );
      })}
    </span>
  );

  return { activeLink, activeLang, translatingLang, translateError, translateSteps, flagButtons };
}

function buildMarkdown(link: Link): string {
  const title = link.document ? link.title || link.document.filename : link.title || link.url;
  const parts = [`# ${title}`, ""];
  const source = link.document ? link.document.source_url : link.url;
  if (source) parts.push(`Source: ${source}`, "");
  if (link.analysis?.sections?.length) {
    for (const s of link.analysis.sections) {
      parts.push(`## ${s.title}`, "", s.content, "");
    }
  }
  return parts.join("\n").trim();
}

function SummaryUtilityButtons({ link }: { link: Link }) {
  const { lang } = useI18n();
  const [copiedMd, setCopiedMd] = useState(false);
  const [shareMsg, setShareMsg] = useState<string | null>(null);
  const [sharing, setSharing] = useState(false);
  const isPdf = link.source_type === "pdf";

  const copyMarkdown = async () => {
    try {
      await navigator.clipboard.writeText(buildMarkdown(link));
      setCopiedMd(true);
      window.setTimeout(() => setCopiedMd(false), 1600);
    } catch {
      // ignore clipboard errors
    }
  };

  const shareBrief = async () => {
    setSharing(true);
    setShareMsg(null);
    try {
      const info = await shareApi.create(link.id);
      const absUrl = `${window.location.origin}${info.path}`;
      try {
        await navigator.clipboard.writeText(absUrl);
        setShareMsg(lang === "fr" ? "Lien de partage copié ✓" : "Share link copied ✓");
      } catch {
        window.prompt(lang === "fr" ? "Lien de partage" : "Share link", absUrl);
      }
      window.setTimeout(() => setShareMsg(null), 2600);
    } catch {
      setShareMsg(lang === "fr" ? "Erreur de partage" : "Could not share");
    } finally {
      setSharing(false);
    }
  };

  return (
    <span className="summary-utils">
      <button type="button" className="secondary small" onClick={() => void copyMarkdown()}>
        {copiedMd ? (lang === "fr" ? "Copié ✓" : "Copied ✓") : lang === "fr" ? "Copier MD" : "Copy MD"}
      </button>
      {!isPdf && (
        <button type="button" className="secondary small" disabled={sharing} onClick={() => void shareBrief()}>
          {shareMsg || (lang === "fr" ? "Partager" : "Share")}
        </button>
      )}
    </span>
  );
}

/** Shared body used both inline and inside the Gallery summary modal. */
export function AnalysisBody({
  link,
  analyzing,
  onReanalyze,
  isAdmin,
  preferredLanguages,
  targetLanguage,
}: {
  link: Link;
  analyzing: boolean;
  onReanalyze: () => void;
  isAdmin: boolean;
  preferredLanguages?: string[];
  targetLanguage?: string;
}) {
  const { t, lang } = useI18n();
  const [chatOpen, setChatOpen] = useState(false);
  const [sourceOpen, setSourceOpen] = useState(false);
  const [cardSeed, setCardSeed] = useState<{ title: string; text: string } | null>(null);
  const { activeLink, activeLang, translatingLang, translateError, translateSteps, flagButtons } = useBriefTranslation(
    link,
    { open: true, preferredLanguages, targetLanguage },
  );
  const isPdf = activeLink.source_type === "pdf";
  const isWeb = activeLink.source_type === "web";
  const steps = useAnalysisSteps(isPdf ? "pdf" : isWeb ? "web" : "video");
  const prevAnalyzing = useRef(analyzing);
  const [justFinished, setJustFinished] = useState(false);

  useEffect(() => {
    if (prevAnalyzing.current && !analyzing && link.analysis_status === "done") {
      setJustFinished(true);
    }
    prevAnalyzing.current = analyzing;
  }, [analyzing, link.analysis_status]);

  const label =
    link.analysis_status === "none" ? t("analyze") : link.analysis_status === "error" ? t("retry") : t("reanalyze");
  const button = (isAdmin || isPdf || isWeb || link.analysis_status !== "done") && (
    <button type="button" className="secondary small" onClick={onReanalyze} disabled={analyzing}>
      {analyzing ? t("analysing") : label}
    </button>
  );

  if (analyzing) {
    return (
      <div className="analysis-loading">
        <ArtisanProgress steps={steps} size={42} />
      </div>
    );
  }

  if (translatingLang) {
    return (
      <div className="analysis-loading">
        <ArtisanProgress steps={translateSteps} size={42} />
      </div>
    );
  }

  return (
    <div className={justFinished ? "brief-ready-shimmer" : undefined}>
      {justFinished && (
        <span className="spark-anchor" style={{ position: "absolute", right: 20, top: 8 }}>
          <SparkBurst active tier="subtle" onDone={() => setJustFinished(false)} />
        </span>
      )}
      {activeLink.analysis_status === "error" && (
        <FriendlyErrorBlock
          error={activeLink.analysis_error}
          lang={lang}
          fallbackLabel={t("analysisFailed")}
          action={button}
        />
      )}
      {isPdf && activeLink.document && <PdfNotes doc={activeLink.document} analysed={!!activeLink.analysis} />}
      {activeLink.analysis ? (
        <>
          <div className="analysis-meta-row">
            <span className="summary-utils">
              <ReclaimedBriefPill link={activeLink} />
              {flagButtons}
              <button
                type="button"
                className={chatOpen ? "chat-toggle-btn active" : "chat-toggle-btn"}
                aria-expanded={chatOpen}
                onClick={() => setChatOpen((o) => !o)}
              >
                <ChatIcon size={13} />
                <span>{lang === "fr" ? "Discuter" : "Chat"}</span>
              </button>
              {(isPdf || isWeb) && (
                <button
                  type="button"
                  className="secondary small"
                  data-tip={
                    isPdf
                      ? lang === "fr" ? "Afficher la transcription Markdown du PDF" : "View the PDF transcribed to Markdown"
                      : lang === "fr" ? "Afficher le texte nettoyé de la page" : "View the cleaned web page text"
                  }
                  onClick={() => setSourceOpen(true)}
                >
                  {isPdf ? (lang === "fr" ? "MD du PDF" : "PDF MD") : (lang === "fr" ? "Texte nettoyé" : "Cleaned text")}
                </button>
              )}
              <SummaryUtilityButtons link={activeLink} />
            </span>
          </div>
          {sourceOpen && <SourceTextModal link={activeLink} onClose={() => setSourceOpen(false)} />}
          {translateError && <p className="error">{translateError}</p>}
          {chatOpen && <ChatPanel link={activeLink} onClose={() => setChatOpen(false)} />}
          {activeLink.analysis.sections.map((section) => {
            const displayTitle = localizeSectionTitle(section.title, activeLang === "fr" ? "fr" : "en");
            return (
              <section key={section.prompt_id} className="analysis-section">
                <div className="analysis-section-head">
                  <h3>{displayTitle}</h3>
                  <button
                    type="button"
                    className="insight-trigger-btn"
                    data-tip={lang === "fr" ? "Créer une carte image pour X, LinkedIn ou WhatsApp" : "Create a shareable card for X, LinkedIn, or WhatsApp"}
                    onClick={() => setCardSeed({ title: displayTitle, text: section.content })}
                  >
                    {lang === "fr" ? "Carte" : "Share card"}
                  </button>
                </div>
                <div className="markdown">
                  <Markdown>{section.content}</Markdown>
                </div>
              </section>
            );
          })}
          {cardSeed && (
            <InsightCardModal
              link={activeLink}
              initialSectionTitle={cardSeed.title}
              initialText={cardSeed.text}
              onClose={() => setCardSeed(null)}
            />
          )}
          {activeLink.analysis_status !== "error" && button}
        </>
      ) : (
        link.analysis_status !== "error" && (
          <div className="analysis-row">
            <span className="status-label">{t("notAnalysed")}</span>
            {button}
          </div>
        )
      )}
    </div>
  );
}

/**
 * Calm, unobtrusive summary disclosure for YouTube, PDF, and Web article links.
 */
export default function LinkAnalysis({
  link,
  analyzing,
  defaultOpen,
  onReanalyze,
  isAdmin,
  compact,
  onOpenModal,
  extraAction,
  preferredLanguages,
  targetLanguage,
}: Props) {
  const { t, lang } = useI18n();
  const [open, setOpen] = useState(defaultOpen);
  const [chatOpen, setChatOpen] = useState(false);
  const [sourceOpen, setSourceOpen] = useState(false);
  const [cardSeed, setCardSeed] = useState<{ title: string; text: string } | null>(null);
  const { activeLink, activeLang, translatingLang, translateError, translateSteps, flagButtons } = useBriefTranslation(
    link,
    { open, preferredLanguages, targetLanguage },
  );
  const isPdf = activeLink.source_type === "pdf";
  const isWeb = activeLink.source_type === "web";
  const steps = useAnalysisSteps(isPdf ? "pdf" : isWeb ? "web" : "video");
  const prevAnalyzing = useRef(analyzing);
  const [justFinished, setJustFinished] = useState(false);

  useEffect(() => {
    if (prevAnalyzing.current && !analyzing && link.analysis_status === "done") {
      setJustFinished(true);
    }
    prevAnalyzing.current = analyzing;
  }, [analyzing, link.analysis_status]);

  const closeLabel = lang === "fr" ? `${t("analysisTitle")} — fermer` : `${t("analysisTitle")} — close`;
  const openLabel = t("analysisTitle");

  const label =
    link.analysis_status === "none" ? t("analyze") : link.analysis_status === "error" ? t("retry") : t("reanalyze");
  const button = (isAdmin || isPdf || isWeb || link.analysis_status !== "done") && (
    <button type="button" className="secondary small" onClick={onReanalyze} disabled={analyzing}>
      {analyzing ? t("analysing") : label}
    </button>
  );

  if (analyzing) {
    return (
      <div className="analysis">
        <div className="analysis-loading">
          <ArtisanProgress steps={steps} size={40} compact={compact} />
        </div>
        {extraAction && <div className="analysis-action-bar">{extraAction}</div>}
      </div>
    );
  }

  if (compact && onOpenModal) {
    if (link.analysis) {
      return (
        <span className="spark-anchor">
          <button
            type="button"
            className={justFinished ? "summary-trigger brief-ready-shimmer" : "summary-trigger"}
            onClick={onOpenModal}
          >
            <BriefIcon size={13} />
            <span>{t("analysisTitle")}</span>
          </button>
          <SparkBurst active={justFinished} tier="subtle" onDone={() => setJustFinished(false)} />
        </span>
      );
    }
    if (link.analysis_status === "error") {
      return (
        <button type="button" className="summary-trigger error-tone" onClick={onOpenModal}>
          <span className="status-dot error" aria-hidden="true" />
          <span>{t("analysisFailed")}</span>
        </button>
      );
    }
    return button || null;
  }

  const errorRow = link.analysis_status === "error" && (
    <div className="analysis">
      <FriendlyErrorBlock
        error={link.analysis_error}
        lang={lang}
        fallbackLabel={t("analysisFailed")}
        action={button}
      />
    </div>
  );

  const notes = isPdf && link.document && <PdfNotes doc={link.document} analysed={!!link.analysis} />;

  const analysis = activeLink.analysis;
  if (!analysis) {
    return (
      <>
        {errorRow || (
          <div className="analysis analysis-row">
            <span className="status-label">{isWeb ? (lang === "fr" ? "Article web" : "Web article") : t("notAnalysed")}</span>
            {button}
            {extraAction}
          </div>
        )}
        {errorRow && extraAction && <div className="analysis-action-bar">{extraAction}</div>}
        {notes}
      </>
    );
  }

  const scrollItemToTop = () => {
    window.requestAnimationFrame(() => {
      const el = document.getElementById(`link-${link.id}`);
      if (!el) return;
      const stickyBar = document.querySelector<HTMLElement>(".sticky-library-bar");
      const topBar = document.querySelector<HTMLElement>(".app-topbar");
      const offset = Math.max(
        stickyBar ? stickyBar.getBoundingClientRect().bottom : 0,
        topBar ? topBar.getBoundingClientRect().bottom : 0,
      );
      const targetTop = Math.max(0, window.scrollY + el.getBoundingClientRect().top - offset - 12);
      window.scrollTo({ top: targetTop, behavior: "smooth" });
    });
  };

  return (
    <>
      {errorRow}
      {notes}
      <div className="analysis">
        <div className="analysis-action-bar">
          <button
            type="button"
            className={open ? "chat-toggle-btn active" : "chat-toggle-btn"}
            aria-expanded={open}
            onClick={() => {
              setOpen((o) => !o);
              scrollItemToTop();
            }}
          >
            <BriefIcon size={13} />
            <span>{open ? closeLabel : openLabel}</span>
          </button>
          <button
            type="button"
            className={chatOpen ? "chat-toggle-btn active" : "chat-toggle-btn"}
            aria-expanded={chatOpen}
            onClick={() => {
              setChatOpen((o) => !o);
              scrollItemToTop();
            }}
          >
            <ChatIcon size={13} />
            <span>{lang === "fr" ? "Discuter" : "Chat"}</span>
          </button>
          {(isPdf || isWeb) && (
            <button
              type="button"
              className="secondary small"
              data-tip={
                isPdf
                  ? lang === "fr" ? "Afficher la transcription Markdown du PDF" : "View the PDF transcribed to Markdown"
                  : lang === "fr" ? "Afficher le texte nettoyé de la page" : "View the cleaned web page text"
              }
              onClick={() => setSourceOpen(true)}
            >
              {isPdf ? (lang === "fr" ? "MD du PDF" : "PDF MD") : (lang === "fr" ? "Texte nettoyé" : "Cleaned text")}
            </button>
          )}
          <ReclaimedBriefPill link={activeLink} />
          {extraAction}
        </div>
        {sourceOpen && <SourceTextModal link={activeLink} onClose={() => setSourceOpen(false)} />}
        {open && (
          <div className="analysis-body">
            {translatingLang ? (
              <div className="analysis-loading">
                <ArtisanProgress steps={translateSteps} size={40} />
              </div>
            ) : (
              <>
                <div className="analysis-inline-utils">
                  {flagButtons}
                  <SummaryUtilityButtons link={activeLink} />
                  {!errorRow && button}
                </div>
                {translateError && <p className="error">{translateError}</p>}
                {analysis.sections.map((section) => {
                  const displayTitle = localizeSectionTitle(section.title, activeLang === "fr" ? "fr" : "en");
                  return (
                    <section key={section.prompt_id} className="analysis-section">
                      <div className="analysis-section-head">
                        <h3>{displayTitle}</h3>
                        <button
                          type="button"
                          className="insight-trigger-btn"
                          data-tip={lang === "fr" ? "Créer une carte image pour X, LinkedIn ou WhatsApp" : "Create a shareable card for X, LinkedIn, or WhatsApp"}
                          onClick={() => setCardSeed({ title: displayTitle, text: section.content })}
                        >
                          {lang === "fr" ? "Carte" : "Share card"}
                        </button>
                      </div>
                      <div className="markdown">
                        <Markdown>{section.content}</Markdown>
                      </div>
                    </section>
                  );
                })}
                {cardSeed && (
                  <InsightCardModal
                    link={activeLink}
                    initialSectionTitle={cardSeed.title}
                    initialText={cardSeed.text}
                    onClose={() => setCardSeed(null)}
                  />
                )}
              </>
            )}
            <div className="analysis-bottom-bar">
              <button
                type="button"
                className="chat-toggle-btn active"
                aria-expanded={true}
                onClick={() => {
                  setOpen(false);
                  scrollItemToTop();
                }}
              >
                <BriefIcon size={13} />
                <span>{closeLabel}</span>
              </button>
            </div>
          </div>
        )}
      </div>
      {chatOpen && <ChatPanel link={link} onClose={() => setChatOpen(false)} />}
    </>
  );
}
