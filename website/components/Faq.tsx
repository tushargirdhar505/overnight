"use client";

import { AnimatePresence, motion } from "motion/react";
import { useState } from "react";
import { Eyebrow, Heading, Reveal } from "./Reveal";

const faqs = [
  ["Is it safe to keep a MacBook awake in a bag?", "Overnight lets the Mac sleep when the battery reaches your floor, when it gets hot, or after a long network drop. Lid closed on battery is off until you turn it on. If you can, leave it on a desk and charging."],
  ["Why does macOS warn me when I open it?", "Apple only removes that warning for apps notarized through its paid developer program. Overnight is a free project, so you confirm it once with Open Anyway. The full source is on GitHub if you want to check it, or build it yourself."],
  ["Why does it need my password?", "Keeping a Mac awake with the lid closed needs a system setting only an administrator can change. Overnight installs a tiny helper that can do exactly two things: keep the Mac awake, or let it sleep. It still refuses on low battery or heat."],
  ["What if Overnight crashes while the lid is closed?", "The helper only keeps the Mac awake on a 90-second lease that the app keeps renewing. If the app stops, normal sleep comes back by itself."],
  ["Will my Mac ever sleep now?", "Yes. Overnight only holds it awake while an agent is actually working. When none is, your normal sleep settings apply."],
  ["Can Overnight approve things on its own?", "Never. Only you can answer, on the Mac or by tapping on your phone. If there’s no answer in time, the question waits on the Mac."],
  ["Does it see my code?", "Overnight runs entirely on your Mac and has no server. The only thing that leaves your Mac is the message to your own Telegram bot, with common secrets like tokens and passwords hidden."],
  ["Which agents does it work with?", "Claude Code and Codex (the CLI and the Codex in the ChatGPT desktop app). Overnight connects through their official hooks."],
  ["What do I need?", "A Mac with Apple Silicon (M1 or newer) on macOS 15 or later, plus Claude Code or Codex. Telegram is optional, for phone approvals."],
] as const;

export function Faq() {
  const [open, setOpen] = useState<number | null>(0);
  return (
    <section id="faq" className="mx-auto max-w-[1200px] px-5 py-28 sm:px-8">
      <div className="grid gap-12 lg:grid-cols-[.8fr_1.2fr]">
        <Reveal>
          <Eyebrow>FAQ</Eyebrow>
          <Heading>Questions,<br />answered.</Heading>
        </Reveal>
        <div className="border-t border-line">
          {faqs.map(([q, a], i) => {
            const isOpen = open === i;
            return (
              <div key={q} className="border-b border-line">
                <button
                  className="flex w-full items-center justify-between gap-6 py-6 text-left text-[18px] font-semibold"
                  aria-expanded={isOpen}
                  onClick={() => setOpen(isOpen ? null : i)}
                >
                  {q}
                  <motion.span animate={{ rotate: isOpen ? 45 : 0 }} className="text-[28px] leading-none font-light text-ink-3" aria-hidden="true">+</motion.span>
                </button>
                <AnimatePresence initial={false}>
                  {isOpen && (
                    <motion.div
                      initial={{ height: 0, opacity: 0 }}
                      animate={{ height: "auto", opacity: 1 }}
                      exit={{ height: 0, opacity: 0 }}
                      transition={{ duration: 0.3, ease: [0.22, 1, 0.36, 1] }}
                      className="overflow-hidden"
                    >
                      <p className="max-w-[680px] pb-6 text-[16px] leading-relaxed text-ink-2">{a}</p>
                    </motion.div>
                  )}
                </AnimatePresence>
              </div>
            );
          })}
        </div>
      </div>
    </section>
  );
}
