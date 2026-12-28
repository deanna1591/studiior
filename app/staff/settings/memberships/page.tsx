import { friendSettingsCopy } from "@/lib/guest-settings";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { feeWaivedMembers } from "@/lib/fee-waived";
import { AppShell, Denied } from "@/components/ui";
import PayrollPanel from "../payroll";
import ConversionPanel from "../conversion";
import SeatCapsPanel from "../seat-caps";
import HowToBuyPanel from "../how-to-buy";
import PayeeNoticePanel from "../payee-notice";
import AutoRenewPanel from "../auto-renew";
import ConvertKeepPanel from "../convert-keep";
import FreeFirstPanel from "../free-first";
import GuestPassesPanel from "../guest-passes";
import ChallengesPanel from "../challenges";
import GiftCardsPanel from "../gift-cards";
import BestiePassPanel from "../bestie-pass";
import CreatorUpsellPanel from "../creator-upsell";
import PrivateSessionsPanel, { GiftCardImagePanel } from "../private-sessions";
import SettingsBack from "../back";
import FirstClassOfferPanel, { type FirstClassOfferSettings } from "../first-class-offer";
import SettingsSection from "@/components/staff/settings-section";
import SettingsSummaryRow from "@/components/staff/settings-summary";

export const dynamic = "force-dynamic";

/** Decision 71 — Memberships & payments group: instructor pay, conversion bonus,
 *  plan caps, how members buy, free first classes, guests, challenges; plans are
 *  standalone on the Plans screen. */
export default async function MembershipSettings() {
  const screen = await staffScreen("/settings");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isManagerUp(ctx.role)) return <AppShell {...shell} title="Memberships & payments"><Denied what="Studio settings" role={ctx.role} /></AppShell>;

  const today = new Date().toISOString().slice(0, 10);
  const [{ data: s }, { data: studio }, { data: period }, { count: capped }, { count: challengeCount }, { data: activePlans }, { data: tplOverrides }, { data: privTypes }, { data: coaches }, { data: fcoRaw }] = await Promise.all([
    supabase.from("studio_settings")
      .select("pay_period_mode, pay_period_second_day, pay_period_anchor, pay_settle_dow, pay_settle_offset_days, conversion_bonus_enabled, conversion_bonus_cents, conversion_window_days, seat_caps_enabled, how_to_buy, free_first_class_enabled, free_first_peak_allowed, free_first_core_only, free_first_seats_per_class, free_first_confirm_at, free_first_reservation_fee_cents, free_first_reservation_from, guest_passes_enabled, challenges_enabled, convert_sequence_enabled, keep_sequence_enabled, retention_tasks_enabled, intro_offer_plan_id, intro_offer_days, intro_offer_exclusive, retention_tasks_to, ai_drafts_enabled, studio_voice, convert_book_first_daily_cap, disabled_templates, payee_notice_name, auto_renew_enabled, gift_enabled, gift_presets, gift_min_cents, gift_apple_pay_verified, gift_card_image_path, bestie_enabled, bestie_starts_on, bestie_ends_on, bestie_price_pair_cents, bestie_price_group_cents, bestie_verify_until, bestie_schools, bestie_headsup_hour, private_sessions_enabled, private_lead_time_hours, private_buffer_minutes, private_replace_core_hours, creator_upsell_plan_id")
      .eq("studio_id", ctx.studioId).maybeSingle(),
    supabase.from("studios").select("currency").eq("id", ctx.studioId).maybeSingle(),
    supabase.from("pay_periods").select("starts_on, ends_on, status").lte("starts_on", today).gte("ends_on", today).maybeSingle(),
    supabase.from("membership_plans").select("id", { count: "exact", head: true }).eq("studio_id", ctx.studioId).not("max_active_members", "is", null),
    supabase.from("challenges").select("id", { count: "exact", head: true }).eq("studio_id", ctx.studioId).eq("audience", "member").limit(1),
    supabase.from("membership_plans").select("id, name").eq("studio_id", ctx.studioId).eq("status", "active").order("sort_order"),
    supabase.from("notification_templates_overrides").select("key").eq("studio_id", ctx.studioId),
    // Decision 116: private session types and the coaches who teach them.
    supabase.from("private_session_types").select("id, name, price_cents, people, duration_min, coach_pay_cents, active")
      .eq("studio_id", ctx.studioId).order("sort").order("people"),
    supabase.from("instructors").select("id, display_name, teaches_privates")
      .eq("studio_id", ctx.studioId).eq("status", "active").order("display_name"),
    // Decision 142: the first class offer.
    supabase.rpc("first_class_offer_settings", { p_studio_id: ctx.studioId }),
  ]);
  // Decision 103a, 105 (a) note: how many members have the reservation fee
  // waived, by the same rule as the Members list the link opens (no test
  // accounts, no creator-only, deleted or archived members). Only read when the
  // fee is on, the only time the line shows.
  const waivedCount = (s?.free_first_reservation_fee_cents ?? 0) > 0
    ? (await feeWaivedMembers(supabase, ctx.studioId)).length : 0;

  // Decision 131: counts for the automatic renewal switch (manager-up).
  const { data: arSumRaw } = await supabase.rpc("staff_auto_renew_summary", { p_studio_id: ctx.studioId });
  const arSummary = (arSumRaw ?? null) as { saved: number; on: number; failing: number } | null;

  const fmtDate = (iso: string) => new Intl.DateTimeFormat("en-GB", { weekday: "long", day: "numeric", month: "long", timeZone: "UTC" }).format(new Date(`${iso}T00:00:00Z`));
  const closeWord = period?.ends_on ? fmtDate(period.ends_on) : null;
  const settleDow = s?.pay_settle_dow ?? null;
  const settleOffset = s?.pay_settle_offset_days ?? null;
  let settleWord: string | null = null;
  if (period?.ends_on && settleOffset !== null) {
    const d = new Date(`${period.ends_on}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + settleOffset);
    settleWord = fmtDate(d.toISOString().slice(0, 10));
  } else if (period?.ends_on && settleDow !== null) {
    const end = new Date(`${period.ends_on}T00:00:00Z`);
    const start = new Date(end); start.setUTCDate(start.getUTCDate() + 1);
    const offset = (settleDow - start.getUTCDay() + 7) % 7;
    const settle = new Date(start); settle.setUTCDate(settle.getUTCDate() + offset);
    settleWord = fmtDate(settle.toISOString().slice(0, 10));
  }
  const currency = studio?.currency ?? "";
  // Decision 90 (c), Step 59a: the Bring a friend wording names the studio's fee.
  const friendCopy = friendSettingsCopy(s?.free_first_reservation_fee_cents ?? 0, currency);

  return (
    <AppShell {...shell} title="Memberships & payments">
      <SettingsBack />

      <SettingsSection id="pay-schedule" title="Instructor pay">
        <PayrollPanel mode={s?.pay_period_mode ?? "fortnightly"} secondDay={s?.pay_period_second_day ?? 16}
          settleDow={settleDow} settleOffset={settleOffset} anchor={s?.pay_period_anchor ?? null} />
        <p className="mt-4 max-w-xl text-[13px] leading-[20px] text-ink-2">
          {closeWord
            ? <>The current period closes on <span className="font-medium text-ink">{closeWord}</span>
                {settleWord && <>, and instructors are paid on <span className="font-medium text-ink">{settleWord}</span></>}.</>
            : <>The next period will be created when there is pay to record.</>}
          {" "}Studiior works out what is owed; it does not move money.
        </p>
      </SettingsSection>

      <SettingsSection id="conversion" title="Conversion bonus">
        <ConversionPanel enabled={s?.conversion_bonus_enabled ?? false}
          amountCents={s?.conversion_bonus_cents ?? 0} windowDays={s?.conversion_window_days ?? 30} currency={currency} />
      </SettingsSection>

      <SettingsSection id="seat-caps" title="Places on a plan">
        <SeatCapsPanel enabled={s?.seat_caps_enabled ?? false} capped={capped ?? 0} />
      </SettingsSection>

      <SettingsSection id="how-to-buy" title="How members buy">
        <HowToBuyPanel value={s?.how_to_buy ?? null} />
      </SettingsSection>

      <SettingsSection id="payee-notice" title="Checkout">
        <PayeeNoticePanel value={s?.payee_notice_name ?? null} />
      </SettingsSection>

      <SettingsSection id="auto-renew" title="Automatic renewal">
        <AutoRenewPanel enabled={s?.auto_renew_enabled ?? false}
          saved={arSummary?.saved ?? 0} onAuto={arSummary?.on ?? 0} failing={arSummary?.failing ?? 0} />
      </SettingsSection>

      <SettingsSection id="gift-cards" title="Gift cards">
        <GiftCardsPanel enabled={s?.gift_enabled ?? false}
          presetsMajor={((s?.gift_presets ?? [100000, 250000, 500000]) as number[]).map((c) => Math.round(c / 100))}
          minMajor={Math.round((s?.gift_min_cents ?? 50000) / 100)} currency={currency}
          applePayVerified={s?.gift_apple_pay_verified ?? false} />
        <GiftCardImagePanel imageUrl={s?.gift_card_image_path ?? null} />
      </SettingsSection>

      {/* Decision 151, build 1: Bestie Pass. Off by default. */}
      <SettingsSection id="bestie-pass" title="Bestie Pass">
        <BestiePassPanel enabled={s?.bestie_enabled ?? false}
          startsOn={s?.bestie_starts_on ?? null} endsOn={s?.bestie_ends_on ?? null}
          price2Major={Math.round((s?.bestie_price_pair_cents ?? 89000) / 100)}
          price3Major={Math.round((s?.bestie_price_group_cents ?? 45000) / 100)}
          verifyUntil={s?.bestie_verify_until ?? null} currency={currency}
          schools={s?.bestie_schools ?? []} headsupHour={s?.bestie_headsup_hour ?? 12} />
      </SettingsSection>

      {/* Decision 134 (f): the plan the creator page offers after a creator's class. */}
      <SettingsSection id="creators" title="Creators">
        <CreatorUpsellPanel planId={s?.creator_upsell_plan_id ?? null}
          introName={(activePlans ?? []).find((p) => p.id === s?.intro_offer_plan_id)?.name ?? null}
          plans={(activePlans ?? []).map((p) => ({ id: p.id as string, name: p.name as string }))} />
      </SettingsSection>

      <SettingsSection id="private-sessions" title="Private sessions">
        <PrivateSessionsPanel enabled={s?.private_sessions_enabled ?? false}
          leadHours={s?.private_lead_time_hours ?? 24} bufferMin={s?.private_buffer_minutes ?? 10}
          replaceCoreHours={s?.private_replace_core_hours ?? 48}
          types={(privTypes ?? []) as never} coaches={(coaches ?? []) as never} currency={currency} />
        <p className="mt-3 max-w-xl text-[13px] leading-[20px] text-ink-2">
          Private packs (for example 5 or 10 privates) are class pack plans marked as private packs on
          the Plans screen. A private pack is spent only at the private booking step, never on a group class.
        </p>
      </SettingsSection>

      <SettingsSection id="convert-keep" title="Convert and keep">
        <ConvertKeepPanel enabled={s?.convert_sequence_enabled ?? false} keepEnabled={s?.keep_sequence_enabled ?? false} tasksEnabled={s?.retention_tasks_enabled ?? false}
          planId={s?.intro_offer_plan_id ?? null} days={s?.intro_offer_days ?? 14}
          exclusive={s?.intro_offer_exclusive ?? false} tasksTo={s?.retention_tasks_to ?? "owner_manager"}
          aiDrafts={s?.ai_drafts_enabled ?? false} studioVoice={s?.studio_voice ?? null}
          bookFirstCap={s?.convert_book_first_daily_cap ?? 30}
          disabledTemplates={(s?.disabled_templates as string[] | null) ?? []}
          customisedTemplates={(tplOverrides ?? []).map((o) => o.key as string)}
          freeFirstEnabled={s?.free_first_class_enabled ?? false}
          plans={(activePlans ?? []).map((p) => ({ id: p.id as string, name: p.name as string }))} />
      </SettingsSection>

      <SettingsSection id="first-class-offer" title="First class offer">
        {fcoRaw ? <FirstClassOfferPanel s={fcoRaw as unknown as FirstClassOfferSettings} currency={currency} /> : null}
      </SettingsSection>

      <SettingsSection id="free-first" title="First class free">
        <FreeFirstPanel enabled={s?.free_first_class_enabled ?? false}
          peakAllowed={s?.free_first_peak_allowed ?? true} coreOnly={s?.free_first_core_only ?? false}
          seatsPerClass={s?.free_first_seats_per_class ?? null} confirmAt={s?.free_first_confirm_at ?? null}
          reservationFeeCents={s?.free_first_reservation_fee_cents ?? 0}
          reservationFrom={s?.free_first_reservation_from ?? null} currency={currency}
          waivedCount={waivedCount ?? 0} />
      </SettingsSection>

      <SettingsSection id="guest-passes" title={friendCopy.heading}>
        <GuestPassesPanel enabled={s?.guest_passes_enabled ?? false} copy={friendCopy} />
      </SettingsSection>

      <SettingsSection id="challenges" title="Challenges">
        <ChallengesPanel enabled={s?.challenges_enabled ?? false} hasChallenges={(challengeCount ?? 0) > 0} />
      </SettingsSection>

      <SettingsSection id="plans" title="Membership plans">
        <SettingsSummaryRow title="Membership plans"
          state="Create and edit the plans members buy — price, credits, limits and who can see them."
          href="/plans" cta="Open plans" />
      </SettingsSection>

      <SettingsSection id="promotions" title="Promotions">
        <SettingsSummaryRow title="Promotions"
          state="A percent off chosen packs, drop-ins and the intro offer, for a date range."
          href="/settings/promotions" cta="Open promotions" />
      </SettingsSection>
    </AppShell>
  );
}
