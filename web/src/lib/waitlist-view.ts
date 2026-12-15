import "server-only";
import type { Attribution } from "./attribution";
import { auth } from "@/lib/auth";
import { siteUrl } from "@/lib/site";
import { ensureEntry, getEntry } from "@/lib/waitlist";

/**
 * Where a visitor is in the waitlist flow. Serializable: sent to the modal as JSON.
 * Never includes a position, totals or referral counts: nothing about the size of the list leaves the server.
 */
export type WaitlistView =
  | { kind: "signed-out" }
  | { kind: "questions"; email: string; defaults: { name: string } }
  | {
      kind: "joined";
      firstName: string | null;
      email: string;
      status: "waiting" | "invited" | "active";
      referralUrl: string;
      friendJoined: boolean;
    };

/**
 * Signed in but not on the list yet (first visit back from Apple/Google): add them, crediting
 * whoever referred them. Idempotent, so repeat calls are harmless.
 */
export async function loadWaitlistView(
  headers: Headers,
  join: Partial<Attribution> & { referralCode?: string | null; country?: string | null },
): Promise<WaitlistView> {
  const session = await auth.api.getSession({ headers });
  if (!session) return { kind: "signed-out" };

  const entry = (await getEntry(session.user.id)) ?? (await ensureEntry({ userId: session.user.id, ...join })).entry;

  if (!entry.completedAt && entry.status === "waiting") {
    return { kind: "questions", email: session.user.email, defaults: { name: session.user.name ?? "" } };
  }

  return {
    kind: "joined",
    firstName: session.user.name?.split(" ")[0] || null,
    email: session.user.email,
    status: entry.status,
    referralUrl: `${siteUrl}/?r=${entry.referralCode}`,
    friendJoined: entry.referralCount > 0,
  };
}
