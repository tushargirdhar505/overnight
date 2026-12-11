"use client";

import { AnimatePresence, motion, useInView } from "motion/react";
import Image from "next/image";
import { useEffect, useRef, useState } from "react";
import { Eyebrow, Heading, Reveal } from "./Reveal";

type Stage = "empty" | "ask" | "allowed" | "denied" | "finished";

const features = [
  ["See before you tap", "The exact command or file the agent wants, with common secrets like tokens hidden."],
  ["Never decides for you", "No answer, or anything goes wrong, and the question waits on the Mac. Overnight never allows anything itself."],
  ["Finished and stuck alerts", "A note when an agent finishes, and a warning when it stops making progress or repeats itself."],
  ["While you were away", "A short summary when you come back, and “back online” after a network drop."],
] as const;

function Bubble({ children, delay = 0 }: { children: React.ReactNode; delay?: number }) {
  return (
    <motion.div
      layout
      initial={{ opacity: 0, y: 14, scale: 0.97 }}
      animate={{ opacity: 1, y: 0, scale: 1 }}
      transition={{ delay, type: "spring", stiffness: 200, damping: 22 }}
      className="max-w-[92%] rounded-[16px] rounded-bl-[5px] bg-night-2 px-3.5 py-2.5 text-[14px] leading-snug"
    >
      {children}
    </motion.div>
  );
}

export function PhoneChat() {
  const ref = useRef<HTMLDivElement>(null);
  const inView = useInView(ref, { once: true, margin: "-120px" });
  const [stage, setStage] = useState<Stage>("empty");

  useEffect(() => {
    if (inView && stage === "empty") {
      const t = setTimeout(() => setStage("ask"), 500);
      return () => clearTimeout(t);
    }
  }, [inView, stage]);

  useEffect(() => {
    if (stage === "allowed") {
      const t = setTimeout(() => setStage("finished"), 1600);
      return () => clearTimeout(t);
    }
  }, [stage]);

  const answered = stage === "allowed" || stage === "denied" || stage === "finished";

  return (
    <section id="phone" className="mx-2 rounded-[32px] bg-night px-5 py-28 text-white sm:mx-4 sm:px-8">
      <div className="mx-auto grid max-w-[1100px] items-center gap-16 lg:grid-cols-[1.1fr_.9fr]">
        <Reveal>
          <Eyebrow dark>Your phone, only when you’re away</Eyebrow>
          <Heading>Say yes from bed.</Heading>
          <p className="mt-5 max-w-[560px] text-[18px] text-white/60">
            When the lid is closed, the screen is locked or you’ve been idle, the agent’s questions go to your own
            Telegram bot. At your desk, the normal prompt appears on the Mac, as always.
          </p>
          <ul className="mt-10 grid gap-x-8 gap-y-7 sm:grid-cols-2">
            {features.map(([title, body]) => (
              <li key={title}>
                <h3 className="text-[16px] font-bold">{title}</h3>
                <p className="mt-1.5 text-[15px] leading-relaxed text-white/55">{body}</p>
              </li>
            ))}
          </ul>
          <a href="#telegram" className="mt-10 inline-flex items-center gap-2 rounded-full border border-white/15 px-5 py-2.5 text-[15px] font-semibold transition hover:bg-white/10">
            Set up your bot in two minutes →
          </a>
        </Reveal>

        <div ref={ref} className="mx-auto w-full max-w-[380px]">
          <div className="rounded-[40px] border border-white/10 bg-black p-3 shadow-[0_50px_100px_-30px_rgba(0,0,0,.9)]">
            <div className="flex min-h-[520px] flex-col rounded-[30px] bg-[#0b0b0b] p-4">
              <div className="mb-4 flex items-center gap-3 border-b border-white/10 pb-3">
                <Image src="/icon-512.png" alt="" width={36} height={36} className="rounded-full" />
                <div>
                  <p className="text-[15px] font-semibold">Overnight</p>
                  <p className="text-[12px] text-white/45">your bot</p>
                </div>
              </div>

              <div className="flex flex-1 flex-col gap-2.5">
                <AnimatePresence>
                  {stage !== "empty" && (
                    <Bubble key="ask">
                      <p className="font-semibold">🔐 api-server wants to use Bash</p>
                      <pre className="my-2 rounded-lg bg-black px-2.5 py-2 font-mono text-[12.5px] whitespace-pre-wrap text-white/85">npm run test -- --coverage</pre>
                      <p className="text-[13px] text-white/55">Answer within 9 min, or it waits for you on the Mac.</p>
                    </Bubble>
                  )}
                </AnimatePresence>

                {stage === "ask" && (
                  <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ delay: 0.4 }} className="grid max-w-[92%] grid-cols-2 gap-2">
                    <button
                      onClick={() => setStage("allowed")}
                      className="rounded-xl border border-white/10 bg-night-2 py-2.5 text-[14px] font-semibold transition hover:bg-night-3 active:scale-95"
                    >
                      ✅ Allow
                    </button>
                    <button
                      onClick={() => setStage("denied")}
                      className="rounded-xl border border-white/10 bg-night-2 py-2.5 text-[14px] font-semibold transition hover:bg-night-3 active:scale-95"
                    >
                      ❌ Deny
                    </button>
                  </motion.div>
                )}
                {stage === "ask" && (
                  <motion.p initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ delay: 1 }} className="text-center text-[12px] text-white/35">
                    Go on, tap one.
                  </motion.p>
                )}

                {answered && (
                  <Bubble key="decided">
                    <p>{stage === "denied" ? "❌ Denied" : "✅ Allowed"} · api-server · Bash</p>
                  </Bubble>
                )}
                {stage === "finished" && (
                  <Bubble key="finished" delay={0.1}>
                    <p className="font-semibold">✅ api-server finished</p>
                    <p className="mt-1 text-[13px] text-white/55">Upgraded the auth library. All 214 tests pass.</p>
                  </Bubble>
                )}
                {stage === "denied" && (
                  <Bubble key="denied-note" delay={0.1}>
                    <p className="text-[13px] text-white/55">The agent is told no, just as if you’d denied it on the Mac.</p>
                  </Bubble>
                )}
              </div>

              {answered && (
                <button onClick={() => setStage("ask")} className="mt-4 self-center rounded-full border border-white/15 px-4 py-1.5 text-[13px] text-white/70 transition hover:bg-white/10">
                  ↺ Replay
                </button>
              )}
            </div>
          </div>
          <p className="mt-4 text-center text-[13px] text-white/40">An example chat. Messages come from your own bot.</p>
        </div>
      </div>
    </section>
  );
}
