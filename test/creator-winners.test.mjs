// Decision 134 (c): lib/creator-status.mjs against the SQL for scoring,
// winners, the prize and the per-visit Reel. Each fixture mirrors an assertion
// in test/creator_winners_test.sql, and the test checks that assertion is in
// that file, so the two cannot drift apart silently. Also the creator page's
// lines, the leaderboard CSV, the push titles and links, and no em dashes in
// the new copy.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  STATUSES, STATUS_LABEL, roundOf, prizeStatus, creatorProgress, statusLine, closedLine, runningLine,
  sortLeaderboard, leaderboardCsv, LEADERBOARD_HEADERS, addMonths, monthOf, nextReelDue,
} from "../lib/creator-status.mjs";
import { PUSH_TEMPLATES, pushContent } from "../lib/push.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const SQL = src("test/creator_winners_test.sql");
const MIG = src("supabase/migrations/20260834000000_decision134c_creator_winners.sql");
const TZ = "Asia/Manila";
const at = (local) => new Date(`${local.replace(" ", "T")}:00+08:00`).toISOString();

test("the five winner statuses are in the list, labelled, and in the migration", () => {
  for (const k of ["winner", "winner_reel_due", "winner_reel_in", "winner_overdue", "prize_ended"]) {
    assert.ok(STATUSES.includes(k), k);
    assert.ok(STATUS_LABEL[k], k);
    assert.ok(MIG.includes(`'${k}'`), `creator_prize_run returns ${k}`);
  }
});

test("the round: the session's month, a carry-over, a closed round rolled forward, a winner's round", () => {
  const R = "2026-10-01", R1 = "2026-11-01", R2 = "2026-12-01";
  assert.equal(roundOf({ session_day: "2026-10-10" }), R);
  // Gus attended in R1, which is closed: he rolls into R2 (the SQL suite's part 0).
  assert.equal(roundOf({ session_day: "2026-11-10" }, [R1]), R2);
  assert.ok(SQL.includes("'0 Gus, whose round is closed, rolls forward to R2'"));
  // Carried over on Confirm winners: the override names the round.
  assert.equal(roundOf({ session_day: "2026-10-10", round_override: R2 }, [R, R1]), R2);
  // A winner keeps the round they won, closed or not.
  assert.equal(roundOf({ decision: "winner", decision_round: R, session_day: "2026-10-10" }, [R]), R);
  assert.equal(addMonths(R, 1), R1);
  assert.equal(monthOf("2026-12-19"), R2);
});

test("the lock and the selection date follow the carried-over round", () => {
  // Ana: session 10 Oct, carried from October into December (November closed), selection day 1.
  const p = creatorProgress({
    attended_at: at("2026-10-10 10:00"), post_submitted_at: at("2026-10-12 09:00"),
    insights_submitted_at: at("2026-10-13 09:00"), round_override: "2026-12-01", round_override_from: "2026-10-01",
    closed_rounds: ["2026-10-01", "2026-11-01"], posting_days: 7, insights_days: 7, selection_day: 1,
  }, at("2026-12-05 09:00"), TZ);
  assert.equal(p.round, "2026-12-01");
  assert.equal(p.selection_date, "2027-01-01");
  assert.equal(p.locked, false);
  assert.equal(p.carried_from, "2026-10-01");
  assert.equal(p.status, "insights_in");
  assert.ok(SQL.includes("'3 the lock and the selection date follow the new round'"));
  assert.equal(runningLine(p), "You're in the running for December. Winners are chosen on 1 January.");
  assert.equal(statusLine(p), "You're in the running for December. Winners are chosen on 1 January.");
  assert.equal(closedLine(p), null);
});

test("a winner's status from the prize and its visits, as creator_prize_run", () => {
  const T = "2026-12-10";
  const SQLS = (label, want) => assert.ok(SQL.includes(label) && SQL.includes(`'${want}'`), `${label} -> ${want}`);
  assert.equal(prizeStatus({ used_up: false }, [], T), "winner");
  SQLS("5 a winner with nothing booked yet", "winner");
  assert.equal(prizeStatus({ used_up: false }, [{ due_on: "2026-12-18", reel_in: false }], T), "winner_reel_due");
  SQLS("5 a Reel due", "winner_reel_due");
  assert.equal(prizeStatus({ used_up: false }, [{ due_on: "2026-12-09", reel_in: false }], T), "winner_overdue");
  SQLS("5 overdue the day after its due day", "winner_overdue");
  assert.equal(prizeStatus({ used_up: false }, [{ due_on: "2026-12-09", reel_in: true }], T), "winner_reel_in");
  SQLS("5 Bea adds her Reel: winner_reel_in", "winner_reel_in");
  // Used up, the last visit's Reel still falls due.
  assert.equal(prizeStatus({ used_up: true }, [{ due_on: "2026-12-09", reel_in: true }, { due_on: "2026-12-18", reel_in: false }], T),
    "winner_reel_due");
  SQLS("5 used up: the last visit''s Reel still falls due", "winner_reel_due");
  // Used up, and the last Reel in or past its due day: prize_ended.
  assert.equal(prizeStatus({ used_up: true }, [{ due_on: "2026-12-18", reel_in: true }], T), "prize_ended");
  assert.equal(prizeStatus({ used_up: true }, [{ due_on: "2026-12-09", reel_in: false }], T), "prize_ended");
  SQLS("6 the last Reel in: prize_ended", "prize_ended");
  SQLS("6 or the last Reel past its due day: prize_ended", "prize_ended");
  assert.equal(prizeStatus({ used_up: true }, [], T), "prize_ended");
  SQLS("6 an expired prize with nothing due: prize_ended", "prize_ended");
  assert.equal(prizeStatus({ used_up: false, withdrawn: true }, [{ due_on: "2026-12-18", reel_in: false }], T), "prize_ended");
  SQLS("7 prize_ended", "prize_ended");
  // A winner through creatorProgress.
  const w = creatorProgress({ decision: "winner", decision_round: "2026-10-01", attended_at: at("2026-10-10 10:00"),
    prize: { used_up: false }, visits: [{ due_on: "2026-12-18", reel_in: false }], selection_day: 1 }, at("2026-12-10 09:00"), TZ);
  assert.equal(w.status, "winner_reel_due");
  assert.equal(w.round, "2026-10-01");
});

test("the creator page's lines for a winner", () => {
  const visits = [{ due_on: "2026-12-18", reel_url: null }, { due_on: "2026-12-12", reel_url: "x" }];
  assert.equal(nextReelDue(visits, "2026-12-10"), "2026-12-18");
  assert.equal(statusLine({ status: "winner", round: "2026-10-01" }), "You're one of our October creators!");
  assert.equal(statusLine({ status: "winner_reel_due", visits, today: "2026-12-10" }), "Reel due Fri 18 Dec");
  assert.equal(statusLine({ status: "winner_overdue" }), "A Reel is overdue");
  assert.equal(statusLine({ status: "winner_reel_in" }), "Your Reels are in. Thank you!");
  assert.match(statusLine({ status: "prize_ended" }), /^Your prize has ended/);
  assert.equal(closedLine({ status: "winner", locked: true, session_day: "2026-10-10", selection_date: "2026-11-01" }), null);
  assert.equal(closedLine({ status: "insights_in", locked: true, session_day: "2026-10-10", round: "2026-12-01", selection_date: "2027-01-01" }),
    "Submissions for December closed on 1 January.");
});

test("the leaderboard order matches creator_leaderboard", () => {
  // The SQL suite's round R: Una not scored; Bea and Cy 5 with reach 900 (Bea 200
  // views, Cy 100); Ana 3. Not scored first, then score, reach, views, earliest post.
  const rows = [
    { list: "eligible", name: "Ana", score: 3, reach: 500, views: 300, first_submitted_at: "2026-10-12T01:00:00Z" },
    { list: "eligible", name: "Cy", score: 5, reach: 900, views: 100, first_submitted_at: "2026-10-12T01:00:00Z" },
    { list: "not_eligible", name: "Dee", score: null, reach: null, views: null, first_submitted_at: "2026-11-15T01:00:00Z" },
    { list: "eligible", name: "Una", score: null, reach: 100, views: 50, first_submitted_at: "2026-10-14T01:00:00Z" },
    { list: "eligible", name: "Bea", score: 5, reach: 900, views: 200, first_submitted_at: "2026-10-13T01:00:00Z" },
  ];
  const order = sortLeaderboard(rows).filter((r) => r.list === "eligible").map((r) => r.name).join(",");
  assert.equal(order, "Una,Bea,Cy,Ana");
  assert.ok(SQL.includes("'Una,Bea,Cy,Ana'"), "the SQL suite asserts the same order");
  // A tie on score, reach and views goes to the earliest post.
  const tie = sortLeaderboard([
    { list: "eligible", name: "Late", score: 4, reach: 1, views: 1, first_submitted_at: "2026-10-20T00:00:00Z" },
    { list: "eligible", name: "Early", score: 4, reach: 1, views: 1, first_submitted_at: "2026-10-02T00:00:00Z" },
  ]).map((r) => r.name).join(",");
  assert.equal(tie, "Early,Late");
  // Lists in order: winners, eligible, not eligible, moved on.
  const lists = sortLeaderboard([{ list: "moved_on", name: "M" }, { list: "winner", name: "W" },
    { list: "not_eligible", name: "N" }, { list: "eligible", name: "E" }]).map((r) => r.name).join("");
  assert.equal(lists, "WENM");
});

test("the leaderboard CSV: the columns, the order, quoted notes", () => {
  const csv = leaderboardCsv([
    { list: "eligible", name: "Bea", instagram_handle: "@bea", status: "insights_in", score: 5, note: "Great light, \"warm\"",
      reach: 900, views: 200, reel_url: "https://www.instagram.com/reel/B/", first_submitted_at: "2026-10-12T17:00:00Z" },
    { list: "winner", name: "Cy", status: "winner", score: 5 },
  ], TZ);
  const lines = csv.trimEnd().split("\r\n");
  assert.equal(lines[0], LEADERBOARD_HEADERS.join(","));
  assert.match(lines[1], /^Winner,Cy,,Winner,5,/);
  assert.equal(lines[2], 'Eligible,Bea,@bea,Insights in,5,"Great light, ""warm""",900,200,,,,https://www.instagram.com/reel/B/,,2026-10-13');
});

test("the three new emails push and open the creator page", () => {
  const origin = "https://reformcollective.studiior.app";
  for (const t of ["creator_winner", "creator_not_selected", "creator_prize_withdrawn"]) {
    assert.ok(PUSH_TEMPLATES.includes(t), `${t} pushes`);
    assert.ok(MIG.includes(`'${t}'`), `${t} is in push_templates()`);
    const c = pushContent({ template: t, subject: "x", links: { push_body: "Hello." } }, origin);
    assert.equal(c.url, `${origin}/creator`);
    assert.equal(c.body, "Hello.");
  }
});

test("no em dashes in the new copy", () => {
  const copy = src("lib/creator-status.mjs") + src("app/staff/creators/[id]/round/[month]/page.tsx")
    + src("app/staff/creators/[id]/round/[month]/round-board.tsx") + src("app/member/creator/prize.tsx");
  assert.ok(!copy.includes("—"));
  // The template wording in the migration (default and Reform) has none either.
  const templates = MIG.slice(MIG.indexOf("-- 6. The three emails"), MIG.indexOf("-- 7. Every campaign"));
  assert.ok(templates.length > 1000 && !templates.includes("—"));
  assert.ok(templates.includes("See you at the reformer!🎀\n\nRPC Studio"));
});
