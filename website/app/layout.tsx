import type { Metadata, Viewport } from "next";
import { Archivo, Geist, Geist_Mono } from "next/font/google";
import { site } from "@/lib/site";
import "./globals.css";

// Fonts are downloaded at build time and served from this site: no requests to Google.
const display = Archivo({ variable: "--font-archivo", subsets: ["latin"], axes: ["wdth"] });
const sans = Geist({ variable: "--font-geist", subsets: ["latin"] });
const mono = Geist_Mono({ variable: "--font-geist-mono", subsets: ["latin"] });

const description =
  "A free, open-source macOS menu bar app that keeps Claude Code and Codex working with the lid closed, sends their approvals to your phone, and lets the Mac sleep when the work is done.";

export const metadata: Metadata = {
  metadataBase: new URL(site.url),
  title: "Overnight: keep Claude Code and Codex working with the lid closed",
  description,
  openGraph: {
    title: "Overnight",
    description: "Lid closed. Agents still working. Free and open source for macOS.",
    url: site.url,
    siteName: "Overnight",
    images: [{ url: "/icon-512.png", width: 512, height: 512 }],
    type: "website",
  },
  twitter: { card: "summary", title: "Overnight", description },
};

export const viewport: Viewport = { themeColor: "#efeeea" };

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className={`${display.variable} ${sans.variable} ${mono.variable} antialiased`}>
      <body className="grain bg-paper text-ink font-sans">{children}</body>
    </html>
  );
}
