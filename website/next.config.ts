import type { NextConfig } from "next";

// A static site for GitHub Pages: `next build` writes plain files to out/.
// Cache Components and Partial Prefetching don't work with static exports yet.
const nextConfig: NextConfig = {
  output: "export",
  images: { unoptimized: true },
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
