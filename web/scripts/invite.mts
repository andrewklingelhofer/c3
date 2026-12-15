/**
 * Marks the next N people in line as invited and prints their emails (for TestFlight).
 *
 *   pnpm invite 50           # dry run
 *   pnpm invite 50 --apply
 */
import { config } from "dotenv";
import { Client } from "pg";

config({ path: process.env.ENV_FILE ? [process.env.ENV_FILE] : [".env.local", ".env"], quiet: true });

const n = Number(process.argv[2] ?? 0);
const apply = process.argv.includes("--apply");
if (!Number.isInteger(n) || n <= 0) {
  console.error("Usage: pnpm invite <count> [--apply]");
  process.exit(1);
}

const client = new Client({ connectionString: process.env.DATABASE_URL_UNPOOLED || process.env.DATABASE_URL });
await client.connect();

// Priority: earliest completed signup first.
const { rows } = await client.query<{ id: string; email: string; name: string }>(
  `select w.id, u.email, u.name
     from waitlist_entry w join "user" u on u.id = w.user_id
    where w.status = 'waiting' and w.completed_at is not null
    order by w.created_at
    limit $1`,
  [n],
);

for (const r of rows) console.log(`${r.email}\t${r.name}`);

if (apply && rows.length) {
  await client.query(`update waitlist_entry set status = 'invited', invited_at = now() where id = any($1)`, [
    rows.map((r) => r.id),
  ]);
  console.error(`\nMarked ${rows.length} as invited.`);
} else {
  console.error(`\nDry run: ${rows.length} people. Add --apply to mark them invited.`);
}
await client.end();
