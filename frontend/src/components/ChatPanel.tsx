import { type FormEvent, useEffect, useRef, useState } from "react";
import Markdown from "react-markdown";
import { chatApi } from "../api";
import { useI18n } from "../i18n";
import type { ChatMessage, Link } from "../types";

export const ChatIcon = ({ size = 14 }: { size?: number }) => (
  <svg
    viewBox="0 0 24 24"
    width={size}
    height={size}
    fill="none"
    stroke="currentColor"
    strokeWidth={2}
    strokeLinecap="round"
    strokeLinejoin="round"
    aria-hidden="true"
  >
    <path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z" />
  </svg>
);

interface Props {
  link: Link;
  compact?: boolean;
  onClose?: () => void;
}

/** Grounded per-document chat panel shared by the web app and the Chrome extension side panel. */
export default function ChatPanel({ link, compact = false, onClose }: Props) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [model, setModel] = useState<string>("");
  const [loading, setLoading] = useState(true);
  const [sending, setSending] = useState(false);
  const [input, setInput] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);
  const endRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    let alive = true;
    setLoading(true);
    setError(null);
    chatApi
      .get(link.id)
      .then((res) => {
        if (!alive) return;
        setMessages(res.messages);
        setModel(res.model);
      })
      .catch((err) => {
        if (!alive) return;
        setError(err instanceof Error ? err.message : String(err));
      })
      .finally(() => {
        if (alive) setLoading(false);
      });
    return () => {
      alive = false;
    };
  }, [link.id]);

  useEffect(() => {
    endRef.current?.scrollIntoView({ behavior: "smooth", block: "nearest" });
  }, [messages.length, sending]);

  const send = async (e: FormEvent) => {
    e.preventDefault();
    const text = input.trim();
    if (!text || sending) return;
    setSending(true);
    setError(null);
    setInput("");
    try {
      const res = await chatApi.send(link.id, text);
      setMessages(res.messages);
      setModel(res.model);
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
      setInput(text);
    } finally {
      setSending(false);
    }
  };

  const copyConversation = async () => {
    if (messages.length === 0) return;
    const title = link.title || link.document?.filename || link.url;
    const lines = [`# ${fr ? "Discussion" : "Chat"} — ${title}`, ""];
    for (const m of messages) {
      lines.push(m.role === "user" ? `**${fr ? "Vous" : "You"}:** ${m.content}` : `**Brief4you:** ${m.content}`, "");
    }
    try {
      await navigator.clipboard.writeText(lines.join("\n").trim());
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    } catch {
      // ignore clipboard errors
    }
  };

  const clearConversation = async () => {
    if (messages.length === 0) return;
    const ok = window.confirm(
      fr ? "Supprimer tout l'historique de cette discussion ?" : "Delete this entire chat conversation?",
    );
    if (!ok) return;
    setError(null);
    try {
      await chatApi.clear(link.id);
      setMessages([]);
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    }
  };

  return (
    <section className={compact ? "chat-panel chat-panel-compact" : "chat-panel"} aria-label={fr ? "Discussion IA" : "AI Chat"}>
      <div className="chat-panel-head">
        <div className="chat-panel-title-wrap">
          <span className="chat-panel-icon" aria-hidden="true">
            <ChatIcon size={13} />
          </span>
          <strong className="chat-panel-title">{fr ? "Discuter avec ce contenu" : "Chat with this document"}</strong>
          {model && <span className="chat-model-pill">{model}</span>}
        </div>
        <div className="chat-panel-actions">
          {messages.length > 0 && (
            <>
              <button
                type="button"
                className="secondary small"
                onClick={() => void copyConversation()}
                title={fr ? "Copier la discussion" : "Copy conversation"}
              >
                {copied ? (fr ? "Copié ✓" : "Copied ✓") : fr ? "Copier" : "Copy"}
              </button>
              <button
                type="button"
                className="secondary small danger-text"
                onClick={() => void clearConversation()}
                title={fr ? "Supprimer la discussion" : "Delete conversation"}
              >
                {fr ? "Effacer" : "Delete"}
              </button>
            </>
          )}
          {onClose && (
            <button type="button" className="secondary small" onClick={onClose} aria-label={fr ? "Fermer" : "Close"}>
              ×
            </button>
          )}
        </div>
      </div>

      <div className="chat-messages">
        {loading ? (
          <p className="muted small-text" style={{ margin: 0 }}>
            {fr ? "Chargement de la discussion…" : "Loading conversation…"}
          </p>
        ) : messages.length === 0 ? (
          <p className="muted small-text" style={{ margin: 0 }}>
            {fr
              ? "Posez une question précise sur ce contenu. L'IA s'appuie uniquement sur le texte et l'analyse."
              : "Ask a question about this content. The AI answers strictly from the source text and analysis."}
          </p>
        ) : (
          messages.map((m) => (
            <div key={m.id} className={`chat-bubble ${m.role === "user" ? "chat-bubble-user" : "chat-bubble-ai"}`}>
              <div className="chat-bubble-role">{m.role === "user" ? (fr ? "Vous" : "You") : "Brief4you"}</div>
              {m.role === "assistant" ? (
                <div className="markdown chat-bubble-md">
                  <Markdown>{m.content}</Markdown>
                </div>
              ) : (
                <div className="chat-bubble-text">{m.content}</div>
              )}
            </div>
          ))
        )}
        {sending && (
          <div className="chat-bubble chat-bubble-ai">
            <div className="chat-bubble-role">Brief4you</div>
            <span className="muted small-text analysis-loading">
              <span className="spinner" aria-hidden /> {fr ? "Réflexion…" : "Thinking…"}
            </span>
          </div>
        )}
        <div ref={endRef} />
      </div>

      {error && (
        <p className="error small-text" role="alert" style={{ margin: "6px 0 0" }}>
          {error}
        </p>
      )}

      <form className="chat-input-row" onSubmit={(e) => void send(e)}>
        <input
          type="text"
          value={input}
          maxLength={4000}
          disabled={sending}
          placeholder={fr ? "Poser une question sur ce document…" : "Ask a question about this document…"}
          onChange={(e) => setInput(e.target.value)}
        />
        <button type="submit" className="small" disabled={sending || !input.trim()}>
          {fr ? "Envoyer" : "Send"}
        </button>
      </form>
    </section>
  );
}
