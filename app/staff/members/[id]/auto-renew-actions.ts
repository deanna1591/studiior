"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";

/** Decision 131: "Retry now" — charge the saved method at once (desk-up, guarded
 *  and audited in SQL). */
export async function staffRetryAutoRenew(membershipId: string): Promise<{ ok: boolean; message: string }> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("staff_auto_renew_retry", { p_membership_id: membershipId });
  if (error) return { ok: false, message: error.code === "PT403" ? "Front desk and up only." : "Could not start the charge." };
  const r = data as { ok?: boolean; reason?: string } | null;
  revalidatePath("/members/[id]", "page");
  if (r?.ok) return { ok: true, message: "Charging the saved method now. The result shows here in a minute." };
  const why: Record<string, string> = {
    pending: "A charge is already on its way.", not_on: "Auto-renew is off or no method is saved.",
    frozen: "The membership is frozen, so it is not charged.", cancelling: "The member asked to stop this plan.",
    done: "This period is already paid.", not_connected: "Online payments are not connected.",
  };
  return { ok: false, message: why[r?.reason ?? ""] ?? "Nothing to charge right now." };
}

/** Decision 131: "Turn off auto-renew" (desk-up, audited in SQL). */
export async function staffTurnOffAutoRenew(membershipId: string): Promise<{ ok: boolean; message: string }> {
  const supabase = createClient();
  const { error } = await supabase.rpc("staff_auto_renew_off", { p_membership_id: membershipId });
  if (error) return { ok: false, message: error.code === "PT403" ? "Front desk and up only." : "Could not turn it off." };
  revalidatePath("/members/[id]", "page");
  return { ok: true, message: "Auto-renew is off. The member renews by hand." };
}
