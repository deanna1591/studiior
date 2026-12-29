import { focalPoint } from "@/lib/focal";
import FlexOffersHome from "@/components/member/flex-offers-home";
import { accentSolid } from "@/lib/accent-pair";
import Link from "next/link";
import { formatMoney } from "@/lib/plans";
import { memberScreen, membershipState } from "@/lib/member";
import { withoutPlans } from "@/lib/plan-breakdown";
import { creatorHomeLine, upsellLine, type Upsell } from "@/lib/creator-shell";
import { homeColdStart } from "@/lib/app-area";
import { isColdStart, rememberedSide } from "@/lib/app-area-server";
import { redirect } from "next/navigation";
import MemberShell from "@/components/member/shell";
import { ActionForm, BookForm, QuietButton } from "@/components/member/ui";
import IconChip from "@/components/member/icon-chip";
import Avatar from "@/components/member/avatar";
import { Icon } from "@/components/member/icons";
import { bookClass, bookFirstFree, respondToOffer, selfCheckIn } from "./actions";
import { fmtTime, fmtDayLong, relativeDayName, dayMonthParts, fmtDeadlineShort } from "@/lib/time";
import { accentRamp, accentGradient, neutralAccent } from "@/lib/theme";
import WaiverBanner from "@/components/member/waiver-banner";
import ReservationDueNotice, { type ReservationDue } from "@/components/member/reservation-due";
import Announcements, { type Announcement } from "@/components/member/announcements";
import AnnounceStrip, { type StripItem } from "@/components/member/announce-strip";
import ClassButton from "@/components/member/class-button";
import InstallCard from "@/components/member/install-card";
import AppBanner from "@/components/member/app-banner";
import AutoRenewInvite from "@/components/member/auto-renew-invite";
import { appIconSrc, oldInstallCardShows } from "@/lib/app-banner";
import GuestPlansWaiting from "@/components/member/guest-plans-waiting";
import PhoneSheet from "@/components/member/phone-sheet";
import MarketingSheet from "@/components/member/marketing-sheet";
import { showMarketingSheet } from "@/lib/marketing-consent";
import PushDeniedCard from "@/components/member/push-denied";
import DuplicateHold from "@/components/member/duplicate-hold";
import { HoldCountdown, PaymentPendingActions } from "@/components/member/payment-pending";
import { cancelBooking } from "@/app/member/actions";
import { FlexChip } from "@/components/member/flex-chip";
import ClassesTile from "@/components/member/classes-tile";
import { studioToday } from "@/lib/tz";
import { wrappedHomeWords, type WrappedCard } from "@/lib/wrapped-slides";
import WrappedBanner from "@/components/member/wrapped-banner";

export const dynamic = "force-dynamic";

/**
 * Home. Not the schedule.
 *
 * This is the screen a member opens four times a week, usually to answer one
 * question: what am I doing next, and can I check in yet. So the next class is
 * the whole top of the screen, and inside the check-in window that card stops
 * describing the class and becomes the way in.
 */
export default async function MemberHome() {
  const { ctx, supabase, studioName, logoUrl, preset, accent, settings , openOffers, memberName, avatarUrl, hasCreator, creatorOpen, askMarketing } = await memberScreen();
  // Decision 134 (g): on a cold start an open creator item (or a remembered
  // creator side) opens the creator side. Any other visit to Home stays here.
  const coldTarget = homeColdStart({ cold: isColdStart(), remembered: rememberedSide(), hasCreator, creatorOpen });
  if (coldTarget) redirect(coldTarget);
  const now = Date.now();

  // The first of this month, in the studio's zone — not UTC, or a member in
  // Prague sees "classes this month" tick over at 2am on the wrong day.
  const monthStart = new Date(
    new Intl.DateTimeFormat("en-CA", {
      timeZone: ctx.timeZone, year: "numeric", month: "2-digit",
    }).format(new Date()) + "-01T00:00:00Z",
  );
  // Speed pass (1 Nov): one check_ins read serves BOTH "classes this month" and
  // the recent "Checked in" set. Fetch from the earlier of the two lower bounds
  // (month start, and 12h ago — which only reaches further back in the first 12h
  // of the 1st), then derive each window below.
  const twelveHAgoISO = new Date(now - 12 * 3600e3).toISOString();
  const checkinsSinceISO = new Date(Math.min(monthStart.getTime(), now - 12 * 3600e3)).toISOString();

  const [{ data: bookings }, { data: offers }, membership, { data: upcoming }, { data: monthCheckins },
         { data: challenges }, { data: meRow }, { count: guestPassCount }, { data: milestones }, { data: announcements },
         { data: waiver }, { data: pendingRows }, { data: installRow }, { data: shopItems },
         { data: dupHolds }, { data: resHolds }, { data: flexRows }, { data: guestPlans }, { data: storeRow }, { data: autoRenew },
         { data: creatorHome }, { data: bestieOn }, { data: wrappedCard }] =
    await Promise.all([
    supabase
      .from("bookings")
      .select("id, status, waitlist_position, occurrence_id, class_occurrences(id, name, starts_at, ends_at, capacity, booked_count, class_type_id, instructors!instructor_id(display_name, avatar_url), class_types(image_url, image_focus_x, image_focus_y), rooms(name), locations(latitude, longitude, self_checkin_requires_location))")
      .eq("member_id", ctx.memberId)
      // Decision 68: 'attended' keeps a checked-in class in view so its button
      // reads "Checked in", not "Book".
      .in("status", ["booked", "waitlisted", "attended"])
      .order("booked_at"),
    supabase
      .from("waitlist_offers")
      .select("id, expires_at, occurrence_id, class_occurrences(name, starts_at)")
      .is("outcome", null)
      .gt("expires_at", new Date().toISOString()),
    membershipState(supabase, ctx.memberId, studioToday(ctx.timeZone)),
    supabase
      .from("class_occurrences")
      .select("id, name, starts_at, capacity, booked_count, class_type_id, instructors!instructor_id(display_name), class_types(image_url, image_focus_x, image_focus_y)")
      .eq("status", "scheduled")
      // Audit wording fixes, 7 Dec (5): never a hidden class (a creator session,
      // a private, a class the studio hid); cancelled ones are not scheduled.
      .eq("hidden_from_members", false)
      .gt("starts_at", new Date().toISOString())
      .order("starts_at").order("id")
      .limit(3),
    // One read for both windows (see checkinsSinceISO above): occurrence_id +
    // checked_in_at from the earlier bound, split into "this month" and the
    // recent "Checked in" set below.
    supabase
      .from("check_ins")
      .select("occurrence_id, checked_in_at")
      .eq("member_id", ctx.memberId)
      .gte("checked_in_at", checkinsSinceISO),
    // §9. Empty array for a studio with no challenges — no section, no trace.
    supabase.rpc("member_challenges", { p_studio_id: ctx.studioId }),
    // Decision 26: a guest must sign the waiver before their class. Their own row
    // and whether they were brought as a guest — the banner shows only for them.
    supabase.from("members").select("waiver_signed_at").eq("id", ctx.memberId).maybeSingle(),
    supabase.from("guest_passes").select("id", { count: "exact", head: true }).eq("guest_member_id", ctx.memberId),
    // Recognition (Decision 10). Leads to /milestones; a compact card on Home.
    supabase.rpc("member_milestones", { p_studio_id: ctx.studioId }),
    // Decision 27. Empty array for a studio with none -> no section, no trace.
    supabase.rpc("member_announcements", { p_studio_id: ctx.studioId }),
    // Decision 34: the waiver state — whether the studio requires one, has
    // published one, and whether this member has signed the current version.
    supabase.rpc("current_waiver", { p_studio_id: ctx.studioId }),
    // Decision 21 amendment: the member's own bookings still waiting for a flex
    // confirmation, with the deadline. Presence here IS "pending"; no minimum,
    // count or reason is ever returned.
    supabase.rpc("member_pending_bookings", { p_studio_id: ctx.studioId }),
    // Decision 51: has this member dismissed the "add to home screen" card? A
    // durable member_dismissals row (key install_card). In the same batch, so
    // Home stays two hops deep.
    supabase.from("member_dismissals").select("key")
      .eq("member_id", ctx.memberId).eq("key", "install_card").maybeSingle(),
    // Decision 63: whether the studio sells merchandise (the Shop card appears
    // only when at least one active product exists — inert otherwise).
    supabase.rpc("member_shop", { p_studio_id: ctx.studioId }),
    // Decision 98: a free first class re-flagged as a duplicate is held 24h and
    // must be paid for. The line + checkout button show at the top of Home.
    supabase
      .from("bookings")
      .select("occurrence_id, hold_until, class_occurrences(name)")
      .eq("member_id", ctx.memberId)
      .eq("status", "pending_payment")
      .eq("hold_reason", "free_class_duplicate"),
    // Decision 103(c): reservation holds (a pending_payment comp seat while the
    // member pays the fee) — "Payment pending", never booked. Excludes the dup
    // hold (hold_reason set) and any drop-in hold (payment_source drop_in).
    supabase
      .from("bookings")
      .select("id, occurrence_id, class_occurrences(name)")
      .eq("member_id", ctx.memberId)
      .eq("status", "pending_payment")
      .eq("payment_source", "comp")
      .is("hold_reason", null),
    // Decision 22(f): the flex state of upcoming flex classes, for the chip on
    // the next-class card. Only flex classes come back. Same batch.
    supabase.rpc("member_flex_states", {
      p_studio_id: ctx.studioId, p_from: new Date(now).toISOString(), p_to: "infinity" }),
    // Decision 118: plans bought before having an account. waiting = paid under
    // this verified email, not yet in the account; ready = claimed in the last day.
    supabase.rpc("my_guest_plans", { p_studio_id: ctx.studioId }),
    // Decision 130: the studio's store links and banner name (studios_member_read).
    supabase.from("studios").select("slug, app_store_url, google_play_url, app_banner_name")
      .eq("id", ctx.studioId).maybeSingle(),
    // Decision 131: the one "Switch on auto-renew" card, while it is open.
    supabase.rpc("my_auto_renew", { p_studio_id: ctx.studioId }),
    // Decision 134 (f) and (g): the Creator Collab card (and the Intro Offer
    // card), only for an account with a creator side.
    hasCreator ? supabase.rpc("creator_home", { p_studio_id: ctx.studioId }) : Promise.resolve({ data: null }),
    // Decision 151: the Bestie Pass card, only while the pass is on sale.
    supabase.rpc("bestie_on", { p_studio_id: ctx.studioId }),
    // Decision 152: the member's own Wrapped. Null unless a season is published
    // and this member is eligible, so a draft season shows nobody anything.
    // Decision 152 build 3: the cheap "is there a Wrapped for me" check. It never
    // runs the whole-studio calculation; the figures load on /wrapped only.
    supabase.rpc("my_wrapped_home", { p_studio_id: ctx.studioId }),
  ]);
  const wrapped = wrappedHomeWords((wrappedCard ?? null) as WrappedCard | null);
  const autoRenewInvite = (autoRenew as { invite_open?: boolean } | null)?.invite_open === true;
  const guest = (guestPlans ?? { waiting: [], ready: [] }) as {
    waiting: { purchase_id: string; plan_name: string }[];
    ready: { purchase_id: string; plan_name: string }[];
  };
  const flexMap = new Map(((flexRows ?? []) as {
    occurrence_id: string; paid_count: number; min_bookings: number | null;
    reached_minimum: boolean; committed: boolean; book_by?: string | null;
  }[]).map((f) => [f.occurrence_id, f]));
  const flexChipFor = (id: string) => {
    const f = flexMap.get(id);
    return f ? <FlexChip state={{ tier: "flex", paid: f.paid_count, min: f.min_bookings,
                                  reached: f.reached_minimum, committed: f.committed,
                                  bookBy: f.book_by ?? null }} /> : null;
  };
  const hasShop = Array.isArray(shopItems) && (shopItems as unknown[]).length > 0;
  // Decision 98: held free-class-duplicate bookings — the line + checkout button.
  const holdItems = ((dupHolds ?? []) as {
    occurrence_id: string; hold_until: string | null; class_occurrences: { name: string } | null;
  }[]).map((h) => ({
    occurrenceId: h.occurrence_id,
    className: h.class_occurrences?.name ?? "This class",
    holdTime: h.hold_until
      ? `${fmtTime(h.hold_until, ctx.timeZone, ctx.timeFormat)} on ${fmtDayLong(h.hold_until, ctx.timeZone)}`
      : null,
  }));
  // Decision 68: a booked class checked in by any door (self, scan or desk)
  // reads "Checked in" — a 12h look-back catches today's. "Classes this month"
  // is the same table from the month's start. Both derived from the one read.
  const monthRows = (monthCheckins ?? []) as { occurrence_id: string; checked_in_at: string }[];
  const monthStartISO = monthStart.toISOString();
  const thisMonth = monthRows.filter((r) => r.checked_in_at >= monthStartISO).length;
  const checkedInSet = new Set(monthRows
    .filter((r) => r.checked_in_at >= twelveHAgoISO)
    .map((r) => r.occurrence_id));

  // pending_until is null for a free provisional seat (Decision 30 amendment):
  // present in the map means "Waiting for confirmation", a value adds "· by {time}".
  // Decision 103(c): member_pending_bookings now carries holds too (status
  // pending_payment), so this flex map is scoped to booked rows only — a hold is
  // never "Waiting for confirmation".
  const pendRowsTyped = ((pendingRows ?? []) as {
    occurrence_id: string; status: string | null; hold_until: string | null; pending_until: string | null;
  }[]);
  const pendingUntil = new Map<string, string | null>(
    pendRowsTyped.filter((p) => p.status === "booked").map((p) => [p.occurrence_id, p.pending_until]));
  // Decision 103(c): the hold countdown target (booked_at + window), by occurrence.
  const holdUntilMap = new Map<string, string | null>(
    pendRowsTyped.filter((p) => p.status === "pending_payment").map((p) => [p.occurrence_id, p.hold_until]));
  // "Payment pending" cards at the top of Home — one per reservation hold.
  const reservationHoldItems = ((resHolds ?? []) as {
    id: string; occurrence_id: string; class_occurrences: { name: string } | null;
  }[]).map((h) => ({
    occurrenceId: h.occurrence_id,
    bookingId: h.id,
    className: h.class_occurrences?.name ?? "This class",
    holdUntil: holdUntilMap.get(h.occurrence_id) ?? null,
  }));

  const ms = milestones as unknown as { total: number; next_target: number | null; to_go: number | null } | null;

  // Decision 27 (amendment). Banners are the one filled bar, at the very top of
  // the screen; What's-on posts move to the bottom, below Challenges. One
  // member_announcements read feeds both — the strip takes kind='banner', the
  // What's-on section takes the posts.
  const annItems = (announcements ?? []) as unknown as Announcement[];
  const banners: StripItem[] = annItems
    .filter((a) => a.kind === "banner")
    .map((a) => ({ id: a.id, title: a.title, linkUrl: a.link_url, linkLabel: a.link_label }));

  // Decision 34. A member (or a brought guest) is prompted when the studio
  // requires a waiver and they have not satisfied it: never signed, OR signed
  // only an older version the current one requires re-signing. When the studio
  // requires one but has published none, the banner says THAT instead of
  // offering a screen with nothing on it.
  const w = waiver as {
    exists?: boolean; require_waiver?: boolean; requires_resign?: boolean; signed?: boolean;
  } | null;
  const unsigned = (meRow as { waiver_signed_at?: string | null } | null)?.waiver_signed_at == null;
  const staleResign = w?.exists === true && w.requires_resign === true && w.signed === false && !unsigned;
  const requiresWaiver = w?.require_waiver === true || (guestPassCount ?? 0) > 0;
  const needsWaiver = requiresWaiver && (unsigned || staleResign);
  const waiverPublished = w?.exists === true;

  const mine = (bookings ?? [])
    .filter((b) => b.class_occurrences && new Date(b.class_occurrences.starts_at).getTime() > now - 3600e3)
    .sort((a, b) =>
      new Date(a.class_occurrences!.starts_at).getTime() -
      new Date(b.class_occurrences!.starts_at).getTime());

  // Decision 68: a checked-in ('attended') class is still the next class until
  // it passes, so the hero keeps showing it as "Checked in".
  const next = mine.find((b) => b.status === "booked" || b.status === "attended");
  const occ = next?.class_occurrences ?? null;

  // Decision 35: self check-in is available when the class's own location has
  // coordinates, or the studio does not require a location (trust-based). With a
  // required location and no coordinates set, the button is absent and the
  // member is sent to the desk (their rotating code). Computed server-side; the
  // raw coordinates never reach the client — only this boolean.
  const loc = (occ as { locations?: { latitude: number | null; longitude: number | null;
    self_checkin_requires_location: boolean } | null } | null)?.locations ?? null;
  const selfCheckinAvailable = loc
    ? (loc.self_checkin_requires_location === false || (loc.latitude != null && loc.longitude != null))
    : false;

  // The check-in window (studio_member_settings) is passed to ClassButton, which
  // owns the open/close decision on its own clock — so Home no longer computes
  // inWindow or a cancel cutoff here; Cancel lives on the class page.
  const pastDue = membership.live?.status === "past_due";
  // Decision 122: the Classes left tile is the total across every live plan
  // (member_live_plans + planBreakdown); "unlimited" stays recurring-only
  // (Decision 12 amendment), decided in SQL.

  const day = (iso: string) => relativeDayName(iso, ctx.timeZone) ?? fmtDayLong(iso, ctx.timeZone);

  // Their morning, not the server's. A member in Prague opening this at 7am
  // should not be told good evening because the box is in Virginia.
  const localHour = Number(
    new Intl.DateTimeFormat("en-GB", { timeZone: ctx.timeZone, hour: "numeric", hour12: false })
      .format(new Date()),
  );
  const greeting = localHour < 12 ? "Good morning" : localHour < 18 ? "Good afternoon" : "Good evening";

  // The hero's fallback when a studio has uploaded no class photograph — the
  // accent's own gradient, derived, never a stock image and never Studiior's
  // lime. accentGradient moves its second stop AWAY from the text colour, so
  // the white type over it can only gain contrast.
  const [g1, g2] = accentGradient(accentRamp(accent ?? neutralAccent(preset), preset));
  // The scrim sits over this as well as over a photograph, so white type is
  // measured against the composite, not against the accent — a light accent
  // like lime is 1.3 with white on it bare and 7.0 under the scrim.
  const heroFallback = `linear-gradient(140deg, ${g1} 0%, ${g2} 100%)`;

  // Decision 103: free bookings that now need the reservation fee (only queried
  // when the studio charges one, so a fee-off studio pays no extra hop).
  const reservationDues: ReservationDue[] = settings.memberFeeCents > 0
    ? ((await supabase.rpc("member_reservation_dues", { p_studio_id: ctx.studioId })).data ?? []) as ReservationDue[]
    : [];

  const creatorCampaign = ((creatorHome as { campaigns?: unknown[] } | null)?.campaigns ?? [])[0] ?? null;
  // Audit wording fixes, 7 Dec (5): Classes left counts the member's own plans,
  // never a creator campaign's tryout or prize (creator_home names them).
  const tile = withoutPlans(membership.breakdown,
    (creatorHome as { campaign_plan_ids?: string[] } | null)?.campaign_plan_ids ?? [], studioToday(ctx.timeZone));
  // Decision 134 (g): the Intro Offer card shows on the member side too.
  const creatorUpsell = (creatorHome as { upsell?: Upsell | null } | null)?.upsell ?? null;
  const creatorUpsellLine = upsellLine(creatorUpsell);
  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl} studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}>
      {/* Decision 94: a phone number is required. When it is missing, Home opens
          on a sheet that cannot be dismissed until one is saved. */}
      {!settings.hasPhone && <PhoneSheet />}
      {/* Decision 114 (a) (3): asked once, on Home only, after the phone sheet
          and the waiver card are done; the push sheet waits for it. */}
      {showMarketingSheet({ ask: askMarketing, hasPhone: settings.hasPhone, needsWaiver }) && <MarketingSheet />}
      {/* Decision 154: a booking in a flex class that may not run carries its offer. */}
      <FlexOffersHome supabase={supabase} memberId={ctx.memberId} />
      {/* Banner announcements sit above everything — the one filled bar on the
          screen (Decision 27 amendment). What's-on posts are at the bottom. */}
      <AnnounceStrip items={banners} />
      {/* Decision 152: the Wrapped line, only for an eligible member while the
          season is published. */}
      {/* Build 4: the member can put it away with the X; it stays away on that
          device, and the What's on card below remains. */}
      {wrapped && (
        <WrappedBanner seasonId={String((wrappedCard as WrappedCard | null)?.season?.id ?? "")}
                       title={wrapped.banner} openLabel={wrapped.bannerOpen} />
      )}
      {/* Decision 51: the one-time "add to home screen" card. Hides itself in
          the installed (standalone) app and once dismissed. */}
      {oldInstallCardShows({ appStoreUrl: storeRow?.app_store_url ?? null, googlePlayUrl: storeRow?.google_play_url ?? null })
        ? <InstallCard studioName={studioName} dismissed={!!installRow} />
        : <AppBanner slug={storeRow?.slug ?? ""} studioName={studioName} bannerName={storeRow?.app_banner_name ?? null}
                     appStoreUrl={storeRow?.app_store_url ?? null} googlePlayUrl={storeRow?.google_play_url ?? null}
                     iconSrc={appIconSrc(storeRow?.slug ?? "")} />}
      {/* Decision 144: the banner in the frame replaces this card; it stays for a
          studio with no waiver published yet and for a brought guest. */}
      {needsWaiver && (ctx.bootstrap?.waiver_needed
        // The notifications sheet still waits on Home until the waiver is done (128 (b)).
        ? <span hidden data-push-hold />
        : <WaiverBanner published={waiverPublished} resign={staleResign} />)}
      {/* Decision 128 (b): the phone refused notifications (store app only). */}
      <PushDeniedCard appName={studioName} />
      {/* Decision 103: a free booking that now needs the reservation fee. */}
      <ReservationDueNotice dues={reservationDues} currency={settings.currency} timeZone={ctx.timeZone} />
      {/* Decision 118: a plan bought before the account existed. */}
      {guest.ready.map((g) => (
        <Link key={g.purchase_id} href="/account/plan" className="m-card m-press mb-4 flex items-center justify-between px-4 py-3">
          <span className="m-body text-ink">Your {g.plan_name} is ready</span>
          <span className="m-sub font-semibold text-ink">See it ›</span>
        </Link>
      ))}
      {guest.waiting.length > 0 && <GuestPlansWaiting names={guest.waiting.map((g) => g.plan_name)} />}
      {autoRenewInvite && <AutoRenewInvite />}
      {/* Decision 110(a): a member holding gift credit is told, with a way to spend it. */}
      {settings.giftCreditCents > 0 && (
        <Link href="/account/plan" className="m-card m-press mb-4 flex items-center justify-between px-4 py-3">
          <span className="m-body text-ink">
            You have <span className="num font-semibold">{formatMoney(settings.giftCreditCents, settings.currency)}</span> gift credit
          </span>
          <span className="m-sub font-semibold text-ink">See plans ›</span>
        </Link>
      )}
      {/* Decision 98: a free class re-flagged as a duplicate — pay or lose it. */}
      {holdItems.map((h) => (
        <DuplicateHold key={h.occurrenceId} occurrenceId={h.occurrenceId}
          className={h.className} holdTime={h.holdTime} />
      ))}
      {/* Decision 103(c): a reservation hold — "Payment pending", never booked.
          Finish paying reopens the fee checkout; Cancel releases the hold. */}
      {reservationHoldItems.map((h) => (
        <div key={h.occurrenceId} className="m-card mb-3 p-4">
          <p className="m-sub font-semibold" style={{ color: "var(--amber-deep)" }}>
            {h.className} · <HoldCountdown holdUntil={h.holdUntil ?? ""} />
          </p>
          <p className="m-sub mb-3 mt-1 text-ink-3">
            Your spot is held while you pay the reservation fee.
          </p>
          <PaymentPendingActions occurrenceId={h.occurrenceId} bookingId={h.bookingId}
            cancelBooking={cancelBooking} />
        </div>
      ))}
      {/* The greeting. First person, their name, their part of the day — the one
          line in the app that speaks TO them rather than about their booking. */}
      {/* Text only. The greeting had the member's photograph beside it and the
          header has it too, a hundred pixels above — the same face twice on one
          screen reads as a duplication bug rather than as warmth. The header
          keeps it, because that is the one place it appears on every screen. */}
      {/* --ink-3 measures 4.19 on the page wash and is only safe inside a white
          card. On the wash the floor is --ink-2 (6.66 worst across 8 accents
          and 4 presets). */}
      <div className="mb-4">
        <p className="m-eyebrow text-ink-2">{greeting}</p>
        <p className="m-head text-[23px] leading-7 text-ink">{memberName || "there"}</p>
      </div>

      {/* A live waitlist offer outranks everything: the seat is held for this
          member and only for as long as the offer lasts. §4.2. */}
      {(offers ?? []).map((o) => (
        <ActionForm key={o.id} action={respondToOffer} className="mb-4">
          <div className="rounded-[22px] p-5" style={{ background: "var(--lime-tint)" }}>
            <p className="m-body text-ink">
              A place has opened in{" "}
              <span className="font-medium">{o.class_occurrences?.name}</span>
              {o.class_occurrences && <> on {day(o.class_occurrences.starts_at)} at{" "}
                <span className="num">{fmtTime(o.class_occurrences.starts_at, ctx.timeZone, ctx.timeFormat)}</span></>}.
            </p>
            <p className="m-micro mt-1 text-ink-2">
              It is held for you until{" "}
              <span className="num">{fmtTime(o.expires_at, ctx.timeZone, ctx.timeFormat)}</span>.
            </p>
            <input type="hidden" name="offer_id" value={o.id} />
            <div className="mt-3 flex gap-2">
              <button name="accept" value="1"
                      style={accentSolid()}
                      className="m-action flex-1 rounded-xl px-4 text-[16px] font-semibold">
                Take it
              </button>
              <button name="accept" value="0"
                      className="m-tap rounded-lg border border-line-2 bg-surface px-4 text-[14px] text-ink-2">
                No thanks
              </button>
            </div>
          </div>
        </ActionForm>
      ))}

      {pastDue && (
        <div className="mb-4 rounded-[22px] border-l-[3px] px-4 py-3.5"
             style={{ borderLeftColor: "var(--coral)", background: "var(--coral-tint)" }}>
          <p className="m-sub text-ink">
            Your last payment didn&rsquo;t go through. Pop into the studio or reply
            to our email and we&rsquo;ll sort it.
          </p>
        </div>
      )}

      {/* ---- the next class ---- */}
      {occ ? (
        <section className="m-hero" style={!occ.class_types?.image_url ? { background: heroFallback } : undefined}>
          {occ.class_types?.image_url && (
            // eslint-disable-next-line @next/next/no-img-element
            // Perf (1 Nov): the above-the-fold hero is the LCP — eager + async
            // decode; width/height are a hint (the 172px .m-hero box + object-
            // cover decide the render, so no visual change).
            <img src={occ.class_types.image_url} alt="" aria-hidden
                 loading="eager" decoding="async" width={1024} height={172}
                 className="absolute inset-0 h-full w-full object-cover"
                 style={{ maxWidth: "100%", objectPosition: focalPoint(occ.class_types.image_focus_x,
                                                     occ.class_types.image_focus_y) }} />
          )}
          <span aria-hidden className="m-hero-scrim" />

          <div className="relative flex h-full flex-col justify-between p-4">
            <div className="flex flex-wrap items-center gap-1.5 self-start">
              <span className="m-hero-tag rounded-full px-2.5 py-1 text-[11px] font-semibold leading-4">
                {day(occ.starts_at)} · <span className="num">{fmtTime(occ.starts_at, ctx.timeZone, ctx.timeFormat)}</span>
              </span>
              {flexChipFor(occ.id)}
            </div>

            <div className="flex items-end justify-between gap-3">
              <div className="min-w-0">
                <h1 className="m-head break-words line-clamp-2 text-[19px] leading-6 text-white">{occ.name}</h1>
                <p className="mt-0.5 truncate text-[12px] leading-4 text-white/90">
                  {/* Decision 17: an unstaffed class reads as a normal class.
                      Telling a member nobody has agreed to teach it advertises
                      a doubt they cannot act on. */}
                  {[occ.instructors?.display_name, occ.rooms?.name].filter(Boolean).join(" · ")
                    || "You\u2019re booked in"}
                </p>
              </div>

              {/* The check-in button lives INSIDE the hero, and only inside the
                  window. Outside it there is nothing to press: the card is
                  telling you about a class, not asking for anything.

                  Decision 35: where self check-in is available (the class's
                  location has coordinates, or the studio does not require one)
                  this is the phone check-in — geolocation on press, then
                  self_check_in(). Where it is not, it falls back to the rotating
                  code the desk scans. */}
              {/* Decision 68: the one button, over the hero scrim — Reserved
                  before the window, Check in now inside it, Checked in after
                  (by any door). Tapping Reserved opens the class page, where
                  Cancel lives. */}
              <div className="shrink-0">
                <ClassButton
                  occurrenceId={occ.id}
                  bookingId={next!.id}
                  classHref={`/class/${occ.id}?t=${occ.class_type_id}`}
                  bookingStatus={next!.status}
                  flexPending={pendingUntil.has(next!.occurrence_id)}
                  pendingLabel={pendingUntil.get(next!.occurrence_id)
                    ? fmtDeadlineShort(pendingUntil.get(next!.occurrence_id)!, ctx.timeZone, ctx.timeFormat)
                    : null}
                  checkedIn={checkedInSet.has(next!.occurrence_id) || next!.status === "attended"}
                  startsAt={occ.starts_at}
                  endsAt={occ.ends_at}
                  opensBeforeMin={settings.checkinOpensBefore}
                  closesAfterMin={settings.checkinClosesAfter}
                  selfCheckinAvailable={selfCheckinAvailable}
                  tone="scrim"
                  bookClass={bookClass}
                  bookFirstFree={bookFirstFree}
                  selfCheckIn={selfCheckIn}
                />
              </div>
            </div>
          </div>
        </section>
      ) : null}

      {/* Decision 21 amendment (20 Oct 2026): the hero's own button now carries
          the whole plain-words status — "Booked · we'll confirm by {Day} {time}"
          — so the separate "Confirmed by" line below it is gone (it would say the
          deadline twice). */}

      {/* Nothing booked. The hero is still a hero — the next class ON THE
          SCHEDULE, with the button that books it. An empty state that only
          says "nothing booked" makes the member go and find the schedule
          themselves, which is the one thing this screen exists to save them. */}
      {!occ && (() => {
        const o = (upcoming ?? [])[0];
        if (!o) {
          return (
            <section className="m-card p-5">
              <h1 className="m-title text-ink">Nothing booked</h1>
              <p className="m-sub mt-1 text-ink-2">
                No classes on the schedule yet. Your studio will add them soon.
              </p>
            </section>
          );
        }
        return (
          <section className="m-hero" style={!o.class_types?.image_url ? { background: heroFallback } : undefined}>
            {o.class_types?.image_url && (
              // eslint-disable-next-line @next/next/no-img-element
              <img src={o.class_types.image_url} alt="" aria-hidden
                   loading="eager" decoding="async" width={1024} height={172}
                   className="absolute inset-0 h-full w-full object-cover"
                   style={{ maxWidth: "100%", objectPosition: focalPoint(o.class_types.image_focus_x,
                                                       o.class_types.image_focus_y) }} />
            )}
            <span aria-hidden className="m-hero-scrim" />
            <div className="relative flex h-full flex-col justify-between p-4">
              <div className="flex flex-wrap items-center gap-1.5 self-start">
                <span className="m-hero-tag rounded-full px-2.5 py-1 text-[11px] font-semibold leading-4">
                  Next up · {day(o.starts_at)}
                </span>
                {flexChipFor(o.id)}
              </div>
              <div className="flex items-end justify-between gap-3">
                <div className="min-w-0">
                  <h1 className="m-head break-words line-clamp-2 text-[19px] leading-6 text-white">{o.name}</h1>
                  <p className="mt-0.5 truncate text-[12px] leading-4 text-white/90">
                    <span className="num">{fmtTime(o.starts_at, ctx.timeZone, ctx.timeFormat)}</span>
                    {o.instructors?.display_name ? ` \u00b7 ${o.instructors.display_name}` : ""}
                  </p>
                </div>
                <BookForm action={bookClass} className="shrink-0">
                  <input type="hidden" name="occurrence_id" value={o.id} />
                  <button className="m-tap flex items-center rounded-full px-4 text-[13px] font-bold"
                          style={accentSolid()}>
                    Book
                  </button>
                </BookForm>
              </div>
            </div>
          </section>
        );
      })()}

      {/* ---- coming up ----
          A row that scrolls sideways, each card opening the class detail. It is
          here because the hero answers "what is next" and nothing answered
          "what else". Every card is a link to a real screen. */}
      {(upcoming ?? []).length > 0 && (
        <section className="mt-5">
          <div className="mb-2.5 flex items-baseline justify-between">
            <h2 className="m-eyebrow font-semibold text-ink">Coming up</h2>
            <Link href="/book" className="m-subtle font-medium" style={{ color: "var(--lime-text)" }}>
              See all
            </Link>
          </div>
          <ul className="m-hscroll -mx-4 flex gap-3 overflow-x-auto px-4 pb-1">
            {(upcoming ?? []).map((o) => (
              <li key={o.id} className="w-[124px] shrink-0">
                <Link href={`/class/${o.id}?t=${o.class_type_id}`} className="block">
                  <span
                    className="mb-2 block h-[88px] w-full overflow-hidden rounded-2xl"
                    style={!o.class_types?.image_url ? { background: heroFallback } : undefined}
                  >
                    {o.class_types?.image_url && (
                      // eslint-disable-next-line @next/next/no-img-element
                      // Below the fold (the Coming-up rail) — lazy, so it never
                      // competes with the hero's first paint.
                      <img src={o.class_types.image_url} alt="" aria-hidden
                           loading="lazy" decoding="async" width={124} height={88}
                           className="h-full w-full object-cover"
                           style={{ maxWidth: "100%", objectPosition: focalPoint(o.class_types.image_focus_x,
                                                               o.class_types.image_focus_y) }} />
                    )}
                  </span>
                  <span className="m-name block break-words line-clamp-2 text-ink">{o.name}</span>
                  <span className="m-subtle block truncate text-ink-2">
                    {day(o.starts_at)} · <span className="num">{fmtTime(o.starts_at, ctx.timeZone, ctx.timeFormat)}</span>
                  </span>
                </Link>
              </li>
            ))}
          </ul>
        </section>
      )}

      {/* Decision 134 (f) and (g): the member side keeps the creator page one tap away. */}
      {creatorCampaign && (
        <Link href="/creator" className="m-card m-press mt-6 block p-5" data-testid="home-creator-card">
          <p className="m-micro uppercase tracking-wide text-ink-3">Creator Collab</p>
          <p className="m-body mt-1 text-ink">{creatorHomeLine(creatorCampaign, ctx.timeZone)}</p>
          <span className="m-sub mt-2 inline-block font-semibold text-ink underline underline-offset-4">Open my creator page</span>
        </Link>
      )}
      {/* Decision 134 (g): the Intro Offer card for a creator with no real plan, on this side too. */}
      {creatorUpsell && creatorUpsellLine && (
        <section className="m-card mt-4 p-5" data-testid="creator-upsell">
          <p className="m-body text-ink">{creatorUpsellLine}</p>
          <Link href={`/buy/${creatorUpsell.plan_id}`} className="m-sub mt-3 inline-block rounded-full px-4 py-2 font-semibold"
                style={{ background: "var(--accent-solid)", color: "var(--accent-on-solid, #fff)" }}>
            Buy
          </Link>
        </section>
      )}

      {/* ---- the three numbers that matter ----
          A row of tinted squares, each with its icon on a chip. Three and not
          two because "classes this month" is the one a member actually counts,
          and it was the only one the app knew and never showed. */}
      <div className="mt-4 grid grid-cols-3 gap-2.5">
        <ClassesTile breakdown={{
          rows: tile.rows, totalLabel: tile.totalLabel,
          unlimited: tile.unlimited, hasPlans: tile.hasPlans,
        }} />
        {([
          ["flame",    String(ctx.streak), "Week streak"],
          ["calendar", String(thisMonth ?? 0), "This month"],
        ] as const).map(([icon, value, label]) => (
          <div key={label} className="m-card p-3">
            <span className="m-icon-sq" aria-hidden><Icon name={icon} size={14} /></span>
            <p className="num mt-2 text-[21px] font-bold leading-6 text-ink">{value}</p>
            {/* Inside a white card, so --ink-3 is back on the table: it is 4.59
                on --surface. On the page wash it would be 4.19 and fail. */}
            <p className="m-subtle text-ink-3">{label}</p>
          </div>
        ))}
      </div>

      {/* Milestones — recognition, leading with the next one. Links to the full
          screen; personal, no ranking (Decision 10). */}
      {ms && ms.next_target != null && (
        <Link href="/milestones" className="m-card m-press mt-2.5 flex items-center gap-3 p-4">
          <span className="min-w-0 flex-1">
            <span className="m-body block font-semibold text-ink">
              <span className="num">{ms.to_go}</span> to your next milestone
            </span>
            <span className="m-micro block text-ink-3">
              <span className="num">{ms.total}</span> classes so far · next is <span className="num">{ms.next_target}</span>
            </span>
          </span>
          <Icon name="chevron-right" size={18} className="shrink-0 text-ink-3" />
        </Link>
      )}

      {/* Decision 63: Shop — only when the studio sells something. */}
      {hasShop && (
        <Link href="/shop" className="m-card m-press mt-2.5 flex items-center gap-3 p-4">
          <span className="min-w-0 flex-1">
            <span className="m-body block font-semibold text-ink">Shop</span>
            <span className="m-micro block text-ink-3">Socks, water, merch. Pick up at the front desk.</span>
          </span>
          <Icon name="chevron-right" size={18} className="shrink-0 text-ink-3" />
        </Link>
      )}

      {/* Decision 151: Bestie Pass, only while the studio has it on sale. */}
      {bestieOn === true && (
        <Link href="/bestie" className="m-card m-press mt-2.5 flex items-center gap-3 p-4" data-testid="home-bestie-card">
          <span className="min-w-0 flex-1">
            <span className="m-body block font-semibold text-ink">Bestie Pass</span>
            <span className="m-micro block text-ink-3">Students: book one class together and each pay less.</span>
          </span>
          <Icon name="chevron-right" size={18} className="shrink-0 text-ink-3" />
        </Link>
      )}

      {/* Challenges — only when the studio runs them. A joined one shows its
          progress; otherwise the section invites a look. No sixth tab: the
          whole feature lives here and at /challenges. */}
      {(() => {
        const chs = (challenges ?? []) as { id: string; title: string; type: string;
          goal_value: number; status: string; joined: boolean; progress: number;
          completed: boolean; can_join: boolean }[];
        if (chs.length === 0) return null;
        const joined = chs.filter((c) => c.joined);
        // If they have joined none, surface one they can join, else one that is
        // running-but-closed — the deadline governs joining, not visibility.
        const other = [
          ...chs.filter((c) => c.can_join),
          ...chs.filter((c) => !c.joined && !c.can_join && (c.status === "active" || c.status === "scheduled")),
        ];
        const show = joined.length > 0 ? joined : other.slice(0, 1);
        if (show.length === 0) return null;
        return (
          <section className="mt-5">
            <div className="mb-2.5 flex items-baseline justify-between">
              <h2 className="m-eyebrow font-semibold text-ink">Challenges</h2>
              <Link href="/challenges" className="m-subtle font-medium" style={{ color: "var(--lime-text)" }}>
                See all
              </Link>
            </div>
            <ul className="space-y-3">
              {show.map((c) => {
                const pct = Math.min(100, Math.round((c.progress / Math.max(1, c.goal_value)) * 100));
                const unit = c.type === "streak" ? "weeks" : "classes";
                return (
                  <li key={c.id}>
                    <Link href={`/challenges/${c.id}`} className="m-card m-press block p-4">
                      <div className="flex items-start justify-between gap-3">
                        <p className="m-name text-ink">{c.title}</p>
                        {c.completed
                          ? <span className="m-micro rounded-full px-2 py-0.5" style={{ background: "var(--lime-tint)", color: "var(--lime-text)" }}>Done</span>
                          : c.joined
                          ? <span className="m-micro num text-ink-3">{c.progress}/{c.goal_value}</span>
                          : c.can_join
                          ? <span className="m-micro text-lime-text">Join</span>
                          : <span className="m-micro text-ink-3">Running</span>}
                      </div>
                      {c.joined ? (
                        <div className="mt-2 h-2 w-full overflow-hidden rounded-full" style={{ background: "var(--accent-chip)" }}>
                          <div className="h-full rounded-full" style={{ width: `${pct}%`, background: "var(--accent-solid)" }} />
                        </div>
                      ) : (
                        <p className="m-subtle mt-0.5 text-ink-3">
                          {c.type === "streak" ? `${c.goal_value} weeks in a row` : `${c.goal_value} classes`}
                        </p>
                      )}
                    </Link>
                  </li>
                );
              })}
            </ul>
          </section>
        );
      })()}

      {mine.filter((b) => (b.status === "booked" || b.status === "attended") && b.id !== next?.id).length > 0 && (
        <section className="mt-5">
          <h2 className="m-eyebrow mb-2.5 font-semibold text-ink">Also booked</h2>
          <ul className="m-card divide-y divide-line overflow-hidden">
            {mine.filter((b) => (b.status === "booked" || b.status === "attended") && b.id !== next?.id).map((b) => {
              const bo = b.class_occurrences!;
              const bloc = (bo as { locations?: { latitude: number | null; longitude: number | null;
                self_checkin_requires_location: boolean } | null }).locations ?? null;
              const bAvail = bloc
                ? (bloc.self_checkin_requires_location === false || (bloc.latitude != null && bloc.longitude != null))
                : false;
              return (
                <li key={b.id} className="flex items-center justify-between gap-3 px-4 py-3.5">
                  <span className="min-w-0">
                    <span className="m-body block truncate text-ink">{bo.name}</span>
                    <span className="m-micro block text-ink-3">
                      {day(bo.starts_at)} ·{" "}
                      <span className="num">{fmtTime(bo.starts_at, ctx.timeZone, ctx.timeFormat)}</span>
                    </span>
                  </span>
                  {/* Decision 68: the same one button here — Reserved / Check in
                      now / Checked in / Waiting. */}
                  <ClassButton
                    occurrenceId={b.occurrence_id}
                    bookingId={b.id}
                    classHref={`/class/${b.occurrence_id}?t=${bo.class_type_id}`}
                    bookingStatus={b.status}
                    flexPending={pendingUntil.has(b.occurrence_id)}
                    pendingLabel={pendingUntil.get(b.occurrence_id)
                      ? fmtDeadlineShort(pendingUntil.get(b.occurrence_id)!, ctx.timeZone, ctx.timeFormat)
                      : null}
                    checkedIn={checkedInSet.has(b.occurrence_id) || b.status === "attended"}
                    startsAt={bo.starts_at}
                    endsAt={bo.ends_at}
                    opensBeforeMin={settings.checkinOpensBefore}
                    closesAfterMin={settings.checkinClosesAfter}
                    selfCheckinAvailable={bAvail}
                    bookClass={bookClass}
                    bookFirstFree={bookFirstFree}
                    selfCheckIn={selfCheckIn}
                  />
                </li>
              );
            })}
          </ul>
        </section>
      )}

      {mine.filter((b) => b.status === "waitlisted").map((b) => (
        <p key={b.id} className="m-sub mt-4 rounded-lg border border-line bg-amber-tint px-3 py-2.5 text-ink">
          You&rsquo;re <span className="num">#{b.waitlist_position}</span> on the list for{" "}
          {b.class_occurrences?.name}
          {b.class_occurrences && <> on {day(b.class_occurrences.starts_at)}</>}.
          We&rsquo;ll tell you if a place opens.
        </p>
      ))}

      {/* What's on — events and longer reads, LAST on the screen and below
          Challenges (Decision 27 amendment). Renders only posts; banners are
          the strip at the top. Absent when there are none. */}
      <Announcements items={annItems} lead={wrapped && (
        // Decision 152: the Wrapped card, first in What's on, same eligibility as the line above.
        <Link href="/wrapped" className="m-card m-press block p-4" data-testid="home-wrapped-card">
          <p className="m-name text-ink">{wrapped.cardTitle}</p>
          <p className="m-sub mt-1 text-ink-2">{wrapped.cardBody}</p>
          <span className="mt-2.5 inline-flex items-center gap-1.5 rounded-full px-3.5 py-1.5 text-[13px] font-semibold"
                style={{ background: "var(--accent-chip)", color: "var(--ink)" }}>
            {wrapped.cardButton}
          </span>
        </Link>
      )} />
    </MemberShell>
  );
}
