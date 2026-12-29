import type { SupabaseClient } from "@supabase/supabase-js";
import FlexOfferCard from "@/components/member/flex-offer";
import type { FlexOffer } from "@/lib/flex-nudge";

/**
 * Decision 154 — the Home cards. Only bookings that could carry an offer are
 * asked about: a booked flex class in the next two days, or a booking whose
 * class was cancelled under its minimum and has not started yet. For most
 * members that is nothing, and nothing renders.
 */
export default async function FlexOffersHome({
  supabase, memberId,
}: {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  supabase: SupabaseClient<any>;
  memberId: string;
}) {
  const now = new Date();
  const until = new Date(now.getTime() + 2 * 24 * 3600 * 1000);
  const { data } = await supabase
    .from("bookings")
    .select("id, status, class_occurrences!inner(id, flex, status, starts_at, cancellation_cause)")
    .eq("member_id", memberId)
    .in("status", ["booked", "cancelled"])
    .gt("class_occurrences.starts_at", now.toISOString())
    .lt("class_occurrences.starts_at", until.toISOString())
    .eq("class_occurrences.flex", true)
    .order("id")
    .limit(12);

  type Row = { id: string; status: string;
    class_occurrences: { id: string; flex: boolean; status: string; starts_at: string; cancellation_cause: string | null } };
  const rows = ((data ?? []) as unknown as Row[]).filter((r) => {
    const o = r.class_occurrences;
    if (!o) return false;
    if (r.status === "booked") return o.status === "scheduled";
    return o.status === "cancelled" && o.cancellation_cause === "unmet_minimum";
  }).sort((a, b) => a.class_occurrences.starts_at.localeCompare(b.class_occurrences.starts_at) || a.id.localeCompare(b.id));
  if (rows.length === 0) return null;

  const offers = await Promise.all(rows.slice(0, 4).map(async (r) => {
    const { data: o } = await supabase.rpc("flex_move_offer", { p_booking_id: r.id });
    return { id: r.id, offer: (o ?? { show: false }) as FlexOffer };
  }));
  const shown = offers.filter((x) => x.offer.show);
  if (shown.length === 0) return null;

  return (
    <>
      {shown.map((x) => (
        <FlexOfferCard key={x.id} bookingId={x.id} initial={x.offer} compact />
      ))}
    </>
  );
}
