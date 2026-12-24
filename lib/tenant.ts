import { headers } from "next/headers";

/**
 * Which app is being served, decided by hostname in middleware.
 *
 *   app.studiior.com    / localhost:3000        -> staff
 *   {slug}.studiior.app / {slug}.lvh.me:3000    -> member PWA
 *
 * lvh.me resolves to 127.0.0.1 with wildcard subdomains, which is what makes
 * subdomain routing testable locally without editing /etc/hosts.
 */
export const APP_HEADER = "x-studiior-app";
export const SLUG_HEADER = "x-studiior-slug";
/** Decision 134 (f): the path as the visitor sees it (before the host rewrite). */
export const PATH_HEADER = "x-studiior-path";
/** Decision 152, build 6d: the query of that request ("" or "?a=b"), set by middleware only. */
export const SEARCH_HEADER = "x-studiior-search";

export type AppKind = "staff" | "member";

// The one implementation lives in lib/host.mjs (pure, shared with the
// /.well-known routes and node tests); re-exported here for existing callers.
import { resolveHost } from "@/lib/host";
export { resolveHost };

/** Slug for the current member request, set by middleware. */
export function currentSlug(): string | null {
  return headers().get(SLUG_HEADER);
}

/**
 * Where a member's app lives, for building links from the staff side.
 *
 * Not "the staff host with app. stripped": the two apps are on different
 * domains in production — app.studiior.com and {slug}.studiior.app — so
 * deriving one from the other is only ever right by accident.
 */
export function memberOrigin(slug: string): string {
  const base = process.env.NEXT_PUBLIC_MEMBER_DOMAIN ?? "localhost:3000";
  const scheme = base.includes("localhost") || base.includes("lvh.me") ? "http" : "https";
  return `${scheme}://${slug}.${base}`;
}

/**
 * The member origin for the CURRENT request, from the ACTUAL request host —
 * `https://{slug}.studiior.app` on hosted, `http://{slug}.lvh.me:3000` (or
 * `.localhost`) locally. Decision 41: the sign-up confirmation / password-reset
 * redirect is chosen per request from the member host, never from the
 * project-wide Site URL and never from a hardcoded slug. Returns null when the
 * request is not on a member host (nothing to confirm to).
 */
export function currentMemberOrigin(): string | null {
  const host = headers().get("host");
  if (!host) return null;
  if (resolveHost(host).app !== "member") return null;
  const hostname = host.split(":")[0].toLowerCase();
  const local =
    hostname === "localhost" ||
    hostname === "127.0.0.1" ||
    hostname === "lvh.me" ||
    hostname.endsWith(".localhost") ||
    hostname.endsWith(".lvh.me");
  return `${local ? "http" : "https"}://${host}`;
}

