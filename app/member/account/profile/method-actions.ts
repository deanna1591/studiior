"use server";

import { getMemberContext } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { currentMemberOrigin } from "@/lib/tenant";
import { cancelPaymentToken } from "@/lib/xendit";
import { openXenditSession, studioXenditSecret } from "@/lib/xendit-checkout";
import { confirmWithXendit } from "@/app/member/purchase/[id]/actions";

export type MethodState = { ok: boolean; url?: string; message?: string } | null;

/**
 * Decision 131: "Add a payment method" / "Replace". Opens a Xendit SAVE session
 * (cards and Maya, nothing charged). The new token replaces the old one when the
 * member comes back (confirmSavedMethod) or when the webhook arrives.
 */
export async function addPaymentMethod(): Promise<MethodState> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const origin = currentMemberOrigin();
  if (!origin) return { ok: false, message: "Could not work out the studio address." };
  const supabase = createClient();
  const { data: pid, error } = await supabase.rpc("payment_method_begin", { p_studio_id: ctx.studioId });
  if (error || !pid) {
    if (error?.code === "PT409") return { ok: false, message: error.message };
    return { ok: false, message: "Could not start saving a payment method. Try again." };
  }
  return openXenditSession(ctx, {
    purchaseId: pid as string,
    amountCents: 0,
    currency: "PHP",
    description: `${ctx.studioName} · save a payment method`,
    metadata: { purchase_id: pid as string, studio_id: ctx.studioId, member_id: ctx.memberId, kind: "save" },
    successUrl: `${origin}/account/profile?saved=${pid}#payment-method`,
    cancelUrl: `${origin}/account/profile#payment-method`,
    sessionType: "SAVE",
  });
}

/** The member is back from the save session: ask Xendit at once (the webhook
 *  is the primary path; this is the belt, as for a purchase). */
export async function confirmSavedMethod(purchaseId: string): Promise<string | null> {
  if (!/^[0-9a-f-]{36}$/i.test(purchaseId)) return null;
  return confirmWithXendit(purchaseId);
}

/** Decision 131: Remove. Auto-renew turns off; the token is deleted on Xendit. */
export async function removePaymentMethod(): Promise<MethodState> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("payment_method_remove", { p_studio_id: ctx.studioId });
  if (error) return { ok: false, message: "Could not remove it. Try again." };
  const token = (data as { token_id?: string | null } | null)?.token_id;
  if (token) {
    const secret = await studioXenditSecret(supabase, ctx.studioId);
    if (secret) await cancelPaymentToken(secret, token);
  }
  return { ok: true };
}

/** Decision 131: the Auto-renew switch on My plan. */
export async function setAutoRenew(membershipId: string, on: boolean): Promise<MethodState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("set_auto_renew", { p_membership_id: membershipId, p_on: on });
  if (error) return { ok: false, message: "Could not change auto-renew. Try again." };
  const r = data as { ok?: boolean; reason?: string } | null;
  if (!r?.ok) {
    return { ok: false, message: r?.reason === "no_method" ? "Add a payment method first." : "Auto-renew isn't available for this plan." };
  }
  return { ok: true };
}

/** Decision 131: Retry, after updating the method or to try again now. */
export async function retryAutoRenew(membershipId: string): Promise<MethodState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("auto_renew_retry", { p_membership_id: membershipId });
  if (error) return { ok: false, message: "Could not try again. Try again in a moment." };
  const r = data as { ok?: boolean; reason?: string } | null;
  if (r?.ok) return { ok: true, message: "Trying your payment method now." };
  return {
    ok: false,
    message: r?.reason === "pending" ? "A charge is already on its way."
      : r?.reason === "not_on" ? "Add a payment method and switch auto-renew on first."
      : r?.reason === "nothing_due" ? "Nothing is due."
      : "Could not try again right now.",
  };
}

/** Decision 131: the Home card's close. */
export async function closeAutoRenewInvite(): Promise<void> {
  const ctx = await getMemberContext();
  if (!ctx) return;
  const supabase = createClient();
  await supabase.rpc("auto_renew_invite_close", { p_studio_id: ctx.studioId });
}
