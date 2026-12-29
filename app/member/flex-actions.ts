"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getMemberContext } from "@/lib/auth";
import { moveResultLine } from "@/lib/flex-rescue";
import { flexMoveRefusal, type FlexOffer } from "@/lib/flex-nudge";

// ---------------------------------------------------------------------------
// Decision 154 — the flex rescue offer: read it, record that it was opened,
// and move. flex_move only moves into a class that is in the member's current
// offer; the move itself is the existing shared step.
// ---------------------------------------------------------------------------
export type FlexMoveResult = { ok: boolean; message: string; options?: FlexOffer["options"] };

export async function flexOffer(bookingId: string): Promise<FlexOffer> {
  const ctx = await getMemberContext();
  if (!ctx || !bookingId) return { show: false };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("flex_move_offer", { p_booking_id: bookingId });
  if (error || !data) return { show: false };
  return data as unknown as FlexOffer;
}

export async function flexOpened(bookingId: string, source: "email" | "push" | "app"): Promise<void> {
  const ctx = await getMemberContext();
  if (!ctx || !bookingId) return;
  const supabase = createClient();
  await supabase.rpc("flex_offer_opened", { p_booking_id: bookingId, p_source: source });
}

export async function flexMove(bookingId: string, targetId: string): Promise<FlexMoveResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Please sign in to move your booking." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("flex_move", {
    p_booking_id: bookingId, p_target_occurrence_id: targetId,
  });
  if (error) return { ok: false, message: flexMoveRefusal(null) };
  const r = (data ?? {}) as { ok?: boolean; reason?: string; class_name?: string; day?: string; time?: string;
                              options?: FlexOffer["options"] };
  if (!r.ok) return { ok: false, message: flexMoveRefusal(r.reason), options: r.options };
  revalidatePath("/"); revalidatePath("/book"); revalidatePath("/class");
  return { ok: true, message: moveResultLine({ class_name: r.class_name, day: r.day, time: r.time }) };
}
