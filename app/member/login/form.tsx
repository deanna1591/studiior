"use client";

import { signIn } from "../actions";
import { accentSolid } from "@/lib/accent-pair";
import { useAuthAction } from "@/components/member/ui";
import SignInLink from "@/components/member/signin-link";

function Submit({ pending }: { pending: boolean }) {
  return (
    <button
      disabled={pending}
      style={accentSolid()}
      className="m-action w-full rounded-xl text-[16px] font-semibold disabled:opacity-60"
    >
      {pending ? "Signing in…" : "Sign in"}
    </button>
  );
}

/**
 * The entrance form.
 *
 * Two tones, because the panel behind it is two different things: over a
 * studio photograph it is dark glass and everything on it is white; over the
 * accent gradient it is the app's own surface and everything on it is ink.
 * Contrast is knowable in both cases, which is the whole reason for the split
 * — a single translucent treatment would have text sitting on whatever the
 * photograph happened to be doing.
 */
export default function LoginForm({ onImage, next = "/" }: { onImage: boolean; next?: string }) {
  // Decision 41: after signing in, land on the ?next carried through the login
  // page (the embed / a confirmation error round-trip); already safeNext'd on
  // the server, default "/".
  const { error, pending, onSubmit } = useAuthAction(signIn, next);

  const field = onImage
    ? "m-glass-field m-tap w-full rounded-xl px-3.5 text-[16px] outline-none"
    : "m-tap w-full rounded-xl border border-line-2 bg-surface px-3.5 text-[16px] text-ink outline-none";
  const label = onImage ? "text-white/80" : "text-ink-2";

  return (
    <form onSubmit={onSubmit} className="space-y-3">
      {error && (
        <p
          role="alert"
          className="m-sub rounded-xl px-3 py-2"
          style={
            onImage
              ? { background: "rgb(207 62 25 / 0.92)", color: "#FFFFFF" }
              : { background: "var(--coral-tint)", color: "var(--ink)" }
          }
        >
          {error}
        </p>
      )}

      <label className="block">
        <span className={`m-micro mb-1 block ${label}`}>Email</span>
        <input name="email" type="email" required autoComplete="email"
               inputMode="email" className={field} />
      </label>
      <label className="block">
        <span className={`m-micro mb-1 block ${label}`}>Password</span>
        <input name="password" type="password" required autoComplete="current-password"
               className={field} />
      </label>
      <Submit pending={pending} />
      {/* Decision 134 (h): a sign-in link instead of the password. Decision 152,
          build 6d: a clear second button under the password button. */}
      <SignInLink next={next} role="member" tone={onImage ? "glass" : "ink"} variant="button" />
    </form>
  );
}
