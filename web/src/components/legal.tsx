import type { Metadata } from "next";
import Link from "next/link";
import Markdown from "react-markdown";
import { Logo } from "./brand-icons";
import { publicOrigin } from "@/lib/seo";

export function legalMetadata(title: string, path: string, description: string): Metadata {
  const url = publicOrigin + path;
  return {
    title, description,
    alternates: { canonical: url },
    openGraph: { type: "website", title: `${title} · Otoni`, siteName: "Otoni", url, description },
    twitter: { title: `${title} · Otoni`, description, card: "summary_large_image" },
  };
}

export function SiteFooter() {
  const link = "flex min-h-11 items-center hover:text-ink";
  return (
    <footer className="border-t border-line">
      <nav aria-label="Footer" className="mx-auto flex max-w-5xl flex-wrap items-center gap-x-5 px-4 py-3 text-[13px] text-ink-2 sm:px-6">
        <span className="mr-auto flex min-h-11 items-center">© 2026 Otoni</span>
        <Link className={link} href="/#faq">FAQ</Link>
        <a className={link} href="mailto:help@glacierlabs.xyz">Contact</a>
        <Link className={link} href="/privacy-policy">Privacy</Link>
        <Link className={link} href="/terms-and-conditions">Terms</Link>
      </nav>
    </footer>
  );
}

export function LegalPage({ title, children }: { title: string; children: string }) {
  return (
    <>
      <header className="border-b border-line bg-paper/80 backdrop-blur-md">
        <nav className="mx-auto flex h-14 max-w-5xl items-center justify-between px-4 sm:px-6">
          <Link href="/" className="flex min-h-11 items-center gap-2 font-semibold"><Logo className="size-5" />Otoni</Link>
          <Link href="/?waitlist=1" className="btn btn-primary">Join waitlist</Link>
        </nav>
      </header>
      <main className="mx-auto max-w-2xl px-5 py-14 sm:py-20">
        <h1 className="text-4xl font-semibold tracking-tight sm:text-5xl">{title}</h1>
        <p className="mb-8 mt-4 text-sm text-fg-2">Updated December 15, 2026</p>
        <article className="text-pretty leading-7 text-ink-2 [overflow-wrap:anywhere] [&_a]:text-fg [&_a]:underline [&_a]:underline-offset-4 [&_h2]:mt-9 [&_h2]:text-xl [&_h2]:font-semibold [&_h2]:tracking-tight [&_h2]:text-fg [&_p]:mt-4">
          <Markdown>{children}</Markdown>
        </article>
      </main>
      <SiteFooter />
    </>
  );
}
