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

export type SubmitState = { ok: boolean; message: string } | null;

/** Decision 134 (b): the sentence from the database (PT400/PT409 carry the creator's wording). */
function refusal(error: { code?: string; message?: string } | null): string {
  if (error && (error.code === "PT400" || error.code === "PT409") && error.message) return error.message;
  if (error?.code === "PT403") return "This is not your creator entry.";
  return "That could not be saved. Try again.";
}

/** The post: the campaign's links and the story screenshot (already uploaded browser to bucket). */
export async function submitPost(applicantId: string, reelUrl: string | null, postUrl: string | null,
                                 storyPath: string | null): Promise<SubmitState> {
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_submit_post", {
    p_applicant_id: applicantId, p_reel_url: reelUrl ?? undefined, p_post_url: postUrl ?? undefined,
    p_story_path: storyPath ?? undefined,
  });
  if (error) return { ok: false, message: refusal(error) };
  revalidatePath("/creator");
  return { ok: true, message: "Thank you, your post is in." };
}

/** The insights: 1 to 4 screenshots (already uploaded) and the optional numbers. */
export async function submitInsights(applicantId: string, paths: string[],
                                     n: { views: number | null; reach: number | null; likes: number | null;
                                          saves: number | null; shares: number | null }): Promise<SubmitState> {
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_submit_insights", {
    p_applicant_id: applicantId, p_paths: paths,
    p_views: n.views ?? undefined, p_reach: n.reach ?? undefined, p_likes: n.likes ?? undefined,
    p_saves: n.saves ?? undefined, p_shares: n.shares ?? undefined,
  });
  if (error) return { ok: false, message: refusal(error) };
  revalidatePath("/creator");
  return { ok: true, message: "Thank you, your insights are in." };
}

/** Decision 134 (c): a winner's Reel link for one prize visit (own entry only). */
export async function submitVisitReel(visitId: string, reelUrl: string): Promise<SubmitState> {
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_submit_visit_reel", { p_visit_id: visitId, p_reel_url: reelUrl });
  if (error) return { ok: false, message: refusal(error) };
  revalidatePath("/creator");
  return { ok: true, message: "Thank you, your Reel is in." };
}
