import type { Metadata, Viewport } from "next";
import "@fontsource/geist/latin-400.css";
import "@fontsource/geist/latin-500.css";
import "@fontsource/geist/latin-600.css";
import "@fontsource/geist/latin-700.css";
import { WaitlistProvider } from "@/components/waitlist-dialog";
import { enabledProviders } from "@/lib/auth";
import { siteMetadata, structuredData } from "@/lib/seo";
import "./globals.css";

export const metadata: Metadata = siteMetadata;

export const viewport: Viewport = {
  themeColor: "#f5f9fa",
  colorScheme: "light",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className="antialiased">
      <body className="min-h-dvh overflow-x-clip">
        <script
          type="application/ld+json"
          dangerouslySetInnerHTML={{ __html: JSON.stringify(structuredData).replace(/</g, "\\u003c") }}
        />
        <WaitlistProvider providers={enabledProviders}>{children}</WaitlistProvider>
        {process.env.VERCEL_ENV === "production" && process.env.CF_ANALYTICS_TOKEN && (
          <script
            type="module"
            defer
            src="https://static.cloudflareinsights.com/beacon.min.js"
            data-cf-beacon={JSON.stringify({ token: process.env.CF_ANALYTICS_TOKEN })}
          />
        )}
      </body>
    </html>
  );
}
