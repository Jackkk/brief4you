import { useCallback, useEffect, useState } from "react";
import { displaySettingsApi } from "./api";
import type { DisplaySettings, LibraryView } from "./types";

/** Used when the server is older (no endpoint) or unreachable. */
export const FALLBACK_DISPLAY = {
  default_library_view: "thumbnails" as LibraryView,
  list_thumbnail_width: 120,
  gallery_card_min_width: 280,
};

type Listener = (s: DisplaySettings | null) => void;
let cached: DisplaySettings | null = null;
let loading: Promise<void> | null = null;
const listeners = new Set<Listener>();

/** Lets the admin page publish new defaults to the library without a reload. */
export function publishDisplaySettings(settings: DisplaySettings) {
  cached = settings;
  listeners.forEach((l) => l(settings));
}

export function useDisplaySettings() {
  const [settings, setSettings] = useState<DisplaySettings | null>(cached);
  useEffect(() => {
    listeners.add(setSettings);
    if (!cached && !loading) {
      loading = displaySettingsApi
        .get()
        .then(publishDisplaySettings)
        .catch(() => undefined)
        .finally(() => (loading = null));
    }
    return () => {
      listeners.delete(setSettings);
    };
  }, []);
  return {
    defaultView: settings?.default_library_view ?? FALLBACK_DISPLAY.default_library_view,
    listThumbWidth: settings?.list_thumbnail_width ?? FALLBACK_DISPLAY.list_thumbnail_width,
    galleryMinWidth: settings?.gallery_card_min_width ?? FALLBACK_DISPLAY.gallery_card_min_width,
  };
}

const VIEW_KEY = "libraryView";
const VIEWS: LibraryView[] = ["list", "thumbnails", "gallery"];

/** Each person's own choice, kept in this browser; the admin default applies until they pick one. */
export function useLibraryView(defaultView: LibraryView): [LibraryView, (v: LibraryView) => void] {
  const [own, setOwn] = useState<LibraryView | null>(() => {
    const saved = localStorage.getItem(VIEW_KEY) as LibraryView | null;
    return saved && VIEWS.includes(saved) ? saved : null;
  });
  const choose = useCallback((v: LibraryView) => {
    localStorage.setItem(VIEW_KEY, v);
    setOwn(v);
  }, []);
  return [own ?? defaultView, choose];
}
