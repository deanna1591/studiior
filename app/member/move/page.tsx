import { redirect } from "next/navigation";
import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import MovePanel from "@/components/member/move-panel";
import { moveMyBooking } from "../actions";
import { orderRescueCards, type RescueCard } from "@/lib/flex-rescue";
import { fmtDayLong } from "@/lib/time";
import FlexOfferCard from "@/components/member/flex-offer";
import type { FlexOffer } from "@/lib/flex-nudge";

export const dynamic = "force-dynamic";

/**
 * Decision 95 — the flex-rescue move page. A member arrives here from a rescue
 * email's "Move me to this class" button (login-gated: /move?booking=X&target=Y).
 * The GET only renders; the move itself is a Server Action the client fires, so
 * an email link prefetch never mutates. Below the result sits the same list of
 * core classes, so a refusal still leads somewhere.
 */
export default async function MovePage({
  searchParams,
}: {
  searchParams: { booking?: string; target?: string; from?: string };
}) {
  const { ctx, supabase, studioName, logoUrl, preset, accent, openOffers, memberName, avatarUrl } =
    await memberScreen();

  const bookingId = (searchParams.booking ?? "").trim();
  const targetId = (searchParams.target ?? "").trim() || null;

  // The member reads their OWN booking (RLS). From it, the source class to list
  // alternatives for. A booking that is not theirs or not live gives no list.
  let sourceOcc: string | null = null;
  let srcName = "your flex class";
  if (bookingId) {
    const { data: b } = await supabase
      .from("bookings")
      .select("occurrence_id, status, class_occurrences(name, class_type_id, class_types(name))")
      .eq("id", bookingId)
      .eq("member_id", ctx.memberId)
      .maybeSingle();
    if (b?.occurrence_id) {
      sourceOcc = b.occurrence_id as string;
      const occ = b.class_occurrences as { name?: string | null; class_types?: { name?: string | null } | null } | null;
      srcName = occ?.name || occ?.class_types?.name || srcName;
    }
  }

  // Decision 154: with the studio's nudge on and this booking carrying an offer,
  // the page shows that offer. Nothing moves until the member taps "Move me".
  let offer: FlexOffer = { show: false };
  if (sourceOcc && bookingId) {
    const { data: o } = await supabase.rpc("flex_move_offer", { p_booking_id: bookingId });
    if (o) offer = o as unknown as FlexOffer;
  }
  const from = searchParams.from === "email" || searchParams.from === "push" ? searchParams.from : "app";
  if (offer.show) {
    return (
      <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl} studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}>
        <div className="pb-24">
          <h1 className="m-head mb-3 text-[22px] text-ink">{offer.cancelled ? "Classes that will run" : (offer.options ?? []).length > 0 ? "Move your booking" : "Your booking"}</h1>
          <FlexOfferCard bookingId={bookingId} initial={offer} source={from} targetId={targetId} />
        </div>
      </MemberShell>
    );
  }

  // A booking the offer already moved: an old link lands on the class it is in now.
  if (bookingId) {
    const { data: nudge } = await supabase.from("flex_nudges")
      .select("moved_at, moved_to_occurrence_id").eq("booking_id", bookingId).maybeSingle();
    if (nudge?.moved_at && nudge.moved_to_occurrence_id) {
      const { data: bk } = await supabase.from("bookings").select("occurrence_id, status")
        .eq("id", bookingId).maybeSingle();
      if (bk?.status === "booked" && bk.occurrence_id === nudge.moved_to_occurrence_id) {
        redirect(`/class/${bk.occurrence_id}?moved=1`);
      }
    }
  }

  let cards: RescueCard[] = [];
  if (sourceOcc) {
    const { data } = await supabase.rpc("core_classes_for_rescue", {
      p_occurrence_id: sourceOcc, p_booking_id: bookingId || undefined });
    cards = orderRescueCards(
      (data ?? []).map((r: Record<string, unknown>) => ({
        occurrence_id: r.occurrence_id as string,
        name: r.name as string,
        starts_at: r.starts_at as string,
        day_label: (r.day_label as string) || fmtDayLong(r.starts_at as string, ctx.timeZone),
        time_label: r.time_label as string,
        coach_first: (r.coach_first as string) || "",
        n_booked: Number(r.n_booked ?? 0),
        spots_left: Number(r.spots_left ?? 0),
        label: (r.label as string) ?? null,
      })),
    );
  }

  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl} studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}>
      <MovePanel
        bookingId={bookingId}
        targetId={targetId}
        sourceName={srcName}
        cards={cards}
        move={moveMyBooking}
      />
    </MemberShell>
  );
}
