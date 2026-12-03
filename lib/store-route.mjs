// Decision 52a, with the Decision 127 note of 3 Dec 2026: the two public
// store-verification files on a member host, as one pure handler so a node test
// can prove the exact response. No Next imports.
//
//   storeFileResponse(kind, req, lookup, log)
//     kind    "aasa" | "assetlinks"
//     req     a Request (only its headers are read)
//     lookup  async (slug) => { row, error }: the studio_by_slug row for slug
//     log     (line) => void: one line, only when the answer is 404
//
// The host is resolved the way the middleware resolves it (Host header, then
// x-forwarded-host). A 404 logs why, with the host and slug and never a key, so
// the Vercel log says which of the four it was.

import { requestHost, resolveHost } from "./host.mjs";
import { aasaFor, assetlinksFor, parseFingerprints } from "./well-known.mjs";

const NAME = { aasa: "apple-app-site-association", assetlinks: "assetlinks.json" };

// Never cached anywhere: a studio's Store apps save must show on the next request.
const NO_STORE = "no-store";

function notFound(kind, reason, host, slug, log) {
  log(`${NAME[kind]} 404: ${reason} (host=${host || "-"} slug=${slug || "-"})`);
  return new Response("Not found", { status: 404, headers: { "Cache-Control": NO_STORE } });
}

export async function storeFileResponse(kind, req, lookup, log) {
  const host = requestHost(req.headers);
  const { app, slug } = resolveHost(host);
  if (app !== "member" || !slug) return notFound(kind, "not a member host", host, slug, log);

  let res;
  try {
    res = await lookup(slug);
  } catch (e) {
    return notFound(kind, `lookup error ${e && e.name ? e.name : "exception"}`, host, slug, log);
  }
  if (res && res.error) {
    return notFound(kind, `lookup error ${res.error.code || "unknown"}`, host, slug, log);
  }
  const row = res && res.row;
  if (!row) return notFound(kind, "unknown studio", host, slug, log);

  const body =
    kind === "aasa"
      ? aasaFor({ teamId: row.ios_team_id, bundleId: row.ios_bundle_id })
      : assetlinksFor({
          androidPackage: row.android_package,
          fingerprints: parseFingerprints(row.android_sha256_fingerprints ?? "").valid,
        });
  if (!body) return notFound(kind, "not configured in Settings, Store apps", host, slug, log);

  return new Response(JSON.stringify(body), {
    status: 200,
    headers: { "Content-Type": "application/json", "Cache-Control": NO_STORE },
  });
}
