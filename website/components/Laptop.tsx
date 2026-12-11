"use client";

import { motion } from "motion/react";

const spring = { type: "spring", stiffness: 90, damping: 18 } as const;

/**
 * A MacBook from the front. `closed` folds the screen down and shows the closed lid from
 * slightly above; `awake` lights the screen and the status glow.
 */
export function Laptop({ closed, awake, className = "" }: { closed: boolean; awake: boolean; className?: string }) {
  return (
    <div className={`relative mx-auto w-full max-w-[420px] ${className}`} aria-hidden="true">
      <div className="relative flex aspect-[16/11] flex-col justify-end">
        {/* Open screen: folds down when the lid closes */}
        <motion.div
          className="relative mx-auto aspect-[16/10] w-[88%] origin-bottom rounded-t-[14px] border border-black/10 bg-gradient-to-b from-[#d6d5d0] to-[#bcbbb6] p-[3.5%]"
          initial={false}
          animate={{ scaleY: closed ? 0 : 1, opacity: closed ? 0 : 1 }}
          transition={{ scaleY: spring, opacity: { duration: closed ? 0.35 : 0.15, delay: closed ? 0.15 : 0 } }}
        >
          <div className="relative h-full w-full overflow-hidden rounded-[6px] bg-night">
            <motion.div
              className="absolute inset-0 bg-[radial-gradient(70%_60%_at_50%_45%,#3a3a3a,transparent)]"
              animate={{ opacity: awake ? 1 : 0.15 }}
              transition={{ duration: 0.8 }}
            />
            <div className="absolute inset-x-[10%] top-[16%] space-y-[6%] font-mono text-[9px] leading-tight text-white/70 sm:text-[10px]">
              <p><span className="text-white/40">❯</span> claude</p>
              <p>&gt; migrate the database layer</p>
              <motion.p animate={{ opacity: awake ? 1 : 0.25 }} className="text-white/50">
                ✻ {awake ? "Working…" : "Asleep"}
              </motion.p>
            </div>
          </div>
        </motion.div>

        {/* Closed lid, seen from slightly above: an aluminium slab in perspective */}
        <motion.div
          className="absolute inset-x-0 bottom-[14px] mx-auto h-[34%] w-[94%] origin-bottom bg-gradient-to-b from-[#ecebe7] to-[#c6c5c0] [clip-path:polygon(7%_0,93%_0,100%_100%,0_100%)]"
          initial={false}
          animate={{ scaleY: closed ? 1 : 0, opacity: closed ? 1 : 0 }}
          transition={{ scaleY: { ...spring, delay: closed ? 0.12 : 0 }, opacity: { duration: 0.2, delay: closed ? 0.12 : 0 } }}
        >
          <div className="absolute top-[38%] left-1/2 h-[26%] w-[9%] -translate-x-1/2 rounded-full bg-black/[.07]" />
          <div className="absolute inset-x-0 bottom-0 h-px bg-white/70" />
        </motion.div>

        {/* Base */}
        <div className="relative mx-auto h-[14px] w-full rounded-t-[3px] rounded-b-[18px] bg-gradient-to-b from-[#e2e1dd] to-[#a9a8a3] shadow-[0_22px_30px_-12px_rgba(0,0,0,.45)]">
          <div className="absolute top-0 left-1/2 h-[5px] w-[14%] -translate-x-1/2 rounded-b-[6px] bg-black/15" />
        </div>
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
