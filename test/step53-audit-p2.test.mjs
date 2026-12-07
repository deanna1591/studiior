// Step 53: the app side of the P2 bundle. The database behaviour is
// test/step53_audit_p2_test.sql.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  actionButtonLabel, appliedPhrase, atTarget, initialTicks, hiddenUntilLine, withUnhide, ACTION_LABEL,
} from "../lib/demand.mjs";
import { coachCanUndoNoShow } from "../lib/roster-undo.mjs";
import { autoMap, buildImport } from "../lib/creator.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

// --- 137 (c) ------------------------------------------------------------------------
test("Unhide: the button, the done phrase and the greyed rows", () => {
  assert.equal(actionButtonLabel("unhide", 1), "Unhide 1 class");
  assert.equal(actionButtonLabel("unhide", 3), "Unhide 3 classes");
  assert.equal(appliedPhrase("unhide", 2, "2026-12-14", "2026-12-21"), "Unhid 2 classes (14 Dec to 21 Dec)");
  assert.equal(ACTION_LABEL.unhide, "Unhid the slot");
  assert.equal(atTarget({ hidden: false }, "unhide"), true);
  assert.equal(atTarget({ hidden: true }, "unhide"), false);
  const classes = [
    { occurrence_id: "a", own: true, hidden: true },
    { occurrence_id: "b", own: true, hidden: false },
    { occurrence_id: "c", own: true, hidden: true },
  ];
  assert.deepEqual(initialTicks(classes, "unhide", {}), ["a", "c"]);
});

test("Hidden until: the slot's last hidden class, in the Demand layer's short date", () => {
  assert.equal(hiddenUntilLine({ hidden: true, hidden_until: "2027-02-01T00:00:00Z" }, "Asia/Manila"), "Hidden until 1 Feb");
  assert.equal(hiddenUntilLine({ hidden: false, hidden_until: null }, "Asia/Manila"), null);
  assert.equal(hiddenUntilLine(null, "Asia/Manila"), null);
});

test("Unhide is offered only when the list has a hidden class", () => {
  assert.deepEqual(withUnhide(["make_core", "hide"], [{ hidden: false }]), ["make_core", "hide"]);
  assert.deepEqual(withUnhide(["make_core", "hide"], [{ hidden: false }, { hidden: true }]), ["make_core", "hide", "unhide"]);
  assert.deepEqual(withUnhide(["hide"], null), ["hide"]);
});

test("the sheet: an all-hidden slot offers Unhide only and says until when", () => {
  const src = read("app/staff/schedule/demand-board.tsx");
  assert.match(src, /next\.hidden \? \["unhide"\]/);
  assert.match(src, /data-testid="demand-hidden-until"/);
  assert.match(read("app/staff/schedule/demand-actions.ts"), /"hide" \| "unhide" \| "push"/);
});

// --- 35 (e) -------------------------------------------------------------------------
test("the coach roster: Mark attended on a no-show, after the start and before finalisation", () => {
  const ns = { checked_in: false, booking_status: "no_show" };
  assert.equal(coachCanUndoNoShow(ns, true, false), true);
  assert.equal(coachCanUndoNoShow(ns, true, true), false);    // finalised: managers only
  assert.equal(coachCanUndoNoShow(ns, false, false), false);  // not started
  assert.equal(coachCanUndoNoShow({ checked_in: false, booking_status: "booked" }, true, false), false);
  assert.equal(coachCanUndoNoShow({ checked_in: true, booking_status: "no_show" }, true, false), false);
  assert.match(read("app/member/instructor/roster/[id]/page.tsx"),
    /coachCanUndoNoShow\(m, classStarted, !!occRow\?\.attendance_finalised_at\)/);
});

// --- 134 (e) ------------------------------------------------------------------------
test("the importer passes the follower count, and a duplicate keeps the kept row's count", () => {
  const table = [
    ["Name", "Email", "Instagram", "Followers"],
    ["Fay", "fay@x.example", "@fay", "1,300"],
    ["Gus", "gus@x.example", "@gus", ""],
    ["Fay again", "fay@x.example", "@fay", "2k"],
  ];
  const built = buildImport(table, autoMap(table[0]));
  const fay = built.rows.find((r) => r.email === "fay@x.example");
  const gus = built.rows.find((r) => r.email === "gus@x.example");
  assert.equal(built.duplicates.length, 1);
  assert.equal(gus.follower_count, null);
  // the newest of the duplicates is kept (file order here), with its own count
  assert.equal(fay.follower_count, 2000);
});
