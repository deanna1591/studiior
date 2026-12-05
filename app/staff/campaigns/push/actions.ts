"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext, isManagerUp } from "@/lib/auth";
import { validateBroadcast } from "@/lib/push-broadcast";
import type { Json } from "@/lib/database.types";

/**
 * Decision 135: studio push broadcasts. Thin wrappers: every rule (manager-up,
 * the audience, the link allow-list, quiet hours, the daily limit) is enforced
 * again inside the database functions.
 */
export type Audience = { kind: string; id?: string | null };
export type Preview = {
  count: number; label: string; send_at: string; origin: string;
  quiet: boolean; day_used: number; day_full: boolean;
};
export type SendInput = {
  title: string; body: string; linkKind: string; linkValue: string | null;
  audience: Audience; sendAt: string | null;
};
export type SendResult =
  | { ok: true; status: string; sent: number; skipped: number; count: number; sendAt: string; quiet: boolean }
  | { error: string };

const say = (m: string) =>
  /PT403/.test(m) ? "Pushes are for owners and managers."
  : m.replace(/^.*?:\s*(?=[A-Z])/, "").replace(/\s*\(.*$/, "");

function audienceJson(a: Audience): Json {
  return a.id ? { kind: a.kind, id: a.id } : { kind: a.kind };
}

export async function previewBroadcast(audience: Audience, sendAt: string | null): Promise<Preview | { error: string }> {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return { error: "Pushes are for owners and managers." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("push_broadcast_preview", {
    p_studio_id: ctx.studioId, p_audience: audienceJson(audience), p_send_at: sendAt ?? undefined,
  });
  if (error) return { error: say(error.message) };
  return data as unknown as Preview;
}

export async function sendBroadcast(input: SendInput, origin: string, planIds: string[]): Promise<SendResult> {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return { error: "Pushes are for owners and managers." };
  const v = validateBroadcast(input, origin, planIds);
  if (!v.ok) return { error: Object.values(v.errors)[0] ?? "Check the push." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("push_broadcast_send", {
    p_studio_id: ctx.studioId,
    p_title: v.values.title,
    p_body: v.values.body,
    p_link_kind: v.values.linkKind,
    p_link_value: (v.values.linkKind === "buy" || v.values.linkKind === "custom") ? (input.linkValue ?? "") : "",
    p_audience: audienceJson(input.audience),
    p_send_at: input.sendAt ?? undefined,
  });
  if (error) return { error: say(error.message) };
  const r = data as { status: string; sent: number; skipped: number; count: number; send_at: string; quiet: boolean };
  revalidatePath("/campaigns/push");
  return { ok: true, status: r.status, sent: r.sent, skipped: r.skipped, count: r.count, sendAt: r.send_at, quiet: r.quiet };
}

export async function cancelBroadcast(id: string): Promise<{ ok: true } | { error: string }> {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return { error: "Pushes are for owners and managers." };
  const supabase = createClient();
  const { error } = await supabase.rpc("push_broadcast_cancel", { p_broadcast_id: id });
  if (error) return { error: say(error.message) };
  revalidatePath("/campaigns/push");
  return { ok: true };
}
