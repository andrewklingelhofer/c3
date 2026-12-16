import { FAQ, POINTS, STEPS } from "@/lib/content";
import { description, publicOrigin } from "@/lib/seo";

// A plain-text summary for AI assistants and agents (https://llmstxt.org), built from the homepage copy.
export function GET() {
  const list = (items: { title: string; body: string }[]) => items.map((i) => `- **${i.title}**: ${i.body}`).join("\n");
  const body = `# C3

> ${description}

C3 is an iPhone app and a Mac app that work as a pair. Marcus Gibson built C3 as a fork of [Otoni](https://github.com/ayush-goyal/otoni) by Ayush Goyal and the Otoni contributors.

## How it works

${list(STEPS)}

## Why C3

${list(POINTS)}

## FAQ

${FAQ.map(({ q, a }) => `### ${q}\n\n${a}`).join("\n\n")}

## Links

- [Homepage](${publicOrigin}/): overview
- [FAQ](${publicOrigin}/#faq): answers to common questions
- [Privacy policy](${publicOrigin}/privacy-policy)
- [Terms and conditions](${publicOrigin}/terms-and-conditions)
- [Build from source](https://github.com/creedants/c3#run-from-source)
`;
  return new Response(body, {
    headers: {
      "Content-Type": "text/markdown; charset=utf-8",
      "Cache-Control": "public, max-age=0, s-maxage=86400, stale-while-revalidate=604800",
    },
  });
}
