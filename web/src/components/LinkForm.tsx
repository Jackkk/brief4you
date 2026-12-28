import { useState, type FormEvent } from "react";
import type { LinkInput, Project } from "../types";
import { useI18n } from "../i18n";
import ProjectPicker from "./ProjectPicker";

interface Props {
  initial?: LinkInput;
  submitLabel: string;
  onSubmit: (input: LinkInput) => Promise<boolean>;
  onCancel?: () => void;
  projects?: Project[]; // new link only: lets the user pick projects to add it to
  titleOnly?: boolean; // PDFs: the address can't be changed
}

/** Used both to add a new link and to edit an existing one. */
export default function LinkForm({ initial, submitLabel, onSubmit, onCancel, projects, titleOnly }: Props) {
  const { t } = useI18n();
  const [url, setUrl] = useState(initial?.url ?? "");
  const [title, setTitle] = useState(initial?.title ?? "");
  const [projectIds, setProjectIds] = useState<number[]>([]);
  const [saving, setSaving] = useState(false);

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setSaving(true);
    const input: Partial<LinkInput> = titleOnly ? { title: title.trim() || null } : { url: url.trim(), title: title.trim() || null };
    if (projects && projectIds.length > 0) input.project_ids = projectIds;
    const ok = await onSubmit(input as LinkInput);
    setSaving(false);
    if (ok && !initial) {
      setUrl("");
      setTitle("");
      setProjectIds([]);
    }
  };

  return (
    <form className={initial ? "edit-form" : "card"} onSubmit={submit}>
      <div className="row">
        {!titleOnly && (
        <input
          type="url"
          placeholder={t("urlPlaceholder")}
          value={url}
          onChange={(e) => setUrl(e.target.value)}
          required
          aria-label="URL"
        />
        )}
        <input
          type="text"
          placeholder={t("titlePlaceholder")}
          value={title}
          onChange={(e) => setTitle(e.target.value)}
          aria-label="Title"
        />
        <button type="submit" disabled={saving}>
          {saving ? t("saving") : submitLabel}
        </button>
        {onCancel && (
          <button type="button" className="secondary" onClick={onCancel}>
            {t("cancel")}
          </button>
        )}
      </div>
      {projects && (
        <ProjectPicker projects={projects} selected={projectIds} onChange={setProjectIds} label={t("addToProjects")} />
      )}
    </form>
  );
}
