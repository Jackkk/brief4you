import { useState } from "react";
import type { Link, LinkInput } from "../types";
import LinkForm from "./LinkForm";

interface Props {
  links: Link[];
  onUpdate: (id: number, input: LinkInput) => Promise<boolean>;
  onDelete: (id: number) => Promise<boolean>;
}

const formatDate = (iso: string) => new Date(iso).toLocaleString();

export default function LinkList({ links, onUpdate, onDelete }: Props) {
  const [editingId, setEditingId] = useState<number | null>(null);

  if (links.length === 0) {
    return <p className="muted">No links yet. Share a video from your phone or add one above.</p>;
  }

  return (
    <ul className="link-list">
      {links.map((link) => (
        <li key={link.id} className="link-item">
          {editingId === link.id ? (
            <LinkForm
              initial={{ url: link.url, title: link.title }}
              submitLabel="Save"
              onCancel={() => setEditingId(null)}
              onSubmit={async (input) => {
                const ok = await onUpdate(link.id, input);
                if (ok) setEditingId(null);
                return ok;
              }}
            />
          ) : (
            <>
              <div className="link-info">
                <a href={link.url} target="_blank" rel="noopener noreferrer" className="link-title">
                  {link.title || link.url}
                </a>
                {link.title && <div className="link-url">{link.url}</div>}
                <div className="link-date">Added {formatDate(link.created_at)}</div>
              </div>
              <div className="link-actions">
                <button className="secondary" onClick={() => setEditingId(link.id)}>
                  Edit
                </button>
                <button
                  className="danger"
                  onClick={() => {
                    if (confirm(`Delete this link?\n\n${link.url}`)) void onDelete(link.id);
                  }}
                >
                  Delete
                </button>
              </div>
            </>
          )}
        </li>
      ))}
    </ul>
  );
}
