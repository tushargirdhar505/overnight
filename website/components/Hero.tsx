"use client";

import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import Image from "next/image";
import { useEffect, useState } from "react";
import { site } from "@/lib/site";
import { DownloadButton, GhostButton } from "./Buttons";
import { Laptop } from "./Laptop";

// The hero scene loops through a night in four beats.
const beats = [
  // The open beat includes the lid opening (2.8 s of video) and time to read the screen;
  // the first closed beat is mostly the lid shutting.
  { closed: false, chip: "Claude · api-server · working", phone: null, ms: 6200 },
  { closed: true, chip: "Lid closed · still awake · 81%", phone: null, ms: 3600 },
  { closed: true, chip: "Lid closed · still awake · 74%", phone: "ask", ms: 2800 },
  { closed: true, chip: "Lid closed · still awake · 74%", phone: "allowed", ms: 2800 },
] as const;

export function Hero() {
  const reduce = useReducedMotion();
  const [beat, setBeat] = useState(0);
  useEffect(() => {
    if (reduce) return;
    const t = setTimeout(() => setBeat((b) => (b + 1) % beats.length), beats[beat].ms);
    return () => clearTimeout(t);
  }, [reduce, beat]);
  const b = beats[reduce ? 2 : beat];

  return (
    <section className="relative overflow-hidden px-5 pt-14 pb-20 sm:pt-20">
      {/* Drifting smoke, after the icon */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute top-[-10%] left-1/2 h-[620px] w-[620px] -translate-x-1/2 rounded-full bg-black/[.16] blur-[90px] animate-drift" />
        <div className="absolute top-[30%] left-[18%] h-[380px] w-[380px] rounded-full bg-black/[.09] blur-[80px] animate-drift-slow" />
        <div className="absolute top-[38%] right-[14%] h-[420px] w-[420px] rounded-full bg-black/[.08] blur-[90px] animate-drift" />
      </div>

      <div className="mx-auto max-w-[1100px] text-center">
        <motion.div
          initial={reduce ? false : { opacity: 0, scale: 0.9, y: 10 }}
          animate={{ opacity: 1, scale: 1, y: 0 }}
          transition={{ duration: 0.9, ease: [0.22, 1, 0.36, 1] }}
          className="mx-auto mb-8 w-fit"
        >
          <motion.div animate={reduce ? undefined : { y: [0, -8, 0] }} transition={{ duration: 6, repeat: Infinity, ease: "easeInOut" }}>
            <Image
              src="/icon-512.png"
              alt="Overnight app icon"
              width={150}
              height={150}
              priority
              className="drop-shadow-[0_24px_36px_rgba(0,0,0,.22)]"
            />
          </motion.div>
        </motion.div>

        <motion.p
          initial={reduce ? false : { opacity: 0, y: 10 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.15, duration: 0.6 }}
          className="inline-flex items-center gap-2.5 rounded-full border border-line bg-card/80 px-4 py-1.5 text-[14px] text-ink-2 backdrop-blur"
        >
          <span className="h-2 w-2 rounded-full bg-awake animate-glow" />
          For Claude Code and Codex on macOS
        </motion.p>

        <h1 className="mt-7 font-wide text-[clamp(44px,8.6vw,104px)] leading-[0.95] font-extrabold tracking-[-0.05em]">
          {["Lid closed."].map((line) => (
            <motion.span
              key={line}
              className="block"
              initial={reduce ? false : { opacity: 0, y: 30, filter: "blur(10px)" }}
              animate={{ opacity: 1, y: 0, filter: "blur(0px)" }}
              transition={{ delay: 0.25, duration: 0.9, ease: [0.22, 1, 0.36, 1] }}
            >
              {line}
            </motion.span>
          ))}
          <motion.span
            className="block text-ink-3"
            initial={reduce ? false : { opacity: 0, y: 30, filter: "blur(10px)" }}
            animate={{ opacity: 1, y: 0, filter: "blur(0px)" }}
            transition={{ delay: 0.45, duration: 0.9, ease: [0.22, 1, 0.36, 1] }}
          >
            Agents still working.
          </motion.span>
        </h1>

        <motion.p
          initial={reduce ? false : { opacity: 0, y: 14 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.65, duration: 0.7 }}
          className="mx-auto mt-7 max-w-[620px] text-[19px] leading-relaxed text-ink-2"
        >
          Overnight keeps your coding agents running after you shut your MacBook. Their permission questions come to your
          phone, and the Mac goes back to sleep as soon as the work is finished.
        </motion.p>

        <motion.div
          initial={reduce ? false : { opacity: 0, y: 14 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ delay: 0.8, duration: 0.7 }}
          className="mt-9 flex flex-col items-center justify-center gap-3 sm:flex-row"
        >
          <DownloadButton className="w-full sm:w-auto" />
          <GhostButton href="#try">Will my Mac stay awake?</GhostButton>
        </motion.div>
        <p className="mt-5 text-[14px] text-ink-3">
          Free &amp; open source <span className="mx-1.5">·</span> v{site.version} preview <span className="mx-1.5">·</span>{" "}
          {site.requirements.join(" · ")}
        </p>
      </div>

      {/* The looping scene */}
      <motion.div
        initial={reduce ? false : { opacity: 0, y: 40 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ delay: 1, duration: 1, ease: [0.22, 1, 0.36, 1] }}
        className="relative mx-auto mt-20 max-w-[820px]"
        aria-label="Animation: the MacBook lid closes, the agent keeps working, and an approval arrives on the phone"
        role="img"
      >
        <div className="relative rounded-[32px] border border-line bg-card/60 px-4 pt-16 pb-14 backdrop-blur-sm sm:px-10">
          <AnimatePresence mode="wait">
            <motion.div
              key={b.chip}
              initial={{ opacity: 0, y: -6 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: 6 }}
              className="absolute top-5 left-1/2 flex -translate-x-1/2 items-center gap-2 rounded-full border border-line bg-card px-3.5 py-1.5 text-[13px] font-semibold whitespace-nowrap"
            >
              <span className="h-2 w-2 rounded-full bg-awake animate-glow" />
              {b.chip}
            </motion.div>
          </AnimatePresence>
          <Laptop closed={b.closed} awake />

          <AnimatePresence>
            {b.phone && (
              <motion.div
                initial={{ opacity: 0, x: 40, rotate: 4 }}
                animate={{ opacity: 1, x: 0, rotate: 0 }}
                exit={{ opacity: 0, x: 40 }}
                transition={{ type: "spring", stiffness: 120, damping: 16 }}
                className="absolute -right-2 bottom-8 w-[230px] rounded-2xl bg-night p-3.5 text-left text-white shadow-2xl sm:-right-10"
              >
                <p className="text-[11px] text-white/50">OVERNIGHT · now</p>
                <p className="mt-1 text-[13px] font-semibold">🔐 api-server wants to use Bash</p>
                <p className="mt-1 truncate rounded-md bg-black px-2 py-1 font-mono text-[11px] text-white/80">npm run migrate</p>
                {b.phone === "ask" ? (
                  <div className="mt-2 grid grid-cols-2 gap-1.5 text-center text-[12px] font-semibold">
                    <span className="rounded-lg bg-night-3 py-1.5">✅ Allow</span>
                    <span className="rounded-lg bg-night-3 py-1.5">❌ Deny</span>
                  </div>
                ) : (
                  <motion.p initial={{ scale: 0.9, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} className="mt-2 rounded-lg bg-awake/20 py-1.5 text-center text-[12px] font-semibold text-awake">
                    ✅ Allowed from your phone
                  </motion.p>
                )}
              </motion.div>
            )}
          </AnimatePresence>
        </div>
      </motion.div>
    </section>
  );
}
