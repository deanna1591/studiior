import { buyStudio } from "@/lib/buy-plans";
import { currentMemberOrigin } from "@/lib/tenant";
import { buildIcs, icsFileName, windowState } from "@/lib/plan-ics";

export const dynamic = "force-dynamic";

/**
 * Decision 132 (a): "Add to my calendar" for a plan coming soon. Built by the
 * server from studio_by_slug's plan list (the same anon reader /buy uses), so
 * there is no new function and no new anon surface. 404 for a plan that is
 * not public and active at this studio, or whose sale start is not ahead.
 */
export async function GET(_req: Request, { params }: { params: { plan: string } }) {
  const studio = await buyStudio();
  const plan = studio?.offSale.find((p) => p.id === params.plan) ?? null;
  const origin = currentMemberOrigin();
  if (!studio || !plan || !origin || windowState(plan) !== "before") {
    return new Response("Not found", { status: 404, headers: { "cache-control": "no-store" } });
  }
  const body = buildIcs(
    { id: plan.id, name: plan.name, badge: plan.badge, description: plan.description,
      sale_starts_at: plan.sale_starts_at, sale_ends_at: plan.sale_ends_at },
    { name: studio.name, app_banner_name: studio.app_banner_name, timezone: studio.timezone, time_format: studio.time_format },
    { origin, host: new URL(origin).host },
  );
  return new Response(body, {
    status: 200,
    headers: {
      "content-type": "text/calendar; charset=utf-8",
      "content-disposition": `attachment; filename="${icsFileName(plan, studio)}"`,
      "cache-control": "no-store",
    },
  });
}
