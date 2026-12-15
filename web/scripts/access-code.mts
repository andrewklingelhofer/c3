import { config } from "dotenv";
import { Client } from "pg";
import { writeFile, unlink, realpath } from "node:fs/promises";
import { isAbsolute, dirname, basename, resolve } from "node:path";
import { codeDigest, createAccessCode } from "../src/lib/access-code";

config({ path: process.env.ENV_FILE ?? ".env.local", quiet: true });
const [action, label, file, seats = "1", days = "30"] = process.argv.slice(2);
const dbURL = process.env.DATABASE_URL_UNPOOLED || process.env.DATABASE_URL;
if (!dbURL) throw Error("No database configuration");
const url = new URL(dbURL);
if (!["localhost", "127.0.0.1", "[::1]"].includes(url.hostname) && !process.env.ENV_FILE)
  throw Error("Specify a private ENV_FILE for a non-local database.");
const client = new Client({ connectionString: dbURL.replace("sslmode=require", "sslmode=verify-full") });
await client.connect();
try {
  if (action === "list") {
    console.table((await client.query("SELECT id, label, remaining, expires_at, revoked_at FROM access_code ORDER BY created_at DESC")).rows);
  } else if (action === "revoke" && /^[a-f\d-]{36}$/i.test(label)) {
    const result = await client.query("UPDATE access_code SET revoked_at=now() WHERE id=$1 AND revoked_at IS NULL", [label]);
    console.log("Revoked", result.rowCount);
  } else if (action === "create" && label && isAbsolute(file ?? "") &&
    /^[1-9]\d{0,2}$/.test(seats) && /^[1-9]\d{0,2}$/.test(days)) {
    const dest = resolve(await realpath(dirname(file)), basename(file));
    const repo = await realpath("..");
    if (dest.startsWith(repo + "/")) throw Error("Use a private destination outside the repo.");
    const code = createAccessCode();
    await writeFile(dest, code + "\n", { mode: 0o600, flag: "wx" });
    try {
      const { rows } = await client.query(
        "INSERT INTO access_code (digest,label,remaining,expires_at) VALUES ($1,$2,$3,now()+make_interval(days=>$4)) RETURNING id,remaining,expires_at",
        [codeDigest(code), label, Number(seats), Number(days)]);
      console.log("Created", rows[0]);
    } catch (err) {
      await unlink(dest);
      throw err;
    }
  } else throw Error("Use list, revoke <id>, or create <label> <absolute-private-file> [uses] [days]");
} finally { await client.end(); }
