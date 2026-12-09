import type { Me } from "../types";
import { useI18n, type Language } from "../i18n";
import LanguageSwitch from "./LanguageSwitch";

interface Props {
  me: Me;
  onLanguage: (lang: Language) => void;
  onSignOut: () => void;
}

export default function ProfilePage({ me, onLanguage, onSignOut }: Props) {
  const { t } = useI18n();
  return (
    <div className="card profile">
      <div className="profile-user">
        {me.image && <img src={me.image} alt="" className="avatar" referrerPolicy="no-referrer" />}
        <div>
          <div className="prompt-title">
            {me.name ?? me.email} {me.is_admin && <span className="badge">{t("admin")}</span>}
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
    </div>
  );
}
