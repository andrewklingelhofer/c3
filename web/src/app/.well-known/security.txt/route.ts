import { publicOrigin } from "@/lib/seo";

// RFC 9116: where to report a vulnerability. Renew Expires before it lapses.
export function GET() {
  const body = `Contact: mailto:help@otoni.app
Expires: 2027-12-01T00:00:00.000Z
Preferred-Languages: en
Canonical: ${publicOrigin}/.well-known/security.txt
`;
  return new Response(body, {
    headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "public, max-age=0, s-maxage=86400" },
  });
}
