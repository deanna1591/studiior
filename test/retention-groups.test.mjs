// Decision 106 (b): the words of both Retention sections, and a group's draft
// with the AI's reply mocked. Who may be emailed and which class fits is SQL
// (test/retention_actions_test.sql).
import { test } from "node:test";
import assert from "node:assert/strict";
import { GROUPS, GROUP_KEYS, coreNote, extraIdea, extraTitle, extraWhy, groupAction, recipients, wallTime } from "../lib/retention-groups.mjs";
import { draftRequest, readDraft, writtenDraft } from "../lib/action-drafts.mjs";
import { situationLabel } from "../lib/campaign-oneoff.mjs";

const studio = { name: "Reform Collective", slug: "reformcollective", classes: ["REFORMER FLOW"] };
const offer = { id: "x", kind: "code", code: "COMEBACK15", pct: 15, ends_on: "2026-12-31", year: 2026, image_url: "https://cdn.example.com/ticket.png",
  plans: [{ name: "5 Class Pack", type: "class_pack", covered: true }] };
const reply = (o) => JSON.stringify({ subject: "there is a spot for you", paragraphs: ["We love having you in class.", "Use [code] for [percent] off [plans] until [until]."], button: "book", button_label: "Book a class", ...o });
const row = { dow: 1, slot_time: "19:00", class_type_id: "t", class_name: "REFORMER FLOW", coach: "Kai", weeks_full: 2, weeks_counted: 4, waited: 1, last_full: "2026-12-07", next_at: "",
  suggestion: { date: "2026-12-21", dow: 1, day_name: "Monday", time: "20:00", instructor_id: "i", coach: "Kai", minutes: 50, capacity: 6, tier: "flex", core_held: 3, core_budget: 2, week_classes: 52 } };

test("a row says its evidence and one class", () => {
  assert.equal(extraTitle(row, "24h"), "Monday 19:00 Reformer Flow");
  assert.equal(extraWhy(row), "Full in 2 of the last 4 weeks, last on 7 Dec. 1 person joined the waitlist.");
  assert.equal(extraIdea(row, "12h"), "Suggested: Monday 8:00 PM Reformer Flow with Kai, from 21 Dec. That week goes from 52 to 53 classes.");
  assert.match(extraIdea({ ...row, suggestion: null }), /^No free time/);
  assert.equal(coreNote(row.suggestion), "Kai would hold 4 core classes that week, budget 2.");
  assert.deepEqual(["00:30", "12:00", "07:00"].map((t) => wallTime(t, "12h")), ["12:30 AM", "12:00 PM", "7:00 AM"]);
});

test("the people left out are listed with the reason", () => {
  const r = recipients([{ id: "1", name: "Ana", reason: null }, { id: "2", name: "Bea", reason: "unsubscribed" }, { id: "3", name: "Cy", reason: "did not say yes to news" }, { id: "4", name: "Di", reason: "did not say yes to news" }]);
  assert.equal(r.line, "1 person will get this.");
  assert.deepEqual(r.reasons.map((x) => [x.reason, x.who.length]), [["did not say yes to news", 2], ["unsubscribed", 1]]);
  assert.equal(recipients([{ id: "2", name: "Bea", reason: "unsubscribed" }]).line, "Nobody ticked can be sent this.");
});

test("each group's draft carries the offer, its date and its image", () => {
  for (const key of GROUP_KEYS) {
    const a = groupAction(key), ask = JSON.stringify(draftRequest("email", a, studio, offer));
    assert.ok(ask.includes(GROUPS[key].ask), key);
    assert.doesNotMatch(ask, /members who said yes to news/, `${key} says who reads it`);
    assert.doesNotMatch(ask, /COMEBACK15/, "the AI never holds the code");
    for (const d of [readDraft("email", reply({}), studio, offer, a.do_it.audience), writtenDraft("email", a, studio, offer)]) {
      assert.match(d.body, /\*\*COMEBACK15\*\*/); assert.match(d.body, /15% off/); assert.match(d.body, /Thursday, 31 December/);
      assert.match(d.body, /https:\/\/cdn\.example\.com\/ticket\.png/); assert.match(d.body, /See you at the reformer!🎀\n\nRPC Studio$/);
      assert.doesNotMatch(d.body + d.subject, /—/);
    }
  }
});

test("a reply that breaks a rule is refused, and no offer means no code", () => {
  assert.equal(readDraft("email", reply({ paragraphs: ["Get 50% off."] }), studio, offer, "lapsed"), null);
  assert.doesNotMatch(writtenDraft("email", groupAction("drifting"), studio, null).body, /%|code/);
});

test("people who had a plan are never matched to first-timer offers", () => {
  for (const k of GROUP_KEYS) if (k !== "unconverted") assert.ok(["lapsed", "expired", "expiring"].includes(GROUPS[k].offer), k);
});

test("Campaigns names it by its group", () => {
  assert.equal(situationLabel({}, "drifting"), "Drifting, chosen by hand");
  assert.equal(situationLabel({}, "ending"), "Plans ending soon, chosen by hand");
  assert.equal(situationLabel({}, null), "Everyone who said yes to news");
});
