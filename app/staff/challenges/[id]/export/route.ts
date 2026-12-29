import { NextResponse } from "next/server";
import { getStaffContext, isManagerUp } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { staffRewardStatus } from "@/lib/challenge-reward";

export const dynamic = "force-dynamic";
export const fetchCache = "force-no-store";
export const revalidate = 0;

const cell = (v: unknown) => {
  const s = v == null ? "" : String(v);
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};

/**
 * Decision 153 (6): a challenge's finishers as CSV: name, email, completed on,
 * classes counted, reward status, given on, used on. Manager-up, here and in
 * challenge_finishers(). The rows come ordered from SQL and are not re-sorted.
 */
export async function GET(_req: Request, { params }: { params: { id: string } }) {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return new NextResponse("Not allowed", { status: 403 });
  const supabase = createClient();
  const { data, error } = await supabase.rpc("challenge_finishers", { p_challenge_id: params.id });
  if (error || !data) return new NextResponse("Not found", { status: 404 });
  const rows = ((data as { rows?: Record<string, unknown>[] }).rows ?? []);
  const lines = [["name", "email", "completed_on", "classes_counted", "reward_status", "given_on", "used_on"].join(",")]
    .concat(rows.map((r) => [r.name, r.email, r.completed_on, r.classes_counted,
      staffRewardStatus(r.reward_status as string | null) ?? "", r.given_on, r.used_on].map(cell).join(",")));
  return new NextResponse(lines.join("\n") + "\n", {
    headers: {
      "content-type": "text/csv; charset=utf-8", "cache-control": "private, no-store",
      "content-disposition": `attachment; filename="challenge-finishers-${params.id.slice(0, 8)}.csv"`,
    },
  });
}
