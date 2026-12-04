import { getMemberContext } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { decryptSecret } from "@/lib/integrations-crypto";
import { createSession, getSession, getCustomerByReferenceId, getPaymentToken, cancelPaymentToken, tokenDisplay } from "@/lib/xendit";

export type BuyState = { ok: boolean; url?: string; message?: string } | null;
export type MemberCtx = NonNullable<Awaited<ReturnType<typeof getMemberContext>>>;
type Supa = ReturnType<typeof createClient>;

/** Decrypt the studio's Xendit secret in this server runtime (never the browser). */
export async function studioXenditSecret(supabase: Supa, studioId: string): Promise<string | null> {
  const { data: cctx, error } = await supabase.rpc("xendit_checkout_context", { p_studio_id: studioId });
  const c = (Array.isArray(cctx) ? cctx[0] : cctx) as { secret_key_ciphertext?: string } | null;
  if (error || !c?.secret_key_ciphertext) return null;
  try { return decryptSecret(c.secret_key_ciphertext); } catch { return null; }
}

/**
 * Decision 131: a session that saved a method carries its token. Read brand and
 * last four from Xendit, store them (the member's own purchase, guarded in SQL),
 * and cancel on Xendit any token the new one replaced. Best effort: the webhook
 * stores the token too, so a failure here loses nothing but the display.
 */
export async function noteSavedToken(supabase: Supa, secret: string, purchaseId: string,
                                     sessionStatus: string, tokenId: string | null | undefined): Promise<void> {
  if (!tokenId) return;
  try {
    const tok = await getPaymentToken(secret, tokenId);
    const show = tokenDisplay(tok.ok ? tok.data : null);
    const { data } = await supabase.rpc("payment_method_return_apply", {
      p_purchase_id: purchaseId, p_session_status: sessionStatus, p_token_id: tokenId,
      p_channel: show.channel, p_brand: show.brand, p_last4: show.last4,
    });
    const old = (data as { replaced_token_id?: string | null } | null)?.replaced_token_id;
    if (old && old !== tokenId) await cancelPaymentToken(secret, old);
  } catch { /* the webhook path still stores the token */ }
}

/**
 * The ONE Xendit-session creation for a purchase that already exists (the SQL
 * begin function snapshotted the amount). Decrypts the studio secret in this
 * runtime, creates the hosted session (reusing the member's Xendit customer),
 * attaches it, and returns the hosted-checkout URL. Shared by the plan checkout
 * (beginXenditCheckout) and the Decision 103 reservation checkout.
 */
export async function openXenditSession(
  ctx: MemberCtx,
  opts: {
    purchaseId: string; amountCents: number; currency: string; description: string;
    metadata: Record<string, string>; successUrl: string; cancelUrl: string;
    /** Decision 88 (e): when the checkout holds a seat, the instant it ends. */
    expiresAt?: string;
    /** Decision 131: save the method for automatic renewal (a PAY session). */
    saveMethod?: boolean;
    /** Decision 131: a save-only session (charges nothing). */
    sessionType?: "PAY" | "SAVE";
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
    saveMethod: opts.saveMethod,
    sessionType: opts.sessionType,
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
 * Decision 131: when the webhook stored a saved method before the member came
 * back, the token has no brand or last four yet. Read them once from Xendit
 * through the member's own latest saving session (RLS: their own purchases),
 * so Profile says "Visa ending 4242" rather than "Card". Best effort.
 */
export async function refreshMethodDisplay(supabase: Supa, studioId: string, memberId: string): Promise<boolean> {
  const { data: p } = await supabase.from("xendit_purchases")
    .select("id, payment_session_id")
    .eq("member_id", memberId).eq("status", "succeeded")
    .or("kind.eq.save,save_method.eq.true")
    .not("payment_session_id", "is", null)
    .order("completed_at", { ascending: false }).limit(1).maybeSingle();
  if (!p?.payment_session_id) return false;
  const secret = await studioXenditSecret(supabase, studioId);
  if (!secret) return false;
  const s = await getSession(secret, p.payment_session_id);
  if (!s.ok) return false;
  await noteSavedToken(supabase, secret, p.id, "COMPLETED", s.data.payment_token_id ?? s.data.latest_payment_token_id);
  return true;
}
