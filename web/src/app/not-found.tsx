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
        <h1 className="text-[clamp(1.75rem,1rem+2.5vw,2.5rem)] font-semibold tracking-[-0.045em]">
          This page doesn’t exist.
        </h1>
        <Button asChild size="lg" className="mt-8">
          <Link href="/">Go to the homepage</Link>
        </Button>
      </main>
      <SiteFooter />
    </div>
  );
}
