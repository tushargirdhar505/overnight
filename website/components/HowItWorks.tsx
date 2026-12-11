import { Eyebrow, Heading, Reveal } from "./Reveal";
import { TelegramGuide } from "./TelegramGuide";

const steps = [
  {
    time: "11:40 PM",
    title: "Give it a long task",
    body: "A refactor, an upgrade, a big test run. In Claude Code or Codex, as usual.",
    visual: (
      <div className="flex h-full flex-col gap-2 rounded-xl bg-night p-4 font-mono text-[12px] text-white/85">
        <p><span className="text-white/40">~/api-server ❯</span> claude</p>
        <p>&gt; upgrade the auth library and fix the tests</p>
        <p className="text-white/45">✻ Working<span className="animate-blink">…</span></p>
      </div>
    ),
  },
  {
    time: "11:42 PM",
    title: "Close the lid, walk away",
    body: "Overnight keeps the Mac awake with the lid shut, the screen locked, or you away.",
    visual: (
      <div className="grid h-full place-items-center rounded-xl bg-paper-2">
        <span className="flex items-center gap-2 rounded-full border border-line bg-card px-3.5 py-2 text-[13px] font-semibold">
          <span className="h-2 w-2 rounded-full bg-awake animate-glow" /> Lid closed · awake · 81%
        </span>
      </div>
    ),
  },
  {
    time: "1:15 AM",
    title: "Answer from your phone",
    body: "Permission questions arrive on Telegram. One tap and the agent carries on.",
    visual: (
      <div className="grid h-full place-items-center rounded-xl bg-paper-2 p-4">
        <div className="w-full rounded-xl bg-night p-3 text-[12px] text-white">
          <p><b>🔐 api-server</b> wants to use Bash</p>
          <div className="mt-2 grid grid-cols-2 gap-1.5 text-center font-semibold">
            <span className="rounded-lg bg-night-3 py-1">✅ Allow</span>
            <span className="rounded-lg bg-night-3 py-1">❌ Deny</span>
          </div>
        </div>
      </div>
    ),
  },
  {
    time: "3:05 AM",
    title: "Done, then asleep",
    body: "You get a note when it finishes. Overnight lets go and the Mac sleeps as usual.",
    visual: (
      <div className="flex h-full flex-col items-center justify-center gap-2.5 rounded-xl bg-paper-2">
        <span className="flex items-center gap-2 rounded-full border border-line bg-card px-3.5 py-2 text-[13px] font-semibold">
          <span className="h-2 w-2 rounded-full bg-awake" /> api-server finished
        </span>
        <span className="flex items-center gap-2 rounded-full border border-line bg-card px-3.5 py-2 text-[13px] font-semibold text-ink-2">
          <span className="h-2 w-2 rounded-full bg-ink-3" /> Mac asleep
        </span>
      </div>
    ),
  },
];

export function HowItWorks() {
  return (
    <section id="how" className="mx-auto max-w-[1200px] px-5 py-28 sm:px-8">
      <Reveal>
        <Eyebrow>How it works</Eyebrow>
        <Heading>Start it. Shut it.<br />Sleep on it.</Heading>
        <p className="mt-5 max-w-[640px] text-[18px] text-ink-2">
          A closed MacBook goes to sleep, and a sleeping Mac stops your agent mid-task. Overnight listens to each
          agent’s official hooks, so it knows when real work is happening, and when it has stopped.
        </p>
      </Reveal>
      <ol className="mt-14 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {steps.map((s, i) => (
          <li key={s.time}>
            <Reveal delay={i * 0.1} className="h-full">
              <div className="group h-full rounded-[20px] border border-line bg-card p-3.5 pb-6 transition duration-300 hover:-translate-y-1 hover:shadow-[0_20px_40px_-24px_rgba(0,0,0,.35)]">
                <div className="h-[150px]">{s.visual}</div>
                <p className="mx-1.5 mt-5 font-mono text-[12px] tracking-[0.08em] text-ink-3">{s.time}</p>
                <h3 className="mx-1.5 mt-1.5 text-[17px] font-bold tracking-[-0.01em]">{s.title}</h3>
                <p className="mx-1.5 mt-1.5 text-[15px] leading-relaxed text-ink-2">{s.body}</p>
              </div>
            </Reveal>
          </li>
        ))}
      </ol>
      <Reveal>
        <TelegramGuide />
      </Reveal>
    </section>
  );
}
