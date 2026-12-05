"use client";

import { useTransition } from "react";
import { signOut } from "@/app/member/actions";
import { revokePushToken } from "@/app/member/push-actions";
import { currentToken, store, KEY_TOKEN } from "@/lib/push-native";
import { forgetBook } from "@/lib/book-store";

/**
 * Sign out and land in the RIGHT building.
 *
 * signOut() only clears the session — a server-action redirect() to a member
 * path renders the staff app (the redirect-follow loses the studio subdomain,
 * exactly the bug useAuthAction() exists for), so a signed-out member would
 * land on the staff login. This navigates with window.location.assign after
 * the session is cleared: a full-document load keeps the subdomain and re-runs
 * the host->app rewrite. `to` is the member-app door to land on — "/login" for
 * the member app, "/instructor/login" for the portal.
 */
export function SignOut({
  to, className, style, children,
}: {
  to: string;
  className?: string;
  style?: React.CSSProperties;
  children: React.ReactNode;
}) {
  const [pending, start] = useTransition();
  return (
    <button
      type="button"
      disabled={pending}
      className={className}
      style={style}
      onClick={() =>
        start(async () => {
          // Decision 128: inside the app, this phone stops getting the
          // signed-out person's pushes (revoked while the session still exists).
          const token = currentToken();
          if (token) {
            await revokePushToken(token).catch(() => false);
            store(KEY_TOKEN, null);
          }
          // Decision 126 (b): the signed-out member's Book list leaves the phone.
          forgetBook();
          await signOut();
          window.location.assign(to);
        })
      }
    >
      {pending ? "Signing out…" : children}
    </button>
  );
}
