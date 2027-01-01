import { useCallback, useEffect, useMemo, useState } from "react";
import { textsApi, type UiTextReviewItem, type UiTextReviewResponse } from "../api";
import { useI18n } from "../i18n";
import { languageMeta, STANDARD_LANGUAGES } from "../languages";
import type {
  TextPlatform,
  UiTextChangeInput,
  UiTextHistoryItem,
  UiTextItem,
  UiTextPlaceholderWarning,
} from "../types";

interface Props {
  onError: (err: unknown) => void;
  refreshKey?: number;
}

const LANG_LABELS: Record<string, string> = {
  en: "English",
  fr: "Français",
};

const PLATFORM_LABELS: Record<TextPlatform, { en: string; fr: string }> = {
  shared: { en: "Shared", fr: "Partagé" },
  web: { en: "Web", fr: "Web" },
  extension: { en: "Chrome Ext", fr: "Ext. Chrome" },
  ios: { en: "iOS", fr: "iOS" },
  android: { en: "Android", fr: "Android" },
};

type QuickFilter = "all" | "modified" | "missing";

function fieldId(platform: string, key: string, lang: string): string {
  return `${platform}::${key}::${lang}`;
}

export default function TextsAdminPage({ onError, refreshKey = 0 }: Props) {
  const { lang: uiLang, refreshTexts } = useI18n();
  const fr = uiLang === "fr";

  const [items, setItems] = useState<UiTextItem[]>([]);
  const [languages, setLanguages] = useState<string[]>(["en", "fr"]);
  const [platforms, setPlatforms] = useState<TextPlatform[]>(["shared", "web", "extension", "ios", "android"]);
  const [version, setVersion] = useState<number>(1);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [savedNotice, setSavedNotice] = useState<string | null>(null);
  const [warnings, setWarnings] = useState<UiTextPlaceholderWarning[]>([]);

  // Filters & language selectors
  const [selectedLangs, setSelectedLangs] = useState<string[]>(["en", "fr"]);
  const [platformFilter, setPlatformFilter] = useState<string>("all");
  const [screenFilter, setScreenFilter] = useState<string>("all");
  const [quickFilter, setQuickFilter] = useState<QuickFilter>("all");
  const [search, setSearch] = useState("");
  const [collapsedGroups, setCollapsedGroups] = useState<Record<string, boolean>>({});

  // Unsaved draft edits keyed by `${platform}::${key}::${lang}`
  const [drafts, setDrafts] = useState<Record<string, string>>({});

  // Lazy-loaded history popover per field
  const [openHistoryId, setOpenHistoryId] = useState<string | null>(null);
  const [historyCache, setHistoryCache] = useState<Record<string, UiTextHistoryItem[]>>({});
  const [historyLoadingId, setHistoryLoadingId] = useState<string | null>(null);

  // Add new language modal
  const [addLangOpen, setAddLangOpen] = useState(false);
  const [newLangCode, setNewLangCode] = useState("");
  const [addingLang, setAddingLang] = useState(false);

  // AI naturalness review state & modal
  const [reviewSummaries, setReviewSummaries] = useState<Record<string, { total: number; resolved: number }>>({});
  const [reviewLoadingLang, setReviewLoadingLang] = useState<string | null>(null);
  const [reviewProgressPct, setReviewProgressPct] = useState<number>(0);
  const [reviewModal, setReviewModal] = useState<UiTextReviewResponse | null>(null);
  const [reviewBusyKey, setReviewBusyKey] = useState<string | null>(null);
  const [reviewDrafts, setReviewDrafts] = useState<Record<string, string>>({});
  const [modalOpenHistoryId, setModalOpenHistoryId] = useState<string | null>(null);

  // Check parameters modal (INTERNATIONAL_WORDS + check prompt)
  const [checkParamsOpen, setCheckParamsOpen] = useState(false);
  const [checkWordsText, setCheckWordsText] = useState("");
  const [checkPromptText, setCheckPromptText] = useState("");
  const [checkParamsLoading, setCheckParamsLoading] = useState(false);
  const [checkParamsSaving, setCheckParamsSaving] = useState(false);

  const load = useCallback(
    async (silent = false) => {
      if (!silent) setLoading(true);
      try {
        const res = await textsApi.listAdmin();
        setItems(res.items);
        setLanguages(res.languages);
        setPlatforms(res.platforms);
        setVersion(res.version);
        textsApi.reviewSummaries().then((r) => setReviewSummaries(r.summaries)).catch(() => undefined);
      } catch (err) {
        if (!silent) onError(err);
      } finally {
        if (!silent) setLoading(false);
      }
    },
    [onError],
  );

  useEffect(() => {
    void load(false);
  }, [load]);

  useEffect(() => {
    if (refreshKey > 0) void load(true);
  }, [refreshKey, load]);

  const dirtyEntries = useMemo<UiTextChangeInput[]>(() => {
    const map = new Map<string, UiTextItem>();
    for (const item of items) map.set(`${item.platform}::${item.key}`, item);
    const out: UiTextChangeInput[] = [];
    for (const [id, val] of Object.entries(drafts)) {
      const parts = id.split("::");
      if (parts.length !== 3) continue;
      const [platform, key, lang] = parts;
      const item = map.get(`${platform}::${key}`);
      if (!item) continue;
      if ((item.values[lang] ?? "") !== val) {
        out.push({ key, platform, lang, value: val });
      }
    }
    return out;
  }, [drafts, items]);

  const dirtyCount = dirtyEntries.length;

  const availableScreens = useMemo(() => {
    const set = new Set<string>();
    for (const item of items) {
      if (platformFilter !== "all" && item.platform !== platformFilter) continue;
      set.add(item.screen);
    }
    return Array.from(set).sort();
  }, [items, platformFilter]);

  useEffect(() => {
    if (screenFilter !== "all" && !availableScreens.includes(screenFilter)) {
      setScreenFilter("all");
    }
  }, [availableScreens, screenFilter]);

  const filteredItems = useMemo(() => {
    const q = search.trim().toLowerCase();
    return items.filter((item) => {
      if (platformFilter !== "all" && item.platform !== platformFilter) return false;
      if (screenFilter !== "all" && item.screen !== screenFilter) return false;
      if (quickFilter === "modified" && !Object.values(item.modified).some(Boolean)) return false;
      if (
        quickFilter === "missing" &&
        !languages.some((lg) => !(item.values[lg] ?? "").trim())
      ) {
        return false;
      }
      if (q) {
        const hay = [
          item.key,
          item.screen,
          item.platform,
          ...Object.values(item.values),
          ...Object.values(item.defaults),
        ]
          .join(" ")
          .toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });
  }, [items, platformFilter, screenFilter, quickFilter, search, languages]);

  // Organize filtered items by Platform -> Screen
  const groupedSections = useMemo(() => {
    const groups: { id: string; platform: TextPlatform; screen: string; items: UiTextItem[] }[] = [];
    const byId = new Map<string, { id: string; platform: TextPlatform; screen: string; items: UiTextItem[] }>();
    for (const item of filteredItems) {
      const id = `${item.platform}::${item.screen}`;
      let group = byId.get(id);
      if (!group) {
        group = { id, platform: item.platform, screen: item.screen, items: [] };
        byId.set(id, group);
        groups.push(group);
      }
      group.items.push(item);
    }
    return groups;
  }, [filteredItems]);

  const toggleLang = (lg: string) => {
    setSelectedLangs((prev) => {
      if (prev.includes(lg)) {
        if (prev.length === 1) return prev; // Keep at least one language visible
        return prev.filter((l) => l !== lg);
      }
      return languages.filter((l) => l === lg || prev.includes(l));
    });
  };

  const setDraft = (platform: string, key: string, lang: string, value: string, original: string) => {
    const id = fieldId(platform, key, lang);
    setSavedNotice(null);
    setDrafts((prev) => {
      if (value === original) {
        if (!(id in prev)) return prev;
        const next = { ...prev };
        delete next[id];
        return next;
      }
      return { ...prev, [id]: value };
    });
  };

  const saveAll = async () => {
    if (dirtyEntries.length === 0 || saving) return;
    setSaving(true);
    setSavedNotice(null);
    setWarnings([]);
    try {
      const res = await textsApi.saveAdmin(dirtyEntries);
      setVersion(res.version);
      setWarnings(res.warnings || []);
      setDrafts({});
      setHistoryCache({});
      setOpenHistoryId(null);
      await load(true);
      await refreshTexts();
      setSavedNotice(
        fr
          ? `${res.updated} texte(s) enregistré(s) et diffusé(s) aux clients (v${res.version}).`
          : `${res.updated} text(s) saved & synced to clients (v${res.version}).`,
      );
    } catch (err) {
      onError(err);
    } finally {
      setSaving(false);
    }
  };

  const discardAll = () => {
    setDrafts({});
    setSavedNotice(null);
  };

  const resetField = async (item: UiTextItem, lg: string) => {
    const id = fieldId(item.platform, item.key, lg);
    try {
      const res = await textsApi.reset(item.key, item.platform, lg);
      setVersion(res.version);
      setDrafts((prev) => {
        const next = { ...prev };
        delete next[id];
        return next;
      });
      setHistoryCache((prev) => {
        const next = { ...prev };
        delete next[id];
        return next;
      });
      await load(true);
      await refreshTexts();
      setSavedNotice(fr ? "Valeur par défaut rétablie." : "Default value restored.");
    } catch (err) {
      onError(err);
    }
  };

  const toggleHistory = async (item: UiTextItem, lg: string) => {
    const id = fieldId(item.platform, item.key, lg);
    if (openHistoryId === id) {
      setOpenHistoryId(null);
      return;
    }
    setOpenHistoryId(id);
    if (historyCache[id]) return;
    setHistoryLoadingId(id);
    try {
      const res = await textsApi.history(item.key, item.platform, lg);
      setHistoryCache((prev) => ({ ...prev, [id]: res.items }));
    } catch (err) {
      onError(err);
    } finally {
      setHistoryLoadingId(null);
    }
  };

  const applyHistoryValue = (item: UiTextItem, lg: string, value: string) => {
    setDraft(item.platform, item.key, lg, value, item.values[lg] ?? "");
    setOpenHistoryId(null);
  };

  const toggleGroup = (id: string) => {
    setCollapsedGroups((prev) => ({ ...prev, [id]: !prev[id] }));
  };

  const availableNewLanguages = useMemo(
    () => STANDARD_LANGUAGES.filter((l) => !languages.includes(l.code)),
    [languages],
  );

  const handleAddLanguage = async () => {
    const code = newLangCode || availableNewLanguages[0]?.code;
    if (!code || addingLang) return;
    const meta = languageMeta(code);
    setAddingLang(true);
    try {
      const res = await textsApi.addLanguage(code, meta.label);
      setAddLangOpen(false);
      setNewLangCode("");
      await load(true);
      setSelectedLangs((prev) => (prev.includes(res.lang) ? prev : [...prev, res.lang]));
      setSavedNotice(
        fr
          ? `Langue ${meta.flag} ${meta.label} ajoutée (${res.added} textes traduits).`
          : `Added ${meta.flag} ${meta.label} (${res.added} texts translated).`,
      );
      void refreshTexts();
    } catch (err) {
      onError(err);
    } finally {
      setAddingLang(false);
    }
  };

  const handleOpenCheckParams = async () => {
    setCheckParamsOpen(true);
    setCheckParamsLoading(true);
    try {
      const s = await textsApi.getReviewSettings();
      setCheckWordsText(s.international_words.join(", "));
      setCheckPromptText(s.prompt);
    } catch (err) {
      onError(err);
    } finally {
      setCheckParamsLoading(false);
    }
  };

  const handleSaveCheckParams = async () => {
    setCheckParamsSaving(true);
    try {
      const words = checkWordsText
        .split(/[,\n]+/)
        .map((w) => w.trim().toLowerCase())
        .filter(Boolean);
      const s = await textsApi.saveReviewSettings({ international_words: words, prompt: checkPromptText });
      setCheckWordsText(s.international_words.join(", "));
      setCheckPromptText(s.prompt);
      setCheckParamsOpen(false);
      setSavedNotice(fr ? "Paramètres de check enregistrés." : "Check parameters saved.");
    } catch (err) {
      onError(err);
    } finally {
      setCheckParamsSaving(false);
    }
  };

  const handleResetCheckParams = async () => {
    setCheckParamsSaving(true);
    try {
      const s = await textsApi.resetReviewSettings();
      setCheckWordsText(s.international_words.join(", "));
      setCheckPromptText(s.prompt);
    } catch (err) {
      onError(err);
    } finally {
      setCheckParamsSaving(false);
    }
  };

  const handleOpenReviewModal = async (lg: string) => {
    try {
      const res = await textsApi.reviewItems(lg);
      setReviewSummaries((prev) => ({ ...prev, [lg]: { total: res.total, resolved: res.resolved } }));
      setReviewModal(res);
      setReviewDrafts({});
      setModalOpenHistoryId(null);
    } catch (err) {
      onError(err);
    }
  };

  const handleRunReview = async (lg: string) => {
    const meta = languageMeta(lg);
    setReviewLoadingLang(lg);
    setReviewProgressPct(0);
    const poll = window.setInterval(() => {
      textsApi
        .reviewProgress(lg)
        .then((p) => {
          if (typeof p.percent === "number") setReviewProgressPct(p.percent);
        })
        .catch(() => undefined);
    }, 800);
    try {
      const res = await textsApi.reviewLanguage(lg, meta.label);
      setReviewSummaries((prev) => ({ ...prev, [lg]: { total: res.total, resolved: res.resolved } }));
      setReviewModal(res);
      setReviewDrafts({});
      setModalOpenHistoryId(null);
    } catch (err) {
      onError(err);
    } finally {
      window.clearInterval(poll);
      setReviewLoadingLang(null);
      setReviewProgressPct(0);
    }
  };

  const handleReviewKeep = async (it: UiTextReviewItem) => {
    if (!reviewModal) return;
    const rk = `${it.platform}::${it.key}`;
    setReviewBusyKey(rk);
    try {
      const isCurrentlyReviewed = it.status === "keep" || it.status === "resolved";
      const updated = await textsApi.setReviewKeep(it.key, it.platform, reviewModal.lang, !isCurrentlyReviewed);
      setReviewModal(updated);
      setReviewSummaries((prev) => ({ ...prev, [reviewModal.lang]: { total: updated.total, resolved: updated.resolved } }));
    } catch (err) {
      onError(err);
    } finally {
      setReviewBusyKey(null);
    }
  };

  const handleReviewManualSave = async (it: UiTextReviewItem, nextValue: string) => {
    if (!reviewModal) return;
    const rk = `${it.platform}::${it.key}`;
    setReviewBusyKey(rk);
    try {
      const res = await textsApi.editReviewItem(it.key, it.platform, reviewModal.lang, nextValue);
      setReviewModal(res.review);
      setReviewSummaries((prev) => ({
        ...prev,
        [reviewModal.lang]: { total: res.review.total, resolved: res.review.resolved },
      }));
      setReviewDrafts((prev) => {
        const copy = { ...prev };
        delete copy[rk];
        return copy;
      });
      setItems((prev) =>
        prev.map((row) =>
          row.key === it.key && row.platform === it.platform
            ? {
                ...row,
                values: { ...row.values, [reviewModal.lang]: res.value },
                modified: { ...row.modified, [reviewModal.lang]: res.value !== (row.defaults[reviewModal.lang] ?? "") },
              }
            : row,
        ),
      );
      void refreshTexts();
    } catch (err) {
      onError(err);
    } finally {
      setReviewBusyKey(null);
    }
  };

  const handleReviewTranslate = async (it: UiTextReviewItem) => {
    if (!reviewModal) return;
    const rk = `${it.platform}::${it.key}`;
    const meta = languageMeta(reviewModal.lang);
    setReviewBusyKey(rk);
    try {
      const res = await textsApi.translateReviewItem(it.key, it.platform, reviewModal.lang, meta.label);
      setReviewModal(res.review);
      setReviewSummaries((prev) => ({
        ...prev,
        [reviewModal.lang]: { total: res.review.total, resolved: res.review.resolved },
      }));
      // Reflect the updated translation in the main table without forcing a full reload.
      setItems((prev) =>
        prev.map((row) =>
          row.key === it.key && row.platform === it.platform
            ? {
                ...row,
                values: { ...row.values, [reviewModal.lang]: res.value },
                modified: { ...row.modified, [reviewModal.lang]: res.value !== (row.defaults[reviewModal.lang] ?? "") },
              }
            : row,
        ),
      );
      void refreshTexts();
    } catch (err) {
      onError(err);
    } finally {
      setReviewBusyKey(null);
    }
  };

  const toggleModalHistory = async (it: UiTextReviewItem, lg: string) => {
    const id = fieldId(it.platform, it.key, lg);
    if (modalOpenHistoryId === id) {
      setModalOpenHistoryId(null);
      return;
    }
    setModalOpenHistoryId(id);
    if (historyCache[id]) return;
    setHistoryLoadingId(id);
    try {
      const res = await textsApi.history(it.key, it.platform, lg);
      setHistoryCache((prev) => ({ ...prev, [id]: res.items }));
    } catch (err) {
      onError(err);
    } finally {
      setHistoryLoadingId(null);
    }
  };

  const totalModified = useMemo(
    () => items.filter((i) => Object.values(i.modified).some(Boolean)).length,
    [items],
  );

  return (
    <div className="texts-admin">
      {/* Sticky toolbar: language selectors + filters + always-visible Save button */}
      <div className="texts-sticky-bar card">
        <div className="texts-toolbar-top">
          <div className="texts-lang-group" role="group" aria-label={fr ? "Langues affichées" : "Visible languages"}>
            <span className="texts-bar-label" style={{ paddingBottom: 7 }}>{fr ? "Langues :" : "Languages:"}</span>
            {languages.map((lg) => {
              const active = selectedLangs.includes(lg);
              const meta = languageMeta(lg);
              const sum = reviewSummaries[lg];
              const checking = reviewLoadingLang === lg;
              return (
                <div key={lg} style={{ display: "inline-flex", flexDirection: "column", alignItems: "center", gap: 3 }}>
                  {lg !== "en" && (
                    <div style={{ display: "inline-flex", flexDirection: "column", alignItems: "center", gap: 2 }}>
                      <button
                        type="button"
                        className="texts-pill small"
                        disabled={checking}
                        data-tip={
                          fr
                            ? "Lancer une vérification IA (ignore les textes inchangés et affiche ceux à revoir avec leur statut)."
                            : "Run an AI check (skips unchanged texts and shows flagged items with their status)."
                        }
                        onClick={() => void handleRunReview(lg)}
                        style={{ fontSize: "0.68rem", padding: "1px 8px", fontWeight: 600 }}
                      >
                        {checking ? (
                          <span style={{ display: "inline-flex", alignItems: "center", gap: 4 }}>
                            <span className="spinner" aria-hidden style={{ width: 10, height: 10, borderWidth: 1.5 }} />
                            {reviewProgressPct > 0 ? `${reviewProgressPct}%` : (fr ? "Vérif…" : "Checking…")}
                          </span>
                        ) : (
                          fr ? "Check" : "Check"
                        )}
                      </button>
                      {sum && sum.total > 0 && (
                        <button
                          type="button"
                          className="texts-pill small"
                          data-tip={
                            fr
                              ? "Ouvrir la liste des textes signalés (revus / total)."
                              : "Open the list of flagged texts (reviewed / total)."
                          }
                          onClick={() => void handleOpenReviewModal(lg)}
                          style={{ fontSize: "0.68rem", padding: "1px 6px" }}
                        >
                          {`${fr ? "À revoir" : "Review"} ${sum.resolved}/${sum.total}`}
                        </button>
                      )}
                    </div>
                  )}
                  <button
                    type="button"
                    className={active ? "texts-pill active" : "texts-pill"}
                    aria-pressed={active}
                    onClick={() => toggleLang(lg)}
                  >
                    {meta.flag} {lg.toUpperCase()} · {LANG_LABELS[lg] ?? meta.label}
                  </button>
                </div>
              );
            })}
            <button
              type="button"
              className="texts-pill"
              onClick={() => {
                setNewLangCode(availableNewLanguages[0]?.code ?? "");
                setAddLangOpen(true);
              }}
              data-tip={fr ? "Ajouter une langue et traduire tous les textes anglais par IA" : "Add a language and AI-translate all English texts"}
            >
              + {fr ? "Ajouter une langue" : "Add language"}
            </button>
            <button
              type="button"
              className="texts-pill"
              onClick={() => void handleOpenCheckParams()}
              data-tip={fr ? "Modifier les mots internationaux et le prompt de vérification" : "Edit international words and the check prompt"}
            >
              {fr ? "Paramètres check" : "Check parameters"}
            </button>
          </div>

          <div className="texts-save-group">
            <span className="muted small-text">
              v{version} · {items.length} {fr ? "clés" : "keys"} · {totalModified} {fr ? "modifiée(s)" : "modified"}
            </span>
            {dirtyCount > 0 && (
              <button type="button" className="secondary small" onClick={discardAll} disabled={saving}>
                {fr ? "Annuler" : "Discard"} ({dirtyCount})
              </button>
            )}
            <button
              type="button"
              className="texts-save-btn"
              disabled={dirtyCount === 0 || saving}
              onClick={() => void saveAll()}
            >
              {saving
                ? fr
                  ? "Enregistrement…"
                  : "Saving…"
                : dirtyCount > 0
                  ? fr
                    ? `Enregistrer (${dirtyCount})`
                    : `Save changes (${dirtyCount})`
                  : fr
                    ? "Enregistrer"
                    : "Save changes"}
            </button>
          </div>
        </div>

        <div className="texts-toolbar-filters">
          <input
            type="search"
            className="texts-search"
            placeholder={fr ? "Rechercher une clé ou un texte…" : "Search key or text…"}
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />

          <select
            value={platformFilter}
            onChange={(e) => setPlatformFilter(e.target.value)}
            aria-label={fr ? "Plateforme" : "Platform"}
          >
            <option value="all">{fr ? "Toutes plateformes" : "All platforms"}</option>
            {platforms.map((p) => (
              <option key={p} value={p}>
                {fr ? PLATFORM_LABELS[p].fr : PLATFORM_LABELS[p].en}
              </option>
            ))}
          </select>

          <select
            value={screenFilter}
            onChange={(e) => setScreenFilter(e.target.value)}
            aria-label={fr ? "Écran" : "Screen"}
          >
            <option value="all">{fr ? "Tous les écrans" : "All screens"}</option>
            {availableScreens.map((sc) => (
              <option key={sc} value={sc}>
                {sc}
              </option>
            ))}
          </select>

          <div className="texts-quick-filters" role="group">
            {(["all", "modified", "missing"] as QuickFilter[]).map((f) => (
              <button
                key={f}
                type="button"
                className={quickFilter === f ? "texts-pill small active" : "texts-pill small"}
                onClick={() => setQuickFilter(f)}
              >
                {f === "all"
                  ? fr
                    ? "Tout"
                    : "All"
                  : f === "modified"
                    ? fr
                      ? "Modifiés"
                      : "Modified"
                    : fr
                      ? "Vides"
                      : "Missing"}
              </button>
            ))}
          </div>
        </div>

        {savedNotice && <div className="texts-notice-ok">{savedNotice}</div>}

        {warnings.length > 0 && (
          <div className="texts-warning-box" role="status">
            <strong>
              {fr
                ? "Attention : des variables dynamiques (ex: {date}, {count}, %@) ont été retirées :"
                : "Heads up: some dynamic variables (e.g. {date}, {count}, %@) were removed:"}
            </strong>
            <ul>
              {warnings.map((w, idx) => (
                <li key={`${w.platform}-${w.key}-${w.lang}-${idx}`}>
                  <code>{w.key}</code> ({w.platform}, {w.lang.toUpperCase()}):{" "}
                  {fr ? "manquant" : "missing"} {w.missing.join(", ")}
                </li>
              ))}
            </ul>
          </div>
        )}
      </div>

      {loading ? (
        <p className="muted">{fr ? "Chargement des textes…" : "Loading texts…"}</p>
      ) : groupedSections.length === 0 ? (
        <div className="card">
          <p className="muted" style={{ margin: 0 }}>
            {fr ? "Aucun texte ne correspond à ces filtres." : "No texts match these filters."}
          </p>
        </div>
      ) : (
        <div className="texts-groups">
          {groupedSections.map((group) => {
            const collapsed = !!collapsedGroups[group.id];
            const platLabel = fr ? PLATFORM_LABELS[group.platform].fr : PLATFORM_LABELS[group.platform].en;
            return (
              <section key={group.id} className="card texts-group-card">
                <button
                  type="button"
                  className="texts-group-header"
                  onClick={() => toggleGroup(group.id)}
                  aria-expanded={!collapsed}
                >
                  <span className="texts-group-title">
                    <span className="texts-platform-badge">{platLabel}</span>
                    <strong>{group.screen}</strong>
                  </span>
                  <span className="muted small-text">
                    {group.items.length} {fr ? "élément(s)" : "item(s)"} {collapsed ? "▸" : "▾"}
                  </span>
                </button>

                {!collapsed && (
                  <div className="texts-list">
                    {group.items.map((item) => {
                      const anyModified = Object.values(item.modified).some(Boolean);
                      return (
                        <div key={`${item.platform}::${item.key}`} className="texts-row">
                          <div className="texts-row-meta">
                            <code className="texts-key">{item.key}</code>
                            <div className="texts-meta-badges">
                              {anyModified && (
                                <span className="texts-badge-mod">
                                  {fr ? "Modifié" : "Modified"}
                                </span>
                              )}
                              {item.placeholders.length > 0 && (
                                <span
                                  className="texts-badge-ph"
                                  title={
                                    fr
                                      ? "Valeurs dynamiques remplacées automatiquement par l'app"
                                      : "Dynamic values filled in automatically by the app"
                                  }
                                >
                                  {item.placeholders.join(" ")}
                                </span>
                              )}
                              {item.max_length && (
                                <span className="muted small-text">max {item.max_length}</span>
                              )}
                            </div>
                          </div>

                          <div
                            className="texts-fields-grid"
                            style={{
                              gridTemplateColumns:
                                selectedLangs.length === 1
                                  ? "1fr"
                                  : `repeat(${selectedLangs.length}, minmax(0, 1fr))`,
                            }}
                          >
                            {selectedLangs.map((lg) => {
                              const id = fieldId(item.platform, item.key, lg);
                              const serverVal = item.values[lg] ?? "";
                              const val = id in drafts ? drafts[id] : serverVal;
                              const isDirty = id in drafts && drafts[id] !== serverVal;
                              const isMod = !!item.modified[lg];
                              const histCount = item.history_counts[lg] ?? 0;
                              const useTextarea =
                                val.length > 65 || val.includes("\n") || (item.defaults[lg] ?? "").length > 65;
                              const histOpen = openHistoryId === id;
                              const histItems = historyCache[id] ?? [];

                              return (
                                <div key={lg} className={`texts-field ${isDirty ? "dirty" : ""}`}>
                                  <div className="texts-field-head">
                                    <span className="texts-lang-tag">{lg.toUpperCase()}</span>
                                    <div className="texts-field-actions">
                                      <button
                                        type="button"
                                        className="texts-icon-btn"
                                        title={
                                          fr
                                            ? "Voir les valeurs précédentes"
                                            : "Show previous values"
                                        }
                                        onClick={() => void toggleHistory(item, lg)}
                                      >
                                        ↺ {histCount > 0 ? histCount : ""}
                                      </button>
                                      {isMod && (
                                        <button
                                          type="button"
                                          className="texts-icon-btn"
                                          title={
                                            fr
                                              ? "Rétablir le texte par défaut"
                                              : "Reset to default text"
                                          }
                                          onClick={() => void resetField(item, lg)}
                                        >
                                          {fr ? "Défaut" : "Reset"}
                                        </button>
                                      )}
                                    </div>
                                  </div>

                                  {useTextarea ? (
                                    <textarea
                                      rows={Math.min(5, Math.max(2, Math.ceil(val.length / 60)))}
                                      value={val}
                                      maxLength={item.max_length ?? undefined}
                                      onChange={(e) =>
                                        setDraft(item.platform, item.key, lg, e.target.value, serverVal)
                                      }
                                    />
                                  ) : (
                                    <input
                                      type="text"
                                      value={val}
                                      maxLength={item.max_length ?? undefined}
                                      onChange={(e) =>
                                        setDraft(item.platform, item.key, lg, e.target.value, serverVal)
                                      }
                                    />
                                  )}

                                  {histOpen && (
                                    <div className="texts-history-popover">
                                      <div className="texts-history-head">
                                        <strong>
                                          {fr ? "Historique" : "Previous values"} ({lg.toUpperCase()})
                                        </strong>
                                        <button
                                          type="button"
                                          className="texts-icon-btn"
                                          onClick={() => setOpenHistoryId(null)}
                                        >
                                          ✕
                                        </button>
                                      </div>
                                      {historyLoadingId === id ? (
                                        <p className="muted small-text" style={{ margin: "6px 0" }}>
                                          {fr ? "Chargement…" : "Loading…"}
                                        </p>
                                      ) : histItems.length === 0 ? (
                                        <p className="muted small-text" style={{ margin: "6px 0" }}>
                                          {fr
                                            ? "Aucune modification enregistrée pour ce champ."
                                            : "No previous values recorded yet."}
                                        </p>
                                      ) : (
                                        <ul className="texts-history-list">
                                          {histItems.map((h) => (
                                            <li key={h.id} className="texts-history-item">
                                              <div className="texts-history-val">{h.value || <em>(empty)</em>}</div>
                                              <div className="texts-history-meta">
                                                <span className="muted small-text">
                                                  {new Date(h.changed_at).toLocaleString(uiLang)}
                                                  {h.changed_by ? ` · ${h.changed_by}` : ""}
                                                </span>
                                                <button
                                                  type="button"
                                                  className="secondary small"
                                                  onClick={() => applyHistoryValue(item, lg, h.value)}
                                                >
                                                  {fr ? "Utiliser" : "Use"}
                                                </button>
                                              </div>
                                            </li>
                                          ))}
                                        </ul>
                                      )}
                                    </div>
                                  )}
                                </div>
                              );
                            })}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                )}
              </section>
            );
          })}
        </div>
      )}

      {/* Add new language modal */}
      {addLangOpen && (
        <div
          className="modal-backdrop"
          role="dialog"
          aria-modal="true"
          aria-label={fr ? "Ajouter une langue" : "Add language"}
          onClick={() => !addingLang && setAddLangOpen(false)}
        >
          <div className="modal card" style={{ maxWidth: 420, width: "100%", display: "flex", flexDirection: "column", gap: 14 }} onClick={(e) => e.stopPropagation()}>
            <h3 style={{ margin: 0 }}>{fr ? "Ajouter une langue" : "Add a language"}</h3>
            <p className="muted small-text" style={{ margin: 0 }}>
              {fr
                ? "Tous les textes anglais seront traduits automatiquement par IA dans la langue choisie."
                : "All English UI texts will be automatically translated with AI into the chosen language."}
            </p>
            <select
              value={newLangCode || availableNewLanguages[0]?.code || ""}
              onChange={(e) => setNewLangCode(e.target.value)}
              disabled={addingLang}
              aria-label={fr ? "Langue" : "Language"}
            >
              {availableNewLanguages.map((l) => (
                <option key={l.code} value={l.code}>
                  {l.flag} {l.label} ({l.code})
                </option>
              ))}
            </select>
            <div className="row" style={{ justifyContent: "flex-end", gap: 8 }}>
              <button type="button" className="secondary small" disabled={addingLang} onClick={() => setAddLangOpen(false)}>
                {fr ? "Annuler" : "Cancel"}
              </button>
              <button type="button" className="small" disabled={addingLang || availableNewLanguages.length === 0} onClick={() => void handleAddLanguage()}>
                {addingLang
                  ? fr ? "Traduction en cours…" : "Translating…"
                  : fr ? "Ajouter et traduire" : "Add & translate"}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Review modal */}
      {reviewModal && (
        <div
          className="modal-backdrop"
          role="dialog"
          aria-modal="true"
          aria-label={fr ? "À revoir" : "Review"}
          onClick={() => setReviewModal(null)}
        >
          <div
            className="modal card"
            style={{ maxWidth: 820, width: "100%", maxHeight: "85vh", overflowY: "auto", display: "flex", flexDirection: "column", gap: 12 }}
            onClick={(e) => e.stopPropagation()}
          >
            <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: 8 }}>
              <div>
                <h3 style={{ margin: 0 }}>
                  {languageMeta(reviewModal.lang).flag} {fr ? "À revoir" : "Review"} — {reviewModal.resolved}/{reviewModal.total}
                </h3>
                {reviewModal.checked_count !== undefined && (
                  <p className="muted small-text" style={{ margin: "2px 0 0" }}>
                    {fr
                      ? `${reviewModal.checked_count} vérifié(s) · ${reviewModal.skipped_count ?? 0} inchangé(s) ignoré(s)`
                      : `${reviewModal.checked_count} checked · ${reviewModal.skipped_count ?? 0} unchanged skipped`}
                  </p>
                )}
              </div>
              <button type="button" className="secondary small" onClick={() => setReviewModal(null)}>
                {fr ? "Fermer" : "Close"}
              </button>
            </div>

            {reviewModal.items.length === 0 ? (
              <p className="muted">{fr ? "Aucun texte signalé pour cette langue." : "No flagged texts for this language."}</p>
            ) : (
              <ul style={{ listStyle: "none", padding: 0, margin: 0, display: "flex", flexDirection: "column", gap: 10 }}>
                {reviewModal.items.map((it) => {
                  const rk = `${it.platform}::${it.key}`;
                  const isBusy = reviewBusyKey === rk;
                  const isReviewed = it.status === "keep" || it.status === "resolved";
                  const draftVal = rk in reviewDrafts ? reviewDrafts[rk] : it.target;
                  const isEdited = rk in reviewDrafts && reviewDrafts[rk] !== it.target;
                  const histId = fieldId(it.platform, it.key, reviewModal.lang);
                  const histOpen = modalOpenHistoryId === histId;
                  const histItems = historyCache[histId] ?? [];
                  return (
                    <li key={rk} className="card" style={{ padding: 12, display: "flex", flexDirection: "column", gap: 10 }}>
                      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: 8 }}>
                        <span className="small-text muted">
                          <strong>{it.platform}</strong> · {it.screen}
                        </span>
                        <label
                          style={{
                            display: "inline-flex",
                            alignItems: "center",
                            gap: 8,
                            cursor: isBusy ? "wait" : "pointer",
                            fontSize: "0.82rem",
                            fontWeight: 600,
                            color: isReviewed ? "#15803d" : "var(--muted)",
                            userSelect: "none",
                          }}
                        >
                          <span>{fr ? "Revu" : "Reviewed"}</span>
                          <button
                            type="button"
                            role="switch"
                            aria-checked={isReviewed}
                            aria-label={fr ? "Revu" : "Reviewed"}
                            disabled={isBusy}
                            onClick={() => void handleReviewKeep(it)}
                            style={{
                              position: "relative",
                              width: 40,
                              height: 22,
                              borderRadius: 999,
                              border: "none",
                              padding: 0,
                              background: isReviewed ? "#16a34a" : "#cbd5e1",
                              transition: "background 0.16s ease",
                              cursor: isBusy ? "wait" : "pointer",
                            }}
                          >
                            <span
                              style={{
                                position: "absolute",
                                top: 2,
                                left: isReviewed ? 20 : 2,
                                width: 18,
                                height: 18,
                                borderRadius: "50%",
                                background: "#fff",
                                boxShadow: "0 1px 3px rgba(0,0,0,0.2)",
                                transition: "left 0.16s ease",
                              }}
                            />
                          </button>
                        </label>
                      </div>
                      <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: 12, alignItems: "start" }}>
                        <div>
                          <div className="small-text muted" style={{ marginBottom: 4 }}>EN</div>
                          <div style={{ fontSize: "0.9rem", lineHeight: 1.4 }}>{it.en}</div>
                        </div>
                        <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
                          <div className="small-text muted">{reviewModal.lang.toUpperCase()}</div>
                          <textarea
                            value={draftVal}
                            rows={Math.max(2, Math.ceil(draftVal.length / 45))}
                            disabled={isBusy}
                            onChange={(e) => setReviewDrafts((prev) => ({ ...prev, [rk]: e.target.value }))}
                            onBlur={() => {
                              if (isEdited) void handleReviewManualSave(it, draftVal);
                            }}
                            style={{ width: "100%", fontSize: "0.9rem", fontWeight: 600 }}
                            aria-label={`${it.platform} ${it.screen} (${reviewModal.lang})`}
                          />
                          <div className="row" style={{ gap: 6, flexWrap: "wrap" }}>
                            <button
                              type="button"
                              className="small"
                              disabled={isBusy}
                              onClick={() => void handleReviewTranslate(it)}
                            >
                              {isBusy ? "…" : fr ? "Traduire depuis l'anglais" : "Translate from English"}
                            </button>
                            <button
                              type="button"
                              className="secondary small"
                              onClick={() => void toggleModalHistory(it, reviewModal.lang)}
                              data-tip={fr ? "Voir l'historique" : "Show history"}
                            >
                              {fr ? "Historique" : "History"}
                            </button>
                            {isEdited && (
                              <button
                                type="button"
                                className="small"
                                disabled={isBusy}
                                onClick={() => void handleReviewManualSave(it, draftVal)}
                              >
                                {isBusy ? "…" : fr ? "Enregistrer" : "Save"}
                              </button>
                            )}
                          </div>
                        </div>
                      </div>
                      {!isReviewed && it.note && (
                        <div className="small-text muted" style={{ fontStyle: "italic" }}>
                          {it.note}
                          {it.suggestion ? ` → “${it.suggestion}”` : ""}
                        </div>
                      )}
                      {histOpen && (
                        <div className="texts-history" style={{ marginTop: 4 }}>
                          {historyLoadingId === histId ? (
                            <span className="small-text muted">{fr ? "Chargement…" : "Loading…"}</span>
                          ) : histItems.length === 0 ? (
                            <span className="small-text muted">{fr ? "Aucun historique." : "No previous values."}</span>
                          ) : (
                            <ul className="texts-history-list">
                              {histItems.map((h) => (
                                <li key={h.id} className="texts-history-item">
                                  <span className="texts-history-val">{h.value}</span>
                                  <span className="small-text muted">
                                    {new Date(h.changed_at).toLocaleString(uiLang)}
                                    {h.changed_by ? ` · ${h.changed_by}` : ""}
                                  </span>
                                </li>
                              ))}
                            </ul>
                          )}
                        </div>
                      )}
                    </li>
                  );
                })}
              </ul>
            )}
          </div>
        </div>
      )}

      {/* Check parameters modal (INTERNATIONAL_WORDS + check prompt) */}
      {checkParamsOpen && (
        <div
          className="modal-backdrop"
          role="dialog"
          aria-modal="true"
          aria-label={fr ? "Paramètres check" : "Check parameters"}
          onClick={() => !checkParamsSaving && setCheckParamsOpen(false)}
        >
          <div
            className="modal card"
            style={{ maxWidth: 680, width: "100%", maxHeight: "85vh", overflowY: "auto", display: "flex", flexDirection: "column", gap: 14 }}
            onClick={(e) => e.stopPropagation()}
          >
            <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: 8 }}>
              <h3 style={{ margin: 0 }}>{fr ? "Paramètres check" : "Check parameters"}</h3>
              <button type="button" className="secondary small" disabled={checkParamsSaving} onClick={() => setCheckParamsOpen(false)}>
                {fr ? "Fermer" : "Close"}
              </button>
            </div>
            {checkParamsLoading ? (
              <p className="muted">{fr ? "Chargement…" : "Loading…"}</p>
            ) : (
              <>
                <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
                  <label className="small-text" style={{ fontWeight: 600 }}>
                    {fr ? "Mots internationaux (séparés par des virgules)" : "INTERNATIONAL_WORDS (comma-separated)"}
                  </label>
                  <p className="muted small-text" style={{ margin: 0 }}>
                    {fr
                      ? "La présence de ces mots ne suffit jamais à déclencher un signalement."
                      : "The presence of these words alone never triggers a review flag."}
                  </p>
                  <textarea
                    value={checkWordsText}
                    rows={4}
                    onChange={(e) => setCheckWordsText(e.target.value)}
                    disabled={checkParamsSaving}
                  />
                </div>
                <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
                  <label className="small-text" style={{ fontWeight: 600 }}>
                    {fr ? "Prompt de vérification" : "Check prompt"}
                  </label>
                  <p className="muted small-text" style={{ margin: 0 }}>
                    {fr
                      ? "Variables disponibles : {target_label}, {target_lang}, {intl_list}"
                      : "Available placeholders: {target_label}, {target_lang}, {intl_list}"}
                  </p>
                  <textarea
                    value={checkPromptText}
                    rows={8}
                    onChange={(e) => setCheckPromptText(e.target.value)}
                    disabled={checkParamsSaving}
                  />
                </div>
                <div className="row" style={{ justifyContent: "space-between", gap: 8 }}>
                  <button
                    type="button"
                    className="secondary small"
                    disabled={checkParamsSaving}
                    onClick={() => void handleResetCheckParams()}
                  >
                    {fr ? "Réinitialiser par défaut" : "Reset to default"}
                  </button>
                  <div className="row" style={{ gap: 8 }}>
                    <button
                      type="button"
                      className="secondary small"
                      disabled={checkParamsSaving}
                      onClick={() => setCheckParamsOpen(false)}
                    >
                      {fr ? "Annuler" : "Cancel"}
                    </button>
                    <button
                      type="button"
                      className="small"
                      disabled={checkParamsSaving}
                      onClick={() => void handleSaveCheckParams()}
                    >
                      {checkParamsSaving ? (fr ? "Enregistrement…" : "Saving…") : (fr ? "Enregistrer" : "Save")}
                    </button>
                  </div>
                </div>
              </>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
