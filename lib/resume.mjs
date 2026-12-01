// Decision 126 item 7: after the app comes back from the background, the Book
// list refreshes its data in place only when it was away for a minute or more.
export const RESUME_REFRESH_MS = 60_000;
export function resumeShouldRefresh(hiddenAtMs, nowMs) {
  return hiddenAtMs != null && nowMs - hiddenAtMs >= RESUME_REFRESH_MS;
}
