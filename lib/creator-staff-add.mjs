// Decision 134 (o): the checks behind the staff "Add for them" form, kept apart
// from the screen so they are tested. The database checks everything again.
import { badLinkLine, creatorLinkClean } from "./creator-link.mjs";
import { shortDay } from "./creator-status.mjs";

export const NUMBER_KEYS = ["views", "reach", "likes", "saves", "shares"];

/** Which parts staff may fill: never one the creator sent themselves. */
export function staffAddParts(row) {
  const open = (d) => !d?.first_submitted_at || !!d.added_by_studio;
  // Decision 134 (p): a links-only round has no insights to add.
  return { post: open(row.post), insights: row.insights_step !== false && open(row.insights) };
}

/** "Post due Tuesday ...", "Insights overdue since ...", or "Added by the studio". */
export function staffAddLine(row, today) {
  const due = (what, day) => !day ? `${what} owed`
    : day < today ? `${what} overdue since ${shortDay(day)}` : `${what} due ${shortDay(day)}`;
  if (!row.post?.first_submitted_at) return due("Post", row.post_due);
  if (row.insights_step !== false && !row.insights?.first_submitted_at) return due("Insights", row.insights_due);
  return "Added by the studio";
}

/** True while the creator owes something: "Add for them". Otherwise "Edit". */
export function staffOwes(row) {
  return !row.post?.first_submitted_at || (row.insights_step !== false && !row.insights?.first_submitted_at);
}

export function staffAddStart(row, today) {
  const n = (k) => (row.insights?.[k] != null ? String(row.insights[k]) : "");
  return {
    reel: row.post?.reel_url ?? "", feed: row.post?.post_url ?? "", postedOn: row.post_day ?? today,
    nums: Object.fromEntries(NUMBER_KEYS.map((k) => [k, n(k)])),
  };
}

/**
 * What to save, or why not. form = { reel, feed, postedOn, storyPicked, nums,
 * shots (how many), shotsChanged }. Only the parts that changed are sent, so
 * adding the insights never touches a post that is already in.
 */
export function staffAddCheck(row, form, today) {
  const no = (message) => ({ ok: false, message });
  const parts = staffAddParts(row);
  const list = row.deliverables ?? ["reel", "feed_post"];
  const start = staffAddStart(row, today);
  const out = { ok: true, post: null, insights: null };

  const postIn = !!row.post?.first_submitted_at;
  const fixAsked = (d) => !!d?.fix_requested_at && new Date(d.updated_at) <= new Date(d.fix_requested_at);
  const postChanged = form.reel !== start.reel || form.feed !== start.feed || form.postedOn !== start.postedOn || form.storyPicked;
  if (parts.post && (!postIn || postChanged)) {
    const links = { reel: null, feed_post: null };
    for (const [k, v] of [["reel", form.reel], ["feed_post", form.feed]]) {
      if (!list.includes(k)) continue;
      if (!v.trim()) return no("Add every link before you save.");
      links[k] = creatorLinkClean(v);
      if (!links[k]) return no(badLinkLine(k));
    }
    if (!/^\d{4}-\d{2}-\d{2}$/.test(form.postedOn)) return no("Choose the day it was posted.");
    if (form.postedOn > today) return no("Posted on cannot be in the future.");
    if (row.session_day && form.postedOn < row.session_day) return no(`Posted on cannot be before their session on ${shortDay(row.session_day)}.`);
    out.post = { reel_url: links.reel, post_url: links.feed_post, posted_on: form.postedOn };
  }

  const numsChanged = NUMBER_KEYS.some((k) => form.nums[k] !== start.nums[k]);
  if (parts.insights && (numsChanged || form.shotsChanged)) {
    if (form.shots < 1) return no("Add at least one screenshot of their insights.");
    const n = {};
    for (const k of NUMBER_KEYS) {
      const raw = form.nums[k].replace(/[,\s]/g, "");
      n[k] = raw === "" ? null : Number(raw);
      if (n[k] != null && (!Number.isInteger(n[k]) || n[k] < 0)) return no("Numbers are whole numbers, 0 or more.");
    }
    out.insights = n;
  }
  if (!out.post && !out.insights) {
    return no(fixAsked(row.post) || fixAsked(row.insights) ? "Change what needs the fix, then save." : "Nothing has changed yet.");
  }
  return out;
}
