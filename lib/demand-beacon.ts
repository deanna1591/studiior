/**
 * Decision 137: the fire-and-forget demand beacon from the member app.
 *
 * Sent after the class sheet has rendered ("open") or after book_class has
 * already answered with a refusal ("refused"). Never awaited, never retried,
 * never shown: a slow or failed beacon cannot delay or change the screen or the
 * booking. The route drops a signed-out caller; the database keeps one open per
 * class per 30 minutes, so the in-memory set here only saves needless requests.
 */
const sentOpens = new Set<string>();

export const DEMAND_SIGNAL_PATH = "/api/member/demand-signal";

export function sendDemandSignal(kind: "open" | "refused", occurrenceId: string, reason?: string | null): void {
  try {
    if (typeof window === "undefined" || !occurrenceId) return;
    if (kind === "open") {
      if (sentOpens.has(occurrenceId)) return;
      sentOpens.add(occurrenceId);
    }
    const body = JSON.stringify({ kind, occurrence_id: occurrenceId, reason: reason ?? null });
    const blob = new Blob([body], { type: "application/json" });
    if (typeof navigator !== "undefined" && typeof navigator.sendBeacon === "function"
        && navigator.sendBeacon(DEMAND_SIGNAL_PATH, blob)) return;
    void fetch(DEMAND_SIGNAL_PATH, {
      method: "POST", body, keepalive: true, credentials: "same-origin",
      headers: { "content-type": "application/json" },
    }).catch(() => {});
  } catch {
    // A beacon never throws into the screen that sent it.
  }
}
