import type { MetadataRoute } from "next";
import { publicOrigin } from "@/lib/seo";

const disallow = ["/api/", "/join"];

// AI search and assistant crawlers, named so a blanket bot block upstream never catches them silently.
const AI_AGENTS = [
  "GPTBot",
  "OAI-SearchBot",
  "ChatGPT-User",
  "ClaudeBot",
  "Claude-SearchBot",
  "Claude-User",
  "PerplexityBot",
  "Perplexity-User",
  "Google-Extended",
  "Applebot-Extended",
  "Meta-ExternalAgent",
  "CCBot",
];

export default function robots(): MetadataRoute.Robots {
  return {
    rules: [
      { userAgent: "*", allow: "/", disallow },
      { userAgent: AI_AGENTS, allow: "/", disallow },
    ],
    sitemap: `${publicOrigin}/sitemap.xml`,
  };
}
