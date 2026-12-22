// Decision 151, build 1 — the pure Bestie Pass helpers. Zero deps:
//   node --test test/bestie.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  bestiePriceEach, bestieTotal, bestieSizes, bestieSaving, bestieJoinPath,
  bestieClaimMessage, bestieFreeFirstNote,
} from "../lib/bestie.mjs";
import { TEMPLATE_GROUPS } from "../lib/templates.mjs";

const OFFER = { price_pair_cents: 89000, price_group_cents: 45000, regular_cents: 105000 };

test("price each: 2 students pay the pair price, 3 to 6 the group price", () => {
  assert.equal(bestiePriceEach(2, OFFER), 89000);
  for (const n of [3, 4, 5, 6]) assert.equal(bestiePriceEach(n, OFFER), 45000);
});

test("price each: a size that is not sold has no price", () => {
  for (const n of [0, 1, 7, 2.5, NaN]) assert.equal(bestiePriceEach(n, OFFER), null);
  assert.equal(bestiePriceEach(3, null), null);
  assert.equal(bestiePriceEach(3, { price_group_cents: 0 }), null);
});

test("total: the host pays for the whole group", () => {
  assert.equal(bestieTotal(2, OFFER), 178000);
  assert.equal(bestieTotal(3, OFFER), 135000);
  assert.equal(bestieTotal(6, OFFER), 270000);
  assert.equal(bestieTotal(7, OFFER), null);
});

test("sizes: never more than the class has room for", () => {
  assert.deepEqual(bestieSizes(10), [2, 3, 4, 5, 6]);
  assert.deepEqual(bestieSizes(4), [2, 3, 4]);
  assert.deepEqual(bestieSizes(2), [2]);
  assert.deepEqual(bestieSizes(1), []);
  assert.deepEqual(bestieSizes(NaN), []);
});

test("saving: against the regular price, and nothing when there is none", () => {
  assert.equal(bestieSaving(2, OFFER), 16000);
  assert.equal(bestieSaving(3, OFFER), 60000);
  assert.equal(bestieSaving(3, { ...OFFER, regular_cents: null }), null);
  assert.equal(bestieSaving(2, { ...OFFER, regular_cents: 80000 }), null);
});

test("share link: one path, the token escaped", () => {
  assert.equal(bestieJoinPath("abc123"), "/bestie/join/abc123");
  assert.equal(bestieJoinPath("a/b?c"), "/bestie/join/a%2Fb%3Fc");
});

test("claim refusals read as plain sentences with no em dash", () => {
  for (const r of ["waiver", "no_member", "no_seats", "already_booked", "class_closed", "not_found", "other", null]) {
    const m = bestieClaimMessage(r);
    assert.ok(m.length > 10);
    assert.ok(!m.includes("\u2014"));
  }
  assert.match(bestieClaimMessage("waiver"), /waiver/);
});

test("free first class sentence: only when one would be cancelled", () => {
  assert.equal(bestieFreeFirstNote(0, null), "");
  assert.match(bestieFreeFirstNote(1, null), /cancelled at no charge/);
  assert.doesNotMatch(bestieFreeFirstNote(1, null), /reservation credit/);
  assert.match(bestieFreeFirstNote(1, "₱200"), /₱200 reservation fee you paid stays on your account as reservation credit/);
  assert.ok(!bestieFreeFirstNote(1, "₱200").includes("\u2014"));
});

test("the three Bestie emails are listed for the studio, in plain words", () => {
  const all = TEMPLATE_GROUPS.flatMap((g) => g.keys ?? []);
  for (const k of ["bestie_host_paid", "bestie_seat_claimed", "bestie_lost_seat"]) {
    const t = all.find((x) => x.key === k);
    assert.ok(t, k);
    assert.ok(!`${t.label}${t.when}`.includes("\u2014"));
  }
});

test("the migration's Bestie emails use the studio voice and no em dash", () => {
  const sql = readFileSync(new URL("../supabase/migrations/20260834570000_decision151_bestie_pass_1.sql", import.meta.url), "utf8");
  const from = sql.indexOf("bestie_host_paid");
  assert.ok(from > 0);
  assert.ok(sql.includes("See you at the reformer!🎀"));
  assert.ok(sql.includes("RPC Studio"));
});
