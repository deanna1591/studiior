"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext } from "@/lib/auth";
import { deriveDispatchKey } from "@/lib/push";

export type PushPanelState = { ok: boolean; message: string } | null;

/**
 * Decision 128 part 6: Connect push notifications. Derives this studio's
 * dispatch key in the server runtime from INTEGRATIONS_ENCRYPTION_KEY and hands
 * it to the owner-only set_push_dispatch_key, which keeps it in Vault. The key
 * is never shown, logged or returned.
 */
export async function connectPush(_prev: PushPanelState, _fd: FormData): Promise<PushPanelState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  let key: string;
  try {
    key = deriveDispatchKey(process.env.INTEGRATIONS_ENCRYPTION_KEY ?? "", ctx.studioId);
  } catch {
    return { ok: false, message: "This server is missing its integrations key, so push can't be connected yet." };
  }
  const { error } = await createClient().rpc("set_push_dispatch_key", {
    p_studio_id: ctx.studioId, p_key_hex: key,
  });
  if (error) {
    return { ok: false, message: error.code === "PT403" ? "Only the studio owner can connect push notifications." : error.message };
  }
  revalidatePath("/settings/store-apps");
  return { ok: true, message: "Push notifications are connected." };
}

/** Decision 128 part 10: one push to every phone the owner is signed in on. */
export async function sendTestPush(_prev: PushPanelState, _fd: FormData): Promise<PushPanelState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const { data, error } = await createClient().rpc("push_test_send", { p_studio_id: ctx.studioId });
  if (error) {
    if (error.code === "PT403") return { ok: false, message: "Only the studio owner can send a test push." };
    return { ok: false, message: error.message };
  }
  revalidatePath("/settings/store-apps");
  const n = Number(data ?? 0);
  return {
    ok: true,
    message: `Test push queued for ${n} ${n === 1 ? "phone" : "phones"}. It arrives within a minute; refresh to see the delivery row.`,
  };
}
