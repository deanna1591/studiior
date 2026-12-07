"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";

/**
 * Decision 42 (c): change class type for this class only, from the Schedule
 * class popup. change_occurrence_type checks manager-up itself; nothing here is
 * the boundary.
 */

export type TypeOption = { id: string; name: string };
export type TypeOptions = { currentId: string | null; options: TypeOption[] } | { error: string };
export type TypeChangeResult =
  | { ok: true; changed: boolean; className: string; notified: number }
  | { ok: false; needsConfirm: true; booked: number; uncovered: string[]; className: string }
  | { ok: false; needsConfirm?: false; message: string };

/** The studio's active class types of the same session kind as this class. */
export async function classTypeOptions(occurrenceId: string): Promise<TypeOptions> {
  const supabase = createClient();
  const { data: occ } = await supabase.from("class_occurrences")
    .select("studio_id, class_type_id, class_types(session_kind)").eq("id", occurrenceId).maybeSingle();
  if (!occ) return { error: "This class could not be read." };
  const kind = (occ.class_types as { session_kind: string } | null)?.session_kind ?? null;
  let q = supabase.from("class_types").select("id, name")
    .eq("studio_id", occ.studio_id).eq("status", "active").order("name");
  if (kind) q = q.eq("session_kind", kind as "group");
  const { data, error } = await q;
  if (error) return { error: "The class types could not be read." };
  return { currentId: occ.class_type_id, options: (data ?? []) as TypeOption[] };
}

export async function changeClassType(occurrenceId: string, classTypeId: string, confirmed: boolean): Promise<TypeChangeResult> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("change_occurrence_type", {
    p_occurrence_id: occurrenceId, p_class_type_id: classTypeId, p_confirmed: confirmed,
  });
  if (error) {
    const known = ["PT403", "PT404", "PT409"].includes(error.code ?? "");
    return { ok: false, message: known ? error.message : "The class type could not be changed." };
  }
  const r = (data ?? {}) as { ok?: boolean; changed?: boolean; needs_confirm?: boolean; booked?: number;
                               uncovered?: string[]; class_name?: string; notified?: number };
  if (r.needs_confirm) {
    return { ok: false, needsConfirm: true, booked: r.booked ?? 0, uncovered: r.uncovered ?? [], className: r.class_name ?? "" };
  }
  if (r.changed) {
    revalidatePath("/schedule");
    revalidatePath(`/roster/${occurrenceId}`);
  }
  return { ok: true, changed: !!r.changed, className: r.class_name ?? "", notified: r.notified ?? 0 };
}
