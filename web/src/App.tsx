import { useCallback, useEffect, useRef, useState } from "react";
import { ApiError, authApi, linksApi, messagesApi, podcastQueueApi, podcastsApi, projectsApi, rssFeedsApi, tokenStore } from "./api";
import { connectEvents, type SyncDomain } from "./events";
import { getNeonJwt, neonSignOut } from "./auth";
import { useI18n, type Language } from "./i18n";
import type { Link, LinkInput, Me, Podcast, Project, RssFeed, UserMessage } from "./types";
import { isYouTubeUrl } from "./types";
import AddSource from "./components/AddSource";
import { AboutModal } from "./components/AboutModal";
import AdminPage from "./components/AdminPage";
import LegalPage, { LegalFooter } from "./components/LegalPage";
import LinkList from "./components/LinkList";
import MessagesPage from "./components/MessagesPage";
import { ArtisanProgress, useLibraryLoadingSteps } from "./components/MicroDelight";
import OnboardingModal from "./components/OnboardingModal";
import MobileLogin from "./components/MobileLogin";
import PodcastPage from "./components/PodcastPage";
import ProfilePage from "./components/ProfilePage";
import ProjectsPage from "./components/ProjectsPage";
import { RssFeedSection } from "./components/RssComponents";
import RssStreamPage from "./components/RssStreamPage";
import SharedBriefPage from "./components/SharedBriefPage";
import SignIn from "./components/SignIn";
import TimeReclaimedBadge from "./components/TimeReclaimedBadge";

export default function App() {
  // Page opened by the iPhone app to sign in (see components/MobileLogin.tsx).
  const path = window.location.pathname.replace(/\/+$/, "");
  if (path === "/mobile-login") return <MobileLogin />;
  // Public pages, no sign-in needed (linked from Google's consent screen).
  if (path === "/privacy") return <LegalPage kind="privacy" />;
  if (path === "/terms") return <LegalPage kind="terms" />;
  // Public unlisted shareable video/web brief (/s/<slug>).
  if (path.startsWith("/s/") && path.length > 3) return <SharedBriefPage slug={path.slice(3)} />;
  return <LinksApp />;
}

type Page = "links" | "rss" | "projects" | "podcasts" | "messages" | "extension" | "admin" | "profile";
const PAGES: Page[] = ["links", "rss", "projects", "podcasts", "messages", "extension", "admin", "profile"];

const isChromeBrowser = () => {
  if (typeof navigator === "undefined") return false;
  const ua = navigator.userAgent;
  return /Chrome\//.test(ua) && !/Edg\/|OPR\/|Brave\//.test(ua);
};

// Links from the Chrome extension: /?page=podcasts or /?link=42 (opens that item's analysis).
const startParams = new URLSearchParams(window.location.search);
const rawStartPage = startParams.get("page") === "prompts" ? "admin" : startParams.get("page");
const startPage = PAGES.find((p) => p === rawStartPage) ?? "links";
const startLink = Number(startParams.get("link")) || null;

const CACHE_LINKS_KEY = "brief4you.cache.links.v1";
const CACHE_PROJECTS_KEY = "brief4you.cache.projects.v1";

function readCache<T>(key: string, fallback: T): T {
  try {
    if (!tokenStore.get()) return fallback;
    const raw = localStorage.getItem(key);
    return raw ? (JSON.parse(raw) as T) : fallback;
  } catch {
    return fallback;
  }
}

function writeCache<T>(key: string, value: T): void {
  try {
    localStorage.setItem(key, JSON.stringify(value));
  } catch {
    // Ignore storage quota or private-mode errors.
  }
}

function clearDataCache(): void {
  try {
    localStorage.removeItem(CACHE_LINKS_KEY);
    localStorage.removeItem(CACHE_PROJECTS_KEY);
  } catch {
    // Ignore storage errors.
  }
}

function LinksApp() {
  const { t, lang, setLang, refreshTexts } = useI18n();
  const [token, setToken] = useState<string | null>(tokenStore.get());
  const [checking, setChecking] = useState(!tokenStore.get());
  const [authMessage, setAuthMessage] = useState<string | null>(null);
  const [me, setMe] = useState<Me | null>(null);
  const [links, setLinks] = useState<Link[]>(() => readCache<Link[]>(CACHE_LINKS_KEY, []));
  const [projects, setProjects] = useState<Project[]>(() => readCache<Project[]>(CACHE_PROJECTS_KEY, []));
  const [rssFeeds, setRssFeeds] = useState<RssFeed[]>([]);
  const [podcasts, setPodcasts] = useState<Podcast[]>([]);
  const [messages, setMessages] = useState<UserMessage[]>([]);
  const [unreadCount, setUnreadCount] = useState(0);
  const [openScheduleFromMsg, setOpenScheduleFromMsg] = useState(false);
  const [loading, setLoading] = useState(false);
  const libraryLoadingSteps = useLibraryLoadingSteps();
  const [error, setError] = useState<string | null>(null);
  const [page, setPage] = useState<Page>(startPage);
  const [analyzingNew, setAnalyzingNew] = useState<string | null>(null);
  const [openId, setOpenId] = useState<number | null>(startLink);
  const [notice, setNotice] = useState<string | null>(null);
  const [scrollToId, setScrollToId] = useState<number | null>(startLink);
  const [queueIds, setQueueIds] = useState<number[]>([]);
  const [rssRefreshKey, setRssRefreshKey] = useState(0);
  const [podcastRefreshKey, setPodcastRefreshKey] = useState(0);
  const [textsRefreshKey, setTextsRefreshKey] = useState(0);
  const [userMenuOpen, setUserMenuOpen] = useState(false);
  const [aboutOpen, setAboutOpen] = useState(false);
  const [toasts, setToasts] = useState<{ id: number; message: string; retry?: () => void }[]>([]);
  const toastIdRef = useRef(0);
  const queueVersionRef = useRef(0);
  const userMenuRef = useRef<HTMLDivElement>(null);
  const inFlightSyncRef = useRef<Set<SyncDomain>>(new Set());
  const lastCatchUpRef = useRef<number>(0);

  const dismissToast = useCallback((id: number) => {
    setToasts((prev) => prev.filter((item) => item.id !== id));
  }, []);

  const pushErrorToast = useCallback((message: string, retry?: () => void) => {
    const id = ++toastIdRef.current;
    setToasts((prev) => [...prev.slice(-2), { id, message, retry }]);
    window.setTimeout(() => {
      setToasts((prev) => prev.filter((item) => item.id !== id));
    }, 6500);
  }, []);

  useEffect(() => {
    if (!userMenuOpen) return;
    const onDocClick = (e: MouseEvent) => {
      if (userMenuRef.current && !userMenuRef.current.contains(e.target as Node)) {
        setUserMenuOpen(false);
      }
    };
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") setUserMenuOpen(false);
    };
    document.addEventListener("mousedown", onDocClick);
    window.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("mousedown", onDocClick);
      window.removeEventListener("keydown", onKeyDown);
    };
  }, [userMenuOpen]);

  const signedOut = useCallback((message: string | null) => {
    tokenStore.clear();
    clearDataCache();
    setToken(null);
    setMe(null);
    setLinks([]);
    setProjects([]);
    setRssFeeds([]);
    setMessages([]);
    setUnreadCount(0);
    setQueueIds([]);
    setPage("links");
    setAuthMessage(message);
  }, []);

  // Read the current translation through a ref so that switching language does not re-run the data effects.
  const tRef = useRef(t);
  tRef.current = t;

  const handleError = useCallback(
    (err: unknown) => {
      if (err instanceof ApiError && err.status === 401) return signedOut(tRef.current("sessionExpired"));
      setError(err instanceof Error ? err.message : String(err));
    },
    [signedOut],
  );

  // Back from Google (or still signed in with Neon): exchange the Neon JWT for our app token.
  useEffect(() => {
    if (tokenStore.get()) return;
    // Only report errors when we are really coming back from Google (Neon adds this parameter).
    const returningFromGoogle = window.location.search.includes("neon_auth_session_verifier");
    getNeonJwt()
      .catch((err) => {
        if (returningFromGoogle) throw err;
        return null;
      })
      .then(async (jwt) => {
        if (!jwt) return;
        const session = await authApi.session(jwt);
        tokenStore.set(session.token);
        setMe(session.user);
        setLang(session.user.language);
        setToken(session.token);
      })
      .catch(() => setAuthMessage(t("signInFailed")))
      .finally(() => setChecking(false));
    // Runs once on page load.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const loadMe = useCallback(async () => {
    try {
      const user = await authApi.me();
      setMe(user);
      return user;
    } catch (err) {
      handleError(err);
      return null;
    }
  }, [handleError]);

  const loadMessages = useCallback(async () => {
    try {
      const inbox = await messagesApi.list();
      setMessages(inbox.messages);
      setUnreadCount(inbox.unread_count);
    } catch {
      // ignore on older servers
    }
  }, []);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    // Unblock the Home library as soon as links arrive; secondary tabs hydrate independently in parallel.
    const linksTask = linksApi
      .list()
      .then((allLinks) => {
        setLinks(allLinks);
        writeCache(CACHE_LINKS_KEY, allLinks);
      })
      .catch(handleError)
      .finally(() => {
        setLoading(false);
      });

    const secondaryTasks = [
      projectsApi
        .list()
        .then((allProjects) => {
          setProjects(allProjects);
          writeCache(CACHE_PROJECTS_KEY, allProjects);
        })
        .catch(handleError),
      podcastQueueApi
        .get()
        .then((queue) => {
          if (queue) setQueueIds(queue.link_ids);
        })
        .catch(() => undefined), // an older server has no podcast list
      rssFeedsApi.list().then(setRssFeeds).catch(() => undefined),
      messagesApi
        .list()
        .then((inbox) => {
          setMessages(inbox.messages);
          setUnreadCount(inbox.unread_count);
        })
        .catch(() => undefined),
      podcastsApi.list().then(setPodcasts).catch(() => undefined),
    ];

    await Promise.all([linksTask, ...secondaryTasks]);
  }, [handleError]);

  useEffect(() => {
    if (!token) return;
    void loadMe().then((user) => user && setLang(user.language));
    void load();
  }, [token, load, loadMe, setLang]);

  // Silent background refreshers for live SSE sync (never toggle `loading` or flash error banners).
  const syncDomains = useCallback(
    (domains: SyncDomain[]) => {
      const handleSilentError = (err: unknown) => {
        if (err instanceof ApiError && err.status === 401) {
          signedOut(tRef.current("sessionExpired"));
        }
      };
      const runOnce = (domain: SyncDomain, task: () => Promise<unknown>) => {
        if (inFlightSyncRef.current.has(domain)) return;
        inFlightSyncRef.current.add(domain);
        void task()
          .catch(handleSilentError)
          .finally(() => {
            inFlightSyncRef.current.delete(domain);
          });
      };

      for (const domain of domains) {
        if (domain === "links") {
          runOnce("links", () =>
            linksApi.list().then((allLinks) => {
              setLinks(allLinks);
              writeCache(CACHE_LINKS_KEY, allLinks);
            }),
          );
        } else if (domain === "projects") {
          runOnce("projects", () =>
            projectsApi.list().then((allProjects) => {
              setProjects(allProjects);
              writeCache(CACHE_PROJECTS_KEY, allProjects);
            }),
          );
        } else if (domain === "rss") {
          runOnce("rss", () =>
            rssFeedsApi.list().then((allFeeds) => {
              setRssFeeds(allFeeds);
              setRssRefreshKey((k) => k + 1);
            }),
          );
        } else if (domain === "queue") {
          runOnce("queue", () =>
            podcastQueueApi.get().then((q) => {
              setQueueIds(q.link_ids);
              setPodcastRefreshKey((k) => k + 1);
            }),
          );
        } else if (domain === "podcasts") {
          setPodcastRefreshKey((k) => k + 1);
          runOnce("podcasts", () => podcastsApi.list().then(setPodcasts));
        } else if (domain === "messages") {
          runOnce("messages", () =>
            messagesApi.list().then((inbox) => {
              setMessages(inbox.messages);
              setUnreadCount(inbox.unread_count);
            }),
          );
        } else if (domain === "me") {
          runOnce("me", () =>
            authApi.me().then((user) => {
              setMe(user);
            }),
          );
        } else if (domain === "texts") {
          setTextsRefreshKey((k) => k + 1);
          void refreshTexts();
        }
      }
    },
    [signedOut, refreshTexts],
  );

  // Live SSE subscription: instant cross-device updates while tab is visible & active,
  // auto-pauses when hidden or idle so Render free tier can still sleep.
  useEffect(() => {
    if (!token) return;
    return connectEvents({
      onDomains: syncDomains,
      onUnauthorized: () => signedOut(tRef.current("sessionExpired")),
      onReconnect: () => {
        const now = Date.now();
        if (now - lastCatchUpRef.current < 10_000) return;
        lastCatchUpRef.current = now;
        syncDomains(["links", "projects", "rss", "queue", "podcasts", "messages"]);
      },
    });
  }, [token, syncDomains, signedOut]);

  const changeLanguage = (lang: Language) => {
    // Project summaries are per language: reload them after the change.
    if (me) authApi.updateMe(lang).then(setMe).then(load).catch(handleError);
  };

  const signOut = async () => {
    await authApi.logout().catch(() => undefined);
    await neonSignOut();
    signedOut(null);
  };

  // Each mutation returns true on success so forms know whether to reset.
  const run = async (action: () => Promise<unknown>): Promise<boolean> => {
    setError(null);
    try {
      await action();
      await load();
      return true;
    } catch (err) {
      handleError(err);
      return false;
    }
  };

  const addLink = async (input: LinkInput) => {
    // For YouTube videos the server fetches the transcript and asks Gemini before answering (~10 s),
    // unless the video was already analysed (for you or anyone else): then it answers at once.
    setAnalyzingNew(isYouTubeUrl(input.url) ? t("analysingNew") : null);
    setNotice(null);
    const ok = await run(async () => {
      const saved = await linksApi.create(input);
      if (links.some((l) => l.id === saved.id)) setNotice(t("alreadySaved"));
      setOpenId(saved.id);
      setScrollToId(saved.id);
    });
    setAnalyzingNew(null);
    void loadMe(); // update "new analyses today"
    return ok;
  };

  // A new PDF is saved first, then summarised (a separate call, up to a minute for long documents).
  const pdfImported = async (link: Link, created: boolean) => {
    setNotice(created ? null : t("pdfAlreadySaved"));
    setOpenId(link.id);
    setScrollToId(link.id);
    await load();
    if (!created && link.analysis_status === "done") return;
    setAnalyzingNew(t("pdfAnalysingNew"));
    await reanalyze(link.id);
    setAnalyzingNew(null);
  };

  // Bring the link that was just added (or found again) into view.
  useEffect(() => {
    const element = scrollToId === null ? null : document.getElementById(`link-${scrollToId}`);
    if (element) {
      element.scrollIntoView({ behavior: "smooth", block: "center" });
      setScrollToId(null);
    }
  }, [scrollToId, links]);

  // Optimistic link mutations: update UI at 0ms, merge server record on success, rollback + Retry toast on error.
  const optimisticUpdateLink = useCallback(
    async (id: number, input: LinkInput): Promise<boolean> => {
      const prev = links.find((l) => l.id === id);
      if (!prev) return false;
      setLinks((all) => all.map((l) => (l.id === id ? { ...l, title: input.title ?? l.title } : l)));
      try {
        const saved = await linksApi.update(id, input);
        setLinks((all) => all.map((l) => (l.id === id ? saved : l)));
        return true;
      } catch (err) {
        if (err instanceof ApiError && err.status === 401) {
          signedOut(tRef.current("sessionExpired"));
          return false;
        }
        setLinks((all) => all.map((l) => (l.id === id ? prev : l)));
        pushErrorToast(
          lang === "fr"
            ? `Impossible d'enregistrer « ${prev.title || prev.url} »`
            : `Couldn't save “${prev.title || prev.url}”`,
          () => void optimisticUpdateLink(id, input),
        );
        return false;
      }
    },
    [links, lang, signedOut, pushErrorToast],
  );

  const optimisticDeleteLink = useCallback(
    async (id: number): Promise<boolean> => {
      const idx = links.findIndex((l) => l.id === id);
      if (idx === -1) return false;
      const prev = links[idx];
      const wasInQueue = queueIds.includes(id);
      setLinks((all) => all.filter((l) => l.id !== id));
      if (wasInQueue) setQueueIds((q) => q.filter((x) => x !== id));
      try {
        await linksApi.remove(id);
        void projectsApi.list().then(setProjects).catch(() => undefined);
        return true;
      } catch (err) {
        if (err instanceof ApiError && err.status === 401) {
          signedOut(tRef.current("sessionExpired"));
          return false;
        }
        setLinks((all) => {
          if (all.some((l) => l.id === id)) return all;
          const next = [...all];
          next.splice(Math.min(idx, next.length), 0, prev);
          return next;
        });
        if (wasInQueue) setQueueIds((q) => (q.includes(id) ? q : [...q, id]));
        pushErrorToast(
          lang === "fr"
            ? `Impossible de supprimer « ${prev.title || prev.url} »`
            : `Couldn't delete “${prev.title || prev.url}”`,
          () => void optimisticDeleteLink(id),
        );
        return false;
      }
    },
    [links, queueIds, lang, signedOut, pushErrorToast],
  );

  const optimisticSetProjects = useCallback(
    async (id: number, projectIds: number[]): Promise<boolean> => {
      const prev = links.find((l) => l.id === id);
      if (!prev) return false;
      setLinks((all) => all.map((l) => (l.id === id ? { ...l, project_ids: projectIds } : l)));
      try {
        const saved = await linksApi.setProjects(id, projectIds);
        setLinks((all) => all.map((l) => (l.id === id ? saved : l)));
        void projectsApi.list().then(setProjects).catch(() => undefined);
        return true;
      } catch (err) {
        if (err instanceof ApiError && err.status === 401) {
          signedOut(tRef.current("sessionExpired"));
          return false;
        }
        setLinks((all) => all.map((l) => (l.id === id ? prev : l)));
        pushErrorToast(
          lang === "fr"
            ? "Impossible de mettre à jour les projets"
            : "Couldn't update projects",
          () => void optimisticSetProjects(id, projectIds),
        );
        return false;
      }
    },
    [links, lang, signedOut, pushErrorToast],
  );

  const toggleQueue = (id: number, inQueue: boolean) => {
    const version = ++queueVersionRef.current;
    const prev = queueIds;
    setQueueIds((current) =>
      inQueue ? current.filter((x) => x !== id) : current.includes(id) ? current : [...current, id],
    );
    (inQueue ? podcastQueueApi.remove(id) : podcastQueueApi.add([id]))
      .then((queue) => {
        if (queueVersionRef.current === version) setQueueIds(queue.link_ids);
      })
      .catch((err) => {
        if (err instanceof ApiError && err.status === 401) {
          signedOut(tRef.current("sessionExpired"));
          return;
        }
        if (queueVersionRef.current === version) setQueueIds(prev);
        pushErrorToast(
          lang === "fr"
            ? "Impossible de mettre à jour le podcast à créer"
            : "Couldn't update podcast queue",
          () => toggleQueue(id, inQueue),
        );
      });
  };

  const reanalyze = async (id: number) => {
    setError(null);
    try {
      const updated = await linksApi.analyze(id);
      setLinks((all) => all.map((l) => (l.id === id ? updated : l)));
      void projectsApi.list().then(setProjects).catch(() => undefined); // a summary may now be outdated
      setOpenId(id);
      void loadMe();
      return true;
    } catch (err) {
      handleError(err);
      return false;
    }
  };

  const goToPage = useCallback((next: Page) => {
    setError(null);
    setPage(next);
  }, []);

  if (!token) {
    if (checking) {
      return (
        <main className="container">
          <div className="analysis-loading" style={{ padding: "48px 0", justifyContent: "center" }}>
            <ArtisanProgress steps={libraryLoadingSteps} size={52} />
          </div>
        </main>
      );
    }
    return <SignIn message={authMessage} />;
  }

  const tab = (name: typeof page, label: string) => (
    <button
      type="button"
      className={page === name ? "app-nav-link active" : "app-nav-link"}
      aria-current={page === name ? "page" : undefined}
      onClick={() => goToPage(name)}
    >
      {label}
    </button>
  );

  const userInitial = (me?.name || me?.email || "?").trim().charAt(0).toUpperCase();
  const inChrome = isChromeBrowser();

  return (
    <div className="app-shell">
      <header className="app-topbar">
        <div className="app-topbar-inner">
          <button
            type="button"
            className="app-brand"
            onClick={() => goToPage("links")}
            aria-label={t("appTitle")}
            data-tip={lang === "fr" ? "Aller à la bibliothèque" : "Go to Library"}
            data-tip-pos="bottom"
          >
            <img
              className="app-brand-wordmark"
              src="/logo-wordmark-white.png"
              alt={t("appTitle")}
              height={32}
            />
          </button>

          <nav className="app-nav" aria-label="Primary">
            {tab("links", t("tabLinks"))}
            {tab("rss", lang === "fr" ? "Flux" : "Feeds")}
            {tab("projects", t("tabProjects"))}
            {tab("podcasts", t("tabPodcasts"))}
            {inChrome && tab("extension", lang === "fr" ? "Extension Chrome" : "Chrome extension")}
          </nav>

          <div className="app-topbar-right">
            <button
              type="button"
              className="app-icon-btn bell-btn"
              onClick={() => {
                goToPage("messages");
                void loadMessages();
              }}
              aria-label={unreadCount > 0 ? `${unreadCount} unread messages` : "Inbox"}
              data-tip={lang === "fr" ? "Boîte de réception et alertes podcast" : "Open inbox and podcast alerts"}
              data-tip-pos="bottom"
            >
              <svg
                width={17}
                height={17}
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth={2}
                strokeLinecap="round"
                strokeLinejoin="round"
                aria-hidden="true"
              >
                <path d="M18 8A6 6 0 0 0 6 8c0 7-3 9-3 9h18s-3-2-3-9" />
                <path d="M13.73 21a2 2 0 0 1-3.46 0" />
              </svg>
              {unreadCount > 0 && (
                <span className="bell-unread-badge" aria-hidden="true">
                  {unreadCount > 99 ? "99+" : unreadCount}
                </span>
              )}
            </button>

            <div className="user-menu" ref={userMenuRef}>
              <button
                type="button"
                className="user-avatar-btn"
                aria-haspopup="menu"
                aria-expanded={userMenuOpen}
                aria-label={t("tabProfile")}
                data-tip={lang === "fr" ? "Compte, langue et administration" : "Account, language & settings"}
                data-tip-pos="bottom"
                onClick={() => setUserMenuOpen((o) => !o)}
              >
                <span className="user-avatar-inner">
                  {me?.image ? (
                    <img src={me.image} alt="" referrerPolicy="no-referrer" />
                  ) : (
                    <span>{userInitial}</span>
                  )}
                </span>
              </button>

              {userMenuOpen && (
                <div className="user-dropdown" role="menu">
                  <div className="user-dropdown-head">
                    <div className="user-dropdown-name">{me?.name || t("tabProfile")}</div>
                    {me?.email && <div className="user-dropdown-email">{me.email}</div>}
                  </div>
                  <div className="user-dropdown-sep" />
                  <button
                    type="button"
                    className="user-dropdown-item"
                    role="menuitem"
                    onClick={() => {
                      goToPage("messages");
                      setUserMenuOpen(false);
                      void loadMessages();
                    }}
                  >
                    <svg width={16} height={16} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <path d="M4 4h16c1.1 0 2 .9 2 2v12c0 1.1-.9 2-2 2H4c-1.1 0-2-.9-2-2V6c0-1.1.9-2 2-2Z" />
                      <polyline points="22,6 12,13 2,6" />
                    </svg>
                    <span>{lang === "fr" ? "Messages" : "Messages"}</span>
                    {unreadCount > 0 && <span className="dropdown-unread-pill">{unreadCount}</span>}
                  </button>
                  <button
                    type="button"
                    className="user-dropdown-item"
                    role="menuitem"
                    onClick={() => {
                      goToPage("profile");
                      setUserMenuOpen(false);
                    }}
                  >
                    <svg width={16} height={16} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <circle cx={12} cy={8} r={4} />
                      <path d="M4 20c0-3.5 3.6-6 8-6s8 2.5 8 6" />
                    </svg>
                    <span>{t("tabProfile")}</span>
                  </button>
                  {me?.is_admin && (
                    <button
                      type="button"
                      className="user-dropdown-item"
                      role="menuitem"
                      onClick={() => {
                        goToPage("admin");
                        setUserMenuOpen(false);
                      }}
                    >
                      <svg width={16} height={16} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                        <path d="M12 2 4 5v6c0 5 3.4 9.7 8 11 4.6-1.3 8-6 8-11V5l-8-3Z" />
                      </svg>
                      <span>{t("admin")}</span>
                    </button>
                  )}
                  <div className="user-dropdown-lang">
                    <span>{lang === "fr" ? "Langue" : "Language"}</span>
                    <div className="app-lang-toggle" role="group" aria-label={lang === "fr" ? "Langue" : "Language"}>
                      <button type="button" aria-pressed={lang === "en"} onClick={() => changeLanguage("en")}>
                        EN
                      </button>
                      <button type="button" aria-pressed={lang === "fr"} onClick={() => changeLanguage("fr")}>
                        FR
                      </button>
                    </div>
                  </div>
                  <div className="user-dropdown-sep" />
                  <button
                    type="button"
                    className="user-dropdown-item"
                    role="menuitem"
                    onClick={() => {
                      setUserMenuOpen(false);
                      setAboutOpen(true);
                    }}
                  >
                    <svg width={16} height={16} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <circle cx={12} cy={12} r={10} />
                      <line x1={12} y1={16} x2={12} y2={12} />
                      <line x1={12} y1={8} x2={12.01} y2={8} />
                    </svg>
                    <span>{lang === "fr" ? "À propos" : "About"}</span>
                  </button>
                  <button
                    type="button"
                    className="user-dropdown-item danger"
                    role="menuitem"
                    onClick={() => {
                      setUserMenuOpen(false);
                      void signOut();
                    }}
                  >
                    <svg width={16} height={16} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                      <path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4" />
                      <polyline points="16 17 21 12 16 7" />
                      <line x1={21} y1={12} x2={9} y2={12} />
                    </svg>
                    <span>{t("signOut")}</span>
                  </button>
                </div>
              )}
            </div>
          </div>
        </div>
      </header>

      <main className="container">

      {error && <p className="error" role="alert">{error}</p>}

      {page === "rss" ? (
        <RssStreamPage
          feeds={rssFeeds}
          projects={projects}
          refreshKey={rssRefreshKey}
          onFeedsChanged={load}
          onGoToLibrary={() => goToPage("links")}
          onError={handleError}
        />
      ) : page === "messages" ? (
        <MessagesPage
          messages={messages}
          unreadCount={unreadCount}
          onChanged={loadMessages}
          onOpenSchedule={() => {
            setOpenScheduleFromMsg(true);
            goToPage("podcasts");
          }}
          onError={handleError}
        />
      ) : page === "projects" ? (
        <ProjectsPage
          projects={projects}
          library={links}
          isAdmin={!!me?.is_admin}
          preferredLanguages={me?.preferred_languages}
          queueIds={queueIds}
          onToggleQueue={toggleQueue}
          onSetProjects={optimisticSetProjects}
          onUpdate={optimisticUpdateLink}
          onDelete={optimisticDeleteLink}
          onProjectCreated={(proj) => setProjects((prev) => (prev.some((p) => p.id === proj.id) ? prev : [...prev, proj]))}
          onProjectUpdated={(updated) =>
            setProjects((prev) =>
              prev
                .map((p) => (p.id === updated.id ? updated : p))
                .sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: "base" })),
            )
          }
          onChanged={load}
          onReanalyze={reanalyze}
          onError={handleError}
        />
      ) : page === "podcasts" ? (
        <PodcastPage
          projects={projects}
          defaultLanguage={me?.language ?? "en"}
          autoOpenSchedule={openScheduleFromMsg}
          refreshKey={podcastRefreshKey}
          onQueueChange={setQueueIds}
          onError={handleError}
        />
      ) : page === "extension" ? (
        <section className="card ext-install-card">
          <div className="ext-install-head">
            <div className="ext-install-icon" aria-hidden="true">
              <svg width={24} height={24} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.9} strokeLinecap="round" strokeLinejoin="round">
                <circle cx={12} cy={12} r={9} />
                <circle cx={12} cy={12} r={3.5} />
                <line x1={12} y1={8.5} x2={20.5} y2={8.5} />
                <line x1={9} y1={13.7} x2={4.8} y2={6.3} />
                <line x1={15} y1={13.7} x2={10.8} y2={21} />
              </svg>
            </div>
            <div>
              <h2 className="ext-install-title">
                {lang === "fr" ? "Extension Chrome Brief4you" : "Brief4you Chrome Extension"}
              </h2>
              <p className="muted small-text" style={{ margin: "2px 0 0" }}>
                {lang === "fr"
                  ? "Enregistrez vos vidéos YouTube, PDF et pages web depuis le panneau latéral Chrome."
                  : "Save YouTube videos, PDFs, and web articles straight from Chrome's side panel."}
              </p>
            </div>
          </div>
          <a className="ext-download-cta" href="/downloads/brief4you-chrome-extension.zip" download>
            <svg width={16} height={16} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2.2} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
              <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" />
              <polyline points="7 10 12 15 17 10" />
              <line x1={12} y1={15} x2={12} y2={3} />
            </svg>
            <span>{lang === "fr" ? "Télécharger l'extension (.zip)" : "Download extension (.zip)"}</span>
          </a>
          <ol className="ext-install-steps">
            <li>
              <strong>{lang === "fr" ? "Dézippez le fichier" : "Unzip the download"}</strong> —{" "}
              {lang === "fr"
                ? "placez le dossier extrait dans un répertoire local fixe (hors OneDrive / iCloud)."
                : "extract to a permanent local folder (outside OneDrive / iCloud to avoid sync conflicts)."}
            </li>
            <li>
              <strong>{lang === "fr" ? "Ouvrez Chrome" : "Open Chrome extensions"}</strong> —{" "}
              <code>chrome://extensions</code>
            </li>
            <li>
              <strong>{lang === "fr" ? "Activez le mode développeur" : "Enable Developer mode"}</strong> —{" "}
              {lang === "fr" ? "en haut à droite de la page." : "top-right toggle switch."}
            </li>
            <li>
              <strong>{lang === "fr" ? "Chargez l'extension" : "Load unpacked"}</strong> —{" "}
              {lang === "fr"
                ? "cliquez sur « Charger l'extension non empaquetée » et sélectionnez le dossier contenant manifest.json."
                : "click “Load unpacked” and choose the unzipped folder containing manifest.json."}
            </li>
          </ol>
        </section>
      ) : page === "admin" && me?.is_admin ? (
        <AdminPage me={me} onError={handleError} onMeChanged={loadMe} textsRefreshKey={textsRefreshKey} />
      ) : page === "profile" && me ? (
        <ProfilePage
          me={me}
          onLanguage={changeLanguage}
          onSignOut={() => void signOut()}
          onDeleteAccount={async () => {
            try {
              await authApi.deleteAccount();
              await neonSignOut();
              signedOut(null);
            } catch (err) {
              handleError(err);
            }
          }}
        />
      ) : (
        <>
          {notice && <p className="notice">{notice}</p>}
          {analyzingNew && (
            <p className="muted analysis-loading">
              <span className="spinner" aria-hidden /> {analyzingNew}
            </p>
          )}
          {loading && links.length === 0 ? (
            <div className="analysis-loading" style={{ padding: "40px 0", justifyContent: "center" }}>
              <ArtisanProgress steps={libraryLoadingSteps} size={52} />
            </div>
          ) : (
            <LinkList
              links={links}
              openId={openId}
              isAdmin={!!me?.is_admin}
              preferredLanguages={me?.preferred_languages}
              projects={projects}
              onSetProjects={optimisticSetProjects}
              onUpdate={optimisticUpdateLink}
              onDelete={optimisticDeleteLink}
              onReanalyze={reanalyze}
              queueIds={queueIds}
              onToggleQueue={toggleQueue}
              onError={handleError}
              onChanged={load}
              onProjectCreated={(proj) => setProjects((prev) => (prev.some((p) => p.id === proj.id) ? prev : [...prev, proj]))}
              feedCount={rssFeeds.length}
              filterStripEnd={<TimeReclaimedBadge links={links} podcasts={podcasts} />}
              feedsPanel={
                <div className="feeds-panel-wrap">
                  <RssFeedSection
                    feeds={rssFeeds}
                    projects={projects}
                    onChanged={load}
                    onProjectCreated={(proj) => setProjects((prev) => (prev.some((p) => p.id === proj.id) ? prev : [...prev, proj]))}
                    onError={handleError}
                  />
                </div>
              }
              toolbarStart={
                <AddSource
                  projects={projects}
                  existingIds={links.map((l) => l.id)}
                  onAddLink={addLink}
                  onPdfImported={pdfImported}
                  onRssAdded={async (feed) => {
                    setNotice(
                      lang === "fr"
                        ? `Flux RSS « ${feed.title} » ajouté ✓ (seules les nouvelles publications seront collectées)`
                        : `RSS feed “${feed.title}” added ✓ (only new posts will be collected)`,
                    );
                    await load();
                  }}
                  onProjectCreated={(proj) => setProjects((prev) => (prev.some((p) => p.id === proj.id) ? prev : [...prev, proj]))}
                  onError={handleError}
                />
              }
            />
          )}
        </>
      )}
      <LegalFooter />
      </main>

      <AboutModal open={aboutOpen} onClose={() => setAboutOpen(false)} />

      {me && !me.onboarding_completed_at && (
        <OnboardingModal me={me} onComplete={(updated) => setMe(updated)} />
      )}

      {toasts.length > 0 && (
        <div className="app-toast-stack" role="status" aria-live="polite">
          {toasts.map((toast) => (
            <div key={toast.id} className="app-toast error">
              <span className="app-toast-msg">{toast.message}</span>
              {toast.retry && (
                <button
                  type="button"
                  className="app-toast-retry"
                  onClick={() => {
                    dismissToast(toast.id);
                    toast.retry?.();
                  }}
                >
                  {lang === "fr" ? "Réessayer" : "Retry"}
                </button>
              )}
              <button
                type="button"
                className="app-toast-close"
                aria-label={lang === "fr" ? "Fermer" : "Dismiss"}
                onClick={() => dismissToast(toast.id)}
              >
                ×
              </button>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
