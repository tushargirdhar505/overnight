"use client";

import { AnimatePresence, motion } from "motion/react";
import { useState } from "react";
import { decide, defaultSettings, reasonText, type Thermal } from "@/lib/policy";
import { Laptop } from "./Laptop";
import { Eyebrow, Heading, Reveal } from "./Reveal";

function Toggle({ label, hint, on, onChange }: { label: string; hint?: string; on: boolean; onChange: (v: boolean) => void }) {
  return (
    <label className="flex cursor-pointer items-center justify-between gap-4 py-3.5">
      <span>
        <span className="block text-[15px] font-semibold">{label}</span>
        {hint && <span className="block text-[13px] text-ink-3">{hint}</span>}
      </span>
      <button
        type="button"
        role="switch"
        aria-checked={on}
        onClick={() => onChange(!on)}
        className={`relative h-7 w-12 shrink-0 rounded-full transition ${on ? "bg-ink" : "bg-line"}`}
      >
        <motion.span layout className={`absolute top-1 h-5 w-5 rounded-full bg-white shadow ${on ? "right-1" : "left-1"}`} />
      </button>
    </label>
  );
}

function Segments<T extends string>({ label, value, options, onChange }: { label: string; value: T; options: [T, string][]; onChange: (v: T) => void }) {
  return (
    <div className="py-3.5">
      <p className="mb-2 text-[15px] font-semibold">{label}</p>
      <div className="flex rounded-full border border-line bg-paper p-1" role="radiogroup" aria-label={label}>
        {options.map(([v, text]) => (
          <button
            key={v}
            type="button"
            role="radio"
            aria-checked={value === v}
            onClick={() => onChange(v)}
            className="relative flex-1 rounded-full px-2 py-1.5 text-[13px] font-semibold"
          >
            {value === v && <motion.span layoutId={`seg-${label}`} className="absolute inset-0 rounded-full bg-ink" transition={{ type: "spring", stiffness: 300, damping: 30 }} />}
            <span className={`relative ${value === v ? "text-white" : "text-ink-2"}`}>{text}</span>
          </button>
        ))}
      </div>
    </div>
  );
}

function Slider({ label, value, min, max, unit, onChange }: { label: string; value: number; min: number; max: number; unit: string; onChange: (v: number) => void }) {
  return (
    <label className="block py-3.5">
      <span className="mb-2 flex justify-between text-[15px] font-semibold">
        {label} <span className="font-mono text-[14px] text-ink-2">{value}{unit}</span>
      </span>
      <input type="range" min={min} max={max} value={value} onChange={(e) => onChange(Number(e.target.value))} className="w-full" />
    </label>
  );
}

export function AwakeDemo() {
  const [working, setWorking] = useState(true);
  const [lidClosed, setLidClosed] = useState(true);
  const [power, setPower] = useState<"charger" | "battery">("charger");
  const [percent, setPercent] = useState(64);
  const [thermal, setThermal] = useState<Thermal>("nominal");
  const [offline, setOffline] = useState(0);
  const [allowBag, setAllowBag] = useState(false);

  const result = decide({
    battery: { percent, onBattery: power === "battery" },
    thermal,
    activeSessions: working ? 1 : 0,
    offlineMinutes: offline,
    lidClosed,
    paused: false,
    settings: { ...defaultSettings, allowLidClosedOnBattery: allowBag },
  });

  return (
    <section id="try" className="mx-auto max-w-[1200px] px-5 py-28 sm:px-8">
      <Reveal>
        <Eyebrow>Try it</Eyebrow>
        <Heading>Will my Mac stay awake?</Heading>
        <p className="mt-5 max-w-[640px] text-[18px] text-ink-2">
          Flip the switches. This runs the same rules as the app, in the same order: safety first, then work.
        </p>
      </Reveal>

      <Reveal delay={0.1}>
        <div className="mt-12 grid overflow-hidden rounded-[28px] border border-line bg-card lg:grid-cols-[1fr_1.1fr]">
          <div className="divide-y divide-line px-6 py-3 sm:px-8">
            <Toggle label="An agent is working" hint="Claude Code or Codex is busy on a task" on={working} onChange={setWorking} />
            <Toggle label="Lid closed" on={lidClosed} onChange={setLidClosed} />
            <Segments label="Power" value={power} options={[["charger", "On charger"], ["battery", "On battery"]]} onChange={setPower} />
            {power === "battery" && <Slider label="Battery" value={percent} min={1} max={100} unit="%" onChange={setPercent} />}
            <Segments label="Temperature" value={thermal} options={[["nominal", "Cool"], ["fair", "Warm"], ["serious", "Hot"]]} onChange={setThermal} />
            <Slider label="Offline for" value={offline} min={0} max={15} unit=" min" onChange={setOffline} />
            <Toggle label="Setting: lid closed on battery" hint="Off by default" on={allowBag} onChange={setAllowBag} />
          </div>

          <div className={`relative flex flex-col items-center justify-center gap-10 px-6 py-14 transition-colors duration-700 ${result.awake ? "bg-paper-2" : "bg-[#d9d7d1]"}`}>
            <Laptop closed={lidClosed} awake={result.awake} className="max-w-[340px]" />
            <div className="min-h-[110px] text-center" aria-live="polite">
              <AnimatePresence mode="wait">
                <motion.div
                  key={result.awake ? "awake" : result.reason}
                  initial={{ opacity: 0, y: 8 }}
                  animate={{ opacity: 1, y: 0 }}
                  exit={{ opacity: 0, y: -8 }}
                  transition={{ duration: 0.25 }}
                >
                  <p className="font-wide text-[30px] font-extrabold tracking-[-0.03em]">
                    {result.awake ? "Stays awake" : "Lets it sleep"}
                  </p>
                  <p className="mx-auto mt-2 max-w-[340px] text-[15px] text-ink-2">
                    {result.awake
                      ? "An agent is working and everything is safe, so the Mac keeps going."
                      : reasonText(result.reason)}
                  </p>
                </motion.div>
              </AnimatePresence>
            </div>
          </div>
        </div>
        <p className="mt-4 text-[14px] text-ink-3">
          Default battery floor is 10% (you can choose 5–50%), and 5 minutes offline. At critical heat or 5% battery it always sleeps.
        </p>
      </Reveal>
    </section>
  );
}
