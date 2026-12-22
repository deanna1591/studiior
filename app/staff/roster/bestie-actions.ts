"use server";

import { revalidatePath } from "next/cache";
import { getStaffContext } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";

export type BestieDeskState = { ok: boolean; message: string } | null;

/**
 * Decision 151, build 3: the desk checks a student ID at the door.
 * "ID checked" saves the student as verified until the studio date (6 (j));
 * "Not a student" makes that seat the regular price and raises "Owes" (3 (g)).
 * Front desk and up; the database decides, and fixes every amount.
 */
export async function bestieDoorCheck(_prev: BestieDeskState, fd: FormData): Promise<BestieDeskState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const bookingId = String(fd.get("booking_id") ?? "");
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const ok = String(fd.get("answer") ?? "") === "ok";
  const supabase = createClient();
  const { error } = await supabase.rpc("bestie_door_check", { p_booking_id: bookingId, p_ok: ok });
  if (error) {
    return { ok: false, message: error.code === "PT403" ? "Front desk, managers and owners only." : error.message };
  }
  revalidatePath(`/roster/${occurrenceId}`);
  return { ok: true, message: ok ? "Saved. Student verified." : "Saved. This seat is the regular price." };
}

/** The desk collected the difference from the host. Records a payment on the group. */
export async function bestieMarkCollected(_prev: BestieDeskState, fd: FormData): Promise<BestieDeskState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const groupId = String(fd.get("group_id") ?? "");
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const method = String(fd.get("method") ?? "");
  if (!method) return { ok: false, message: "Choose how it was paid." };
  const supabase = createClient();
  const { error } = await supabase.rpc("bestie_mark_collected", {
    p_group_id: groupId, p_method: method, p_note: String(fd.get("note") ?? "") || undefined,
  });
  if (error) {
    return { ok: false, message: error.code === "PT403" ? "Front desk, managers and owners only." : error.message };
  }
  revalidatePath(`/roster/${occurrenceId}`);
  return { ok: true, message: "Marked collected." };
}
