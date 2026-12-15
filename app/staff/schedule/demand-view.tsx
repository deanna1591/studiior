import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/database.types";
import { promoteOnly, type DemandLayer } from "@/lib/demand";
import { Notice } from "@/components/ui";
import DemandBoard from "./demand-board";

/**
 * Decision 137: the Demand layer of the staff Schedule (owners and managers).
 * Reads the weekly roll-up through demand_layer, which refuses anyone below
 * manager at the function, not only here.
 */
export default async function DemandView({ supabase, studioId, currency, timeFormat, slot }: {
  supabase: SupabaseClient<Database>;
  studioId: string;
  currency: string;
  timeFormat: "12h" | "24h";
  /** 137 (b) 10: opened from the Growth list on this slot's sheet. */
  slot?: string | null;
}) {
  // Audit wording fixes, 7 Dec (7): the tier words follow the studio's guarantees switch.
  const [{ data, error }, { data: st }] = await Promise.all([
    supabase.rpc("demand_layer", { p_studio_id: studioId }),
    supabase.from("studio_settings").select("guarantees_enabled, core_unmet_pay_cents").eq("studio_id", studioId).maybeSingle(),
  ]);
  if (error || !data) {
    return <Notice kind="error">The demand view did not load: {error?.message ?? "no answer"}.</Notice>;
  }
  return <DemandBoard layer={promoteOnly(data as unknown as DemandLayer)} currency={currency} timeFormat={timeFormat} initialSlot={slot ?? null}
                      guaranteesOn={st?.guarantees_enabled ?? false} holdingFee={st?.core_unmet_pay_cents ?? 0} />;
}
