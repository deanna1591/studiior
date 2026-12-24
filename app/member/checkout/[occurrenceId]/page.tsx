import type { LiveOffer } from "@/lib/offer-code";
import type { FriendInvite } from "@/lib/friend-invite";
import { planPrices } from "@/lib/plan-prices";
import { isOnSale } from "@/lib/plan-sale";
import { withPrice } from "@/lib/promo";
import Link from "next/link";
import { notFound } from "next/navigation";
import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import { Icon } from "@/components/member/icons";
import { fmtTime, fmtDayLong } from "@/lib/time";
import { checkoutPlanOrder, planHelpLine } from "@/lib/checkout";
import CheckoutBody, { type CheckoutPlanRow } from "./checkout-body";

export const dynamic = "force-dynamic";

/**
 * Decision 88 slice A — checkout. Reached when a member taps Book on a class
 * their plan does not cover (the class page routes them here) or from the old
 * "Pay now" on an unpaid booking. They pick a class, see what it costs, and buy
 * what covers it on the same screen — no cart, no separate money place.
 *
 * Everything the screen needs already has a reader, so the only new RPC is
 * member_covers_occurrence (the coverage/routing hint); the rest is the same
 * occurrence read and the same public-plan catalogue the plans page uses.
 */
export default async function Checkout({ params }: { params: { occurrenceId: string } }) {
  const { ctx, supabase, studioName, logoUrl, preset, accent, settings, openOffers, memberName, avatarUrl } =
    await memberScreen();
  const occId = params.occurrenceId;

  const [{ data: occ }, { data: covers }, { data: catalogue }, { data: friendInvite }, { data: introCfg }, { data: introWin }, { data: credits }, prices, { data: autoRenew }, { data: offerRaw }] =
    await Promise.all([
      // RLS occ_member_read: a scheduled, visible class only — notFound otherwise,
      // the same answer the class page gives.
      supabase.from("class_occurrences")
        .select("id, name, starts_at, ends_at, status, booked_count, instructors!instructor_id(display_name)")
        .eq("id", occId).maybeSingle(),
      supabase.rpc("member_covers_occurrence", { p_occurrence_id: occId }),
      // The studio's public, active plans — RLS (plans_member_read) already
      // scopes this to this studio. Buyability + ordering is applied below.
      supabase.from("membership_plans")
        .select("id, name, type, price_cents, currency, credits, credits_per_period, validity_days, billing_interval, private_pack, sale_starts_at, sale_ends_at")
        .eq("visibility", "public").eq("status", "active").order("sort_order"),
      settings.guestPassesEnabled
        ? supabase.rpc("my_friend_invite", { p_studio_id: ctx.studioId })
        : Promise.resolve({ data: null }),
      // Decision 78: an exclusive intro offer only shows inside the window.
      supabase.from("studio_settings").select("intro_offer_plan_id, intro_offer_exclusive")
        .eq("studio_id", ctx.studioId).maybeSingle(),
      supabase.rpc("intro_window", { p_member_id: ctx.memberId }),
      // Decision 106 polish: the member's own credit, split by source, so the
      // checkout line can read "gift credit" or "reservation credit" by name.
      // member_credits_self_read scopes this to the signed-in member.
      supabase.from("member_credits").select("reason, amount_cents, used_cents")
        .eq("member_id", ctx.memberId).is("voided_at", null),
      // Decision 117: every plan priced now, one call.
      planPrices(supabase, ctx.studioId),
      // Decision 131: whether a recurring plan offers "Save this method".
      supabase.rpc("my_auto_renew", { p_studio_id: ctx.studioId }),
      // Decision 142: a live first class offer, applied to the plans it covers.
      supabase.rpc("my_first_class_offer", { p_studio_id: ctx.studioId }),
    ]);

  if (!occ || occ.status !== "scheduled") notFound();

  // Which source(s) make up the member's credit. Gift is consumed first (103f),
  // but the label only reflects which balances exist: gift only, reservation
  // only, or both.
  const creditRows = (credits ?? []) as { reason: string; amount_cents: number; used_cents: number }[];
  const giftCents = creditRows.filter((c) => c.reason === "gift_credit").reduce((s, c) => s + (c.amount_cents - c.used_cents), 0);
  const reservationCents = creditRows.filter((c) => c.reason !== "gift_credit").reduce((s, c) => s + (c.amount_cents - c.used_cents), 0);
  const creditSource: "gift" | "reservation" | "both" | undefined =
    giftCents > 0 && reservationCents > 0 ? "both"
    : giftCents > 0 ? "gift"
    : reservationCents > 0 ? "reservation"
    : undefined;

  const covered = covers === true;
  const introActive = ((introWin as { active?: boolean } | null)?.active) === true;
  const hideExclusiveIntro = !!introCfg?.intro_offer_exclusive && !!introCfg?.intro_offer_plan_id && !introActive;

  // Decision 88 order: drop-in first (preselected), then the intro offer when
  // eligible, then packs, then memberships. Group plans are not a single-seat
  // purchase and are excluded; Decision 88 (d): so are private packs.
  // Decision 132: a plan outside its sale window is not offered.
  const ordered = checkoutPlanOrder((catalogue ?? []).filter((p) => isOnSale(p)), {
    trialUsed: settings.trialUsed,
    introPlanId: introCfg?.intro_offer_plan_id ?? null,
    hideExclusiveIntro,
  });
  const saveOption = (autoRenew as { checkout_save?: boolean } | null)?.checkout_save === true;
  const plans: CheckoutPlanRow[] = ordered.map((p) => {
    const pp = withPrice(p, prices);
    return {
      id: p.id, type: p.type, name: p.name,
      price_cents: pp.price_cents, list_cents: pp.list_cents, promo: pp.promo, currency: p.currency,
      help: planHelpLine(p, { autoRenew: saveOption }),
      billing_interval: p.billing_interval ?? null,
    };
  });

  const instructor = (occ as { instructors: { display_name: string } | null }).instructors;
  const instructorFirst = instructor?.display_name?.split(" ")[0] ?? null;
  // Decision 139: no coach yet in a month opened early reads "Coach to be announced".
  let coachTba = false;
  if (!instructor) {
    const { data: tba } = await supabase.rpc("class_open_without_coach", {
      p_studio_id: ctx.studioId, p_starts_at: occ.starts_at,
      p_booked_count: (occ as { booked_count?: number | null }).booked_count ?? 0,
    });
    coachTba = tba === true;
  }
  const whenLabel = `${fmtDayLong(occ.starts_at, ctx.timeZone)} · ${fmtTime(occ.starts_at, ctx.timeZone, ctx.timeFormat)}${occ.ends_at ? `–${fmtTime(occ.ends_at, ctx.timeZone, ctx.timeFormat)}` : ""}`;

  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl}
                 studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}>
      <Link href={`/class/${occId}`} className="m-sub m-press mb-3 inline-flex items-center gap-1 text-ink-2">
        <Icon name="chevron-left" size={16} /> Class
      </Link>
      <h1 className="m-title mb-4 text-ink">Checkout</h1>

      <CheckoutBody
        occId={occId}
        className={occ.name}
        whenLabel={whenLabel}
        instructorFirst={instructorFirst}
        coachTba={coachTba}
        costLine={covered ? "Included" : "1 credit"}
        covered={covered}
        plans={plans}
        friendInvite={(friendInvite ?? null) as FriendInvite | null}
        deskPayAvailable={ctx.bootstrap?.desk_pay_available ?? true}
        payeeNoticeName={settings.payeeNoticeName}
        studioName={studioName}
        creditCents={settings.reservationCreditCents}
        creditSource={creditSource}
        saveOption={saveOption}
        providerConnected={settings.xenditEnabled}
        offer={(offerRaw ?? null) as unknown as LiveOffer | null}
      />
    </MemberShell>
  );
}
