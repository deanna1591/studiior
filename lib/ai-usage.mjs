// Decision 150: the words about AI spending. No server code, so any screen may use it.

const usd = (micros) => `$${(micros / 1_000_000).toFixed(2)}`;
const dayMonth = (iso) => new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "long", timeZone: "UTC" }).format(new Date(`${iso}T12:00:00Z`));

/** The Dashboard line, and the note under it. */
export function usageLine(u) {
  if (!u) return null;
  const cap = `$${(u.cap_cents / 100).toFixed(2)}`;
  const calls = `${u.calls} ${u.calls === 1 ? "call" : "calls"}`;
  const spent = u.spent_micros > 0 && u.spent_micros < 10_000 ? "under $0.01" : usd(u.spent_micros);
  const note = u.cap_cents === 0 ? "AI is turned off, so the app shows its own wording."
    : u.paused ? `The cap is reached, so the app shows its own wording until ${dayMonth(u.resumes_on)}. Your numbers are not affected.`
      : u.spent_micros >= u.cap_cents * 10_000 * 0.8 ? "Over 80% of the cap is used." : null;
  return { text: `AI this month: ${spent} of ${cap} (${calls})`, note, paused: Boolean(u.paused) };
}

/** What a person pressing an AI button sees when the cap stops it. */
export const CAP_MESSAGE = "This month's AI budget is used, so this is paused. The owner can raise the cap in Settings, Communications.";

/** "20" or "20.50" to cents, or null when it is not between 0 and 100 dollars. */
export function capCents(v) {
  const s = String(v ?? "").trim().replace(/^\$/, "");
  if (!/^\d{1,3}(\.\d{1,2})?$/.test(s)) return null;
  const c = Math.round(Number(s) * 100);
  return c >= 0 && c <= 10_000 ? c : null;
}
