"use client";

import { AnimatePresence, motion } from "motion/react";
import Image from "next/image";
import { useEffect, useRef, useState } from "react";
import { useInView } from "motion/react";

// Mirrors the app's "Connect phone…" window (Sources/OvernightApp/PhoneView.swift).
const steps = [
  {
    title: "Create your bot",
    body: (
      <>
        In Telegram, open{" "}
        <a href="https://t.me/BotFather" className="font-semibold underline underline-offset-4">@BotFather</a> and send{" "}
        <code className="rounded bg-paper-2 px-1.5 py-0.5 font-mono text-[14px]">/newbot</code>. Pick a name and a username
        ending in “bot”.
      </>
    ),
  },
  {
    title: "Copy the token",
    body: <>BotFather replies with a token. It’s the key to your bot, so keep it to yourself.</>,
  },
  {
    title: "Paste it into Overnight",
    body: (
      <>
        Click Overnight in the menu bar → <b>Connect phone…</b>, paste the token and click <b>Connect</b>. It’s stored in
        your Mac’s Keychain.
      </>
    ),
  },
  {
    title: "Press Start on your phone",
    body: (
      <>
        Tap <b>Open in Telegram</b> and press <b>Start</b>. That sends a one-time code, so only your chat can answer. (Or send
        the 8-character code yourself.)
      </>
    ),
  },
  {
    title: "Turn on approvals",
    body: (
      <>
        Switch on <b>{"Ask on my phone when I'm away from the Mac"}</b> and tap <b>{"Send test message"}</b>. That’s it.
      </>
    ),
  },
];

function Screen({ step }: { step: number }) {
  if (step <= 1) {
    return (
      <div className="flex h-full flex-col gap-2.5 p-4 text-[13px] text-white">
        <div className="flex items-center gap-2.5 border-b border-white/10 pb-3">
          <span className="grid h-8 w-8 place-items-center rounded-full bg-[#2a9fd8] text-[15px]">🤖</span>
          <div><p className="font-semibold">BotFather</p><p className="text-[11px] text-white/45">bot</p></div>
        </div>
        <p className="self-end rounded-2xl rounded-br-md bg-[#2b5278] px-3 py-1.5">/newbot</p>
        <p className="max-w-[85%] rounded-2xl rounded-bl-md bg-night-2 px-3 py-1.5">Alright, a new bot. How are we going to call it?</p>
        <p className="self-end rounded-2xl rounded-br-md bg-[#2b5278] px-3 py-1.5">Overnight · my Mac</p>
        <p className="self-end rounded-2xl rounded-br-md bg-[#2b5278] px-3 py-1.5">my_overnight_bot</p>
        {step === 1 && (
          <motion.div initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} className="max-w-[90%] rounded-2xl rounded-bl-md bg-night-2 px-3 py-2">
            Done! Use this token to access the HTTP API:
            <span className="mt-1.5 block rounded-md bg-black px-2 py-1 font-mono text-[11px] text-awake">7412…:AAH•••••••••••••</span>
          </motion.div>
        )}
      </div>
    );
  }
  return (
    <div className="flex h-full flex-col bg-card p-5 text-ink">
      <div className="mb-4 flex gap-1.5">
        <span className="h-2.5 w-2.5 rounded-full bg-[#ff5f57]" /><span className="h-2.5 w-2.5 rounded-full bg-[#febc2e]" /><span className="h-2.5 w-2.5 rounded-full bg-[#28c840]" />
      </div>
      {step === 2 && (
        <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="space-y-3 text-[13px]">
          <p className="text-[18px] font-bold">Connect your phone</p>
          <p className="text-ink-2">3. Copy the token and paste it here:</p>
          <p className="rounded-lg border border-line bg-white px-3 py-2 font-mono text-[12px] tracking-widest">••••••••••••••••••</p>
          <p className="w-fit rounded-lg bg-ink px-4 py-1.5 font-semibold text-white">Connect</p>
        </motion.div>
      )}
      {step === 3 && (
        <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="space-y-3 text-[13px]">
          <p className="text-[18px] font-bold">Almost done</p>
          <p className="text-ink-2">Open your bot on your phone and press <b>Start</b>.</p>
          <p className="w-fit rounded-lg border border-line bg-white px-3 py-1.5 font-semibold text-[#2a9fd8]">Open @my_overnight_bot in Telegram</p>
          <p className="text-ink-3">Or send this code:</p>
          <p className="font-mono text-[22px] font-bold tracking-[0.2em]">K7Q2M9XD</p>
          <p className="text-[12px] text-ink-3">Waiting for your phone…</p>
        </motion.div>
      )}
      {step === 4 && (
        <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="space-y-3.5 text-[13px]">
          <p className="text-[18px] font-bold">✅ Connected to @my_overnight_bot</p>
          <div className="flex items-center justify-between gap-3 rounded-lg border border-line bg-white px-3 py-2">
            <span className="font-semibold">Ask on my phone when I’m away</span>
            <span className="relative h-5 w-9 shrink-0 rounded-full bg-ink"><span className="absolute top-0.5 right-0.5 h-4 w-4 rounded-full bg-white" /></span>
          </div>
          <p className="text-ink-3">Away means the lid is closed, the screen is locked, or 2 minutes without keyboard or mouse.</p>
          <p className="w-fit rounded-lg border border-line bg-white px-3 py-1.5 font-semibold">Send test message</p>
        </motion.div>
      )}
    </div>
  );
}

export function TelegramGuide() {
  const [step, setStep] = useState(0);
  const [auto, setAuto] = useState(true);
  const ref = useRef<HTMLDivElement>(null);
  const inView = useInView(ref, { margin: "-100px" });

  useEffect(() => {
    if (!auto || !inView) return;
    const t = setInterval(() => setStep((s) => (s + 1) % steps.length), 3200);
    return () => clearInterval(t);
  }, [auto, inView]);

  const dark = step <= 1;

  return (
    <div id="telegram" ref={ref} className="mt-20 scroll-mt-24 rounded-[28px] border border-line bg-card p-6 sm:p-10">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <p className="font-mono text-xs font-medium tracking-[0.18em] text-ink-3 uppercase">Phone approvals · optional</p>
          <h3 className="mt-3 font-wide text-[clamp(26px,3.4vw,38px)] leading-[1.05] font-extrabold tracking-[-0.04em]">
            Set up your Telegram bot in two minutes.
          </h3>
        </div>
        <p className="max-w-[340px] text-[15px] text-ink-2">
          Your own bot, so messages go from your Mac straight to you. Free, no extra app besides Telegram.
        </p>
      </div>

      <div className="mt-10 grid items-start gap-10 lg:grid-cols-[1fr_.9fr]">
        <ol className="space-y-2">
          {steps.map((s, i) => {
            const active = i === step;
            return (
              <li key={s.title}>
                <button
                  onClick={() => { setStep(i); setAuto(false); }}
                  aria-current={active ? "step" : undefined}
                  className={`flex w-full gap-4 rounded-2xl p-4 text-left transition ${active ? "bg-paper-2" : "hover:bg-paper-2/60"}`}
                >
                  <span className={`grid h-8 w-8 shrink-0 place-items-center rounded-full font-wide text-[13px] font-bold transition ${active ? "bg-ink text-white" : "border border-line text-ink-3"}`}>
                    {i + 1}
                  </span>
                  <span>
                    <span className={`block text-[16px] font-bold ${active ? "" : "text-ink-2"}`}>{s.title}</span>
                    <AnimatePresence initial={false}>
                      {active && (
                        <motion.span
                          initial={{ height: 0, opacity: 0 }}
                          animate={{ height: "auto", opacity: 1 }}
                          exit={{ height: 0, opacity: 0 }}
                          className="block overflow-hidden"
                        >
                          <span className="block pt-1.5 text-[15px] leading-relaxed text-ink-2">{s.body}</span>
                        </motion.span>
                      )}
                    </AnimatePresence>
                    {active && auto && (
                      <span className="mt-3 block h-0.5 w-full overflow-hidden rounded bg-line">
                        <motion.span key={step} className="block h-full bg-ink" initial={{ width: "0%" }} animate={{ width: "100%" }} transition={{ duration: 3.2, ease: "linear" }} />
                      </span>
                    )}
                  </span>
                </button>
              </li>
            );
          })}
        </ol>

        <div className="mx-auto w-full max-w-[380px] lg:sticky lg:top-28" aria-hidden="true">
          <div className={`overflow-hidden rounded-[26px] border shadow-[0_30px_60px_-30px_rgba(0,0,0,.45)] transition-colors duration-500 ${dark ? "border-black bg-[#0b0b0b]" : "border-line bg-card"}`}>
            <div className="h-[330px]">
              <AnimatePresence mode="wait">
                <motion.div key={step <= 1 ? "tg" : step} className="h-full" initial={{ opacity: 0, scale: 0.98 }} animate={{ opacity: 1, scale: 1 }} exit={{ opacity: 0, scale: 0.98 }} transition={{ duration: 0.25 }}>
                  <Screen step={step} />
                </motion.div>
              </AnimatePresence>
            </div>
          </div>
          <p className="mt-3 flex items-center justify-center gap-2 text-center text-[13px] text-ink-3">
            <Image src="/icon-512.png" alt="" width={16} height={16} className="rounded" />
            {dark ? "In Telegram" : "In Overnight"} · step {step + 1} of {steps.length}
          </p>
        </div>
      </div>
    </div>
  );
}
