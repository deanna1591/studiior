"use server";

import { createClient } from "@/lib/supabase/server";
import { currentSlug } from "@/lib/tenant";

/**
 * Decision 128 part 2/3: the three calls the member app makes inside the native
 * shell. Each runs as the signed-in member through their own session, so the
 * RPCs' own guards decide; a signed-out caller simply gets null/false back.
 */

export type PushState = { studioId: string; bookings: number; coach: boolean } | null;

export async function pushState(): Promise<PushState> {
  const slug = currentSlug();
  if (!slug) return null;
  const { data, error } = await createClient().rpc("my_push_state", { p_slug: slug });
  if (error || !data) return null;
  const d = data as { studio_id?: string; bookings?: number; coach?: boolean };
  // Decision 128 (a): coach is true for an active coach of this studio.
  return d.studio_id ? { studioId: d.studio_id, bookings: Number(d.bookings ?? 0), coach: d.coach === true } : null;
}

export async function registerPushToken(platform: string, token: string, appVersion: string): Promise<boolean> {
  const state = await pushState();
  if (!state) return false;
  const { error } = await createClient().rpc("register_device_token", {
    p_studio_id: state.studioId, p_platform: platform, p_token: token, p_app_version: appVersion,
  });
  return !error;
}

export async function revokePushToken(token: string): Promise<boolean> {
  const { data, error } = await createClient().rpc("revoke_device_token", { p_token: token });
  return !error && Number(data ?? 0) > 0;
}

/** Decision 135: Profile's "Offers and news" switch (studio push broadcasts).
 *  Written on the member's own rows by member_set_push_offers, with an audit row. */
export async function setPushOffers(on: boolean): Promise<boolean> {
  const { error } = await createClient().rpc("member_set_push_offers", { p_on: on });
  return !error;
}

/** Decision 135: a tapped broadcast, recorded once for the member's own row. */
export async function recordBroadcastTap(id: string): Promise<void> {
  if (!/^[0-9a-f-]{36}$/i.test(id)) return;
  await createClient().rpc("push_broadcast_tap", { p_broadcast_id: id });
}
