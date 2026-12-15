"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext } from "@/lib/auth";

export type PlanApplyResult = { ok: boolean; message: string };

/**
 * Decision 147: one tap applies one move. class_plan_apply works the move out
 * again, checks owner or manager, and refuses if a week would change size.
 */
export async function applyPlanMove(key: string, from: string | null): Promise<PlanApplyResult> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  if (!["owner", "manager"].includes(ctx.role)) return { ok: false, message: "Nothing was changed. Owners and managers only." };
  if (from && !/^\d{4}-\d{2}-\d{2}$/.test(from)) return { ok: false, message: "Choose a date first." };
  const { data, error } = await createClient().rpc("class_plan_apply", {
    p_studio_id: ctx.studioId, p_key: key, p_from: from ?? undefined,
  });
  if (error) return { ok: false, message: error.message };
  const r = data as { ok?: boolean; count?: number; series_follows?: boolean } | null;
  if (!r?.ok) return { ok: false, message: "Nothing was changed." };
  revalidatePath("/retention"); revalidatePath("/schedule"); revalidatePath("/");
  const n = r.count ?? 0;
  return { ok: true, message: `Done, ${n} ${n === 1 ? "week" : "weeks"} changed.${r.series_follows ? " Classes added later follow." : ""}` };
}
