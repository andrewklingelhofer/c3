import { and, eq, gt } from "drizzle-orm";
import { z } from "zod";
import { db, schema } from "@/db";
import { digest, grantID, nativeError, nativeHeaders, randomValue } from "@/lib/native-auth";
import { ensureEntry } from "@/lib/waitlist";
import { scrubbed } from "@/lib/scrubbed";

const payload = z.object({ code: z.string().regex(randomValue), verifier: z.string().regex(randomValue) });

export const POST = scrubbed("native exchange POST", async (request: Request) => {
  if (!request.headers.get("content-type")?.startsWith("application/json")) return nativeError(415);
  const parsed = payload.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return nativeError();
  const { code, verifier } = parsed.data;
  const { verification, session } = schema;
  // An atomic delete makes the grant single-use. The verifier never travels in a URL.
  const [grant] = await db.delete(verification).where(and(
    eq(verification.id, grantID(code, digest(verifier))), gt(verification.expiresAt, new Date()),
  )).returning({ sessionId: verification.value });
  if (!grant) return nativeError(401);
  const [current] = await db.select({ token: session.token, userId: session.userId }).from(session)
    .where(and(eq(session.id, grant.sessionId), gt(session.expiresAt, new Date())));
  if (!current) return nativeError(401);
  await ensureEntry({ userId: current.userId, source: "native", country: request.headers.get("x-vercel-ip-country") });
  return Response.json({ token: current.token }, { headers: nativeHeaders });
}, () => nativeError(503));
