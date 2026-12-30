import { useCallback, useEffect, useState } from "react";
import { adminApi } from "../api";
import { useI18n } from "../i18n";
import type { AdminPerfDbProbe, AdminPerformanceSnapshot } from "../types";

interface Props {
  onError: (err: unknown) => void;
}

function fmtUptime(sec: number): string {
  const d = Math.floor(sec / 86400);
  const h = Math.floor((sec % 86400) / 3600);
  const m = Math.floor((sec % 3600) / 60);
  if (d > 0) return `${d}d ${h}h`;
  if (h > 0) return `${h}h ${m}m`;
  return `${m}m ${sec % 60}s`;
}

function fmtBytes(bytes: number): string {
  if (!bytes) return "—";
  if (bytes >= 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
  if (bytes >= 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${bytes} B`;
}

export default function PerformanceAdminPage({ onError }: Props) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [data, setData] = useState<AdminPerformanceSnapshot | null>(null);
  const [loading, setLoading] = useState(true);
  const [probing, setProbing] = useState(false);
  const [resetting, setResetting] = useState(false);
  const [lastProbe, setLastProbe] = useState<AdminPerfDbProbe | null>(null);
  const [clientRttMs, setClientRttMs] = useState<number | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const t0 = performance.now();
      const snap = await adminApi.performance();
      setClientRttMs(Math.round(performance.now() - t0));
      setData(snap);
      setLastProbe(snap.db_probe);
    } catch (err) {
      onError(err);
    } finally {
      setLoading(false);
    }
  }, [onError]);

  useEffect(() => {
    void load();
  }, [load]);

  const runProbe = async () => {
    setProbing(true);
    try {
      const t0 = performance.now();
      const res = await adminApi.probePerformance();
      setClientRttMs(Math.round(performance.now() - t0));
      setLastProbe(res);
    } catch (err) {
      onError(err);
    } finally {
      setProbing(false);
    }
  };

  const resetCounters = async () => {
    setResetting(true);
    try {
      await adminApi.resetPerformance();
      await load();
    } catch (err) {
      onError(err);
    } finally {
      setResetting(false);
    }
  };

  if (loading && !data) {
    return <p className="muted">{fr ? "Chargement des métriques…" : "Loading performance metrics…"}</p>;
  }
  if (!data) return null;

  const probe = lastProbe ?? data.db_probe;
  const pool = data.process.db_pool;
  const poolSummary =
    pool.size != null
      ? `${pool.checked_out ?? 0}/${pool.size}${pool.overflow ? ` (+${pool.overflow})` : ""}`
      : pool.type || "—";

  return (
    <div className="admin-section">
      <div className="admin-bar">
        <div className="row" style={{ gap: 8, flexWrap: "wrap" }}>
          <button type="button" onClick={() => void load()} disabled={loading}>
            {loading ? (fr ? "Actualisation…" : "Refreshing…") : fr ? "Actualiser" : "Refresh"}
          </button>
          <button type="button" className="secondary" onClick={() => void runProbe()} disabled={probing}>
            {probing ? (fr ? "Test DB…" : "Probing DB…") : fr ? "Tester la latence DB (5 pings)" : "Run DB ping probe (5x)"}
          </button>
          <button type="button" className="secondary" onClick={() => void resetCounters()} disabled={resetting}>
            {resetting ? (fr ? "Réinitialisation…" : "Resetting…") : fr ? "Réinitialiser les compteurs" : "Reset samples"}
          </button>
        </div>
        <span className="muted small-text">
          {fr
            ? `${data.summary.sample_count} / ${data.summary.max_samples} requêtes récentes en mémoire`
            : `${data.summary.sample_count} / ${data.summary.max_samples} recent API requests in memory`}
          {clientRttMs != null && ` · ${fr ? "Aller-retour navigateur" : "Browser RTT"}: ${clientRttMs} ms`}
        </span>
      </div>

      {/* Diagnostic hints */}
      <div className="card" style={{ marginBottom: 14 }}>
        <h3 className="admin-table-title">{fr ? "Diagnostic automatique" : "Automated bottleneck hints"}</h3>
        <ul style={{ margin: "8px 0 0", paddingLeft: 18 }}>
          {data.hints.map((h, i) => (
            <li key={`${h.area}-${i}`} style={{ marginBottom: 4 }}>
              <span className={h.severity === "warn" ? "badge badge-warn" : "badge badge-done"} style={{ marginRight: 8 }}>
                {h.severity === "warn" ? (fr ? "Attention" : "Watch") : "OK"}
              </span>
              <span>{fr ? h.fr : h.en}</span>
            </li>
          ))}
        </ul>
      </div>

      {/* Runtime & DB KPI cards */}
      <div className="admin-kpi-grid">
        <div className="admin-kpi">
          <div className="admin-kpi-label">{fr ? "Latence DB (Neon ping)" : "DB Ping RTT (Neon)"}</div>
          <div className="admin-kpi-value lp-tabular">{probe.avg_ms} ms</div>
          <div className="admin-kpi-sub">
            min {probe.min_ms} ms · max {probe.max_ms} ms · {data.process.db_dialect}
          </div>
        </div>

        <div className="admin-kpi">
          <div className="admin-kpi-label">{fr ? "Latence API (p50 / p95)" : "API Latency (p50 / p95)"}</div>
          <div className="admin-kpi-value lp-tabular">
            {data.summary.p50_ms} / {data.summary.p95_ms} ms
          </div>
          <div className="admin-kpi-sub">
            {fr ? "Moyenne" : "Avg"}: {data.summary.avg_ms} ms · {data.summary.slow_count}{" "}
            {fr ? `> ${data.summary.slow_threshold_ms} ms` : `> ${data.summary.slow_threshold_ms} ms`}
          </div>
        </div>

        <div className="admin-kpi">
          <div className="admin-kpi-label">{fr ? "SQL par requête" : "SQL per request"}</div>
          <div className="admin-kpi-value lp-tabular">{data.summary.avg_sql_count}</div>
          <div className="admin-kpi-sub">
            {fr ? "Temps SQL moy." : "Avg SQL time"}: {data.summary.avg_sql_ms} ms
          </div>
        </div>

        <div className="admin-kpi">
          <div className="admin-kpi-label">{fr ? "Processus Render" : "Render Process"}</div>
          <div className="admin-kpi-value lp-tabular">{data.process.rss_mb} MB</div>
          <div className="admin-kpi-sub">
            Pool {poolSummary} · SSE {data.process.sse_subscribers} · up {fmtUptime(data.process.uptime_seconds)}
          </div>
        </div>
      </div>

      {/* Per-endpoint table */}
      <div className="card" style={{ marginTop: 14 }}>
        <h3 className="admin-table-title">
          {fr ? "Endpoints les plus lents (triés par p95)" : "Endpoint breakdown (sorted by p95)"}
        </h3>
        {data.endpoints.length === 0 ? (
          <p className="muted small-text">
            {fr
              ? "Aucune requête enregistrée depuis le démarrage ou la réinitialisation. Naviguez dans l'app puis actualisez."
              : "No API requests recorded since startup or reset. Use the app then click Refresh."}
          </p>
        ) : (
          <div style={{ overflowX: "auto" }}>
            <table className="admin-table">
              <thead>
                <tr>
                  <th>{fr ? "Endpoint" : "Endpoint"}</th>
                  <th style={{ textAlign: "right" }}>{fr ? "Appels" : "Calls"}</th>
                  <th style={{ textAlign: "right" }}>p50</th>
                  <th style={{ textAlign: "right" }}>p95</th>
                  <th style={{ textAlign: "right" }}>max</th>
                  <th style={{ textAlign: "right" }}>{fr ? "SQL moy/max" : "SQL avg/max"}</th>
                  <th style={{ textAlign: "right" }}>{fr ? "SQL ms" : "SQL ms"}</th>
                  <th style={{ textAlign: "right" }}>{fr ? "Taille moy." : "Avg size"}</th>
                </tr>
              </thead>
              <tbody>
                {data.endpoints.map((ep) => (
                  <tr key={`${ep.method}:${ep.route}`}>
                    <td>
                      <code>{ep.method}</code> <code>{ep.route}</code>
                    </td>
                    <td className="lp-tabular" style={{ textAlign: "right" }}>{ep.count}</td>
                    <td className="lp-tabular" style={{ textAlign: "right" }}>{ep.p50_ms} ms</td>
                    <td className="lp-tabular" style={{ textAlign: "right", fontWeight: ep.p95_ms >= 500 ? 600 : 400 }}>
                      {ep.p95_ms} ms
                    </td>
                    <td className="lp-tabular" style={{ textAlign: "right" }}>{ep.max_ms} ms</td>
                    <td className="lp-tabular" style={{ textAlign: "right", fontWeight: ep.avg_sql_count >= 12 ? 600 : 400 }}>
                      {ep.avg_sql_count} / {ep.max_sql_count}
                    </td>
                    <td className="lp-tabular" style={{ textAlign: "right" }}>{ep.avg_sql_ms} ms</td>
                    <td className="lp-tabular" style={{ textAlign: "right" }}>{fmtBytes(ep.avg_bytes)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* Slow requests log */}
      {data.slow_requests.length > 0 && (
        <div className="card" style={{ marginTop: 14 }}>
          <h3 className="admin-table-title">
            {fr
              ? `Requêtes lentes récentes (> ${data.summary.slow_threshold_ms} ms)`
              : `Recent slow requests (> ${data.summary.slow_threshold_ms} ms)`}
          </h3>
          <div style={{ overflowX: "auto" }}>
            <table className="admin-table">
              <thead>
                <tr>
                  <th>{fr ? "Heure (UTC)" : "Time (UTC)"}</th>
                  <th>{fr ? "Endpoint" : "Endpoint"}</th>
                  <th style={{ textAlign: "right" }}>HTTP</th>
                  <th style={{ textAlign: "right" }}>{fr ? "Total" : "Total"}</th>
                  <th style={{ textAlign: "right" }}>SQL</th>
                  <th style={{ textAlign: "right" }}>{fr ? "Taille" : "Size"}</th>
                </tr>
              </thead>
              <tbody>
                {data.slow_requests.map((r, idx) => (
                  <tr key={`${r.ts}-${idx}`}>
                    <td className="lp-tabular muted small-text">{r.ts.slice(11, 19)}</td>
                    <td>
                      <code>{r.method}</code> <code>{r.route}</code>
                    </td>
                    <td className="lp-tabular" style={{ textAlign: "right" }}>{r.status}</td>
                    <td className="lp-tabular" style={{ textAlign: "right", fontWeight: 600 }}>{r.total_ms} ms</td>
                    <td className="lp-tabular" style={{ textAlign: "right" }}>
                      {r.sql_count} ({r.sql_ms} ms)
                    </td>
                    <td className="lp-tabular" style={{ textAlign: "right" }}>{fmtBytes(r.response_bytes)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {/* Table row counts */}
      <div className="card" style={{ marginTop: 14 }}>
        <h3 className="admin-table-title">
          {fr ? "Volume en base de données" : "Database volume"} ({probe.counts_ms} ms)
        </h3>
        <div className="row" style={{ gap: 16, flexWrap: "wrap", marginTop: 8 }}>
          {Object.entries(probe.table_counts).map(([table, count]) => (
            <span key={table} className="small-text">
              <span className="muted">{table}:</span> <strong className="lp-tabular">{count.toLocaleString()}</strong>
            </span>
          ))}
        </div>
      </div>
    </div>
  );
}
