import type { Metadata } from "next";

// Keep preview, referral and campaign URLs out of the search index.
export const publicOrigin = "https://otoni.app";
const home = `${publicOrigin}/`;
const title = "Otoni · Control your Mac by voice from your iPhone";
const description =
  "Speak into your iPhone to type on your Mac, direct AI agents and control your screen from anywhere. Join the Otoni private beta for iPhone and Mac.";

export const siteMetadata: Metadata = {
  metadataBase: new URL(home),
  applicationName: "Otoni",
  title: { default: title, template: "%s · Otoni" },
  description,
  alternates: { canonical: home },
  robots: process.env.VERCEL_ENV === "preview" ? { index: false, follow: false } : undefined,
  openGraph: { type: "website", url: home, siteName: "Otoni", title, description },
  twitter: { card: "summary_large_image", title, description },
};

export const structuredData = {
  "@context": "https://schema.org",
  "@graph": [
    {
      "@type": "WebSite",
      name: "Otoni",
      url: home,
      inLanguage: "en",
      about: { "@id": `${home}#app` },
    },
    {
      "@type": "SoftwareApplication",
      "@id": `${home}#app`,
      name: "Otoni",
      url: home,
      description,
      applicationCategory: "UtilitiesApplication",
      operatingSystem: ["iOS 26 or later", "macOS 26 or later"],
      publisher: {
        "@type": "Organization",
        name: "Glacier Labs, LLC",
        contactPoint: {
          "@type": "ContactPoint",
          contactType: "customer support",
          email: "help@glacierlabs.xyz",
          url: `${home}#faq`,
        },
      },
    },
  ],
};
