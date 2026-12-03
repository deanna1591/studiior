"use client";

import { useEffect, useState, type ReactNode } from "react";
import { isNativeShell, showInstallHint } from "@/lib/native-shell";

/**
 * Decision 127 (a): an "Add to home screen" hint that never shows inside the
 * native app. Mounts hidden and reveals itself only after the shell check passes
 * in the browser, so nothing flashes in the shell. On the web it shows as before.
 */
export function WebOnlyHint({ children }: { children: ReactNode }) {
  const [show, setShow] = useState(false);
  useEffect(() => {
    setShow(showInstallHint({ native: isNativeShell(window), dismissed: false, standalone: false }));
  }, []);
  return show ? <>{children}</> : null;
}

/**
 * Decision 127 (a): the /install steps. Rendered by the server as today (the
 * public page a website links to); inside the native app they are replaced by
 * `inShell` once the page loads. No link in the shell leads here.
 */
export function InstallSteps({ children, inShell }: { children: ReactNode; inShell: ReactNode }) {
  const [native, setNative] = useState(false);
  useEffect(() => {
    setNative(!showInstallHint({ native: isNativeShell(window), dismissed: false, standalone: false }));
  }, []);
  return <>{native ? inShell : children}</>;
}
