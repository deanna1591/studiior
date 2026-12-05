// Step 37: Decision 135, studio push broadcasts.
// Runs with zero deps:  node --test test/push-broadcast.test.mjs
//
//  - the 50 and 150 character limits, counted as the member sees them;
//  - the link allow-list (the member host only, https only), matching the
//    sentence the database raises;
//  - the em dash warning, which never blocks;
//  - the push route: a broadcast carries its own title, message and link, with
//    the broadcast id for the tap; the tap split back out of the link.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  countChars, validateBroadcast, broadcastLink, withTap, splitTap,
  TITLE_MAX, BODY_MAX, LINK_SENTENCE, EM_DASH_WARNING, DAY_FULL_SENTENCE, QUIET_LINE, INSTRUCTORS_HINT,
} from "../lib/push-broadcast.mjs";
import { pushContent } from "../lib/push.mjs";

const O = "https://reformcollective.studiior.app";
const ID = "c135b000-0000-0000-0000-00000000b0b0";

test("the limits are 50 and 150, counted as the member sees them", () => {
  assert.equal(TITLE_MAX, 50);
  assert.equal(BODY_MAX, 150);
  assert.equal(countChars("👨‍👩‍👧‍👦"), 1);
  assert.equal(countChars("Hi 👋🏽"), 4);
  const title50 = "🎀".repeat(50);
  assert.equal(validateBroadcast({ title: title50, body: "x" }, O).ok, true);
  assert.equal(validateBroadcast({ title: title50 + "a", body: "x" }, O).errors.title, "Keep the title to 50 characters.");
  // 150 family emoji are 1,050 code points but 150 characters.
  assert.equal(validateBroadcast({ title: "t", body: "👨‍👩‍👧‍👦".repeat(150) }, O).ok, true);
  assert.equal(validateBroadcast({ title: "t", body: "a".repeat(151) }, O).errors.body, "Keep the message to 150 characters.");
  assert.deepEqual(Object.keys(validateBroadcast({ title: "  ", body: "" }, O).errors).sort(), ["body", "title"]);
});

test("the link allow-list", () => {
  assert.equal(broadcastLink("home", null, O), `${O}/`);
  assert.equal(broadcastLink(undefined, null, O), `${O}/`);
  assert.equal(broadcastLink("book", null, O), `${O}/book`);
  assert.equal(broadcastLink("plan", null, O), `${O}/account/plan`);
  assert.equal(broadcastLink("shop", null, O), `${O}/shop`);
  assert.equal(broadcastLink("messages", null, O), `${O}/messages`);
  assert.equal(broadcastLink("buy", ID, O, [ID]), `${O}/buy/${ID}`);
  assert.equal(broadcastLink("buy", ID, O, []), null);
  assert.equal(broadcastLink("buy", "not-a-plan", O), null);
  assert.equal(broadcastLink("custom", `${O}/challenges`, O), `${O}/challenges`);
  assert.equal(broadcastLink("custom", `${O}/book?day=sat`, O), `${O}/book?day=sat`);
  for (const bad of ["http://reformcollective.studiior.app/book", "https://evil.example/", `${O}.evil.example/`,
                     "https://user:pw@reformcollective.studiior.app/", "javascript:alert(1)", "/book", "", `${O}/a b`]) {
    assert.equal(broadcastLink("custom", bad, O), null, bad);
  }
  assert.equal(broadcastLink("elsewhere", null, O), null);
  assert.equal(validateBroadcast({ title: "t", body: "b", linkKind: "custom", linkValue: "https://evil.example" }, O).errors.link, LINK_SENTENCE);
});

test("the sentences match the ones the database raises", () => {
  const sql = readFileSync(new URL("../supabase/migrations/20260834050000_decision135_push_broadcasts.sql", import.meta.url), "utf8");
  for (const s of [LINK_SENTENCE, DAY_FULL_SENTENCE]) assert.ok(sql.includes(s.replace(/'/g, "''")), s);
  assert.equal(QUIET_LINE, "It is quiet hours, so this will go at 8:00.");
  assert.equal(INSTRUCTORS_HINT, "Only coaches who are also members with push on and marketing consent.");
});

test("an em dash warns and never blocks", () => {
  const r = validateBroadcast({ title: "Saturday — open", body: "Come in" }, O);
  assert.equal(r.ok, true);
  assert.deepEqual(r.warnings, [EM_DASH_WARNING]);
  assert.deepEqual(validateBroadcast({ title: "Saturday", body: "Come in – en dash is fine" }, O).warnings, []);
});

test("the route: a broadcast carries its own title, message and link with the tap id", () => {
  const c = pushContent({ template: "broadcast", subject: null,
    links: { broadcast_id: ID, title: "Saturday is open", body: "Two spots left 😊", url: `${O}/book` } }, O);
  assert.equal(c.title, "Saturday is open");
  assert.equal(c.body, "Two spots left 😊");
  assert.equal(c.url, `${O}/book?pb=${ID}`);
  // A link off the member host falls back to Home.
  const off = pushContent({ template: "broadcast", links: { broadcast_id: ID, title: "T", body: "B", url: "https://evil.example/" } }, O);
  assert.equal(off.url, `${O}/?pb=${ID}`);
  // Booking pushes are unchanged.
  assert.equal(pushContent({ template: "class_reminder", subject: "Reformer at 9:00", links: {} }, O).url, `${O}/book`);
});

test("the tap id is split back out of the link", () => {
  assert.deepEqual(splitTap(`${O}/book?pb=${ID}`), { url: `${O}/book`, id: ID });
  assert.deepEqual(splitTap(`${O}/book?day=sat&pb=${ID}`), { url: `${O}/book?day=sat`, id: ID });
  assert.deepEqual(splitTap(`${O}/book?pb=nope`), { url: `${O}/book?pb=nope`, id: null });
  assert.deepEqual(splitTap(`${O}/book`), { url: `${O}/book`, id: null });
  assert.equal(withTap(`${O}/`, "nope"), `${O}/`);
});
