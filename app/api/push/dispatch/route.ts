import { dispatchResponse } from "@/lib/push-dispatch";
import { liveTransport } from "@/lib/push-transport";

export const dynamic = "force-dynamic";
export const fetchCache = "force-no-store";
export const revalidate = 0;
export const runtime = "nodejs";
export const maxDuration = 60;

/**
 * Decision 128: called every minute by the database's dispatch_push (pg_net),
 * with a batch of up to 100 pushes signed by the studio's dispatch key. Sends
 * to APNs and FCM and answers with one result per device. Refuses an unsigned,
 * wrongly signed or stale call with 401 and sends nothing.
 *
 * Reads, from the server env only: INTEGRATIONS_ENCRYPTION_KEY (the dispatch
 * key is derived from it), APNS_KEY_P8, APNS_KEY_ID, APNS_TEAM_ID and
 * FCM_SERVICE_ACCOUNT_JSON. None is ever logged.
 */
export async function POST(req: Request) {
  const transport = liveTransport();
  try {
    return await dispatchResponse(req, {
      env: {
        INTEGRATIONS_ENCRYPTION_KEY: process.env.INTEGRATIONS_ENCRYPTION_KEY,
        APNS_KEY_P8: process.env.APNS_KEY_P8,
        APNS_KEY_ID: process.env.APNS_KEY_ID,
        APNS_TEAM_ID: process.env.APNS_TEAM_ID,
        FCM_SERVICE_ACCOUNT_JSON: process.env.FCM_SERVICE_ACCOUNT_JSON,
      },
      transport,
      now: Date.now(),
      log: (line) => console.warn(line),
    });
  } finally {
    transport.close();
  }
}
