"use client";

import { useFormState, useFormStatus } from "react-dom";
import { accentSolid } from "@/lib/accent-pair";
import { sendCreatorLink } from "./actions";

function Send() {
  const { pending } = useFormStatus();
  return (
    <button type="submit" disabled={pending}
      className="m-tap m-press inline-flex w-full items-center justify-center rounded-full px-4 text-[15px] font-bold disabled:opacity-60"
      style={accentSolid()}>
      {pending ? "Sending…" : "Send my sign-in link"}
    </button>
  );
}

/** Decision 134: the fallback path. Type the invited email; Supabase emails a one-tap link. */
export default function LinkForm({ token, open = null }: { token: string; open?: string | null }) {
  const [res, action] = useFormState(sendCreatorLink, null);
  if (res?.ok) {
    return (
      <div className="m-card mt-5 p-5">
        <p className="m-body font-semibold text-ink">Check your email</p>
        <p className="m-body mt-2 text-ink-2">
          If {res.email} has an invitation, a sign-in link is on its way. Tap it on this phone and you
          will land on your creator page. No password needed.
        </p>
        <p className="m-sub mt-2 text-ink-3">The link works once and for a limited time. You can always send another from here.</p>
      </div>
    );
  }
  return (
    <form action={action} className="mt-5 space-y-3">
      <input type="hidden" name="token" value={token} />
      {open && <input type="hidden" name="open" value={open} />}
      <label className="block">
        <span className="m-sub mb-1.5 block font-medium text-ink">The email your invitation was sent to</span>
        <input name="email" type="email" required autoComplete="email" inputMode="email"
               className="m-tap w-full rounded-lg border border-line-2 bg-surface px-3 text-[15px] text-ink" />
      </label>
      {res && !res.ok && <p className="m-sub text-coral">{res.message}</p>}
      <Send />
    </form>
  );
}
