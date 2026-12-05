import { headers } from "next/headers";
import { createClient } from "@/lib/supabase/server";
import { currentSlug } from "@/lib/tenant";
import { COLD_HEADER, SIDE_HEADER, isShellUserAgent, sideFor } from "@/lib/app-area";
import { PATH_HEADER } from "@/lib/tenant";
import { getMemberContext } from "@/lib/auth";

/** Decision 127 (b): is this request from inside the native shell? (user agent) */
export function inShell(): boolean {
  return isShellUserAgent(headers().get("user-agent"));
}

/** Decision 127 (b): is the signed-in account an active coach at THIS studio? */
export async function isCoachHere(): Promise<boolean> {
  const { data } = await createClient().rpc("my_instructor");
  const ctx = data as { instructor_id?: string; slug?: string } | null;
  return !!ctx?.instructor_id && ctx.slug === currentSlug();
}

/** Decision 127 (b): does the signed-in account have a member row at THIS studio? */
export async function isMemberHere(): Promise<boolean> {
  return !!(await getMemberContext());
}

/** Decision 134 (g): is this request the first page of a new session? */
export function isColdStart(): boolean {
  return headers().get(COLD_HEADER) === "1";
}

/** Decision 134 (g): the side remembered on this device after this request. */
export function rememberedSide(): string | null {
  return headers().get(SIDE_HEADER) || null;
}

/** Decision 134 (g): the side this page draws ("creator" only with a creator side). */
export function currentSide(hasCreator: boolean): "member" | "creator" {
  return sideFor({ path: headers().get(PATH_HEADER) ?? "/", remembered: rememberedSide(), hasCreator });
}
