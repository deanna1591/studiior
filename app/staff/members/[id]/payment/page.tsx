import type { LiveOffer } from "@/lib/offer-code";
import { planPrices } from "@/lib/plan-prices";
import { isOnSale } from "@/lib/plan-sale";
import { withPrice } from "@/lib/promo";
import { notFound } from "next/navigation";
import { AppShell, Empty, NavLink } from "@/components/ui";
import { staffScreen } from "@/lib/screen";
import PaymentForm from "./form";
import { fullName } from "@/lib/full-name";

export const dynamic = "force-dynamic";

/**
 * Record a payment against a member.
 *
 * Decision 16: this is how a studio takes money. Cash at the counter, a bank
 * transfer, GCash, a terminal — the product records what happened rather than
 * insisting on being the thing that happened.
 *
 * Front desk and above (§9 reads their "Payments" as taking payment). The
 * function enforces it; this decides what to offer.
 */
export default async function RecordPayment({ params }: { params: { id: string } }) {
  const screen = await staffScreen("/members");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  const [{ data: member }, { data: plans }, { data: unpaid }, { data: studio },
         { data: seats }, { data: held }, { data: trialHeld }, prices, { data: credits }, { data: offerRaw }] =
    await Promise.all([
      supabase.from("members").select("id, first_name, last_name").eq("id", params.id).maybeSingle(),
      supabase.from("membership_plans")
        .select("id, name, type, price_cents, currency, sale_starts_at, sale_ends_at")
        .eq("studio_id", ctx.studioId).eq("status", "active").order("sort_order"),
      // Classes they are in that nobody has been paid for — the common reason
      // somebody is standing at the desk with money in their hand.
      supabase.from("bookings")
        .select("id, status, class_occurrences(name, starts_at)")
        .eq("member_id", params.id)
        .in("status", ["booked", "pending_payment"])
        .order("booked_at", { ascending: false }).limit(10),
      supabase.from("studios").select("currency").eq("id", ctx.studioId).maybeSingle(),
      // Decision 24: what is left on each capped plan. Empty for a studio with
      // the switch off, which is what keeps this screen unchanged for them.
      supabase.rpc("plan_seats", { p_studio_id: ctx.studioId }),
      // Which plans this member already holds — paying for one of those is a
      // renewal under Decision 23 and takes no new place, so the screen must
      // not warn that a full plan is closed to somebody already inside it.
      supabase.from("memberships").select("plan_id")
        .eq("member_id", params.id).not("status", "in", "(cancelled,expired)"),
      // Decision 62: has this member EVER held a trial membership (any status)?
      // If so, a trial plan cannot be sold to them again — activate_purchase
      // refuses it, and the form says so before the sale is attempted.
      supabase.from("memberships").select("plan_id, membership_plans!inner(type)")
        .eq("member_id", params.id).eq("membership_plans.type", "trial").limit(1),
      // Decision 117: the plans priced now, so the form pre-fills the sale price.
      planPrices(supabase, ctx.studioId),
      // Decision 121: their unused credit (reservation, gift, studio), for "Use their credit".
      supabase.from("member_credits").select("amount_cents, used_cents")
        .eq("member_id", params.id).is("voided_at", null),
      // Decision 142: the member's live first class offer, applied to the plans it covers.
      supabase.rpc("member_first_class_offer", { p_member_id: params.id }),
    ]);
  // Decision 24 (a): plans capped by the number ever sold.
  const { data: soldStates } = await supabase.rpc("plan_sold_states", { p_studio_id: ctx.studioId });
  const soldOutIds = new Set((soldStates ?? []).filter((x) => x.sold_out).map((x) => x.plan_id));

  const seatOf = new Map((seats ?? []).map((r) => [r.plan_id, r]));
  const holdsPlan = new Set((held ?? []).map((m) => m.plan_id));
  const trialUsed = (trialHeld ?? []).length > 0;
  const creditBalance = (credits ?? []).reduce((s, c) => s + Math.max(0, c.amount_cents - c.used_cents), 0);

  if (!member) notFound();

  const name = fullName(member.first_name, member.last_name);

  return (
    <AppShell {...shell} title={`Record a payment — ${name}`}
              actions={<NavLink href={`/members/${params.id}`}>Back to {member.first_name}</NavLink>}>
      {(plans ?? []).length === 0 ? (
        <Empty>
          There are no plans to sell yet. Add one on the plans screen first.
        </Empty>
      ) : (
        <PaymentForm
          memberId={params.id}
          offer={(offerRaw ?? null) as unknown as LiveOffer | null}
          currency={studio?.currency ?? "USD"}
          trialUsed={trialUsed}
          creditBalance={creditBalance}
          plans={(plans ?? []).map((p) => withPrice(p, prices)).map((p) => ({
            id: p.id, name: p.name, type: p.type,
            price_cents: p.price_cents, currency: p.currency,
            list_cents: p.list_cents, promo: p.promo,
            sold_out: soldOutIds.has(p.id),
            not_on_sale: !isOnSale(p),
            seats: seatOf.has(p.id)
              ? {
                  cap: seatOf.get(p.id)!.cap,
                  taken: seatOf.get(p.id)!.taken,
                  remaining: seatOf.get(p.id)!.remaining,
                  is_full: seatOf.get(p.id)!.is_full,
                  is_over: seatOf.get(p.id)!.is_over,
                }
              : null,
            holds: holdsPlan.has(p.id),
          }))}
          bookings={(unpaid ?? []).map((b) => ({
            id: b.id,
            status: b.status,
            label: `${b.class_occurrences?.name ?? "Class"} — ${
              b.class_occurrences?.starts_at
                ? new Date(b.class_occurrences.starts_at).toLocaleDateString()
                : ""}`,
          }))}
        />
      )}
    </AppShell>
  );
}
