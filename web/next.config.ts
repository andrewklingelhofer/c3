import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Existing shared links and in-flight OAuth callbacks now open the homepage dialog.
  async redirects() {
    return [
      { source: "/waitlist", destination: "/?waitlist=1", permanent: true },
      { source: "/join", destination: "/?waitlist=1", permanent: false },
    ];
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
