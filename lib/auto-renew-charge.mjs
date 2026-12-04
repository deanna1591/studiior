// Decision 131: the automatic-renewal charge route as one pure handler, so a
// node test can drive it with a real Request and a mocked Xendit. No Next imports.
//
// The database (auto_renew_charge_run) posts a batch signed with the studio's
// Decision 128 dispatch key. This refuses (401, charging nothing) unless the
// request is signed within the last 120 seconds AND says purpose "charge", so a
// push batch can never become a charge. It decrypts the studio's Xendit key from
// the ciphertext in the batch (server env only), charges each saved token once
// (the purchase id is the idempotency key, so a replay is the same charge) and
// answers with one result per purchase. It writes nothing to the database:
// auto_renew_reconcile_run reads the answer through pg_net, and the existing
// xendit_webhook settles anything still in flight.

import { verifyDispatch } from "./push.mjs";

const json = (status, obj) =>
  new Response(JSON.stringify(obj), {
    status, headers: { "content-type": "application/json", "cache-control": "no-store" },
  });

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function chargeResponse(req, { env, now, decrypt, charge, log }) {
  const raw = await req.text();
  const v = verifyDispatch({ headers: req.headers, raw, now, masterB64: env.INTEGRATIONS_ENCRYPTION_KEY });
  if (!v.ok) {
    log(`auto-renew charge 401: ${v.reason}`);
    return json(401, { error: "unauthorised" });
  }
  if (v.body.purpose !== "charge") {
    log("auto-renew charge 401: not a charge batch");
    return json(401, { error: "unauthorised" });
  }
  let secret;
  try {
    secret = decrypt(String(v.body.ciphertext ?? ""));
  } catch {
    return json(200, { results: v.body.items.map((it) => ({ id: it?.id, ok: false, error: "key unreadable" })) });
  }

  const results = [];
  for (const it of v.body.items.slice(0, 20)) {
    if (!it || !UUID.test(String(it.id)) || !it.token_id || !(Number(it.amount_cents) > 0) || !it.currency) {
      results.push({ id: it?.id ?? null, ok: false, error: "bad item" });
      continue;
    }
    const res = await charge(secret, {
      referenceId: it.id, tokenId: String(it.token_id), channel: it.channel ?? null,
      amountCents: Number(it.amount_cents), currency: String(it.currency),
      description: it.description ? String(it.description).slice(0, 200) : undefined,
    });
    if (res.ok) {
      results.push({
        id: it.id, ok: true, status: String(res.data.status ?? "").toUpperCase(),
        payment_request_id: res.data.payment_request_id ?? null,
        payment_id: res.data.latest_payment_id ?? res.data.payment_id ?? null,
        failure_code: res.data.failure_code ?? null,
      });
    } else {
      // A 4xx from Xendit on a saved token (declined, token gone) is a failure
      // of this attempt; a network error (status 0) or 5xx is too, and the
      // sweep tries again on the next retry day.
      results.push({ id: it.id, ok: false, status: "FAILED", failure_code: res.error.code ?? `http_${res.error.status}`,
                     error: String(res.error.message ?? "").slice(0, 120) });
    }
  }
  const bad = results.filter((r) => !r.ok || r.status === "FAILED").length;
  if (bad) log(`auto-renew charge: ${results.length - bad} started, ${bad} failed (studio ${v.studioId})`);
  return json(200, { results });
}
