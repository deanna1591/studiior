import type { SupabaseClient } from "@supabase/supabase-js";
import { funnelLine, savedLine } from "@/lib/flex-nudge";

/**
 * Decision 154 — the flex rescue funnel for this month: how many nudges went,
 * how many offers were opened, how many bookings moved. Counts only, no names.
 * Shows nothing while the studio's nudge is off and nothing has been recorded.
 */
export default async function FlexRescueCard({
  supabase, studioId,
}: {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  supabase: SupabaseClient<any>;
  studioId: string;
}) {
  const { data } = await supabase.rpc("flex_moves_saved", { p_studio_id: studioId });
  const f = (data ?? null) as { enabled?: boolean; sent?: number; opened?: number; moved?: number; saved?: number } | null;
  if (!f) return null;
  const any = (f.sent ?? 0) + (f.opened ?? 0) + (f.moved ?? 0) > 0;
  if (!f.enabled && !any) return null;
  return (
    <section className="mb-6 rounded-lg border border-line bg-surface px-4 py-3" data-testid="flex-rescue-card">
      <h2 className="section-label text-ink-2">Flex rescue this month</h2>
      <p className="mt-1.5 text-[15px] font-semibold text-ink">{savedLine(f.saved ?? 0)}</p>
      <p className="mt-0.5 text-[13px] leading-[19px] text-ink-2">{funnelLine(f)}</p>
    </section>
  );
}
