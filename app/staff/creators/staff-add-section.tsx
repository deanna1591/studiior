import { createClient } from "@/lib/supabase/server";
import type { StaffAddRow } from "@/lib/creator-staff-add";
import StaffAdd from "./staff-add";

/**
 * Decision 134 (o): the creators staff can add a post or insights for. The
 * function is desk-up and carries no email, score or note. With a campaign and
 * a month it shows that round only.
 */
export default async function StaffAddSection({ studioId, campaignId, month }: {
  studioId: string; campaignId?: string; month?: string;
}) {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("creator_staff_add_board", { p_studio_id: studioId });
  if (error || !data) return <p className="text-[13px] text-coral">The creators list could not be loaded. Refresh to try again.</p>;
  const b = data as unknown as { today: string; rows: StaffAddRow[] };
  const rows = b.rows.filter((r) => (!campaignId || r.campaign_id === campaignId) && (!month || r.round?.slice(0, 7) === month));
  const paths = rows.flatMap((r) => [...(r.post?.uploads ?? []), ...(r.insights?.uploads ?? [])].map((u) => u.path));
  const thumbs: Record<string, string> = {};
  if (paths.length) {
    const { data: signed } = await supabase.storage.from("creator-uploads").createSignedUrls(paths, 3600);
    for (const s of signed ?? []) if (s.path && s.signedUrl) thumbs[s.path] = s.signedUrl;
  }
  return <StaffAdd rows={rows} today={b.today} studioId={studioId} thumbs={thumbs} />;
}
