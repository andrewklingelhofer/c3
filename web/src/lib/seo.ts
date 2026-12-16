import type { Metadata } from "next";
import { FAQ } from "@/lib/content";

// Keep preview and campaign URLs out of the search index.
export const publicOrigin = new URL(process.env.NEXT_PUBLIC_SITE_URL || process.env.BETTER_AUTH_URL || "http://localhost:3000").origin;
const home = `${publicOrigin}/`;
export const title = "C3 · Control your Mac from your iPhone";
export const description =
  "Control your Mac with a trackpad, keyboard and voice from your iPhone or iPad. Build C3 from source and pair by QR code.";

export const siteMetadata: Metadata = {
  metadataBase: new URL(home),
  applicationName: "C3",
  title: { default: title, template: "%s · C3" },
  description,
  alternates: { canonical: home, types: { "text/markdown": "/llms.txt" } },
  robots: process.env.VERCEL_ENV === "preview" ? { index: false, follow: false } : undefined,
  openGraph: { type: "website", url: home, siteName: "C3", title, description },
  twitter: { card: "summary_large_image", title, description },
};

export const structuredData = {
  "@context": "https://schema.org",
  "@graph": [
    {
      "@type": "WebSite",
      name: "C3",
      url: home,
      inLanguage: "en",
      about: { "@id": `${home}#app` },
    },
    {
      "@type": "SoftwareApplication",
      "@id": `${home}#app`,
      name: "C3",
      url: home,
      description,
      applicationCategory: "UtilitiesApplication",
      operatingSystem: ["iOS 26 or later", "macOS 26 or later"],
      author: { "@type": "Person", name: "Marcus Gibson" },
    },
    {
      "@type": "FAQPage",
      "@id": `${home}#faq`,
      mainEntity: FAQ.map(({ q, a }) => ({
        "@type": "Question",
        name: q,
        acceptedAnswer: { "@type": "Answer", text: a },
      })),
    },
  ],
};
