import type { Metadata, Viewport } from "next";
import { Geist } from "next/font/google";
import { WaitlistProvider } from "@/components/waitlist-dialog";
import { enabledProviders } from "@/lib/auth";
import { siteMetadata, structuredData } from "@/lib/seo";
import "./globals.css";

const geistSans = Geist({ variable: "--font-geist-sans", subsets: ["latin"] });

export const metadata: Metadata = siteMetadata;

export const viewport: Viewport = {
  themeColor: "#f3eee6",
  colorScheme: "light",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className={`${geistSans.variable} antialiased`}>
      <body className="min-h-dvh overflow-x-clip">
        <script
          type="application/ld+json"
          dangerouslySetInnerHTML={{ __html: JSON.stringify(structuredData).replace(/</g, "\\u003c") }}
        />
        <WaitlistProvider providers={enabledProviders}>{children}</WaitlistProvider>
        {process.env.VERCEL_ENV === "production" && process.env.NEXT_PUBLIC_SITE_URL === "https://otoni.app" && (
          <script
            type="module"
            defer
            src="https://static.cloudflareinsights.com/beacon.min.js"
            data-cf-beacon={JSON.stringify({ token: process.env.NEXT_PUBLIC_CF_ANALYTICS_TOKEN })}
          />
        )}
      </body>
    </html>
  );
}
