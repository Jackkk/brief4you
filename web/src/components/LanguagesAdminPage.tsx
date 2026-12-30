import { useEffect, useState } from "react";
import { tokenStore } from "../api";
import { useI18n } from "../i18n";
import { languageMeta } from "../languages";

interface LanguageDemandItem {
  lang_code: string;
  base_lang: string;
  total: number;
  by_platform: {
    web: number;
    ios: number;
    android: number;
    extension: number;
  };
  supported: boolean;
  status: "complete" | "partial" | "missing";
  translated_keys: number;
  total_keys: number;
  coverage_pct: number;
}

interface LanguageDemandResponse {
  supported_languages: string[];
  total_ui_keys: number;
  items: LanguageDemandItem[];
}

export default function LanguagesAdminPage() {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [data, setData] = useState<LanguageDemandResponse | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    const token = tokenStore.get();
    const base = import.meta.env.VITE_API_BASE_URL ?? "";
    setLoading(true);
    fetch(`${base}/api/admin/languages`, {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    })
      .then(async (res) => {
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        return (await res.json()) as LanguageDemandResponse;
      })
      .then((json) => setData(json))
      .catch((err) => setError(err instanceof Error ? err.message : "Failed to load language demand."))
      .finally(() => setLoading(false));
  }, []);

  if (loading) {
    return <p className="muted">{fr ? "Chargement des langues…" : "Loading language demand…"}</p>;
  }
  if (error || !data) {
    return <p className="error">{error || (fr ? "Erreur de chargement." : "Could not load data.")}</p>;
  }

  return (
    <div className="card admin-table-card">
      <h3 className="admin-table-title">
        {fr ? "Demande de langues par plateforme" : "Language demand by platform"}
      </h3>
      <p className="muted" style={{ marginTop: 0 }}>
        {fr
          ? "Volume anonyme des langues demandées. Les traductions manquantes les plus demandées apparaissent en premier."
          : "Anonymous volume of requested languages. Missing translations with the highest demand appear first."}
      </p>
      <div className="admin-table-wrap">
        <table className="admin-table">
          <thead>
            <tr>
              <th>{fr ? "Langue" : "Language"}</th>
              <th>{fr ? "Statut UI" : "UI status"}</th>
              <th className="num">Web</th>
              <th className="num">iOS</th>
              <th className="num">Android</th>
              <th className="num">Extension</th>
              <th className="num">{fr ? "Total" : "Total"}</th>
            </tr>
          </thead>
          <tbody>
            {data.items.map((item) => {
              const meta = languageMeta(item.lang_code);
              const badgeClass =
                item.status === "complete"
                  ? "badge badge-ok"
                  : item.status === "partial"
                    ? "badge badge-warn"
                    : "badge badge-error";
              const badgeLabel =
                item.status === "complete"
                  ? fr ? "Complet (100%)" : "Complete (100%)"
                  : item.status === "partial"
                    ? `${fr ? "Partiel" : "Partial"} (${item.coverage_pct}%)`
                    : fr ? "Manquant" : "Missing";
              return (
                <tr key={item.lang_code}>
                  <td>
                    {meta.flag} {meta.label} <span className="muted">({item.lang_code})</span>
                  </td>
                  <td>
                    <span className={badgeClass}>{badgeLabel}</span>
                  </td>
                  <td className="num lp-tabular">{item.by_platform.web}</td>
                  <td className="num lp-tabular">{item.by_platform.ios}</td>
                  <td className="num lp-tabular">{item.by_platform.android}</td>
                  <td className="num lp-tabular">{item.by_platform.extension}</td>
                  <td className="num lp-tabular"><strong>{item.total}</strong></td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </div>
  );
}
