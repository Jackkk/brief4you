import { useCallback, useEffect, useState, type FormEvent } from "react";
import Markdown from "react-markdown";
import { projectsApi, rssFeedsApi } from "../api";
import { useI18n } from "../i18n";
import type { Project, RssFeed, RssPostDetail, RssPostHeader } from "../types";
import ProjectPicker from "./ProjectPicker";

export const RssWaveIcon = ({ size = 16 }: { size?: number }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M4 11a9 9 0 0 1 9 9" />
    <path d="M4 4a16 16 0 0 1 16 16" />
    <circle cx={5} cy={19} r={1.5} fill="currentColor" />
  </svg>
);

export const InfoCircleIcon = ({ size = 15 }: { size?: number }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <circle cx={12} cy={12} r={10} />
    <line x1={12} y1={16} x2={12} y2={12} />
    <line x1={12} y1={8} x2={12.01} y2={8} />
  </svg>
);

const fmtDateTime = (iso: string, lang: string) =>
  new Date(iso).toLocaleString(lang, {
    month: "short",
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });

const fmtShortDay = (ymd: string, lang: string) => {
  const [y, m, d] = ymd.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d)).toLocaleDateString(lang, { weekday: "short", day: "numeric", timeZone: "UTC" });
};

/** `i` Info modal: shows 7-day items/day bar chart, weekly total, and main website URL. */
export function FeedInfoModal({ feed, onClose }: { feed: RssFeed; onClose: () => void }) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [copied, setCopied] = useState(false);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  const maxCount = Math.max(...feed.daily_counts.map((d) => d.count), 1);

  const copyFeedUrl = async () => {
    try {
      await navigator.clipboard.writeText(feed.feed_url);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    } catch {
      // ignore
    }
  };

  return (
    <div
      className="ui-modal-backdrop"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div className="ui-modal rss-info-modal" role="dialog" aria-modal="true" aria-labelledby="rss-info-title">
        <button type="button" className="ui-modal-close" aria-label={fr ? "Fermer" : "Close"} onClick={onClose}>
          ✕
        </button>

        <div className="rss-info-head">
          <span className={feed.kind === "youtube" ? "source-type-icon type-youtube" : "source-type-icon type-rss"}>
            <RssWaveIcon size={18} />
          </span>
          <div>
            <h2 id="rss-info-title" className="ui-modal-title" style={{ margin: 0 }}>
              {feed.title}
            </h2>
            <p className="muted small-text" style={{ margin: "2px 0 0" }}>
              {feed.kind === "youtube"
                ? fr ? "Flux RSS chaîne YouTube" : "YouTube channel RSS feed"
                : fr ? "Flux RSS / Atom" : "RSS / Atom feed"}
            </p>
          </div>
        </div>

        <div className="rss-info-links">
          {feed.site_url && (
            <div className="rss-info-link-row">
              <span className="muted small-text">{fr ? "Site principal :" : "Main website:"}</span>
              <a href={feed.site_url} target="_blank" rel="noreferrer" className="rss-site-link">
                {feed.site_url} ↗
              </a>
            </div>
          )}
          <div className="rss-info-link-row">
            <span className="muted small-text">{fr ? "Adresse du flux :" : "Feed XML URL:"}</span>
            <div className="rss-url-copy-box">
              <code>{feed.feed_url}</code>
              <button type="button" className="secondary small" onClick={() => void copyFeedUrl()}>
                {copied ? (fr ? "Copié ✓" : "Copied ✓") : fr ? "Copier" : "Copy"}
              </button>
            </div>
          </div>
        </div>

        <div className="rss-activity-box">
          <div className="rss-activity-head">
            <strong>{fr ? "Activité sur les 7 derniers jours" : "Activity over the last 7 days"}</strong>
            <span className="badge">
              {feed.week_total} {fr ? "publications / 7j" : "items / 7d"}
            </span>
          </div>

          <div className="rss-bars-grid" role="img" aria-label={fr ? "Articles par jour" : "Items per day"}>
            {feed.daily_counts.map((day) => {
              const pct = day.count > 0 ? Math.max(12, Math.round((day.count / maxCount) * 100)) : 4;
              return (
                <div key={day.date} className="rss-bar-col">
                  <span className="rss-bar-num">{day.count}</span>
                  <div className="rss-bar-track">
                    <div
                      className={day.count > 0 ? "rss-bar-fill active" : "rss-bar-fill"}
                      style={{ height: `${pct}%` }}
                    />
                  </div>
                  <span className="rss-bar-day">{fmtShortDay(day.date, lang)}</span>
                </div>
              );
            })}
          </div>

          <div className="rss-info-stats muted small-text">
            <span>
              {fr ? "Articles collectés en base :" : "Collected posts in library:"} <strong>{feed.post_count}</strong>
            </span>
            {feed.last_checked_at && (
              <span>
                {fr ? "Dernière vérif. :" : "Last checked:"} {fmtDateTime(feed.last_checked_at, lang)}
              </span>
            )}
          </div>
          {feed.last_error && <p className="error small-text">{feed.last_error}</p>}
        </div>

        <div className="ui-modal-actions">
          <button type="button" onClick={onClose}>
            {fr ? "Fermer" : "Close"}
          </button>
        </div>
      </div>
    </div>
  );
}

/** Reader overlay for a single RSS post (content, YouTube embed if video, on-demand AI summary, close button). */
export function PostReaderOverlay({
  postId,
  initialHeader,
  onClose,
  onError,
}: {
  postId: number;
  initialHeader?: RssPostHeader;
  onClose: () => void;
  onError: (err: unknown) => void;
}) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [post, setPost] = useState<RssPostDetail | null>(null);
  const [loading, setLoading] = useState(true);
  const [summarizing, setSummarizing] = useState(false);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    rssFeedsApi
      .getPost(postId)
      .then((detail) => {
        if (!cancelled) setPost(detail);
      })
      .catch((err) => {
        if (!cancelled) onError(err);
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [postId, onError]);

  const summarize = async () => {
    setSummarizing(true);
    try {
      const updated = await rssFeedsApi.summarizePost(postId);
      setPost(updated);
    } catch (err) {
      onError(err);
    } finally {
      setSummarizing(false);
    }
  };

  const title = post?.title ?? initialHeader?.title ?? "";
  const feedTitle = post?.feed_title ?? initialHeader?.feed_title ?? "";
  const pubAt = post?.published_at ?? initialHeader?.published_at;
  const url = post?.url ?? initialHeader?.url;
  const videoId = post?.video_id ?? initialHeader?.video_id;

  return (
    <div
      className="ui-modal-backdrop"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div className="ui-modal media-overlay-modal rss-reader-modal" role="dialog" aria-modal="true">
        <div className="rss-overlay-topbar">
          <div className="rss-reader-origin">
            <span className="rss-origin-pill">{feedTitle}</span>
            {pubAt && <span className="muted small-text">{fmtDateTime(pubAt, lang)}</span>}
          </div>
          <div className="row" style={{ gap: 8 }}>
            {url && (
              <a href={url} target="_blank" rel="noreferrer" className="secondary small btn-link-inline">
                {fr ? "Ouvrir l'original ↗" : "Open original ↗"}
              </a>
            )}
            <button type="button" className="secondary small" onClick={onClose}>
              {fr ? "Fermer ✕" : "Close ✕"}
            </button>
          </div>
        </div>

        <h2 className="rss-reader-title">{title}</h2>

        {videoId && (
          <div className="rss-video-frame">
            <iframe
              title={title}
              src={`https://www.youtube.com/embed/${encodeURIComponent(videoId)}`}
              allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture"
              allowFullScreen
            />
          </div>
        )}

        {loading ? (
          <p className="muted">
            <span className="spinner" aria-hidden /> {fr ? "Chargement du contenu…" : "Loading post content…"}
          </p>
        ) : post ? (
          <>
            <div className="rss-ai-box">
              <div className="rss-ai-head">
                <strong>✨ {fr ? "Synthèse IA" : "AI Summary"}</strong>
                {(!post.analysis || post.analysis.sections.length === 0) && (
                  <button type="button" className="small" disabled={summarizing} onClick={() => void summarize()}>
                    {summarizing
                      ? fr ? "Analyse en cours…" : "Summarizing…"
                      : fr ? "Générer la synthèse IA" : "Generate AI summary"}
                  </button>
                )}
              </div>
              {post.analysis && post.analysis.sections.length > 0 ? (
                <div className="rss-ai-sections">
                  {post.analysis.sections.map((sec, i) => (
                    <div key={i} className="analysis-section">
                      <h4>{sec.title}</h4>
                      <Markdown>{sec.content}</Markdown>
                    </div>
                  ))}
                </div>
              ) : post.analysis_error ? (
                <p className="error small-text">{post.analysis_error}</p>
              ) : (
                <p className="muted small-text" style={{ margin: 0 }}>
                  {fr
                    ? "Mode à la demande : cliquez pour résumer cet article avec Gemini."
                    : "On-demand mode: click to generate an AI summary for this post."}
                </p>
              )}
            </div>

            <div className="rss-reader-content">
              {post.content_text ? (
                post.content_text
                  .split(/\n{2,}/)
                  .filter((p) => p.trim())
                  .map((para, idx) => <p key={idx}>{para}</p>)
              ) : (
                <p className="muted">
                  {fr
                    ? "Aucun texte complet extrait pour cette publication. Consultez l'article original ci-dessus."
                    : "No full text was included in the feed for this item. Open the original link above."}
                </p>
              )}
            </div>
          </>
        ) : null}
      </div>
    </div>
  );
}

/** Feed Posts overlay opened when clicking an RSS feed in the Catalog or a Project. */
export function FeedPostsOverlay({
  feed,
  onClose,
  onFeedPolled,
  onError,
}: {
  feed: RssFeed;
  onClose: () => void;
  onFeedPolled?: () => Promise<unknown> | void;
  onError: (err: unknown) => void;
}) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [posts, setPosts] = useState<RssPostHeader[]>([]);
  const [loading, setLoading] = useState(true);
  const [polling, setPolling] = useState(false);
  const [readingPost, setReadingPost] = useState<RssPostHeader | null>(null);

  const loadPosts = useCallback(async () => {
    setLoading(true);
    try {
      setPosts(await rssFeedsApi.listPosts({ feedId: feed.id, limit: 100 }));
    } catch (err) {
      onError(err);
    } finally {
      setLoading(false);
    }
  }, [feed.id, onError]);

  useEffect(() => {
    void loadPosts();
  }, [loadPosts]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape" && !readingPost) onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose, readingPost]);

  const checkNow = async () => {
    setPolling(true);
    try {
      await rssFeedsApi.pollOne(feed.id);
      await loadPosts();
      await onFeedPolled?.();
    } catch (err) {
      onError(err);
    } finally {
      setPolling(false);
    }
  };

  if (readingPost) {
    return (
      <PostReaderOverlay
        postId={readingPost.id}
        initialHeader={readingPost}
        onClose={() => {
          setReadingPost(null);
          void loadPosts();
        }}
        onError={onError}
      />
    );
  }

  return (
    <div
      className="ui-modal-backdrop"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div className="ui-modal media-overlay-modal rss-feed-posts-modal" role="dialog" aria-modal="true">
        <div className="rss-overlay-topbar">
          <div className="rss-info-head">
            <span className={feed.kind === "youtube" ? "source-type-icon type-youtube" : "source-type-icon type-rss"}>
              <RssWaveIcon size={17} />
            </span>
            <div>
              <h2 className="ui-modal-title" style={{ margin: 0 }}>{feed.title}</h2>
              {feed.site_url && (
                <a href={feed.site_url} target="_blank" rel="noreferrer" className="muted small-text">
                  {feed.site_url} ↗
                </a>
              )}
            </div>
          </div>
          <div className="row" style={{ gap: 8 }}>
            <button type="button" className="secondary small" disabled={polling} onClick={() => void checkNow()}>
              {polling ? (fr ? "Vérification…" : "Checking…") : fr ? "Vérifier maintenant" : "Check for new posts"}
            </button>
            <button type="button" className="small" onClick={onClose}>
              {fr ? "Fermer ✕" : "Close ✕"}
            </button>
          </div>
        </div>

        {loading ? (
          <p className="muted">
            <span className="spinner" aria-hidden /> {fr ? "Chargement…" : "Loading posts…"}
          </p>
        ) : posts.length === 0 ? (
          <div className="rss-empty-box">
            <p className="muted" style={{ margin: 0 }}>
              {fr
                ? "Aucun nouvel article collecté depuis votre abonnement. Seules les nouvelles publications apparaîtront ici."
                : "No new posts collected since you subscribed. Only new posts published from now on will appear here."}
            </p>
          </div>
        ) : (
          <ul className="rss-post-list">
            {posts.map((post) => (
              <li key={post.id} className="rss-post-card">
                <button type="button" className="rss-post-row-btn" onClick={() => setReadingPost(post)}>
                  <div className="rss-post-meta">
                    <span>{fmtDateTime(post.published_at, lang)}</span>
                    {post.analysis_status === "done" && (
                      <span className="badge badge-done">{fr ? "Synthèse IA" : "AI Summary"}</span>
                    )}
                    {post.word_count > 0 && (
                      <span className="muted">{post.word_count} {fr ? "mots" : "words"}</span>
                    )}
                  </div>
                  <div className="rss-post-title">{post.title}</div>
                  {post.summary_excerpt && <div className="rss-post-excerpt">{post.summary_excerpt}</div>}
                </button>
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}

/** Reusable RSS Feeds CRUD block used inside both the Catalog and Project Detail views. */
export function RssFeedSection({
  feeds,
  projects,
  projectId,
  showQuickAdd = false,
  onChanged,
  onProjectCreated,
  onError,
}: {
  feeds: RssFeed[];
  projects: Project[];
  projectId?: number;
  showQuickAdd?: boolean;
  onChanged: () => Promise<unknown> | void;
  onProjectCreated?: (project: Project) => void;
  onError: (err: unknown) => void;
}) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [infoFeed, setInfoFeed] = useState<RssFeed | null>(null);
  const [openFeed, setOpenFeed] = useState<RssFeed | null>(null);
  const [editing, setEditing] = useState<RssFeed | null>(null);
  const [editTitle, setEditTitle] = useState("");
  const [editPriority, setEditPriority] = useState(2);
  const [editProjects, setEditProjects] = useState<number[]>([]);
  const [editEnabled, setEditEnabled] = useState(true);
  const [saving, setSaving] = useState(false);

  const [newUrl, setNewUrl] = useState("");
  const [adding, setAdding] = useState(false);
  const [pollingId, setPollingId] = useState<number | null>(null);

  const startEdit = (feed: RssFeed) => {
    setEditing(feed);
    setEditTitle(feed.title);
    setEditPriority(feed.priority_weight);
    setEditProjects(feed.project_ids);
    setEditEnabled(feed.enabled);
  };

  const saveEdit = async (e: FormEvent) => {
    e.preventDefault();
    if (!editing) return;
    setSaving(true);
    try {
      await rssFeedsApi.update(editing.id, {
        title: editTitle.trim() || editing.title,
        priority_weight: editPriority,
        project_ids: editProjects,
        enabled: editEnabled,
      });
      setEditing(null);
      await onChanged();
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  const removeFeed = async (feed: RssFeed) => {
    const msg = fr
      ? `Supprimer l'abonnement RSS « ${feed.title} » et ses articles collectés ?`
      : `Delete RSS subscription “${feed.title}” and its collected posts?`;
    if (!confirm(msg)) return;
    try {
      await rssFeedsApi.remove(feed.id);
      await onChanged();
    } catch (err) {
      onError(err);
    }
  };

  const detachFromProject = async (feed: RssFeed) => {
    if (projectId == null) return;
    try {
      await rssFeedsApi.update(feed.id, {
        project_ids: feed.project_ids.filter((id) => id !== projectId),
      });
      await onChanged();
    } catch (err) {
      onError(err);
    }
  };

  const quickAdd = async (e: FormEvent) => {
    e.preventDefault();
    if (!newUrl.trim()) return;
    setAdding(true);
    try {
      await rssFeedsApi.create({
        url: newUrl.trim(),
        project_ids: projectId != null ? [projectId] : [],
      });
      setNewUrl("");
      await onChanged();
    } catch (err) {
      onError(err);
    } finally {
      setAdding(false);
    }
  };

  const pollOne = async (feed: RssFeed) => {
    setPollingId(feed.id);
    try {
      await rssFeedsApi.pollOne(feed.id);
      await onChanged();
    } catch (err) {
      onError(err);
    } finally {
      setPollingId(null);
    }
  };

  const priorityLabel = (w: number) =>
    w >= 3 ? (fr ? "Priorité haute" : "High priority") : w <= 1 ? (fr ? "Priorité basse" : "Low priority") : null;

  if (!showQuickAdd && feeds.length === 0) return null;

  return (
    <section className="rss-feeds-section">
      <div className="rss-section-head">
        <div className="row" style={{ gap: 8, alignItems: "center" }}>
          <span className="source-type-icon type-rss">
            <RssWaveIcon size={16} />
          </span>
          <h3 style={{ margin: 0, fontSize: "1rem" }}>
            {fr ? "Flux RSS & chaînes suivies" : "Subscribed RSS Feeds & Channels"} ({feeds.length})
          </h3>
        </div>
      </div>

      {showQuickAdd && (
        <form className="row rss-quick-add" onSubmit={(e) => void quickAdd(e)}>
          <input
            type="text"
            placeholder={
              fr
                ? "Collez l'URL d'un site, blog, flux RSS ou chaîne YouTube (@chaine)…"
                : "Paste a website, blog, RSS URL, or YouTube channel (@handle)…"
            }
            value={newUrl}
            disabled={adding}
            onChange={(e) => setNewUrl(e.target.value)}
          />
          <button type="submit" className="small" disabled={adding || !newUrl.trim()}>
            {adding ? (fr ? "Recherche…" : "Discovering…") : fr ? "+ Ajouter flux RSS" : "+ Add RSS feed"}
          </button>
        </form>
      )}

      {feeds.length > 0 && (
        <ul className="link-list rss-feed-list">
          {feeds.map((feed) => {
            const pLabel = priorityLabel(feed.priority_weight);
            return (
              <li key={feed.id} className={`link-item rss-feed-item${!feed.enabled ? " muted" : ""}`}>
                <div className="link-main">
                  <span
                    className={feed.kind === "youtube" ? "source-type-icon type-youtube" : "source-type-icon type-rss"}
                    title={feed.kind === "youtube" ? "YouTube RSS" : "RSS"}
                  >
                    <RssWaveIcon size={16} />
                  </span>

                  <div className="link-info">
                    <div className="row" style={{ gap: 8, alignItems: "center", flexWrap: "wrap" }}>
                      <button
                        type="button"
                        className="link-button link-title"
                        onClick={() => setOpenFeed(feed)}
                      >
                        {feed.title}
                      </button>
                      <span className="badge">
                        {feed.post_count} {fr ? "nouveaux" : "posts"}
                      </span>
                      {!feed.enabled && <span className="badge badge-warn">{fr ? "En pause" : "Paused"}</span>}
                      {pLabel && <span className="badge">{pLabel}</span>}
                    </div>

                    {projectId == null && feed.project_ids.length > 0 && (
                      <div className="project-chips" style={{ marginTop: 4 }}>
                        {feed.project_ids.map((pid) => {
                          const p = projects.find((x) => x.id === pid);
                          return p ? (
                            <span key={pid} className="project-chip">
                              {p.name}
                            </span>
                          ) : null;
                        })}
                      </div>
                    )}
                    {feed.last_error && <div className="error small-text">{feed.last_error}</div>}
                  </div>

                  <div className="link-actions">
                    <button
                      type="button"
                      className="icon-action-btn"
                      title={fr ? "Infos & activité sur 7 jours" : "Feed info & 7-day activity"}
                      aria-label={fr ? "Infos sur le flux" : "Feed info"}
                      onClick={() => setInfoFeed(feed)}
                    >
                      <InfoCircleIcon size={16} />
                    </button>
                    <button
                      type="button"
                      className={pollingId === feed.id ? "icon-action-btn spinning" : "icon-action-btn"}
                      title={fr ? "Vérifier les nouveaux articles" : "Check for new posts"}
                      aria-label={fr ? "Rafraîchir le flux" : "Refresh feed"}
                      disabled={pollingId === feed.id}
                      onClick={() => void pollOne(feed)}
                    >
                      ↻
                    </button>
                    <button
                      type="button"
                      className="icon-action-btn"
                      title={fr ? "Modifier" : "Edit feed"}
                      aria-label={fr ? "Modifier" : "Edit feed"}
                      onClick={() => startEdit(feed)}
                    >
                      ✎
                    </button>
                    {projectId != null && (
                      <button
                        type="button"
                        className="secondary small"
                        onClick={() => void detachFromProject(feed)}
                      >
                        {fr ? "Retirer" : "Detach"}
                      </button>
                    )}
                    <button
                      type="button"
                      className="icon-action-btn danger"
                      title={fr ? "Supprimer" : "Delete feed"}
                      aria-label={fr ? "Supprimer" : "Delete feed"}
                      onClick={() => void removeFeed(feed)}
                    >
                      🗑
                    </button>
                  </div>
                </div>
              </li>
            );
          })}
        </ul>
      )}

      {infoFeed && <FeedInfoModal feed={infoFeed} onClose={() => setInfoFeed(null)} />}
      {openFeed && (
        <FeedPostsOverlay
          feed={openFeed}
          onClose={() => setOpenFeed(null)}
          onFeedPolled={onChanged}
          onError={onError}
        />
      )}

      {editing && (
        <div
          className="ui-modal-backdrop"
          onClick={(e) => {
            if (e.target === e.currentTarget && !saving) setEditing(null);
          }}
        >
          <div className="ui-modal" role="dialog" aria-modal="true">
            <h2 className="ui-modal-title">{fr ? "Modifier le flux RSS" : "Edit RSS feed"}</h2>
            <form onSubmit={(e) => void saveEdit(e)} className="add-source-form">
              <label className="field-label">
                <span>{fr ? "Titre" : "Title"}</span>
                <input
                  type="text"
                  value={editTitle}
                  onChange={(e) => setEditTitle(e.target.value)}
                  required
                />
              </label>

              <label className="field-label">
                <span>{fr ? "Priorité pour les podcasts planifiés" : "Priority for scheduled podcasts"}</span>
                <select value={editPriority} onChange={(e) => setEditPriority(Number(e.target.value))}>
                  <option value={1}>{fr ? "Basse" : "Low"}</option>
                  <option value={2}>{fr ? "Normale" : "Normal"}</option>
                  <option value={3}>{fr ? "Haute" : "High"}</option>
                </select>
              </label>

              <label className="checkbox-inline">
                <input
                  type="checkbox"
                  checked={editEnabled}
                  onChange={(e) => setEditEnabled(e.target.checked)}
                />
                <span>{fr ? "Collecter automatiquement les nouveaux articles" : "Automatically collect new posts"}</span>
              </label>

              {projects.length > 0 && (
                <ProjectPicker
                  projects={projects}
                  selected={editProjects}
                  onChange={setEditProjects}
                  label={fr ? "Projets connectés" : "Connected projects"}
                />
              )}
              {onProjectCreated && (
                <InlineCreateProject
                  onCreated={(proj) => {
                    onProjectCreated(proj);
                    setEditProjects((prev) => [...prev, proj.id]);
                  }}
                  onError={onError}
                />
              )}

              <div className="ui-modal-actions">
                <button type="button" className="secondary" onClick={() => setEditing(null)} disabled={saving}>
                  {fr ? "Annuler" : "Cancel"}
                </button>
                <button type="submit" disabled={saving}>
                  {saving ? (fr ? "Enregistrement…" : "Saving…") : fr ? "Enregistrer" : "Save"}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </section>
  );
}

function InlineCreateProject({
  onCreated,
  onError,
}: {
  onCreated: (project: Project) => void;
  onError: (err: unknown) => void;
}) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [open, setOpen] = useState(false);
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);

  if (!open) {
    return (
      <button type="button" className="inline-link-btn" onClick={() => setOpen(true)}>
        + {fr ? "Créer un projet" : "New project"}
      </button>
    );
  }

  const create = async () => {
    if (!name.trim()) return;
    setBusy(true);
    try {
      const p = await projectsApi.create(name.trim());
      onCreated(p);
      setName("");
      setOpen(false);
    } catch (err) {
      onError(err);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="inline-new-project">
      <input
        type="text"
        value={name}
        placeholder={fr ? "Nom du projet" : "Project name"}
        onChange={(e) => setName(e.target.value)}
      />
      <button type="button" className="small" disabled={busy || !name.trim()} onClick={() => void create()}>
        {fr ? "Créer" : "Create"}
      </button>
    </div>
  );
}
