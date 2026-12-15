import "server-only";
import { auth } from "@/lib/auth";
import { siteUrl } from "@/lib/site";
import { ensureEntry, getEntry, getStanding, REFERRAL_BOOST_DAYS } from "@/lib/waitlist";

/** Where a visitor is in the waitlist flow. Serializable: sent to the modal as JSON. */
export type WaitlistView =
  | { kind: "signed-out" }
  | {
      kind: "questions";
      position: number;
      email: string;
      defaults: { name: string; xHandle: string; useCase: string };
    }
  | {
      kind: "joined";
      firstName: string | null;
      email: string;
      position: number;
      status: "waiting" | "invited" | "active";
      referralCount: number;
      referralUrl: string;
      boostDays: number;
      defaults: { name: string; xHandle: string; useCase: string };
    };

/**
 * Signed in but not on the list yet (first visit back from Apple/Google): add them, crediting
 * whoever referred them. Idempotent, so repeat calls are harmless.
 */
export async function loadWaitlistView(
  headers: Headers,
  join: { referralCode?: string | null; source?: string | null; country?: string | null },
): Promise<WaitlistView> {
  const session = await auth.api.getSession({ headers });
  if (!session) return { kind: "signed-out" };

  const entry = (await getEntry(session.user.id)) ?? (await ensureEntry({ userId: session.user.id, ...join })).entry;

  const defaults = {
    name: session.user.name ?? "",
    xHandle: entry.xHandle ?? "",
    useCase: entry.useCase ?? "",
  };
  const { position } = await getStanding(entry);
  if (!entry.completedAt && entry.status === "waiting") {
    return { kind: "questions", position, email: session.user.email, defaults };
  }

  return {
    kind: "joined",
    firstName: session.user.name?.split(" ")[0] || null,
    email: session.user.email,
    position,
    status: entry.status,
    referralCount: entry.referralCount,
    referralUrl: `${siteUrl}/?r=${entry.referralCode}`,
    boostDays: REFERRAL_BOOST_DAYS,
    defaults,
  };
}
