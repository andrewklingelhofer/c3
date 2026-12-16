"use client";

import Link from "next/link";
import { SiteFooter } from "@/components/site-footer";
import { SiteHeader } from "@/components/site-header";
import { Button } from "@/components/ui/button";

// Never show or log the error itself: server messages can carry account details.
export default function ErrorPage({ retry }: { error: unknown; retry: () => void }) {
  return (
    <div className="flex min-h-dvh flex-col">
      <title>Something went wrong · C3</title>
      <SiteHeader />
      <main className="dot-grid flex flex-1 flex-col items-center justify-center px-6 py-24 text-center">
        <h1 className="text-[clamp(1.75rem,1rem+2.5vw,2.5rem)] font-semibold tracking-[-0.045em]">
          Something went wrong.
        </h1>
        <p className="mt-3 max-w-sm text-[15px] leading-relaxed text-ink-2">
          Try again in a moment. If it keeps happening, visit{" "}
          <a href="https://github.com/creedants/c3" className="text-ink underline underline-offset-4">
            the C3 repository
          </a>
          .
        </p>
        <div className="mt-8 flex gap-3">
          <Button size="lg" onClick={() => retry()}>
            Try again
          </Button>
          <Button asChild size="lg" variant="outline">
            <Link href="/">Homepage</Link>
          </Button>
        </div>
      </main>
      <SiteFooter />
    </div>
  );
}
