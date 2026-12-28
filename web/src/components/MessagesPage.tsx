import { useState } from "react";
import { ApiError, messagesApi } from "../api";
import { useI18n } from "../i18n";
import type { UserMessage } from "../types";

interface Props {
  messages: UserMessage[];
  unreadCount: number;
  onChanged: () => Promise<unknown> | void;
  onOpenSchedule: () => void;
  onError: (err: unknown) => void;
}

export default function MessagesPage({ messages, unreadCount, onChanged, onOpenSchedule, onError }: Props) {
  const { lang } = useI18n();
  const fr = lang === "fr";
  const [deletingIds, setDeletingIds] = useState<Set<number>>(new Set());

  const markRead = async (id: number) => {
    try {
      await messagesApi.markRead(id);
      await onChanged();
    } catch (err) {
      if (err instanceof ApiError && err.status === 404) {
        await onChanged();
        return;
      }
      onError(err);
    }
  };

  const markAllRead = async () => {
    try {
      await messagesApi.markAllRead();
      await onChanged();
    } catch (err) {
      onError(err);
    }
  };

  const remove = async (id: number) => {
    if (deletingIds.has(id)) return;
    setDeletingIds((prev) => new Set(prev).add(id));
    try {
      await messagesApi.remove(id);
      await onChanged();
    } catch (err) {
      if (err instanceof ApiError && err.status === 404) {
        await onChanged();
        return;
      }
      onError(err);
    } finally {
      setDeletingIds((prev) => {
        const next = new Set(prev);
        next.delete(id);
        return next;
      });
    }
  };

  return (
    <div className="messages-page">
      <div className="row" style={{ justifyContent: "space-between", alignItems: "center", marginBottom: 16 }}>
        <div>
          <h2 style={{ margin: 0 }}>{fr ? "Messages" : "Messages"}</h2>
          <p className="muted small-text" style={{ margin: "2px 0 0" }}>
            {fr
              ? "Alertes de volume RSS, priorisation IA et notifications de vos podcasts planifiés."
              : "RSS volume alerts, AI prioritization prompts, and scheduled podcast notifications."}
          </p>
        </div>
        {unreadCount > 0 && (
          <button type="button" className="secondary small" onClick={() => void markAllRead()}>
            {fr ? "Tout marquer comme lu" : "Mark all as read"}
          </button>
        )}
      </div>

      {messages.length === 0 ? (
        <div className="card">
          <p className="muted" style={{ margin: 0 }}>
            {fr ? "Aucun message pour le moment." : "No messages right now."}
          </p>
        </div>
      ) : (
        <ul className="messages-list">
          {messages.map((m) => (
            <li key={m.id} className={m.is_read ? "card message-card" : "card message-card unread"}>
              <div className="message-head">
                <div className="row" style={{ gap: 8, alignItems: "center" }}>
                  {!m.is_read && <span className="unread-dot" aria-label={fr ? "Non lu" : "Unread"} />}
                  <strong>{m.title}</strong>
                </div>
                <span className="muted small-text">
                  {new Date(m.created_at).toLocaleString(lang, {
                    month: "short",
                    day: "numeric",
                    hour: "2-digit",
                    minute: "2-digit",
                  })}
                </span>
              </div>

              <p className="message-body">{m.body}</p>

              <div className="row" style={{ gap: 8, flexWrap: "wrap" }}>
                {m.action_target === "podcast_schedule" && (
                  <button
                    type="button"
                    className="small"
                    onClick={() => {
                      if (!m.is_read) void markRead(m.id);
                      onOpenSchedule();
                    }}
                  >
                    {fr ? "Configurer mes priorités RSS & consigne IA →" : "Configure RSS priorities & AI prompt →"}
                  </button>
                )}
                {!m.is_read && (
                  <button type="button" className="secondary small" onClick={() => void markRead(m.id)}>
                    {fr ? "Marquer comme lu" : "Mark as read"}
                  </button>
                )}
                <button
                  type="button"
                  className="danger small"
                  disabled={deletingIds.has(m.id)}
                  onClick={() => void remove(m.id)}
                >
                  {fr ? "Supprimer" : "Delete"}
                </button>
              </div>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
