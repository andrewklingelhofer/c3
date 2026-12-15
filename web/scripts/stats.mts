/** Read-only aggregate counts. Production is always an explicit opt-in. */
import { readFileSync } from "node:fs";
import { config, parse } from "dotenv";
import { Client } from "pg";

function productionUrl() {
  // Sensitive integration credentials cannot be pulled from Vercel.
  const file = process.env.ENV_FILE || ".env.prod";
  const url = parse(readFileSync(file)).DATABASE_URL_UNPOOLED;
  if (!url || !new URL(url).hostname.endsWith(".neon.tech")) throw new Error("Expected a Neon connection");
  return url;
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
      count(*) FILTER (WHERE status = 'waiting')::int AS waiting,
      count(*) FILTER (WHERE status = 'invited')::int AS invited
    FROM waitlist_entry`);
  console.log(production ? "Otoni production" : "Otoni configured database");
  console.table(result.rows);
  const byChannel = await db.query(`
    SELECT coalesce(source, referrer_domain, 'direct / unknown') AS channel,
           medium, campaign, referrer_domain,
           count(*)::int AS signups,
           count(completed_at)::int AS profiles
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
