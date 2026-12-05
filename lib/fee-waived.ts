import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/database.types";
import { feeWaivedRows } from "@/lib/member-filters";

/**
 * Decision 105 (a) note: the members with the reservation fee waived, the ONE
 * rule behind both Settings' "Members with the fee waived: {n}" and the
 * Members page's Fee waived list. Read from members_list's All set (which
 * already leaves out creator-only, deleted and archived members), every page
 * of it, keeping fee-waived rows and leaving out test accounts.
 */
export async function feeWaivedMembers<R extends { id: string; reservation_fee_waived?: boolean | null }>(
  supabase: SupabaseClient<Database>,
  studioId: string,
  search = "",
  sort = "attention",
): Promise<R[]> {
  const all: R[] = [];
  for (let page = 1; page <= 50; page++) {
    const { data } = await supabase.rpc("members_list", {
      p_studio_id: studioId, p_search: search, p_filter: "all", p_sort: sort, p_page: page,
    });
    const res = (data ?? {}) as { rows?: R[]; page_size?: number };
    const rows = res.rows ?? [];
    all.push(...rows);
    if (rows.length < (res.page_size ?? 500)) break;
  }
  const { data: tests } = await supabase.from("members").select("id")
    .eq("studio_id", studioId).eq("is_test_account", true);
  return feeWaivedRows(all, (tests ?? []).map((t) => t.id));
}
