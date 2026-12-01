/** Decision 126: tell the class sheet's cache that the member's own state just
 *  changed (a booking, cancel, hold, check-in or guest), so it fetches afresh. */
export function memberChanged() {
  if (typeof window !== "undefined") window.dispatchEvent(new Event("studiior:member-changed"));
}
