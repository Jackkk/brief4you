import { useState } from "react";
import type { Me } from "../types";
import { useI18n, type Language } from "../i18n";
import LanguageSwitch from "./LanguageSwitch";
import { VersionLine } from "./LegalPage";

interface Props {
  me: Me;
  onLanguage: (lang: Language) => void;
  onSignOut: () => void;
  onDeleteAccount?: () => Promise<void> | void;
}

export default function ProfilePage({ me, onLanguage, onSignOut, onDeleteAccount }: Props) {
  const { t, lang } = useI18n();
  const fr = lang === "fr";
  const [confirmOpen, setConfirmOpen] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const planLabel = me.is_owner ? "Owner" : me.is_admin ? t("admin") : "Free";
  return (
    <div className="card profile">
      <div className="profile-user">
        {me.image && <img src={me.image} alt="" className="avatar" referrerPolicy="no-referrer" />}
        <div>
          <div className="prompt-title">
            {me.name ?? me.email}{" "}
            <span className={`role-flag role-${me.is_owner ? "owner" : me.is_admin ? "admin" : "free"}`}>
              {planLabel}
            </span>
          </div>
          <div className="muted">{me.email}</div>
        </div>
      </div>

      <h3>{t("profileLanguage")}</h3>
      <p className="muted small-text">{t("profileLanguageHelp")}</p>
      <LanguageSwitch onChange={onLanguage} />

      <p>
        {me.daily_limit === null
          ? t("profileUsageUnlimited", { count: me.analyses_today })
          : t("profileUsage", { count: me.analyses_today, limit: me.daily_limit })}
      </p>
      <p className="muted small-text">{t("profileUsageHelp")}</p>

      <div className="row" style={{ gap: 10, flexWrap: "wrap", marginTop: 12 }}>
        <button className="secondary" onClick={onSignOut}>
          {t("signOut")}
        </button>
        {onDeleteAccount && (
          <button
            type="button"
            className="danger"
            data-tip={fr ? "Supprimer définitivement votre compte et vos données privées" : "Permanently delete your account and private data"}
            onClick={() => setConfirmOpen(true)}
          >
            {fr ? "Supprimer le compte" : "Delete account"}
          </button>
        )}
      </div>

      <div style={{ marginTop: 18, paddingTop: 12, borderTop: "1px solid var(--border)" }}>
        <VersionLine />
      </div>

      {confirmOpen && onDeleteAccount && (
        <div
          className="ui-modal-backdrop"
          onClick={(e) => {
            if (e.target === e.currentTarget && !deleting) setConfirmOpen(false);
          }}
        >
          <div className="ui-modal" role="alertdialog" aria-modal="true" aria-labelledby="delete-acct-title">
            <h2 id="delete-acct-title" className="ui-modal-title">
              {fr ? "Supprimer définitivement votre compte ?" : "Permanently delete your account?"}
            </h2>
            <p className="ui-modal-sub">
              {fr
                ? "Vos liens, PDF, projets, flux et podcasts privés seront supprimés immédiatement. Cette action est irréversible."
                : "Your saved links, PDFs, projects, feeds, and private podcasts will be permanently deleted. This cannot be undone."}
            </p>
            <div className="ui-modal-actions">
              <button type="button" className="secondary" disabled={deleting} onClick={() => setConfirmOpen(false)}>
                {t("cancel")}
              </button>
              <button
                type="button"
                className="danger"
                disabled={deleting}
                onClick={async () => {
                  setDeleting(true);
                  try {
                    await onDeleteAccount();
                  } finally {
                    setDeleting(false);
                    setConfirmOpen(false);
                  }
                }}
              >
                {deleting ? (fr ? "Suppression…" : "Deleting…") : fr ? "Supprimer définitivement" : "Delete permanently"}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
