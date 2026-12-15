/** Read-only aggregate counts. The production connection lives only in this process. */
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { config, parse } from "dotenv";
import { Client } from "pg";

function productionUrl() {
  const dir = mkdtempSync(join(tmpdir(), "otoni-stats-"));
  try {
    const file = join(dir, "production.env");
    execFileSync("vercel", ["env", "pull", file, "--environment", "production", "--yes"],
      { stdio: ["ignore", "ignore", "inherit"] });
    const url = parse(readFileSync(file)).DATABASE_URL_UNPOOLED;
    if (!url || !new URL(url).hostname.endsWith(".neon.tech")) throw new Error("Expected a Neon connection");
    return url;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const production = process.argv.includes("--production");
if (!production) config({ path: [".env.local", ".env"], quiet: true });
const url = production ? productionUrl() : process.env.DATABASE_URL;
if (!url) throw new Error("Missing database connection");
const db = new Client({ connectionString: url.replace("sslmode=require", "sslmode=verify-full"), connectionTimeoutMillis: 10000 });
await db.connect();
try {
  await db.query("BEGIN READ ONLY");
  const result = await db.query(`
    SELECT count(*)::int AS signups,
      count(*) FILTER (WHERE created_at >= now() - interval '24 hours')::int AS last_24h,
      count(*) FILTER (WHERE created_at >= now() - interval '7 days')::int AS last_7d,
      count(*) FILTER (WHERE completed_at IS NOT NULL)::int AS profiles,
      count(*) FILTER (WHERE referred_by IS NOT NULL)::int AS referred,
      count(*) FILTER (WHERE status = 'waiting')::int AS waiting,
      count(*) FILTER (WHERE status = 'invited')::int AS invited
    FROM waitlist_entry`);
  console.log(production ? "Otoni production" : "Otoni configured database");
  console.table(result.rows);
  const byChannel = await db.query(`
    SELECT coalesce(source, referrer_domain, CASE WHEN referred_by IS NOT NULL THEN 'invitation' ELSE 'direct / unknown' END) AS channel,
           medium, campaign, referrer_domain,
           count(*)::int AS signups,
           count(completed_at)::int AS profiles,
           count(referred_by)::int AS referred
    FROM waitlist_entry
    GROUP BY 1, 2, 3, 4
    ORDER BY signups DESC, channel, campaign
    LIMIT 30`);
  console.log("Top 30 signup sources, all time");
  console.table(byChannel.rows);
  await db.query("COMMIT");
} finally {
  await db.end();
}
