import { useCallback, useEffect, useState, type FormEvent } from "react";
import { adminApi } from "../api";
import { useI18n } from "../i18n";
import type { AdminDashboard, AdminUser, ChatModelsConfig, DashboardPeriod, Me, OwnerSettings, PlanTier, PricingConfig, RssPolicies } from "../types";
import LanguagesAdminPage from "./LanguagesAdminPage";
import PerformanceAdminPage from "./PerformanceAdminPage";
import PromptsPage from "./PromptsPage";
import RuntimeConfigPage from "./RuntimeConfigPage";
import TextsAdminPage from "./TextsAdminPage";

interface Props {
  me: Me;
  onError: (err: unknown) => void;
  onMeChanged?: () => Promise<unknown> | void;
  textsRefreshKey?: number;
}

type AdminTab = "dashboard" | "performance" | "config" | "prompts" | "texts" | "languages" | "rss_plans" | "users" | "owner";

const fmtUsd = (val?: number | null) => (val == null ? "—" : `$${val.toFixed(4)}`);
const fmtShortUsd = (val?: number | null) => (val == null ? "—" : val >= 1 ? `$${val.toFixed(2)}` : `$${val.toFixed(4)}`);
const fmtInt = (val: number) => val.toLocaleString();

const VOLUME_KEYS = [
  { key: "videos", color: "#5722b8", en: "Videos", fr: "Vidéos" },
  { key: "pdfs", color: "#6d28fc", en: "PDFs", fr: "PDF" },
  { key: "podcasts", color: "#0891b2", en: "Podcasts", fr: "Podcasts" },
  { key: "other", color: "#94a3b8", en: "Summaries", fr: "Synthèses" },
] as const;

const PROVIDER_META: Record<string, { color: string; en: string; fr: string }> = {
  gemini_llm: { color: "#5722b8", en: "Gemini LLM", fr: "Gemini LLM" },
  gemini_tts: { color: "#6d28fc", en: "Gemini TTS", fr: "Gemini TTS" },
  fish_tts: { color: "#db2777", en: "Fish Audio TTS", fr: "Fish Audio TTS" },
  transcript_api: { color: "#d97706", en: "TranscriptAPI", fr: "TranscriptAPI" },
  s3_storage: { color: "#0f766e", en: "R2 / S3 Storage", fr: "Stockage R2 / S3" },
};

const FEATURE_LABELS: Record<string, { en: string; fr: string }> = {
  video_analysis: { en: "Video analysis", fr: "Analyse vidéo" },
  pdf_analysis: { en: "PDF analysis", fr: "Analyse PDF" },
  chapters: { en: "Video chapters", fr: "Chapitres vidéo" },
  project_summary: { en: "Project summary", fr: "Synthèse de projet" },
  podcast_script: { en: "Podcast script", fr: "Script podcast" },
  podcast_tts: { en: "Podcast audio (TTS)", fr: "Audio podcast (TTS)" },
  transcript: { en: "Transcript fetch", fr: "Transcription" },
  video_metadata: { en: "Video metadata", fr: "Métadonnées vidéo" },
};

function StackedBarChart({
  title,
  subtitle,
  bars,
  legend,
  formatVal,
}: {
  title: string;
  subtitle?: string;
  bars: { label: string; segments: { key: string; value: number; color: string }[]; total: number }[];
  legend: { key: string; label: string; color: string }[];
  formatVal: (v: number) => string;
}) {
  const maxVal = Math.max(...bars.map((b) => b.total), 0);
  const height = 160;
  const topPad = 14;
  const bottomPad = 26;
  const plotH = height - topPad - bottomPad;
  const colW = 46;
  const width = Math.max(bars.length * colW, 320);

  return (
    <div className="admin-chart-card">
      <div className="admin-chart-head">
        <div>
          <h3 className="admin-chart-title">{title}</h3>
          {subtitle && <p className="admin-chart-sub">{subtitle}</p>}
        </div>
        <div className="admin-legend">
          {legend.map((item) => (
            <span key={item.key} className="admin-legend-item">
              <span className="admin-legend-swatch" style={{ background: item.color }} aria-hidden="true" />
              <span>{item.label}</span>
            </span>
          ))}
        </div>
      </div>

      <div className="admin-chart-scroll">
        <svg viewBox={`0 0 ${width} ${height}`} className="admin-svg-chart" role="img" aria-label={title}>
          <line x1={0} y1={topPad + plotH} x2={width} y2={topPad + plotH} stroke="#dde3ec" strokeWidth={1} />
          <line x1={0} y1={topPad + plotH * 0.5} x2={width} y2={topPad + plotH * 0.5} stroke="#eef2f6" strokeWidth={1} strokeDasharray="3 3" />
          {bars.map((bar, idx) => {
            const x = idx * colW + 10;
            const bw = colW - 20;
            let yCursor = topPad + plotH;
            return (
              <g key={bar.label}>
                <title>
                  {bar.label}: {formatVal(bar.total)}
                </title>
                {maxVal > 0 &&
                  bar.segments.map((seg) => {
                    if (seg.value <= 0) return null;
                    const h = Math.max(2, (seg.value / maxVal) * plotH);
                    yCursor -= h;
                    return (
                      <rect
                        key={seg.key}
                        x={x}
                        y={yCursor}
                        width={bw}
                        height={h}
                        rx={2}
                        fill={seg.color}
                      />
                    );
                  })}
                <text
                  x={x + bw / 2}
                  y={height - 8}
                  textAnchor="middle"
                  className="admin-chart-label"
                >
                  {bar.label}
                </text>
              </g>
            );
          })}
        </svg>
      </div>
    </div>
  );
}

function DashboardView({ onError }: { onError: (err: unknown) => void }) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [period, setPeriod] = useState<DashboardPeriod>("month");
  const [data, setData] = useState<AdminDashboard | null>(null);
  const [loading, setLoading] = useState(true);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      setData(await adminApi.dashboard(period));
    } catch (err) {
      onError(err);
    } finally {
      setLoading(false);
    }
  }, [period, onError]);

  useEffect(() => {
    void load();
  }, [load]);

  const periods: [DashboardPeriod, string][] = [
    ["day", fr ? "Jour" : "Day"],
    ["week", fr ? "Semaine" : "Week"],
    ["month", fr ? "Mois" : "Month"],
    ["year", fr ? "Année" : "Year"],
  ];

  const volumeBars = (data?.series ?? []).map((pt) => {
    const segs = VOLUME_KEYS.map((k) => ({ key: k.key, value: pt[k.key], color: k.color }));
    return { label: pt.label, segments: segs, total: segs.reduce((s, x) => s + x.value, 0) };
  });

  const providerKeys = data?.includes_s3_cost
    ? (["gemini_llm", "gemini_tts", "fish_tts", "transcript_api", "s3_storage"] as const)
    : (["gemini_llm", "gemini_tts", "fish_tts", "transcript_api"] as const);

  const costBars = (data?.series ?? []).map((pt) => {
    const map = pt.cost_by_provider ?? {};
    const segs = providerKeys.map((k) => ({ key: k, value: map[k] ?? 0, color: PROVIDER_META[k].color }));
    return { label: pt.label, segments: segs, total: pt.total_cost_usd ?? 0 };
  });

  const cacheRate =
    data && data.totals.events > 0 ? Math.round((data.totals.cache_hits / data.totals.events) * 100) : 0;

  return (
    <div className="admin-section">
      <div className="admin-bar">
        <div className="view-switch" role="group" aria-label={fr ? "Période" : "Period"}>
          {periods.map(([p, label]) => (
            <button
              key={p}
              type="button"
              className={period === p ? "chip on" : "chip"}
              aria-pressed={period === p}
              onClick={() => setPeriod(p)}
            >
              {label}
            </button>
          ))}
        </div>
        <button type="button" className="secondary small" onClick={() => void load()} disabled={loading}>
          {loading ? (fr ? "Chargement…" : "Loading…") : fr ? "Actualiser" : "Refresh"}
        </button>
      </div>

      {!data && loading ? (
        <p className="muted">{fr ? "Chargement du tableau de bord…" : "Loading dashboard…"}</p>
      ) : data ? (
        <>
          {data.totals.events === 0 && (
            <p className="notice">
              {fr
                ? "Le suivi démarre à partir de ce déploiement : les nouvelles analyses, chapitres et podcasts apparaîtront ici."
                : "Tracking starts from this deployment — new analyses, chapters, and podcasts will appear here."}
            </p>
          )}

          <div className="admin-kpi-grid">
            <div className="admin-kpi">
              <div className="admin-kpi-label">{fr ? "Contenus traités" : "Items processed"}</div>
              <div className="admin-kpi-value lp-tabular">{fmtInt(data.totals.items_processed)}</div>
              <div className="admin-kpi-sub">
                {data.totals.videos} {fr ? "vidéos" : "videos"} · {data.totals.pdfs} PDF · {data.totals.podcasts} podcasts
              </div>
            </div>

            <div className="admin-kpi">
              <div className="admin-kpi-label">{fr ? "Volume traité" : "Volume processed"}</div>
              <div className="admin-kpi-value lp-tabular">{fmtInt(data.totals.pages)} {fr ? "pages" : "pages"}</div>
              <div className="admin-kpi-sub">
                {data.totals.video_minutes} min {fr ? "vidéo" : "video"} · {data.totals.podcast_minutes} min audio
              </div>
            </div>

            <div className="admin-kpi">
              <div className="admin-kpi-label">{fr ? "Stockage R2 / S3" : "R2 / S3 storage"}</div>
              <div className="admin-kpi-value lp-tabular">{data.totals.storage_gb.toFixed(3)} GB</div>
              <div className="admin-kpi-sub">
                {data.can_see_costs && data.totals.storage_monthly_cost_usd != null
                  ? `${fmtUsd(data.totals.storage_monthly_cost_usd)} / ${fr ? "mois" : "mo"}`
                  : fr
                    ? "PDF et audio stockés"
                    : "Stored PDFs & audio"}
              </div>
            </div>

            <div className="admin-kpi">
              <div className="admin-kpi-label">{fr ? "Cache réutilisé" : "Cache reuse"}</div>
              <div className="admin-kpi-value lp-tabular">{cacheRate}%</div>
              <div className="admin-kpi-sub">
                {data.totals.cache_hits} / {data.totals.events} {fr ? "événements" : "events"}
              </div>
            </div>

            {data.can_see_costs && (
              <div className="admin-kpi accent">
                <div className="admin-kpi-label">{fr ? "Coût estimé (période)" : "Estimated cost (period)"}</div>
                <div className="admin-kpi-value lp-tabular">{fmtShortUsd(data.totals.total_cost_usd)}</div>
                <div className="admin-kpi-sub">
                  {fr ? "Mois en cours" : "This month"}: {fmtShortUsd(data.totals.month_spent_usd)} / ${data.totals.monthly_budget_usd}
                </div>
              </div>
            )}
          </div>

          <div className="admin-charts-grid">
            <StackedBarChart
              title={fr ? "Volume traité dans le temps" : "Volume processed over time"}
              bars={volumeBars}
              legend={VOLUME_KEYS.map((k) => ({ key: k.key, label: fr ? k.fr : k.en, color: k.color }))}
              formatVal={(v) => String(Math.round(v))}
            />

            {data.can_see_costs && (
              <StackedBarChart
                title={fr ? "Coût estimé par source ($)" : "Estimated cost by source ($)"}
                subtitle={
                  data.includes_s3_cost
                    ? fr
                      ? "Inclut l'estimation mensuelle R2/S3"
                      : "Includes monthly R2/S3 storage estimate"
                    : undefined
                }
                bars={costBars}
                legend={providerKeys.map((k) => ({
                  key: k,
                  label: fr ? PROVIDER_META[k].fr : PROVIDER_META[k].en,
                  color: PROVIDER_META[k].color,
                }))}
                formatVal={(v) => fmtUsd(v)}
              />
            )}
          </div>

          <div className="admin-tables-grid">
            <div className="card admin-table-card">
              <h3 className="admin-table-title">{fr ? "Par fournisseur" : "By provider"}</h3>
              <table className="admin-table">
                <thead>
                  <tr>
                    <th>{fr ? "Source" : "Source"}</th>
                    <th className="num">{fr ? "Appels" : "Calls"}</th>
                    <th className="num">{fr ? "Unités" : "Units"}</th>
                    {data.can_see_costs && <th className="num">{fr ? "Coût" : "Cost"}</th>}
                  </tr>
                </thead>
                <tbody>
                  {data.by_provider.map((row) => {
                    const meta = PROVIDER_META[row.provider];
                    const unitsText =
                      row.provider === "s3_storage"
                        ? `${(row.units_in / 1024 ** 3).toFixed(3)} GB`
                        : row.provider === "transcript_api"
                          ? `${fmtInt(row.units_in)} cr.`
                          : row.provider === "fish_tts"
                            ? `${fmtInt(row.units_in)} B`
                            : `${fmtInt(row.units_in + row.units_out)} tok`;
                    return (
                      <tr key={row.provider}>
                        <td>
                          <span className="admin-legend-swatch" style={{ background: meta?.color ?? "#64748b" }} />{" "}
                          {meta ? (fr ? meta.fr : meta.en) : row.provider}
                        </td>
                        <td className="num lp-tabular">{fmtInt(row.calls)}</td>
                        <td className="num lp-tabular">{unitsText}</td>
                        {data.can_see_costs && <td className="num lp-tabular">{fmtUsd(row.cost_usd)}</td>}
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>

            <div className="card admin-table-card">
              <h3 className="admin-table-title">{fr ? "Par fonctionnalité" : "By feature"}</h3>
              {data.by_feature.length === 0 ? (
                <p className="muted small-text">{fr ? "Aucune activité sur cette période." : "No activity in this period."}</p>
              ) : (
                <table className="admin-table">
                  <thead>
                    <tr>
                      <th>{fr ? "Fonctionnalité" : "Feature"}</th>
                      <th className="num">{fr ? "Appels" : "Calls"}</th>
                      <th className="num">{fr ? "Cache" : "Cache"}</th>
                      {data.can_see_costs && <th className="num">{fr ? "Coût" : "Cost"}</th>}
                    </tr>
                  </thead>
                  <tbody>
                    {data.by_feature.map((row) => {
                      const label = FEATURE_LABELS[row.feature];
                      return (
                        <tr key={row.feature}>
                          <td>{label ? (fr ? label.fr : label.en) : row.feature}</td>
                          <td className="num lp-tabular">{fmtInt(row.calls)}</td>
                          <td className="num lp-tabular">{fmtInt(row.cache_hits)}</td>
                          {data.can_see_costs && <td className="num lp-tabular">{fmtUsd(row.cost_usd)}</td>}
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              )}
            </div>
          </div>

          {data.top_users && data.top_users.length > 0 && (
            <div className="card admin-table-card">
              <h3 className="admin-table-title">{fr ? "Utilisateurs les plus actifs (propriétaire)" : "Top users (owner only)"}</h3>
              <table className="admin-table">
                <thead>
                  <tr>
                    <th>{fr ? "Utilisateur" : "User"}</th>
                    <th className="num">{fr ? "Appels" : "Calls"}</th>
                    {data.can_see_costs && <th className="num">{fr ? "Coût" : "Cost"}</th>}
                  </tr>
                </thead>
                <tbody>
                  {data.top_users.map((u) => (
                    <tr key={u.user_id}>
                      <td>
                        <strong>{u.name || u.email}</strong>
                        {u.name && <span className="muted small-text"> · {u.email}</span>}
                      </td>
                      <td className="num lp-tabular">{fmtInt(u.calls)}</td>
                      {data.can_see_costs && <td className="num lp-tabular">{fmtUsd(u.cost_usd)}</td>}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </>
      ) : null}
    </div>
  );
}

function UsersView({ isOwner, onError }: { isOwner: boolean; onError: (err: unknown) => void }) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [users, setUsers] = useState<AdminUser[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      setUsers(await adminApi.users());
    } catch (err) {
      onError(err);
    } finally {
      setLoading(false);
    }
  }, [onError]);

  useEffect(() => {
    void load();
  }, [load]);

  const setRole = async (u: AdminUser, role: "user" | "admin") => {
    setBusyId(u.id);
    try {
      const updated = await adminApi.setUserRole(u.id, role);
      setUsers((prev) => prev.map((row) => (row.id === updated.id ? updated : row)));
    } catch (err) {
      onError(err);
    } finally {
      setBusyId(null);
    }
  };

  return (
    <div className="card admin-table-card">
      <h3 className="admin-table-title">{fr ? "Utilisateurs et rôles" : "Users & roles"}</h3>
      <p className="muted small-text">
        {isOwner
          ? fr
            ? "Le propriétaire est défini par la configuration serveur et ne peut pas être retiré. Vous pouvez promouvoir ou retirer des administrateurs."
            : "The owner is pinned by server configuration and cannot be removed. Promote or demote admins below."
          : fr
            ? "Seul le propriétaire peut modifier les rôles."
            : "Only the owner can change user roles."}
      </p>
      {loading ? (
        <p className="muted">{fr ? "Chargement…" : "Loading…"}</p>
      ) : (
        <table className="admin-table">
          <thead>
            <tr>
              <th>{fr ? "Utilisateur" : "User"}</th>
              <th>{fr ? "Rôle" : "Role"}</th>
              <th>{fr ? "Inscrit le" : "Joined"}</th>
              {isOwner && <th className="num">{fr ? "Action" : "Action"}</th>}
            </tr>
          </thead>
          <tbody>
            {users.map((u) => (
              <tr key={u.id}>
                <td>
                  <strong>{u.name || u.email}</strong>
                  {u.name && <div className="muted small-text">{u.email}</div>}
                </td>
                <td>
                  <span className={`role-pill role-${u.role}`}>
                    {u.role === "owner" ? (fr ? "Propriétaire" : "Owner") : u.role === "admin" ? "Admin" : fr ? "Utilisateur" : "User"}
                  </span>
                </td>
                <td className="muted small-text">{new Date(u.created_at).toLocaleDateString(lang)}</td>
                {isOwner && (
                  <td className="num">
                    {u.role === "owner" ? (
                      <span className="muted small-text">—</span>
                    ) : u.role === "admin" ? (
                      <button
                        type="button"
                        className="secondary small"
                        disabled={busyId === u.id}
                        onClick={() => void setRole(u, "user")}
                      >
                        {fr ? "Retirer admin" : "Demote"}
                      </button>
                    ) : (
                      <button
                        type="button"
                        className="small"
                        disabled={busyId === u.id}
                        onClick={() => void setRole(u, "admin")}
                      >
                        {fr ? "Passer admin" : "Make admin"}
                      </button>
                    )}
                  </td>
                )}
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  );
}

const PRICING_ROWS: { key: keyof PricingConfig; en: string; fr: string; unit: string }[] = [
  { key: "gemini_llm_input_per_m", en: "Gemini LLM input", fr: "Gemini LLM entrée", unit: "USD / 1M tokens" },
  { key: "gemini_llm_output_per_m", en: "Gemini LLM output", fr: "Gemini LLM sortie", unit: "USD / 1M tokens" },
  { key: "gemini_tts_input_per_m", en: "Gemini TTS input", fr: "Gemini TTS entrée", unit: "USD / 1M tokens" },
  { key: "gemini_tts_output_per_m", en: "Gemini TTS audio output", fr: "Gemini TTS sortie audio", unit: "USD / 1M tokens" },
  { key: "fish_tts_per_m_bytes", en: "Fish Audio TTS", fr: "Fish Audio TTS", unit: "USD / 1M UTF-8 bytes" },
  { key: "transcript_api_per_credit", en: "TranscriptAPI", fr: "TranscriptAPI", unit: "USD / credit" },
  { key: "s3_gb_month", en: "R2 / S3 storage", fr: "Stockage R2 / S3", unit: "USD / GB-month" },
];

function OwnerSettingsView({
  onError,
  onSaved,
}: {
  onError: (err: unknown) => void;
  onSaved?: () => Promise<unknown> | void;
}) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [settings, setSettings] = useState<OwnerSettings | null>(null);
  const [adminCanSeeCosts, setAdminCanSeeCosts] = useState(false);
  const [prices, setPrices] = useState<Record<keyof PricingConfig, string>>({
    gemini_llm_input_per_m: "",
    gemini_llm_output_per_m: "",
    gemini_tts_input_per_m: "",
    gemini_tts_output_per_m: "",
    fish_tts_per_m_bytes: "",
    transcript_api_per_credit: "",
    s3_gb_month: "",
  });
  const [saving, setSaving] = useState(false);
  const [savedMsg, setSavedMsg] = useState(false);

  const hydrate = (res: OwnerSettings) => {
    setSettings(res);
    setAdminCanSeeCosts(res.admin_can_see_costs);
    setPrices({
      gemini_llm_input_per_m: String(res.pricing.gemini_llm_input_per_m),
      gemini_llm_output_per_m: String(res.pricing.gemini_llm_output_per_m),
      gemini_tts_input_per_m: String(res.pricing.gemini_tts_input_per_m),
      gemini_tts_output_per_m: String(res.pricing.gemini_tts_output_per_m),
      fish_tts_per_m_bytes: String(res.pricing.fish_tts_per_m_bytes),
      transcript_api_per_credit: String(res.pricing.transcript_api_per_credit),
      s3_gb_month: String(res.pricing.s3_gb_month),
    });
  };

  useEffect(() => {
    adminApi.getOwnerSettings().then(hydrate).catch(onError);
  }, [onError]);

  const save = async (e: FormEvent) => {
    e.preventDefault();
    setSaving(true);
    setSavedMsg(false);
    try {
      const parsed: Partial<PricingConfig> = {};
      for (const row of PRICING_ROWS) {
        const n = Number(prices[row.key]);
        if (!Number.isNaN(n) && n >= 0) parsed[row.key] = n;
      }
      const res = await adminApi.saveOwnerSettings({
        admin_can_see_costs: adminCanSeeCosts,
        pricing: parsed,
      });
      hydrate(res);
      setSavedMsg(true);
      await onSaved?.();
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  const resetPricing = async () => {
    setSaving(true);
    setSavedMsg(false);
    try {
      const res = await adminApi.saveOwnerSettings({ reset_pricing: true });
      hydrate(res);
      setSavedMsg(true);
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  if (!settings) return <p className="muted">{fr ? "Chargement…" : "Loading…"}</p>;

  return (
    <form className="admin-section" onSubmit={(e) => void save(e)}>
      <div className="card">
        <h3 className="admin-table-title">{fr ? "Visibilité des coûts pour les administrateurs" : "Admin cost visibility"}</h3>
        <label className="checkbox-inline owner-toggle">
          <input
            type="checkbox"
            checked={adminCanSeeCosts}
            onChange={(e) => {
              setAdminCanSeeCosts(e.target.checked);
              setSavedMsg(false);
            }}
          />
          <span>
            {fr
              ? "Autoriser les administrateurs à voir les coûts estimés en $ dans le tableau de bord"
              : "Allow admins to see estimated costs in $ on the dashboard"}
          </span>
        </label>
        <p className="muted small-text" style={{ marginTop: 8 }}>
          {fr
            ? "Désactivé par défaut : les administrateurs ne voient que les volumes traités. La répartition par utilisateur reste réservée au propriétaire."
            : "Off by default: admins see volumes only. Per-user breakdown always stays owner-only."}
        </p>
      </div>

      <div className="card">
        <h3 className="admin-table-title">{fr ? "Tarifs unitaires utilisés pour les estimations" : "Unit prices used for cost estimates"}</h3>
        <p className="muted small-text">
          {fr
            ? "Les nouveaux événements et l'estimation mensuelle R2/S3 utilisent ces tarifs."
            : "New usage events and the monthly R2/S3 storage estimate use these rates."}
        </p>

        <div className="pricing-grid">
          {PRICING_ROWS.map((row) => (
            <label key={row.key} className="pricing-field">
              <span className="pricing-label">
                <strong>{fr ? row.fr : row.en}</strong>
                <span className="muted small-text">{row.unit}</span>
              </span>
              <input
                type="number"
                step="any"
                min="0"
                value={prices[row.key]}
                onChange={(e) => {
                  setPrices((p) => ({ ...p, [row.key]: e.target.value }));
                  setSavedMsg(false);
                }}
              />
            </label>
          ))}
        </div>

        <div className="row" style={{ marginTop: 16 }}>
          <button type="submit" disabled={saving}>
            {saving ? (fr ? "Enregistrement…" : "Saving…") : fr ? "Enregistrer" : "Save settings"}
          </button>
          <button type="button" className="secondary" disabled={saving} onClick={() => void resetPricing()}>
            {fr ? "Réinitialiser les tarifs" : "Reset default prices"}
          </button>
          {savedMsg && <span className="saved-ok">{fr ? "Enregistré ✓" : "Saved ✓"}</span>}
        </div>
      </div>
    </form>
  );
}

const RETENTION_CHOICES: { value: string; en: string; fr: string }[] = [
  { value: "7", en: "7 days", fr: "7 jours" },
  { value: "14", en: "14 days", fr: "14 jours" },
  { value: "30", en: "30 days", fr: "30 jours" },
  { value: "60", en: "60 days", fr: "60 jours" },
  { value: "90", en: "90 days", fr: "90 jours" },
  { value: "180", en: "180 days", fr: "180 jours" },
  { value: "365", en: "1 year", fr: "1 an" },
  { value: "infinite", en: "Infinite (never expire)", fr: "Infini (aucune expiration)" },
];

function RssPoliciesView({ onError }: { onError: (err: unknown) => void }) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [policies, setPolicies] = useState<RssPolicies | null>(null);
  const [saving, setSaving] = useState(false);
  const [savedOk, setSavedOk] = useState(false);

  useEffect(() => {
    adminApi.getRssPolicies().then(setPolicies).catch(onError);
  }, [onError]);

  if (!policies) return <p className="muted">{fr ? "Chargement…" : "Loading…"}</p>;

  const tiers: { key: PlanTier; en: string; fr: string }[] = [
    { key: "free", en: "Free plan", fr: "Offre Free" },
    { key: "admin", en: "Admin", fr: "Admin" },
    { key: "owner", en: "Owner", fr: "Propriétaire" },
  ];

  const save = async (e: FormEvent) => {
    e.preventDefault();
    setSaving(true);
    setSavedOk(false);
    try {
      const payload = {
        eager_mode_allowed: policies.eager_mode_allowed,
        eager_plans: policies.eager_plans,
        retention_days: {
          free: policies.retention_days.free ?? "infinite",
          admin: policies.retention_days.admin ?? "infinite",
          owner: policies.retention_days.owner ?? "infinite",
        },
        auto_podcast_plans: policies.auto_podcast_plans,
        auto_analyze_capture_plans: policies.auto_analyze_capture_plans ?? { free: true, admin: true, owner: true },
      };
      const updated = await adminApi.saveRssPolicies(payload);
      setPolicies(updated);
      setSavedOk(true);
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  return (
    <form className="admin-section" onSubmit={(e) => void save(e)}>
      <div className="card">
        <h3 className="admin-table-title">
          {fr ? "1. Synthèse IA automatique des flux RSS (mode Eager)" : "1. Eager AI Summarization for RSS Posts"}
        </h3>
        <p className="muted small-text">
          {fr
            ? "Par défaut, les articles RSS sont résumés à la demande (lorsqu'un utilisateur les ouvre ou lors d'un podcast). Activez le mode Eager uniquement pour les offres autorisées."
            : "By default, RSS posts use on-demand summarization (zero LLM cost until read or podcasted). Enable Eager mode below and choose which plans automatically summarize every incoming post."}
        </p>
        <label className="checkbox-inline" style={{ marginTop: 8 }}>
          <input
            type="checkbox"
            checked={policies.eager_mode_allowed}
            onChange={(e) => {
              setPolicies({ ...policies, eager_mode_allowed: e.target.checked });
              setSavedOk(false);
            }}
          />
          <strong>
            {fr ? "Autoriser le mode Eager (synthèse automatique dès réception)" : "Allow Eager mode (auto-summarize new RSS posts on arrival)"}
          </strong>
        </label>

        <div className="row" style={{ gap: 16, marginTop: 12, flexWrap: "wrap" }}>
          {tiers.map((tier) => (
            <label key={tier.key} className="checkbox-inline">
              <input
                type="checkbox"
                disabled={!policies.eager_mode_allowed}
                checked={policies.eager_plans[tier.key]}
                onChange={(e) => {
                  setPolicies({
                    ...policies,
                    eager_plans: { ...policies.eager_plans, [tier.key]: e.target.checked },
                  });
                  setSavedOk(false);
                }}
              />
              <span>{fr ? tier.fr : tier.en}</span>
            </label>
          ))}
        </div>
      </div>

      <div className="card">
        <h3 className="admin-table-title">
          {fr ? "2. Durée de rétention des articles RSS par offre" : "2. RSS Post Retention Period per Plan"}
        </h3>
        <p className="muted small-text">
          {fr
            ? "Définit combien de temps les publications collectées via RSS sont conservées en base de données (inclut l'option Infini)."
            : "Controls how long collected RSS posts are kept in the database per plan (includes an Infinite option)."}
        </p>
        <div className="pricing-grid" style={{ marginTop: 10 }}>
          {tiers.map((tier) => {
            const currentVal =
              policies.retention_days[tier.key] == null ? "infinite" : String(policies.retention_days[tier.key]);
            return (
              <label key={tier.key} className="pricing-field">
                <span className="pricing-label">
                  <strong>{fr ? tier.fr : tier.en}</strong>
                </span>
                <select
                  value={currentVal}
                  onChange={(e) => {
                    const nextVal = e.target.value === "infinite" ? null : Number(e.target.value);
                    setPolicies({
                      ...policies,
                      retention_days: { ...policies.retention_days, [tier.key]: nextVal },
                    });
                    setSavedOk(false);
                  }}
                >
                  {RETENTION_CHOICES.map((c) => (
                    <option key={c.value} value={c.value}>
                      {fr ? c.fr : c.en}
                    </option>
                  ))}
                </select>
              </label>
            );
          })}
        </div>
      </div>

      <div className="card">
        <h3 className="admin-table-title">
          {fr ? "3. Podcasts RSS automatiques par offre" : "3. Scheduled Auto-Podcasts per Plan"}
        </h3>
        <p className="muted small-text">
          {fr
            ? "Activé pour tous les utilisateurs aujourd'hui ; prêt à être réservé aux offres payantes plus tard."
            : "Enabled for all users today; ready to restrict when paid plans launch."}
        </p>
        <div className="row" style={{ gap: 16, marginTop: 10, flexWrap: "wrap" }}>
          {tiers.map((tier) => (
            <label key={tier.key} className="checkbox-inline">
              <input
                type="checkbox"
                checked={policies.auto_podcast_plans[tier.key]}
                onChange={(e) => {
                  setPolicies({
                    ...policies,
                    auto_podcast_plans: { ...policies.auto_podcast_plans, [tier.key]: e.target.checked },
                  });
                  setSavedOk(false);
                }}
              />
              <span>{fr ? tier.fr : tier.en}</span>
            </label>
          ))}
        </div>
      </div>

      <div className="card">
        <h3 className="admin-table-title">
          {fr ? "4. Analyse IA automatique à la capture (Chrome & iOS)" : "4. Auto-analyze on capture (Chrome & iOS Share)"}
        </h3>
        <p className="muted small-text">
          {fr
            ? "Lorsque désactivé pour une offre, l'extension Chrome et le partage iOS enregistrent le contenu sans lancer d'analyse payante automatiquement."
            : "When off for a plan, Chrome and the iOS Share Extension save instantly without automatically triggering a paid AI analysis."}
        </p>
        <div className="row" style={{ gap: 16, marginTop: 10, flexWrap: "wrap" }}>
          {tiers.map((tier) => {
            const current = policies.auto_analyze_capture_plans ?? { free: true, admin: true, owner: true };
            return (
              <label key={tier.key} className="checkbox-inline">
                <input
                  type="checkbox"
                  checked={current[tier.key]}
                  onChange={(e) => {
                    setPolicies({
                      ...policies,
                      auto_analyze_capture_plans: { ...current, [tier.key]: e.target.checked },
                    });
                    setSavedOk(false);
                  }}
                />
                <span>{fr ? tier.fr : tier.en}</span>
              </label>
            );
          })}
        </div>

        <div className="row" style={{ marginTop: 16, gap: 10, alignItems: "center" }}>
          <button type="submit" disabled={saving}>
            {saving ? (fr ? "Enregistrement…" : "Saving…") : fr ? "Enregistrer les règles RSS" : "Save RSS policies"}
          </button>
          {savedOk && <span className="saved-ok">{fr ? "Enregistré ✓" : "Saved ✓"}</span>}
        </div>
      </div>
    </form>
  );
}

function ChatModelsCard({ onError }: { onError: (err: unknown) => void }) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [cfg, setCfg] = useState<ChatModelsConfig | null>(null);
  const [saving, setSaving] = useState(false);
  const [savedOk, setSavedOk] = useState(false);

  const tiers: { key: PlanTier; en: string; fr: string }[] = [
    { key: "free", en: "Free", fr: "Gratuit" },
    { key: "admin", en: "Admin", fr: "Admin" },
    { key: "owner", en: "Owner", fr: "Propriétaire" },
  ];

  useEffect(() => {
    adminApi.getChatModels().then(setCfg).catch(onError);
  }, [onError]);

  if (!cfg) return null;

  const save = async (e: FormEvent) => {
    e.preventDefault();
    setSaving(true);
    setSavedOk(false);
    try {
      setCfg(await adminApi.saveChatModels(cfg.models));
      setSavedOk(true);
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  return (
    <form className="card" style={{ marginTop: 14 }} onSubmit={(e) => void save(e)}>
      <h3 className="admin-table-title">
        {fr ? "4. Modèle IA du Chat documentaire par offre" : "4. Document Chat AI Model per Plan"}
      </h3>
      <p className="muted small-text">
        {fr
          ? `Définit le modèle Gemini utilisé pour discuter avec un document selon l'offre (défaut : ${cfg.default_model}).`
          : `Sets the Gemini model used when chatting with a document for each plan (default: ${cfg.default_model}).`}
      </p>
      <div className="pricing-grid" style={{ marginTop: 10 }}>
        {tiers.map((tier) => (
          <label key={tier.key} className="pricing-field">
            <span className="pricing-label">
              <strong>{fr ? tier.fr : tier.en}</strong>
            </span>
            <input
              type="text"
              value={cfg.models[tier.key]}
              maxLength={100}
              placeholder={cfg.default_model}
              onChange={(e) => {
                setCfg({ ...cfg, models: { ...cfg.models, [tier.key]: e.target.value } });
                setSavedOk(false);
              }}
            />
          </label>
        ))}
      </div>
      <div className="row" style={{ marginTop: 12, gap: 10, alignItems: "center" }}>
        <button type="submit" disabled={saving}>
          {saving ? (fr ? "Enregistrement…" : "Saving…") : fr ? "Enregistrer les modèles" : "Save chat models"}
        </button>
        {savedOk && <span className="saved-ok">{fr ? "Enregistré ✓" : "Saved ✓"}</span>}
      </div>
    </form>
  );
}

export default function AdminPage({ me, onError, onMeChanged, textsRefreshKey = 0 }: Props) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const isOwner = !!me.is_owner;
  const [tab, setTab] = useState<AdminTab>("dashboard");

  const tabs: [AdminTab, string][] = [
    ["dashboard", fr ? "Tableau de bord" : "Dashboard"],
    ["performance", fr ? "Performance" : "Performance"],
    ["config", fr ? "Configuration" : "Configuration"],
    ["prompts", fr ? "Prompts & réglages" : "Prompts & settings"],
    ["texts", fr ? "Textes" : "Texts"],
    ["languages", fr ? "Langues" : "Languages"],
    ["rss_plans", fr ? "RSS & offres" : "RSS & plans"],
    ["users", fr ? "Utilisateurs & rôles" : "Users & roles"],
    ...(isOwner ? ([["owner", fr ? "Propriétaire & tarifs" : "Owner & pricing"]] as [AdminTab, string][]) : []),
  ];

  return (
    <div className="admin-page">
      <div className="admin-header">
        <div>
          <h2 className="admin-title">{fr ? "Administration" : "Admin"}</h2>
          <p className="muted small-text" style={{ margin: 0 }}>
            {isOwner
              ? fr
                ? "Connecté en tant que propriétaire"
                : "Signed in as Owner"
              : fr
                ? "Connecté en tant qu'administrateur"
                : "Signed in as Admin"}
          </p>
        </div>
        <div className="admin-subnav" role="tablist">
          {tabs.map(([id, label]) => (
            <button
              key={id}
              type="button"
              role="tab"
              aria-selected={tab === id}
              className={tab === id ? "admin-subtab active" : "admin-subtab"}
              onClick={() => setTab(id)}
            >
              {label}
            </button>
          ))}
        </div>
      </div>

      {tab === "dashboard" && <DashboardView onError={onError} />}
      {tab === "performance" && <PerformanceAdminPage onError={onError} />}
      {tab === "config" && <RuntimeConfigPage onError={onError} />}
      {tab === "prompts" && <PromptsPage onError={onError} />}
      {tab === "texts" && <TextsAdminPage onError={onError} refreshKey={textsRefreshKey} />}
      {tab === "languages" && <LanguagesAdminPage />}
      {tab === "rss_plans" && (
        <>
          <RssPoliciesView onError={onError} />
          <ChatModelsCard onError={onError} />
        </>
      )}
      {tab === "users" && <UsersView isOwner={isOwner} onError={onError} />}
      {tab === "owner" && isOwner && <OwnerSettingsView onError={onError} onSaved={onMeChanged} />}
    </div>
  );
}
