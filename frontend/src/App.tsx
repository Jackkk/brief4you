import { useCallback, useEffect, useState } from "react";
import { ApiError, apiKeyStore, linksApi } from "./api";
import type { Link, LinkInput } from "./types";
import ApiKeyForm from "./components/ApiKeyForm";
import LinkForm from "./components/LinkForm";
import LinkList from "./components/LinkList";

export default function App() {
  const [apiKey, setApiKey] = useState<string | null>(apiKeyStore.get());
  const [links, setLinks] = useState<Link[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [keyError, setKeyError] = useState<string | null>(null);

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
        <div className="header-actions">
          <button onClick={() => void load()} disabled={loading}>
            {loading ? "Loading…" : "Refresh"}
          </button>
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

      <LinkForm submitLabel="Add link" onSubmit={(input: LinkInput) => run(() => linksApi.create(input))} />

      {error && <p className="error" role="alert">{error}</p>}
      {loading && links.length === 0 ? (
        <p className="muted">Loading… (the free server can take up to a minute to wake up)</p>
      ) : (
        <LinkList
          links={links}
          onUpdate={(id, input) => run(() => linksApi.update(id, input))}
          onDelete={(id) => run(() => linksApi.remove(id))}
        />
      )}
    </main>
  );
}
