import { chargeResponse } from "@/lib/auto-renew-charge";
import { decryptSecret } from "@/lib/integrations-crypto";
import { createPaymentRequest } from "@/lib/xendit";

export const dynamic = "force-dynamic";
export const fetchCache = "force-no-store";
export const revalidate = 0;
export const runtime = "nodejs";
export const maxDuration = 60;

/**
 * Decision 131: called by the database (auto_renew_charge_run, pg_net) with a
 * batch signed by the studio's Decision 128 dispatch key and marked purpose
 * "charge". Charges each saved Xendit token once and answers with one result
 * per purchase. Refuses an unsigned, wrongly signed, stale or non-charge call
 * with 401 and charges nothing. Writes nothing to the database.
 *
 * Reads, from the server env only: INTEGRATIONS_ENCRYPTION_KEY (the dispatch
 * key is derived from it, and the studio's Xendit key is decrypted under it).
 * Neither key is ever logged.
 */
export async function POST(req: Request) {
  return chargeResponse(req, {
    env: { INTEGRATIONS_ENCRYPTION_KEY: process.env.INTEGRATIONS_ENCRYPTION_KEY },
    now: Date.now(),
    decrypt: (c: string) => decryptSecret(c),
    charge: (secret: string, input: Parameters<typeof createPaymentRequest>[1]) => createPaymentRequest(secret, input),
    log: (line: string) => console.warn(line),
  });
}
