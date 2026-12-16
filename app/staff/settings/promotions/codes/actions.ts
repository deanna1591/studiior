"use server";

import { revalidatePath } from "next/cache";
import { getStaffContext, isManagerUp } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { cleanEmailUrl, imageLine } from "@/lib/email-body";

/** Decision 149 (a): the saved picture, made safe for an email, or the sentence that says why not. */
function imageOf(fd: FormData): { url: string } | { error: string } {
  const raw = String(fd.get("image_url") ?? "").trim();
  if (!raw) return { url: "" };
  const l = imageLine(raw, "ticket");
  return l.line ? { url: cleanEmailUrl(raw)! } : { error: l.error ?? "That image link does not work." };
}

export type CodeState = { ok: boolean; message: string; batchId?: string } | null;

function planIds(fd: FormData) { return fd.getAll("plan_ids").map(String).filter(Boolean); }
function productIds(fd: FormData) { return fd.getAll("product_ids").map(String).filter(Boolean); }

/** Decision 120: a batch of unique single-use codes. */
export async function createBatch(_prev: CodeState, fd: FormData): Promise<CodeState> {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return { ok: false, message: "Only owners and managers create codes." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("discount_code_create_batch", {
    p_studio_id: ctx.studioId, p_name: String(fd.get("name") ?? ""), p_pct: Number(fd.get("pct")),
    p_count: Number(fd.get("count")), p_starts: String(fd.get("starts_on") ?? ""), p_ends: String(fd.get("ends_on") ?? ""),
    p_plan_ids: planIds(fd), p_private: fd.get("private_sessions") === "on", p_product_ids: productIds(fd),
  });
  if (error) return { ok: false, message: error.message };
  const r = data as { ok: boolean; message?: string; batch_id?: string; count?: number };
  if (!r.ok) return { ok: false, message: r.message ?? "That didn't work." };
  revalidatePath("/settings/promotions/codes");
  return { ok: true, message: `${r.count} codes made.`, batchId: r.batch_id };
}

/** Decision 120: one owner-chosen code with a maximum number of uses. */
export async function createShared(_prev: CodeState, fd: FormData): Promise<CodeState> {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return { ok: false, message: "Only owners and managers create codes." };
  const image = imageOf(fd);
  if ("error" in image) return { ok: false, message: image.error };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("discount_code_create_shared", {
    p_studio_id: ctx.studioId, p_code: String(fd.get("code") ?? ""), p_name: String(fd.get("name") ?? ""),
    p_pct: Number(fd.get("pct")), p_starts: String(fd.get("starts_on") ?? ""), p_ends: String(fd.get("ends_on") ?? ""),
    p_plan_ids: planIds(fd), p_max_uses: Number(fd.get("max_uses")), p_private: fd.get("private_sessions") === "on",
    p_product_ids: productIds(fd),
  });
  if (error) return { ok: false, message: error.message };
  const r = data as { ok: boolean; message?: string; batch_id?: string; code?: string };
  if (!r.ok) return { ok: false, message: r.message ?? "That didn't work." };
  let late = "";
  if (image.url && r.batch_id) {
    const { data: set, error: e2 } = await supabase.rpc("discount_code_image_set", { p_batch_id: r.batch_id, p_url: image.url });
    if (e2 || !(set as { ok: boolean }).ok) late = " The image link was not saved. Add it on the code's own page.";
  }
  revalidatePath("/settings/promotions/codes");
  return { ok: true, message: `${r.code} is ready.${late}`, batchId: r.batch_id };
}

/** Decision 149 (a): save, change or clear a shared code's image link. Nothing else about the code changes. */
export async function saveImage(batchId: string, _prev: CodeState, fd: FormData): Promise<CodeState> {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return { ok: false, message: "Only owners and managers change codes." };
  const image = imageOf(fd);
  if ("error" in image) return { ok: false, message: image.error };
  const { data, error } = await createClient().rpc("discount_code_image_set", { p_batch_id: batchId, p_url: image.url });
  if (error) return { ok: false, message: "That did not save. Try again." };
  const r = data as { ok: boolean; message?: string };
  if (!r.ok) return { ok: false, message: r.message ?? "That did not save." };
  revalidatePath(`/settings/promotions/codes/${batchId}`);
  return { ok: true, message: image.url ? "Image link saved. New drafts will use it." : "Image link removed." };
}

/** Decision 120: cancel an unused code. */
export async function cancelCode(codeId: string, batchId: string): Promise<{ ok: boolean; message?: string }> {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return { ok: false, message: "Only owners and managers cancel codes." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("discount_code_cancel", { p_code_id: codeId });
  if (error) return { ok: false, message: error.message };
  const r = data as { ok: boolean; message?: string };
  revalidatePath(`/settings/promotions/codes/${batchId}`);
  return r;
}
