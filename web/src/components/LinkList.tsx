import { useEffect, useState, type CSSProperties, type MouseEvent as ReactMouseEvent, type ReactNode } from "react";
import type { LibraryView, Link, LinkInput, Project } from "../types";
import LinkAnalysis, { AnalysisBody } from "./LinkAnalysis";
import ProjectPicker from "./ProjectPicker";
import { useI18n } from "../i18n";
import { documentsApi, projectsApi } from "../api";
import MediaViewer, { formatTime } from "./MediaViewer";
import { useDisplaySettings, useLibraryView } from "../displaySettings";

interface Props {
  links: Link[];
  openId: number | null;
  onReanalyze: (id: number) => Promise<boolean>;
  isAdmin: boolean;
  projects: Project[];
  onUpdate?: (id: number, input: LinkInput) => Promise<boolean>;
  onDelete?: (id: number) => Promise<boolean>;
  onSetProjects?: (id: number, projectIds: number[]) => Promise<boolean>;
  onRemoveFromProject?: (id: number) => Promise<boolean>;
  onError?: (err: unknown) => void;
  emptyText?: string;
  queueIds?: number[];
  onToggleQueue?: (id: number, inQueue: boolean) => void;
  /** Optional left-side control rendered inside the sticky library toolbar (e.g. "+ Add source"). */
  toolbarStart?: ReactNode;
  feedCount?: number;
  feedsPanel?: ReactNode;
  filterStripEnd?: ReactNode;
  onChanged?: () => Promise<void> | void;
  onProjectCreated?: (project: Project) => void;
  preferredLanguages?: string[];
  targetLanguage?: string;
}

const formatSize = (bytes: number) =>
  bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toFixed(1)} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`;

const PlayIcon = () => (
  <svg viewBox="0 0 24 24" width="16" height="16" aria-hidden="true" focusable="false">
    <path d="M8 5.5v13a1 1 0 0 0 1.5.86l10.2-6.5a1 1 0 0 0 0-1.72L9.5 4.64A1 1 0 0 0 8 5.5Z" fill="currentColor" />
  </svg>
);

const EyeIcon = () => (
  <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M2 12s3.8-7 10-7 10 7 10 7-3.8 7-10 7S2 12 2 12Z" />
    <circle cx="12" cy="12" r="3" />
  </svg>
);

const LinkCopyIcon = () => (
  <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71" />
    <path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71" />
  </svg>
);

const CheckIcon = () => (
  <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <polyline points="20 6 9 17 4 12" />
  </svg>
);

const DownloadIcon = () => (
  <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" />
    <polyline points="7 10 12 15 17 10" />
    <line x1="12" y1="15" x2="12" y2="3" />
  </svg>
);

const EditIcon = () => (
  <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M12 20h9" />
    <path d="M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4Z" />
  </svg>
);

const TrashIcon = () => (
  <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M3 6h18" />
    <path d="M8 6V4h8v2" />
    <path d="M19 6l-1 14H6L5 6" />
  </svg>
);

const FolderIcon = () => (
  <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2Z" />
  </svg>
);

const HeadphonesIcon = () => (
  <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M3 18v-6a9 9 0 0 1 18 0v6" />
    <path d="M21 19a2 2 0 0 1-2 2h-1a2 2 0 0 1-2-2v-3a2 2 0 0 1 2-2h3Z" />
    <path d="M3 19a2 2 0 0 0 2 2h1a2 2 0 0 0 2-2v-3a2 2 0 0 0-2-2H3Z" />
  </svg>
);

const ExternalLinkIcon = () => (
  <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6" />
    <polyline points="15 3 21 3 21 9" />
    <line x1="10" y1="14" x2="21" y2="3" />
  </svg>
);

const RefreshIcon = () => (
  <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M21 12a9 9 0 1 1-2.64-6.36" />
    <polyline points="21 3 21 9 15 9" />
  </svg>
);

const FolderMinusIcon = () => (
  <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2Z" />
    <line x1="9" y1="14" x2="15" y2="14" />
  </svg>
);

const ListViewIcon = () => (
  <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true" focusable="false">
    <line x1="4" y1="6" x2="20" y2="6" />
    <line x1="4" y1="12" x2="20" y2="12" />
    <line x1="4" y1="18" x2="20" y2="18" />
  </svg>
);

const ThumbsViewIcon = () => (
  <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <rect x="3" y="4" width="7" height="6" rx="1.5" />
    <line x1="13" y1="6" x2="21" y2="6" />
    <line x1="13" y1="9" x2="19" y2="9" />
    <rect x="3" y="14" width="7" height="6" rx="1.5" />
    <line x1="13" y1="16" x2="21" y2="16" />
    <line x1="13" y1="19" x2="19" y2="19" />
  </svg>
);

const GalleryViewIcon = () => (
  <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <rect x="3" y="3" width="7.5" height="7.5" rx="1.5" />
    <rect x="13.5" y="3" width="7.5" height="7.5" rx="1.5" />
    <rect x="3" y="13.5" width="7.5" height="7.5" rx="1.5" />
    <rect x="13.5" y="13.5" width="7.5" height="7.5" rx="1.5" />
  </svg>
);

const SelectCheckIcon = () => (
  <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <rect x="3" y="3" width="18" height="18" rx="4" />
    <polyline points="8.5 12.2 11 14.7 16 9.5" />
  </svg>
);

const SourceTypeIcon = ({ link }: { link: Link }) => {
  if (link.source_type === "pdf") {
    return (
      <span className="source-type-icon type-pdf" title="PDF" aria-label="PDF">
        <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
          <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8Z" />
          <path d="M14 2v6h6" />
          <line x1="8" y1="13" x2="16" y2="13" />
          <line x1="8" y1="17" x2="13" y2="17" />
        </svg>
      </span>
    );
  }
  if (link.video_id) {
    return (
      <span className="source-type-icon type-youtube" title="YouTube" aria-label="YouTube">
        <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true">
          <path d="M8 5.5v13a1 1 0 0 0 1.5.86l10.2-6.5a1 1 0 0 0 0-1.72L9.5 4.64A1 1 0 0 0 8 5.5Z" fill="currentColor" />
        </svg>
      </span>
    );
  }
  return (
    <span className="source-type-icon type-web" title="Web" aria-label="Web">
      <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
        <circle cx="12" cy="12" r="9" />
        <path d="M3 12h18" />
        <path d="M12 3a14 14 0 0 1 0 18 14 14 0 0 1 0-18Z" />
      </svg>
    </span>
  );
};

/** 16:9 picture (or clean placeholder) with play / eye overlay. */
function Thumbnail({ link, onPlay, label }: { link: Link; onPlay?: () => void; label: string }) {
  const [broken, setBroken] = useState(false);
  const isPdf = link.source_type === "pdf";
  const src = !broken ? link.thumbnail_url : null;
  const host = (() => {
    try {
      return new URL(link.url, "https://x").hostname.replace(/^www\./, "").slice(0, 24);
    } catch {
      return "";
    }
  })();

  const picture = src ? (
    <img src={src} alt="" loading="lazy" decoding="async" referrerPolicy="no-referrer" onError={() => setBroken(true)} />
  ) : (
    <span className={isPdf ? "thumb-placeholder thumb-pdf" : "thumb-placeholder"} aria-hidden="true">
      {isPdf ? "PDF" : link.video_id ? null : host}
    </span>
  );

  return (
    <div className="thumb">
      {picture}
      {isPdf && <span className="thumb-kind">PDF</span>}
      {onPlay && (
        <button type="button" className="thumb-play" onClick={onPlay} aria-label={label} title={label}>
          {isPdf ? <EyeIcon /> : <PlayIcon />}
        </button>
      )}
      {link.duration_seconds ? <span className="thumb-duration">{formatTime(link.duration_seconds)}</span> : null}
    </div>
  );
}

export default function LinkList(props: Props) {
  const { links, openId, onUpdate, onDelete, onReanalyze, isAdmin, projects, onSetProjects, onRemoveFromProject, preferredLanguages, targetLanguage } = props;
  const { t, lang } = useI18n();
  const formatDate = (iso: string) => new Date(iso).toLocaleDateString(lang, { year: "numeric", month: "short", day: "numeric" });
  const [editingId, setEditingId] = useState<number | null>(null);
  const [editTitleDraft, setEditTitleDraft] = useState("");
  const [highlightId, setHighlightId] = useState<number | null>(null);
  const [pickingId, setPickingId] = useState<number | null>(null);
  const [picked, setPicked] = useState<number[]>([]);
  const [savingProjects, setSavingProjects] = useState(false);
  const [copiedId, setCopiedId] = useState<number | null>(null);
  const [summaryModalId, setSummaryModalId] = useState<number | null>(null);
  const [analyzingIds, setAnalyzingIds] = useState<Set<number>>(new Set());
  const [viewingId, setViewingId] = useState<number | null>(null);
  const [query, setQuery] = useState("");
  const [typeFilter, setTypeFilter] = useState<"all" | "youtube" | "pdf" | "web" | "feeds" | "queue">("all");
  const [selectMode, setSelectMode] = useState(false);
  const [selectedIds, setSelectedIds] = useState<Set<number>>(new Set());
  const [bulkProjectId, setBulkProjectId] = useState<string>("");
  const [bulkNewProject, setBulkNewProject] = useState(false);
  const [bulkProjectName, setBulkProjectName] = useState("");
  const [bulkBusy, setBulkBusy] = useState(false);
  const [pendingDelete, setPendingDelete] = useState<{ id: number; title: string } | null>(null);
  const [contextMenu, setContextMenu] = useState<{ linkId: number; x: number; y: number } | null>(null);

  useEffect(() => {
    if (!contextMenu) return;
    const close = () => setContextMenu(null);
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") close();
    };
    document.addEventListener("mousedown", close);
    document.addEventListener("scroll", close, true);
    window.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("mousedown", close);
      document.removeEventListener("scroll", close, true);
      window.removeEventListener("keydown", onKeyDown);
    };
  }, [contextMenu]);

  const openContextMenu = (e: ReactMouseEvent, linkId: number) => {
    e.preventDefault();
    const menuWidth = 220;
    const menuHeight = 290;
    const x = Math.min(e.clientX, Math.max(8, window.innerWidth - menuWidth - 8));
    const y = Math.min(e.clientY, Math.max(8, window.innerHeight - menuHeight - 8));
    setContextMenu({ linkId, x, y });
  };

  const canSelect = !!(onDelete || onSetProjects);

  const toggleSelected = (id: number) => {
    setSelectedIds((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  };

  const exitSelectMode = () => {
    setSelectMode(false);
    setSelectedIds(new Set());
    setBulkProjectId("");
    setBulkNewProject(false);
    setBulkProjectName("");
  };

  const bulkDelete = async () => {
    if (!onDelete || selectedIds.size === 0) return;
    const msg =
      lang === "fr"
        ? `Supprimer ${selectedIds.size} élément(s) de votre bibliothèque ?`
        : `Delete ${selectedIds.size} selected item(s) from your library?`;
    if (!confirm(msg)) return;
    setBulkBusy(true);
    try {
      for (const id of selectedIds) {
        await onDelete(id);
      }
      exitSelectMode();
    } finally {
      setBulkBusy(false);
    }
  };

  const bulkMoveToProject = async (targetProjectId: number) => {
    if (selectedIds.size === 0) return;
    setBulkBusy(true);
    try {
      await projectsApi.addLinks(targetProjectId, [...selectedIds]);
      await props.onChanged?.();
      exitSelectMode();
    } catch (err) {
      props.onError?.(err);
    } finally {
      setBulkBusy(false);
    }
  };

  const bulkCreateAndMove = async () => {
    const name = bulkProjectName.trim();
    if (!name || selectedIds.size === 0) return;
    setBulkBusy(true);
    try {
      const created = await projectsApi.create(name);
      props.onProjectCreated?.(created);
      await projectsApi.addLinks(created.id, [...selectedIds]);
      await props.onChanged?.();
      exitSelectMode();
    } catch (err) {
      props.onError?.(err);
    } finally {
      setBulkBusy(false);
    }
  };

  const display = useDisplaySettings();
  const [view, setView] = useLibraryView(display.defaultView);
  const isGallery = view === "gallery";

  const projectName = (id: number) => projects.find((p) => p.id === id)?.name;
  const openPdf = (link: Link, download: boolean) =>
    documentsApi.open(link, download).catch((err) => (props.onError ? props.onError(err) : alert(String(err))));

  const copyableUrl = (link: Link) => (link.document ? link.document.source_url : link.url);

  const copyUrl = async (link: Link) => {
    const target = copyableUrl(link);
    if (!target) return;
    try {
      await navigator.clipboard.writeText(target);
      setCopiedId(link.id);
      window.setTimeout(() => setCopiedId((cur) => (cur === link.id ? null : cur)), 1600);
    } catch {
      window.prompt(lang === "fr" ? "Copier le lien" : "Copy link", target);
    }
  };

  useEffect(() => {
    if (summaryModalId === null && viewingId === null) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        setSummaryModalId(null);
        setViewingId(null);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [summaryModalId, viewingId]);

  const saveProjects = async (id: number) => {
    if (!onSetProjects) return;
    setSavingProjects(true);
    const ok = await onSetProjects(id, picked);
    setSavingProjects(false);
    if (ok) setPickingId(null);
  };

  const canPlay = (link: Link) => !!link.video_id || link.source_type === "pdf";
  const playLabel = (link: Link) =>
    link.source_type === "pdf"
      ? t("pdfViewerOpen", { title: link.title || link.document?.filename || "PDF" })
      : t("playerPlay", { title: link.title || link.url });
  const toggleViewer = (id: number) => setViewingId((current) => (current === id ? null : id));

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
    return (
      <>
        {props.toolbarStart && (
          <div className="sticky-library-bar">
            <div className="sticky-library-row">{props.toolbarStart}</div>
          </div>
        )}
        <p className="muted">{props.emptyText ?? t("noLinks")}</p>
      </>
    );
  }

  const views: [LibraryView, string, ReactNode][] = [
    ["list", t("viewList"), <ListViewIcon />],
    ["thumbnails", t("viewThumbnails"), <ThumbsViewIcon />],
    ["gallery", t("viewGallery"), <GalleryViewIcon />],
  ];
  const style = {
    "--thumb-w": `${display.listThumbWidth}px`,
    "--card-min": `${Math.max(display.galleryMinWidth, 260)}px`,
  } as CSSProperties;

  const summaryLink = summaryModalId !== null ? links.find((l) => l.id === summaryModalId) ?? null : null;
  const viewingLink = viewingId !== null ? links.find((l) => l.id === viewingId) ?? null : null;
  const copyLabel = lang === "fr" ? "Copier le lien" : "Copy link";
  const copiedLabel = lang === "fr" ? "Lien copié" : "Copied";

  const q = query.trim().toLowerCase();
  const visibleLinks = links.filter((link) => {
    if (typeFilter === "youtube" && !link.video_id) return false;
    if (typeFilter === "pdf" && link.source_type !== "pdf") return false;
    if (typeFilter === "web" && link.source_type !== "web") return false;
    if (typeFilter === "queue" && !props.queueIds?.includes(link.id)) return false;
    if (!q) return true;
    const hay = [
      link.title ?? "",
      link.url,
      link.document?.filename ?? "",
      ...link.project_ids.map((id) => projectName(id) ?? ""),
    ]
      .join(" ")
      .toLowerCase();
    return hay.includes(q);
  });

  const startEdit = (link: Link) => {
    setEditingId(link.id);
    setEditTitleDraft(link.title ?? link.document?.filename ?? "");
    setHighlightId(link.id);
  };

  const closeEdit = () => {
    setEditingId(null);
    window.setTimeout(() => setHighlightId((cur) => (cur === editingId ? null : cur)), 400);
  };

  const submitEdit = (e: React.FormEvent) => {
    e.preventDefault();
    if (editingId === null || !onUpdate) return;
    const target = links.find((l) => l.id === editingId);
    if (!target) return;
    const nextTitle = editTitleDraft.trim();
    const id = target.id;
    setEditingId(null);
    setHighlightId(id);
    window.setTimeout(() => setHighlightId((cur) => (cur === id ? null : cur)), 1600);
    void onUpdate(id, { url: target.url, title: nextTitle });
  };

  useEffect(() => {
    if (editingId === null) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") closeEdit();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  });

  const allSelected = visibleLinks.length > 0 && visibleLinks.every((l) => selectedIds.has(l.id));
  const queueCount = props.queueIds?.length ?? 0;
  const primaryFilterChips: [typeof typeFilter, string][] = [
    ["all", lang === "fr" ? "Tout" : "All"],
    ["youtube", "YouTube"],
    ["pdf", "PDF"],
    ["web", "Web"],
    ...(props.feedsPanel ? ([["feeds", lang === "fr" ? "Flux" : "Feeds"]] as [typeof typeFilter, string][]) : []),
  ];

  return (
    <>
      <div className="sticky-library-bar">
        <div className="sticky-library-row">
          <div className="sticky-bar-left">{props.toolbarStart}</div>

          <div className="library-search">
            <svg width={15} height={15} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" aria-hidden="true">
              <circle cx={11} cy={11} r={7} />
              <line x1={20} y1={20} x2={16.2} y2={16.2} />
            </svg>
            <input
              type="search"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              placeholder={lang === "fr" ? "Rechercher titre, PDF, projet…" : "Search title, PDF, project…"}
              aria-label={lang === "fr" ? "Rechercher dans la bibliothèque" : "Search library"}
            />
          </div>

          <div className="sticky-bar-right">
            {canSelect && (
              <button
                type="button"
                className={selectMode ? "toolbar-ghost-btn active" : "toolbar-ghost-btn"}
                aria-pressed={selectMode}
                data-tip={lang === "fr" ? "Sélectionner plusieurs éléments" : "Select multiple briefs for bulk actions"}
                onClick={() => (selectMode ? exitSelectMode() : setSelectMode(true))}
              >
                <SelectCheckIcon />
                <span>{selectMode ? (lang === "fr" ? "Terminer" : "Done") : lang === "fr" ? "Sélectionner" : "Select"}</span>
              </button>
            )}
            <div className="view-segmented" role="group" aria-label={t("viewLabel")}>
              {views.map(([value, label, icon]) => (
                <button
                  type="button"
                  key={value}
                  className={view === value ? "view-seg-btn active" : "view-seg-btn"}
                  aria-pressed={view === value}
                  aria-label={label}
                  data-tip={label}
                  onClick={() => setView(value)}
                >
                  {icon}
                </button>
              ))}
            </div>
          </div>
        </div>

        <div className="library-filter-row">
          <div className="filter-strip" role="group" aria-label={lang === "fr" ? "Filtrer" : "Filter"}>
            {primaryFilterChips.map(([value, label]) => (
              <button
                key={value}
                type="button"
                className={typeFilter === value ? "filter-tab active" : "filter-tab"}
                aria-pressed={typeFilter === value}
                onClick={() => setTypeFilter(value)}
              >
                <span>{label}</span>
                {value === "feeds" && (props.feedCount ?? 0) > 0 && (
                  <span className="filter-count">{props.feedCount}</span>
                )}
              </button>
            ))}
            {props.onToggleQueue && (
              <>
                <span className="filter-sep" aria-hidden="true" />
                <button
                  type="button"
                  className={typeFilter === "queue" ? "filter-tab filter-queue-tab active" : "filter-tab filter-queue-tab"}
                  aria-pressed={typeFilter === "queue"}
                  data-tip={
                    lang === "fr"
                      ? "Éléments prévus dans votre prochain podcast"
                      : "Queued for your next podcast"
                  }
                  onClick={() => setTypeFilter(typeFilter === "queue" ? "all" : "queue")}
                >
                  <HeadphonesIcon />
                  <span>{lang === "fr" ? "Dans le podcast à créer" : "In podcast to create"}</span>
                  {queueCount > 0 && <span className="filter-count">{queueCount}</span>}
                </button>
              </>
            )}
          </div>
          {props.filterStripEnd}
        </div>

        {selectMode && (
          <div className="bulk-bar">
            <button
              type="button"
              className="secondary small"
              disabled={bulkBusy}
              onClick={() =>
                setSelectedIds(allSelected ? new Set() : new Set(visibleLinks.map((l) => l.id)))
              }
            >
              {allSelected
                ? lang === "fr" ? "Tout désélectionner" : "Clear all"
                : lang === "fr" ? "Tout sélectionner" : "Select all"}
            </button>
            <span className="bulk-count">
              {selectedIds.size} {lang === "fr" ? "sélectionné(s)" : "selected"}
            </span>

            {selectedIds.size > 0 && (
              <div className="bulk-actions">
                {projects.length > 0 && !bulkNewProject && (
                  <div className="bulk-move">
                    <select
                      aria-label={lang === "fr" ? "Déplacer vers un projet" : "Move to project"}
                      value={bulkProjectId}
                      disabled={bulkBusy}
                      onChange={(e) => setBulkProjectId(e.target.value)}
                    >
                      <option value="">{lang === "fr" ? "Déplacer vers…" : "Move to project…"}</option>
                      {projects.map((p) => (
                        <option key={p.id} value={String(p.id)}>
                          {p.name}
                        </option>
                      ))}
                    </select>
                    <button
                      type="button"
                      className="secondary small"
                      disabled={bulkBusy || !bulkProjectId}
                      onClick={() => void bulkMoveToProject(Number(bulkProjectId))}
                    >
                      {lang === "fr" ? "Déplacer" : "Move"}
                    </button>
                  </div>
                )}

                {bulkNewProject ? (
                  <div className="bulk-move">
                    <input
                      type="text"
                      placeholder={lang === "fr" ? "Nouveau projet" : "New project name"}
                      value={bulkProjectName}
                      disabled={bulkBusy}
                      onChange={(e) => setBulkProjectName(e.target.value)}
                      onKeyDown={(e) => {
                        if (e.key === "Enter") {
                          e.preventDefault();
                          void bulkCreateAndMove();
                        }
                      }}
                    />
                    <button
                      type="button"
                      className="small"
                      disabled={bulkBusy || !bulkProjectName.trim()}
                      onClick={() => void bulkCreateAndMove()}
                    >
                      {lang === "fr" ? "Créer & déplacer" : "Create & move"}
                    </button>
                    <button
                      type="button"
                      className="secondary small"
                      disabled={bulkBusy}
                      onClick={() => setBulkNewProject(false)}
                    >
                      {t("cancel")}
                    </button>
                  </div>
                ) : (
                  <button
                    type="button"
                    className="secondary small"
                    disabled={bulkBusy}
                    onClick={() => setBulkNewProject(true)}
                  >
                    + {lang === "fr" ? "Nouveau projet" : "New project"}
                  </button>
                )}

                {onDelete && (
                  <button
                    type="button"
                    className="danger small"
                    disabled={bulkBusy}
                    onClick={() => void bulkDelete()}
                  >
                    {t("delete")}
                  </button>
                )}
              </div>
            )}
          </div>
        )}
      </div>

      {typeFilter === "feeds" && props.feedsPanel ? (
        props.feedsPanel
      ) : visibleLinks.length === 0 ? (
        <p className="muted">{lang === "fr" ? "Aucun résultat pour ce filtre." : "No items match your filter."}</p>
      ) : (
      <ul className={`link-list view-${view}`} style={style}>
        {visibleLinks.map((link) => {
          const shareUrl = copyableUrl(link);
          const inQueue = props.queueIds?.includes(link.id) ?? false;
          const isPdf = link.source_type === "pdf";
          const displayTitle = link.document ? link.title || link.document.filename : link.title || link.url;
          const isSelected = selectedIds.has(link.id);
          const isEditHighlighted = highlightId === link.id || editingId === link.id;

          return (
            <li
              key={link.id}
              id={`link-${link.id}`}
              className={[
                "link-item",
                link.id === openId ? "highlight" : "",
                isEditHighlighted ? "edit-highlight" : "",
                viewingId === link.id ? "viewing" : "",
                isSelected ? "selected" : "",
                selectMode ? "selectable" : "",
              ].join(" ").trim()}
              onClick={selectMode ? () => toggleSelected(link.id) : undefined}
            >
              <>
                  <div className="link-main">
                    {selectMode && (
                      <label
                        className="select-check"
                        onClick={(e) => e.stopPropagation()}
                      >
                        <input
                          type="checkbox"
                          checked={isSelected}
                          onChange={() => toggleSelected(link.id)}
                          aria-label={displayTitle}
                        />
                      </label>
                    )}
                    {view === "list" ? (
                      <SourceTypeIcon link={link} />
                    ) : (
                      <Thumbnail
                        link={link}
                        label={playLabel(link)}
                        onPlay={!selectMode && canPlay(link) ? () => toggleViewer(link.id) : undefined}
                      />
                    )}
                    <div className="link-info">
                      <div className="link-title-row">
                        {isPdf ? (
                          <button
                            type="button"
                            className="link-button link-title"
                            onClick={() => void openPdf(link, false)}
                            onContextMenu={(e) => openContextMenu(e, link.id)}
                            title={lang === "fr" ? "Ouvrir le PDF dans un nouvel onglet" : "Open PDF in a new tab"}
                          >
                            {displayTitle}
                          </button>
                        ) : (
                          <a
                            href={link.url}
                            target="_blank"
                            rel="noopener noreferrer"
                            className="link-title"
                            onContextMenu={(e) => openContextMenu(e, link.id)}
                          >
                            {displayTitle}
                          </a>
                        )}
                      </div>

                      <div className="link-meta">
                        {link.document ? (
                          <span>
                            PDF · {t("pdfPages", { count: link.document.page_count })} · {formatSize(link.document.size_bytes)}
                          </span>
                        ) : (
                          <span>{link.video_id ? "YouTube" : "Web"}</span>
                        )}
                        <span className="meta-sep" aria-hidden="true">·</span>
                        <span>{formatDate(link.created_at)}</span>
                      </div>

                      {onSetProjects && link.project_ids.length > 0 && pickingId !== link.id && (
                        <ul className="chips" aria-label={t("linkProjects")}>
                          {link.project_ids.map((id) => (
                            <li key={id} className="chip static">
                              {projectName(id) ?? "…"}
                            </li>
                          ))}
                        </ul>
                      )}
                    </div>

                    {!isGallery && (
                      <div className="link-actions">
                        {view === "list" && canPlay(link) && (
                          <button
                            type="button"
                            className="icon-btn"
                            onClick={() => toggleViewer(link.id)}
                            aria-label={playLabel(link)}
                            aria-expanded={viewingId === link.id}
                            data-tip={playLabel(link)}
                          >
                            {isPdf ? <EyeIcon /> : <PlayIcon />}
                          </button>
                        )}
                        {shareUrl && (
                          <button
                            type="button"
                            className={copiedId === link.id ? "icon-btn copied" : "icon-btn"}
                            onClick={() => void copyUrl(link)}
                            aria-label={copiedId === link.id ? copiedLabel : copyLabel}
                            data-tip={copiedId === link.id ? copiedLabel : copyLabel}
                          >
                            {copiedId === link.id ? <CheckIcon /> : <LinkCopyIcon />}
                          </button>
                        )}
                        {props.onToggleQueue && canPlay(link) && (
                          <button
                            type="button"
                            className={inQueue ? "icon-btn queue-on" : "icon-btn"}
                            aria-pressed={inQueue}
                            aria-label={inQueue ? t("queueAdded") : t("queueAdd")}
                            data-tip={
                              inQueue
                                ? lang === "fr"
                                  ? "Dans le podcast — cliquer pour retirer"
                                  : "In your next podcast — click to remove"
                                : lang === "fr"
                                  ? "Ajouter à votre prochain podcast"
                                  : "Add to your next podcast episode"
                            }
                            onClick={() => props.onToggleQueue?.(link.id, inQueue)}
                          >
                            <HeadphonesIcon />
                          </button>
                        )}
                        {link.document && (
                          <button
                            type="button"
                            className="icon-btn"
                            aria-label={t("podcastDownload")}
                            data-tip={t("podcastDownload")}
                            onClick={() => void openPdf(link, true)}
                          >
                            <DownloadIcon />
                          </button>
                        )}
                        {onSetProjects && projects.length > 0 && (
                          <button
                            type="button"
                            className="icon-btn"
                            aria-expanded={pickingId === link.id}
                            aria-label={t("linkProjects")}
                            data-tip={t("linkProjects")}
                            onClick={() => {
                              setPickingId(pickingId === link.id ? null : link.id);
                              setPicked(link.project_ids);
                            }}
                          >
                            <FolderIcon />
                          </button>
                        )}
                        {onUpdate && (
                          <button
                            type="button"
                            className="icon-btn"
                            aria-label={t("edit")}
                            data-tip={t("edit")}
                            onClick={() => startEdit(link)}
                          >
                            <EditIcon />
                          </button>
                        )}
                        {onDelete && (
                          <button
                            type="button"
                            className="icon-btn danger-icon"
                            aria-label={t("delete")}
                            data-tip={t("delete")}
                            onClick={() => setPendingDelete({ id: link.id, title: displayTitle })}
                          >
                            <TrashIcon />
                          </button>
                        )}
                      </div>
                    )}
                  </div>

                  {isGallery && (
                    <div className="gallery-footer">
                      <LinkAnalysis
                        link={link}
                        analyzing={analyzingIds.has(link.id)}
                        isAdmin={isAdmin}
                        defaultOpen={false}
                        compact
                        preferredLanguages={preferredLanguages}
                        targetLanguage={targetLanguage}
                        onOpenModal={() => setSummaryModalId(link.id)}
                        onReanalyze={() => void reanalyze(link.id)}
                      />
                      <div className="gallery-icons">
                        {onRemoveFromProject && (
                          <button
                            type="button"
                            className="chat-toggle-btn remove-project-btn"
                            onClick={() => void onRemoveFromProject(link.id)}
                          >
                            {t("removeFromProject")}
                          </button>
                        )}
                        {shareUrl && (
                          <button
                            type="button"
                            className={copiedId === link.id ? "icon-btn copied" : "icon-btn"}
                            onClick={() => void copyUrl(link)}
                            aria-label={copiedId === link.id ? copiedLabel : copyLabel}
                            data-tip={copiedId === link.id ? copiedLabel : copyLabel}
                          >
                            {copiedId === link.id ? <CheckIcon /> : <LinkCopyIcon />}
                          </button>
                        )}
                        {props.onToggleQueue && canPlay(link) && (
                          <button
                            type="button"
                            className={inQueue ? "icon-btn queue-on" : "icon-btn"}
                            aria-pressed={inQueue}
                            aria-label={inQueue ? t("queueAdded") : t("queueAdd")}
                            data-tip={
                              inQueue
                                ? lang === "fr"
                                  ? "Dans le podcast — cliquer pour retirer"
                                  : "In your next podcast — click to remove"
                                : lang === "fr"
                                  ? "Ajouter à votre prochain podcast"
                                  : "Add to your next podcast episode"
                            }
                            onClick={() => props.onToggleQueue?.(link.id, inQueue)}
                          >
                            <HeadphonesIcon />
                          </button>
                        )}
                        {onUpdate && (
                          <button
                            type="button"
                            className="icon-btn"
                            aria-label={t("edit")}
                            data-tip={t("edit")}
                            onClick={() => startEdit(link)}
                          >
                            <EditIcon />
                          </button>
                        )}
                        {onDelete && (
                          <button
                            type="button"
                            className="icon-btn danger-icon"
                            aria-label={t("delete")}
                            data-tip={t("delete")}
                            onClick={() => setPendingDelete({ id: link.id, title: displayTitle })}
                          >
                            <TrashIcon />
                          </button>
                        )}
                      </div>
                    </div>
                  )}

                  {pickingId === link.id && (
                    <div className="project-edit">
                      <ProjectPicker projects={projects} selected={picked} onChange={setPicked} label={t("chooseProjects")} />
                      <div className="row">
                        <button type="button" className="small" disabled={savingProjects} onClick={() => void saveProjects(link.id)}>
                          {savingProjects ? t("saving") : t("save")}
                        </button>
                        <button type="button" className="secondary small" onClick={() => setPickingId(null)}>
                          {t("cancel")}
                        </button>
                      </div>
                    </div>
                  )}

                  {!isGallery && (
                    <LinkAnalysis
                      link={link}
                      analyzing={analyzingIds.has(link.id)}
                      isAdmin={isAdmin}
                      defaultOpen={openId === link.id}
                      preferredLanguages={preferredLanguages}
                      targetLanguage={targetLanguage}
                      onReanalyze={() => void reanalyze(link.id)}
                      extraAction={
                        onRemoveFromProject ? (
                          <button
                            type="button"
                            className="chat-toggle-btn remove-project-btn"
                            onClick={() => void onRemoveFromProject(link.id)}
                          >
                            {t("removeFromProject")}
                          </button>
                        ) : undefined
                      }
                    />
                  )}
                </>
            </li>
          );
        })}
      </ul>
      )}

      {/* Centered Video / PDF Overlay Viewer */}
      {viewingLink && (
        <div
          className="ui-modal-backdrop"
          onClick={(e) => {
            if (e.target === e.currentTarget) setViewingId(null);
          }}
        >
          <div className="ui-modal viewer-modal" role="dialog" aria-modal="true" aria-labelledby="viewer-modal-title">
            <div className="viewer-modal-header">
              <h2 id="viewer-modal-title" className="viewer-modal-title">
                {viewingLink.document ? viewingLink.title || viewingLink.document.filename : viewingLink.title || viewingLink.url}
              </h2>
              <button
                type="button"
                className="ui-modal-close viewer-close"
                aria-label={t("close")}
                onClick={() => setViewingId(null)}
              >
                <svg width={18} height={18} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round">
                  <path d="M18 6 6 18M6 6l12 12" />
                </svg>
              </button>
            </div>
            <div className="viewer-modal-body">
              <MediaViewer
                link={viewingLink}
                isAdmin={isAdmin}
                onClose={() => setViewingId(null)}
                onError={(err) => (props.onError ? props.onError(err) : alert(String(err)))}
              />
            </div>
          </div>
        </div>
      )}

      {/* Gallery Summary Modal */}
      {summaryLink && (
        <div
          className="ui-modal-backdrop"
          onClick={(e) => {
            if (e.target === e.currentTarget) setSummaryModalId(null);
          }}
        >
          <div className="ui-modal summary-modal" role="dialog" aria-modal="true" aria-labelledby="summary-modal-title">
            <button
              type="button"
              className="ui-modal-close"
              aria-label={t("cancel")}
              onClick={() => setSummaryModalId(null)}
            >
              <svg width={18} height={18} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round">
                <path d="M18 6 6 18M6 6l12 12" />
              </svg>
            </button>
            <h2 id="summary-modal-title" className="ui-modal-title">
              {summaryLink.document ? summaryLink.title || summaryLink.document.filename : summaryLink.title || summaryLink.url}
            </h2>
            <div className="summary-modal-body">
              <AnalysisBody
                link={summaryLink}
                analyzing={analyzingIds.has(summaryLink.id)}
                isAdmin={isAdmin}
                preferredLanguages={preferredLanguages}
                targetLanguage={targetLanguage}
                onReanalyze={() => void reanalyze(summaryLink.id)}
              />
            </div>
          </div>
        </div>
      )}
      {/* Right-click context menu for document titles */}
      {contextMenu && (() => {
        const ctxLink = links.find((l) => l.id === contextMenu.linkId);
        if (!ctxLink) return null;
        const ctxIsPdf = ctxLink.source_type === "pdf";
        const ctxTitle = ctxLink.document ? ctxLink.title || ctxLink.document.filename : ctxLink.title || ctxLink.url;
        const ctxInQueue = props.queueIds?.includes(ctxLink.id) ?? false;
        const ctxCanReanalyze = isAdmin || ctxIsPdf || ctxLink.source_type === "web" || ctxLink.analysis_status !== "done";
        return (
          <div
            className="context-menu"
            role="menu"
            style={{ top: contextMenu.y, left: contextMenu.x }}
            onMouseDown={(e) => e.stopPropagation()}
          >
            <button
              type="button"
              className="context-menu-item"
              role="menuitem"
              onClick={() => {
                setContextMenu(null);
                if (ctxIsPdf) void openPdf(ctxLink, false);
                else window.open(ctxLink.url, "_blank", "noopener,noreferrer");
              }}
            >
              <ExternalLinkIcon />
              <span>
                {ctxIsPdf
                  ? (lang === "fr" ? "Ouvrir le PDF" : "Open PDF")
                  : (lang === "fr" ? "Ouvrir la source" : "Open source")}
              </span>
            </button>
            {canPlay(ctxLink) && (
              <button
                type="button"
                className="context-menu-item"
                role="menuitem"
                onClick={() => {
                  setContextMenu(null);
                  toggleViewer(ctxLink.id);
                }}
              >
                {ctxIsPdf ? <EyeIcon /> : <PlayIcon />}
                <span>{ctxIsPdf ? (lang === "fr" ? "Aperçu PDF" : "Preview PDF") : (lang === "fr" ? "Lire la vidéo" : "Play video")}</span>
              </button>
            )}
            {copyableUrl(ctxLink) && (
              <button
                type="button"
                className="context-menu-item"
                role="menuitem"
                onClick={() => {
                  setContextMenu(null);
                  void copyUrl(ctxLink);
                }}
              >
                <LinkCopyIcon />
                <span>{copyLabel}</span>
              </button>
            )}
            {props.onToggleQueue && canPlay(ctxLink) && (
              <button
                type="button"
                className="context-menu-item"
                role="menuitem"
                onClick={() => {
                  setContextMenu(null);
                  props.onToggleQueue?.(ctxLink.id, ctxInQueue);
                }}
              >
                <HeadphonesIcon />
                <span>
                  {ctxInQueue
                    ? (lang === "fr" ? "Retirer du podcast" : "Remove from podcast")
                    : (lang === "fr" ? "Ajouter au podcast" : "Add to podcast")}
                </span>
              </button>
            )}
            {onSetProjects && projects.length > 0 && (
              <button
                type="button"
                className="context-menu-item"
                role="menuitem"
                onClick={() => {
                  setContextMenu(null);
                  setPickingId(ctxLink.id);
                  setPicked(ctxLink.project_ids);
                }}
              >
                <FolderIcon />
                <span>{t("linkProjects")}</span>
              </button>
            )}
            {ctxCanReanalyze && (
              <button
                type="button"
                className="context-menu-item"
                role="menuitem"
                onClick={() => {
                  setContextMenu(null);
                  void reanalyze(ctxLink.id);
                }}
              >
                <RefreshIcon />
                <span>{ctxLink.analysis_status === "none" ? t("analyze") : t("reanalyze")}</span>
              </button>
            )}
            {onUpdate && (
              <button
                type="button"
                className="context-menu-item"
                role="menuitem"
                onClick={() => {
                  setContextMenu(null);
                  startEdit(ctxLink);
                }}
              >
                <EditIcon />
                <span>{t("edit")}</span>
              </button>
            )}
            {(onRemoveFromProject || onDelete) && <div className="context-menu-sep" />}
            {onRemoveFromProject && (
              <button
                type="button"
                className="context-menu-item danger"
                role="menuitem"
                onClick={() => {
                  setContextMenu(null);
                  void onRemoveFromProject(ctxLink.id);
                }}
              >
                <FolderMinusIcon />
                <span>{t("removeFromProject")}</span>
              </button>
            )}
            {onDelete && (
              <button
                type="button"
                className="context-menu-item danger"
                role="menuitem"
                onClick={() => {
                  setContextMenu(null);
                  setPendingDelete({ id: ctxLink.id, title: ctxTitle });
                }}
              >
                <TrashIcon />
                <span>{t("delete")}</span>
              </button>
            )}
          </div>
        );
      })()}
      {/* Compact Rename Item Popup (keeps list stationary and highlights target item) */}
      {editingId !== null && onUpdate && (
        <div
          className="ui-modal-backdrop"
          onClick={(e) => {
            if (e.target === e.currentTarget) closeEdit();
          }}
        >
          <div className="ui-modal" role="dialog" aria-modal="true" aria-labelledby="rename-item-title" style={{ width: "min(420px, 100%)", padding: "22px 24px" }}>
            <button type="button" className="ui-modal-close" aria-label={t("cancel")} onClick={closeEdit}>
              ✕
            </button>
            <h2 id="rename-item-title" className="ui-modal-title">
              {lang === "fr" ? "Modifier le titre" : "Edit title"}
            </h2>
            <form className="edit-popup-form" onSubmit={submitEdit}>
              <input
                type="text"
                value={editTitleDraft}
                onChange={(e) => setEditTitleDraft(e.target.value)}
                maxLength={250}
                autoFocus
                aria-label={lang === "fr" ? "Titre" : "Title"}
              />
              <div className="ui-modal-actions">
                <button type="button" className="secondary" onClick={closeEdit}>
                  {t("cancel")}
                </button>
                <button type="submit">{t("save")}</button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* In-app Delete Confirm Dialog (replaces native confirm()) */}
      {pendingDelete && onDelete && (
        <div
          className="ui-modal-backdrop"
          onClick={(e) => {
            if (e.target === e.currentTarget) setPendingDelete(null);
          }}
        >
          <div className="ui-modal" role="alertdialog" aria-modal="true" aria-labelledby="delete-dialog-title">
            <h2 id="delete-dialog-title" className="ui-modal-title">
              {lang === "fr" ? "Supprimer ce brief ?" : "Delete this brief?"}
            </h2>
            <p className="ui-modal-sub">{t("confirmDelete", { url: pendingDelete.title })}</p>
            <div className="ui-modal-actions">
              <button type="button" className="secondary" onClick={() => setPendingDelete(null)}>
                {t("cancel")}
              </button>
              <button
                type="button"
                className="danger"
                onClick={() => {
                  const target = pendingDelete.id;
                  setPendingDelete(null);
                  void onDelete(target);
                }}
              >
                {t("delete")}
              </button>
            </div>
          </div>
        </div>
      )}
    </>
  );
}
