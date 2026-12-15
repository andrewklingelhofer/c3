"use client";

import { AnimatePresence, motion } from "motion/react";
import Image from "next/image";
import { createContext, useCallback, useContext, useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogTitle } from "@/components/ui/dialog";
import type { WaitlistView } from "@/lib/waitlist-view";
import { RedeemCode } from "./redeem-code";
import { Questionnaire } from "./questionnaire";
import { SignInButtons } from "./sign-in-buttons";

type Ctx = { open: () => void };
const WaitlistCtx = createContext<Ctx>({ open: () => {} });

type Step = WaitlistView | { kind: "loading" } | { kind: "error" };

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
      <Dialog
        open={isOpen}
        onOpenChange={(next) => {
          setOpen(next);
          if (!next && window.location.hash === "#waitlist") {
            window.history.replaceState(null, "", window.location.pathname + window.location.search);
          }
        }}
      >
        <DialogContent className="max-h-[calc(100dvh-2rem)] overflow-y-auto" aria-describedby={undefined} onOpenAutoFocus={(e) => e.preventDefault()}>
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
                <StepView step={step} providers={providers} authFailed={authFailed} onRefresh={refresh} />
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
}: {
  step: Step;
  providers: Array<"apple" | "google">;
  authFailed: boolean;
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
            title="Join the Otoni waitlist"
            sub="Sign in with your provider, then return to Otoni for early access."
          />
          {authFailed && (
            <p role="alert" className="mt-4 text-center text-[13px] text-destructive">
              Sign‑in didn’t finish. Choose a provider below to start again.
            </p>
          )}
          <div className="mt-7">
            <SignInButtons providers={providers} />
          </div>
        </>
      );

    case "questions":
      return (
        <>
          <div className="pr-8">
            <DialogTitle>One last step</DialogTitle>
          </div>
          <RedeemCode onApproved={onRefresh} />
          <div className="mt-6">
            <Questionnaire email={step.email} defaults={step.defaults} onSaved={onRefresh} />
          </div>
        </>
      );

    case "joined":
      return <Joined view={step} onRefresh={onRefresh} />;
  }
}

function Joined({ view, onRefresh }: { onRefresh: () => void | Promise<void>; view: Extract<WaitlistView, { kind: "joined" }> }) {
  const [copied, setCopied] = useState(false);

  const shareText = "I’m on the list for Otoni: run your Mac from your iPhone, powered by Skydive by OpenAI. Join me:";
  const xIntent = `https://x.com/intent/post?text=${encodeURIComponent(shareText)}&url=${encodeURIComponent(view.shareUrl)}`;

  async function copy() {
    try {
      await navigator.clipboard.writeText(view.shareUrl);
      setCopied(true);
      setTimeout(() => setCopied(false), 1600);
    } catch {
      /* clipboard blocked; the link stays visible */
    }
  }

  /** Native share sheet where available (phones, Safari); otherwise copy the link. */
  async function share() {
    if (typeof navigator.share === "function") {
      await navigator.share({ title: "Otoni", text: shareText, url: view.shareUrl }).catch(() => {});
    } else {
      await copy();
    }
  }

  const invited = view.status !== "waiting";

  return (
    <>
      <Header
        title={invited ? "You’re in." : "You’re on the list."}
        sub={
          invited
            ? `Access approved for ${view.email}. Sign in with the same account on your devices. TestFlight invitations are sent separately.`
            : "We’ll email you when your invite is ready."
        }
      />

      {!invited && <RedeemCode onApproved={onRefresh} />}

      <div className="mt-7 rounded-xl border border-line bg-paper/60 p-4">
        <div className="text-[14px] font-medium">Tell friends</div>
        <p className="mt-0.5 text-[13px] leading-relaxed text-ink-2">
          Know someone who’d use Otoni? Send them the link.
        </p>
        <div className="mt-3 flex gap-2">
          <div className="flex h-10 min-w-0 flex-1 items-center truncate rounded-lg bg-surface px-3 text-[13px] text-ink-2 shadow-[inset_0_0_0_1px_var(--line)]">
            {view.shareUrl.replace(/^https?:\/\//, "")}
          </div>
          <Button onClick={copy} className="w-[76px] rounded-lg">
            {copied ? "Copied" : "Copy"}
          </Button>
        </div>
        <div className="mt-2 grid grid-cols-2 gap-2">
          <Button asChild variant="outline" className="rounded-lg">
            <a href={xIntent} target="_blank" rel="noopener noreferrer">
              Share on X
            </a>
          </Button>
          <Button variant="outline" className="rounded-lg" onClick={share}>
            Share
          </Button>
        </div>
      </div>
    </>
  );
}
