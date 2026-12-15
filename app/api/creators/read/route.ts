import { creatorReadResponse } from "@/lib/creator-reader";

export const dynamic = "force-dynamic";
export const fetchCache = "force-no-store";
export const revalidate = 0;
export const runtime = "nodejs";
export const maxDuration = 60;

/**
 * Decision 134 (p): called by the database (creator_read_post_run, pg_net) with
 * a request signed by the studio's Decision 128 dispatch key and marked purpose
 * "creator_read". Starts one Apify run, or collects its numbers. Refuses an
 * unsigned, wrongly signed, stale or other call with 401 and asks Apify nothing.
 * Writes nothing to the database and sends nothing to a creator.
 *
 * Reads, from the server env only: INTEGRATIONS_ENCRYPTION_KEY (the dispatch key
 * is derived from it) and APIFY_TOKEN. Neither is ever logged.
 */
export async function POST(req: Request) {
  return creatorReadResponse(req, {
    env: { INTEGRATIONS_ENCRYPTION_KEY: process.env.INTEGRATIONS_ENCRYPTION_KEY, APIFY_TOKEN: process.env.APIFY_TOKEN },
    now: Date.now(),
    fetch,
    log: (line: string) => console.warn(line),
  });
}
