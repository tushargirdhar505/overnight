import Image from "next/image";
import { site } from "@/lib/site";
import { DownloadButton } from "./Buttons";
import { Reveal } from "./Reveal";

export function FinalCta() {
  return (
    <section className="relative overflow-hidden px-5 py-32 text-center">
      <div aria-hidden="true" className="pointer-events-none absolute top-1/2 left-1/2 -z-10 h-[520px] w-[520px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-black/[.12] blur-[90px] animate-drift" />
      <Reveal>
        <Image src="/icon-512.png" alt="" width={104} height={104} className="mx-auto drop-shadow-[0_18px_28px_rgba(0,0,0,.2)]" />
        <h2 className="mt-8 font-wide text-[clamp(40px,7vw,84px)] leading-[0.98] font-extrabold tracking-[-0.05em]">
          Close the lid<br /><span className="text-ink-3">tonight.</span>
        </h2>
        <div className="mt-10 flex justify-center"><DownloadButton /></div>
        <p className="mt-5 text-[14px] text-ink-3">v{site.version} preview · {site.requirements.join(" · ")} · free</p>
      </Reveal>
    </section>
  );
}

export function Footer() {
  return (
    <footer className="border-t border-line">
      <div className="mx-auto flex max-w-[1200px] flex-col justify-between gap-4 px-5 py-8 text-[14px] text-ink-3 sm:flex-row sm:px-8">
        <p>Overnight · made by {site.author}</p>
        <p className="flex gap-5">
          <a className="hover:text-ink" href={site.repo}>GitHub</a>
          <a className="hover:text-ink" href={site.releaseUrl}>Release notes</a>
          <a className="hover:text-ink" href={site.licenseUrl}>MIT License</a>
        </p>
      </div>
    </footer>
  );
}
