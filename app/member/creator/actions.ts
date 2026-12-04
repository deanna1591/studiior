"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";

export type FollowersState = { ok: boolean; message: string } | null;

/** Decision 134: the creator enters or confirms their follower count (own entry only). */
export async function saveFollowers(_prev: FollowersState, fd: FormData): Promise<FollowersState> {
  const raw = String(fd.get("followers") ?? "").replace(/[,\s]/g, "");
  const n = Number(raw);
  if (!raw || !Number.isInteger(n) || n < 0) return { ok: false, message: "Enter your follower count as a whole number." };
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_set_followers", {
    p_applicant_id: String(fd.get("applicant_id") ?? ""), p_count: n,
  });
  if (error) return { ok: false, message: "That could not be saved." };
  revalidatePath("/creator");
  return { ok: true, message: "Saved." };
}
