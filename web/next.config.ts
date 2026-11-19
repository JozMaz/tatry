import type { NextConfig } from "next";

// Static site: `next build` writes plain HTML into out/, which the Worker taternik-web serves
// (wrangler.jsonc). No server, so no cacheComponents / partial prefetching.
const nextConfig: NextConfig = {
  output: "export",
  // /cs/privacy/ → out/cs/privacy/index.html (the app links to these addresses)
  trailingSlash: true,
  images: { unoptimized: true },
  // one 404 page for the whole site – each language has its own root layout
  experimental: { globalNotFound: true },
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
