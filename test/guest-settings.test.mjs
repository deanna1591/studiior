import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { guestPassesPayload } from "../lib/guest-settings.mjs";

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

test("the section's wording", () => {
  const s = read("app/staff/settings/guest-passes.tsx").replace(/\s+/g, " ");
  assert.ok(s.includes("Members can bring one friend with each active paid pack or membership."));
  assert.ok(s.includes("Let members bring a guest."));
  assert.ok(!s.includes("Only members with a plan can invite a guest"));
  assert.ok(!s.includes("each billing period"));
});
