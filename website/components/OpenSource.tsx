import { site } from "@/lib/site";
import { DownloadButton, GhostButton } from "./Buttons";
import { Eyebrow, Heading, Reveal } from "./Reveal";

export function OpenSource() {
  return (
    <section className="mx-auto max-w-[1200px] px-5 py-28 sm:px-8">
      <div className="grid items-center gap-14 lg:grid-cols-2">
        <Reveal>
          <Eyebrow>Free and open source</Eyebrow>
          <Heading>No account.<br />No subscription.</Heading>
          <p className="mt-5 max-w-[520px] text-[18px] text-ink-2">
            Overnight is MIT licensed. Read every line, build it yourself, or just download it. Tested with over 560
            automated tests.
          </p>
          <div className="mt-9 flex flex-col gap-3 sm:flex-row">
            <DownloadButton />
            <GhostButton href={site.repo}>
              <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M12 2a10 10 0 0 0-3.2 19.5c.5.1.7-.2.7-.5v-1.7c-2.8.6-3.4-1.3-3.4-1.3-.5-1.2-1.1-1.5-1.1-1.5-.9-.6.1-.6.1-.6 1 .1 1.5 1 1.5 1 .9 1.5 2.4 1.1 2.9.8.1-.7.4-1.1.6-1.3-2.2-.3-4.6-1.1-4.6-5a3.9 3.9 0 0 1 1-2.7 3.6 3.6 0 0 1 .1-2.7s.9-.3 2.8 1a9.6 9.6 0 0 1 5 0c1.9-1.3 2.8-1 2.8-1 .5 1.4.2 2.4.1 2.7a3.9 3.9 0 0 1 1 2.7c0 3.9-2.4 4.7-4.6 5 .4.3.7.9.7 1.9V21c0 .3.2.6.7.5A10 10 0 0 0 12 2z" /></svg>
              View on GitHub
            </GhostButton>
          </div>
        </Reveal>
        <Reveal delay={0.1}>
          <div className="rounded-[24px] border border-line bg-card p-8 sm:p-10">
            <h3 className="text-[18px] font-bold">Everything stays on your Mac</h3>
            <ul className="mt-4 space-y-2.5 text-[15px] text-ink-2">
              {["Your code, prompts and agent output", "Project names and history", "Your Telegram bot token, in the Keychain"].map((t) => (
                <li key={t} className="flex gap-3"><span className="mt-2 h-1.5 w-1.5 shrink-0 rounded-full bg-ink" />{t}</li>
              ))}
            </ul>
            <div className="my-7 h-px bg-line" />
            <h3 className="text-[18px] font-bold">There is no Overnight server</h3>
            <p className="mt-3 text-[15px] leading-relaxed text-ink-2">
              No sign-in and no analytics, in the app or on this site. Phone messages go straight from your Mac to your
              own Telegram bot (and ntfy, if you turn it on).
            </p>
          </div>
        </Reveal>
      </div>
    </section>
  );
}
