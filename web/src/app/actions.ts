"use server";

import { headers } from "next/headers";
import { z } from "zod";
import { auth } from "@/lib/auth";
import { LIMITS } from "@/lib/limits";
import { getEntry, normalizeXHandle, saveProfile } from "@/lib/waitlist";

async function requireUser() {
  const session = await auth.api.getSession({ headers: await headers() });
  if (!session) throw new Error("Not signed in");
  return session.user;
}

export type ProfileState = {
  ok?: boolean;
  errors?: Partial<Record<"name" | "xHandle" | "useCase" | "form", string>>;
} | null;

const Profile = z.object({
  name: z
    .string()
    .trim()
    .min(1, "Tell us what to call you.")
    .max(LIMITS.name, `Please keep your name under ${LIMITS.name} characters.`),
  xHandle: z.string().trim().max(LIMITS.xHandle, `That’s too long for an X handle.`),
  useCase: z
    .string()
    .trim()
    .max(LIMITS.useCase, `Please keep this under ${LIMITS.useCase.toLocaleString()} characters.`),
});

/** One-time questionnaire. Answers are locked once submitted. */
export async function submitProfile(_prev: ProfileState, form: FormData): Promise<ProfileState> {
  const user = await requireUser();
  try {
    return await saveAnswers(user.id, form);
  } catch {
    // Database errors carry the answers as SQL parameters; keep them out of the logs.
    console.error("profile submit failed");
    return { errors: { form: "Something went wrong. Please try again." } };
  }
}

async function saveAnswers(userId: string, form: FormData): Promise<ProfileState> {
  const entry = await getEntry(userId);
  if (!entry) return { errors: { form: "Please sign in again to join the waitlist." } };
  if (entry.completedAt) return { ok: true }; // already submitted; nothing to change

  const parsed = Profile.safeParse({
    name: form.get("name") ?? "",
    xHandle: form.get("xHandle") ?? "",
    useCase: form.get("useCase") ?? "",
  });
  if (!parsed.success) {
    const errors: NonNullable<ProfileState>["errors"] = {};
    for (const issue of parsed.error.issues) errors[issue.path[0] as keyof typeof errors] ??= issue.message;
    return { errors };
  }

  const { name, xHandle, useCase } = parsed.data;
  const handle = xHandle ? normalizeXHandle(xHandle) : null;
  if (xHandle && !handle) return { errors: { xHandle: "That doesn’t look like an X handle." } };

  await saveProfile(userId, { name, xHandle: handle, useCase: useCase || null });
  return { ok: true };
}
