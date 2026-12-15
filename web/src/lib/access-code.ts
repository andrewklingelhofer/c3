import { createHash, randomInt } from "node:crypto";

// 16 characters, 80 random bits. O, I, 0 and 1 are deliberately absent.
const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

export function createAccessCode() {
  const group = () => Array.from({ length: 4 }, () => alphabet[randomInt(alphabet.length)]).join("");
  return [group(), group(), group(), group()].join("-");
}

export function codeDigest(input: string) {
  const code = input.replace(/[\s-]/g, "").toUpperCase();
  if (!/^[A-HJ-NP-Z2-9]{16}$/.test(code)) return null;
  return createHash("sha256").update(code).digest("hex");
}
