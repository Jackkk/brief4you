import { useState } from "react";
import type { Link, LinkInput } from "../types";
import LinkAnalysis from "./LinkAnalysis";
import LinkForm from "./LinkForm";

interface Props {
  links: Link[];
  openId: number | null; // the analysis of this link is shown expanded (e.g. the one just added)
  onUpdate: (id: number, input: LinkInput) => Promise<boolean>;
  onDelete: (id: number) => Promise<boolean>;
  onReanalyze: (id: number) => Promise<boolean>;
}

const formatDate = (iso: string) => new Date(iso).toLocaleString();

export default function LinkList({ links, openId, onUpdate, onDelete, onReanalyze }: Props) {
  const [editingId, setEditingId] = useState<number | null>(null);
  const [analyzingIds, setAnalyzingIds] = useState<Set<number>>(new Set());

  const reanalyze = async (id: number) => {
    setAnalyzingIds((ids) => new Set(ids).add(id));
    await onReanalyze(id);
    setAnalyzingIds((ids) => {
      const next = new Set(ids);
      next.delete(id);
      return next;
    });
  };

  if (links.length === 0) {
    return <p className="muted">No links yet. Share a video from your phone or add one above.</p>;
  }

  return (
    <ul className="link-list">
      {links.map((link) => (
        <li key={link.id} id={`link-${link.id}`} className={link.id === openId ? "link-item highlight" : "link-item"}>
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
              <div className="link-main">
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
              </div>
              <LinkAnalysis
                link={link}
                analyzing={analyzingIds.has(link.id)}
                defaultOpen={openId === link.id}
                onReanalyze={() => void reanalyze(link.id)}
              />
            </>
          )}
        </li>
      ))}
    </ul>
  );
}
