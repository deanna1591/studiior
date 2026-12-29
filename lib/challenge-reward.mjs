// Decision 153: the words for a challenge's automatic reward, in one place for
// the staff page, the member screens and the export.

/** "1 free class" or "3 free classes". */
export function rewardWords(classes) {
  const n = Math.max(1, Math.floor(Number(classes) || 1));
  return n === 1 ? "1 free class" : `${n} free classes`;
}

/** A studio date ("2027-02-01") as "Monday 1 February". Never shifted by a zone. */
export function rewardDay(iso) {
  if (!iso) return "";
  const d = new Date(`${String(iso).slice(0, 10)}T00:00:00Z`);
  if (Number.isNaN(d.getTime())) return "";
  const p = new Intl.DateTimeFormat("en-GB", { weekday: "long", day: "numeric", month: "long", timeZone: "UTC" })
    .formatToParts(d).reduce((a, x) => ({ ...a, [x.type]: x.value }), {});
  return `${p.weekday} ${p.day} ${p.month}`;
}

/** The label staff see beside a finisher. Null when there is nothing to show. */
export function staffRewardStatus(state) {
  switch (state) {
    case "waiting": return "Reward waiting";
    case "given": return "Given";
    case "used": return "Used";
    case "expired": return "Expired";
    case "taken_back": return "Taken back";
    case "not_given": return "Not given, the dates have passed";
    default: return null;
  }
}

/**
 * The one line a member reads under the reward. `state` is the reader's word,
 * `running` whether the challenge can still be completed.
 */
export function memberRewardLine(reward, running) {
  if (!reward || reward.kind !== "free_class") return null;
  switch (reward.state) {
    case "waiting": return `Earned. It will be in your account on ${rewardDay(reward.first_day)}.`;
    case "given": return `In your account. Use it by ${rewardDay(reward.last_day)}.`;
    case "used": return "Used.";
    case "expired": return "Expired.";
    case "not_given": return "The dates for this reward have passed.";
    case "taken_back": return null;
    default: return running ? "Complete the challenge to earn it." : null;
  }
}

/** "1 free class, to use from Monday 1 February until Sunday 28 February". */
export function rewardSummary(reward) {
  if (!reward || reward.kind !== "free_class") return null;
  return `${rewardWords(reward.classes)}, to use from ${rewardDay(reward.first_day)} until ${rewardDay(reward.last_day)}`;
}
