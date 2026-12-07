"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext } from "@/lib/auth";

import type { DemandSlotClasses } from "@/lib/demand";
import { appliedPhrase } from "@/lib/demand";

export type DemandActResult =
  | { ok: true; message: string; pushHref?: string; count?: number; first?: string | null; last?: string | null }
  | { ok: false; message: string; confirm?: { booked: number; min: number; classes?: number }; already?: boolean };

/** Decision 137 (b): the classes an action would change, for the slot sheet. */
export async function loadSlotClasses(occurrenceId: string): Promise<{ ok: true; data: DemandSlotClasses } | { ok: false; message: string }> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  if (!["owner", "manager"].includes(ctx.role)) return { ok: false, message: "Owners and managers only." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("demand_slot_classes", { p_occurrence_id: occurrenceId });
  if (error || !data) return { ok: false, message: error?.message ?? "Could not load the classes." };
  return { ok: true, data: data as unknown as DemandSlotClasses };
}

const DONE: Record<string, string> = {
  make_core: "Made core. It runs whatever the bookings.",
  switch_flex: "Switched to flex. It runs when it reaches its minimum.",
  hide: "Hidden from members.",
  unhide: "Back on the timetable for members.",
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
  action: "make_core" | "switch_flex" | "hide" | "unhide" | "push";
  scope: "series" | "class";
  appliesFrom?: string | null;
  confirmCancel?: boolean;
  push?: { title: string; body: string } | null;
  /** 137 (b): the ticked classes; applied per class. */
  occurrenceIds?: string[] | null;
  /** 137 (b) 6: the one-weekday tick. */
  setSeries?: boolean;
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
    p_occurrence_ids: input.occurrenceIds && input.action !== "push" ? input.occurrenceIds : undefined,
    p_set_series: input.setSeries ?? false,
  });
  // Decision 137 (a): a repeat this week is refused in SQL and changes nothing.
  if (error) return { ok: false, message: error.message, already: error.message === "Already done." };
  const res = data as {
    ok?: boolean; reason?: string; booked?: number; min?: number; classes?: unknown[];
    result?: { count?: number; classes?: { id: string; date: string }[] };
  } | null;
  if (!res || res.ok === false) {
    if (res?.reason === "confirm_cancel" && input.occurrenceIds) {
      const n = res.classes?.length ?? 1;
      return {
        ok: false,
        message: n === 1
          ? `One ticked class is past its cut-off with ${res.booked ?? 0} booked, under the minimum of ${res.min ?? 0}. Switching it to flex now cancels it.`
          : `${n} ticked classes are past their cut-off and under the minimum of ${res.min ?? 0}. Switching them to flex now cancels them.`,
        confirm: { booked: res.booked ?? 0, min: res.min ?? 0, classes: n },
      };
    }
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
  if (input.occurrenceIds && res.result?.classes?.length) {
    const cls = res.result.classes;
    const first = cls[0]?.date ?? null, last = cls[cls.length - 1]?.date ?? null;
    return { ok: true, message: `${appliedPhrase(input.action, cls.length, first, last)}.`, count: cls.length, first, last };
  }
  return { ok: true, message: DONE[input.action] };
}
