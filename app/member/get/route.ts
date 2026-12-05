import { NextResponse, type NextRequest } from "next/server";
import { anonStudio } from "@/lib/anon-studio";
import { getTarget } from "@/lib/app-banner";

// Decision 126 (a): never Next's Data Cache, and never a cached response.
export const dynamic = "force-dynamic";
export const fetchCache = "force-no-store";
export const revalidate = 0;

/**
 * Decision 130 (a): {member host}/get, the one app link for an Instagram bio
 * and the website's buttons. iPhone or iPad to the App Store, Android to
 * Google Play, anything else (or a phone whose store link is empty) to
 * /install, neither link set or inside the native app to the member home.
 * Public, no cookie, nothing added to the store URL, no query string passed on.
 */
export async function GET(request: NextRequest) {
  const studio = await anonStudio();
  if (!studio) return new NextResponse("Not found", { status: 404, headers: { "Cache-Control": "private, no-store" } });
  const target = getTarget({
    userAgent: request.headers.get("user-agent"),
    appStoreUrl: studio.app_store_url ?? null,
    googlePlayUrl: studio.google_play_url ?? null,
  });
  // Internal targets go to the member host the visitor came in on (the
  // rewritten /member path is never exposed); store targets are absolute.
  const location = target.startsWith("/") ? new URL(target, memberOrigin(request)).toString() : target;
  return new NextResponse(null, {
    status: 302,
    headers: { Location: location, "Cache-Control": "private, no-store" },
  });
}

function memberOrigin(request: NextRequest): string {
  const host = request.headers.get("x-forwarded-host") ?? request.headers.get("host") ?? request.nextUrl.host;
  const proto = request.headers.get("x-forwarded-proto") ?? request.nextUrl.protocol.replace(":", "");
  return `${proto}://${host}`;
}
