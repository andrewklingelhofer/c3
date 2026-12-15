import { auth } from "@/lib/auth";
import { nativeError, nativeHeaders } from "@/lib/native-auth";
import { getEntry } from "@/lib/waitlist";

// Never fall back to an unrelated web session.
function bearerHeaders(request: Request) {
  const authorization = request.headers.get("authorization");
  return authorization?.startsWith("Bearer ") ? new Headers({ authorization }) : null;
}

export async function GET(request: Request) {
  const headers = bearerHeaders(request);
  if (!headers) return nativeError(401);
  const current = await auth.api.getSession({ headers, query: { disableCookieCache: true } });
  if (!current) return nativeError(401);
  const entry = await getEntry(current.user.id);
  // No waitlist position or counts: nothing about the size of the list leaves the server.
  return Response.json({ email: current.user.email, status: entry?.status }, { headers: nativeHeaders });
}

export async function DELETE(request: Request) {
  const headers = bearerHeaders(request);
  if (!headers) return nativeError(401);
  await auth.api.signOut({ headers });
  return new Response(null, { status: 204, headers: nativeHeaders });
}
