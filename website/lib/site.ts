// Facts the whole site uses. Tests keep the version in step with Resources/Info.plist.
const version = "0.1.0";
const repo = "https://github.com/tushargirdhar505/overnight";

export const site = {
  name: "Overnight",
  url: "https://overnight.tushargirdhar.tech",
  version,
  repo,
  releaseUrl: `${repo}/releases/tag/v${version}`,
  downloadUrl: `${repo}/releases/download/v${version}/Overnight.dmg`,
  licenseUrl: `${repo}/blob/main/LICENSE`,
  requirements: ["Apple Silicon", "macOS 15 or later"],
  uninstallCommand: "/Applications/Overnight.app/Contents/MacOS/Overnight helper uninstall",
  author: "Tushar Girdhar",
} as const;
