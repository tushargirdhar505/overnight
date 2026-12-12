import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { site } from "@/lib/site";

const root = join(__dirname, "..");
const repo = join(root, "..");

function appVersion(): string {
  const plist = readFileSync(join(repo, "Resources/Info.plist"), "utf8");
  const m = plist.match(/<key>CFBundleShortVersionString<\/key>\s*<string>([^<]+)<\/string>/);
  if (!m) throw new Error("no version in Info.plist");
  return m[1];
}

function sourceFiles(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) return sourceFiles(p);
    return /\.(tsx?|css|mjs)$/.test(name) ? [p] : [];
  });
}

describe("site facts", () => {
  it("version matches the app", () => {
    expect(site.version).toBe(appVersion());
  });

  it("download points at this version's .dmg release file (not /latest, which skips pre-releases)", () => {
    expect(site.downloadUrl).toBe(`https://github.com/tushargirdhar505/overnight/releases/download/v${appVersion()}/Overnight.dmg`);
  });

  it("is served at the custom domain", () => {
    expect(readFileSync(join(root, "public/CNAME"), "utf8").trim()).toBe("overnight.tushargirdhar.tech");
    expect(site.url).toBe("https://overnight.tushargirdhar.tech");
  });

  it("builds to static files for GitHub Pages", () => {
    const config = readFileSync(join(root, "next.config.ts"), "utf8");
    expect(config).toMatch(/output:\s*"export"/);
    expect(config).not.toMatch(/cacheComponents:\s*true/);
    expect(config).not.toMatch(/partialPrefetching:\s*true/);
  });
});

describe("privacy", () => {
  const files = [...sourceFiles(join(root, "app")), ...sourceFiles(join(root, "components")), ...sourceFiles(join(root, "lib"))];

  it("loads no third-party scripts, trackers or fonts at runtime", () => {
    for (const f of files) {
      const text = readFileSync(f, "utf8");
      for (const host of ["googleapis.com", "gstatic.com", "google-analytics", "googletagmanager", "plausible", "vercel-insights", "unpkg.com", "jsdelivr"]) {
        expect(text.includes(host), `${f} mentions ${host}`).toBe(false);
      }
      expect(/<script[^>]+src=["']https?:/.test(text), `${f} loads a remote script`).toBe(false);
    }
  });

  it("contains no personal email addresses", () => {
    for (const f of files) {
      expect(/@(gmail|yahoo)\./i.test(readFileSync(f, "utf8")), f).toBe(false);
    }
  });
});

describe("phone setup matches the app", () => {
  const read = (p: string) => readFileSync(join(root, p), "utf8");
  const swift = (p: string) => readFileSync(join(repo, p), "utf8");

  it("the Telegram guide uses the app's real menu item, buttons and toggle", () => {
    const guide = read("components/TelegramGuide.tsx");
    const phoneView = swift("Sources/OvernightApp/PhoneView.swift");
    const appModel = swift("Sources/OvernightApp/AppModel.swift");
    expect(appModel).toContain('"Connect phone…"');
    expect(guide).toContain("Connect phone…");
    for (const label of ["Ask on my phone when I'm away from the Mac", "Send test message", "/newbot"]) {
      expect(phoneView).toContain(label);
      expect(guide).toContain(label);
    }
    expect(guide).toContain("https://t.me/BotFather");
    expect(read("components/HowItWorks.tsx")).toContain("<TelegramGuide");
  });

  it("install steps send people to Connect phone…, not Settings", () => {
    const install = read("components/Install.tsx");
    expect(install).toContain("Connect phone…");
    expect(install).not.toMatch(/open <b>Settings<\/b> and link/);
  });

  it("the example approval uses the app's answer window", () => {
    const readme = swift("README.md");
    const minutes = readme.match(/no answer within (\d+) minutes/)?.[1];
    expect(minutes).toBeDefined();
    expect(read("components/PhoneChat.tsx")).toContain(`Answer within ${minutes} min, or it waits for you on the Mac.`);
  });
});

describe("install steps fit the .dmg", () => {
  it("tell people to open the disk image and drag Overnight to Applications", () => {
    const install = readFileSync(join(root, "components/Install.tsx"), "utf8");
    expect(install).toContain("Overnight.dmg");
    expect(install).toMatch(/drag <b>Overnight<\/b> onto <b>Applications<\/b>/);
    expect(install).not.toContain("unzip");
  });
});

describe("the laptop is the real video, with Overnight on its screen", () => {
  const laptop = readFileSync(join(root, "components/Laptop.tsx"), "utf8");
  const files = ["lid-open.mp4", "lid-close.mp4", "lid-closed.jpg", "lid-open.jpg"];

  it.each(files)("uses /video/%s, which ships and stays small", (name) => {
    expect(laptop).toContain(`/video/${name}`);
    const size = statSync(join(root, "public/video", name)).size;
    expect(size).toBeLessThan(1_000_000);
  });

  it("no longer draws the old flat laptop", () => {
    expect(laptop).not.toContain("clip-path:polygon");
  });

  it("puts its own screen over the video's, not the video's desktop", () => {
    // The open frame's screen measured in the 1280×720 video: x 293–987, y 54–453.
    expect(laptop).toMatch(/left:\s*"22\.9%"/);
    expect(laptop).toMatch(/top:\s*"7\.5%"/);
    expect(laptop).toMatch(/width:\s*"54\.3%"/);
    expect(laptop).toMatch(/height:\s*"55\.4%"/);
    expect(laptop).toContain("claude");
  });

  it("has no sound", () => {
    expect(laptop).toContain("muted");
  });
});
