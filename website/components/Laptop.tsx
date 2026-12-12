"use client";

import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import { useEffect, useRef, useState } from "react";

// Where the screen sits in the open frame of the 1280×720 video (x 293–987, y 54–453).
// Overnight's own screen is laid over it, so the video's desktop never shows.
const screenBox = { left: "22.9%", top: "7.5%", width: "54.3%", height: "55.4%" } as const;

const lines = [
  { dim: true, text: "❯ claude" },
  { dim: false, text: "> migrate the database layer to Postgres" },
  { dim: true, text: "⏺ Read src/db/schema.ts" },
  { dim: true, text: "⏺ Update src/db/client.ts (+42 −18)" },
  { dim: true, text: "⏺ Bash npm run migrate" },
];

/** What the MacBook's screen shows: Claude Code at work, or a sleeping (dark) screen. */
function Screen({ awake }: { awake: boolean }) {
  return (
    <div className="absolute inset-0 overflow-hidden bg-[#0b0c0e] font-mono [container-type:size]">
      {/* Menu bar, with Overnight's light on the right */}
      <div className="flex h-[6%] items-center justify-end gap-[1.6cqw] bg-white/[.06] px-[2cqw] text-[2.3cqw] text-white/60">
        <span className="flex items-center gap-[0.8cqw]">
          <span className={`h-[1.3cqw] w-[1.3cqw] rounded-full ${awake ? "bg-awake animate-glow" : "bg-white/30"}`} />
          Overnight
        </span>
        <span>2:14 AM</span>
      </div>
      {/* Terminal window */}
      <div className="mx-[3%] mt-[3%] h-[84%] overflow-hidden rounded-[1.2cqw] border border-white/10 bg-[#141518] shadow-[0_2cqw_5cqw_rgba(0,0,0,.6)]">
        <div className="relative flex h-[10%] items-center gap-[0.9cqw] border-b border-white/5 px-[2cqw]">
          <span className="h-[1.4cqw] w-[1.4cqw] rounded-full bg-[#ff5f57]" />
          <span className="h-[1.4cqw] w-[1.4cqw] rounded-full bg-[#febc2e]" />
          <span className="h-[1.4cqw] w-[1.4cqw] rounded-full bg-[#28c840]" />
          <span className="absolute inset-x-0 text-center text-[2.1cqw] text-white/40">api-server — claude</span>
        </div>
        <div className="space-y-[1.6cqw] px-[3cqw] pt-[3cqw] text-[2.9cqw] leading-tight">
          {lines.map((l, i) => (
            <motion.p
              key={l.text}
              initial={{ opacity: 0, y: 4 }}
              animate={{ opacity: 1, y: 0 }}
              transition={{ delay: 0.15 + i * 0.22, duration: 0.3 }}
              className={`truncate ${l.dim ? "text-white/55" : "text-white/90"}`}
            >
              {l.text}
            </motion.p>
          ))}
          <motion.p
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            transition={{ delay: 0.15 + lines.length * 0.22 }}
            className="text-[#e3a06b]"
          >
            ✻ Working… <span className="text-white/40">(12m 04s)</span>
            <span className="ml-[0.6cqw] inline-block h-[2.6cqw] w-[1.3cqw] translate-y-[0.4cqw] bg-white/70 animate-blink" />
          </motion.p>
        </div>
      </div>
      {/* Asleep: the display goes dark */}
      <motion.div
        className="absolute inset-0 bg-black"
        initial={false}
        animate={{ opacity: awake ? 0 : 0.93 }}
        transition={{ duration: 0.6 }}
      />
      {/* A little glass sheen so it sits in the video like a real display */}
      <div className="pointer-events-none absolute inset-0 bg-[linear-gradient(115deg,rgba(255,255,255,.07)_0%,transparent_38%)]" />
    </div>
  );
}

/**
 * A real MacBook (video). Changing `closed` plays the lid shutting or opening; once open,
 * Overnight's own screen is shown on it. `awake` lights the screen and the status light.
 */
export function Laptop({ closed, awake, className = "" }: { closed: boolean; awake: boolean; className?: string }) {
  const reduce = useReducedMotion();
  const openRef = useRef<HTMLVideoElement>(null);
  const closeRef = useRef<HTMLVideoElement>(null);
  // The still underneath (true = closed); the clip for the latest change plays on top of it.
  const [still, setStill] = useState(closed);
  const [playing, setPlaying] = useState<"open" | "close" | null>(null);

  // When `closed` changes, start the matching clip (or, with reduced motion, just jump).
  const [prev, setPrev] = useState(closed);
  if (prev !== closed) {
    setPrev(closed);
    if (reduce) setStill(closed);
    else setPlaying(closed ? "close" : "open");
  }

  useEffect(() => {
    if (!playing) return;
    const v = playing === "close" ? closeRef.current : openRef.current;
    (playing === "close" ? openRef.current : closeRef.current)?.pause();
    if (!v) return;
    v.currentTime = 0;
    v.play().catch(() => {
      // Playback refused (e.g. power saving): just show where it ends up.
      setPlaying(null);
      setStill(playing === "close");
    });
  }, [playing]);

  const ended = (which: "open" | "close") => {
    setStill(which === "close");
    setPlaying((p) => (p === which ? null : p));
  };

  const showScreen = !closed && playing === null && !still;

  return (
    <div className={`relative mx-auto w-full max-w-[640px] ${className}`} aria-hidden="true">
      <div className="relative aspect-video overflow-hidden rounded-[22px] bg-[#16181b] shadow-[0_30px_60px_-24px_rgba(0,0,0,.55)] ring-1 ring-black/10">
        {/* eslint-disable-next-line @next/next/no-img-element -- static export; the still is already sized */}
        <img
          src={still ? "/video/lid-closed.jpg" : "/video/lid-open.jpg"}
          alt=""
          className="absolute inset-0 h-full w-full object-cover"
        />
        <video
          ref={openRef}
          src="/video/lid-open.mp4"
          muted
          playsInline
          preload="auto"
          onEnded={() => ended("open")}
          className={`absolute inset-0 h-full w-full object-cover ${playing === "open" ? "opacity-100" : "opacity-0"}`}
        />
        <video
          ref={closeRef}
          src="/video/lid-close.mp4"
          muted
          playsInline
          preload="auto"
          onEnded={() => ended("close")}
          className={`absolute inset-0 h-full w-full object-cover ${playing === "close" ? "opacity-100" : "opacity-0"}`}
        />

        <AnimatePresence>
          {showScreen && (
            <motion.div
              key="screen"
              className="absolute overflow-hidden rounded-[0.4%]"
              style={screenBox}
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0, transition: { duration: 0.15 } }}
              transition={{ duration: 0.45 }}
            >
              <Screen awake={awake} />
            </motion.div>
          )}
        </AnimatePresence>
      </div>

      {/* Awake light */}
      <motion.span
        className="absolute -bottom-7 left-1/2 h-2 w-2 -translate-x-1/2 rounded-full"
        animate={{
          backgroundColor: awake ? "#34c46f" : "#86857f",
          boxShadow: awake ? "0 0 14px 2px rgba(52,196,111,.8)" : "0 0 0 0 rgba(0,0,0,0)",
        }}
        transition={{ duration: 0.5 }}
      />
    </div>
  );
}
