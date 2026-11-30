"use server";

// Decision 124: one action for every plan change. The database (member_plan_change
// -> plan_change_run) decides what is allowed and refuses with a reason; this
// only passes the member's request through and refreshes the screens.

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { refusalSentence } from "@/lib/plan-change";

export type PlanChangeResult = { ok: boolean; error?: string; data?: Record<string, unknown> };

const ACTIONS = new Set(["cancel", "undo_cancel", "switch", "undo_switch", "rescue_seen",
  "rescue_free_class", "freeze", "change_return", "unfreeze"]);

export async function planChange(membershipId: string, action: string, args: Record<string, unknown> = {}): Promise<PlanChangeResult> {
  if (!ACTIONS.has(action)) return { ok: false, error: refusalSentence("unknown") };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("member_plan_change", {
    p_membership_id: membershipId, p_action: action, p_args: args as never,
  });
  if (error) return { ok: false, error: error.code === "PT403" ? "That is not your plan." : refusalSentence(null) };
  const r = (data ?? {}) as Record<string, unknown>;
  if (!r.ok) return { ok: false, error: refusalSentence(String(r.reason ?? "")), data: r };
  if (action !== "rescue_seen") {
    revalidatePath("/account/plan");
    revalidatePath("/account");
    revalidatePath("/");
  }
  return { ok: true, data: r };
}
