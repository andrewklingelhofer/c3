import type { Metadata } from "next";
import Markdown from "react-markdown";
import { SiteFooter } from "./site-footer";
import { SiteHeader } from "./site-header";
import { publicOrigin } from "@/lib/seo";

export function legalMetadata(title: string, path: string, description: string): Metadata {
  const url = publicOrigin + path;
  const images = [{ url: publicOrigin + "/opengraph-image.png", width: 1200, height: 630, alt: "Otoni · Run your Mac from your pocket." }];
  return {
    title, description,
    alternates: { canonical: url },
    openGraph: { type: "website", title: `${title} · Otoni`, siteName: "Otoni", url, description, images },
    twitter: { title: `${title} · Otoni`, description, card: "summary_large_image", images },
  };
}

export function LegalPage({ title, children }: { title: string; children: string }) {
  return (
    <>
      <SiteHeader />
      <main className="mx-auto max-w-2xl px-5 py-14 sm:py-20">
        <h1 className="text-4xl font-semibold tracking-tight sm:text-5xl">{title}</h1>
        <p className="mb-8 mt-4 text-sm text-ink-2">Updated December 15, 2026</p>
        <article className="text-pretty leading-7 text-ink-2 [overflow-wrap:anywhere] [&_a]:text-ink [&_a]:underline [&_a]:underline-offset-4 [&_h2]:mt-9 [&_h2]:text-xl [&_h2]:font-semibold [&_h2]:tracking-tight [&_h2]:text-ink [&_p]:mt-4">
          <Markdown>{children}</Markdown>
        </article>
      </main>
      <SiteFooter />
    </>
  );
}
