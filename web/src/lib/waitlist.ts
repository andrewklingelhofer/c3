import "server-only";
import type { Attribution } from "./attribution";
import { randomInt } from "node:crypto";
import { and, eq, isNull, ne, sql } from "drizzle-orm";
import { db } from "@/db";
import { user, waitlistEntry, type WaitlistEntry } from "@/db/schema";

/**
 * Referral priority (never shown to anyone; only used when we pick who to invite next):
 * - each friend who *completes* signup with your link moves you up REFERRAL_BOOST_DAYS,
 *   counting at most MAX_REFERRAL_CREDITS friends, so the program can't be farmed;
 * - someone who joins through a friend's link gets INVITED_BOOST_DAYS themselves (two-sided).
 */
export const REFERRAL_BOOST_DAYS = 3;
export const MAX_REFERRAL_CREDITS = 5;
export const INVITED_BOOST_DAYS = 1;
export const REF_COOKIE = "tether_ref";
export const REF_CODE_RE = /^[a-z2-9]{6}$/;

const ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"; // no 0/o/1/l/i

function newReferralCode() {
  let s = "";
  for (let i = 0; i < 6; i++) s += ALPHABET[randomInt(ALPHABET.length)];
  return s;
}

export async function getEntry(userId: string) {
  const [row] = await db.select().from(waitlistEntry).where(eq(waitlistEntry.userId, userId));
  return row ?? null;
}

/**
 * Idempotently puts a user on the waitlist and remembers who referred them (never themselves).
 * The referrer is credited later, when this person completes the questionnaire.
 */
export async function ensureEntry(input: Partial<Attribution> & {
  userId: string;
  referralCode?: string | null;
  country?: string | null;
}): Promise<{ entry: WaitlistEntry; created: boolean }> {
  const existing = await getEntry(input.userId);
  if (existing) return { entry: existing, created: false };

  return db.transaction(async (tx) => {
    let referrerId: string | null = null;
    if (input.referralCode && REF_CODE_RE.test(input.referralCode)) {
      const [ref] = await tx
        .select({ id: waitlistEntry.id })
        .from(waitlistEntry)
        .where(
          and(
            eq(waitlistEntry.referralCode, input.referralCode),
            ne(waitlistEntry.userId, input.userId),
          ),
        );
      referrerId = ref?.id ?? null;
    }

    for (let attempt = 0; attempt < 5; attempt++) {
      const [row] = await tx
        .insert(waitlistEntry)
        .values({
          userId: input.userId,
          referralCode: newReferralCode(),
          referredBy: referrerId,
          source: input.source,
          medium: input.medium,
          campaign: input.campaign,
          referrerDomain: input.referrerDomain,
          country: input.country?.slice(0, 2) ?? null,
        })
        .onConflictDoNothing()
        .returning();

      if (row) return { entry: row, created: true };

      // Conflict: either a concurrent request created this user's row, or the code collided.
      const [raced] = await tx
        .select()
        .from(waitlistEntry)
        .where(eq(waitlistEntry.userId, input.userId));
      if (raced) return { entry: raced, created: false };
    }
    throw new Error("Could not allocate a referral code");
  });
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
      .returning({ id: waitlistEntry.id, referredBy: waitlistEntry.referredBy });
    if (!done) return;
    await tx.update(user).set({ name: p.name, updatedAt: new Date() }).where(eq(user.id, userId));
    // A referral only counts once the friend has actually finished signing up (happens once, above).
    if (done.referredBy) {
      await tx
        .update(waitlistEntry)
        .set({ referralCount: sql`${waitlistEntry.referralCount} + 1` })
        .where(eq(waitlistEntry.id, done.referredBy));
    }
  });
}

/** First name of whoever owns a referral code, for the "invited you" note. Nothing else. */
export async function getInviterFirstName(code: string) {
  if (!REF_CODE_RE.test(code)) return null;
  const [row] = await db
    .select({ name: user.name })
    .from(waitlistEntry)
    .innerJoin(user, eq(user.id, waitlistEntry.userId))
    .where(eq(waitlistEntry.referralCode, code));
  const first = row?.name?.trim().split(/\s+/)[0];
  return first && first.length <= 40 ? first : null;
}
