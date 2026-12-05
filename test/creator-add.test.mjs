// Step 34: Decision 134 (e) (add a creator by hand) and the 134 (c) note
// (a carried-over creator's What's next date).
// Runs with zero deps:  node --test test/creator-add.test.mjs
//
//  - the Add a creator sheet: each field's sentence, the handle normalised from
//    "@Name", a bare name or a profile link, the email lower case, followers
//    with commas, optional fields null when empty;
//  - What's next takes the round and selection date from the progress
//    creator_home returns (the carried-over round), and only without it from
//    the session's month.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { validateAddCreator, ADD_CREATOR_SENTENCES, creatorSteps } from "../lib/creator.mjs";

const good = { name: "  Mika Reyes ", instagram_handle: "@Mika.Moves", email: " Mika@Example.COM ", follower_count: "12,400" };

test("a good form: trimmed, handle and email lower case, followers without commas", () => {
  const r = validateAddCreator(good);
  assert.equal(r.ok, true);
  assert.deepEqual(r.errors, {});
  assert.deepEqual(r.values, {
    name: "Mika Reyes", instagram_handle: "@mika.moves", email: "mika@example.com",
    sample_link: null, collab_style: null, notes: null, follower_count: "12400",
  });
});

test("the handle from a bare name or a profile link", () => {
  assert.equal(validateAddCreator({ ...good, instagram_handle: "mika.moves" }).values.instagram_handle, "@mika.moves");
  assert.equal(validateAddCreator({ ...good, instagram_handle: "https://www.instagram.com/Mika.Moves/?hl=en" }).values.instagram_handle, "@mika.moves");
});

test("each bad field gets its own sentence, and only that one", () => {
  const cases = [
    [{ name: "  " }, "name", ADD_CREATOR_SENTENCES.name],
    [{ instagram_handle: "" }, "instagram_handle", ADD_CREATOR_SENTENCES.handle],
    [{ instagram_handle: "https://www.instagram.com/reel/abc123/" }, "instagram_handle", ADD_CREATOR_SENTENCES.handle],
    [{ instagram_handle: "has spaces here" }, "instagram_handle", ADD_CREATOR_SENTENCES.handle],
    [{ email: "mika@" }, "email", ADD_CREATOR_SENTENCES.email],
    [{ email: "" }, "email", ADD_CREATOR_SENTENCES.email],
    [{ follower_count: "12k" }, "follower_count", ADD_CREATOR_SENTENCES.followers],
    [{ follower_count: "-5" }, "follower_count", ADD_CREATOR_SENTENCES.followers],
  ];
  for (const [patch, field, sentence] of cases) {
    const r = validateAddCreator({ ...good, ...patch });
    assert.equal(r.ok, false, JSON.stringify(patch));
    assert.deepEqual(r.errors, { [field]: sentence }, JSON.stringify(patch));
  }
});

test("everything empty: three sentences (followers is optional); optional fields kept when given", () => {
  assert.deepEqual(Object.keys(validateAddCreator({}).errors).sort(), ["email", "instagram_handle", "name"]);
  const r = validateAddCreator({ ...good, follower_count: "", sample_link: " https://x/r ", collab_style: "Reel", notes: "Loves reformer" });
  assert.equal(r.ok, true);
  assert.equal(r.values.follower_count, null);
  assert.equal(r.values.sample_link, "https://x/r");
  assert.equal(r.values.collab_style, "Reel");
  assert.equal(r.values.notes, "Loves reformer");
});

test("the sentences match the ones creator_applicant_add raises", () => {
  const sql = readFileSync(new URL("../supabase/migrations/20260834020000_step34_creator_tokens_rename_add.sql", import.meta.url), "utf8");
  for (const s of Object.values(ADD_CREATOR_SENTENCES)) assert.ok(sql.includes(s.replace(/'/g, "''")), s);
});

test("What's next: a carried-over creator gets the new round's selection date", () => {
  const tz = "Asia/Manila";
  // Session in November (round 1 Nov, would select 5 December); carried over
  // to the December round, whose selection is 5 January.
  const c = { booking: { status: "attended", starts_at: "2026-11-20T01:00:00Z" }, posting_days: 7, selection_day: 5,
              progress: { round: "2026-12-01", selection_date: "2027-01-05" } };
  assert.equal(creatorSteps(c, tz)[4].when, "On 5 January");
  // Without progress it still falls back to the session's month.
  assert.equal(creatorSteps({ ...c, progress: undefined }, tz)[4].when, "On 5 December");
  // Progress without a selection date still uses its round.
  assert.equal(creatorSteps({ ...c, progress: { round: "2026-12-01" } }, tz)[4].when, "On 5 January");
});
