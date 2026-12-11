import type { ReactNode } from "react";
import { site } from "@/lib/site";

export function DownloadButton({ children = "Download for Mac", className = "" }: { children?: ReactNode; className?: string }) {
  return (
    <a
      href={site.downloadUrl}
      className={`group inline-flex items-center justify-center gap-2.5 rounded-full bg-ink px-7 py-4 text-[16px] font-semibold text-white shadow-[0_10px_30px_-10px_rgba(0,0,0,.5)] transition hover:-translate-y-0.5 hover:bg-black ${className}`}
    >
      <svg width="16" height="16" viewBox="0 0 24 24" aria-hidden="true" className="transition group-hover:translate-y-0.5">
        <path fill="currentColor" d="M12 3v11.2l4.1-4.1 1.4 1.4L12 17l-5.5-5.5 1.4-1.4 4.1 4.1V3h2zM5 19h14v2H5z" />
      </svg>
      {children}
    </a>
  );
}

export function GhostButton({ href, children, dark = false }: { href: string; children: ReactNode; dark?: boolean }) {
  return (
    <a
      href={href}
      className={`inline-flex items-center justify-center gap-2 rounded-full border px-7 py-4 text-[16px] font-semibold transition hover:-translate-y-0.5 ${
        dark ? "border-white/15 bg-white/5 text-white hover:bg-white/10" : "border-line bg-card hover:bg-white"
      }`}
    >
      {children}
    </a>
  );
}
