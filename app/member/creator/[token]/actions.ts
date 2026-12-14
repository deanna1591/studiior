"use server";

import { createClient } from "@/lib/supabase/server";
import { currentMemberOrigin } from "@/lib/tenant";
import { buildAuthCallback } from "@/lib/auth-redirect";
import { isValidEmail } from "@/lib/creator";
import { creatorTokenPath } from "@/lib/creator-open";

export type LinkState = { ok: true; email: string } | { ok: false; message: string } | null;

/**
 * Decision 134: "Send my sign-in link". Supabase's own email sign-in sends a
 * one-tap link to the address typed; it returns through this studio's
 * /auth/callback (which links the member row by email) to /creator/{token},
 * where creator_claim checks the address is the one the invitation went to.
 * No service role, no new anon function. The answer is the same whether or not
 * the address has an invitation.
 */
export async function sendCreatorLink(_prev: LinkState, fd: FormData): Promise<LinkState> {
  const email = String(fd.get("email") ?? "").trim().toLowerCase();
  const token = String(fd.get("token") ?? "").replace(/[^0-9a-f]/g, "").slice(0, 64);
  if (!isValidEmail(email)) return { ok: false, message: "Enter the email your invitation was sent to." };
  const origin = currentMemberOrigin();
  if (!origin || !token) return { ok: false, message: "That link is not complete. Open it again from your email." };
  const supabase = createClient();
  const { error } = await supabase.auth.signInWithOtp({
    email,
    options: { emailRedirectTo: buildAuthCallback(origin, creatorTokenPath(token, fd.get("open"))), shouldCreateUser: true },
  });
  if (error && (error.status === 429 || /rate|seconds/i.test(error.message))) {
    return { ok: false, message: "A link was just sent. Please wait a minute, then try again." };
  }
  return { ok: true, email };
}
