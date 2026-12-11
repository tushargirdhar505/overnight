"use client";

import { AnimatePresence, motion, useMotionValueEvent, useScroll } from "motion/react";
import Image from "next/image";
import { useState } from "react";
import { site } from "@/lib/site";

const links = [
  ["How it works", "#how"],
  ["Try it", "#try"],
  ["Phone", "#phone"],
  ["Safety", "#safety"],
  ["Install", "#install"],
  ["FAQ", "#faq"],
] as const;

export function Nav() {
  const { scrollY } = useScroll();
  const [scrolled, setScrolled] = useState(false);
  const [open, setOpen] = useState(false);
  useMotionValueEvent(scrollY, "change", (y) => setScrolled(y > 12));

  return (
    <header
      className={`sticky top-0 z-50 transition-colors duration-300 ${
        scrolled || open ? "border-b border-line/70 bg-paper/80 backdrop-blur-xl" : "border-b border-transparent"
      }`}
    >
      <div className="mx-auto flex max-w-[1200px] items-center justify-between gap-6 px-5 py-3.5 sm:px-8">
        <a href="#top" className="flex items-center gap-2.5" aria-label="Overnight home">
          <Image src="/icon-512.png" alt="" width={30} height={30} className="rounded-[8px]" />
          <span className="font-wide text-[15px] font-extrabold tracking-[0.12em]">OVERNIGHT</span>
        </a>
        <nav aria-label="Sections" className="hidden items-center gap-7 md:flex">
          {links.map(([label, href]) => (
            <a key={href} href={href} className="text-[15px] text-ink-2 transition hover:text-ink">
              {label}
            </a>
          ))}
        </nav>
        <div className="flex items-center gap-2">
          <a href={site.repo} className="hidden rounded-full px-4 py-2 text-[14px] font-semibold text-ink-2 transition hover:text-ink sm:block">
            GitHub
          </a>
          <a href={site.downloadUrl} className="rounded-full bg-ink px-4 py-2 text-[14px] font-semibold text-white transition hover:bg-black">
            Download
          </a>
          <button
            className="ml-1 grid h-9 w-9 place-items-center rounded-full border border-line md:hidden"
            aria-label={open ? "Close menu" : "Open menu"}
            aria-expanded={open}
            onClick={() => setOpen(!open)}
          >
            <span className="relative block h-3 w-4">
              <span className={`absolute left-0 h-[1.5px] w-4 bg-ink transition ${open ? "top-1.5 rotate-45" : "top-0"}`} />
              <span className={`absolute left-0 h-[1.5px] w-4 bg-ink transition ${open ? "top-1.5 -rotate-45" : "top-3"}`} />
            </span>
          </button>
        </div>
      </div>
      <AnimatePresence>
        {open && (
          <motion.nav
            aria-label="Sections"
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: "auto", opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            className="overflow-hidden md:hidden"
          >
            <div className="flex flex-col px-5 pb-5">
              {links.map(([label, href]) => (
                <a key={href} href={href} onClick={() => setOpen(false)} className="border-b border-line/70 py-3.5 text-[17px]">
                  {label}
                </a>
              ))}
            </div>
          </motion.nav>
        )}
      </AnimatePresence>
    </header>
  );
}
