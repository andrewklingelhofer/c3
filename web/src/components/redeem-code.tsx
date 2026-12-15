"use client";

import { useState } from "react";
import { ChevronDown, Ticket } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";

export function RedeemCode({ onApproved }: { onApproved: () => void | Promise<void> }) {
  const [open, setOpen] = useState(false);
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const normalized = code.replace(/[\s-]/g, "").toUpperCase();

  return (
    <div className="mt-4 border-t border-line pt-3">
      <button type="button" aria-expanded={open} disabled={busy}
        onClick={() => { setOpen(!open); setError(""); setCode(""); }}
        className="flex min-h-10 w-full cursor-pointer items-center gap-2 text-sm font-medium text-ink-2 hover:text-ink">
        <Ticket aria-hidden className="size-4" />
        Have an invite code?
        <ChevronDown aria-hidden className={`ml-auto size-4 transition-transform ${open ? "rotate-180" : ""}`} />
      </button>
      {open && (
        <form className="mt-2" onSubmit={async (event) => {
          event.preventDefault();
          if (busy) return;
          if (!/^[A-HJ-NP-Z2-9]{16}$/.test(normalized)) {
            setError("Enter all 16 letters and numbers from your invite.");
            return;
          }
          setBusy(true);
          setError("");
          try {
            const res = await fetch("/api/access/redeem", {
              method: "POST", headers: { "Content-Type": "application/json" },
              body: JSON.stringify({ code: normalized }),
            });
            if (res.ok) {
              setCode("");
              await onApproved();
            } else if (res.status === 429) setError("Too many tries. Wait 10 minutes and try again.");
            else if (res.status === 401) setError("Your session expired. Close this window and sign in again.");
            else if (res.status === 400) setError("That code is invalid or no longer available.");
            else setError("Couldn’t verify your code. Please try again.");
          } catch {
            setError("Check your connection and try again.");
          } finally {
            setBusy(false);
          }
        }}>
          <div className="flex gap-2">
            <Input aria-label="Invite code" placeholder="Enter invite code" value={code} maxLength={64}
              autoCapitalize="characters" autoComplete="off" spellCheck={false} autoCorrect="off"
              className="min-w-0 font-mono text-base tracking-tight placeholder:font-sans"
              onChange={e => { setCode(e.target.value.toUpperCase()); setError(""); }}
              disabled={busy} aria-invalid={!!error} />
            <Button type="submit" className="h-11 rounded-lg" disabled={busy || !normalized}>
              {busy ? "Checking…" : "Redeem"}
            </Button>
          </div>
          {error && <p role="alert" className="mt-2 text-[13px] text-destructive">{error}</p>}
        </form>
      )}
    </div>
  );
}
