// Decision 134 (l) part 13 (Step 69b): Remind on the round page, ticks, and a
// preview before anything is sent.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  owingInRound, tickAllWhoOwe, remindSelectedLabel, sendLabel, dueLine, previewSummary, step, templateHref, TEMPLATE_LABEL,
} from "../lib/creator-remind.mjs";

const read = (f) => readFileSync(new URL(`../${f}`, import.meta.url), "utf8");
const round = [{ id: "a", name: "Ana" }, { id: "b", name: "Bea" }, { id: "c", name: "Cy" }, { id: "d", name: "Di" }];
const state = { rows: [
  { id: "a", owes: "post", label: "Post overdue", due_date: "2026-12-13", last_reminded_at: null, reminded_today: false },
  { id: "b", owes: null, label: null, due_date: null, last_reminded_at: "2026-12-10T02:00:00Z", reminded_today: false },
  { id: "c", owes: "fix", label: "Fix requested", due_date: null, last_reminded_at: "2026-12-14T01:00:00Z", reminded_today: true },
  { id: "x", owes: "insights", label: "Insights due", due_date: "2026-12-20", last_reminded_at: null, reminded_today: false },
] };

test("each row: only creators in this round who owe something, with what they owe", () => {
  const rows = owingInRound(round, state);
  assert.deepEqual(rows.map((r) => [r.id, r.name, r.label]), [["a", "Ana", "Post overdue"], ["c", "Cy", "Fix requested"]]);
  // A creator who owes nothing (b), one not in the state (d) and one outside the round (x) are not listed.
  assert.ok(!rows.some((r) => ["b", "d", "x"].includes(r.id)));
  assert.deepEqual(owingInRound(round, null), []);
});

test("Tick all who owe ticks every owing row and nobody else", () => {
  assert.deepEqual([...tickAllWhoOwe(owingInRound(round, state))], ["a", "c"]);
  assert.deepEqual([...tickAllWhoOwe([{ id: "z", owes: null }])], []);
});

test("the labels", () => {
  assert.equal(remindSelectedLabel(3), "Remind selected (3)");
  assert.equal(sendLabel(1), "Send 1 reminder");
  assert.equal(sendLabel(4), "Send 4 reminders");
  assert.equal(dueLine(state.rows[0], "Asia/Manila"), "Was due Sun 13 Dec");
  assert.equal(dueLine(state.rows[3], "Asia/Manila"), "Due Sun 20 Dec");
  assert.equal(dueLine(state.rows[2], "Asia/Manila"), null);
  assert.equal(templateHref("creator_post_reminder"), "/settings/templates/creator_post_reminder");
});

const preview = { send: 2, already_today: 1, rows: [
  { id: "a", first_name: "Ana", owes: "post", label: "Post overdue", due_date: "2026-12-13", template_key: "creator_post_reminder",
    skip: null, subject: "Ana, your creator post was due on Sunday 13 December", text: "…", html: "<p>Ana</p>" },
  { id: "e", first_name: "Eve", owes: "insights", label: "Insights due", due_date: "2026-12-20", template_key: "creator_insights_reminder",
    skip: null, subject: "Eve, your post insights are due on Sunday 20 December", text: "…", html: "<p>Eve</p>" },
  { id: "c", first_name: "Cy", owes: "fix", label: "Fix requested", due_date: null, template_key: "creator_fix_requested",
    skip: "already_today", subject: null, text: null, html: null },
  { id: "b", first_name: "Bea", owes: null, label: null, due_date: null, template_key: null,
    skip: "nothing_owed", subject: null, text: null, html: null },
] };

test("the preview: one email per creator who gets one, with who gets which and who is skipped", () => {
  const s = previewSummary(preview);
  assert.deepEqual(s.send.map((r) => r.subject), [
    "Ana, your creator post was due on Sunday 13 December", "Eve, your post insights are due on Sunday 20 December"]);
  assert.deepEqual(s.sendIds, ["a", "e"]);
  assert.deepEqual(s.byTemplate, [
    { key: "creator_post_reminder", label: TEMPLATE_LABEL.creator_post_reminder, names: ["Ana"] },
    { key: "creator_insights_reminder", label: TEMPLATE_LABEL.creator_insights_reminder, names: ["Eve"] }]);
  assert.deepEqual(s.skipped.map((r) => [r.first_name, r.why]), [["Cy", "Already reminded today"], ["Bea", "Owes nothing"]]);
  assert.deepEqual(previewSummary(null).sendIds, []);
  // Previous and next stay inside the list.
  assert.equal(step(0, -1, 2), 0);
  assert.equal(step(0, 1, 2), 1);
  assert.equal(step(1, 1, 2), 1);
});

test("the preview shows the current creator's own email and links to the template", () => {
  const ui = read("app/staff/creators/[id]/remind-preview.tsx");
  assert.match(ui, /srcDoc=\{cur\.html \?\? ""\}/);
  assert.match(ui, /Subject: <\/span>\{cur\.subject\}/);
  assert.match(ui, /href=\{templateHref\(cur\.template_key/);
  assert.match(ui, /\{sendLabel\(sum\.sendIds\.length\)\}/);
});

test("nothing sends without Send {n} reminders", () => {
  // The only call to the send is the preview's Send button, and it sends only to those listed to get one.
  const ui = read("app/staff/creators/[id]/remind-preview.tsx");
  assert.equal(ui.match(/remindCreators\(/g).length, 1);
  assert.match(ui, /data-testid="remind-send"[\s\S]*remindCreators\(campaignId, sum\.sendIds\)/);
  for (const f of ["app/staff/creators/[id]/round/[month]/round-remind.tsx", "app/staff/creators/[id]/applicant-table.tsx",
                   "app/staff/creators/[id]/outreach.tsx"]) {
    assert.ok(!/remindCreators\(/.test(read(f)), `${f} does not send`);
    assert.match(read(f), /<RemindPreview /, `${f} opens the preview`);
  }
  // The round page reads the reminder state and renders the list above the leaderboard.
  const page = read("app/staff/creators/[id]/round/[month]/page.tsx");
  assert.match(page, /creator_reminder_state/);
  assert.match(page, /<RoundRemind /);
});
