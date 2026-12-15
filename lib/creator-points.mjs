// Decision 134 (p): the words and the sum behind the automatic ranking. The
// database ranks (creator_points, creator_reel_score_run); this says the same
// thing on the round page and the creator page. test/creator-points.test.mjs
// keeps the sum and the sentence the same as the migration's.

export const NUMBERS_LINE = "We read your post's public numbers (views, likes, comments, shares and reposts) and rank the round automatically by them.";
export const FORMULA_LINE = "Points = likes + 2 x comments + 4 x shares + 4 x reposts + views / 100.";
/** The rule, for the round page. */
export const RULE_LINES = [
  FORMULA_LINE,
  "Each Reel is scored on its first reading from 7 days after it was posted. A Reel posted later than that is scored on the final read, the day before winners are picked.",
  "Most points first. A tie goes to the earlier post. Only creators who came to their session and sent a Reel link before the round locks are ranked.",
];
export const NUMBER_KEYS = ["views", "likes", "comments", "shares", "reposts"];
export const NUMBER_LABEL = { views: "Views", likes: "Likes", comments: "Comments", shares: "Shares", reposts: "Reposts" };

/** The points, to one decimal; null when nothing is known. A null number is left out. */
export function creatorPoints(n) {
  if (!n || NUMBER_KEYS.every((k) => n[k] == null)) return null;
  const v = (k) => Number(n[k] ?? 0);
  // Whole hundredths, so a half rounds up as the database rounds it.
  const hundredths = 100 * (v("likes") + 2 * v("comments") + 4 * v("shares") + 4 * v("reposts")) + v("views");
  return Math.floor((hundredths + 5) / 10) / 10;
}

export function numberText(v) {
  return v == null ? "Not available" : Number(v).toLocaleString("en-US");
}
export function pointsText(v) {
  return v == null ? "Not read yet" : Number(v).toLocaleString("en-US", { minimumFractionDigits: 1, maximumFractionDigits: 1 });
}

/** "15 Dec, 4:20 PM" in the studio's time. */
export function readTime(iso, timeZone) {
  return new Intl.DateTimeFormat("en-GB", { timeZone, day: "numeric", month: "short", hour: "numeric", minute: "2-digit", hour12: true })
    .format(new Date(iso)).replace(/\b(am|pm)\b/, (m) => m.toUpperCase());
}

/** Which reading the points came from. */
export function basisLine(reel, timeZone) {
  if (!reel?.used) return null;
  const at = readTime(reel.used.read_at, timeZone);
  const by = reel.used.source === "studio" ? ", entered by the studio" : "";
  if (reel.basis === "day7") return `Day 7 reading, ${at}${by}`;
  if (reel.basis === "final") return `Final read, ${at}${by}`;
  return `So far, ${at}${by}`;
}

const words = (list) => {
  const w = list.map((k) => (NUMBER_LABEL[k] ?? k).toLowerCase());
  return w.length <= 1 ? w.join("") : `${w.slice(0, -1).join(", ")} and ${w[w.length - 1]}`;
};
/** What the points leave out, and what came from an earlier reading; null when neither. */
export function gapLine(reel) {
  const out = [];
  if (reel?.missing?.length) out.push(`Not available: ${words(reel.missing)}. The points leave ${reel.missing.length === 1 ? "it" : "them"} out.`);
  if (reel?.filled?.length) out.push(`${words(reel.filled)[0].toUpperCase()}${words(reel.filled).slice(1)} from this Reel's last reading that had ${reel.filled.length === 1 ? "it" : "them"}.`);
  return out.length ? out.join(" ") : null;
}

/** "2,794 on Instagram, 375 on Facebook" for one number, or null. */
export function partsText(parts, key) {
  const ig = parts?.instagram?.[key], fb = parts?.facebook?.[key];
  return ig == null || fb == null ? null : `${Number(ig).toLocaleString("en-US")} on Instagram, ${Number(fb).toLocaleString("en-US")} on Facebook`;
}

/** The round page's line about the reads. `round` is creator_leaderboard's round. */
export function readsLine(round, timeZone, dayText) {
  const out = [];
  const l = round.last_read;
  if (round.reading_now) out.push("Reading the numbers now. They arrive in a few minutes.");
  else if (l) out.push(l.status === "failed" ? `The last read did not work (${l.note ?? "no answer"}), ${readTime(l.at, timeZone)}.` : `Read ${readTime(l.at, timeZone)}.`);
  else out.push("Not read yet.");
  if (round.next_read_on) out.push(`Next read ${dayText(round.next_read_on)}, early morning.`);
  if (round.next_read_on && round.final_read_on !== round.next_read_on) out.push(`Final read ${dayText(round.final_read_on)}.`);
  return out.join(" ");
}

/** Whether this choice differs from the suggestion, so it needs a short reason. */
export function reasonNeeded(rows, pickedIds, winnersPerRound) {
  const suggested = rows.filter((r) => r.list === "eligible" && r.place != null && r.place <= winnersPerRound).map((r) => r.id);
  const picked = [...pickedIds];
  return suggested.length !== picked.length || suggested.some((id) => !picked.includes(id));
}

/** The typed numbers as whole numbers or null, or why not. */
export function typedNumbers(raw) {
  const numbers = {};
  for (const k of NUMBER_KEYS) {
    const t = String(raw[k] ?? "").replace(/[,\s]/g, "");
    if (t !== "" && !/^\d{1,12}$/.test(t)) return { ok: false, message: "Numbers are whole numbers, 0 or more." };
    numbers[k] = t === "" ? null : Number(t);
  }
  if (NUMBER_KEYS.every((k) => numbers[k] == null)) return { ok: false, message: "Type at least one number." };
  return { ok: true, numbers };
}
