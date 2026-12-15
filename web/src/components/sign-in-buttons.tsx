"use client";

import { useEffect, useState } from "react";
import { authClient } from "@/lib/auth-client";
import { Button } from "@/components/ui/button";
import { AppleLogo, GoogleLogo } from "./brand-icons";

type Provider = "apple" | "google";

const LABEL: Record<Provider, string> = { apple: "Apple", google: "Google" };

export function SignInButtons({ providers }: { providers: Provider[] }) {
  const [busy, setBusy] = useState<Provider | null>(null);
  const [error, setError] = useState<string | null>(null);

  // Safari can restore this page from its back/forward cache after a cancelled login.
  useEffect(() => {
    const restore = () => setBusy(null);
    window.addEventListener("pageshow", restore);
    return () => window.removeEventListener("pageshow", restore);
  }, []);

  async function go(provider: Provider) {
    setError(null);
    setBusy(provider);
    try {
      const result = await authClient.signIn.social({
        provider,
        callbackURL: "/?waitlist=1",
        errorCallbackURL: "/?waitlist=1&auth=failed",
      });
      if (!result.error && result.data?.url) return;
      setError(`${LABEL[provider]} sign-in failed. Please try again.`);
    } catch {
      setError("Couldn’t connect. Check your connection and try again.");
    }
    setBusy(null);
  }

  if (!providers.length) {
    return <p role="status" className="text-center text-sm text-ink-2">Sign-in is temporarily unavailable.</p>;
  }

  return (
    <div className="flex flex-col items-center gap-3">
      <div className="flex w-full flex-col gap-2">
        {(["google", "apple"] as const).filter((p) => providers.includes(p)).map((p) => (
          <Button
            key={p}
            type="button"
            size="lg"
            variant={p === "google" ? "default" : "outline"}
            onClick={() => go(p)}
            disabled={busy !== null}
            className="w-full"
          >
            {p === "apple" ? <AppleLogo className="-mt-0.5 h-4 w-4" /> : <GoogleLogo className="h-4 w-4" />}
            {busy === p ? "Redirecting…" : `Continue with ${LABEL[p]}`}
          </Button>
        ))}
      </div>
      {error && <p role="alert" className="text-[13px] text-destructive">{error}</p>}
    </div>
  );
}
