// Decision 105 (a): the Members page chip for a dashboard or banner link.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { LINK_FILTER_LABEL, UNKNOWN_FILTER, filterChip, filterFromParams } from "../lib/member-filters.mjs";

const MIG = readFileSync(new URL("../supabase/migrations/20260833990000_decision105a_member_link_filters.sql", import.meta.url), "utf8");

test("every link filter the page labels is one members_list knows", () => {
  for (const key of Object.keys(LINK_FILTER_LABEL)) {
    assert.ok(MIG.includes(`'${key}'`), `${key} missing from the migration's known list`);
  }
});

test("every href the dashboard functions write has a label", () => {
  for (const key of ["can_book", "attended_30d", "joined_month", "payment_failed", "never_invited", "payment", "past_due"]) {
    assert.ok(LINK_FILTER_LABEL[key], key);
  }
  for (const band of ["healthy", "new", "drifting", "at_risk", "insufficient_history"]) {
    assert.ok(LINK_FILTER_LABEL[`band:${band}`], band);
  }
  assert.ok(MIG.includes("'/members?filter=never_invited'"));
});

test("band= reads as band:{band}; filter wins; nothing is All", () => {
  assert.equal(filterFromParams({ band: "at_risk" }), "band:at_risk");
  assert.equal(filterFromParams({ filter: "can_book", band: "new" }), "can_book");
  assert.equal(filterFromParams({}), "all");
  assert.equal(filterFromParams(undefined), "all");
});

test("a link filter shows its label and the row count", () => {
  assert.deepEqual(filterChip("can_book", true, 12), { label: "Can book now", count: 12, unknown: false });
  assert.deepEqual(filterChip("band:at_risk", true, 0), { label: "At risk", count: 0, unknown: false });
  assert.equal(filterChip("payment", true, 3).label, filterChip("payment_failed", true, 3).label);
});

test("the page's own chips show no extra chip", () => {
  for (const f of ["all", "active", "leads", "unpaid", "free_pending", "attention", "creators", "deleted", "cancelling", "auto_renew"]) {
    assert.equal(filterChip(f, true, 5), null, f);
  }
});

test("an unknown value says so, with no count", () => {
  assert.deepEqual(filterChip("nonsense", false, 40), { label: UNKNOWN_FILTER, count: null, unknown: true });
  assert.equal(UNKNOWN_FILTER, "Unknown filter");
});

test("no em dashes in the labels", () => {
  for (const v of [...Object.values(LINK_FILTER_LABEL), UNKNOWN_FILTER]) assert.ok(!v.includes("—"), v);
});
