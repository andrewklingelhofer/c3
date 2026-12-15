import assert from "node:assert/strict";
import test from "node:test";
import { FAQ, POINTS, STEPS } from "../src/lib/content";
import { GET } from "../src/app/llms.txt/route";
import { structuredData } from "../src/lib/seo";

test("llms.txt carries every homepage section and FAQ answer", async () => {
  const text = await GET().text();
  for (const item of [...STEPS, ...POINTS]) assert.ok(text.includes(item.body), item.title);
  for (const { q, a } of FAQ) assert.ok(text.includes(q) && text.includes(a), q);
});

test("structured data lists the same FAQ as the page", () => {
  const faq = structuredData["@graph"].find((n) => n["@type"] === "FAQPage") as { mainEntity: { name: string }[] };
  assert.deepEqual(faq.mainEntity.map((e) => e.name), FAQ.map((f) => f.q));
});
