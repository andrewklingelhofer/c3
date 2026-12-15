import type { Metadata } from "next";
import Link from "next/link";
import { SiteFooter } from "@/components/site-footer";
import { SiteHeader } from "@/components/site-header";
import { Button } from "@/components/ui/button";

// Next adds noindex to 404 responses on its own.
export const metadata: Metadata = { title: "Page not found" };

export default function NotFound() {
  return (
    <div className="flex min-h-dvh flex-col">
      <SiteHeader />
      <main className="dot-grid flex flex-1 flex-col items-center justify-center px-6 py-24 text-center">
        <p className="text-[13px] font-medium tracking-wide text-ink-3">404</p>
        <h1 className="mt-3 text-[clamp(1.75rem,1rem+2.5vw,2.5rem)] font-semibold tracking-[-0.045em]">
          This page doesn’t exist.
        </h1>
        <p className="mt-3 max-w-sm text-[15px] leading-relaxed text-ink-2">
          The link may be old or mistyped. Everything about Otoni is on the homepage.
        </p>
        <Button asChild size="lg" className="mt-8">
          <Link href="/">Go to the homepage</Link>
        </Button>
      </main>
      <SiteFooter />
    </div>
  );
}
