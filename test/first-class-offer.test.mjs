// Decision 142: the come back offer after a first class. The app side against
// the migration: push titles and links, the template list, the Settings
// registry, the Campaign situations, grants, and the email voice. The SQL rules
// (eligibility, 72 hours, one per member, better price, the reminder, consent,
// the Intro Offer in and the drop-in out, the three audiences, permissions)
// are in test/first_class_offer_test.sql, which this file checks is there.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { PUSH_TEMPLATES, pushContent } from "../lib/push.mjs";
import { TEMPLATE_GROUPS } from "../lib/templates.mjs";
import { SETTINGS, GROUPS } from "../lib/settings-registry.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const MIG = src("supabase/migrations/20260834360000_decision142_first_class_offer.sql");
const SUITE = src("test/first_class_offer_test.sql");
const KEYS = ["first_class_offer", "first_class_offer_reminder"];
const origin = "https://reformcollective.studiior.app";

test("both offer emails are push templates, here and in the SQL list", () => {
  for (const k of KEYS) {
    assert.ok(PUSH_TEMPLATES.includes(k), k);
    assert.match(MIG, new RegExp(`'${k}'`), `${k} in the migration`);
  }
  assert.match(MIG, /'first_class_offer' = any \(push_templates\(\)\)/);
});

test("the offer push opens My plan and reads the push body", () => {
  for (const k of KEYS) {
    const c = pushContent({ template: k, subject: "x", links: { push_body: "Thank you for your first class!" } }, origin);
    assert.equal(c.url, `${origin}/account/plan`, k);
    assert.equal(c.body, "Thank you for your first class!", k);
    assert.ok(c.title && c.title.length > 0, k);
  }
});

test("both emails are in the template list for members, outside the convert and keep switches", () => {
  const all = TEMPLATE_GROUPS.flatMap((g) => g.keys.map((k) => ({ ...k, group: g.title })));
  for (const k of KEYS) {
    const e = all.find((x) => x.key === k);
    assert.ok(e, k);
    assert.equal(e.audience, "Members");
    assert.ok(!/^Convert|^Keep/.test(e.group), `${k} is not under a convert or keep master switch`);
    assert.ok(!/[₱$]/.test(e.when) && !e.when.includes("—"), `${k} when line has no price and no em dash`);
  }
});

test("Settings: one registry entry names all six columns, on the memberships page", () => {
  const e = SETTINGS.find((s) => s.id === "first-class-offer");
  assert.ok(e);
  assert.equal(e.page, "/settings/memberships");
  assert.deepEqual([...e.columns].sort(), ["first_class_offer_amount_cents", "first_class_offer_enabled",
    "first_class_offer_hours", "first_class_offer_kind", "first_class_offer_pct", "first_class_offer_plan_ids"]);
  const g = GROUPS.find((x) => x.id === "memberships");
  assert.ok(g.sections.some((s) => s.anchor === "first-class-offer"));
  for (const c of e.columns) assert.match(src("app/staff/settings/first-class-offer.tsx"), new RegExp(`name="${c}"`), c);
});

test("the switch is off by default and every flag read is in coalesce", () => {
  assert.match(MIG, /first_class_offer_enabled boolean not null default false/);
  assert.match(MIG, /coalesce\(st\.first_class_offer_enabled, false\)/);
  assert.doesNotMatch(MIG, /if not st\.first_class_offer_enabled/);
});

test("Campaigns: the composer's three situations are the SQL's three", () => {
  const ed = src("app/staff/campaigns/editor.tsx");
  const act = src("app/staff/campaigns/actions.ts");
  for (const s of ["lapsed", "never_booked", "unfinished_checkout"]) {
    assert.match(ed, new RegExp(`\\["${s}",`), s);
    assert.match(act, new RegExp(`"${s}"`), s);
    assert.match(MIG, new RegExp(`p_situation = '${s}'`), s);
  }
});

test("the member checkout, the class checkout and both staff sales apply the offer", () => {
  assert.match(src("app/member/account/plan/page.tsx"), /my_first_class_offer/);
  assert.match(src("app/member/checkout/[occurrenceId]/page.tsx"), /my_first_class_offer/);
  assert.match(src("app/staff/members/[id]/payment/page.tsx"), /member_first_class_offer/);
  assert.match(src("app/member/instructor/actions.ts"), /member_first_class_offer/);
  // no anon page reads it: /buy and /gift are unchanged
  assert.doesNotMatch(src("app/member/buy/guest-form.tsx"), /first_class_offer/);
});

test("no new anon grant: the migration grants client roles nothing to anon and asserts sixteen", () => {
  assert.doesNotMatch(MIG, /grant\s+execute[^;]*\bto\s+[^;]*\banon\b/i);
  assert.match(MIG, /v_anon <> 16/);
  assert.match(SUITE, /the anon surface is exactly sixteen/);
});

test("the Reform emails: warm, no em dash, the sign-off on its own lines, prices from a token", () => {
  const start = MIG.indexOf("insert into notification_templates (key, subject");
  const end = MIG.indexOf("-- ---- 12.");
  const emails = MIG.slice(start, end);
  assert.ok(!emails.includes("—"), "no em dash");
  assert.ok(!/₱\d|\d+%/.test(emails), "no typed price or percent");
  assert.match(emails, /\{offer_line\}/);
  assert.match(emails, /See you at the reformer!🎀\n\nRPC Studio/);
  assert.match(emails, /\{unsubscribe_url\}/);
});

test("the SQL suite covers each rule the build was asked for", () => {
  for (const label of [
    "another member cannot use", "72 hours", "second offer for a member", "beats", "reminder", "no consent",
    "Intro Offer is covered", "drop-in is not covered", "never booked", "lapsed", "unfinished checkout",
    "front desk cannot",
  ]) assert.ok(SUITE.toLowerCase().includes(label.toLowerCase()) || SUITE.includes(label), label);
});
