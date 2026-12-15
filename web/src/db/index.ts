import "server-only";
import { attachDatabasePool } from "@vercel/functions";
import { drizzle } from "drizzle-orm/node-postgres";
import { Pool } from "pg";
import * as schema from "./schema";

// One pool per function instance. On Vercel Fluid compute instances are reused across
// requests, and attachDatabasePool closes idle clients before the instance is suspended.
// DATABASE_URL should be Neon's *pooled* connection string (host contains "-pooler").
const globalForDb = globalThis as unknown as { pool?: Pool };

const pool =
  globalForDb.pool ??
  new Pool({
    // pg treats sslmode=require as verify-full today and warns about it; say so explicitly.
    connectionString: process.env.DATABASE_URL?.replace("sslmode=require", "sslmode=verify-full"),
    max: 5,
    idleTimeoutMillis: 5_000,
  });

if (process.env.NODE_ENV !== "production") globalForDb.pool = pool;
attachDatabasePool(pool);

export const db = drizzle(pool, { schema, casing: "snake_case" });
export { schema };
