import { and, eq, gt, isNull, sql } from "drizzle-orm";
import { db, schema } from "@/db";
import { auth } from "@/lib/auth";
import { codeDigest } from "@/lib/access-code";
import { nativeHeaders } from "@/lib/native-auth";
import { scrubbed } from "@/lib/scrubbed";

function reply(status: number) {
  return Response.json({ approved: status === 200 }, { status, headers: nativeHeaders });
}

export const POST = scrubbed("access redeem POST", async (request: Request) => {
  const headers = request.headers;
  if (headers.get("content-type")?.split(";")[0].trim() !== "application/json") return reply(415);
  const bearer = headers.get("authorization");
  // Native calls never fall back to an unrelated website cookie. Browser calls must be same-origin.
  if (bearer !== null && !/^Bearer \S+$/i.test(bearer)) return reply(401);
  const origin = headers.get("origin");
  const expected = new URL(process.env.BETTER_AUTH_URL || request.url).origin;
  if ((!bearer || origin) && origin !== expected) return reply(403);
  const current = await auth.api.getSession({
    headers: bearer ? new Headers({ authorization: bearer }) : headers,
    query: { disableCookieCache: true },
  });
  if (!current) return reply(401);
  if (Number(headers.get("content-length")) > 1024) return reply(413);
  const body = await request.json().catch(() => null);
  if (typeof body?.code !== "string" || body.code.length > 64) return reply(400);
  const digest = codeDigest(body.code);
  if (!digest) return reply(400);

  const userId = current.user.id;
  const { waitlistEntry: entries, accessAttempt: attempts, accessCode: codes } = schema;
  // Both sign-in paths create the entry before showing the waiting screen.
  const status = await db.transaction(async (tx) => {
    const [entry] = await tx.select({ status: entries.status }).from(entries)
      .where(eq(entries.userId, userId)).for("update");
    if (!entry) return 409;
    if (entry.status !== "waiting") return 200; // retry after a lost response costs nothing

    const fresh = sql`${attempts.startedAt} <= now() - interval '10 minutes'`;
    const [attempt] = await tx.insert(attempts)
      .values({ userId, attempts: 1, startedAt: sql`now()` })
      .onConflictDoUpdate({
        target: attempts.userId,
        set: {
          startedAt: sql`case when ${fresh} then now() else ${attempts.startedAt} end`,
          attempts: sql`case when ${fresh} then 1 else ${attempts.attempts} + 1 end`,
        },
        setWhere: sql`${fresh} or ${attempts.attempts} < 5`,
      }).returning({ count: attempts.attempts });
    if (!attempt) return 429;

    // A conditional UPDATE serializes contenders for the last available use.
    const [claimed] = await tx.update(codes).set({ remaining: sql`${codes.remaining} - 1` })
      .where(and(eq(codes.digest, digest), isNull(codes.revokedAt), gt(codes.remaining, 0),
        gt(codes.expiresAt, sql`now()`))).returning({ id: codes.id });
    if (!claimed) return 400;
    await tx.update(entries).set({ status: "invited", invitedAt: sql`now()` }).where(eq(entries.userId, userId));
    await tx.update(attempts).set({ redeemedId: claimed.id }).where(eq(attempts.userId, userId));
    return 200;
  });
  return reply(status);
}, () => reply(503));
