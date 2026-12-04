import { headers } from "next/headers";
import { createClient } from "@/lib/supabase/server";
import { currentSlug } from "@/lib/tenant";
import { isShellUserAgent } from "@/lib/app-area";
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
