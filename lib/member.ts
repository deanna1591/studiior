import { redirect } from "next/navigation";
import { headers } from "next/headers";
import { PATH_HEADER, SEARCH_HEADER } from "@/lib/tenant";
import { memberLoginTarget } from "@/lib/auth-redirect";
import { memberFeeCents } from "@/lib/reservation-route";
import { createClient } from "@/lib/supabase/server";
import { signAvatar } from "@/lib/avatars";
import { getMemberContext, currentUserId } from "@/lib/auth";
import { noMemberTarget } from "@/lib/app-area";
import { inShell, isCoachHere, currentSide } from "@/lib/app-area-server";
import type { PresetKey } from "@/lib/theme";
import { planBreakdown, type BreakdownRow, type LivePlanRow } from "@/lib/plan-breakdown";

/**
 * Everything a member screen needs before it draws: who they are, what their
 * studio is called, and the handful of settings the app is allowed to know.
 *
 * The settings come from studio_member_settings() rather than the table: RLS
 * is row-level, so a read policy on studio_settings would also hand over every
 * fee, the morning brief time and the onboarding state.
 */
export async function memberScreen(opts: { deferAvatar?: boolean } = {}) {
  const ctx = await getMemberContext();
  if (!ctx) {
    // Decision 41 amendment — distinguish "no session" from "signed in but no
    // member row for this studio". The latter is a confirmed-but-unattached
    // self-signup; sending them to /login loops (login succeeds, still no row).
    // Send them to /signup (the finish button attaches them); /login only when
    // there is genuinely no session.
    const uid = await currentUserId();
    // Decision 152, build 6d: carry the page they asked for, as the coach gate
    // does, so signing in lands on it (the Wrapped email link ends on /wrapped).
    // Home and every page that is not a member page give the plain login.
    if (!uid) redirect(memberLoginTarget(headers().get(PATH_HEADER), headers().get(SEARCH_HEADER)));
    // Decision 127 (b): inside the native shell a coach of this studio goes to the
    // coach side, never to /signup's "Almost there". On the web, /signup as before.
    const shell = inShell();
    redirect(noMemberTarget({ shell, coach: shell && (await isCoachHere()) }));
  }

  const supabase = createClient();
  const b = ctx.bootstrap;

  // Everything here arrived with the member, in the same request. It used to be
  // four more: studios, studio_member_settings, the waitlist-offer count and a
  // second read of the member row for their photo — none of which could start
  // until the member lookup returned, because they all needed the studio id.
  if (b?.billing_locked) redirect("/unavailable");

  // Decision 134 (g): two sides, one account. No page redirects a creator; the
  // page (and, on a shared page, the remembered side) decides which tab bar
  // draws. Only Home's cold start opens the creator side (app/member/page.tsx).
  const hasCreator = b?.has_creator ?? false;
  const side = currentSide(hasCreator);

  // The photograph is the one thing that still needs its own request, because
  // signing is a Storage call rather than a query. It no longer waits for a
  // batch to finish first — the path came back with the member.
  // Decision 126: a screen that has its own read to make can take the signing
  // as a promise and await it beside that read, in the same wave.
  const avatarUrlPromise = signAvatar(supabase, b?.avatar_path);
  const avatarUrl = opts.deferAvatar ? null : await avatarUrlPromise;

  const displayName = b?.preferred_name?.trim() || b?.first_name || "";

  return {
    ctx,
    supabase,
    studioName: b?.studio_name ?? ctx.studioName,
    logoUrl: b?.logo_url ?? null,
    preset: (b?.theme_preset ?? "warm") as PresetKey,
    accent: b?.accent_color ?? null,
    openOffers: b?.open_offers ?? 0,
    side,
    hasCreator,
    // Decision 134 (g): an open creator item (the cold start opens the creator side).
    creatorOpen: b?.creator_open ?? false,
    memberName: displayName,
    memberFullName: [b?.first_name, b?.last_name].filter(Boolean).join(" "),
    avatarUrl,
    avatarUrlPromise,
    // Decision 114 (a) (3): the news and offers question is still to be asked.
    askMarketing: b?.ask_marketing ?? false,
    settings: {
      checkinOpensBefore: b?.checkin_opens_minutes_before ?? 60,
      checkinClosesAfter: b?.checkin_closes_minutes_after ?? 30,
      cancellationCutoff: b?.cancellation_cutoff_minutes ?? 720,
      bookingCutoff: b?.booking_cutoff_minutes ?? 0,
      // Decision 36: the MEMBER's window, resolved server-side by
      // member_booking_window_days() (highest-priority plan window, else the
      // studio value). NEVER invent 30 here — a null means the studio has no
      // settings row at all (a provisioning bug), and the book page fails loudly
      // on it in dev rather than papering over it with a made-up horizon.
      bookingWindowDays: b?.booking_window_days ?? null,
      waitlistEnabled: b?.waitlist_enabled ?? true,
      guestPassesEnabled: b?.guest_passes_enabled ?? false,
      hasPaymentProvider: b?.has_payment_provider ?? false,
      xenditEnabled: b?.xendit_enabled ?? false,
      howToBuy: b?.how_to_buy ?? null,
      studioContactEmail: b?.studio_contact_email ?? null,
      // Decision 62: the member has already had the studio's intro offer, so a
      // trial plan shows the "first-timers" sentence in place of Buy.
      trialUsed: b?.trial_used ?? false,
      // Decision 89: the studio lets members message it (the Account row and
      // the /messages screen are hidden when off).
      messagesEnabled: b?.messages_enabled ?? false,
      // Decision 67(b): the payee notice shown at checkout (blank = no line).
      payeeNoticeName: b?.payee_notice_name ?? null,
      // Decision 94: a phone number is required. hasPhone drives the
      // cannot-be-dismissed sheet on Home and Book; country decides the
      // PH-vs-other validation (server-side, never hardcoded in the sheet).
      hasPhone: b?.has_phone ?? false,
      country: b?.country ?? null,
      // Decision 103: the reservation fee for a free first class (minor units; 0
      // = off). Drives the picker button and the reservation checkout.
      reservationFeeCents: b?.free_first_reservation_fee_cents ?? 0,
      currency: b?.currency ?? "",
      // Decision 103a: a manager has waived the fee for this member (book free
      // directly), and their unused reservation credit (applied at checkout).
      feeWaived: b?.fee_waived ?? false,
      // Decision 103(a) note, 19 Nov 2026: the fee THIS member is asked for (0 when
      // waived). Every member surface that chooses "Book free" or the reserve page
      // reads this, never reservationFeeCents alone.
      memberFeeCents: memberFeeCents({ reservationFeeCents: b?.free_first_reservation_fee_cents ?? 0, feeWaived: b?.fee_waived ?? false }),
      reservationCreditCents: b?.reservation_credit_cents ?? 0,
      // Decision 110(a): the gift part of that credit, named apart on Account.
      giftCreditCents: b?.gift_credit_cents ?? 0,
      // Decision 116: Private sessions on Book; the 1:1 pack credits left.
      privateSessionsEnabled: b?.private_sessions_enabled ?? false,
      privatePackCredits: b?.private_pack_credits ?? 0,
      privateLeadHours: b?.private_lead_time_hours ?? 24,
      giftEnabled: b?.gift_enabled ?? false,
      // Decision 30 amendment: the studio limits the free first class to core
      // classes, so the picker chooses its line (the eligible-classes reader
      // already excludes flex).
      freeFirstCoreOnly: b?.free_first_core_only ?? false,
      // Decision 22 amendment: the studio runs guarantees, so a core class is
      // tinted on the member Book and class readers.
      guaranteesEnabled: b?.guarantees_enabled ?? false,
    },
  };
}

/**
 * Decision 122: every live plan the member holds, in the order book_class uses
 * them (member_live_plans decides the order), with the total across them.
 *
 * `recurring` is the live recurring membership, if any: renew prompts and
 * recurring controls (Decision 66) key on it, never on whichever plan is newest.
 * `live` is kept for the screens that show one headline plan: the recurring
 * membership when there is one, else the plan the next booking uses.
 */
export async function membershipState(
  supabase: ReturnType<typeof createClient>,
  memberId: string,
  todayIso?: string,
) {
  const { data } = await supabase.rpc("member_live_plans", { p_member_id: memberId });
  const rows = (data ?? []) as unknown as LivePlanRow[];
  const breakdown = planBreakdown(rows, todayIso ?? null);
  const recurring = breakdown.rows.find((r) => r.plan_type === "recurring") ?? null;
  const first = breakdown.rows.find((r) => r.usedFirst) ?? breakdown.rows[0] ?? null;
  const headline = recurring ?? first;
  const live = headline ? toLive(headline) : null;
  return { live, recurring: recurring ? toLive(recurring) : null, breakdown };
}

/** The older single-plan shape the screens were written against. */
function toLive(r: BreakdownRow) {
  return {
    id: r.membership_id,
    plan_id: r.plan_id,
    status: r.status,
    price_cents: r.price_cents,
    currency: r.currency,
    expires_on: r.expires_on,
    renews_on: r.renews_on,
    credits_remaining: r.credits_remaining,
    auto_renew: r.auto_renew,
    complimentary: r.complimentary,
    membership_plans: { name: r.plan_name, type: r.plan_type, billing_interval: r.billing_interval },
  };
}
