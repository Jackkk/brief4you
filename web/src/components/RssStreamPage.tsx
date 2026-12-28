import { useCallback, useEffect, useState } from "react";
import { rssFeedsApi } from "../api";
import { useI18n } from "../i18n";
import type { Project, RssFeed, RssPostHeader } from "../types";
import { PostReaderOverlay, RssWaveIcon } from "./RssComponents";

interface Props {
  feeds: RssFeed[];
  projects: Project[];
  refreshKey?: number;
  onFeedsChanged: () => Promise<unknown> | void;
  onGoToLibrary: () => void;
  onError: (err: unknown) => void;
}

/** "From my RSS": chronological stream of all collected RSS posts (most recent at top).
 *  Tapping a row opens the full content overlay; closing returns to the exact scroll position.
 */
export default function RssStreamPage({ feeds, projects, refreshKey = 0, onFeedsChanged, onGoToLibrary, onError }: Props) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [posts, setPosts] = useState<RssPostHeader[]>([]);
  const [loading, setLoading] = useState(true);
  const [polling, setPolling] = useState(false);
  const [filterFeedId, setFilterFeedId] = useState<number | null>(null);
  const [query, setQuery] = useState("");
  const [activePost, setActivePost] = useState<RssPostHeader | null>(null);

  const load = useCallback(async (silent = false) => {
    if (!silent) setLoading(true);
    try {
      setPosts(await rssFeedsApi.listPosts({ feedId: filterFeedId ?? undefined, limit: 200 }));
    } catch (err) {
      if (!silent) onError(err);
    } finally {
      if (!silent) setLoading(false);
    }
  }, [filterFeedId, onError]);

  useEffect(() => {
    void load(false);
  }, [load]);

  useEffect(() => {
    if (refreshKey > 0) void load(true);
  }, [refreshKey, load]);

  const checkAllNow = async () => {
    setPolling(true);
    try {
      await rssFeedsApi.pollAll();
      await Promise.all([load(), onFeedsChanged()]);
    } catch (err) {
      onError(err);
    } finally {
      setPolling(false);
    }
  };

  const fmtDateTime = (iso: string) =>
    new Date(iso).toLocaleString(lang, {
      year: "numeric",
      month: "short",
      day: "numeric",
      hour: "2-digit",
      minute: "2-digit",
    });

  const q = query.trim().toLowerCase();
  const filtered = q
    ? posts.filter(
        (p) =>
          p.title.toLowerCase().includes(q) ||
          p.feed_title.toLowerCase().includes(q) ||
          (p.summary_excerpt ?? "").toLowerCase().includes(q),
      )
    : posts;

  return (
    <div className="rss-stream-page">
      <div className="library-toolbar">
        <div className="row" style={{ gap: 8, alignItems: "center", flex: 1, flexWrap: "wrap" }}>
          <input
            type="search"
            className="library-search"
            placeholder={fr ? "Rechercher dans mes flux RSS…" : "Search posts from my RSS…"}
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
          {feeds.length > 1 && (
            <select
              value={filterFeedId ?? ""}
              onChange={(e) => setFilterFeedId(e.target.value ? Number(e.target.value) : null)}
              aria-label={fr ? "Filtrer par flux" : "Filter by feed"}
            >
              <option value="">{fr ? "Toutes les sources RSS" : "All RSS origins"}</option>
              {feeds.map((f) => (
                <option key={f.id} value={f.id}>
                  {f.title}
                </option>
              ))}
            </select>
          )}
        </div>

        <button type="button" className="secondary small" disabled={polling || feeds.length === 0} onClick={() => void checkAllNow()}>
          {polling ? (fr ? "Actualisation…" : "Checking feeds…") : fr ? "↻ Actualiser les flux" : "↻ Check feeds now"}
        </button>
      </div>

      {feeds.length === 0 ? (
        <div className="card" style={{ textAlign: "center", padding: "32px 20px" }}>
          <div style={{ color: "var(--violet)", marginBottom: 8 }}>
            <RssWaveIcon size={28} />
          </div>
          <h3 style={{ margin: "0 0 6px" }}>
            {fr ? "Aucun flux RSS suivi pour le moment" : "No RSS feeds subscribed yet"}
          </h3>
          <p className="muted" style={{ maxWidth: 460, margin: "0 auto 16px" }}>
            {fr
              ? "Ajoutez un blog, site d'actualité ou chaîne YouTube depuis le bouton « + Ajouter une source » ou dans un Projet."
              : "Subscribe to any blog, news site, or YouTube channel from “+ Add source” or inside a Project."}
          </p>
          <button type="button" onClick={onGoToLibrary}>
            {fr ? "Aller à la bibliothèque" : "Go to Library"}
          </button>
        </div>
      ) : loading ? (
        <p className="muted">
          <span className="spinner" aria-hidden /> {fr ? "Chargement des publications…" : "Loading RSS posts…"}
        </p>
      ) : filtered.length === 0 ? (
        <div className="card">
          <p className="muted" style={{ margin: 0 }}>
            {fr
              ? "Aucune nouvelle publication pour l'instant. Seuls les articles et vidéos publiés après votre abonnement apparaissent ici."
              : "No new posts yet. Only articles and videos published after you subscribed appear here."}
          </p>
        </div>
      ) : (
        <ul className="rss-stream-list">
          {filtered.map((post) => (
            <li key={post.id} className="rss-stream-item">
              <button type="button" className="rss-stream-btn" onClick={() => setActivePost(post)}>
                <div className="rss-stream-top">
                  <span className={post.feed_kind === "youtube" ? "rss-origin-pill yt" : "rss-origin-pill"}>
                    {post.feed_title}
                  </span>
                  <span className="rss-stream-date">{fmtDateTime(post.published_at)}</span>
                  {post.project_ids.map((pid) => {
                    const proj = projects.find((x) => x.id === pid);
                    return proj ? (
                      <span key={pid} className="project-chip">
                        {proj.name}
                      </span>
                    ) : null;
                  })}
                  {post.analysis_status === "done" && (
                    <span className="badge badge-done">{fr ? "Synthèse IA" : "AI Summary"}</span>
                  )}
                </div>
                <div className="rss-stream-title">{post.title}</div>
                {post.summary_excerpt && <div className="rss-stream-excerpt">{post.summary_excerpt}</div>}
              </button>
            </li>
          ))}
        </ul>
      )}

      {activePost && (
        <PostReaderOverlay
          postId={activePost.id}
          initialHeader={activePost}
          onClose={() => {
            setActivePost(null);
            void load();
          }}
          onError={onError}
        />
      )}
    </div>
  );
}
