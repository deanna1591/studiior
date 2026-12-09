"use client";

import { signUp } from "../actions";
import { Note, PrimaryButton, useAuthAction } from "@/components/member/ui";

export default function SignupForm({ next }: { next?: string }) {
  const { error, pending, onSubmit } = useAuthAction(signUp, "/signup?sent=1");
  return (
    <form onSubmit={onSubmit} className="mt-6 space-y-4">
      {error && <Note ok={false}>{error}</Note>}
      {/* Decision 41: carried into signUp's emailRedirectTo so the confirmation
          link returns to this studio's own /auth/callback and then here. */}
      <input type="hidden" name="next" value={next ?? "/"} />
      <label className="block">
        <span className="m-sub mb-1.5 block font-medium text-ink">Your name</span>
        <input name="full_name" autoComplete="name"
               className="m-tap w-full rounded-lg border border-line-2 bg-surface px-3 text-[15px] text-ink" />
      </label>
      <label className="block">
        <span className="m-sub mb-1.5 block font-medium text-ink">Email</span>
        <input name="email" type="email" required autoComplete="email"
               className="m-tap w-full rounded-lg border border-line-2 bg-surface px-3 text-[15px] text-ink" />
        <span className="m-micro mt-1 block text-ink-3">
          Use the address the studio has for you and we&rsquo;ll find your history.
        </span>
      </label>
      <label className="block">
        <span className="m-sub mb-1.5 block font-medium text-ink">Choose a password</span>
        <input name="password" type="password" required minLength={8} autoComplete="new-password"
               className="m-tap w-full rounded-lg border border-line-2 bg-surface px-3 text-[15px] text-ink" />
      </label>
      {/* Decision 114 (a) (1): asked here, on the first screen, because the
          confirmation link goes straight to Home. Ticked by default; the answer
          travels in the sign-up metadata. */}
      <label className="flex items-start gap-2.5 text-[14px] text-ink">
        <input type="checkbox" name="marketing_opt_in" defaultChecked
               className="mt-0.5 h-4 w-4 shrink-0 accent-[var(--accent-solid)]" />
        <span>Send me studio news and offers.</span>
      </label>
      <PrimaryButton pending={pending}>Create my account</PrimaryButton>
    </form>
  );
}
