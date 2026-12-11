# Overnight website

The site at https://overnight.tushargirdhar.tech. Next.js (App Router) + Tailwind CSS 4 + Motion,
built as a static export (`out/`) for GitHub Pages. No trackers; fonts are self-hosted at build time.

```bash
npm install
npm run dev      # http://localhost:3000
npm test         # site facts, privacy, and the keep-awake rules used by the demo
npm run build    # static files in out/
```

- `lib/site.ts`: version and download link. Tests keep it in step with `../Resources/Info.plist`.
- `lib/policy.ts`: the "Will my Mac stay awake?" demo's rules, ported from
  `../Sources/OvernightCore/Policy.swift`. Change both together.
