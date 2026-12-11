import Link from "next/link";
import { bookingClosed, bookingClosedLine } from "@/lib/booking-closed";
import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import { type MonthDay } from "@/components/member/week-strip";
import AnnounceStrip, { type StripItem } from "@/components/member/announce-strip";
import { showsAlwaysRuns } from "@/lib/tier-tint";
import { loadLen, windowOffsets as windowOffsetsFor } from "@/lib/book-window";
import { type Row } from "@/components/member/day-classes";
import BookWeek, { type DayBundle } from "@/components/member/book-week";
import FreeClassList from "@/components/member/free-class-list";
import { bookClass, bookFirstFree, selfCheckIn, startCheckout, payAtDesk, cancelBooking } from "../actions";
import { addDays, dayStart, fmtTime, fmtDeadlineShort, zonedDateKey } from "@/lib/time";
import { freeEligibleSet, whichView, nearestEligibleDay } from "@/lib/free-first-view";
import { formatMoney } from "@/lib/plans";
import { listBookRoute } from "@/lib/book-row-route";
import type { BookPhotos } from "@/lib/book-cache";
import PhoneSheet from "@/components/member/phone-sheet";
import SheetData from "@/components/member/sheet-data";
import BookHorizon, { type HorizonText } from "@/components/member/book-horizon";
import DropBookCache from "@/components/member/drop-book-cache";

export const dynamic = "force-dynamic";

/**
 * Booking, a day at a time inside a visible week.
 *
 * The day is still the unit — a thirty-day scroll is how you lose someone
 * looking for Thursday — but the week above it is what tells a member the
 * shape of what is on before they tap anything.
 */
export default async function Book({
  searchParams,
}: {
  searchParams: { d?: string; type?: string; instructor?: string; v?: string; all?: string };
}) {
  const { ctx, supabase, studioName, logoUrl, preset, accent, settings , openOffers, memberName, avatarUrlPromise } = await memberScreen({ deferAvatar: true });

  // ?d= is a day. Internally it is an OFFSET from today, which is what every
  // in-app link builds (qs() below). But a link from outside the app — a shared
  // link, or one pointing at a specific day — naturally carries a calendar DATE,
  // and Number("2026-11-14") is NaN, so `|| 0` silently landed every dated link
  // on today. Accept a YYYY-MM-DD date too, converting it to the offset whose
  // studio-local day key is that date (the same integer-day arithmetic
  // nextDayOffset uses), so a member following a link to a specific day lands on
  // it. A bare number stays an offset, so nothing in-app changes.
  const dParam = (searchParams.d ?? "").trim();
  const offset = /^\d{4}-\d{2}-\d{2}$/.test(dParam)
    ? Math.round(
        (Date.parse(`${dParam}T00:00:00Z`) -
          Date.parse(`${zonedDateKey(new Date().toISOString(), ctx.timeZone)}T00:00:00Z`)) /
          86_400_000)
    : Number(dParam) || 0;
  const from = dayStart(new Date(), ctx.timeZone, offset);
  const to = addDays(from, 1);
  const now = Date.now();
  // The visible week: Monday of whichever week the selected day falls in.
  // Derived from the selected day rather than from today, so paging forward
  // three weeks does not leave the strip behind on this one.
  // Which weekday the selected day is, IN THE STUDIO'S ZONE. Reading
  // getUTCDay() off a zoned midnight is a different day for half the world:
  // Monday 00:00 in Prague is Sunday 23:00 UTC, and the strip would open on
  // the previous week for every studio east of London.
  const WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
  const monthView = searchParams.v === "month";

  // What the strip or the grid needs pips for. In week view that is seven days
  // from the selected week's Monday; in month view it is the whole calendar
  // block, leading and trailing days included, because those cells are drawn
  // and a drawn cell with no pip has to mean "nothing on", not "not asked".
  const monthStart = (() => {
    const parts = new Intl.DateTimeFormat("en-GB", {
      timeZone: ctx.timeZone, day: "numeric",
    }).formatToParts(from);
    return offset - (Number(parts.find((p) => p.type === "day")?.value ?? 1) - 1);
  })();
  const monthStartDow = (() => {
    const d = dayStart(new Date(), ctx.timeZone, monthStart);
    return Math.max(0, WEEKDAYS.indexOf(
      new Intl.DateTimeFormat("en-GB", { timeZone: ctx.timeZone, weekday: "short" }).format(d),
    ));
  })();
  // Week view is now a CONTINUOUS strip, not a paged seven. It spans four weeks
  // back and eight forward around the selected day, so a flick carries and the
  // pips show the studio's rhythm well past the current week — the same window
  // the strip fetches presence for, in one lightweight id+time query.
  const STRIP_PAST = 28;
  const STRIP_LEN = 84;
  const gridFromOffset = monthView ? monthStart - monthStartDow : offset - STRIP_PAST;
  const gridLength = monthView ? 42 : STRIP_LEN;

  const weekStartDay = dayStart(new Date(), ctx.timeZone, gridFromOffset);
  const weekEndDay = addDays(weekStartDay, gridLength);
  // Studio-local day keys for the closure lookup: a closure is written as a
  // date on a wall calendar, so it is compared as one.
  const weekStartKey = zonedDateKey(weekStartDay.toISOString(), ctx.timeZone);
  const weekEndKey = zonedDateKey(weekEndDay.toISOString(), ctx.timeZone);

  // Decision 55 amendment (b): the detailed window spans the whole visible strip
  // (or the month grid) forward to the published horizon, capped at 120 days, and
  // bundles are built for every day in it. So tapping any strip or month-grid day
  // is an instant client swap, not a server navigation; only a tap beyond this
  // range (far-future month paging) falls through to a router.push with a
  // skeleton. The occurrence query naturally returns nothing past the horizon, so
  // the empty tail days are free; next-class pointers come from the loaded data
  // below, with no per-day query.
  const loadWindowLen = loadLen(monthView, gridLength, STRIP_LEN);
  const windowOffsets = windowOffsetsFor(gridFromOffset, loadWindowLen);
  const winFrom = dayStart(new Date(), ctx.timeZone, gridFromOffset);
  const winTo = addDays(winFrom, loadWindowLen);

  // Decision 126 item 4: ONE read for the whole list. member_book_list runs the
  // seventeen reads this page used to make (classes, the week's dots, filters,
  // the member's bookings and check-ins, closures, peak slots, the horizon,
  // holds, free class eligibility and list, banners, pending, dues, flex states
  // and coverage) inside one call, under the member's own row security, and
  // each studio location once. The photo signing runs beside it, in the same wave.
  const [{ data: listRaw }, avatarUrl] = await Promise.all([
    supabase.rpc("member_book_list", {
      p_studio_id: ctx.studioId, p_member_id: ctx.memberId,
      p_from: winFrom.toISOString(), p_to: winTo.toISOString(),
      p_week_from: weekStartDay.toISOString(), p_week_to: weekEndDay.toISOString(),
      p_week_start: weekStartKey, p_week_end: weekEndKey,
    }),
    avatarUrlPromise,
  ]);
  const L = (listRaw ?? {}) as unknown as BookList;
  const locs = L.locations ?? {};
  const occurrences = L.occurrences
    ? L.occurrences.map((o) => ({ ...o, locations: o.location_id ? locs[o.location_id] ?? null : null }))
    : null;
  const week = L.week, types = L.types, instructors = L.instructors, mine = L.mine, closures = L.closures;
  const peak = L.peak, horizonRaw = L.horizon, holds = L.holds, freeElig = L.free_elig;
  const announceRaw = L.announcements, freeListRaw = L.free_list, checkinRows = L.checkins;
  const pendingRows = L.pending, dueRows = L.dues, flexRows = L.flex, coverageRaw = L.coverage;
  // Decision 88 (f). If the read fails, nothing is marked uncovered and the
  // list behaves as today (book_class remains the decision; the refusal line
  // still offers "Pay online").
  const coverage = (coverageRaw ?? null) as { uncovered?: string[]; at_unpaid_cap?: boolean } | null;
  const uncoveredSet = new Set<string>(coverage?.uncovered ?? []);
  const atUnpaidCap = coverage?.at_unpaid_cap === true;
  const deskPayAvailable = ctx.bootstrap?.desk_pay_available !== false;
  const flexMap = new Map(((flexRows ?? []) as {
    occurrence_id: string; paid_count: number; min_bookings: number | null;
    reached_minimum: boolean; committed: boolean; book_by?: string | null;
  }[]).map((f) => [f.occurrence_id, f]));
  const freeFirstEligible = (freeElig as { ok?: boolean } | null)?.ok === true;
  const freeList = ((freeListRaw ?? []) as unknown as {
    occurrence_id: string; name: string; starts_at: string; room_name: string | null;
    instructor_first: string | null; instructor_avatar: string | null;
    headcount: number; capacity: number; free_bookable: boolean;
    occ_flex?: boolean; occ_paid_count?: number | null; occ_min?: number | null;
    occ_reached_minimum?: boolean | null; occ_committed?: boolean | null; occ_book_by?: string | null;
  }[]);
  // Decision 55 follow-up: the Book tab is the free-class picker while the member
  // is eligible and has eligible classes (unless they asked for the full
  // timetable via ?all=1). On the timetable, "Book free" shows only on the rows
  // where it actually works (free-bookable); everything else is the paid Book.
  const showAll = searchParams.all === "1";
  const freeEligibleIds = freeEligibleSet(freeList);
  const freeView = whichView({ freeFirstEligible, eligibleCount: freeList.length, showAll });
  const freeDeepLinkDay = nearestEligibleDay(
    freeList.map((c) => zonedDateKey(c.starts_at, ctx.timeZone)),
    /^\d{4}-\d{2}-\d{2}$/.test((searchParams.d ?? "").trim()) ? (searchParams.d ?? "").trim() : null,
  );
  // BANNER announcements only reach the Book strip; What's-on posts stay Home-only.
  const bannerAnnouncements = ((announceRaw ?? []) as unknown as
    { id: string; kind: string; title: string; link_url: string | null; link_label: string | null }[])
    .filter((a) => a.kind === "banner")
    .map((a): StripItem => ({ id: a.id, title: a.title, linkUrl: a.link_url, linkLabel: a.link_label }));

  const horizon = horizonRaw as unknown as
    { enabled: boolean; published_through?: string | null; next_unpublished?: string | null;
      months?: string[] } | null;
  // Dates, not instants: parsed AS UTC and formatted IN UTC so they round-trip.
  const dateWord = (iso: string, opts: Intl.DateTimeFormatOptions) =>
    new Intl.DateTimeFormat("en-GB", { ...opts, timeZone: "UTC" }).format(new Date(`${iso}T00:00:00Z`));

  // Empty when the studio does not use peak hours at all, so everything below
  // renders exactly as it did before this feature existed.
  const peakOf = new Map((peak ?? []).map((r) => [r.occurrence_id, r]));
  // Seats held for the waitlist (§4.2). Subtracted from the visible spaces
  // below, so a held-full class reads as full rather than bookable.
  const holdsOf = new Map((holds ?? []).map((r) => [r.occurrence_id, r.held]));
  // The peak line is per-day now and lives in each DayBundle (resetsOnFor);
  // `period_end` is still parsed and formatted in UTC there so it round-trips.

  const byOcc = new Map((mine ?? []).map((b) => [b.occurrence_id, b]));
  // Decision 68: which of this day's classes the member has checked in to, and
  // which booked flex classes are still awaiting confirmation (Decision 21).
  const checkedInSet = new Set(((checkinRows ?? []) as { occurrence_id: string }[])
    .map((r) => r.occurrence_id));
  // Decision 21 / Decision 30: "Waiting for confirmation" covers two states. A
  // flex-pending booking carries its cutoff (pending_until set) and shows "· by
  // {deadline}"; a free-first PROVISIONAL seat carries none (null) and stays
  // bare — it confirms the moment the class is on, so a deadline would mislead.
  // Keep the value, not just presence, so the Book list can tell them apart the
  // way Home and the class page already do.
  // Decision 103(c): member_pending_bookings now carries the booking status and,
  // for a RESERVATION HOLD (pending_payment comp), its expiry. A hold is shown
  // as "Payment pending", never as a booked flex. Split the rows accordingly.
  type PendRow = { occurrence_id: string; booking_id: string | null; status: string;
                   hold_until: string | null; pending_until: string | null };
  const holdMap = new Map<string, { bookingId: string | null; holdUntil: string | null }>();
  const flexPendingMap = new Map<string, string | null>(); // occ -> pending_until (flex deadline)
  // Decision 88 (e): an online checkout hold, with the time it ends.
  const checkoutHoldMap = new Map<string, { bookingId: string | null; holdUntil: string }>();
  for (const r of (pendingRows ?? []) as PendRow[]) {
    if (r.status === "pending_payment") {
      holdMap.set(r.occurrence_id, { bookingId: r.booking_id, holdUntil: r.hold_until });
    } else if (r.status === "checkout_hold") {
      if (r.hold_until) checkoutHoldMap.set(r.occurrence_id, { bookingId: r.booking_id, holdUntil: r.hold_until });
    } else {
      flexPendingMap.set(r.occurrence_id, r.pending_until);
    }
  }
  // Decision 103(d): existing free bookings that owe the fee -> the pay-to-keep
  // row line. The deadline is the cancellation cut-off (start minus the cut-off).
  const dueMap = new Map<string, number>(
    ((dueRows ?? []) as { occurrence_id: string; fee_cents: number }[])
      .map((d) => [d.occurrence_id, d.fee_cents]));

  // Initial filter state; the client filters the fetched week in place now.
  const typeFilter = searchParams.type ?? "";
  const instFilter = searchParams.instructor ?? "";

  const qs = (over: Record<string, string | number | undefined>) => {
    const p = new URLSearchParams();
    const merged = { d: offset, v: monthView ? "month" : undefined,
                     type: typeFilter || undefined, instructor: instFilter || undefined,
                     all: showAll ? "1" : undefined, ...over };
    for (const [k, v] of Object.entries(merged)) {
      if (v !== undefined && v !== "" && !(k === "d" && v === 0)) p.set(k, String(v));
    }
    const q = p.toString();
    return q ? `/book?${q}` : "/book";
  };

  // Which days in the visible strip have anything on (the 84-day pip query).
  const busy = new Set((week ?? []).map((o: { starts_at: string }) => zonedDateKey(o.starts_at, ctx.timeZone)));
  const todayKey = zonedDateKey(new Date().toISOString(), ctx.timeZone);
  const selectedKey = zonedDateKey(from.toISOString(), ctx.timeZone);

  // "We're closed" and "draft month" for ANY day key — per day now that the
  // whole window is handed to the client. Decision 74 / Decision 25.
  const closureFor = (key: string) => {
    const c = (closures ?? []).find((c) => c.starts_on <= key && c.ends_on >= key);
    if (!c) return null;
    return {
      timeRange: c.starts_at_time ? `Closed ${c.starts_at_time.slice(0, 5)}–${c.ends_at_time?.slice(0, 5)}` : null,
      reason: c.reason,
      untilText: c.ends_on !== c.starts_on ? c.ends_on : null,
    };
  };
  const draftFor = (key: string) => {
    const monthKey = `${key.slice(0, 7)}-01`;
    const isDraft =
      horizon?.enabled === true && horizon.next_unpublished != null &&
      monthKey >= horizon.next_unpublished.slice(0, 10) &&
      !(horizon.months ?? []).includes(monthKey);
    if (!isDraft) return null;
    return {
      label: dateWord(monthKey, { month: "long" }),
      through: horizon?.published_through ? dateWord(horizon.published_through, { day: "numeric", month: "long" }) : null,
    };
  };

  // Which month the selected day falls in, so a leading or trailing cell in
  // the grid can be dimmed rather than pretending to belong here.
  //
  // NUMBERS, not strings. An Intl field is formatted in the context of the
  // whole option set, not on its own: month:"numeric" alone gives "9", and the
  // same option beside a weekday and a day gives "09". Comparing the two as
  // text matched on no day of any month, so every cell in the grid rendered as
  // though it belonged to the next one.
  const selectedMonth = Number(new Intl.DateTimeFormat("en-GB", {
    timeZone: ctx.timeZone, month: "numeric",
  }).format(from));

  const days: MonthDay[] = Array.from({ length: gridLength }, (_, i) => {
    const dayOffset = gridFromOffset + i;
    const d = dayStart(new Date(), ctx.timeZone, dayOffset);
    const key = zonedDateKey(d.toISOString(), ctx.timeZone);
    const parts = new Intl.DateTimeFormat("en-GB", {
      timeZone: ctx.timeZone, weekday: "short", day: "numeric", month: "numeric",
    }).formatToParts(d);
    return {
      offset: dayOffset,
      dayOfMonth: Number(parts.find((p) => p.type === "day")?.value ?? 0),
      weekdayLabel: (parts.find((p) => p.type === "weekday")?.value ?? "").slice(0, 3),
      hasClasses: busy.has(key),
      isToday: key === todayKey,
      isSelected: key === selectedKey,
      isPast: key < todayKey,
      inMonth: Number(parts.find((p) => p.type === "month")?.value ?? 0) === selectedMonth,
    };
  });

  const monthLabel = new Intl.DateTimeFormat("en-GB", {
    timeZone: ctx.timeZone, month: "long", year: "numeric",
  }).format(from);

  const minutes = (a: string, b: string | null) =>
    b ? Math.round((new Date(b).getTime() - new Date(a).getTime()) / 60000) : null;

  // Decision 30 / booking window. A class further ahead than booking_window_days
  // cannot be booked yet — so it renders "Opens for booking on {date}" (the
  // start minus the window) rather than a Book button that would refuse on tap.
  // Decision 36: a null window means member_bootstrap returned no
  // booking_window_days — the studio has no settings row (a provisioning bug),
  // since the column is NOT NULL default 30 and a plan only ever raises it. The
  // screen must NOT invent 30. Fail loudly in dev; in production fall back to
  // book_class's own reading of a null window — no limit — never a made-up 30.
  if (settings.bookingWindowDays == null && process.env.NODE_ENV !== "production") {
    throw new Error(
      "member booking window is null: member_bootstrap returned no booking_window_days " +
        "(studio_settings missing?). The screen must not invent 30. Fix the data.",
    );
  }
  const windowMs =
    settings.bookingWindowDays == null
      ? Number.POSITIVE_INFINITY
      : settings.bookingWindowDays * 86_400_000;
  const dayLabel = (iso: string) =>
    new Intl.DateTimeFormat("en-GB", {
      weekday: "long", day: "numeric", month: "long", timeZone: ctx.timeZone,
    }).format(new Date(iso));

  // The rules stay here, in SQL and the reader; the client only flips the card.
  // Every state a row can be in is resolved on the server and handed over as a
  // plain descriptor — peak-blocked, holding a paid seat, the free-cancellation
  // note, whether this is the last peak class of the period — so the client
  // never recomputes any of the peak/flex/publication logic. Built for the WHOLE
  // window and grouped by day, so day switching is a client swap, not a refetch.
  const keyByOffset = new Map<number, string>(
    windowOffsets.map((o) => [o, zonedDateKey(dayStart(new Date(), ctx.timeZone, o).toISOString(), ctx.timeZone)]));
  const offsetByKey = new Map<string, number>([...keyByOffset.entries()].map(([o, k]) => [k, o]));
  const rowsByOffset = new Map<number, Row[]>();
  for (const o of occurrences ?? []) {
    const dayOffset = offsetByKey.get(zonedDateKey(o.starts_at, ctx.timeZone));
    if (dayOffset === undefined) continue;
    const booking = byOcc.get(o.id);
    // 'attended' is a booked seat that has been checked in (Decision 68).
    const booked = booking?.status === "booked" || booking?.status === "attended";
    const waiting = booking?.status === "waitlisted";
    // Decision 103(c): a reservation hold (pending_payment comp) comes from
    // member_pending_bookings, not the bookings query (which excludes it).
    const hold = holdMap.get(o.id) ?? null;
    // Decision 88 (e): a checkout hold reads "Holding your spot" with Pay now.
    const ckHold = checkoutHoldMap.get(o.id) ?? null;
    const holding = !!hold || !!ckHold;
    const checkedIn = checkedInSet.has(o.id) || booking?.status === "attended";
    const pendingUntil = flexPendingMap.get(o.id) ?? null;
    // Decision 103(d): a booked free booking that owes the fee -> pay-to-keep.
    const dueFee = booked ? (dueMap.get(o.id) ?? null) : null;
    const dueDeadline = dueFee != null
      ? fmtDeadlineShort(
          new Date(new Date(o.starts_at).getTime() - settings.cancellationCutoff * 60_000).toISOString(),
          ctx.timeZone, ctx.timeFormat)
      : null;
    const loc = (o as unknown as { locations?: { latitude: number | null;
      longitude: number | null; self_checkin_requires_location: boolean } | null }).locations ?? null;
    const selfCheckinAvailable = loc
      ? (loc.self_checkin_requires_location === false || (loc.latitude != null && loc.longitude != null))
      : false;
    const held = holdsOf.get(o.id) ?? 0;
    const spaces = Math.max(0, o.capacity - o.booked_count - held);
    const full = spaces <= 0;
    const past = new Date(o.starts_at).getTime() < now;
    const mins = minutes(o.starts_at, o.ends_at);
    const pk = peakOf.get(o.id);
    const isPeak = pk?.is_peak ?? false;
    const remaining = pk?.remaining ?? null;
    const peakBlocked = isPeak && remaining !== null && remaining !== undefined
      && remaining <= 0 && !booked && !waiting && !holding;
    const cutoffAt = new Date(new Date(o.starts_at).getTime() - settings.cancellationCutoff * 60_000);
    const insideFreeWindow = Date.now() < cutoffAt.getTime();
    const peakCancelNote = booked && isPeak && remaining !== null && remaining !== undefined
      ? insideFreeWindow
        ? `Free until ${fmtTime(cutoffAt.toISOString(), ctx.timeZone, ctx.timeFormat)}, then your peak class comes back`
        : "Cancelling now still uses your peak class"
      : null;
    const outOfWindow = !past && !booked && !waiting && !holding
      && new Date(o.starts_at).getTime() > now + windowMs;
    const opensOn = outOfWindow
      ? dayLabel(new Date(new Date(o.starts_at).getTime() - windowMs).toISOString())
      : null;
    // Decision 100 (c) (2): inside the booking cut-off the Book button reads
    // "Booking closed" with the time it closed, before anyone taps it.
    const cut = bookingClosed({ startsMs: new Date(o.starts_at).getTime(), cutoffMin: settings.bookingCutoff, nowMs: now });
    const closedNow = cut.closed && !past && !booked && !waiting && !holding;
    const base: Row["base"] = past ? "past" : hold ? "reservationHold" : ckHold ? "holding" : booked ? "booked"
      : waiting ? "waiting" : outOfWindow ? "future" : closedNow ? "closed" : peakBlocked ? "peakBlocked" : full ? "full" : "none";
    const row: Row = {
      id: o.id,
      classTypeId: o.class_type_id ?? null,
      instructorId: o.instructor_id ?? null,
      bookingId: hold?.bookingId ?? ckHold?.bookingId ?? booking?.id ?? null,
      checkoutHold: !!ckHold,
      // Decision 88 (f): Book opens the checkout when this member is not
      // covered and cannot pay at the desk (the free first class row is
      // decided in DayClasses, before this).
      bookToCheckout: listBookRoute({
        covered: !uncoveredSet.has(o.id), deskPayAvailable, atUnpaidCap,
      }) === "checkout",
      heldUntilLabel: ckHold ? fmtTime(ckHold.holdUntil, ctx.timeZone, ctx.timeFormat) : null,
      bookingStatus: booking?.status ?? null,
      checkedIn,
      flexPending: flexPendingMap.has(o.id),
      pendingLabel: pendingUntil ? fmtDeadlineShort(pendingUntil, ctx.timeZone, ctx.timeFormat) : null,
      holdUntil: hold?.holdUntil ?? null,
      dueFee,
      dueDeadline,
      startsAt: o.starts_at,
      endsAt: o.ends_at ?? null,
      selfCheckinAvailable,
      name: o.name,
      href: `/class/${o.id}?t=${o.class_type_id}`,
      startLabel: fmtTime(o.starts_at, ctx.timeZone, ctx.timeFormat),
      endLabel: o.ends_at ? fmtTime(o.ends_at, ctx.timeZone, ctx.timeFormat) : null,
      durationLabel: mins ? `${mins} min` : "",
      instructor: o.instructors?.display_name ?? null,
      // Decision 139: no coach yet in a month opened early.
      coachTba: o.coach_tba === true ? studioName : null,
      // Decision 126 (b): the coach and class photos come from one lookup
      // (L.photos), applied by BookWeek, not carried on every row.
      // Decision 126: what the class sheet paints from on the tap.
      capacity: o.capacity, bookedCount: o.booked_count, waitlistCount: o.waitlist_count ?? null,
      imageFocusX: o.class_types?.image_focus_x ?? null, imageFocusY: o.class_types?.image_focus_y ?? null,
      room: o.rooms?.name ?? null,
      isPeak,
      // Decision 22 amendment: a core (or always-runs) class is tinted with an
      // "Always runs" chip, only when the studio runs guarantees.
      alwaysRuns: showsAlwaysRuns(settings.guaranteesEnabled, {
        tier: (o as { guarantee_tier?: string | null }).guarantee_tier ?? null,
        flex: (o as { flex?: boolean | null }).flex ?? null,
        seriesTier: (o as { class_series?: { guarantee_tier?: string | null } | null }).class_series?.guarantee_tier ?? null,
        seriesFlex: (o as { class_series?: { flex?: boolean | null } | null }).class_series?.flex ?? null,
      }),
      flexState: flexMap.has(o.id) ? {
        tier: "flex",
        paid: flexMap.get(o.id)!.paid_count,
        min: flexMap.get(o.id)!.min_bookings,
        reached: flexMap.get(o.id)!.reached_minimum,
        committed: flexMap.get(o.id)!.committed,
        bookBy: flexMap.get(o.id)!.book_by ?? null,
      } : null,
      base,
      spaces,
      waitlistPosition: booking?.waitlist_position ?? null,
      waitlistEnabled: settings.waitlistEnabled,
      heldSeats: held,
      confirmLast: isPeak && remaining === 1,
      peakCancelNote,
      opensOn,
      closedLine: closedNow && cut.closesMs != null
        ? bookingClosedLine(fmtTime(new Date(cut.closesMs).toISOString(), ctx.timeZone, ctx.timeFormat))
        : null,
    };
    rowsByOffset.set(dayOffset, [...(rowsByOffset.get(dayOffset) ?? []), row]);
  }

  // The peak reset date (period_end + 1 day), parsed and formatted in UTC.
  const resetsOnFor = (periodEnd: string | null | undefined) => {
    if (!periodEnd) return null;
    const d = new Date(`${periodEnd}T00:00:00Z`);
    d.setUTCDate(d.getUTCDate() + 1);
    return new Intl.DateTimeFormat("en-GB", { weekday: "long", day: "numeric", month: "long", timeZone: "UTC" }).format(d);
  };

  // Decision 30 / 55(b): an empty FUTURE day points at the next day in the loaded
  // window with classes, computed from the already-loaded occurrences with NO
  // per-day query. The window reaches the published horizon, so the next class is
  // in it or there is none to point at. Past empty days get no pointer.
  const emptyWindowDays = windowOffsets.filter((o) => {
    const key = keyByOffset.get(o)!;
    return o >= 0 && !(rowsByOffset.get(o)?.length) && !closureFor(key) && !draftFor(key);
  });
  const daysWithRows = windowOffsets
    .filter((o) => (rowsByOffset.get(o)?.length ?? 0) > 0)
    .sort((a, b) => a - b);
  const nextByOffset = new Map<number, { dateText: string; count: number; offset: number }>();
  for (const o of emptyWindowDays) {
    const nd = daysWithRows.find((x) => x > o);
    if (nd === undefined) continue;
    nextByOffset.set(o, {
      dateText: dateWord(keyByOffset.get(nd)!, { weekday: "long", day: "numeric", month: "long" }),
      count: rowsByOffset.get(nd)!.length, offset: nd,
    });
  }

  const bundles: DayBundle[] = windowOffsets.map((o) => {
    const dayRows = rowsByOffset.get(o) ?? [];
    const key = keyByOffset.get(o)!;
    const closed = closureFor(key);
    const draft = draftFor(key);
    const daySlot = dayRows.map((r) => peakOf.get(r.id)).find((r) => r?.is_peak && r?.remaining !== null);
    const peakLine = daySlot
      ? { remaining: daySlot.remaining, allowance: daySlot.allowance, resetsOn: resetsOnFor(daySlot.period_end) }
      : null;
    return {
      offset: o,
      rows: dayRows,
      peakLine,
      closed,
      draftMonthLabel: draft?.label ?? null,
      draftThroughText: draft?.through ?? null,
      nextClass: (!dayRows.length && !closed && !draft) ? (nextByOffset.get(o) ?? null) : null,
    };
  });

  // The 84-day strip with hrefs precomputed (for out-of-window days). Only the
  // current view's day set is shown; the Week/Month toggle is a navigation.
  const stripDaysOut = days.map((d) => ({ ...d, href: qs({ d: d.offset }) }));

  // Decision 25: the published-horizon banner (global), rendered on the server
  // and handed to the client so it never reformats a date.
  const horizonText: HorizonText = horizon?.enabled ? {
    publishedThrough: horizon.published_through ? dateWord(horizon.published_through, { day: "numeric", month: "long" }) : null,
    nextUnpublished: horizon.published_through && horizon.next_unpublished ? dateWord(horizon.next_unpublished, { month: "long" }) : null,
  } : null;
  const horizonNode = <BookHorizon text={horizonText} />;

  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl} studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}>
      {/* Decision 94: a phone number is required. Book opens on the same
          cannot-be-dismissed sheet when one is missing. */}
      {!settings.hasPhone && <PhoneSheet />}
      {/* Decision 126 (b): only the timetable is kept for the next tap. */}
      {(!settings.hasPhone || freeView === "picker") && <DropBookCache />}
      {/* The studio's banner announcements — the tenant's own one-line message
          where members choose a class. The free-first offer is no longer a
          built-in banner (Decision 27 amendment); the "Book — first class free"
          row buttons still carry it while this member is eligible. */}
      <AnnounceStrip items={bannerAnnouncements} />
      {/* Decision 116: private sessions in the studio's free gaps. */}
      {settings.privateSessionsEnabled && (
        <Link href="/book/private" className="m-card m-press mb-4 flex items-center justify-between px-4 py-3">
          <span>
            <span className="m-body block font-semibold text-ink">Private sessions</span>
            <span className="m-sub text-ink-2">1:1, Duo or Trio</span>
          </span>
          <span className="m-sub font-semibold text-ink" aria-hidden>›</span>
        </Link>
      )}
      {/* Decision 55 follow-up: while eligible and unpicked, the Book tab IS the
          free-class picker (the primary view); ?all=1 shows the full timetable,
          where "Book free" appears only on the rows it works on. */}
      {freeView === "picker" ? (
        <FreeClassList
          classes={freeList} timeZone={ctx.timeZone} timeFormat={ctx.timeFormat}
          studioName={studioName}
          bookFirstFree={bookFirstFree}
          heading="Book your free class"
          coreOnly={settings.freeFirstCoreOnly}
          fullTimetableHref={qs({ all: "1" })}
          initialDayKey={freeDeepLinkDay}
          reservationFeeLabel={settings.memberFeeCents > 0
            ? formatMoney(settings.memberFeeCents, settings.currency) : null}
          guaranteesEnabled={settings.guaranteesEnabled}
        />
      ) : (
      <>
      {freeFirstEligible && freeList.length > 0 && (
        <Link href={qs({ all: undefined })}
              className="mb-3 inline-block text-[13px] text-lime-text underline underline-offset-4">
          ← Back to your free class
        </Link>
      )}
      {/* Decision 126: the clock the sheet paints in, and the member's last
          action (a change drops every cached sheet); the list refreshes in place
          when the app comes back after a minute or more in the background. */}
      <SheetData timeZone={ctx.timeZone} timeFormat={ctx.timeFormat}
                 waitlistEnabled={settings.waitlistEnabled} version={L.last_action ?? null} />
      <BookWeek
        bundles={bundles}
        initialOffset={offset}
        stripDays={stripDaysOut}
        monthDays={days}
        monthView={monthView}
        monthLabel={monthLabel}
        showAll={showAll}
        horizon={horizonNode}
        types={(types ?? []).map((t) => ({ id: t.id, label: t.name }))}
        instructors={(instructors ?? []).map((i) => ({ id: i.id, label: i.display_name }))}
        initialType={typeFilter}
        initialInstructor={instFilter}
        bookClass={bookClass}
        bookFirstFree={bookFirstFree}
        freeFirstEligible={freeFirstEligible}
        freeEligibleIds={[...freeEligibleIds]}
        selfCheckIn={selfCheckIn}
        startCheckout={startCheckout}
        payAtDesk={ctx.bootstrap?.desk_pay_available === false ? null : payAtDesk}
        cancelBooking={cancelBooking}
        currency={settings.currency}
        opensBeforeMin={settings.checkinOpensBefore}
        closesAfterMin={settings.checkinClosesAfter}
        photos={L.photos ?? null}
        cache={settings.hasPhone ? {
          studioId: ctx.studioId, memberId: ctx.memberId, version: L.last_action ?? null, timeZone: ctx.timeZone,
          horizonText, banners: bannerAnnouncements, privateSessions: !!settings.privateSessionsEnabled,
          backToFreeHref: freeFirstEligible && freeList.length > 0 ? qs({ all: undefined }) : null,
        } : null}
      />
      </>
      )}
    </MemberShell>
  );
}

/** Decision 126: what member_book_list returns (the shapes the seventeen reads had). */
type BookOcc = {
  id: string; name: string; starts_at: string; ends_at: string | null; capacity: number;
  booked_count: number; waitlist_count: number | null; class_type_id: string | null;
  instructor_id: string | null; guarantee_tier: string | null; flex: boolean | null;
  location_id: string | null;
  instructors: { display_name: string } | null;
  coach_tba?: boolean | null;
  class_types: { image_focus_x: number | null; image_focus_y: number | null } | null;
  class_series: { guarantee_tier: string | null; flex: boolean | null } | null;
  rooms: { name: string | null } | null;
};
type BookList = {
  occurrences: BookOcc[] | null;
  locations: Record<string, { latitude: number | null; longitude: number | null; self_checkin_requires_location: boolean }> | null;
  week: { id: string; starts_at: string }[] | null;
  types: { id: string; name: string }[] | null;
  instructors: { id: string; display_name: string }[] | null;
  mine: { id: string; status: string; occurrence_id: string; waitlist_position: number | null }[] | null;
  closures: { starts_on: string; ends_on: string; starts_at_time: string | null; ends_at_time: string | null; reason: string }[] | null;
  peak: { occurrence_id: string; is_peak: boolean; remaining: number | null; allowance: number; period_start: string; period_end: string }[] | null;
  horizon: unknown;
  holds: { occurrence_id: string; held: number }[] | null;
  free_elig: unknown;
  announcements: unknown;
  free_list: unknown;
  checkins: { occurrence_id: string }[] | null;
  pending: unknown;
  dues: unknown;
  flex: unknown;
  coverage: unknown;
  /** Decision 126 (b): the coach and class photo URLs, once. */
  photos: BookPhotos | null;
  last_action: string | null;
};
