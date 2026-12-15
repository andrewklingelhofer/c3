"use client";

import { AnimatePresence, motion } from "motion/react";
import Image from "next/image";
import { createContext, useCallback, useContext, useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "@/components/ui/dialog";
import { authClient } from "@/lib/auth-client";
import type { WaitlistView } from "@/lib/waitlist-view";
import { Questionnaire } from "./questionnaire";
import { SignInButtons } from "./sign-in-buttons";

type Ctx = { open: () => void };
const WaitlistCtx = createContext<Ctx>({ open: () => {} });

type Step = WaitlistView | { kind: "loading" } | { kind: "error" } | { kind: "edit"; from: Extract<WaitlistView, { kind: "joined" }> };

export function WaitlistProvider({ providers, children }: { providers: Array<"apple" | "google">; children: ReactNode }) {
  const [isOpen, setOpen] = useState(false);
  const [step, setStep] = useState<Step>({ kind: "loading" });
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

  return (
    <WaitlistCtx.Provider value={{ open }}>
      {children}
      <Dialog open={isOpen} onOpenChange={(next) => {
        setOpen(next);
        if (!next && window.location.hash === "#waitlist") {
          window.history.replaceState(null, "", window.location.pathname + window.location.search);
        }
      }}>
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
                <StepView
                  step={step}
                  providers={providers}
                  authFailed={authFailed}
                  onRefresh={refresh}
                  onEdit={(from) => setStep({ kind: "edit", from })}
                />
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
  onRefresh,
  onEdit,
}: {
  step: Step;
  providers: Array<"apple" | "google">;
  authFailed: boolean;
  onRefresh: () => Promise<void>;
  onEdit: (from: Extract<WaitlistView, { kind: "joined" }>) => void;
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
          <Header title="Join the waitlist" sub="Early access to Otoni for iPhone and Mac. Sign in to save your spot." />
          {authFailed && (
            <p role="alert" className="mt-4 text-center text-[13px] text-destructive">
              Sign‑in didn’t finish. Please try again.
            </p>
          )}
          <div className="mt-7">
            <SignInButtons providers={providers} />
          </div>
          <p className="mt-5 text-center text-[12.5px] text-ink-3">Free during the beta. No spam, ever.</p>
        </>
      );

    case "questions":
    case "edit": {
      const data = step.kind === "edit" ? { email: step.from.email, defaults: step.from.defaults } : step;
      return (
        <>
          <div className="pr-8">
            <DialogTitle>{step.kind === "edit" ? "Edit your answers" : `You’re #${step.position.toLocaleString()} on the waitlist`}</DialogTitle>
            <DialogDescription className="mt-1.5">Tell us how you plan to use Otoni so we can tailor beta invitations.</DialogDescription>
          </div>
          <div className="mt-6">
            <Questionnaire
              email={data.email}
              defaults={data.defaults}
              submitLabel={step.kind === "edit" ? "Save" : "Complete profile"}
              onSaved={onRefresh}
            />
            {step.kind === "questions" && (
              <div className="mt-2 text-center">
                <Button variant="ghost" size="sm" onClick={async () => {
                  await authClient.signOut();
                  await onRefresh();
                }}>Sign out</Button>
              </div>
            )}
          </div>
        </>
      );
    }

    case "joined":
      return <Joined view={step} onRefresh={onRefresh} onEdit={() => onEdit(step)} />;
  }
}

function Joined({
  view,
  onRefresh,
  onEdit,
}: {
  view: Extract<WaitlistView, { kind: "joined" }>;
  onRefresh: () => Promise<void>;
  onEdit: () => void;
}) {
  const [copied, setCopied] = useState(false);
  const shareText = "I’m on the Otoni waitlist. Talk to your Mac from your iPhone and it does the rest.";
  const xIntent = `https://x.com/intent/post?text=${encodeURIComponent(shareText)}&url=${encodeURIComponent(view.referralUrl)}`;

  async function copy() {
    try {
      await navigator.clipboard.writeText(view.referralUrl);
      setCopied(true);
      setTimeout(() => setCopied(false), 1600);
    } catch {
      /* clipboard blocked; the link stays visible */
    }
  }

  return (
    <>
      <div className="flex flex-col items-center text-center">
        <Pebbles size={56} />
        <span className="mt-5 inline-flex items-center gap-1.5 text-[13px] text-ink-2">
          <span className="size-1.5 rounded-full bg-leaf" />
          {view.status === "waiting" ? "You’re on the list" : "You’re invited"}
        </span>
        <DialogTitle className="mt-1 text-[56px] leading-none tracking-[-0.06em] tabular-nums">
          {view.status === "waiting" ? `#${view.position.toLocaleString()}` : "Welcome"}
        </DialogTitle>
        <DialogDescription className="mt-3 max-w-[19rem]">
          {view.status === "waiting"
            ? `${view.firstName ? `Thanks, ${view.firstName}. ` : ""}We’ll email ${view.email} when it’s your turn.`
            : `Check ${view.email} for your TestFlight invite.`}
        </DialogDescription>
      </div>

      <div className="mt-6 rounded-xl border border-line bg-paper/60 p-4">
        <div className="flex items-baseline justify-between gap-3">
          <span className="text-[14px] font-medium">Skip the line</span>
          <span className="text-[12px] text-ink-3">
            {view.referralCount > 0
              ? `${view.referralCount} joined · ${view.referralCount * view.boostDays} days`
              : `+${view.boostDays} days per friend`}
          </span>
        </div>
        <div className="mt-3 flex gap-2">
          <code className="flex h-10 min-w-0 flex-1 items-center truncate rounded-lg bg-surface px-3 font-mono text-[12.5px] text-ink-2 shadow-[inset_0_0_0_1px_var(--line)]">
            {view.referralUrl.replace(/^https?:\/\//, "")}
          </code>
          <Button onClick={copy} className="w-[76px] rounded-lg">
            {copied ? "Copied" : "Copy"}
          </Button>
        </div>
        <Button asChild variant="outline" className="mt-2 w-full rounded-lg">
          <a href={xIntent} target="_blank" rel="noopener noreferrer">
            Share on X
          </a>
        </Button>
      </div>

      <div className="mt-5 flex justify-center gap-1 text-[13px]">
        <Button variant="ghost" size="sm" onClick={onEdit}>
          Edit answers
        </Button>
        <Button
          variant="ghost"
          size="sm"
          onClick={async () => {
            await authClient.signOut();
            await onRefresh();
          }}
        >
          Sign out
        </Button>
      </div>
    </>
  );
}
