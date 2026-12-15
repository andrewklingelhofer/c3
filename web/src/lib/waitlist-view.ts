import "server-only";
import type { Attribution } from "./attribution";
import { auth } from "@/lib/auth";
import { publicOrigin } from "@/lib/seo";
import { ensureEntry } from "@/lib/waitlist";

/**
 * Where a visitor is in the waitlist flow. Serializable: sent to the modal as JSON.
 * Never includes a position or totals: nothing about the size of the list leaves the server.
 */
export type WaitlistView =
  | { kind: "signed-out" }
  | { kind: "questions"; email: string; defaults: { name: string } }
  | {
      kind: "joined";
      firstName: string | null;
      email: string;
      status: "waiting" | "invited" | "active";
      shareUrl: string;
    };

/**
 * Signed in but not on the list yet (first visit back from Apple/Google): add them.
 * Idempotent, so repeat calls are harmless.
 */
export async function loadWaitlistView(
  headers: Headers,
  join: Partial<Attribution> & { country?: string | null },
): Promise<WaitlistView> {
  const session = await auth.api.getSession({ headers });
  if (!session) return { kind: "signed-out" };

  // ensureEntry reads first, so a returning visitor costs one query.
  const { entry } = await ensureEntry({ userId: session.user.id, ...join });

  if (!entry.completedAt && entry.status === "waiting") {
    return { kind: "questions", email: session.user.email, defaults: { name: session.user.name ?? "" } };
  }

  return {
    kind: "joined",
    firstName: session.user.name?.split(" ")[0] || null,
    email: session.user.email,
    status: entry.status,
    shareUrl: publicOrigin,
  };
}
