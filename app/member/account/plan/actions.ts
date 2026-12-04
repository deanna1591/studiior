"use server";

import { getMemberContext } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { currentMemberOrigin } from "@/lib/tenant";
import { decryptSecret } from "@/lib/integrations-crypto";
import { createSession, getCustomerByReferenceId } from "@/lib/xendit";
import { safeNext } from "@/lib/auth-redirect";
import { reserveReasonSentence } from "@/lib/booking-reasons";
import { codeRefusal } from "@/lib/discount-code";

export type BuyState = { ok: boolean; url?: string; message?: string } | null;

type MemberCtx = NonNullable<Awaited<ReturnType<typeof getMemberContext>>>;

/**
 * Decision 40: buy a one-time plan (pack / drop-in) through Xendit.
 *
 * The amount is set FROM THE PLAN in xendit_begin_purchase (never trusted from
 * the client). The studio's secret key is decrypted in THIS server runtime from
 * the ciphertext xendit_checkout_context hands back — the browser never sees it.
 * On success we return the hosted-checkout URL and the client navigates there
 * (a full external navigation, not a server redirect to a member path).
 */
export async function buyPlan(_prev: BuyState, fd: FormData): Promise<BuyState> {
  const planId = String(fd.get("plan_id") ?? "").trim();
  if (!planId) return { ok: false, message: "No plan chosen." };

  // Decision 73b: where to land after a successful purchase (the class the
  // member was paying for). safeNext keeps it a relative path — no open redirect.
  const rawReturn = fd.get("return");
  const returnTo = rawReturn ? safeNext(String(rawReturn)) : "/";

  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  return beginXenditCheckout(ctx, planId, returnTo, String(fd.get("code") ?? "") || null);
}

/**
 * Decision 88 slice A: the ONE Xendit-session creation, shared by buyPlan (the
 * plans page) and the checkout screen's "Continue to pay". This is a pure
 * extraction of what buyPlan already did — no new money logic — so a checkout
 * purchase and a plans-page purchase open the identical hosted session, snapshot
 * the amount from the plan the same way, and reuse the same Xendit customer.
 * On activation the unchanged apply_plan_to_unpaid settles any held drop-in.
 */
export async function beginXenditCheckout(
  ctx: MemberCtx, planId: string, returnTo: string, code?: string | null,
  // Decision 88 (e): the checkout's held seat. The Xendit session expires when
  // the hold does, and the purchase is tied to the seat so a failure releases it.
  hold?: { bookingId: string; holdUntil: string } | null,
): Promise<BuyState> {
  const origin = currentMemberOrigin();
  if (!origin) return { ok: false, message: "Could not work out the studio address." };

  const supabase = createClient();

  const { data: begun, error: beginErr } = await supabase.rpc("xendit_begin_purchase", {
    p_studio_id: ctx.studioId,
    p_plan_id: planId,
    // Decision 120: a discount code, checked and held by the begin.
    p_code: (code?.trim() || null) as string,
  });
  const purchase = Array.isArray(begun) ? begun[0] : begun;
  if (beginErr || !purchase) {
    const refused = codeRefusal(beginErr);
    if (refused) return { ok: false, message: refused };
    // Decision 132: outside the sale window, the database's own sentence.
    if (beginErr?.code === "PT461") return { ok: false, message: beginErr.message || "This offer has ended." };
    const m = beginErr?.message ?? "";
    // Decision 24 (a): the plan's cap on the number ever sold is reached.
    if (beginErr?.code === "PT410" || /sold out/.test(m)) return { ok: false, message: "This plan is sold out." };
    if (/PT422/.test(m)) return { ok: false, message: "That plan can’t be bought online." };
    if (/PT409/.test(m)) return { ok: false, message: "This studio isn’t set up for online payments yet." };
    if (/PT404/.test(m)) return { ok: false, message: "That plan is no longer on sale." };
    return { ok: false, message: m || "Could not start the purchase." };
  }

  // Decision 103(f): credit covered the whole total — the begin function already
  // completed the purchase (a source-credit payment, no Xendit). Land on the
  // success/return screen with no payment page.
  if (purchase.amount_cents === 0) {
    return { ok: true, url: returnTo && returnTo !== "/" ? returnTo : "/account/plan?paid=credit" };
  }

  const { data: plan } = await supabase.from("membership_plans")
    .select("name").eq("id", planId).maybeSingle();

  if (hold) {
    await supabase.rpc("checkout_link_hold", {
      p_purchase_id: purchase.purchase_id, p_booking_id: hold.bookingId,
    });
  }

  return openXenditSession(ctx, {
    purchaseId: purchase.purchase_id,
    amountCents: purchase.amount_cents,
    currency: purchase.currency,
    description: `${ctx.studioName} · ${plan?.name ?? "plan"}`,
    metadata: { purchase_id: purchase.purchase_id, studio_id: ctx.studioId, member_id: ctx.memberId, kind: "plan", plan_id: planId },
    successUrl: `${origin}/purchase/${purchase.purchase_id}${returnTo && returnTo !== "/" ? `?return=${encodeURIComponent(returnTo)}` : ""}`,
    cancelUrl: `${origin}/account/plan`,
    expiresAt: hold?.holdUntil ?? undefined,
  });
}

/**
 * The ONE Xendit-session creation for a purchase that already exists (the SQL
 * begin function snapshotted the amount). Decrypts the studio secret in this
 * runtime, creates the hosted session (reusing the member's Xendit customer),
 * attaches it, and returns the hosted-checkout URL. Shared by the plan checkout
 * (beginXenditCheckout) and the Decision 103 reservation checkout.
 */
async function openXenditSession(
  ctx: MemberCtx,
  opts: {
    purchaseId: string; amountCents: number; currency: string; description: string;
    metadata: Record<string, string>; successUrl: string; cancelUrl: string;
    /** Decision 88 (e): when the checkout holds a seat, the instant it ends. */
    expiresAt?: string;
  },
): Promise<BuyState> {
  const supabase = createClient();
  const { data: cctx, error: cErr } = await supabase.rpc("xendit_checkout_context", {
    p_studio_id: ctx.studioId,
  });
  const c = Array.isArray(cctx) ? cctx[0] : cctx;
  if (cErr || !c) return { ok: false, message: "The studio’s online payments aren’t available right now." };

  let secret: string;
  try {
    secret = decryptSecret(c.secret_key_ciphertext);
  } catch {
    return { ok: false, message: "The studio’s payment key couldn’t be read. Ask the studio to reconnect Xendit." };
  }

  const [{ data: member }, { data: cust }] = await Promise.all([
    supabase.from("members").select("first_name, last_name, email").eq("id", ctx.memberId).maybeSingle(),
    supabase.from("member_payment_customers").select("customer_ref")
      .eq("member_id", ctx.memberId).eq("provider", "xendit").maybeSingle(),
  ]);

  const strippedRef = ctx.memberId.replace(/[^a-zA-Z0-9]/g, "");
  const common = {
    referenceId: opts.purchaseId,
    amountCents: opts.amountCents,
    currency: opts.currency,
    country: "PH",
    description: opts.description,
    metadata: opts.metadata,
    successUrl: opts.successUrl,
    cancelUrl: opts.cancelUrl,
    // Decision 103(e): a reservation hold lasts 30 minutes; the Xendit session
    // expires at the same moment as the DB hold_until. (The DB sweep is the
    // authoritative control; the session expiry just stops a very late payment.)
    ...(opts.metadata.kind === "reservation"
      ? { expiresAt: new Date(Date.now() + 30 * 60 * 1000).toISOString() }
      : opts.expiresAt ? { expiresAt: opts.expiresAt } : {}),
  };
  const withCustomerId = (customerId: string) => createSession(secret, { ...common, customerId });
  const withCustomerObject = () => createSession(secret, {
    ...common,
    customerReferenceId: ctx.memberId,
    customerGivenNames: member?.first_name ?? ctx.firstName ?? "Member",
    customerSurname: member?.last_name ?? undefined,
    customerEmail: member?.email ?? undefined,
  });

  let res: Awaited<ReturnType<typeof createSession>>;
  let newCustomerId: string | null = null;
  if (cust?.customer_ref) {
    res = await withCustomerId(cust.customer_ref);
  } else {
    res = await withCustomerObject();
    if (res.ok) {
      newCustomerId = res.data.customer_id ?? null;
    } else if (/reference_id.*used before|has been used before/i.test(res.error.message)) {
      const found = await getCustomerByReferenceId(secret, strippedRef);
      if (found) {
        await supabase.rpc("xendit_set_customer", { p_studio_id: ctx.studioId, p_customer_id: found });
        res = await withCustomerId(found);
      }
    }
  }

  if (!res.ok) {
    return { ok: false, message: `Couldn’t open checkout: ${res.error.message}` };
  }
  if (newCustomerId) {
    await supabase.rpc("xendit_set_customer", { p_studio_id: ctx.studioId, p_customer_id: newCustomerId });
  }

  await supabase.rpc("xendit_attach_session", {
    p_purchase_id: opts.purchaseId,
    p_session_id: res.data.payment_session_id,
    p_link_url: res.data.payment_link_url,
  });

  return { ok: true, url: res.data.payment_link_url };
}

/**
 * Decision 103: hold a free-first seat and take the reservation fee. reserve_free_first
 * holds the seat as pending_payment (the drop-in window), xendit_begin_reservation
 * creates the fee purchase, and the webhook completes the comp free seat
 * (book_first_free_run). On return the member lands on the class page, which shows
 * one of the three states.
 */
export async function startReservation(occId: string): Promise<BuyState> {
  if (!occId) return { ok: false, message: "No class chosen." };
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const origin = currentMemberOrigin();
  if (!origin) return { ok: false, message: "Could not work out the studio address." };

  const supabase = createClient();

  // Decision 103(a) note, 19 Nov 2026: a waived member never starts a reservation
  // payment. The pages route them to the ordinary free booking; this is the belt.
  if (ctx.bootstrap?.fee_waived) return { ok: false, message: reserveReasonSentence("fee_waived") };

  // Decision 103 hotfix: an EXISTING free booking (the member already holds their
  // free class and got a "pay to keep your spot" due) goes straight to the fee
  // checkout. reserve_free_first is only for a brand-new first-timer — running it
  // here would check eligibility against the member's own comp booking and refuse
  // "already_had_free". We reuse the existing seat; the fee makes it reserved.
  let bookingId: string | null = null;
  const { data: existing } = await supabase.from("bookings")
    .select("id, status")
    .eq("occurrence_id", occId)
    .eq("member_id", ctx.memberId)
    .eq("payment_source", "comp")
    .in("status", ["booked", "pending_payment"])
    .limit(1);
  bookingId = existing?.[0]?.id ?? null;

  // A seat that is already booked is paid for only when it has an open
  // reservation due (the same reader the Home "Pay" card uses).
  if (bookingId && existing?.[0]?.status === "booked") {
    const { data: dues } = await supabase.rpc("member_reservation_dues", { p_studio_id: ctx.studioId });
    const due = ((dues ?? []) as { booking_id: string }[]).some((d) => d.booking_id === bookingId);
    if (!due) return { ok: false, message: reserveReasonSentence("not_due") };
  }

  if (!bookingId) {
    // A brand-new first-timer: hold a comp seat through the eligibility gate.
    const { data: held, error: hErr } = await supabase.rpc("reserve_free_first", { p_occurrence_id: occId });
    if (hErr) return { ok: false, message: hErr.message };
    const h = held as { ok: boolean; reason?: string; booking_id?: string; credit_covered?: boolean } | null;
    if (!h?.ok || !h.booking_id) {
      return { ok: false, message: reserveReasonSentence(h?.reason) };
    }
    // Decision 103(e): reservation credit of at least the fee covered it directly
    // — no Xendit. The seat is already booked; land on the class page's credit
    // confirmation.
    if (h.credit_covered) {
      return { ok: true, url: `${origin}/class/${occId}?reserved=credit` };
    }
    bookingId = h.booking_id;
  }

  const { data: begun, error: bErr } = await supabase.rpc("xendit_begin_reservation", {
    p_studio_id: ctx.studioId, p_booking_id: bookingId,
  });
  const purchase = Array.isArray(begun) ? begun[0] : begun;
  if (bErr || !purchase) {
    // The server guards (fee_waived, not_due) raise with the reason code as the message.
    const code = bErr?.message?.trim();
    return { ok: false, message: code && /^[a-z_]+$/.test(code) ? reserveReasonSentence(code) : (bErr?.message || "Could not start the reservation.") };
  }

  return openXenditSession(ctx, {
    purchaseId: purchase.purchase_id,
    amountCents: purchase.amount_cents,
    currency: purchase.currency,
    description: `${ctx.studioName} · reservation fee`,
    metadata: { purchase_id: purchase.purchase_id, studio_id: ctx.studioId, member_id: ctx.memberId, kind: "reservation", booking_id: bookingId },
    successUrl: `${origin}/class/${occId}?reserved=1`,
    cancelUrl: `${origin}/class/${occId}`,
  });
}


/**
 * Decision 116: book a private. private_book holds the seats (pending) and
 * returns a purchase for Xendit, or confirms at once from a 1:1 pack credit or
 * from account credit that covers the whole price. The Xendit success returns to
 * the private's page, which polls until the webhook confirms it.
 */
export async function startPrivate(input: {
  typeId: string; coachId: string | null; startsAt: string;
  companions: { name: string; email: string }[]; payMode: "xendit" | "pack"; code?: string | null;
}): Promise<{ ok: boolean; url?: string; message?: string; occurrenceId?: string; reason?: string }> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const origin = currentMemberOrigin();
  if (!origin) return { ok: false, message: "Could not work out the studio address." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("private_book", {
    p_type_id: input.typeId, p_instructor_id: (input.coachId ?? null) as string,
    p_starts_at: input.startsAt, p_companions: input.companions, p_pay_mode: input.payMode,
    // Decision 120: a code on the private session pay step (Xendit only).
    p_code: (input.payMode === "xendit" ? input.code?.trim() || null : null) as string,
  });
  if (error) return { ok: false, message: error.message.replace(/^.*?:\s*/, "") };
  const r = data as { ok: boolean; reason?: string; occurrence_id?: string; confirmed?: boolean;
    purchase_id?: string; amount_cents?: number; currency?: string } | null;
  if (!r?.ok) return { ok: false, reason: r?.reason ?? "unknown", message: r?.reason === "code" ? (r as { message?: string }).message : undefined };
  if (r.confirmed) return { ok: true, url: `${origin}/private/${r.occurrence_id}?booked=1`, occurrenceId: r.occurrence_id };
  const opened = await openXenditSession(ctx, {
    purchaseId: r.purchase_id!, amountCents: r.amount_cents!, currency: r.currency!,
    description: `${ctx.studioName} · private session`,
    metadata: { purchase_id: r.purchase_id!, studio_id: ctx.studioId, member_id: ctx.memberId,
                kind: "private", occurrence_id: r.occurrence_id! },
    successUrl: `${origin}/private/${r.occurrence_id}?paid=1`,
    cancelUrl: `${origin}/book/private`,
  });
  return opened ?? { ok: false, message: "Could not open checkout." };
}
