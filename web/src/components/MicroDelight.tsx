import { useEffect, useState, type CSSProperties } from "react";
import { useI18n } from "../i18n";

export type ArtisanWork = "digging" | "distilling" | "carving" | "writing" | "recording" | "assembling";

export type SparkTier = "subtle" | "celebration";

export interface ProgressStep {
  work: ArtisanWork;
  label: string;
  /** How many milliseconds to stay on this step before advancing (ignored for last step). */
  durationMs: number;
}

/**
 * Small violet animated character performing work aligned with the current stage.
 * Uses CSS variables from styles.css so it automatically adapts to light/dark mode
 * and respects `prefers-reduced-motion`.
 */
export function VioletArtisan({ work, size = 44, className = "" }: { work: ArtisanWork; size?: number; className?: string }) {
  return (
    <span
      className={`violet-artisan artisan-${work} ${className}`.trim()}
      style={{ width: size, height: size }}
      aria-hidden="true"
    >
      <svg viewBox="0 0 64 64" width={size} height={size} fill="none">
        {/* Soft lavender halo */}
        <circle cx="32" cy="36" r="22" className="artisan-halo" />
        {/* Ground shadow */}
        <ellipse cx="32" cy="54" rx="16" ry="3.5" className="artisan-shadow" />

        {/* === CHARACTER BODY (shared silhouette) === */}
        <g className="artisan-body">
          {/* Torso */}
          <rect x="20" y="34" width="16" height="16" rx="7" className="artisan-primary" />
          {/* Little feet */}
          <ellipse cx="24" cy="51.5" rx="3.5" ry="2.2" className="artisan-ink" />
          <ellipse cx="32" cy="51.5" rx="3.5" ry="2.2" className="artisan-ink" />
          {/* Head */}
          <circle cx="28" cy="24" r="9.5" className="artisan-primary" />
          {/* Subtle visor / brow sheen */}
          <path d="M22 20c2.2-2.6 8.2-3 11.2-0.6" className="artisan-highlight-stroke" strokeWidth="2.2" strokeLinecap="round" />
          {/* Eyes */}
          <circle cx="26.5" cy="24.5" r="1.4" fill="#FFFFFF" />
          <circle cx="31.5" cy="24.5" r="1.4" fill="#FFFFFF" />
          {/* Smile */}
          <path d="M26.5 28.2c1.4 1.3 3.6 1.3 5 0" stroke="#FFFFFF" strokeWidth="1.4" strokeLinecap="round" />
        </g>

        {/* === STAGE-SPECIFIC PROPS & MOTION === */}
        {work === "digging" && (
          <g className="artisan-prop-dig">
            {/* Mound of ground */}
            <path d="M38 52c1.5-5.5 11.5-6.5 16 0Z" className="artisan-lavender" />
            <path d="M40 52c1.2-3.5 9-4 12.5 0" className="artisan-bright-stroke" strokeWidth="1.6" strokeLinecap="round" />
            {/* Swinging pickaxe */}
            <g className="artisan-tool-swing">
              <line x1="33" y1="38" x2="48" y2="29" className="artisan-ink-stroke" strokeWidth="2.6" strokeLinecap="round" />
              <path d="M44 24c4.5 1.8 7.5 5 8.5 9.2" className="artisan-bright-stroke" strokeWidth="3.2" strokeLinecap="round" />
            </g>
            {/* Flying soil specks */}
            <circle cx="44" cy="42" r="1.9" className="artisan-speck artisan-speck-1" />
            <circle cx="49" cy="40" r="1.5" className="artisan-speck artisan-speck-2" />
            <circle cx="46" cy="45" r="1.2" className="artisan-speck artisan-speck-3" />
          </g>
        )}

        {work === "distilling" && (
          <g className="artisan-prop-distill">
            {/* Erlenmeyer flask */}
            <path d="M44 33v7l-6.2 10.6a2.2 2.2 0 0 0 1.9 3.4h12.6a2.2 2.2 0 0 0 1.9-3.4L48 40v-7" className="artisan-glass" />
            <path d="M41.2 46l-2.6 4.6a1.4 1.4 0 0 0 1.2 2.1h12.4a1.4 1.4 0 0 0 1.2-2.1L50.8 46Z" className="artisan-bright" />
            <line x1="42.5" y1="33" x2="49.5" y2="33" className="artisan-ink-stroke" strokeWidth="2.2" strokeLinecap="round" />
            {/* Reaching arm */}
            <path d="M34 39l7 1.5" className="artisan-primary-stroke" strokeWidth="3.4" strokeLinecap="round" />
            {/* Rising bubbles / vapor */}
            <circle cx="45.5" cy="29" r="2.2" className="artisan-bubble artisan-bubble-1" />
            <circle cx="49.5" cy="25" r="1.7" className="artisan-bubble artisan-bubble-2" />
            <circle cx="46.5" cy="20" r="1.3" className="artisan-bubble artisan-bubble-3" />
          </g>
        )}

        {work === "carving" && (
          <g className="artisan-prop-carve">
            {/* Stone tablet */}
            <rect x="40" y="29" width="15" height="23" rx="3" className="artisan-lavender" />
            <line x1="43.5" y1="35" x2="51.5" y2="35" className="artisan-ink-stroke" strokeWidth="1.6" strokeLinecap="round" opacity="0.5" />
            <line x1="43.5" y1="40" x2="49.5" y2="40" className="artisan-ink-stroke" strokeWidth="1.6" strokeLinecap="round" opacity="0.5" />
            <line x1="43.5" y1="45" x2="51" y2="45" className="artisan-ink-stroke" strokeWidth="1.6" strokeLinecap="round" opacity="0.5" />
            {/* Mallet tapping */}
            <g className="artisan-tool-tap">
              <line x1="33" y1="39" x2="40" y2="33" className="artisan-ink-stroke" strokeWidth="2.4" strokeLinecap="round" />
              <rect x="37.5" y="26.5" width="7" height="4.5" rx="1.4" transform="rotate(-28 41 28.5)" className="artisan-bright" />
            </g>
            {/* Stone chips */}
            <rect x="46" y="24" width="2.4" height="2.4" rx="0.5" className="artisan-chip artisan-chip-1" />
            <circle cx="52" cy="27" r="1.4" className="artisan-chip artisan-chip-2" />
          </g>
        )}

        {work === "writing" && (
          <g className="artisan-prop-write">
            {/* Scroll / page */}
            <rect x="39" y="34" width="16" height="17" rx="2.5" className="artisan-lavender" />
            <line x1="42" y1="39" x2="51.5" y2="39" className="artisan-bright-stroke" strokeWidth="1.5" strokeLinecap="round" />
            <line x1="42" y1="43.5" x2="49" y2="43.5" className="artisan-bright-stroke" strokeWidth="1.5" strokeLinecap="round" />
            {/* Animated quill */}
            <g className="artisan-tool-write">
              <path d="M41 36l8-10c2-2.5 5-2 5 0s-3.5 5-8 8l-5 2Z" className="artisan-bright" />
            </g>
            <circle cx="49" cy="21" r="1.3" className="artisan-bubble artisan-bubble-1" />
          </g>
        )}

        {work === "recording" && (
          <g className="artisan-prop-record">
            {/* Podcast microphone */}
            <rect x="43" y="29" width="7" height="12" rx="3.5" className="artisan-bright" />
            <path d="M40.5 36.5a6 6 0 0 0 12 0" className="artisan-ink-stroke" strokeWidth="1.8" strokeLinecap="round" />
            <line x1="46.5" y1="42.5" x2="46.5" y2="51.5" className="artisan-ink-stroke" strokeWidth="2.2" strokeLinecap="round" />
            <line x1="42" y1="51.5" x2="51" y2="51.5" className="artisan-ink-stroke" strokeWidth="2.2" strokeLinecap="round" />
            {/* Soundwave arcs */}
            <path d="M53.5 31c1.8 2 1.8 6.5 0 8.5" className="artisan-wave artisan-wave-1" strokeWidth="1.8" strokeLinecap="round" />
            <path d="M56.8 28.5c2.8 3.2 2.8 10 0 13.2" className="artisan-wave artisan-wave-2" strokeWidth="1.6" strokeLinecap="round" />
          </g>
        )}

        {work === "assembling" && (
          <g className="artisan-prop-assemble">
            {/* Floating equalizer / track bars */}
            <rect x="40" y="34" width="3.2" height="16" rx="1.6" className="artisan-bar artisan-bar-1" />
            <rect x="45.4" y="28" width="3.2" height="22" rx="1.6" className="artisan-bar artisan-bar-2" />
            <rect x="50.8" y="32" width="3.2" height="18" rx="1.6" className="artisan-bar artisan-bar-3" />
            <circle cx="47" cy="23" r="1.5" className="artisan-bubble artisan-bubble-2" />
          </g>
        )}
      </svg>
    </span>
  );
}

/**
 * Timed step-by-step progress indicator featuring the animated violet character.
 */
export function ArtisanProgress({
  steps,
  size = 42,
  compact = false,
}: {
  steps: ProgressStep[];
  size?: number;
  compact?: boolean;
}) {
  const [index, setIndex] = useState(0);

  useEffect(() => {
    setIndex(0);
  }, [steps.length]);

  useEffect(() => {
    if (index >= steps.length - 1) return;
    const wait = steps[index].durationMs;
    const id = window.setTimeout(() => setIndex((i) => Math.min(i + 1, steps.length - 1)), wait);
    return () => window.clearTimeout(id);
  }, [index, steps]);

  const current = steps[Math.min(index, steps.length - 1)];

  return (
    <div className={compact ? "artisan-progress compact" : "artisan-progress"} role="status" aria-live="polite">
      <VioletArtisan work={current.work} size={size} />
      <div className="artisan-progress-copy">
        <span className="artisan-step-label" key={current.label}>
          {current.label}
        </span>
        {steps.length > 1 && (
          <div className="artisan-step-dots" aria-hidden="true">
            {steps.map((s, i) => (
              <span
                key={`${s.work}-${i}`}
                className={i < index ? "dot done" : i === index ? "dot active" : "dot"}
              />
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

/** Helper producing localized steps for link/PDF analysis. */
export function useAnalysisSteps(kind: "video" | "pdf" | "web"): ProgressStep[] {
  const { lang } = useI18n();
  const fr = lang === "fr";
  if (kind === "pdf") {
    return fr
      ? [
          { work: "digging", label: "Extraction des pages du PDF…", durationMs: 4500 },
          { work: "distilling", label: "Distillation des idées clés…", durationMs: 9000 },
          { work: "carving", label: "Mise en forme du résumé…", durationMs: 60000 },
        ]
      : [
          { work: "digging", label: "Excavating PDF pages…", durationMs: 4500 },
          { work: "distilling", label: "Distilling key insights…", durationMs: 9000 },
          { work: "carving", label: "Carving the structured brief…", durationMs: 60000 },
        ];
  }
  if (kind === "web") {
    return fr
      ? [
          { work: "digging", label: "Lecture de l’article…", durationMs: 3000 },
          { work: "distilling", label: "Distillation des idées clés…", durationMs: 5500 },
          { work: "carving", label: "Mise en forme du résumé…", durationMs: 30000 },
        ]
      : [
          { work: "digging", label: "Reading the article…", durationMs: 3000 },
          { work: "distilling", label: "Distilling key insights…", durationMs: 5500 },
          { work: "carving", label: "Carving the structured brief…", durationMs: 30000 },
        ];
  }
  return fr
    ? [
        { work: "digging", label: "Extraction de la transcription…", durationMs: 3000 },
        { work: "distilling", label: "Distillation des idées clés…", durationMs: 5500 },
        { work: "carving", label: "Découpage du résumé et des chapitres…", durationMs: 30000 },
      ]
    : [
        { work: "digging", label: "Digging into the transcript…", durationMs: 3000 },
        { work: "distilling", label: "Distilling key insights…", durationMs: 5500 },
        { work: "carving", label: "Carving summary & chapters…", durationMs: 30000 },
      ];
}

/** Helper producing localized steps for project summary synthesis. */
export function useProjectSummarySteps(): ProgressStep[] {
  const { lang } = useI18n();
  return lang === "fr"
    ? [
        { work: "digging", label: "Collecte des résumés du projet…", durationMs: 3500 },
        { work: "distilling", label: "Distillation des thèmes communs…", durationMs: 6500 },
        { work: "carving", label: "Sculpture de la synthèse…", durationMs: 30000 },
      ]
    : [
        { work: "digging", label: "Gathering project briefs…", durationMs: 3500 },
        { work: "distilling", label: "Distilling common themes…", durationMs: 6500 },
        { work: "carving", label: "Carving the combined summary…", durationMs: 30000 },
      ];
}

/** Helper producing localized steps for initial sign-in / library loading. */
export function useLibraryLoadingSteps(): ProgressStep[] {
  const { lang } = useI18n();
  return lang === "fr"
    ? [
        { work: "digging", label: "Ouverture de votre bibliothèque…", durationMs: 2200 },
        { work: "distilling", label: "Réveil du serveur et récupération de vos fiches…", durationMs: 4500 },
        { work: "writing", label: "Mise en page de vos résumés…", durationMs: 30000 },
      ]
    : [
        { work: "digging", label: "Opening your library…", durationMs: 2200 },
        { work: "distilling", label: "Waking the server and fetching your briefs…", durationMs: 4500 },
        { work: "writing", label: "Arranging your summaries…", durationMs: 30000 },
      ];
}

const SUBTLE_PARTICLES = 10;
const CELEBRATION_PARTICLES = 22;

const CELEBRATION_CLASSES = ["spark-violet", "spark-bright", "spark-lavender", "spark-gold", "spark-emerald", "spark-coral"];

/**
 * Pure CSS burst of colored sparks for tiered micro-delight.
 * Always pointer-events: none and disabled under `prefers-reduced-motion`.
 */
export function SparkBurst({
  active,
  tier = "celebration",
  onDone,
}: {
  active: boolean;
  tier?: SparkTier;
  onDone?: () => void;
}) {
  useEffect(() => {
    if (!active || !onDone) return;
    const id = window.setTimeout(onDone, tier === "subtle" ? 750 : 1200);
    return () => window.clearTimeout(id);
  }, [active, tier, onDone]);

  if (!active) return null;

  const count = tier === "subtle" ? SUBTLE_PARTICLES : CELEBRATION_PARTICLES;
  const radius = tier === "subtle" ? 38 : 74;

  return (
    <span className={`spark-burst spark-tier-${tier}`} aria-hidden="true">
      {Array.from({ length: count }).map((_, i) => {
        const angle = (360 / count) * i + (i % 2 === 0 ? 4 : -6);
        const rad = (angle * Math.PI) / 180;
        const dist = radius * (i % 3 === 0 ? 1 : i % 3 === 1 ? 0.78 : 0.62);
        const dx = Math.round(Math.cos(rad) * dist);
        const dy = Math.round(Math.sin(rad) * dist);
        const colorClass =
          tier === "subtle"
            ? i % 2 === 0
              ? "spark-violet"
              : "spark-bright"
            : CELEBRATION_CLASSES[i % CELEBRATION_CLASSES.length];
        const shapeClass = i % 3 === 0 ? "spark-star" : i % 3 === 1 ? "spark-pill" : "spark-dot";
        const style = {
          "--dx": `${dx}px`,
          "--dy": `${dy}px`,
          "--rot": `${angle}deg`,
          "--delay": `${(i % 4) * 28}ms`,
        } as CSSProperties;
        return (
        <i key={i} className={`spark-particle ${colorClass} ${shapeClass}`} style={style} />
      );
      })}
    </span>
  );
}

/** Detect friendly non-suitable web page errors (login walls, blocked reading, empty/short pages). */
export function isUnreadablePageError(message?: string | null): "login" | "empty" | null {
  if (!message) return null;
  const lower = message.toLowerCase();
  if (
    lower.includes("requires login") ||
    lower.includes("blocks automated reading") ||
    lower.includes("url_requires_login") ||
    lower.includes("demande une connexion") ||
    lower.includes("bloque la lecture")
  ) {
    return "login";
  }
  if (
    lower.includes("not enough readable text") ||
    lower.includes("does not look like a readable") ||
    lower.includes("no_content") ||
    lower.includes("no readable text") ||
    lower.includes("pas assez de texte")
  ) {
    return "empty";
  }
  return null;
}

export function friendlyUnreadableMessage(kind: "login" | "empty", lang: "en" | "fr"): string {
  if (kind === "login") {
    return lang === "fr"
      ? "Oups… cette page demande une connexion ou bloque la lecture automatique, nous n’avons donc pas pu lire son texte."
      : "Oops… this page requires login or blocks automated reading, so we couldn’t read its text.";
  }
  return lang === "fr"
    ? "Oups… cette page ne semble pas contenir de texte pertinent à analyser."
    : "Oops… this page doesn’t seem to contain text relevant for analysis.";
}

/** Small sympathetic violet artisan shown when a web page can't be read or has no relevant text. */
export function SadArtisan({ size = 40 }: { size?: number }) {
  return (
    <span
      className="violet-artisan sad-artisan"
      style={{ width: size, height: size, flexShrink: 0 }}
      aria-hidden="true"
    >
      <svg viewBox="0 0 64 64" width={size} height={size} fill="none">
        <circle cx="32" cy="34" r="24" className="artisan-halo" />
        <ellipse cx="32" cy="54" rx="14" ry="3" className="artisan-shadow" />
        <g className="sad-artisan-body">
          <rect x="21" y="35" width="16" height="15" rx="7" className="artisan-primary" />
          <ellipse cx="25" cy="51.5" rx="3.4" ry="2.1" className="artisan-ink" />
          <ellipse cx="33" cy="51.5" rx="3.4" ry="2.1" className="artisan-ink" />
          <g className="sad-artisan-head">
            <circle cx="29" cy="25" r="9.5" className="artisan-primary" />
            <path d="M23 21c2.2-2 7.5-2.4 10.5-0.4" className="artisan-highlight-stroke" strokeWidth="2" strokeLinecap="round" />
            {/* Worried brows */}
            <path d="M24.2 22.8l3.2-1.1" stroke="#FFFFFF" strokeWidth="1.2" strokeLinecap="round" opacity="0.85" />
            <path d="M33.8 22.8l-3.2-1.1" stroke="#FFFFFF" strokeWidth="1.2" strokeLinecap="round" opacity="0.85" />
            {/* Eyes */}
            <circle cx="26.8" cy="25.8" r="1.4" fill="#FFFFFF" />
            <circle cx="31.8" cy="25.8" r="1.4" fill="#FFFFFF" />
            {/* Little tear drop */}
            <path d="M34.2 27.6c0.8 1.2 1.2 2 1.2 2.6a1.2 1.2 0 1 1-2.4 0c0-0.6 0.4-1.4 1.2-2.6Z" fill="#93C5FD" />
            {/* Sad mouth */}
            <path d="M26.6 30.2c1.4-1.4 3.8-1.4 5.2 0" stroke="#FFFFFF" strokeWidth="1.5" strokeLinecap="round" />
          </g>
        </g>
        {/* Small blank page icon next to the artisan */}
        <g opacity="0.72">
          <rect x="42" y="34" width="12" height="15" rx="2" className="artisan-lavender" />
          <line x1="45" y1="39" x2="51" y2="39" className="artisan-ink-stroke" strokeWidth="1.3" strokeLinecap="round" opacity="0.4" />
          <line x1="45" y1="43" x2="49.5" y2="43" className="artisan-ink-stroke" strokeWidth="1.3" strokeLinecap="round" opacity="0.4" />
        </g>
      </svg>
    </span>
  );
}
