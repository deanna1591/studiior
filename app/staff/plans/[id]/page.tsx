import { notFound, redirect } from "next/navigation";
import { isoToLocalInput } from "@/lib/plan-sale";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, NavLink, Notice } from "@/components/ui";
import { formatMoney, isOnlineBuyable, type PlanType } from "@/lib/plans";
import PlanForm, { type PlanDraft } from "../plan-form";
import PlanLifecycle from "./lifecycle";
import WebsiteLink from "./website-link";
import { staffMemberOrigin } from "@/lib/member-urls-server";
import { buyUrl } from "@/lib/member-urls";

export const dynamic = "force-dynamic";

export default async function EditPlan({
  params, searchParams,
}: {
  params: { id: string };
  searchParams: { saved?: string };
}) {
  const screen = await staffScreen("/plans");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  // Decision 116(d): the studio's session types, for "Private pack for".
  const privateTypesP = supabase.from("private_session_types").select("id, name, people")
    .eq("studio_id", ctx.studioId).eq("active", true).order("people");
  if (!isManagerUp(ctx.role)) {
    return (
      <AppShell {...shell} title="Plans">
        <Denied what="Editing plans" role={ctx.role} />
      </AppShell>
    );
  }

  const { data: plan } = await supabase
    .from("membership_plans")
    .select("*")
    .eq("id", params.id)
    .maybeSingle();
  if (!plan) notFound();

  const [{ data: classTypes }, { count: liveCount }, { data: settings }, { data: seats }, { data: usesSeatCaps }, { data: studioRow }, { count: totalCount }, { data: roomRow }] =
    await Promise.all([
      supabase.from("class_types").select("id, name").eq("status", "active").order("name"),
      supabase
        .from("memberships")
        .select("id", { count: "exact", head: true })
        .eq("plan_id", params.id)
        .not("status", "in", "(cancelled,expired)"),
      supabase.from("studio_settings").select("peak_allowance_enabled, conversion_bonus_enabled")
        .eq("studio_id", ctx.studioId).maybeSingle(),
      // Decision 24: the seat count comes from plan_seats(), never from the
      // count above. The two happen to agree — "not cancelled and not expired"
      // is the same four statuses plan_seats_taken() counts — and that is
      // exactly why the capped screen must not rely on the coincidence.
      // plan_seats() answers nothing at all while the switch is off.
      supabase.rpc("plan_seats", { p_studio_id: ctx.studioId }),
      // 142: whether seat caps are on at all is one predicate.
      supabase.rpc("studio_uses_seat_caps", { p_studio_id: ctx.studioId }),
      // Decision 57: the studio slug, to build the member-host website buy link.
      supabase.from("studios").select("slug").eq("id", ctx.studioId).maybeSingle(),
      // Decision 57 follow-up: deletion is blocked by the FK on ANY membership
      // (any status), so the delete gate counts ALL, not just the live ones.
      supabase.from("memberships").select("id", { count: "exact", head: true }).eq("plan_id", params.id),
      // Decision 76: the largest room, the ceiling the group-size field offers.
      supabase.from("rooms").select("capacity").eq("studio_id", ctx.studioId)
        .order("capacity", { ascending: false }).limit(1).maybeSingle(),
    ]);

  const active = liveCount ?? 0;
  const seatCaps = usesSeatCaps ?? false;
  const peakHours = settings?.peak_allowance_enabled ?? false;
  const conversionOn = settings?.conversion_bonus_enabled ?? false;
  const taken = (seats ?? []).find((r) => r.plan_id === params.id)?.taken ?? null;

  const draft: PlanDraft = {
    id: plan.id,
    name: plan.name,
    description: plan.description,
    type: plan.type as PlanType,
    price_cents: plan.price_cents,
    visibility: plan.visibility,
    status: plan.status,
    signup_fee_cents: plan.signup_fee_cents,
    billing_interval: plan.billing_interval,
    billing_interval_count: plan.billing_interval_count,
    credits: plan.credits,
    credits_per_period: plan.credits_per_period,
    validity_days: plan.validity_days,
    commitment_months: plan.commitment_months,
    cancellation_notice_days: plan.cancellation_notice_days,
    freeze_allowed: plan.freeze_allowed,
    max_freeze_days: plan.max_freeze_days,
    rescue_offer: plan.rescue_offer,
    booking_window_days: plan.booking_window_days,
    max_bookings_per_day: plan.max_bookings_per_day,
    restrictions: (plan.restrictions as PlanDraft["restrictions"]) ?? null,
    counts_for_conversion: plan.counts_for_conversion ?? false,
    private_pack: plan.private_pack ?? false,
    private_session_type_id: (plan as { private_session_type_id?: string | null }).private_session_type_id ?? null,
    group_size: plan.group_size,
    group_book_within_days: plan.group_book_within_days,
    peak_allowance: plan.peak_allowance,
    peak_allowance_period: plan.peak_allowance_period,
    max_active_members: plan.max_active_members,
    max_sold: plan.max_sold ?? null,
    sale_starts_local: isoToLocalInput(plan.sale_starts_at, ctx.timeZone),
    sale_ends_local: isoToLocalInput(plan.sale_ends_at, ctx.timeZone),
    show_remaining_below: plan.show_remaining_below,
    on_limit_reached: plan.on_limit_reached,
  };

  return (
    <AppShell {...shell} title={plan.name}
              actions={<NavLink href="/plans">Back to plans</NavLink>}>
      <p className="mb-5 text-[13px] leading-[20px] text-ink-2">
        <span className="num text-ink">{formatMoney(plan.price_cents, plan.currency)}</span>
        {plan.status === "archived"
          ? " · archived, so nobody new can buy it"
          : " · on sale"}
      </p>
      {searchParams.saved && <Notice kind="ok">Saved.</Notice>}
      {/* Decision 57/66: the website buy link. Every online-buyable plan gets
          the link + Copy — a pack, drop-in, trial, or a recurring plan sold one
          period at a time (Decision 66). An archived plan gets no link. */}
      {plan.status === "active" && plan.visibility === "public" && isOnlineBuyable(plan.type) && studioRow?.slug && (
        <WebsiteLink url={buyUrl(await staffMemberOrigin(supabase, studioRow.slug), plan.id)} />
      )}
      <PlanForm privateTypes={((await privateTypesP).data ?? []) as { id: string; name: string; people: number }[]} draft={draft} classTypes={classTypes ?? []} currency={plan.currency}
                activeMemberships={active} mode="edit"
                seatCaps={seatCaps} taken={taken} peakHours={peakHours} conversionOn={conversionOn}
                maxRoomCapacity={roomRow?.capacity ?? 0} timeZone={ctx.timeZone} />
      <PlanLifecycle id={plan.id} status={plan.status} totalMemberships={totalCount ?? 0} />
    </AppShell>
  );
}
