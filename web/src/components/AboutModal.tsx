import { useEffect } from "react";
import { useI18n } from "../i18n";
import { VersionLine } from "./LegalPage";

interface AboutModalProps {
  open: boolean;
  onClose: () => void;
  logoSrc?: string;
  platformLabel?: string;
}

export function AboutModal({ open, onClose, logoSrc = "/logo-wordmark-violet.png", platformLabel }: AboutModalProps) {
  const { lang, t } = useI18n();
  const fr = lang === "fr";

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, onClose]);

  if (!open) return null;

  return (
    <div
      className="ui-modal-backdrop"
      role="dialog"
      aria-modal="true"
      aria-labelledby="about-modal-title"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div className="ui-modal about-modal">
        <button
          type="button"
          className="ui-modal-close"
          aria-label={t("close")}
          onClick={onClose}
        >
          <svg width={18} height={18} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
            <line x1={18} y1={6} x2={6} y2={18} />
            <line x1={6} y1={6} x2={18} y2={18} />
          </svg>
        </button>

        <div className="about-modal-body">
          <img
            src={logoSrc}
            alt="Brief4you"
            className="about-wordmark about-wordmark-light"
          />
          <img
            src={logoSrc.replace("violet", "white")}
            alt="Brief4you"
            className="about-wordmark about-wordmark-dark"
          />

          <h2 id="about-modal-title" className="sr-only">
            {fr ? "À propos de Brief4you" : "About Brief4you"}
          </h2>

          <p className="about-pitch">
            {fr
              ? "Transformez vos vidéos YouTube, articles, PDF et flux en résumés IA clairs et en podcasts prêts à écouter."
              : "Turn YouTube videos, articles, PDFs, and feeds into concise AI briefs and ready-to-listen podcasts."}
          </p>

          <div className="about-version-box">
            <VersionLine clientLabel={platformLabel} showReload={false} />
          </div>

          <button type="button" className="about-close-btn" onClick={onClose}>
            {t("close")}
          </button>
        </div>
      </div>
    </div>
  );
}
