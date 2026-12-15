import assert from "node:assert/strict";
import test from "node:test";
import { firstTouch, readAttribution } from "../src/lib/attribution";

const landing = new URL("https://otoni.app/");
test("source tags coexist with a referral, without storing URLs or personal details", () => {
  const url = new URL("?utm_source=X&utm_campaign=Launch&utm_medium=social&r=abc234", landing);
  const touch = firstTouch(url, "https://old.reddit.com/r/Mac/?id=private");
  assert.deepEqual(touch, { source: "x", medium: "social", campaign: "launch", referrerDomain: "reddit.com" });
  assert.deepEqual(readAttribution(JSON.stringify(touch)), touch);
});
test("preserves useful untagged domains and skips login redirects and self visits", () => {
  assert.equal(firstTouch(landing, "https://news.ycombinator.com/item?id=12")?.referrerDomain, "ycombinator.com");
  for (const ref of ["https://accounts.google.com/", "https://appleid.apple.com/", "https://www.otoni.app/", "not a URL"]) {
    assert.equal(firstTouch(landing, ref), null);
  }
  assert.equal(firstTouch(new URL("?waitlist=1", landing), "https://google.com/"), null);
});
test("handles malformed tags, expired formats and old campaign cookies", () => {
  assert.equal(firstTouch(new URL("?utm_source=a%40b.com", landing), null), null);
  assert.equal(readAttribution("not-json", "reddit").source, "reddit");
  assert.equal(readAttribution('{"campaign":{}, "referrerDomain":"https://site.org/path"}').referrerDomain, null);
});
