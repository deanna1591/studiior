// Which app a request is for, from its host. Pure ESM (no Next imports) so the
// middleware, lib/tenant.ts, the /.well-known route handlers and node tests all
// share ONE implementation (Decision 127 note, 3 Dec 2026).
//
//   app.studiior.com    / localhost:3000        -> staff
//   {slug}.studiior.app / {slug}.lvh.me:3000    -> member PWA
//
// lvh.me resolves to 127.0.0.1 with wildcard subdomains, which is what makes
// subdomain routing testable locally without editing /etc/hosts.

export function resolveHost(host) {
  const hostname = String(host ?? "").split(":")[0].toLowerCase();
  const memberBase = (process.env.NEXT_PUBLIC_MEMBER_DOMAIN ?? "lvh.me:3000")
    .split(":")[0]
    .toLowerCase();

  // Bare localhost / app.* is the staff app.
  if (hostname === "localhost" || hostname === "127.0.0.1") return { app: "staff" };
  if (hostname.startsWith("app.")) return { app: "staff" };

  // {slug}.studiior.app in production; locally {slug}.lvh.me or
  // {slug}.localhost — both resolve to 127.0.0.1 with no /etc/hosts edit, and
  // some browsers are happier with one than the other.
  const memberBases = [memberBase, "lvh.me", "localhost", "studiior.app"];
  if (memberBases.some((b) => hostname.endsWith(`.${b}`))) {
    const slug = hostname.split(".")[0];
    if (slug && slug !== "www" && slug !== "app") return { app: "member", slug };
  }

  return { app: "staff" };
}

// The host a request was made to, read the way the middleware reads it: the
// Host header, with x-forwarded-host only when there is no Host header. The
// /.well-known routes used to prefer x-forwarded-host and answered 404 on the
// live member host while the middleware, reading Host, resolved it fine.
export function requestHost(headers) {
  return headers.get("host") || headers.get("x-forwarded-host") || "";
}
