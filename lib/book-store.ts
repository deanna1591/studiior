"use client";

import { readBookCache, clearBookCache, guardMember, type BookCacheEntry } from "@/lib/book-cache";
import type { PresetKey } from "@/lib/theme";

/**
 * Decision 126 (b): the client side of the cached Book list.
 *
 *  - The member frame's header data (studio name and logo, the member's name
 *    and photo, the message dot, the offers badge, the theme) is kept in MEMORY
 *    only, set by every member page through <RememberShell/>. It is never put in
 *    storage: the cached list itself carries no personal data.
 *  - A booking, cancel, hold, check-in or guest made in the app fires
 *    studiior:member-changed (lib/member-changed.ts); the cached list is
 *    dropped at once.
 *  - snapshot() is what app/member/book/loading.tsx paints from. It returns the
 *    same object until the stored text changes, as useSyncExternalStore needs.
 */
export type ShellMemory = {
  studioId: string; memberId: string;
  studioName: string; logoUrl: string | null;
  memberName: string; avatarUrl: string | null;
  messagesEnabled: boolean; hasUnreadMessage: boolean;
  openOffers: number; preset: PresetKey; accent: string | null;
  /** Decision 134 (f): the shell's tab set (member, creator or prize). */
  creatorShell?: string;
  /** Decision 144: the waiver banner, so the cached Book paint has it too. */
  waiverNeeded?: boolean;
};

let shell: ShellMemory | null = null;
let last: { raw: string; shell: ShellMemory | null; value: CachedBook | null } | null = null;

export type CachedBook = { shell: ShellMemory | null; entry: BookCacheEntry | null };

export function localStore(): Storage | null {
  try { return typeof window === "undefined" ? null : window.localStorage; } catch { return null; }
}

/** Every member page: remember the frame, and drop another member's list. */
export function rememberShell(s: ShellMemory) {
  shell = s;
  guardMember(localStore(), s.studioId, s.memberId);
}

/** Sign-out, or the login page: nothing of this member stays on the phone. */
export function forgetBook() {
  shell = null;
  last = null;
  clearBookCache(localStore());
}

export function snapshot(): CachedBook | null {
  const st = localStore();
  let raw = "";
  try {
    const who = st?.getItem("studiior.book.who") ?? "";
    raw = who + "\u0000" + (who ? st?.getItem(`studiior.book.v1:${(JSON.parse(who) as { studioId: string; memberId: string }).studioId}:${(JSON.parse(who) as { memberId: string }).memberId}`) ?? "" : "");
  } catch { raw = ""; }
  if (last && last.raw === raw && last.shell === shell) return last.value;
  const entry = readBookCache(st, Date.now());
  const value: CachedBook | null = shell || entry ? { shell, entry } : null;
  last = { raw, shell, value };
  return value;
}

if (typeof window !== "undefined") {
  window.addEventListener("studiior:member-changed", () => { clearBookCache(localStore()); last = null; });
}
