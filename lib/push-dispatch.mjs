// Decision 128: the dispatch route as one pure handler, so a node test can
// drive it with a real Request and mocked providers. No Next imports.
//
// Refuses (401, sending nothing) unless the request is signed with the
// studio's dispatch key within the last 120 seconds. Writes nothing to the
// database: the answer is one result per device, read back by
// reconcile_push_sends through pg_net.

import { verifyDispatch, sendItems } from "./push.mjs";

export async function dispatchResponse(req, { env, transport, now, log }) {
  const raw = await req.text();
  const v = verifyDispatch({ headers: req.headers, raw, now, masterB64: env.INTEGRATIONS_ENCRYPTION_KEY });
  if (!v.ok) {
    log(`push dispatch 401: ${v.reason}`);
    return new Response(JSON.stringify({ error: "unauthorised" }), {
      status: 401, headers: { "content-type": "application/json", "cache-control": "no-store" },
    });
  }
  const items = v.body.items.slice(0, 100);
  const results = await sendItems({
    items, bundleId: v.body.bundle_id, origin: v.body.origin, env, transport, now,
  });
  const failed = results.filter((r) => !r.ok).length;
  if (failed) log(`push dispatch: ${results.length - failed} sent, ${failed} failed (studio ${v.studioId})`);
  return new Response(JSON.stringify({ results }), {
    status: 200, headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
}
