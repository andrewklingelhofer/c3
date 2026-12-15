import "server-only";
import type { Attribution } from "./attribution";
import { and, eq, isNull, sql } from "drizzle-orm";
import { db } from "@/db";
import { user, waitlistEntry, type WaitlistEntry } from "@/db/schema";

export async function getEntry(userId: string) {
  const [row] = await db.select().from(waitlistEntry).where(eq(waitlistEntry.userId, userId));
  return row ?? null;
}

/** Idempotently puts a user on the waitlist. */
export async function ensureEntry(input: Partial<Attribution> & {
  userId: string;
  country?: string | null;
}): Promise<{ entry: WaitlistEntry; created: boolean }> {
  const existing = await getEntry(input.userId);
  if (existing) return { entry: existing, created: false };

  const [row] = await db
    .insert(waitlistEntry)
    .values({
      userId: input.userId,
      source: input.source,
      medium: input.medium,
      campaign: input.campaign,
      referrerDomain: input.referrerDomain,
      country: input.country?.slice(0, 2) ?? null,
    })
    .onConflictDoNothing()
    .returning();
  if (row) return { entry: row, created: true };

  // A concurrent request created this user's row first.
  const raced = await getEntry(input.userId);
  if (!raced) throw new Error("Could not create waitlist entry");
  return { entry: raced, created: false };
}

/** Normalizes "@name", "x.com/name" or "https://twitter.com/name" to "name". Null if invalid. */
export function normalizeXHandle(raw: string) {
  const v = raw.trim().replace(/^https?:\/\/(www\.)?(x|twitter)\.com\//i, "").replace(/^(x|twitter)\.com\//i, "").replace(/^@/, "").split(/[/?#]/)[0];
  return /^[A-Za-z0-9_]{1,15}$/.test(v) ? v : null;
}

/** Saves the signup questionnaire: name on the user, the rest on their waitlist entry. */
export async function saveProfile(
  userId: string,
  p: { name: string; xHandle: string | null; useCase: string | null },
) {
  await db.transaction(async (tx) => {
    // Answers are write-once: only an entry that hasn't been completed can be updated.
    const [done] = await tx
      .update(waitlistEntry)
      .set({ xHandle: p.xHandle, useCase: p.useCase, completedAt: sql`now()` })
      .where(and(eq(waitlistEntry.userId, userId), isNull(waitlistEntry.completedAt)))
      .returning({ id: waitlistEntry.id });
    if (!done) return;
    await tx.update(user).set({ name: p.name, updatedAt: new Date() }).where(eq(user.id, userId));
  });
}
