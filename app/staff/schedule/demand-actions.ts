"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext } from "@/lib/auth";

export type DemandActResult =
  | { ok: true; message: string; pushHref?: string }
  | { ok: false; message: string; confirm?: { booked: number; min: number }; already?: boolean };

const DONE: Record<string, string> = {
  make_core: "Made core. It runs whatever the bookings.",
  switch_flex: "Switched to flex. It runs when it reaches its minimum.",
  hide: "Hidden from members.",
  push: "Opening the push composer.",
};

/**
 * Decision 137: one tap from the Demand layer. demand_act calls the existing
 * function (set_series_guarantee, set_occurrence_day_tier,
 * set_occurrence_visibility) and writes the evidence to an audit row in the
 * same transaction. "Send a push" changes nothing: it logs the tap and opens the
 * composer prefilled; the push sends only when the owner presses Send there.
 */
export async function demandAct(input: {
  occurrenceId: string;
  action: "make_core" | "switch_flex" | "hide" | "push";
  scope: "series" | "class";
  appliesFrom?: string | null;
  confirmCancel?: boolean;
  push?: { title: string; body: string } | null;
}): Promise<DemandActResult> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  if (!["owner", "manager"].includes(ctx.role)) {
    return { ok: false, message: "Nothing was changed. Owners and managers only." };
  }
  const supabase = createClient();
  const { data, error } = await supabase.rpc("demand_act", {
    p_occurrence_id: input.occurrenceId,
    p_action: input.action,
    p_scope: input.scope,
    p_applies_from: input.appliesFrom ?? undefined,
    p_confirm_cancel: input.confirmCancel ?? false,
  });
  // Decision 137 (a): a repeat this week is refused in SQL and changes nothing.
  if (error) return { ok: false, message: error.message, already: error.message === "Already done." };
  const res = data as { ok?: boolean; reason?: string; booked?: number; min?: number } | null;
  if (!res || res.ok === false) {
    if (res?.reason === "confirm_cancel") {
      return {
        ok: false,
        message: `Its cut-off has passed with ${res.booked ?? 0} booked, under the minimum of ${res.min ?? 0}. Switching it to flex now cancels it.`,
        confirm: { booked: res.booked ?? 0, min: res.min ?? 0 },
      };
    }
    return { ok: false, message: "Nothing was changed." };
  }
  revalidatePath("/schedule");
  if (input.action === "push") {
    const q = new URLSearchParams({ title: input.push?.title ?? "", body: input.push?.body ?? "", link: "book" });
    return { ok: true, message: DONE.push, pushHref: `/campaigns/push?${q.toString()}` };
  }
  return { ok: true, message: DONE[input.action] };
}
