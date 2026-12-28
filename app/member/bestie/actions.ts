"use server";

import { revalidatePath } from "next/cache";
import { getMemberContext } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { currentMemberOrigin } from "@/lib/tenant";
import { openXenditSession, type BuyState } from "@/lib/xendit-checkout";
import { bestieClaimMessage } from "@/lib/bestie";

export type ClaimState = { ok: boolean; message?: string } | null;

/**
 * Decision 151, build 1: the host pays for the whole group in one checkout.
 *
 * bestie_begin fixes the amount from the studio's settings (nothing here is
 * trusted for the price), holds the group's seats for 30 minutes and writes the
 * pending purchase. The Xendit session is set to end at the same moment as the
 * hold, so nobody pays for a seat that has already been let go (4 (b)).
 */
export async function startBestie(_prev: BuyState, fd: FormData): Promise<BuyState> {
  const occurrenceId = String(fd.get("occurrence_id") ?? "").trim();
  const size = Math.round(Number(fd.get("size")) || 0);
  if (!occurrenceId) return { ok: false, message: "Pick a class first." };
  if (size < 2 || size > 6) return { ok: false, message: "A Bestie group is 2 to 6 students." };

  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const origin = currentMemberOrigin();
  if (!origin) return { ok: false, message: "Could not work out the studio address." };

  const supabase = createClient();
  const { data: begun, error } = await supabase.rpc("bestie_begin", {
    p_studio_id: ctx.studioId, p_occurrence_id: occurrenceId, p_size: size,
  });
  const b = Array.isArray(begun) ? begun[0] : begun;
  if (error || !b) {
    // The database writes these refusals as plain sentences.
    if (error?.code === "PT409" || error?.code === "PT404") return { ok: false, message: error.message };
    if (error?.code === "PT403") return { ok: false, message: "You are not a member of this studio." };
    return { ok: false, message: "Could not start the checkout. Please try again." };
  }

  // Build 6 (9 (j)): studio credit covered the whole group, so it is already
  // paid and booked. No Xendit page (Decision 103 (f)).
  if (b.amount_cents === 0 && (b.credit_applied_cents ?? 0) > 0) {
    revalidatePath("/bestie");
    revalidatePath("/");
    return { ok: true, url: `${origin}/bestie/paid/${b.purchase_id}` };
  }

  return openXenditSession(ctx, {
    purchaseId: b.purchase_id,
    amountCents: b.amount_cents,
    currency: b.currency,
    description: `${ctx.studioName} · Bestie Pass for ${size}`,
    metadata: { purchase_id: b.purchase_id, studio_id: ctx.studioId, member_id: ctx.memberId, kind: "bestie" },
    successUrl: `${origin}/bestie/paid/${b.purchase_id}`,
    cancelUrl: `${origin}/bestie`,
    expiresAt: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
  });
}

/** A bestie claims a seat from the share link. Every rule lives in bestie_claim. */
export async function claimBestie(_prev: ClaimState, fd: FormData): Promise<ClaimState> {
  const token = String(fd.get("token") ?? "").trim();
  if (!token) return { ok: false, message: bestieClaimMessage("not_found") };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("bestie_claim", { p_token: token });
  if (error) {
    return { ok: false, message: error.code === "PT401" ? "Please sign in first." : bestieClaimMessage(null) };
  }
  const r = data as { ok?: boolean; reason?: string } | null;
  if (!r?.ok) return { ok: false, message: bestieClaimMessage(r?.reason) };
  revalidatePath("/");
  return { ok: true };
}

/**
 * Decision 151, build 3: "Pay the difference". bestie_topup_begin fixes the
 * amount at what the database says is owed; nothing here is trusted for it.
 */
export async function payBestieDifference(_prev: BuyState, fd: FormData): Promise<BuyState> {
  const groupId = String(fd.get("group_id") ?? "").trim();
  if (!groupId) return { ok: false, message: "We could not find that group." };
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const origin = currentMemberOrigin();
  if (!origin) return { ok: false, message: "Could not work out the studio address." };

  const supabase = createClient();
  const { data: begun, error } = await supabase.rpc("bestie_topup_begin", { p_group_id: groupId });
  const b = Array.isArray(begun) ? begun[0] : begun;
  if (error || !b) {
    if (error?.code === "PT409") return { ok: false, message: error.message };
    if (error?.code === "PT403") return { ok: false, message: "Only the host can pay for this group." };
    return { ok: false, message: "Could not start the checkout. Please try again." };
  }
  // Build 6 (9 (k)): studio credit covered the whole difference. It is settled.
  if (b.amount_cents === 0 && (b.credit_applied_cents ?? 0) > 0) {
    revalidatePath("/bestie");
    return { ok: true, url: `${origin}/bestie` };
  }

  return openXenditSession(ctx, {
    purchaseId: b.purchase_id,
    amountCents: b.amount_cents,
    currency: b.currency,
    description: `${ctx.studioName} · Bestie Pass, the difference`,
    metadata: { purchase_id: b.purchase_id, studio_id: ctx.studioId, member_id: ctx.memberId, kind: "bestie" },
    successUrl: `${origin}/bestie`,
    cancelUrl: `${origin}/bestie`,
    expiresAt: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
  });
}

/** The host cancels the whole group, before the cut-off only (3 (o)). */
export async function cancelBestieGroup(_prev: ClaimState, fd: FormData): Promise<ClaimState> {
  const groupId = String(fd.get("group_id") ?? "").trim();
  if (!groupId) return { ok: false, message: "We could not find that group." };
  const supabase = createClient();
  const { error } = await supabase.rpc("bestie_cancel_group", { p_group_id: groupId });
  if (error) {
    if (error.code === "PT409") return { ok: false, message: error.message };
    if (error.code === "PT403") return { ok: false, message: "Only the host can cancel this group." };
    return { ok: false, message: "We could not cancel the group. Please try again." };
  }
  revalidatePath("/bestie");
  revalidatePath("/");
  return { ok: true, message: "Your group is cancelled. What you paid is on your account as studio credit." };
}
