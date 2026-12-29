import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useI18n } from "../i18n";
import type { Link } from "../types";

export type CardLayout = "landscape" | "square" | "vertical";
export type CardTheme = "violet" | "light" | "midnight" | "lavender";

export interface ExtractedInsight {
  sectionTitle: string;
  text: string;
}

const LAYOUT_SPECS: Record<CardLayout, { width: number; height: number; labelEn: string; labelFr: string; hint: string }> = {
  landscape: { width: 1200, height: 675, labelEn: "16:9", labelFr: "16:9", hint: "X" },
  square: { width: 1080, height: 1080, labelEn: "1:1", labelFr: "1:1", hint: "LinkedIn" },
  vertical: { width: 1080, height: 1350, labelEn: "4:5", labelFr: "4:5", hint: "Mobile" },
};

const THEME_SPECS: Record<
  CardTheme,
  {
    labelEn: string;
    labelFr: string;
    bgTop: string;
    bgBottom: string;
    text: string;
    muted: string;
    eyebrowBg: string;
    eyebrowText: string;
    accentLine: string;
    badgeBg: string;
    badgeText: string;
    swatch: string;
  }
> = {
  violet: {
    labelEn: "Violet",
    labelFr: "Violet",
    bgTop: "#5722B8",
    bgBottom: "#341078",
    text: "#FFFFFF",
    muted: "rgba(255,255,255,0.78)",
    eyebrowBg: "rgba(255,255,255,0.16)",
    eyebrowText: "#F3EEFF",
    accentLine: "#C4B5FD",
    badgeBg: "rgba(255,255,255,0.18)",
    badgeText: "#FFFFFF",
    swatch: "linear-gradient(135deg, #5722B8, #341078)",
  },
  light: {
    labelEn: "Light",
    labelFr: "Clair",
    bgTop: "#FFFFFF",
    bgBottom: "#F6F4FF",
    text: "#111318",
    muted: "#5A6070",
    eyebrowBg: "#F3EEFF",
    eyebrowText: "#461999",
    accentLine: "#5722B8",
    badgeBg: "#F3EEFF",
    badgeText: "#3B1385",
    swatch: "#FFFFFF",
  },
  midnight: {
    labelEn: "Midnight",
    labelFr: "Minuit",
    bgTop: "#141320",
    bgBottom: "#0B0B11",
    text: "#F8F7FC",
    muted: "rgba(226,223,240,0.68)",
    eyebrowBg: "rgba(124,77,255,0.22)",
    eyebrowText: "#DDD6FE",
    accentLine: "#7C4DFF",
    badgeBg: "rgba(124,77,255,0.22)",
    badgeText: "#EDE9FE",
    swatch: "#141320",
  },
  lavender: {
    labelEn: "Lavender",
    labelFr: "Lavande",
    bgTop: "#F5F1FF",
    bgBottom: "#E9E0FF",
    text: "#24114E",
    muted: "#544180",
    eyebrowBg: "rgba(87,34,184,0.1)",
    eyebrowText: "#461999",
    accentLine: "#5722B8",
    badgeBg: "#5722B8",
    badgeText: "#FFFFFF",
    swatch: "#EDE9FE",
  },
};

function stripMarkdown(raw: string): string {
  return raw
    .replace(/\*\*(.*?)\*\*/g, "$1")
    .replace(/__(.*?)__/g, "$1")
    .replace(/\*(.*?)\*/g, "$1")
    .replace(/`(.*?)`/g, "$1")
    .replace(/\[([^\]]+)\]\([^)]+\)/g, "$1")
    .replace(/^[-*•]\s+/, "")
    .replace(/^\d+\.\s+/, "")
    .replace(/\s+/g, " ")
    .trim();
}

/**
 * Future-proof extractor: reads ALL analysis sections dynamically
 * regardless of prompt names or custom sections added later.
 */
export function extractInsights(link: Link): ExtractedInsight[] {
  const results: ExtractedInsight[] = [];
  for (const section of link.analysis?.sections ?? []) {
    const lines = section.content.split(/\r?\n/);
    const bullets: string[] = [];
    for (const line of lines) {
      const trimmed = line.trim();
      if (/^([-*•]|\d+\.)\s+/.test(trimmed)) {
        const clean = stripMarkdown(trimmed);
        if (clean.length >= 20) bullets.push(clean);
      }
    }
    if (bullets.length > 0) {
      for (const b of bullets) results.push({ sectionTitle: section.title, text: b });
    } else {
      const whole = stripMarkdown(section.content);
      if (whole.length >= 16) results.push({ sectionTitle: section.title, text: whole });
    }
  }
  return results;
}

function wrapText(ctx: CanvasRenderingContext2D, text: string, maxWidth: number): string[] {
  const words = text.split(/\s+/).filter(Boolean);
  const lines: string[] = [];
  let current = "";
  for (const word of words) {
    const candidate = current ? `${current} ${word}` : word;
    if (ctx.measureText(candidate).width > maxWidth && current) {
      lines.push(current);
      current = word;
    } else {
      current = candidate;
    }
  }
  if (current) lines.push(current);
  return lines;
}

function roundRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
) {
  ctx.beginPath();
  ctx.moveTo(x + r, y);
  ctx.arcTo(x + w, y, x + w, y + h, r);
  ctx.arcTo(x + w, y + h, x, y + h, r);
  ctx.arcTo(x, y + h, x, y, r);
  ctx.arcTo(x, y, x + w, y, r);
  ctx.closePath();
}

function renderCardToCanvas(
  canvas: HTMLCanvasElement,
  options: {
    text: string;
    eyebrow: string;
    sourceTitle: string;
    layout: CardLayout;
    theme: CardTheme;
    fr: boolean;
  },
) {
  const spec = LAYOUT_SPECS[options.layout];
  const palette = THEME_SPECS[options.theme];
  canvas.width = spec.width;
  canvas.height = spec.height;
  const ctx = canvas.getContext("2d");
  if (!ctx) return;

  // Gradient background
  const grad = ctx.createLinearGradient(0, 0, spec.width, spec.height);
  grad.addColorStop(0, palette.bgTop);
  grad.addColorStop(1, palette.bgBottom);
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, spec.width, spec.height);

  // Subtle decorative ambient glow circle
  const glow = ctx.createRadialGradient(
    spec.width * 0.88,
    spec.height * 0.14,
    20,
    spec.width * 0.88,
    spec.height * 0.14,
    spec.width * 0.45,
  );
  glow.addColorStop(0, options.theme === "light" ? "rgba(87,34,184,0.08)" : "rgba(196,181,253,0.18)");
  glow.addColorStop(1, "rgba(0,0,0,0)");
  ctx.fillStyle = glow;
  ctx.fillRect(0, 0, spec.width, spec.height);

  const pad = options.layout === "landscape" ? 72 : 82;
  const contentWidth = spec.width - pad * 2;

  // Eyebrow pill (section title)
  const eyebrowText = (options.eyebrow || (options.fr ? "IDÉE CLÉ" : "KEY INSIGHT")).toUpperCase();
  ctx.font = "700 22px system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif";
  const eyeW = ctx.measureText(eyebrowText).width + 40;
  const eyeH = 44;
  ctx.fillStyle = palette.eyebrowBg;
  roundRect(ctx, pad, pad, eyeW, eyeH, 22);
  ctx.fill();
  ctx.fillStyle = palette.eyebrowText;
  ctx.textBaseline = "middle";
  ctx.fillText(eyebrowText, pad + 20, pad + eyeH / 2 + 1);

  // Accent bar
  const barY = pad + eyeH + 34;
  ctx.fillStyle = palette.accentLine;
  roundRect(ctx, pad, barY, 56, 6, 3);
  ctx.fill();

  // Dynamic font size so short and long quotes always look editorial & balanced
  const bodyTop = barY + 42;
  const footerHeight = 90;
  const maxBodyHeight = spec.height - bodyTop - pad - footerHeight;
  const cleanText = options.text.trim() || (options.fr ? "Votre idée clé ici…" : "Your key insight here…");

  let fontSize = options.layout === "landscape" ? 48 : 54;
  let lines: string[] = [];
  while (fontSize >= 26) {
    ctx.font = `700 ${fontSize}px system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif`;
    lines = wrapText(ctx, cleanText, contentWidth);
    const lineHeight = fontSize * 1.32;
    if (lines.length * lineHeight <= maxBodyHeight) break;
    fontSize -= 2;
  }

  const lineHeight = fontSize * 1.32;
  const blockH = lines.length * lineHeight;
  const startY = bodyTop + Math.max(0, (maxBodyHeight - blockH) / 2);

  ctx.fillStyle = palette.text;
  ctx.textBaseline = "top";
  ctx.font = `700 ${fontSize}px system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif`;
  lines.forEach((line, i) => {
    ctx.fillText(line, pad, startY + i * lineHeight);
  });

  // Footer divider
  const footY = spec.height - pad - 54;
  ctx.strokeStyle = options.theme === "light" ? "rgba(17,19,24,0.1)" : "rgba(255,255,255,0.18)";
  ctx.lineWidth = 2;
  ctx.beginPath();
  ctx.moveTo(pad, footY - 18);
  ctx.lineTo(spec.width - pad, footY - 18);
  ctx.stroke();

  // Brand badge (right side)
  const brandLabel = "Briefed with Brief4you";
  ctx.font = "700 22px system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif";
  const brandW = ctx.measureText(brandLabel).width + 36;
  const brandH = 44;
  const brandX = spec.width - pad - brandW;
  ctx.fillStyle = palette.badgeBg;
  roundRect(ctx, brandX, footY, brandW, brandH, 22);
  ctx.fill();
  ctx.fillStyle = palette.badgeText;
  ctx.textBaseline = "middle";
  ctx.fillText(brandLabel, brandX + 18, footY + brandH / 2 + 1);

  // Subtle source attribution (left side, truncated nicely so it never hits the badge)
  const prefix = options.fr ? "Inspiré de : " : "Inspired by: ";
  const maxSourceW = brandX - pad - 28;
  ctx.font = "500 22px system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif";
  ctx.fillStyle = palette.muted;
  let sourceLine = `${prefix}${options.sourceTitle}`;
  if (ctx.measureText(sourceLine).width > maxSourceW) {
    while (sourceLine.length > 10 && ctx.measureText(`${sourceLine}…`).width > maxSourceW) {
      sourceLine = sourceLine.slice(0, -1);
    }
    sourceLine = `${sourceLine.trim()}…`;
  }
  ctx.fillText(sourceLine, pad, footY + brandH / 2 + 1);
}

interface Props {
  link: Link;
  initialSectionTitle?: string;
  initialText?: string;
  onClose: () => void;
}

export default function InsightCardModal({ link, initialSectionTitle, initialText, onClose }: Props) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const canvasRef = useRef<HTMLCanvasElement>(null);

  const insights = useMemo(() => extractInsights(link), [link]);
  const startIndex = useMemo(() => {
    if (!initialText) return 0;
    const norm = stripMarkdown(initialText);
    const idx = insights.findIndex((i) => i.text === norm || i.text.includes(norm.slice(0, 32)));
    return idx >= 0 ? idx : 0;
  }, [insights, initialText]);

  const [index, setIndex] = useState(startIndex);
  const [text, setText] = useState(initialText ? stripMarkdown(initialText) : insights[startIndex]?.text ?? "");
  const [eyebrow, setEyebrow] = useState(initialSectionTitle ?? insights[startIndex]?.sectionTitle ?? (fr ? "Idée clé" : "Key insight"));
  // Default: Brand Violet + Landscape 16:9 (best for X).
  const [layout, setLayout] = useState<CardLayout>("landscape");
  const [theme, setTheme] = useState<CardTheme>("violet");
  const [statusMsg, setStatusMsg] = useState<string | null>(null);

  const sourceTitle = link.title || link.document?.filename || link.url || "Brief4you";

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    renderCardToCanvas(canvas, { text, eyebrow, sourceTitle, layout, theme, fr });
  }, [text, eyebrow, sourceTitle, layout, theme, fr]);

  const flash = useCallback((msg: string) => {
    setStatusMsg(msg);
    window.setTimeout(() => setStatusMsg(null), 2600);
  }, []);

  const cycle = (delta: number) => {
    if (insights.length === 0) return;
    const next = (index + delta + insights.length) % insights.length;
    setIndex(next);
    setText(insights[next].text);
    setEyebrow(insights[next].sectionTitle);
  };

  const getPngBlob = () =>
    new Promise<Blob | null>((resolve) => {
      const canvas = canvasRef.current;
      if (!canvas) return resolve(null);
      canvas.toBlob((blob) => resolve(blob), "image/png");
    });

  const copyImage = async (): Promise<boolean> => {
    try {
      const blob = await getPngBlob();
      if (!blob || !("ClipboardItem" in window)) return false;
      await navigator.clipboard.write([new ClipboardItem({ "image/png": blob })]);
      flash(fr ? "Image copiée ✓ (Ctrl/⌘+V pour coller)" : "Image copied ✓ (paste with Ctrl/⌘+V)");
      return true;
    } catch {
      return false;
    }
  };

  const downloadPng = async () => {
    const blob = await getPngBlob();
    if (!blob) return;
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `brief4you-insight-${layout}.png`;
    document.body.appendChild(a);
    a.click();
    a.remove();
    URL.revokeObjectURL(url);
    flash(fr ? "PNG téléchargé ✓" : "PNG downloaded ✓");
  };

  const shortCaption = () => {
    const trimmed = text.trim();
    const preview = trimmed.length > 180 ? `${trimmed.slice(0, 177).trim()}…` : trimmed;
    const from = fr ? `Inspiré de « ${sourceTitle} »` : `Inspired by “${sourceTitle}”`;
    return `${preview}\n\n— ${from} · Brief4you`;
  };

  const shareTo = async (target: "x" | "linkedin" | "whatsapp") => {
    const copied = await copyImage();
    if (!copied) {
      await downloadPng();
    }
    const caption = encodeURIComponent(shortCaption());
    const url =
      target === "x"
        ? `https://twitter.com/intent/tweet?text=${caption}`
        : target === "whatsapp"
          ? `https://wa.me/?text=${caption}`
          : "https://www.linkedin.com/feed/?shareActive=true";
    window.open(url, "_blank", "noopener,noreferrer");
  };

  return (
    <div
      className="ui-modal-backdrop"
      role="presentation"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div className="ui-modal insight-studio-modal" role="dialog" aria-modal="true" aria-labelledby="insight-studio-title">
        <button type="button" className="ui-modal-close" aria-label={fr ? "Fermer" : "Close"} onClick={onClose}>
          ✕
        </button>

        <h2 id="insight-studio-title" className="ui-modal-title">
          {fr ? "Carte à partager" : "Insight card"}
        </h2>

        <div className="insight-canvas-wrap">
          <canvas ref={canvasRef} className="insight-canvas" />
        </div>

        <div className="insight-controls">
          <div className="insight-row-head">
            <label htmlFor="insight-text-input" className="insight-label">
              {fr ? "Texte de la carte" : "Card text"}
            </label>
            {insights.length > 1 && (
              <div className="insight-pager">
                <button type="button" className="secondary small" onClick={() => cycle(-1)} aria-label="Previous insight">
                  ←
                </button>
                <span>
                  {index + 1} / {insights.length}
                </span>
                <button type="button" className="secondary small" onClick={() => cycle(1)} aria-label="Next insight">
                  →
                </button>
              </div>
            )}
          </div>
          <textarea
            id="insight-text-input"
            className="insight-textarea"
            rows={3}
            value={text}
            onChange={(e) => setText(e.target.value)}
            maxLength={420}
          />

          <div className="insight-options-bar">
            <div className="insight-group">
              <span className="insight-label">{fr ? "Format" : "Layout"}</span>
              <div className="insight-pills">
                {(Object.keys(LAYOUT_SPECS) as CardLayout[]).map((key) => {
                  const s = LAYOUT_SPECS[key];
                  return (
                    <button
                      key={key}
                      type="button"
                      className={layout === key ? "chip on" : "chip"}
                      onClick={() => setLayout(key)}
                    >
                      {fr ? s.labelFr : s.labelEn} · {s.hint}
                    </button>
                  );
                })}
              </div>
            </div>

            <div className="insight-group">
              <span className="insight-label">{fr ? "Couleur" : "Theme"}</span>
              <div className="insight-swatches">
                {(Object.keys(THEME_SPECS) as CardTheme[]).map((key) => {
                  const t = THEME_SPECS[key];
                  return (
                    <button
                      key={key}
                      type="button"
                      className={theme === key ? "insight-swatch active" : "insight-swatch"}
                      style={{ background: t.swatch }}
                      title={fr ? t.labelFr : t.labelEn}
                      aria-label={fr ? t.labelFr : t.labelEn}
                      onClick={() => setTheme(key)}
                    />
                  );
                })}
              </div>
            </div>
          </div>

          <div className="insight-actions-primary">
            <button type="button" className="small" onClick={() => void shareTo("x")}>
              {fr ? "Publier sur X" : "Post on X"}
            </button>
            <button type="button" className="secondary small" onClick={() => void shareTo("linkedin")}>
              LinkedIn
            </button>
            <button type="button" className="secondary small" onClick={() => void shareTo("whatsapp")}>
              WhatsApp
            </button>
            <button type="button" className="secondary small" onClick={() => void copyImage()}>
              {fr ? "Copier image" : "Copy image"}
            </button>
            <button type="button" className="secondary small" onClick={() => void downloadPng()}>
              {fr ? "PNG" : "PNG"}
            </button>
          </div>

          <p className="insight-hint">
            {statusMsg ||
              (fr
                ? "Astuce : cliquer sur X / LinkedIn / WhatsApp copie l’image dans votre presse-papiers et ouvre le post (il suffit de coller avec Ctrl/⌘+V)."
                : "Tip: clicking X / LinkedIn / WhatsApp copies the image to your clipboard and opens the post — just paste with Ctrl/⌘+V.")}
          </p>
        </div>
      </div>
    </div>
  );
}
