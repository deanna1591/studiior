"use client";

import { useEffect } from "react";
import { rememberShell, type ShellMemory } from "@/lib/book-store";

/**
 * Decision 126 (b): every member page tells the cached Book paint what its
 * frame looks like (memory only, never stored) and drops a list saved for a
 * different member or studio on this phone.
 */
export default function RememberShell(props: ShellMemory) {
  useEffect(() => { rememberShell(props); });
  return null;
}
