"use server";

import { revalidatePath } from "next/cache";
import { getStaffContext } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";

const BUCKET = "student-ids";

/**
 * Decision 151, 5 (b) and 5 (f): the true delete. The signed-in staff member's
 * own session removes the files through storage, so the bytes go with the
 * record, and only then is the database told. student_photos_cleared forgets a
 * path only when the file is really gone, so nothing is ever orphaned.
 * Returns how many photos are still waiting.
 */
export async function deleteStudentPhotos(studioId: string, paths: string[]): Promise<number> {
  const list = paths.filter((p) => typeof p === "string" && p.startsWith(`${studioId}/`));
  if (list.length === 0) return 0;
  const supabase = createClient();
  await supabase.storage.from(BUCKET).remove(list);
  const { data } = await supabase.rpc("student_photos_cleared", { p_studio_id: studioId, p_paths: list });
  return list.length - (typeof data === "number" ? data : 0);
}

/** One tap: approve or reject, then delete the photo. */
export async function decideStudentId(fd: FormData): Promise<void> {
  const ctx = await getStaffContext();
  if (!ctx) return;
  const id = String(fd.get("check_id") ?? "");
  const approve = String(fd.get("decision") ?? "") === "approve";
  if (!id) return;
  const supabase = createClient();
  const { data, error } = await supabase.rpc("student_check_decide", { p_id: id, p_approve: approve });
  if (!error) {
    const path = (data as { photo_path?: string | null } | null)?.photo_path;
    if (path) await deleteStudentPhotos(ctx.studioId, [path]);
  }
  revalidatePath("/student-ids");
}
