import { offerCodeFor, offersIn, isWrappedCode, wrappedOfferNote, type LiveOffer } from "@/lib/offer-code";
import { accentSolid } from "@/lib/accent-pair";
import { isOnSale } from "@/lib/plan-sale";
import { SOLD_OUT_CHIP, SOLD_OUT_SENTENCE } from "@/lib/plan-sold";
import Link from "next/link";
import { memberScreen, membershipState } from "@/lib/member";
import { PlanRows } from "@/components/member/classes-tile";
import { studioToday } from "@/lib/tz";
import MemberShell from "@/components/member/shell";
import { Icon } from "@/components/member/icons";
import { formatMoney, isOnlineBuyable } from "@/lib/plans";
import { hideUsedIntro } from "@/lib/intro-offer";
import { planPrices } from "@/lib/plan-prices";
import { withPrice } from "@/lib/promo";
import { PriceAmount, PromoTagChip } from "@/components/price-tag";
import { payeeNoticeLine } from "@/lib/payee-notice";
import CreditApplied from "@/components/member/credit-applied";
import { sortPlans } from "@/lib/plan-order";
import { dayMonthParts, addDays, dayStart } from "@/lib/time";
import { safeNext } from "@/lib/auth-redirect";
import BuyPlan from "./buy";
import AutoRenewControl from "@/components/member/auto-renew-control";
import type { MyAutoRenew } from "@/lib/auto-renew";
import PlanChange, { KeepPlan, FreezeControls, type PlanChangeOptions, type SwitchPlan } from "@/components/member/plan-change";
import { endsAsAskedLine, frozenLine, shortDay, longDay } from "@/lib/plan-change";

export const dynamic = "force-dynamic";

export default async function Plan({ searchParams }: { searchParams: { return?: string } }) {
  // Decision 73b: a "Pay now" from an unpaid booking lands here with ?return set
  // to the class. Buying ANY plan settles that held booking on activation, so
  // the return is threaded to every buy link and named in a banner. safeNext
  // keeps it a relative path — no open redirect; "/" is treated as no return.
  const rawReturn = searchParams?.return;
  const settleReturn = rawReturn && safeNext(String(rawReturn)) !== "/"
    ? safeNext(String(rawReturn)) : null;
  const { ctx, supabase, studioName, logoUrl, preset, accent, settings, openOffers, memberName, avatarUrl } =
    await memberScreen();

  const from = dayStart(new Date(), ctx.timeZone, 0);
  const to = addDays(from, 30);
  // guest_passes_enabled arrives with the member (bootstrap). This batch is the
  // reads that actually need a query. Speed pass (1 Nov): membershipState joins
  // the batch — it depended on nothing in it and was a needless extra wave,
  // exactly as /account already folds it in.
  const guestEnabled = settings.guestPassesEnabled;
  const [{ live, recurring, breakdown }, { count: planCount }, { count: activeGuests }, { data: peak }, { data: freeElig }, { data: catalogue }, { data: seats }, { data: unbookedGroupRes }, { data: introCfg }, { data: introWin }, prices, { data: privateTypes }, { data: changeRaw }, { data: arRaw }, { data: offerRaw }] =
    await Promise.all([
      membershipState(supabase, ctx.memberId, studioToday(ctx.timeZone)),
      // Every plan ever held (any status), for the "you have had N plans" line.
      supabase.from("memberships").select("id", { count: "exact", head: true })
        .eq("member_id", ctx.memberId),
      guestEnabled
        ? supabase.from("guest_passes").select("id", { count: "exact", head: true })
            .eq("host_member_id", ctx.memberId).in("status", ["invited", "confirmed"])
        : Promise.resolve({ count: 0 }),
      supabase.rpc("member_peak_slots", { p_studio_id: ctx.studioId, p_from: from.toISOString(), p_to: to.toISOString() }),
      // Decision 30: a first-timer owed a free class sees why to book before buying.
      supabase.rpc("free_first_eligibility", { p_studio_id: ctx.studioId, p_member_id: ctx.memberId }),
      // The studio's public plans, so "the plans are here" leads somewhere. RLS
      // (plans_member_read) already limits this to this studio's visibility=
      // 'public' plans — Permissions §9. Purchase is at the desk (Decision 16).
      supabase.from("membership_plans")
        .select("id, name, description, type, price_cents, currency, credits, credits_per_period, validity_days, billing_interval, billing_interval_count, group_size, featured, badge, private_pack, private_session_type_id, sale_starts_at, sale_ends_at")
        .eq("visibility", "public").eq("status", "active").order("featured", { ascending: false }).order("sort_order"),
      // Decision 24: which public plans are full. A row only for a capped plan
      // at a seat-caps studio; absent means uncapped or the switch is off.
      supabase.rpc("plan_seats", { p_studio_id: ctx.studioId }),
      // Decision 76: a group this member has bought but not yet booked into a
      // class. If any, the catalogue hides group plans and points them at it.
      supabase.from("group_purchases")
        .select("id, membership_plans(name), group_size")
        .eq("host_member_id", ctx.memberId).eq("status", "unbooked")
        .order("created_at", { ascending: false }).limit(1).maybeSingle(),
      // Decision 78: an exclusive intro offer is only shown inside the window.
      supabase.from("studio_settings").select("intro_offer_plan_id, intro_offer_exclusive")
        .eq("studio_id", ctx.studioId).maybeSingle(),
      supabase.rpc("intro_window", { p_member_id: ctx.memberId }),
      // Decision 117: every plan priced now, one call.
      planPrices(supabase, ctx.studioId),
      // Decision 116(d): the studio's own session type names, for the private
      // section (members read them through the member-callable reader).
      supabase.rpc("private_session_types_for", { p_studio_id: ctx.studioId }),
      // Decision 124: what the change, cancel and freeze controls need.
      supabase.rpc("member_plan_change_options", { p_member_id: ctx.memberId }),
      // Decision 131: the saved method and each recurring plan's auto-renew.
      supabase.rpc("my_auto_renew", { p_studio_id: ctx.studioId }),
      // Decision 142: a live first class offer, applied to the plans it covers.
      supabase.rpc("my_first_class_offer", { p_studio_id: ctx.studioId }),
    ]);
  // Decision 152 (8): the same reader returns a live Wrapped offer; with two
  // offers the database names the better code for each plan.
  const offer = (offerRaw ?? null) as unknown as LiveOffer | null;
  const offerFor = (planId: string | null | undefined) => offerCodeFor(offer, planId);
  const wrappedOffer = (planId: string | null | undefined) => isWrappedCode(offer, offerFor(planId));
  const ar = (arRaw ?? null) as unknown as MyAutoRenew | null;
  const arOn = !!ar?.enabled;
  const arMs = arOn && recurring ? ar!.memberships.find((m) => m.id === recurring.id) ?? null : null;
  // Decision 131: a plan renewing automatically and not failing needs no
  // "Renew for another month" prompt; while failing it is the Pay now.
  const autoRenewing = !!arMs && arMs.auto_renew && !!ar!.method && !arMs.failing && !arMs.blocked;
  const saveOption = !!ar?.checkout_save;
  // Decision 66: a recurring membership can be renewed by hand online in its
  // last week, or while past-due inside Decision 4's grace (past_due IS the
  // in-grace state — the existing handling cancels it at grace end). Computed
  // after the batch now that membershipState rides in it.
  const multiPlan = breakdown.rows.length > 1;
  // Decision 122: keyed on the live RECURRING membership, never on whichever
  // plan is newest (a pack bought after it must not hide the renew prompt).
  // Decision 124: the member's own plan change state for the recurring plan.
  type ChangeOpts = PlanChangeOptions & {
    eligible: boolean; status: string; price_cents: number; currency: string;
    cancel_at_period_end: boolean; switch_to_plan_id: string | null; switch_plan_name: string | null;
    rescue_free_class_pending: boolean;
    freeze: PlanChangeOptions["freeze"] & { start: string | null; return: string | null; running: boolean; scheduled: boolean; by_member: boolean };
    ended_switch?: { plan_id: string; plan_name: string; ended_on: string } | null;
  };
  const change = (changeRaw ?? null) as unknown as ChangeOpts | null;
  const changeOn = !!change?.eligible && !!recurring && change.membership_id === recurring.id;
  const cancelling = changeOn && change!.cancel_at_period_end;
  const switching = changeOn && !!change!.switch_to_plan_id;
  const frozenNow = changeOn && !!change!.freeze.running;
  const freezeScheduled = changeOn && !!change!.freeze.scheduled && !!change!.freeze.by_member;
  const todayIso = studioToday(ctx.timeZone);
  const renewable =
    !!recurring && !cancelling && !switching && !frozenNow && !autoRenewing &&
    settings.xenditEnabled &&
    (recurring.status === "past_due" ||
      (!!recurring.renews_on &&
        new Date(recurring.renews_on + "T00:00:00") <= new Date(Date.now() + 7 * 864e5)));

  // Hide the exclusive intro plan from anyone not inside their intro window; the
  // DB (xendit_begin_purchase) refuses it too, so this is presentation only.
  const introActive = ((introWin as { active?: boolean } | null)?.active) === true;
  const hideExclusivePlan = !!introCfg?.intro_offer_exclusive && !!introCfg?.intro_offer_plan_id && !introActive;
  // Decision 132: a plan outside its sale window is not offered.
  // Decision 88 (g): once the member has had the intro offer, the trial plans
  // are left out (no sentence in their place).
  const shownCatalogue = hideUsedIntro((catalogue ?? []).filter((p) => isOnSale(p)).filter(
    (p) => !(hideExclusivePlan && p.id === introCfg!.intro_offer_plan_id)), settings.trialUsed);
  const unbookedGroup = (unbookedGroupRes as unknown as {
    id: string; group_size: number; membership_plans: { name: string } | null } | null);
  const seatOf = new Map((seats ?? []).map((s) => [s.plan_id, s]));
  // Decision 24 (a): a plan capped by the number ever sold.
  const { data: soldStates } = await supabase.rpc("plan_sold_states", { p_studio_id: ctx.studioId });
  const soldOutIds = new Set((soldStates ?? []).filter((x) => x.sold_out).map((x) => x.plan_id));
  const freeFirstEligible = (freeElig as { ok?: boolean } | null)?.ok === true;
  const peakLine = (peak ?? []).find((r) => r.is_peak && r.remaining !== null);

  // Decision 124: the plans a member may switch to (recurring and packs, the
  // 88 (d) list), priced now; codes apply when they pay.
  const switchPlans: SwitchPlan[] = changeOn ? shownCatalogue
    .filter((p) => (p.type === "recurring" || p.type === "class_pack") && !p.private_pack && p.id !== recurring!.plan_id)
    .map((p) => {
      const pp = withPrice(p, prices);
      const line = p.type === "recurring"
        ? (p.credits_per_period == null ? "Unlimited classes" : `${p.credits_per_period} classes, use within the ${p.billing_interval ?? "period"}`)
        : [p.credits != null ? `${p.credits} classes` : null, p.validity_days ? `use within ${p.validity_days} days` : null].filter(Boolean).join(", ");
      return { id: p.id, name: p.name, line: line || "Class pack", price: formatMoney(pp.price_cents, p.currency) };
    }) : [];
  const changePrice = changeOn ? formatMoney(change!.price_cents, change!.currency) : "";

  type CatPlan = NonNullable<typeof catalogue>[number];
  const renderPlan = (p: CatPlan) => {
              // Decision 76: while this member holds an unbooked group, hide
              // group plans from the catalogue — the banner above sends them to
              // book the one they already have rather than buy another.
              if (p.type === "group" && unbookedGroup) return null;
              // Decision 24: a full capped plan either hides from members
              // ('hide') or shows as full, sellable at the desk only
              // ('staff_only'). The renewal of a plan you already hold is a
              // separate control at the top and is never cap-gated.
              const seat = seatOf.get(p.id);
              const full = !!seat?.is_full;
              if (full && seat?.on_limit_reached === "hide") return null;
              const pp = withPrice(p, prices);
              const includes = p.type === "group"
                ? [`${p.group_size ?? 2} people`, "one class together"]
                : p.type === "class_pack"
                ? [p.credits != null ? (p.private_pack ? `${p.credits} session${p.credits === 1 ? "" : "s"}` : `${p.credits} classes`) : null,
                   p.validity_days ? `use within ${p.validity_days} days` : null]
                : p.type === "drop_in"
                ? ["Single class"]
                : p.type === "trial"
                ? [`${p.credits ?? 1} class${(p.credits ?? 1) === 1 ? "" : "es"}`,
                   p.validity_days ? `use within ${p.validity_days} days` : null]
                // Decision 66: recurring is sold one period at a time online —
                // say the per-period allowance and that there is no auto-charge.
                : [p.credits_per_period == null ? "Unlimited classes" : `${p.credits_per_period} classes each period`,
                   // Decision 131: renews by itself once a method is saved.
                   arOn ? `renews each ${p.billing_interval ?? "period"}` : `one ${p.billing_interval ?? "period"}, renew by hand`];
              return (
                // Decision 74: a featured plan is highlighted with an accent
                // border and its badge chip.
                <li key={p.id} id={`plan-${p.id}`} className="m-card scroll-mt-20 p-4"
                    style={p.featured ? { border: "1.5px solid var(--accent-solid)" } : undefined}>
                  {p.featured && p.badge && (
                    <span className="mb-2 inline-block rounded-full px-2 py-0.5 text-[11px] font-semibold leading-4 text-ink"
                          style={{ background: "var(--accent-chip)" }}>{p.badge}</span>
                  )}
                  <div className="flex items-baseline justify-between gap-3">
                    <h3 className="text-[16px] font-semibold leading-5 text-ink">
                      {p.name}
                      {soldOutIds.has(p.id) && (
                        <span className="ml-2 inline-block rounded-full border border-line px-2 py-0.5 align-middle text-[11px] font-semibold leading-4 text-ink-2">{SOLD_OUT_CHIP}</span>
                      )}
                    </h3>
                    <PriceAmount priceCents={pp.price_cents} listCents={pp.list_cents} currency={p.currency}
                                 promo={pp.promo} className="shrink-0 text-[16px] font-semibold text-ink" />
                  </div>
                  {pp.promo && <PromoTagChip promo={pp.promo} className="mt-1.5" />}
                  {p.description && <p className="m-sub mt-1 text-ink-2">{p.description}</p>}
                  <p className="m-sub mt-1 text-ink-3">{includes.filter(Boolean).join(" · ")}</p>
                  <CreditApplied creditCents={settings.reservationCreditCents} priceCents={pp.price_cents} currency={p.currency} showNet />
                  {/* Decision 40/66: buy online when the studio has Xendit — a
                      pack, drop-in, trial, or a recurring plan one period at a
                      time (renew by hand). Decision 88 (g): a used trial never
                      reaches here (hideUsedIntro above). */}
                  {settings.xenditEnabled && isOnlineBuyable(p.type) && (
                    soldOutIds.has(p.id) ? (
                      <p className="m-sub mt-3 rounded-xl border-l-2 border-coral bg-coral-tint px-3 py-2 text-ink">
                        {SOLD_OUT_SENTENCE}
                      </p>
                    ) : full ? (
                      <p className="m-sub mt-3 rounded-xl border-l-2 border-coral bg-coral-tint px-3 py-2 text-ink">
                        This plan is full. Ask the studio.
                      </p>
                    ) : (
                      <div className="mt-3 flex justify-end"><BuyPlan planId={p.id} returnTo={settleReturn} saveOption={saveOption && p.type === "recurring"} offerCode={offerFor(p.id)} keepBetter={wrappedOffer(p.id)} offerNote={wrappedOfferNote(offer, offerFor(p.id), p)} /></div>
                    )
                  )}
                </li>
              );
  };
  // Decision 116(d): private packs, grouped by the studio's own session type
  // names (Reform: Private 1:1, Duo, Trio), each in the studio's type order.
  const typeById = new Map(((privateTypes ?? []) as { id: string; name: string; people: number }[])
    .map((t) => [t.id, t]));
  const privatePlans = sortPlans(shownCatalogue.filter((p) => p.private_pack));
  const privateGroups = new Map<string, { name: string; people: number; plans: CatPlan[] }>();
  for (const p of privatePlans) {
    const t = typeById.get(p.private_session_type_id ?? "");
    const key = p.private_session_type_id ?? "none";
    const g = privateGroups.get(key) ?? { name: t?.name ?? "Private sessions", people: t?.people ?? 1, plans: [] };
    g.plans.push(p); privateGroups.set(key, g);
  }
  const privateGroupList = [...privateGroups.values()].sort((a, b) => a.people - b.people);

  const d = (iso: string) => {
    const { day, month } = dayMonthParts(iso, ctx.timeZone);
    return <><span className="num">{day}</span> {month}</>;
  };
  const dateUTC = (iso: string) => new Intl.DateTimeFormat("en-GB",
    { weekday: "long", day: "numeric", month: "long", timeZone: "UTC" }).format(new Date(`${iso}T00:00:00Z`));

  // Decision 67(b): the Xendit payee notice, shown once under the title, above
  // the plans (this page can send a member to Xendit to buy). Blank = no line.
  const payeeLine = payeeNoticeLine(studioName, settings.payeeNoticeName);
  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl}
                 studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}>
      <Link href="/account" className="m-sub m-press mb-3 inline-flex items-center gap-1 text-ink-2">
        <Icon name="chevron-left" size={16} /> Account
      </Link>
      <h1 className="m-title mb-4 text-ink">Your plan</h1>

      {payeeLine && <p className="m-sub mb-4 text-ink-3">{payeeLine}</p>}

      {/* Decision 142: the come back offer after a first class, already applied. */}
      {offersIn(offer).map((o) => (
        <div key={o.code} className="m-card mb-3 p-4" style={{ background: "var(--accent-chip)" }}
             data-testid={o.source === "wrapped" ? "wrapped-offer" : "first-class-offer"}>
          <p className="text-[15px] font-medium leading-5 text-ink">
            {o.source === "wrapped" ? "Your Wrapped offer" : "Thank you for your first class"}
          </p>
          <p className="m-sub mt-1 text-ink-2">
            {(o.offer_line ?? "").charAt(0).toUpperCase() + (o.offer_line ?? "").slice(1)}, until {o.ends_label}. It is already applied below.
          </p>
        </div>
      ))}

      {/* Decision 73b: when sent here from an unpaid booking, say what any
          purchase does for it. */}
      {settleReturn && (
        <div className="m-card mb-3 p-4" style={{ background: "var(--accent-chip)" }}>
          <p className="text-[15px] font-medium leading-5 text-ink">Buying any plan pays for your held class</p>
          <p className="m-sub mt-1 text-ink-2">
            Pick a plan below. The class you booked is settled as soon as the payment goes through.
          </p>
        </div>
      )}

      {/* Decision 76: an unbooked group to pick a class for. */}
      {unbookedGroup && (
        <Link href={`/group/${unbookedGroup.id}`} className="m-card m-press mb-3 flex items-center justify-between gap-3 p-4"
              style={{ background: "var(--accent-chip)" }}>
          <span>
            <span className="block text-[15px] font-semibold leading-5 text-ink">You have a group to book</span>
            <span className="m-sub text-ink-2">
              {unbookedGroup.membership_plans?.name ?? "Your group"} · pick a class for all <span className="num">{unbookedGroup.group_size}</span> of you.
            </span>
          </span>
          <Icon name="chevron-right" size={18} />
        </Link>
      )}

      {freeFirstEligible && (
        <div className="m-card mb-3 p-4">
          <p className="text-[15px] font-semibold leading-5 text-ink">Your first class is on us</p>
          <p className="m-sub mt-1 text-ink-2">
            Try a class free before you pick a plan. No card needed.{" "}
            <Link href="/book" className="text-lime-text underline underline-offset-4">Book your free class</Link>.
          </p>
        </div>
      )}
      {/* Decision 124 (5): the old plan ended on the switch date; the new one is ready to pay. */}
      {change?.ended_switch && (
        <div className="m-card mb-3 p-4" style={{ background: "var(--accent-chip)" }} data-testid="switch-ready">
          <p className="text-[15px] font-semibold leading-5 text-ink">Your {change.ended_switch.plan_name} is ready</p>
          <p className="m-sub mt-1 text-ink-2">Your old plan ended on {shortDay(change.ended_switch.ended_on, todayIso)}, as you asked. Pay for your new plan to start it.</p>
          {settings.xenditEnabled && (
            <div className="mt-3 flex justify-end"><BuyPlan planId={change.ended_switch.plan_id} returnTo={settleReturn} saveOption={saveOption} offerCode={offerFor(change.ended_switch.plan_id)} /></div>
          )}
        </div>
      )}
      {!live ? (
        <div className="m-card p-5 text-center">
          <p className="m-body text-ink">No plan yet.</p>
          <p className="m-sub mt-1 text-ink-2">
            The studio can set you up with one at the desk.{" "}
            <Link href="/book" className="text-lime-text underline underline-offset-4">See what&rsquo;s on</Link>.
          </p>
        </div>
      ) : (
        <section className="m-card p-4">
          {/* Decision 122: with more than one live plan the card is about all
              of them; the rows below name each one. */}
          {multiPlan ? (
            <h2 className="m-head text-[24px] leading-8 text-ink">Your plans</h2>
          ) : (
            <>
              <h2 className="m-head text-[24px] leading-8 text-ink">{live.membership_plans?.name}</h2>
              <p className="m-sub mt-1 text-ink-2">
                {/* Decision 61: a complimentary membership shows no price. */}
                {live.complimentary
                  ? <>Complimentary</>
                  : <span className="num">{formatMoney(live.price_cents, live.currency)}</span>}
                {live.status !== "active" && <> · {live.status.replace("_", " ")}</>}
              </p>
            </>
          )}

          {/* Decision 122: classes across EVERY live plan, in the order bookings
              use them, with the one used first marked. */}
          <div className="mt-4 border-t border-line pt-3" data-testid="plan-breakdown">
            <p className="m-micro text-ink-3">Your classes</p>
            <p className="num text-[30px] leading-9 text-ink">{breakdown.totalLabel}</p>
            <PlanRows rows={breakdown.rows} />
          </div>

          {(!multiPlan || recurring) && (
          <div className="mt-4 border-t border-line pt-3">
            {live.status === "past_due" && arMs?.blocked ? (
              /* Decision 131: the auto-renew control below says why and offers Retry. */
              null
            ) : live.status === "past_due" ? (
              <p className="m-sub text-ink">Your membership was due for renewal{live.renews_on && <> on {d(live.renews_on)}</>}. You can still book for now. Have a word with the studio.</p>
            ) : frozenNow && change!.freeze.return ? (
              /* Decision 124 (3c): while frozen. */
              <div data-testid="frozen-state">
                <p className="m-sub text-ink">{frozenLine(change!.freeze.return)}</p>
                <p className="m-sub mt-1 text-ink-2">
                  Next renewal: {longDay(change!.renews_on)}, <span className="num">{changePrice}</span>. Nothing is charged before then.
                </p>
                <FreezeControls membershipId={change!.membership_id} start={change!.freeze.start!} ret={change!.freeze.return}
                                maxDays={change!.freeze.max_days} today={todayIso} scheduled={false} />
                <p className="m-micro mt-2 text-ink-3">We&rsquo;ll email you 3 days before you&rsquo;re back.</p>
              </div>
            ) : cancelling ? (
              /* Decision 124 (6): after cancelling. The line keys on the
                 member's own request, never on auto_renew (Decision 66 makes
                 auto_renew false on every online purchase). */
              <div data-testid="cancelling-state">
                <p className="m-sub text-ink">{endsAsAskedLine(change!.renews_on, todayIso)}</p>
                <KeepPlan membershipId={change!.membership_id} action="undo_cancel" />
                <div className="mt-3">
                  <p className="m-micro text-ink-3">Switching to</p>
                  <p className="m-sub text-ink-2">Nothing chosen yet.{" "}
                    <PlanChange opts={change!} price={changePrice} plans={switchPlans} startAt="switch" label="Pick a plan" />
                  </p>
                </div>
              </div>
            ) : switching ? (
              <div data-testid="switching-state">
                <p className="m-sub text-ink">
                  Switching to {change!.switch_plan_name} on {shortDay(change!.renews_on, todayIso)}, when your {live.membership_plans?.name} ends. You pay for it then.
                </p>
                {/* Decision 124 (5): the renew prompt offers the new plan, from the day it starts. */}
                {settings.xenditEnabled && change!.switch_to_plan_id && todayIso >= change!.renews_on && (
                  <div className="mt-3 flex justify-end"><BuyPlan planId={change!.switch_to_plan_id} returnTo={settleReturn} saveOption={saveOption} /></div>
                )}
                <KeepPlan membershipId={change!.membership_id} action="undo_switch" />
              </div>
            ) : live.renews_on ? (
              // Decision 122 (a): "Renews {date}" shows once, on the plan's row in
              // the breakdown above; only the freeze and extra-class lines stay.
              (freezeScheduled && change!.freeze.start && change!.freeze.return) || (changeOn && change!.rescue_free_class_pending) ? (
                <p className="m-sub text-ink-2">
                  {freezeScheduled && change!.freeze.start && change!.freeze.return && (
                    <>Frozen from {shortDay(change!.freeze.start, todayIso)}, back on {shortDay(change!.freeze.return, todayIso)}. </>
                  )}
                  {changeOn && change!.rescue_free_class_pending && <>One extra class is added when it renews.</>}
                </p>
              ) : null
            ) : live.expires_on ? (
              <p className="m-sub text-ink-2">Runs until {d(live.expires_on)}.</p>
            ) : <p className="m-sub text-ink-2">No end date.</p>}

            {/* Decision 66: renewing is the member's action. When the studio
                takes online payments and the recurring membership is in its last
                week (or already past-due, inside grace), offer the one-time
                checkout — a success extends this membership by one period. */}
            {renewable && (
              <div className="mt-3 flex items-center justify-between gap-3">
                <div className="min-w-0">
                  <p className="m-sub text-ink">
                    Your {recurring!.membership_plans?.name} ends {recurring!.renews_on && d(recurring!.renews_on)}. Renew for another {recurring!.membership_plans?.billing_interval ?? "period"}.
                  </p>
                  {/* Decision 117(a): the price this renewal will charge (the sale
                      price while a promotion runs, else the list price). */}
                  {(() => {
                    const rp = prices.get(recurring!.plan_id);
                    if (!rp) return null;
                    return (
                      <p className="m-sub mt-1 text-ink">
                        You will pay <PriceAmount priceCents={rp.price_cents} listCents={rp.list_cents}
                          currency={rp.currency} promo={rp} className="font-semibold" />
                        {rp.promotion_id && <PromoTagChip promo={rp} className="ml-1.5 align-middle" />}
                      </p>
                    );
                  })()}
                </div>
                <BuyPlan planId={recurring!.plan_id} returnTo={settleReturn} saveOption={saveOption} />
              </div>
            )}
            {/* Decision 131: the Auto-renew switch, and Retry while charges fail. */}
            {arMs && !live.complimentary && (
              <AutoRenewControl ms={arMs} method={ar!.method}
                                amount={arMs.amount_cents != null ? formatMoney(arMs.amount_cents, arMs.currency) : ""} />
            )}
            {freezeScheduled && change!.freeze.start && change!.freeze.return && (
              <FreezeControls membershipId={change!.membership_id} start={change!.freeze.start} ret={change!.freeze.return}
                              maxDays={change!.freeze.max_days} today={todayIso} scheduled />
            )}
            {/* Decision 124 (1): change or cancel, on the recurring plan's card. */}
            {changeOn && !cancelling && !switching && !frozenNow && !freezeScheduled && (
              <PlanChange opts={change!} price={changePrice} plans={switchPlans} />
            )}
          </div>
          )}

          {/* Peak — only when the studio runs peak allowances and this member has one. */}
          {peakLine && (
            <div className="mt-4 border-t border-line pt-3">
              <p className="m-micro text-ink-3">Peak classes this period</p>
              <p className="text-ink"><span className="num text-[20px] font-semibold">{peakLine.remaining}</span>
                <span className="m-sub text-ink-3"> of {peakLine.allowance} left</span></p>
              {peakLine.period_end && <p className="m-micro mt-1 text-ink-2">Resets {dateUTC(peakLine.period_end)}. Off-peak classes are unlimited.</p>}
            </div>
          )}

          {/* Guest — only when the studio lets members bring one. */}
          {guestEnabled && (
            <div className="mt-4 border-t border-line pt-3">
              <p className="m-micro text-ink-3">Guest pass</p>
              <p className="m-sub text-ink-2">
                {(activeGuests ?? 0) > 0
                  ? "Your guest is booked. You can bring another once they have come."
                  : "You can bring a guest. Their first class is free. Add them when you book a class."}
              </p>
            </div>
          )}
        </section>
      )}

      {(planCount ?? 0) > 1 && (
        <p className="m-micro mt-3 text-ink-3">
          You have had {planCount} plans with {studioName}. Older ones keep the price you paid at the time.
        </p>
      )}

      {/* The catalogue. Decision 16: no online checkout — the studio sells at the
          desk — but "the plans are here" has to actually show the plans and their
          prices, or the free-class conversion has nowhere to land. */}
      {shownCatalogue.some((p) => !p.private_pack) && (
        <section className="mt-8">
          <h2 className="section-label text-ink-2">{live ? "Other plans" : "Plans"}</h2>
          <ul className="mt-3 space-y-3">
            {/* Decision 74: featured first, then sort_order — the same pure rule
                the staff list and the node test use. */}
            {sortPlans(shownCatalogue.filter((p) => !p.private_pack)).map(renderPlan)}
          </ul>
          <div className="m-card mt-3 p-4">
            <p className="m-micro text-ink-3">How to buy</p>
            <p className="m-sub mt-1 whitespace-pre-line text-ink-2">
              {settings.howToBuy?.trim() || "Ask at the desk and we’ll set you up."}
            </p>
            {settings.studioContactEmail && (
              <p className="m-sub mt-1 text-ink-2">
                Or email{" "}
                <a href={`mailto:${settings.studioContactEmail}`}
                   className="text-lime-text underline underline-offset-4">
                  {settings.studioContactEmail}
                </a>.
              </p>
            )}
          </div>
        </section>
      )}

      {privateGroupList.length > 0 && (
        <section className="mt-8">
          <h2 className="section-label text-ink-2">Private sessions</h2>
          <p className="m-sub mt-1 text-ink-2">Book your session from the Book tab after buying.</p>
          {privateGroupList.map((g) => (
            <div key={g.name} className="mt-4">
              <h3 className="m-label mb-2 text-ink">{g.name}</h3>
              <ul className="space-y-3">{g.plans.map(renderPlan)}</ul>
            </div>
          ))}
        </section>
      )}

      {/* Decision 110(a): give a gift card — one line and a button to the gift
          page, which fills in this member as the buyer. Only when gift cards are on. */}
      {settings.giftEnabled && (
        <section className="mt-6">
          <h2 className="m-label mb-2 text-ink">Give a gift card</h2>
          <div className="m-card flex items-center justify-between gap-3 p-4">
            <p className="m-sub text-ink-2">Send a friend credit for {studioName}. It never expires.</p>
            <Link href="/gift?from=plans" className="m-press shrink-0 rounded-full px-4 py-2 text-[14px] font-semibold"
                  style={accentSolid()}>Give a gift</Link>
          </div>
        </section>
      )}
    </MemberShell>
  );
}
