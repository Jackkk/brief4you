import { useState } from "react";
import type { Link, LinkInput } from "../types";
import LinkAnalysis from "./LinkAnalysis";
import LinkForm from "./LinkForm";
import { useI18n } from "../i18n";

interface Props {
  links: Link[];
  openId: number | null; // the analysis of this link is shown expanded (e.g. the one just added)
  onUpdate: (id: number, input: LinkInput) => Promise<boolean>;
  onDelete: (id: number) => Promise<boolean>;
  onReanalyze: (id: number) => Promise<boolean>;
  isAdmin: boolean;
}

export default function LinkList({ links, openId, onUpdate, onDelete, onReanalyze, isAdmin }: Props) {
  const { t, lang } = useI18n();
  const formatDate = (iso: string) => new Date(iso).toLocaleString(lang);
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
    return <p className="muted">{t("noLinks")}</p>;
  }

  return (
    <ul className="link-list">
      {links.map((link) => (
        <li key={link.id} id={`link-${link.id}`} className={link.id === openId ? "link-item highlight" : "link-item"}>
          {editingId === link.id ? (
            <LinkForm
              initial={{ url: link.url, title: link.title }}
              submitLabel={t("save")}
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
                  <div className="link-date">{t("added", { date: formatDate(link.created_at) })}</div>
                </div>
                <div className="link-actions">
                  <button className="secondary" onClick={() => setEditingId(link.id)}>
                    {t("edit")}
                  </button>
                  <button
                    className="danger"
                    onClick={() => {
                      if (confirm(t("confirmDelete", { url: link.url }))) void onDelete(link.id);
                    }}
                  >
                    {t("delete")}
                  </button>
                </div>
              </div>
              <LinkAnalysis
                link={link}
                analyzing={analyzingIds.has(link.id)}
                isAdmin={isAdmin}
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
