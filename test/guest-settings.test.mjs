import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { guestPassesPayload, friendSettingsCopy, friendSavedMessage, FRIEND_FEATURE_LABEL, firstClassChip } from "../lib/guest-settings.mjs";
import { GROUPS, SETTINGS, searchSettings } from "../lib/settings-registry.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const form = (o) => { const fd = new FormData(); for (const [k, v] of Object.entries(o)) fd.set(k, v); return fd; };

test("Decision 90 (c): the save writes one column, never the retired one", () => {
  assert.deepEqual(guestPassesPayload(form({ guest_passes_enabled: "on" })), { guest_passes_enabled: true });
  assert.deepEqual(guestPassesPayload(form({})), { guest_passes_enabled: false });
  // Even a form that still posts the old box cannot write it.
  assert.deepEqual(Object.keys(guestPassesPayload(form({ guest_passes_enabled: "on", guest_invites_members_only: "on" }))),
    ["guest_passes_enabled"]);
});

test("the staff app no longer names the retired switch, and the save uses the payload", () => {
  for (const p of ["app/staff/settings/actions.ts", "app/staff/settings/guest-passes.tsx",
                   "app/staff/settings/memberships/page.tsx", "lib/settings-registry.mjs"]) {
    assert.ok(!read(p).includes("guest_invites_members_only"), p);
  }
  assert.match(read("app/staff/settings/actions.ts"), /\.update\(payload\)/);
});

test("Step 59a: the Bring a friend wording, with a fee and without", () => {
  const tail = "One free first class per person, ever. One friend per active pack or membership. The friend signs the waiver in the app before class.";
  const paid = friendSettingsCopy(50000, "PHP");
  assert.equal(paid.heading, "Bring a friend");
  assert.equal(paid.label, "Let members bring a friend.");
  assert.equal(paid.sentence, "A member with an active paid pack or membership can invite one friend to a class they are booked in.");
  assert.equal(paid.help, `The friend pays the ₱500 reservation fee to hold the spot and gets it back as credit when they attend. ${tail}`);
  for (const off of [0, null, undefined]) {
    assert.equal(friendSettingsCopy(off, "PHP").help, `The friend's first class is free. ${tail}`);
  }
});

test("Step 59a: the page, the index and the search name the section Bring a friend", () => {
  const page = read("app/staff/settings/memberships/page.tsx");
  assert.match(page, /id="guest-passes" title=\{friendCopy\.heading\}/);
  assert.match(page, /friendSettingsCopy\(s\?\.free_first_reservation_fee_cents \?\? 0, currency\)/);
  const panel = read("app/staff/settings/guest-passes.tsx");
  assert.ok(!/bring a guest|Guest passes/i.test(panel.replace(/\/\*[\s\S]*?\*\//g, "")));
  assert.ok(!read("lib/settings-registry.mjs").includes('"Guest passes"'));
  const hit = SETTINGS.find((x) => x.id === "guest-passes");
  assert.equal(hit.label, "Bring a friend");
  assert.ok(searchSettings("guest passes").some((x) => x.id === "guest-passes"));
  assert.ok(searchSettings("bring a friend").some((x) => x.id === "guest-passes"));
});

test("Step 59b: the saved messages", () => {
  assert.equal(friendSavedMessage(true), "Saved. Members with a paid pack or membership can now bring a friend.");
  assert.equal(friendSavedMessage(false), "Saved. Bring a friend is hidden. Friends already booked keep their place.");
  const a = read("app/staff/settings/actions.ts");
  assert.match(a, /message: friendSavedMessage\(on\)/);
  assert.ok(!/bring a guest|guest option/i.test(a));
});

test("Step 59b: the Settings index, the group line, the free first help and the Templates name", () => {
  const g = GROUPS.find((x) => x.id === "memberships");
  assert.equal(g.description, "Plans, instructor pay, bonuses, free first classes and Bring a friend.");
  const sec = g.sections.find((x) => x.anchor === "guest-passes");
  assert.equal(sec.title, "Bring a friend");
  assert.equal(sec.summary, "Members with a paid pack or membership can bring one friend");
  const ff = read("app/staff/settings/free-first.tsx").replace(/\s+/g, " ");
  assert.ok(ff.includes("One free class per person, ever, shared with Bring a friend, so someone brought as a friend cannot also get a free sign-up class."));
  assert.ok(!/guest/i.test(ff));
  assert.equal(FRIEND_FEATURE_LABEL, "Bring a friend");
  assert.match(read("app/staff/settings/templates/[key]/page.tsx"), /guest_passes: FRIEND_FEATURE_LABEL,/);
  assert.ok(searchSettings("guest").some((x) => x.id === "guest-passes"));
});

test("Step 59b: the roster chip by how the seat was made", () => {
  assert.equal(firstClassChip({ broughtBy: "host-1", hasPass: true, passHostId: null }), "Friend · first time");
  assert.equal(firstClassChip({ broughtBy: "host-1", hasPass: false, passHostId: undefined }), "Friend · first time");
  assert.equal(firstClassChip({ broughtBy: null, hasPass: true, passHostId: "host-2" }), "Guest · first time");
  assert.equal(firstClassChip({ broughtBy: null, hasPass: true, passHostId: null }), "First class (free)");
  assert.equal(firstClassChip({ broughtBy: null, hasPass: false, passHostId: undefined }), null);
  const r = read("app/staff/roster/[occurrenceId]/page.tsx");
  assert.ok(!r.includes('"Guest · first time"'));
  assert.match(r, /firstClassChip\(\{ broughtBy: b\.brought_by_member_id/);
});

test("Step 59b: no em dash in the new strings", () => {
  const all = [friendSavedMessage(true), friendSavedMessage(false), FRIEND_FEATURE_LABEL,
    ...Object.values(friendSettingsCopy(50000, "PHP")), ...Object.values(friendSettingsCopy(0, "PHP")),
    GROUPS.find((x) => x.id === "memberships").description,
    firstClassChip({ broughtBy: "x" })];
  for (const t of all) assert.ok(!t.includes("\u2014"), t);
});
