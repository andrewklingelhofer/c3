"use server";

import { headers } from "next/headers";
import { z } from "zod";
import { auth } from "@/lib/auth";
import { normalizeXHandle, saveProfile } from "@/lib/waitlist";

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
  name: z.string().trim().min(1, "Tell us what to call you.").max(80, "That’s a long name. Keep it under 80 characters."),
  xHandle: z.string().trim().max(60),
  useCase: z.string().trim().max(280, "Keep it under 280 characters."),
});

export async function submitProfile(_prev: ProfileState, form: FormData): Promise<ProfileState> {
  const user = await requireUser();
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

  await saveProfile(user.id, {
    name,
    xHandle: handle,
    useCase: useCase || null,
  });
  return { ok: true };
}
