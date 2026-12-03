import { lookupStore } from "@/lib/store-verify";
import { storeFileResponse } from "@/lib/store-route";

export const dynamic = "force-dynamic";
export const fetchCache = "force-no-store";
export const revalidate = 0;
export const runtime = "nodejs";

/**
 * Decision 52a — Android Digital Asset Links, per tenant, on the member host.
 * 404 until the studio has an android_package + at least one SHA-256. Public:
 * no session, no cookies, no redirect; application/json, never cached.
 * Every 404 logs one line saying why (Decision 127 note, 3 Dec 2026).
 */
export async function GET(req: Request) {
  return storeFileResponse("assetlinks", req, lookupStore, (line) => console.warn(line));
}
