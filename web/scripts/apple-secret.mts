/**
 * Prints the Sign in with Apple client secret: an ES256 JWT signed with your .p8 key.
 * Apple rejects secrets older than 6 months, so rerun this and update APPLE_CLIENT_SECRET
 * on Vercel before then.
 *
 *   pnpm apple:secret
 */
import { config } from "dotenv";
import { createPrivateKey, sign } from "node:crypto";
import { readFileSync } from "node:fs";

config({ path: process.env.ENV_FILE ? [process.env.ENV_FILE] : [".env.local", ".env"], quiet: true });

const teamId = req("APPLE_TEAM_ID");
const keyId = req("APPLE_KEY_ID");
const clientId = req("APPLE_CLIENT_ID");
const key = createPrivateKey(readFileSync(req("APPLE_PRIVATE_KEY_PATH"), "utf8"));

const now = Math.floor(Date.now() / 1000);
const exp = now + 180 * 24 * 60 * 60 - 60;
const b64 = (o: object) => Buffer.from(JSON.stringify(o)).toString("base64url");
const unsigned = `${b64({ alg: "ES256", kid: keyId })}.${b64({
  iss: teamId,
  iat: now,
  exp,
  aud: "https://appleid.apple.com",
  sub: clientId,
})}`;
const sig = sign("sha256", Buffer.from(unsigned), { key, dsaEncoding: "ieee-p1363" }).toString("base64url");

console.log(`${unsigned}.${sig}`);
console.error(`\nExpires ${new Date(exp * 1000).toISOString().slice(0, 10)}. Set it as APPLE_CLIENT_SECRET.`);

function req(name: string) {
  const v = process.env[name];
  if (!v) {
    console.error(`Missing ${name} (see .env.example)`);
    process.exit(1);
  }
  return v;
}
