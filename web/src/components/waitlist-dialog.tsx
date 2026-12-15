"use client";

import { AnimatePresence, motion } from "motion/react";
import Image from "next/image";
import { createContext, useCallback, useContext, useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "@/components/ui/dialog";
import type { WaitlistView } from "@/lib/waitlist-view";
import { Questionnaire } from "./questionnaire";
import { SignInButtons } from "./sign-in-buttons";

type Ctx = { open: () => void; inviter: string | null };
const WaitlistCtx = createContext<Ctx>({ open: () => {}, inviter: null });

type Step = WaitlistView | { kind: "loading" } | { kind: "error" };

const REF_KEY = "otoni_ref";

export function WaitlistProvider({ providers, children }: { providers: Array<"apple" | "google">; children: ReactNode }) {
  const [isOpen, setOpen] = useState(false);
  const [step, setStep] = useState<Step>({ kind: "loading" });
  const [inviter, setInviter] = useState<string | null>(null);
  // Read once on the client; the dialog isn't rendered during hydration, so this can't mismatch.
  const [authFailed] = useState(
    () => typeof window !== "undefined" && new URLSearchParams(window.location.search).get("auth") === "failed",
  );

  const refresh = useCallback(async () => {
    try {
      const res = await fetch("/api/waitlist/me", { method: "POST", cache: "no-store" });
      setStep(res.ok ? ((await res.json()) as WaitlistView) : { kind: "error" });
    } catch {
      setStep({ kind: "error" });
    }
  }, []);

  const open = useCallback(() => {
    setOpen(true);
    void refresh();
  }, [refresh]);

  // Coming back from Apple/Google (/?waitlist=1) reopens the modal on the next step.
  useEffect(() => {
    const url = new URL(window.location.href);
    if (!url.searchParams.has("waitlist") && url.hash !== "#waitlist") return;
    url.hash = "waitlist";
    url.searchParams.delete("waitlist");
    url.searchParams.delete("auth");
    window.history.replaceState(null, "", url.pathname + url.search + url.hash);
    // Open after the first paint so the page doesn't flash behind the modal.
    const id = requestAnimationFrame(open);
    return () => cancelAnimationFrame(id);
  }, [open]);

  // Arrived through a friend's link: remember the code for this visit and look up their first name.
  useEffect(() => {
    let code: string | null = null;
    try {
      code = new URLSearchParams(window.location.search).get("r")?.toLowerCase() ?? sessionStorage.getItem(REF_KEY);
      if (code) sessionStorage.setItem(REF_KEY, code);
    } catch {
      /* storage blocked */
    }
    if (!code || !/^[a-z2-9]{6}$/.test(code)) return;
    let alive = true;
    fetch(`/api/invite?r=${code}`)
      .then((r) => (r.ok ? r.json() : null))
      .then((d: { name: string | null } | null) => alive && d?.name && setInviter(d.name))
      .catch(() => {});
    return () => {
      alive = false;
    };
  }, []);

  return (
    <WaitlistCtx.Provider value={{ open, inviter }}>
      {children}
      <Dialog
        open={isOpen}
        onOpenChange={(next) => {
          setOpen(next);
          if (!next && window.location.hash === "#waitlist") {
            window.history.replaceState(null, "", window.location.pathname + window.location.search);
          }
        }}
      >
        <DialogContent aria-describedby={undefined} onOpenAutoFocus={(e) => e.preventDefault()}>
          <AutoHeight>
            <AnimatePresence mode="popLayout" initial={false}>
              <motion.div
                key={step.kind}
                initial={{ opacity: 0, y: 8, filter: "blur(4px)" }}
                animate={{ opacity: 1, y: 0, filter: "blur(0px)" }}
                exit={{ opacity: 0, y: -6, filter: "blur(4px)" }}
                transition={{ duration: 0.28, ease: [0.2, 0.9, 0.25, 1] }}
                className="p-6 sm:p-7"
              >
                <StepView step={step} providers={providers} authFailed={authFailed} inviter={inviter} onRefresh={refresh} />
              </motion.div>
            </AnimatePresence>
          </AutoHeight>
        </DialogContent>
      </Dialog>
    </WaitlistCtx.Provider>
  );
}

export function useWaitlist() {
  return useContext(WaitlistCtx);
}

/** A button anywhere on the page that opens the waitlist modal. */
export function JoinButton({ children = "Join the waitlist", ...props }: React.ComponentProps<typeof Button>) {
  const { open } = useWaitlist();
  return (
    <Button type="button" onClick={open} {...props}>
      {children}
    </Button>
  );
}

/** "A friend invited you", shown when someone arrives through a friend's link. */
export function InvitedBy({ className }: { className?: string }) {
  const { inviter } = useWaitlist();
  return (
    <AnimatePresence>
      {inviter && (
        <motion.div
          initial={{ opacity: 0, y: 6 }}
          animate={{ opacity: 1, y: 0 }}
          className={`inline-flex items-center gap-2 rounded-full border border-line-2 bg-surface/80 px-3 py-1 text-[12.5px] text-ink-2 ${className ?? ""}`}
        >
          <span className="size-1.5 rounded-full bg-leaf" />
          {inviter} invited you
        </motion.div>
      )}
    </AnimatePresence>
  );
}

/** Smoothly animates the dialog's height as steps change size. */
function AutoHeight({ children }: { children: ReactNode }) {
  const inner = useRef<HTMLDivElement>(null);
  const [h, setH] = useState<number | "auto">("auto");
  useLayoutEffect(() => {
    const el = inner.current;
    if (!el) return;
    const ro = new ResizeObserver(([e]) => setH(e.contentRect.height));
    ro.observe(el);
    return () => ro.disconnect();
  }, []);
  return (
    <motion.div animate={{ height: h }} transition={{ type: "spring", stiffness: 380, damping: 36 }} className="overflow-hidden">
      <div ref={inner}>{children}</div>
    </motion.div>
  );
}

function Pebbles({ size = 64 }: { size?: number }) {
  return (
    <Image
      src="/pebbles.png"
      alt=""
      width={size}
      height={size}
      priority
      className="rounded-[22%] shadow-[0_0_0_1px_rgb(29_37_32/.08)]"
    />
  );
}

function Header({ title, sub }: { title: ReactNode; sub: ReactNode }) {
  return (
    <div className="flex flex-col items-center text-center">
      <Pebbles />
      <DialogTitle className="mt-5">{title}</DialogTitle>
      <DialogDescription className="mt-1.5 max-w-[19rem]">{sub}</DialogDescription>
    </div>
  );
}

function StepView({
  step,
  providers,
  authFailed,
  inviter,
  onRefresh,
}: {
  step: Step;
  providers: Array<"apple" | "google">;
  authFailed: boolean;
  inviter: string | null;
  onRefresh: () => Promise<void>;
}) {
  switch (step.kind) {
    case "loading":
      return (
        <div className="flex h-[300px] flex-col items-center pt-2" aria-busy>
          <div className="size-16 animate-pulse rounded-[22%] bg-paper-2" />
          <div className="mt-6 h-6 w-48 animate-pulse rounded-lg bg-paper-2" />
          <div className="mt-3 h-4 w-60 animate-pulse rounded bg-paper-2/70" />
          <div className="mt-8 h-12 w-full animate-pulse rounded-full bg-paper-2/70" />
        </div>
      );

    case "error":
      return (
        <div className="text-center">
          <Header title="Something went wrong" sub="We couldn’t reach the waitlist. Try again in a moment." />
          <Button size="lg" className="mt-7 w-full" onClick={() => void onRefresh()}>
            Try again
          </Button>
        </div>
      );

    case "signed-out":
      return (
        <>
          <Header
            title={inviter ? `${inviter} saved you a spot` : "Join the waitlist"}
            sub="Early access to Otoni for iPhone and Mac. Sign in to save your spot."
          />
          {authFailed && (
            <p role="alert" className="mt-4 text-center text-[13px] text-destructive">
              Sign‑in didn’t finish. Please try again.
            </p>
          )}
          <div className="mt-7">
            <SignInButtons providers={providers} />
          </div>
          <p className="mt-5 text-center text-[12.5px] text-ink-3">We’ll only email you about your invite.</p>
        </>
      );

    case "questions":
      return (
        <>
          <div className="pr-8">
            <DialogTitle>One last step</DialogTitle>
            <DialogDescription className="mt-1.5">A few quick details so we can send the right invites first.</DialogDescription>
          </div>
          <div className="mt-6">
            <Questionnaire email={step.email} defaults={step.defaults} onSaved={onRefresh} />
          </div>
        </>
      );

    case "joined":
      return <Joined view={step} />;
  }
}

function Joined({ view }: { view: Extract<WaitlistView, { kind: "joined" }> }) {
  const [copied, setCopied] = useState(false);
  // Only rendered after a client fetch, so reading navigator here can't cause a hydration mismatch.
  const [canShare] = useState(() => typeof navigator !== "undefined" && "share" in navigator);

  const shareText = "I’m on the list for Otoni: talk to your Mac from your iPhone and it does the rest. Join me:";
  const xIntent = `https://x.com/intent/post?text=${encodeURIComponent(shareText)}&url=${encodeURIComponent(view.referralUrl)}`;
  const mailto = `mailto:?subject=${encodeURIComponent("Join me on Otoni")}&body=${encodeURIComponent(
    `I just joined the waitlist for Otoni: you talk to your Mac from your iPhone and it does the rest.\n\nJoin with my link and we’ll both get in sooner:\n${view.referralUrl}`,
  )}`;

  async function copy() {
    try {
      await navigator.clipboard.writeText(view.referralUrl);
      setCopied(true);
      setTimeout(() => setCopied(false), 1600);
    } catch {
      /* clipboard blocked; the link stays visible */
    }
  }

  async function share() {
    await navigator.share({ title: "Otoni", text: shareText, url: view.referralUrl }).catch(() => {});
  }

  const invited = view.status !== "waiting";

  return (
    <>
      <Header
        title={invited ? "You’re in." : "You’re on the list."}
        sub={
          invited
            ? `Check ${view.email} for your TestFlight invite.`
            : `${view.firstName ? `Thanks, ${view.firstName}. ` : ""}We’ll email ${view.email} when your invite is ready.`
        }
      />

      <div className="mt-7 rounded-xl border border-line bg-paper/60 p-4">
        <div className="text-[14px] font-medium">Invite friends</div>
        <p className="mt-0.5 text-[13px] leading-relaxed text-ink-2">Friends who join with your link get in sooner, and so do you.</p>
        <div className="mt-3 flex gap-2">
          <div className="flex h-10 min-w-0 flex-1 items-center truncate rounded-lg bg-surface px-3 text-[13px] text-ink-2 shadow-[inset_0_0_0_1px_var(--line)]">
            {view.referralUrl.replace(/^https?:\/\//, "")}
          </div>
          <Button onClick={copy} className="w-[76px] rounded-lg">
            {copied ? "Copied" : "Copy"}
          </Button>
        </div>
        <div className={`mt-2 grid gap-2 ${canShare ? "grid-cols-3" : "grid-cols-2"}`}>
          <Button asChild variant="outline" className="rounded-lg">
            <a href={xIntent} target="_blank" rel="noopener noreferrer">
              Post on X
            </a>
          </Button>
          <Button asChild variant="outline" className="rounded-lg">
            <a href={mailto}>Email</a>
          </Button>
          {canShare && (
            <Button variant="outline" className="rounded-lg" onClick={share}>
              More…
            </Button>
          )}
        </div>
        {view.friendJoined && (
          <p className="mt-3 flex items-center gap-1.5 text-[12.5px] text-leaf">
            <svg viewBox="0 0 16 16" className="size-3.5" fill="none" aria-hidden>
              <path d="m3.5 8.5 3 3 6-6.5" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
            </svg>
            A friend joined with your link
          </p>
        )}
      </div>
    </>
  );
}
