import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Decision 137: the demand beacon's landing point. Always 204, whatever
 * happens, because the member app never waits on it and never shows it.
 *
 * A signed-out visitor is dropped here before any database call. A signed-in
 * caller goes through demand_signal_record, which resolves the member from the
 * session at the class's own studio and writes only that member's own row (a
 * caller with no member row there writes nothing).
 */
export async function POST(req: Request) {
  try {
    const raw = await req.text();
    if (raw.length > 512) return done();
    const j = JSON.parse(raw) as { kind?: unknown; occurrence_id?: unknown; reason?: unknown };
    const kind = j.kind === "open" || j.kind === "refused" ? j.kind : null;
    const occ = typeof j.occurrence_id === "string" && UUID.test(j.occurrence_id) ? j.occurrence_id : null;
    const reason = typeof j.reason === "string" ? j.reason.slice(0, 60) : null;
    if (!kind || !occ) return done();

    const supabase = createClient();
    const { data: { user } } = await supabase.auth.getUser();
    if (!user) return done();
    await supabase.rpc("demand_signal_record", {
      p_occurrence_id: occ, p_kind: kind, p_reason: kind === "refused" && reason ? reason : undefined,
    });
  } catch {
    // Nothing to report: the beacon is fire-and-forget.
  }
  return done();
}

function done() {
  return new Response(null, { status: 204, headers: { "cache-control": "no-store" } });
}
