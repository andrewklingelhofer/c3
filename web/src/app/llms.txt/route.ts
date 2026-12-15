import { FAQ, POINTS, STEPS } from "@/lib/content";
import { description, publicOrigin } from "@/lib/seo";

// A plain-text summary for AI assistants and agents (https://llmstxt.org), built from the homepage copy.
export function GET() {
  const list = (items: { title: string; body: string }[]) => items.map((i) => `- **${i.title}**: ${i.body}`).join("\n");
  const body = `# Otoni

> ${description}

Otoni is an iPhone app and a Mac app that work as a pair. It is in private beta: join the waitlist at ${publicOrigin}/?waitlist=1. Made by Glacier Labs, LLC.

## How it works

${list(STEPS)}

## Why Otoni

${list(POINTS)}

## FAQ

${FAQ.map(({ q, a }) => `### ${q}\n\n${a}`).join("\n\n")}

## Links

- [Homepage](${publicOrigin}/): overview and waitlist
- [FAQ](${publicOrigin}/#faq): answers to common questions
- [Privacy policy](${publicOrigin}/privacy-policy)
- [Terms and conditions](${publicOrigin}/terms-and-conditions)
- Support: help@glacierlabs.xyz
`;
  return new Response(body, {
    headers: {
      "Content-Type": "text/markdown; charset=utf-8",
      "Cache-Control": "public, max-age=0, s-maxage=86400, stale-while-revalidate=604800",
    },
  });
}
