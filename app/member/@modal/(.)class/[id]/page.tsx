import { memberScreen } from "@/lib/member";
import { bookingClosedLabelFor } from "@/lib/booking-closed-label";
import Sheet from "@/components/member/sheet";
import ClassDetailBody from "@/components/member/class-detail-body";
import { loadClassDetail } from "@/app/member/class/[id]/load";
import { formatMoney } from "@/lib/plans";

export const dynamic = "force-dynamic";

/**
 * A class tapped from inside the app, shown as a bottom sheet rather than a new
 * page. This route INTERCEPTS `/class/[id]` — the (.) means "same segment
 * level" — so the tap changes the URL and opens the sheet while the page behind
 * it stays put. A refresh or a shared link does not match the interceptor and
 * falls through to the full page.
 *
 * Same loader and same body as the page: one query, one presentation, no drift.
 */
export default async function ClassSheet({ params, searchParams }: { params: { id: string }; searchParams: { t?: string } }) {
  const { ctx, supabase, settings, preset, accent } = await memberScreen();
  const data = await loadClassDetail(supabase, ctx.memberId, ctx.studioId, params.id, settings.guestPassesEnabled, searchParams?.t ?? null, settings.canInviteGuest, settings.guaranteesEnabled);
  const deskPayAvailable = ctx.bootstrap?.desk_pay_available ?? true;
  // Not found or not visible: show no sheet rather than an empty one. The
  // address bar still reads /class/[id]; a back step closes it.
  if (!data) return null;

  // Decision 35 amendment: waiver at the door (mirrors the page, no drift).
  const { data: cw } = await supabase.rpc("current_waiver", { p_studio_id: ctx.studioId });
  const w = cw as { exists?: boolean; require_waiver?: boolean; signed?: boolean } | null;
  const waiverBlocked = !!(w?.require_waiver && w.exists && !w.signed);

  return (
    <Sheet preset={preset} accent={accent}>
      <ClassDetailBody occ={data.occ} type={data.type} booking={data.booking}
                       timeZone={ctx.timeZone} timeFormat={ctx.timeFormat} waitlistEnabled={settings.waitlistEnabled} guest={data.guest} alwaysRuns={data.alwaysRuns} flexState={data.flexState} freeFirst={data.freeFirst} pending={data.pending}
                       checkedIn={data.checkedIn} checkedInAt={data.checkedInAt} selfCheckinAvailable={data.selfCheckinAvailable}
                       opensBeforeMin={settings.checkinOpensBefore} closesAfterMin={settings.checkinClosesAfter}
                       unpaid={data.unpaid} group={data.group} covered={data.covered}
                       waiverBlocked={waiverBlocked}
                       seatKind={data.seatKind} cutoffMinutes={settings.cancellationCutoff}
                       bookingClosedLabel={bookingClosedLabelFor(data.occ.starts_at, settings.bookingCutoff, ctx.timeZone, ctx.timeFormat)} duplicateHold={data.duplicateHold} holdTime={data.holdTime}
                       deskPayAvailable={deskPayAvailable}
                       reservationHold={data.reservationHold} checkoutHold={data.checkoutHold} due={data.due}
                       reservationFeeLabel={settings.memberFeeCents > 0 ? formatMoney(settings.memberFeeCents, settings.currency) : null}
                       creditCoversFee={settings.memberFeeCents > 0 && settings.reservationCreditCents >= settings.memberFeeCents} />
    </Sheet>
  );
}
