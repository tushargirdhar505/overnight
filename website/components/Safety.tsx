import { Eyebrow, Heading, Reveal } from "./Reveal";

const items = [
  ["Battery floor", "Lets the Mac sleep at the level you pick (10% by default), and always at 5%. It never runs flat in your bag.", "M7 7h9a1 1 0 0 1 1 1v8a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V8a1 1 0 0 1 1-1zm12 3v4M9 10v4"],
  ["Heat guard", "If the Mac gets hot, it is allowed to sleep. Always, no setting can change that.", "M12 4a2 2 0 0 0-2 2v7.3a4 4 0 1 0 4 0V6a2 2 0 0 0-2-2z"],
  ["Network drops", "Offline too long and the Mac sleeps. You get “back online” when it reconnects.", "M3 9a14 14 0 0 1 18 0M6.5 12.5a9 9 0 0 1 11 0M10 16a4 4 0 0 1 4 0M12 19h.01"],
  ["Stuck agents", "No progress for a while, or the same command over and over? You get a warning.", "M12 8v5m0 3h.01M10.3 4.2 2.6 17.5A2 2 0 0 0 4.3 20.5h15.4a2 2 0 0 0 1.7-3L13.7 4.2a2 2 0 0 0-3.4 0z"],
  ["Crash-safe", "Keep-awake runs on a 90-second lease. If Overnight quits or crashes, normal sleep comes back by itself.", "M12 3l7 3v6c0 4.5-3 7.5-7 9-4-1.5-7-4.5-7-9V6l7-3z"],
  ["Sleeps when done", "The moment no agent is working, the Mac returns to its usual sleep schedule.", "M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"],
] as const;

export function Safety() {
  return (
    <section id="safety" className="mx-auto max-w-[1200px] px-5 py-28 sm:px-8">
      <Reveal>
        <Eyebrow>Safe in your bag</Eyebrow>
        <Heading>Knows when<br />to let go.</Heading>
        <p className="mt-5 max-w-[620px] text-[18px] text-ink-2">
          A MacBook working in a backpack needs a careful babysitter. Overnight watches the battery, the heat and the
          network, and the hard limits can’t be turned off.
        </p>
      </Reveal>
      <div className="mt-14 grid border-t border-l border-line sm:grid-cols-2 lg:grid-cols-3">
        {items.map(([title, body, icon], i) => (
          <Reveal key={title} delay={(i % 3) * 0.08} className="border-r border-b border-line">
            <article className="group h-full p-7 transition hover:bg-card sm:p-8">
              <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" className="text-ink-2 transition group-hover:text-ink">
                <path d={icon} />
              </svg>
              <h3 className="mt-5 text-[17px] font-bold">{title}</h3>
              <p className="mt-2 text-[15px] leading-relaxed text-ink-2">{body}</p>
            </article>
          </Reveal>
        ))}
      </div>
      <p className="mt-5 text-[14px] text-ink-3">Lid closed on battery stays off until you turn it on in Settings.</p>
    </section>
  );
}
