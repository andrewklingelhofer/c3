import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  poweredByHeader: false,
  async headers() {
    return [
      {
        source: "/:path*",
        headers: [
          { key: "X-Content-Type-Options", value: "nosniff" },
          { key: "X-Frame-Options", value: "DENY" },
          { key: "Content-Security-Policy", value: "frame-ancestors 'none'; base-uri 'self'; object-src 'none'" },
          { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
          { key: "Permissions-Policy", value: "camera=(), microphone=(), geolocation=()" },
        ],
      },
      // Keep sign-in codes, native grants and account responses out of caches and referrers.
      {
        source: "/api/:path*",
        headers: [
          { key: "Cache-Control", value: "private, no-store" },
          { key: "Referrer-Policy", value: "no-referrer" },
          { key: "X-Robots-Tag", value: "noindex" },
        ],
      },
    ];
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
