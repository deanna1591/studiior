import type { SupabaseClient } from "@supabase/supabase-js";
import { hasPasswordMark } from "@/lib/password-card";

/**
 * Decision 134 (h): write the password_set mark after a password sign-in, so
 * the creator page's "Set a password" card never shows to someone who has one.
 * Only when it is missing (one extra call, once per login), and never blocks
 * the sign-in: a failure here leaves the mark for the next password sign-in.
 */
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export async function markPasswordSet(supabase: SupabaseClient<any, any, any>, meta: unknown): Promise<void> {
  if (hasPasswordMark(meta)) return;
  await supabase.auth.updateUser({ data: { password_set: true } }).catch(() => null);
}
