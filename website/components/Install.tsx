"use client";

import { useState } from "react";
import { site } from "@/lib/site";
import { Eyebrow, Heading, Reveal } from "./Reveal";

const steps = [
  <>Download <a className="font-semibold underline underline-offset-4" href={site.downloadUrl}>Overnight.dmg</a> and open it. In the window, drag <b>Overnight</b> onto <b>Applications</b>, then eject the disk.</>,
  <>Open Overnight from Applications. When macOS says <i>“Overnight” Not Opened</i>, click <b>Done</b>.</>,
  <>Go to <b>System Settings → Privacy &amp; Security</b>, scroll down, click <b>Open Anyway</b>, then <b>Open</b>.</>,
  <>In the menu bar, click Overnight → <b>Install helper…</b> and enter your Mac password.</>,
  <>Click <b>Connect to Claude Code</b> (and <b>Connect to Codex</b>). For phone approvals, click <b>Connect phone…</b> (see the <a className="underline underline-offset-4" href="#telegram">Telegram guide</a>).</>,
];

export function Install() {
  const [copied, setCopied] = useState(false);
  async function copy() {
    await navigator.clipboard.writeText(site.uninstallCommand);
    setCopied(true);
    setTimeout(() => setCopied(false), 1800);
  }

  return (
    <section id="install" className="mx-auto max-w-[1200px] px-5 py-28 sm:px-8">
      <div className="grid gap-14 lg:grid-cols-[.8fr_1.2fr]">
        <Reveal>
          <Eyebrow>Install</Eyebrow>
          <Heading>Two minutes,<br />one warning.</Heading>
          <p className="mt-5 text-[18px] text-ink-2">
            Overnight isn’t notarized by Apple (that needs a paid developer account), so macOS asks you to confirm it
            once.
          </p>
        </Reveal>
        <div className="min-w-0">
          <ol className="border-t border-line">
            {steps.map((step, i) => (
              <li key={i}>
                <Reveal delay={i * 0.06}>
                  <div className="flex gap-5 border-b border-line py-5 text-[16px] leading-relaxed">
                    <span className="grid h-9 w-9 shrink-0 place-items-center rounded-full bg-ink font-wide text-[14px] font-bold text-white">{i + 1}</span>
                    <p className="pt-1">{step}</p>
                  </div>
                </Reveal>
              </li>
            ))}
          </ol>
          <Reveal delay={0.2}>
            <div className="mt-8 rounded-2xl bg-night p-5 text-white">
              <p className="text-[14px] text-white/60">To uninstall, run this in Terminal, then drag the app to the Trash:</p>
              <div className="mt-3 flex items-center gap-3">
                <code className="min-w-0 flex-1 overflow-x-auto rounded-lg bg-black px-3 py-2.5 font-mono text-[13px] whitespace-nowrap">{site.uninstallCommand}</code>
                <button onClick={copy} className="shrink-0 rounded-lg border border-white/15 px-3.5 py-2.5 text-[13px] font-semibold transition hover:bg-white/10" aria-live="polite">
                  {copied ? "Copied ✓" : "Copy"}
                </button>
              </div>
            </div>
          </Reveal>
        </div>
      </div>
    </section>
  );
}
