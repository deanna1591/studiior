import { lookupStore } from "@/lib/store-verify";
import { storeFileResponse } from "@/lib/store-route";

export const dynamic = "force-dynamic";
export const fetchCache = "force-no-store";
export const revalidate = 0;
export const runtime = "nodejs";

/**
 * Decision 52a — Apple App Site Association, per tenant, on the member host.
 * Served at /.well-known/apple-app-site-association (NO extension),
 * application/json, no redirect. 404 until the studio has a Team ID + bundle id;
 * every 404 logs one line saying why (Decision 127 note, 3 Dec 2026).
 */
export async function GET(req: Request) {
  return storeFileResponse("aasa", req, lookupStore, (line) => console.warn(line));
}
