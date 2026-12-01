import { redirect } from "next/navigation";
import type { memberScreen } from "@/lib/member";
import { classSheetProps, type ClassSheetPayload, type ClassSheetProps } from "@/lib/class-sheet-data";

export type { FreeFirst, Pending } from "@/lib/class-sheet-data";

type Supa = Awaited<ReturnType<typeof memberScreen>>["supabase"];

/**
 * The class sheet's data for the server-rendered full page (a direct load, a
 * refresh or a deep link). Decision 126: ONE call, member_class_sheet, in
 * place of fifteen reads plus current_waiver; the client sheet reads the same
 * call and both turn it into props through lib/class-sheet-data.ts.
 *
 * Returns null when the class is not found OR not visible to this member — the
 * two are deliberately the same answer, so a 404 cannot confirm a class exists
 * at a studio the member has nothing to do with.
 */
export async function loadClassDetail(supabase: Supa, id: string): Promise<ClassSheetProps | null> {
  const { data } = await supabase.rpc("member_class_sheet", { p_occurrence_id: id });
  const props = classSheetProps((data ?? null) as unknown as ClassSheetPayload | null);
  if (props && "privateId" in props) redirect(`/private/${props.privateId}`);
  return props;
}
