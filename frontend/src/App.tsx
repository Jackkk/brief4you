import { useCallback, useEffect, useState } from "react";
import { ApiError, apiKeyStore, linksApi } from "./api";
import type { Link, LinkInput } from "./types";
import { isYouTubeUrl } from "./types";
import ApiKeyForm from "./components/ApiKeyForm";
import LinkForm from "./components/LinkForm";
import LinkList from "./components/LinkList";
import PromptsPage from "./components/PromptsPage";

export default function App() {
  const [apiKey, setApiKey] = useState<string | null>(apiKeyStore.get());
  const [links, setLinks] = useState<Link[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [keyError, setKeyError] = useState<string | null>(null);
  const [page, setPage] = useState<"links" | "prompts">("links");
  const [analyzingNew, setAnalyzingNew] = useState(false);
  const [openId, setOpenId] = useState<number | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [scrollToId, setScrollToId] = useState<number | null>(null);

  const handleError = useCallback((err: unknown) => {
    if (err instanceof ApiError && err.status === 401) {
      apiKeyStore.clear();
      setApiKey(null);
      setKeyError("That API key was rejected. Please enter it again.");
      return;
    }
    setError(err instanceof Error ? err.message : String(err));
  }, []);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      setLinks(await linksApi.list());
    } catch (err) {
      handleError(err);
    } finally {
      setLoading(false);
    }
  }, [handleError]);

  useEffect(() => {
    if (apiKey) void load();
  }, [apiKey, load]);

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
    // For YouTube videos the server fetches the transcript and asks Gemini before answering (~10 s).
    // If the same video is already saved, the server answers at once with the existing link.
    setAnalyzingNew(isYouTubeUrl(input.url));
    setNotice(null);
    const ok = await run(async () => {
      const saved = await linksApi.create(input);
      if (links.some((l) => l.id === saved.id)) setNotice("This video is already saved: here is its analysis.");
      setOpenId(saved.id);
      setScrollToId(saved.id);
    });
    setAnalyzingNew(false);
    return ok;
  };

  // Bring the link that was just added (or found again) into view.
  useEffect(() => {
    const element = scrollToId === null ? null : document.getElementById(`link-${scrollToId}`);
    if (element) {
      element.scrollIntoView({ behavior: "smooth", block: "center" });
      setScrollToId(null);
    }
  }, [scrollToId, links]);

  const reanalyze = async (id: number) => {
    setError(null);
    try {
      const updated = await linksApi.analyze(id);
      setLinks((all) => all.map((l) => (l.id === id ? updated : l)));
      setOpenId(id);
      return true;
    } catch (err) {
      handleError(err);
      return false;
    }
  };

  if (!apiKey) {
    return (
      <main className="container">
        <h1>My Links</h1>
        <ApiKeyForm
          error={keyError}
          onSubmit={(key) => {
            apiKeyStore.set(key);
            setKeyError(null);
            setApiKey(key);
          }}
        />
      </main>
    );
  }

  return (
    <main className="container">
      <header className="header">
        <h1>My Links</h1>
        <nav className="tabs">
          <button className={page === "links" ? "tab active" : "tab"} onClick={() => setPage("links")}>
            Links
          </button>
          <button className={page === "prompts" ? "tab active" : "tab"} onClick={() => setPage("prompts")}>
            Prompts
          </button>
        </nav>
        <div className="header-actions">
          {page === "links" && (
            <button onClick={() => void load()} disabled={loading}>
              {loading ? "Loading…" : "Refresh"}
            </button>
          )}
          <button
            className="secondary"
            onClick={() => {
              apiKeyStore.clear();
              setApiKey(null);
              setLinks([]);
            }}
          >
            Change API key
          </button>
        </div>
      </header>

      {error && <p className="error" role="alert">{error}</p>}

      {page === "prompts" ? (
        <PromptsPage onError={handleError} />
      ) : (
        <>
          <LinkForm submitLabel="Add link" onSubmit={addLink} />
          {notice && <p className="notice">{notice}</p>}
          {analyzingNew && (
            <p className="muted analysis-loading">
              <span className="spinner" aria-hidden /> Saving and analysing the video (transcript + Gemini)… this takes
              about 10 seconds.
            </p>
          )}
          {loading && links.length === 0 ? (
            <p className="muted">Loading… (the free server can take up to a minute to wake up)</p>
          ) : (
            <LinkList
              links={links}
              openId={openId}
              onUpdate={(id, input) => run(() => linksApi.update(id, input))}
              onDelete={(id) => run(() => linksApi.remove(id))}
              onReanalyze={reanalyze}
            />
          )}
        </>
      )}
    </main>
  );
}
