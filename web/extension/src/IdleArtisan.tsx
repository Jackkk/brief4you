import { useEffect, useState } from "react";

const ARTISAN_MOVES = ["wave", "blink", "tilt", "hop", "spark", "glance"] as const;
type ArtisanMove = (typeof ARTISAN_MOVES)[number];

/**
 * Miniature inline Violet Artisan matching the YouTube watch-page button,
 * performing subtle random idle moves (`wave`, `blink`, `tilt`, `hop`, `spark`, `glance`)
 * and pausing automatically when the panel is hidden.
 */
export function IdleArtisan({ busy = false, size = 24 }: { busy?: boolean; size?: number }) {
  const [move, setMove] = useState<ArtisanMove | undefined>(undefined);

  useEffect(() => {
    if (busy) {
      setMove(undefined);
      return;
    }
    let alive = true;
    let lastMove: ArtisanMove | null = null;
    let moveTimer: number | null = null;
    let resetTimer: number | null = null;

    const clearTimers = () => {
      if (moveTimer !== null) {
        window.clearTimeout(moveTimer);
        moveTimer = null;
      }
      if (resetTimer !== null) {
        window.clearTimeout(resetTimer);
        resetTimer = null;
      }
    };

    const schedule = () => {
      clearTimers();
      if (!alive || document.hidden) return;
      const delay = 3500 + Math.round(Math.random() * 4500);
      moveTimer = window.setTimeout(() => {
        moveTimer = null;
        if (!alive || document.hidden) return;
        const choices = ARTISAN_MOVES.filter((m) => m !== lastMove);
        const next = choices[Math.floor(Math.random() * choices.length)];
        lastMove = next;
        setMove(next);
        resetTimer = window.setTimeout(() => {
          resetTimer = null;
          if (!alive) return;
          setMove((current) => (current === next ? undefined : current));
          schedule();
        }, 1500);
      }, delay);
    };

    const onVisibility = () => {
      if (document.hidden) clearTimers();
      else schedule();
    };

    schedule();
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      alive = false;
      clearTimers();
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [busy]);

  return (
    <span
      className="b4y-artisan-wrap"
      data-move={move}
      data-state={busy ? "busy" : "idle"}
      aria-hidden="true"
    >
      <svg className="b4y-artisan" viewBox="0 0 64 64" width={size} height={size} fill="none" aria-hidden="true">
        <circle cx="32" cy="32" r="30" fill="#F3EEFF" />
        <ellipse cx="32" cy="53" rx="14" ry="3" fill="#5722B8" opacity="0.16" />
        <g className="b4y-artisan-body">
          <rect x="21" y="34" width="16" height="15" rx="7" fill="#5722B8" />
          <ellipse cx="25" cy="50.5" rx="3.3" ry="2.1" fill="#3B1385" />
          <ellipse cx="33" cy="50.5" rx="3.3" ry="2.1" fill="#3B1385" />
          <g className="b4y-artisan-head">
            <circle cx="29" cy="24" r="9.5" fill="#5722B8" />
            <path d="M23 20c2.2-2.5 8.1-2.9 11-0.6" stroke="rgba(255,255,255,0.48)" strokeWidth="2.2" strokeLinecap="round" />
            <g className="b4y-artisan-eyes">
              <circle cx="27.2" cy="24.5" r="1.5" fill="#FFFFFF" />
              <circle cx="32.2" cy="24.5" r="1.5" fill="#FFFFFF" />
            </g>
            <path d="M27.2 28.2c1.4 1.3 3.6 1.3 5 0" stroke="#FFFFFF" strokeWidth="1.5" strokeLinecap="round" />
          </g>
          <g className="b4y-artisan-arm">
            <path d="M36 39c3.5-1.5 6.5-3.5 8.5-7" stroke="#5722B8" strokeWidth="3.6" strokeLinecap="round" />
            <circle cx="45" cy="31" r="2.2" fill="#7C4DFF" />
          </g>
        </g>
        <g className="b4y-artisan-sparks">
          <circle cx="47" cy="18" r="2.6" fill="#7C4DFF" />
          <circle cx="52" cy="24" r="1.8" fill="#A78BFA" />
          <circle cx="15" cy="19" r="1.6" fill="#7C4DFF" />
        </g>
      </svg>
    </span>
  );
}
