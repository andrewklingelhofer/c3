import assert from "node:assert/strict";
import test from "node:test";
import { codeDigest, createAccessCode } from "../src/lib/access-code";

test("issued codes are unambiguous and can be pasted with spaces or hyphens", () => {
  const sample = createAccessCode();
  assert.match(sample, /^[A-HJ-NP-Z2-9]{4}(-[A-HJ-NP-Z2-9]{4}){3}$/);
  assert.match(codeDigest(sample)!, /^[0-9a-f]{64}$/);
  assert.equal(codeDigest(sample), codeDigest(" " + sample.toLowerCase().replaceAll("-", " ") + "\n"));
  assert.equal(codeDigest(sample), codeDigest(sample.replaceAll("-", "")));
});

test("public referral links and malformed invites cannot be redeemed", () => {
  const sample = createAccessCode();
  for (const input of ["", "abc234", "0".repeat(16), sample + "-extra", sample.replaceAll("-", "*")]) {
    assert.equal(codeDigest(input), null);
  }
});
