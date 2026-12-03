import { createServerClient } from "@supabase/ssr";
import type { Database } from "@/lib/database.types";
import type { StoreRow } from "@/lib/store-route";

/**
 * Decision 52a — read a member host's store identifiers for the public
 * /.well-known route handlers (lib/store-route.mjs resolves the host and builds
 * the response). Reads through the anon studio_by_slug — no session, no
 * cookies, no new anon surface. Returns the row (null for an unknown or
 * inactive slug) and the PostgREST error, if any, so a 404 can say why.
 */
export async function lookupStore(
  slug: string,
): Promise<{ row: StoreRow | null; error: { code?: string } | null }> {
  const anon = createServerClient<Database>(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      cookies: { getAll: () => [], setAll: () => {} },
      // Never Next's Data Cache. In Next 14.2 a route handler's force-dynamic
      // does not stop a fetch from being cached, and this POST was cached for a
      // year: the live AASA kept a row from before the Store apps save
      // (Decision 127 note, 3 Dec 2026).
      global: { fetch: (input, init) => fetch(input, { ...init, cache: "no-store" }) },
    },
  );
  const { data, error } = await anon.rpc("studio_by_slug", { p_slug: slug });
  const s = (Array.isArray(data) ? data[0] : data) as StoreRow | null | undefined;
  return {
    row: s
      ? {
          android_package: s.android_package ?? null,
          android_sha256_fingerprints: s.android_sha256_fingerprints ?? null,
          ios_team_id: s.ios_team_id ?? null,
          ios_bundle_id: s.ios_bundle_id ?? null,
        }
      : null,
    error: error ? { code: error.code } : null,
  };
}
