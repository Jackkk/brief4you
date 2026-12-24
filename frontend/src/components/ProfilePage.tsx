import type { Me } from "../types";
import { useI18n, type Language } from "../i18n";
import LanguageSwitch from "./LanguageSwitch";
import { VersionLine } from "./LegalPage";

interface Props {
  me: Me;
  onLanguage: (lang: Language) => void;
  onSignOut: () => void;
}

export default function ProfilePage({ me, onLanguage, onSignOut }: Props) {
  const { t } = useI18n();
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

      <button className="secondary" onClick={onSignOut}>
        {t("signOut")}
      </button>

      <div style={{ marginTop: 18, paddingTop: 12, borderTop: "1px solid var(--border)" }}>
        <VersionLine />
      </div>
    </div>
  );
}
