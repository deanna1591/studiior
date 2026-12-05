import { NextResponse, type NextRequest } from "next/server";
import { createMiddlewareClient } from "@/lib/supabase/middleware";
import { APP_HEADER, SLUG_HEADER, PATH_HEADER, resolveHost } from "@/lib/tenant";
import {
  AREA_COOKIE, AREA_MAX_AGE, areaForPath, areaFromQuery, coldStartTarget, isShellUserAgent,
} from "@/lib/app-area";

/** Anon client with no cookie access at all — it cannot touch the session. */

export async function middleware(request: NextRequest) {
  const { app, slug } = resolveHost(request.headers.get("host") ?? "");

  // The slug is NOT resolved here any more. It was a Supabase round trip on
  // every single request — including ones that then made the same call again —
  // and the only thing it decided was whether to 404. app/member/layout.tsx
  // already calls studio_by_slug() for the browser-tab title, and the login
  // screen calls it for the studio's branding, so the 404 is raised there on a
  // request that was going to make the call regardless.

  // Pass the resolved tenant to the pages on the REQUEST headers. headers() in
  // a Server Component reads the request, so setting these on the response
  // would never reach a page.
  const forwarded = new Headers(request.headers);
  forwarded.set(APP_HEADER, app);
  if (slug) forwarded.set(SLUG_HEADER, slug);
  // Decision 134 (f): the path as the member sees it, so memberScreen can keep a
  // creator-only account inside its creator shell.
  forwarded.set(PATH_HEADER, request.nextUrl.pathname);

  // Each host gets its own route subtree without the URL showing it: staff at
  // app.studiior.com/ and a member at reform.studiior.app/ both just see "/".
  const url = request.nextUrl.clone();
  url.pathname = `/${app}${url.pathname === "/" ? "" : url.pathname}`;

  // Decision 41 / 84: the auth callback establishes the session itself (it sets
  // the cookies from the code/OTP exchange), and there is NO session yet when a
  // member arrives on a confirmation link OR anyone (member, instructor, staff)
  // arrives on a password-reset link. Rewrite it into the host's own subtree
  // (url.pathname already carries /${app}) so the route is reached, but do not
  // run the session refresh below — let the route handler own the cookie write.
  if (request.nextUrl.pathname === "/auth/callback") {
    return NextResponse.rewrite(url, { request: { headers: forwarded } });
  }

  // Refresh the session. Server Components cannot write cookies, so this is
  // where an expiring token gets renewed; the refreshed cookies are copied
  // onto the response actually returned.
  //
  // getClaims(), not getUser(). getUser() asks GoTrue over the network on every
  // request — 17-23 ms locally, a quarter of a second from Manila — and this
  // call never reads the answer: nothing here branches on who you are. What it
  // needs is the refresh, which getClaims() performs the same way.
  //
  // It is not getSession() either. getClaims() VERIFIES the signature, locally,
  // with WebCrypto against a cached JWKS. This project signs ES256 on local and
  // on hosted; see assertAsymmetricSigning() in lib/auth.ts for what happens if
  // that ever stops being true.
  const { supabase, response } = createMiddlewareClient(request);
  const { data: claimData } = await supabase.auth.getClaims();

  // Decision 127 (b): inside the native shell only, remember which side of the
  // app this device last used and open there on a cold start. A browser or the
  // PWA never matches the shell user agent, so nothing changes on the web.
  // Only real GET page loads count: not server actions, not link prefetches.
  const shell = app === "member" && isShellUserAgent(request.headers.get("user-agent"));
  const page = request.method === "GET" && request.headers.get("next-router-prefetch") == null
    && request.headers.get("purpose") !== "prefetch";
  let areaToSet: "coach" | "member" | null = null;
  if (shell && page) {
    const path = request.nextUrl.pathname;
    const asked = areaFromQuery(request.nextUrl.searchParams.get("area"));
    if (asked) {
      // The Member / Coach switch: remember it, then land on the clean URL.
      const clean = request.nextUrl.clone();
      clean.searchParams.delete("area");
      const r = NextResponse.redirect(clean);
      response.cookies.getAll().forEach((c) => r.cookies.set(c));
      r.cookies.set(AREA_COOKIE, asked, { path: "/", maxAge: AREA_MAX_AGE, sameSite: "lax", secure: true });
      return r;
    }
    const remembered = request.cookies.get(AREA_COOKIE)?.value ?? null;
    const target = coldStartTarget({ path, shell, area: remembered, signedIn: !!claimData?.claims });
    if (target) {
      const to = request.nextUrl.clone();
      to.pathname = target;
      to.search = "";
      const r = NextResponse.redirect(to);
      response.cookies.getAll().forEach((c) => r.cookies.set(c));
      return r;
    }
    const here = areaForPath(path);
    if (here && here !== remembered) areaToSet = here;
  }

  const rewritten = NextResponse.rewrite(url, { request: { headers: forwarded } });
  response.cookies.getAll().forEach((c) => rewritten.cookies.set(c));
  if (areaToSet) {
    rewritten.cookies.set(AREA_COOKIE, areaToSet, { path: "/", maxAge: AREA_MAX_AGE, sameSite: "lax", secure: true });
  }
  return rewritten;
}

export const config = {
  // `api` is excluded deliberately. Every other path is rewritten into the
  // host's own subtree, and a Stripe webhook has no tenant host to be rewritten
  // for — it arrives at one fixed URL and resolves its tenant from the signed
  // payload's account field instead.
  // Decision 52a: `.well-known` is excluded so the store-verification route
  // handlers (/.well-known/assetlinks.json and /apple-app-site-association) are
  // never rewritten into /member or session-refreshed — they must be served
  // directly, host-aware, with no redirect.
  // Decision 82: `sw.js` is excluded for the same reason — the service-worker
  // script (app/sw.js/route.ts) must be served at /sw.js with scope "/", not
  // rewritten into /member.
  matcher: ["/((?!api|\\.well-known|sw\\.js|_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|webp|ttf|otf|woff|woff2)$).*)"],
};
