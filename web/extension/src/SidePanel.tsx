import { useCallback, useEffect, useRef, useState } from "react";
import { ApiError, authApi, extensionSettingsApi, linksApi, podcastQueueApi, projectsApi, rssFeedsApi } from "../../src/api";
import { connectEvents, type SyncDomain } from "../../src/events";
import { useI18n } from "../../src/i18n";
import type { ExtensionSettings, Link, Me, PodcastQueue, Project, RssFeed } from "../../src/types";
import { isYouTubeChannelUrl } from "../../src/types";
import { AboutModal } from "../../src/components/AboutModal";
import { VersionLine } from "../../src/components/LegalPage";
import ItemView, { analyzeLabel, PdfImport, PendingActions, processingMessage } from "./ItemView";
import { signIn, signOut } from "./auth";
import { type ExtMessage, busyIds, errorText, isBusyChange, isSignedIn, pageKind, webAppUrl, youtubeVideoId } from "./session";

interface TabInfo {
  id: number;
  url?: string;
  title?: string;
}

/** The side panel: follows the tab shown in this window and adapts (signed out, video, PDF, other page). */
export default function SidePanel() {
  const { t, lang, setLang } = useI18n();
  const [signedIn, setSignedIn] = useState(isSignedIn());
  const [me, setMe] = useState<Me | null>(null);
  const [tab, setTab] = useState<TabInfo | null>(null);
  const [projects, setProjects] = useState<Project[]>([]);
  const [queue, setQueue] = useState<PodcastQueue | null>(null);
  const [settings, setSettings] = useState<ExtensionSettings | null>(null);
  const [recentKey, setRecentKey] = useState(0);
  const [itemRefreshKey, setItemRefreshKey] = useState(0);
  const [error, setError] = useState<string | null>(null);
  const [signingIn, setSigningIn] = useState(false);
  const [userMenuOpen, setUserMenuOpen] = useState(false);
  const [aboutOpen, setAboutOpen] = useState(false);
  const userMenuRef = useRef<HTMLDivElement | null>(null);
  const lastCatchUpRef = useRef<number>(0);

  useEffect(() => {
    if (!userMenuOpen) return;
    const onPointerDown = (e: MouseEvent) => {
      if (userMenuRef.current && !userMenuRef.current.contains(e.target as Node)) {
        setUserMenuOpen(false);
      }
    };
    document.addEventListener("mousedown", onPointerDown);
    return () => document.removeEventListener("mousedown", onPointerDown);
  }, [userMenuOpen]);

  // Follow the active tab of the window this panel belongs to.
  useEffect(() => {
    let windowId: number | undefined;
    const read = async () => {
      windowId ??= (await chrome.windows.getCurrent()).id;
      const [active] = await chrome.tabs.query({ active: true, windowId });
      if (active?.id === undefined) return;
      const id = active.id;
      setTab((current) => (current?.id === id && current.url === active.url ? current : { id, url: active.url, title: active.title }));
    };
    const onActivated = (info: chrome.tabs.OnActivatedInfo) => {
      if (info.windowId === windowId) void read();
    };
    const onUpdated = (_id: number, change: chrome.tabs.OnUpdatedInfo, updated: chrome.tabs.Tab) => {
      if (updated.active && updated.windowId === windowId && (change.url || change.status === "complete")) void read();
    };
    void read();
    chrome.tabs.onActivated.addListener(onActivated);
    chrome.tabs.onUpdated.addListener(onUpdated);
    return () => {
      chrome.tabs.onActivated.removeListener(onActivated);
      chrome.tabs.onUpdated.removeListener(onUpdated);
    };
  }, []);

  // Signed in or out in another extension page (or the token was revoked).
  useEffect(() => {
    const onChange = () => setSignedIn(isSignedIn());
    chrome.storage.onChanged.addListener(onChange);
    return () => chrome.storage.onChanged.removeListener(onChange);
  }, []);

  // Something was added from the right-click menu or the button under a YouTube video.
  useEffect(() => {
    const onMessage = (message: ExtMessage) => {
      if (message.type === "brief4you:saved") setRecentKey((k) => k + 1);
    };
    chrome.runtime.onMessage.addListener(onMessage);
    return () => chrome.runtime.onMessage.removeListener(onMessage);
  }, []);

  useEffect(() => {
    if (!signedIn) {
      setMe(null);
      return;
    }
    authApi
      .me()
      .then((user) => {
        setMe(user);
        setLang(user.language); // the profile language, like the web app and the analyses
      })
      .catch((err) => {
        if (err instanceof ApiError && err.status === 401) void signOut().then(() => setSignedIn(false));
        else setError(errorText(err));
      });
    projectsApi.list().then(setProjects).catch(() => undefined);
    podcastQueueApi.get().then(setQueue).catch(() => undefined);
    extensionSettingsApi.get().then(setSettings).catch(() => undefined);
  }, [signedIn, setLang]);

  // Live SSE sync while the side panel is open & visible (auto-pauses when hidden or idle).
  useEffect(() => {
    if (!signedIn) return;
    const syncDomains = (domains: SyncDomain[]) => {
      for (const d of domains) {
        if (d === "projects") {
          projectsApi.list().then(setProjects).catch(() => undefined);
        } else if (d === "queue") {
          podcastQueueApi.get().then(setQueue).catch(() => undefined);
        } else if (d === "links") {
          setRecentKey((k) => k + 1);
          setItemRefreshKey((k) => k + 1);
        } else if (d === "me") {
          authApi.me().then((u) => {
            setMe(u);
            setLang(u.language);
          }).catch(() => undefined);
        }
      }
    };
    return connectEvents({
      onDomains: syncDomains,
      onUnauthorized: () => void signOut().then(() => setSignedIn(false)),
      onReconnect: () => {
        const now = Date.now();
        if (now - lastCatchUpRef.current < 10_000) return;
        lastCatchUpRef.current = now;
        syncDomains(["projects", "queue", "links"]);
      },
    });
  }, [signedIn, setLang]);

  const startSignIn = async () => {
    setSigningIn(true);
    setError(null);
    try {
      await signIn();
      setSignedIn(true);
    } catch {
      setError(t("extSignInFailed"));
    } finally {
      setSigningIn(false);
    }
  };

  const refreshRecent = useCallback(() => setRecentKey((k) => k + 1), []);

  return (
    <div className="ext">
      <header className="ext-header">
        <img
          className="ext-brand-wordmark"
          src="logo-wordmark-white.png"
          alt="Brief4you"
          height={24}
        />
        {signedIn && (
          <div className="ext-user-menu" ref={userMenuRef}>
            <button
              type="button"
              className="ext-header-avatar"
              aria-haspopup="menu"
              aria-expanded={userMenuOpen}
              aria-label={me?.email || t("tabProfile")}
              onClick={() => setUserMenuOpen((open) => !open)}
            >
              {(me?.name || me?.email || "?").trim().charAt(0).toUpperCase()}
            </button>
            {userMenuOpen && (
              <div className="ext-user-dropdown" role="menu">
                {(me?.name || me?.email) && (
                  <>
                    <div className="ext-user-dropdown-head">
                      {me?.name && <div className="ext-user-dropdown-name">{me.name}</div>}
                      {me?.email && <div className="ext-user-dropdown-email">{me.email}</div>}
                    </div>
                    <div className="ext-user-dropdown-sep" />
                  </>
                )}
                <button
                  type="button"
                  className="ext-user-dropdown-item"
                  role="menuitem"
                  onClick={() => {
                    setUserMenuOpen(false);
                    setAboutOpen(true);
                  }}
                >
                  {lang === "fr" ? "À propos" : "About"}
                </button>
                <button
                  type="button"
                  className="ext-user-dropdown-item danger"
                  role="menuitem"
                  onClick={() => {
                    setUserMenuOpen(false);
                    void signOut().then(() => setSignedIn(false));
                  }}
                >
                  {t("signOut")}
                </button>
              </div>
            )}
          </div>
        )}
      </header>

      {!signedIn ? (
        <main className="ext-main ext-signed-out">
          <img src="icons/icon128.png" alt="" width={88} height={88} />
          <p className="ext-tagline">{t("extTagline")}</p>
          <button onClick={() => void startSignIn()} disabled={signingIn}>
            {signingIn ? t("signingIn") : t("extSignIn")}
          </button>
          {error && <p className="error" role="alert">{error}</p>}
        </main>
      ) : !me || !tab ? (
        <main className="ext-main">
          {error ? <p className="error" role="alert">{error}</p> : <p className="muted">{t("extLoadingPage")}</p>}
        </main>
      ) : (
        <main className="ext-main">
          <Page
            key={pageKey(tab.url)}
            tab={tab}
            me={me}
            projects={projects}
            onProjectsChange={setProjects}
            queue={queue}
            onQueueChange={setQueue}
            settings={settings}
            refreshKey={itemRefreshKey}
            onSaved={refreshRecent}
          />
        </main>
      )}

      {signedIn && me && <Recent refreshKey={recentKey} />}
      {signedIn && me && (
        <nav className="ext-quick-nav" aria-label="Brief4you">
          <a href={webAppUrl("page=links")} target="_blank" rel="noreferrer" data-tip={lang === "fr" ? "Ouvrir la bibliothèque" : "Open Library"}>
            {lang === "fr" ? "Bibliothèque" : "Library"}
          </a>
          <span aria-hidden="true">·</span>
          <a href={webAppUrl("page=rss")} target="_blank" rel="noreferrer" data-tip={lang === "fr" ? "Ouvrir vos flux" : "Open Feeds"}>
            {lang === "fr" ? "Flux" : "Feeds"}
          </a>
          <span aria-hidden="true">·</span>
          <a href={webAppUrl("page=podcasts")} target="_blank" rel="noreferrer" className="pod-link" data-tip={lang === "fr" ? "Ouvrir vos podcasts" : "Open Podcasts"}>
            {lang === "fr" ? "Podcasts" : "Podcasts"}
          </a>
        </nav>
      )}
      <footer className="ext-version">
        <VersionLine clientLabel={t("extVersion")} showReload={false} />
      </footer>
      <AboutModal
        open={aboutOpen}
        onClose={() => setAboutOpen(false)}
        logoSrc="logo-wordmark-violet.png"
        platformLabel={t("extVersion")}
      />
    </div>
  );
}

// The same video under another URL (time, playlist…) is the same page; anything else is a new one.
const pageKey = (url?: string) => (url && youtubeVideoId(url)) || url || "none";

interface PageProps {
  tab: TabInfo;
  me: Me;
  projects: Project[];
  onProjectsChange: (projects: Project[]) => void;
  queue: PodcastQueue | null;
  onQueueChange: (queue: PodcastQueue) => void;
  settings: ExtensionSettings | null;
  refreshKey?: number;
  onSaved: () => void;
}

function Page({ tab, ...props }: PageProps) {
  const { t, lang } = useI18n();
  const [imported, setImported] = useState<Link | null>(null);
  const [savingWeb, setSavingWeb] = useState(false);
  const [webError, setWebError] = useState<string | null>(null);
  const [webProjectIds, setWebProjectIds] = useState<number[]>([]);
  const [webInQueue, setWebInQueue] = useState(false);
  const [subscribingRss, setSubscribingRss] = useState(false);
  const [subscribedFeed, setSubscribedFeed] = useState<RssFeed | null>(null);
  const [rssProjectIds, setRssProjectIds] = useState<number[]>([]);
  const [newProjName, setNewProjName] = useState("");
  const kind = pageKind(tab.url);
  const isYtChannel = Boolean(tab.url && isYouTubeChannelUrl(tab.url));

  if ((kind === "youtube" && !isYtChannel) || kind === "pdf") return <ItemView {...props} tabId={tab.id} url={tab.url} />;
  if (imported) return <ItemView {...props} tabId={tab.id} initial={imported} />;

  const isWebPage = Boolean(tab.url && /^https?:\/\//i.test(tab.url) && kind !== "browser");

  const subscribeRssFromTab = async () => {
    if (!tab.url) return;
    setSubscribingRss(true);
    setWebError(null);
    try {
      const feed = await rssFeedsApi.create({
        url: tab.url,
        title: null,
        project_ids: rssProjectIds,
      });
      setSubscribedFeed(feed);
      props.onSaved();
    } catch (err) {
      setWebError(errorText(err));
    } finally {
      setSubscribingRss(false);
    }
  };

  const createInlineProject = async () => {
    const name = newProjName.trim();
    if (!name) return;
    try {
      const created = await projectsApi.create(name);
      props.onProjectsChange([...props.projects, created]);
      setRssProjectIds((prev) => [...prev, created.id]);
      setNewProjName("");
    } catch (err) {
      setWebError(errorText(err));
    }
  };

  const saveAndSummarizeWeb = async () => {
    if (!tab.url) return;
    setSavingWeb(true);
    setWebError(null);
    try {
      const saved = await linksApi.create({ url: tab.url, title: tab.title || null, project_ids: webProjectIds });
      if (webInQueue) {
        const q = await podcastQueueApi.add([saved.id]).catch(() => null);
        if (q) props.onQueueChange(q);
      }
      let finalLink = saved;
      if (saved.analysis_status !== "done") {
        finalLink = await linksApi.analyze(saved.id);
      }
      setImported(finalLink);
      props.onSaved();
    } catch (err) {
      setWebError(errorText(err));
    } finally {
      setSavingWeb(false);
    }
  };

  const rssCard = (
    <div className="ext-rss-card">
      <div className="ext-rss-title">
        {isYtChannel
          ? lang === "fr" ? "Chaîne YouTube détectée (Flux)" : "YouTube Channel detected (Feed)"
          : lang === "fr" ? "Suivre le flux de ce site" : "Follow this site's feed"}
      </div>
      {props.projects.length > 0 && (
        <div className="ext-rss-projects">
          {props.projects.map((p) => (
            <label key={p.id} className="ext-rss-check">
              <input
                type="checkbox"
                checked={rssProjectIds.includes(p.id)}
                onChange={() =>
                  setRssProjectIds((prev) =>
                    prev.includes(p.id) ? prev.filter((x) => x !== p.id) : [...prev, p.id],
                  )
                }
              />
              <span>{p.name}</span>
            </label>
          ))}
        </div>
      )}
      <div className="ext-new-project">
        <input
          type="text"
          placeholder={lang === "fr" ? "+ Nouveau projet" : "+ New project"}
          value={newProjName}
          onChange={(e) => setNewProjName(e.target.value)}
        />
        {newProjName.trim() && (
          <button type="button" className="secondary small" onClick={() => void createInlineProject()}>
            {lang === "fr" ? "Créer" : "Add"}
          </button>
        )}
      </div>
      {subscribedFeed ? (
        <p className="ext-rss-ok small-text">
          ✓ {lang === "fr" ? `Abonné à « ${subscribedFeed.title} »` : `Subscribed to “${subscribedFeed.title}”`}
        </p>
      ) : (
        <button
          type="button"
          className={isYtChannel ? "" : "secondary small"}
          data-tip={lang === "fr" ? "Recevoir uniquement les nouveaux contenus" : "Collect only new posts from this feed"}
          disabled={subscribingRss || savingWeb}
          onClick={() => void subscribeRssFromTab()}
        >
          {subscribingRss
            ? lang === "fr" ? "Recherche du flux…" : "Discovering feed…"
            : isYtChannel
              ? lang === "fr" ? "Suivre cette chaîne" : "Follow channel feed"
              : lang === "fr" ? "Suivre ce flux" : "Follow feed"}
        </button>
      )}
    </div>
  );

  return (
    <section className="ext-other">
      {isWebPage && (
        <div className="ext-page-card">
          <div className="ext-page-eyebrow">
            {isYtChannel
              ? lang === "fr" ? "CHAÎNE YOUTUBE" : "YOUTUBE CHANNEL"
              : lang === "fr" ? "PAGE WEB" : "ARTICLE / WEBPAGE"}
          </div>
          <p className="ext-page-title">{tab.title || tab.url}</p>
          {isYtChannel ? (
            rssCard
          ) : (
            <>
              <button
                type="button"
                className="ext-analyze-btn"
                data-tip={lang === "fr" ? "Enregistrer et générer un résumé structuré" : "Save this page and create a structured brief"}
                onClick={() => void saveAndSummarizeWeb()}
                disabled={savingWeb || subscribingRss}
              >
                {savingWeb ? (
                  <>
                    <span className="spinner" aria-hidden /> {analyzeLabel("page", lang)}
                  </>
                ) : (
                  analyzeLabel("page", lang)
                )}
              </button>
              {savingWeb && (
                <p className="ext-toast ext-toast-processing" role="status">
                  <span className="spinner" aria-hidden /> {processingMessage("page", lang)}
                </p>
              )}
              <PendingActions
                projects={props.projects}
                onProjectsChange={props.onProjectsChange}
                selectedProjectIds={webProjectIds}
                onSelectedProjectsChange={setWebProjectIds}
                inQueue={webInQueue}
                onToggleQueue={() => setWebInQueue((v) => !v)}
                onError={(err) => setWebError(errorText(err))}
              />
              <a className="ext-go-brief4you" href={webAppUrl("page=links")} target="_blank" rel="noreferrer">
                {lang === "fr" ? "Aller sur Brief4you ↗" : "Go to Brief4you ↗"}
              </a>
            </>
          )}
          {webError && <p className="error small-text" role="alert">{webError}</p>}
        </div>
      )}

      {!isYtChannel && (
        <details className="ext-more-options">
          <summary>{lang === "fr" ? "Plus d'options (Flux · PDF local)" : "More options (Follow feed · Local PDF)"}</summary>
          <div className="ext-more-body">
            {isWebPage && rssCard}
            <p className="muted small-text">
              {kind === "local-pdf" ? t("extLocalPdf") : kind === "browser" ? t("extChromePage") : t("extOtherPage")}
            </p>
            <PdfImport
              onImported={(link) => {
                setImported(link);
                props.onSaved();
              }}
            />
          </div>
        </details>
      )}
    </section>
  );
}

// A YouTube video is analysed by the server while it is being saved (about 10 s).
const SAVING_VIDEO_MS = 60 * 1000;

// Analysing: started by this extension and not finished, or a video still being saved.
const isAnalysing = (link: Link, busy: number[]) =>
  link.analysis_status === "none" &&
  (busy.includes(link.id) || (!!link.video_id && Date.now() - new Date(link.created_at).getTime() < SAVING_VIDEO_MS));

/** The 3 latest items with a live status, and a link to the library. */
function Recent({ refreshKey }: { refreshKey: number }) {
  const { t } = useI18n();
  const [items, setItems] = useState<Link[] | null>(null);
  const [busy, setBusy] = useState<number[]>([]);
  const [busyKey, setBusyKey] = useState(0);

  // An analysis started or finished (here or from the right-click menu): read the list again.
  useEffect(() => {
    const onChange = (changes: Record<string, unknown>, area: string) => {
      if (isBusyChange(changes, area)) setBusyKey((k) => k + 1);
    };
    chrome.storage.onChanged.addListener(onChange);
    return () => chrome.storage.onChanged.removeListener(onChange);
  }, []);

  useEffect(() => {
    let stop = false;
    let timer: number | undefined;
    const load = async () => {
      try {
        const [links, ids] = await Promise.all([linksApi.list(3), busyIds()]);
        if (stop) return;
        setItems(links);
        setBusy(ids);
        // Look again while something is still being analysed.
        if (links.some((link) => isAnalysing(link, ids))) timer = window.setTimeout(() => void load(), 5000);
      } catch {
        // keep the last list
      }
    };
    void load();
    return () => {
      stop = true;
      window.clearTimeout(timer);
    };
  }, [refreshKey, busyKey]);

  if (!items) return null;
  return (
    <nav className="ext-recent" aria-labelledby="ext-recent-title">
      <div className="ext-recent-head">
        <h2 id="ext-recent-title">{t("extRecent")}</h2>
        <a href={webAppUrl()} target="_blank" rel="noreferrer">
          {t("extLibrary")}
        </a>
      </div>
      {items.length === 0 ? (
        <p className="muted small-text">—</p>
      ) : (
        <ul>
          {items.map((link) => {
            const working = isAnalysing(link, busy);
            const [label, cls] =
              link.analysis_status === "done"
                ? [t("extStatusReady"), "ext-pill ready"]
                : link.analysis_status === "error"
                  ? [t("extStatusError"), "ext-pill error"]
                  : working
                    ? [t("extStatusAnalysing"), "ext-pill busy"]
                    : [t("extStatusSaved"), "ext-pill"];
            return (
              <li key={link.id}>
                <a href={webAppUrl(`link=${link.id}`)} target="_blank" rel="noreferrer">
                  {link.title || link.document?.filename || link.url}
                </a>
                <span className={cls}>
                  {working && <span className="spinner" aria-hidden />}
                  {label}
                </span>
              </li>
            );
          })}
        </ul>
      )}
    </nav>
  );
}
