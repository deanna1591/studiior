import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { guestPassesPayload, friendSettingsCopy } from "../lib/guest-settings.mjs";
import { SETTINGS, searchSettings } from "../lib/settings-registry.mjs";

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
