import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // OAuth redirects can contain one-time codes. Keep them out of caches and referrers.
  async headers() {
    return [{
      source: "/api/auth/:path*",
      headers: [
        { key: "Cache-Control", value: "private, no-store" },
        { key: "Referrer-Policy", value: "no-referrer" },
        { key: "X-Robots-Tag", value: "noindex" },
        { key: "X-Content-Type-Options", value: "nosniff" },
        { key: "Content-Security-Policy", value: "frame-ancestors 'none'" },
      ],
    }];
  },
  // Existing shared links and in-flight OAuth callbacks now open the homepage dialog.
  async redirects() {
    return [
      { source: "/waitlist", destination: "/?waitlist=1", permanent: true },
      // Support lives in the homepage FAQ (also used as the App Store support URL).
      { source: "/support", destination: "/#faq", permanent: true },
      { source: "/join", destination: "/?waitlist=1", permanent: false },
    ];
  },
  // Preserve preview URLs already cached by social crawlers.
  async rewrites() {
    return [{ source: "/opengraph-image", destination: "/opengraph-image.png" }];
  },
  cacheComponents: true,
  partialPrefetching: true,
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
