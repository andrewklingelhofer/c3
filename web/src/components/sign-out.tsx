"use client";

import { useState } from "react";
import { authClient } from "@/lib/auth-client";

export function SignOut() {
  const [state, setState] = useState<"idle" | "busy" | "failed">("idle");
  async function signOut() {
    setState("busy");
    try {
      const { error } = await authClient.signOut();
      if (!error) {
        window.location.replace("/#waitlist");
        return;
      }
    } catch {
      // Allow retry after a network failure.
    }
    setState("failed");
  }

  return (
    <button type="button" disabled={state === "busy"} onClick={signOut}
      className="min-h-11 cursor-pointer px-3 text-sm text-muted-foreground underline underline-offset-4">
      {state === "failed" ? "Couldn’t sign out. Retry" : state === "busy" ? "Signing out…" : "Sign out"}
    </button>
  );
}
