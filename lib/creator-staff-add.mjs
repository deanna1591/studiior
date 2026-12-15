// Decision 134 (o): the checks behind the staff "Add for them" form, kept apart
// from the screen so they are tested. The database checks everything again.
import { badLinkLine, creatorLinkClean } from "./creator-link.mjs";
import { shortDay } from "./creator-status.mjs";

/** Staff may add or change the post, never one the creator sent themselves. */
export function staffAddOpen(row) {
  return !row.post?.first_submitted_at || !!row.post.added_by_studio;
}

/** "Post due Tuesday ...", "Post overdue since ...", or "Added by the studio". */
export function staffAddLine(row, today) {
  const due = (what, day) => !day ? `${what} owed`
    : day < today ? `${what} overdue since ${shortDay(day)}` : `${what} due ${shortDay(day)}`;
  if (!row.post?.first_submitted_at) return due("Post", row.post_due);
  return "Added by the studio";
}

/** True while the creator owes their post: "Add for them". Otherwise "Edit". */
export function staffOwes(row) {
  return !row.post?.first_submitted_at;
}

export function staffAddStart(row, today) {
  return {
    reel: row.post?.reel_url ?? "", feed: row.post?.post_url ?? "", postedOn: row.post_day ?? today,
  };
}

/**
 * What to save, or why not. form = { reel, feed, postedOn, storyPicked }.
 */
export function staffAddCheck(row, form, today) {
  const no = (message) => ({ ok: false, message });
  const list = row.deliverables ?? ["reel", "feed_post"];
  const start = staffAddStart(row, today);
  const out = { ok: true, post: null };

  const postIn = !!row.post?.first_submitted_at;
  const fixAsked = (d) => !!d?.fix_requested_at && new Date(d.updated_at) <= new Date(d.fix_requested_at);
  const postChanged = form.reel !== start.reel || form.feed !== start.feed || form.postedOn !== start.postedOn || form.storyPicked;
  if (staffAddOpen(row) && (!postIn || postChanged)) {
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
  if (!out.post) {
    return no(fixAsked(row.post) ? "Change what needs the fix, then save." : "Nothing has changed yet.");
  }
  return out;
}
