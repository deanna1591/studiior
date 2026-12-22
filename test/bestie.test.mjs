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

// ---- Decision 151, build 3: what the host and the desk read -----------------
import { bestieMoneyLines, bestieOwesLabel, BESTIE_COLLECT_METHODS } from "../lib/bestie.mjs";
const read3 = readFileSync;

const peso = (c) => `₱${(c / 100).toLocaleString("en-US")}`;
const M = { id: "g", cutoff_at: "2027-01-01T12:00:00Z", cutoff_when: "Friday 1 January at 8:00 PM", settled: false,
  settled_cents: null, paid_cents: 135000, owed_cents: 0, credited_cents: 0, released_seats: 0,
  can_pay: false, can_cancel: true, currency: "PHP" };

test("before the cut-off the host is told when the price settles", () => {
  const l = bestieMoneyLines(M, peso);
  assert.equal(l[0], "The price is settled on Friday 1 January at 8:00 PM, on the students who have claimed a seat by then.");
  assert.match(l[1], /go back to the class, and what you paid for them returns as studio credit/);
});

test("after the cut-off: owed, credit, or all paid, never two at once", () => {
  const owed = bestieMoneyLines({ ...M, settled: true, settled_cents: 178000, owed_cents: 43000, released_seats: 1 }, peso);
  assert.deepEqual(owed, [
    "Your group's price is settled at ₱1,780.",
    "1 seat nobody claimed went back to the class.",
    "₱430 is still to pay. Everyone keeps their seat. You can pay here, or at the front desk before class.",
  ]);
  const credit = bestieMoneyLines({ ...M, settled: true, settled_cents: 105000, credited_cents: 165000, released_seats: 5 }, peso);
  assert.deepEqual(credit, [
    "Your group's price is settled at ₱1,050.",
    "5 seats nobody claimed went back to the class.",
    "₱1,650 is on your account as studio credit.",
  ]);
  assert.deepEqual(bestieMoneyLines({ ...M, settled: true, settled_cents: 135000 }, peso),
    ["Your group's price is settled at ₱1,350.", "Everything is paid."]);
  assert.deepEqual(bestieMoneyLines(null, peso), []);
});

test("the desk's label, and the ways to record a collection", () => {
  assert.equal(bestieOwesLabel(43000, peso), "Owes ₱430");
  assert.equal(bestieOwesLabel(0, peso), "");
  assert.equal(bestieOwesLabel(null, peso), "");
  assert.deepEqual(BESTIE_COLLECT_METHODS.map((m) => m.value), ["cash", "gcash", "bank_transfer", "card_terminal", "other"]);
});

test("none of the host's wording has an em dash, and nothing promises money back", () => {
  const all = [
    ...bestieMoneyLines(M, peso),
    ...bestieMoneyLines({ ...M, settled: true, settled_cents: 1, owed_cents: 1, released_seats: 2 }, peso),
    ...bestieMoneyLines({ ...M, settled: true, settled_cents: 1, credited_cents: 1 }, peso),
  ].join(" ");
  assert.ok(!all.includes("\u2014"));
  assert.ok(!/refund/i.test(all));
});

test("the six build 3 emails are listed for the studio", () => {
  const keys = TEMPLATE_GROUPS.flatMap((g) => g.keys ?? []).map((k) => k.key);
  for (const k of ["bestie_pay_difference", "bestie_pay_difference_reminder", "bestie_difference_paid",
    "bestie_credit_back", "bestie_group_cancelled", "bestie_group_cancelled_bestie"]) assert.ok(keys.includes(k), k);
});

test("the emails: RPC sign-off, a blank line between paragraphs, no em dash, credit never money", () => {
  const sql = read3(new URL("../supabase/migrations/20260834590000_decision151_bestie_pass_3.sql", import.meta.url), "utf8");
  const part = sql.slice(sql.indexOf("insert into notification_templates_overrides"), sql.indexOf("-- ---- 12."));
  assert.equal((part.match(/See you at the reformer!🎀\n\nRPC Studio'/g) ?? []).length, 6);
  assert.ok(!sql.includes("\u2014"));
  assert.ok(!/refund/i.test(part));
  assert.ok(!/₱|PHP \d/.test(part), "prices come from tokens, never typed");
});

test("the page takes no amount from the browser for the difference", () => {
  const act = read3(new URL("../app/member/bestie/actions.ts", import.meta.url), "utf8");
  const top = act.slice(act.indexOf("export async function payBestieDifference"));
  assert.match(top, /rpc\("bestie_topup_begin", \{ p_group_id: groupId \}\)/);
  assert.ok(!/fd\.get\("amount/.test(top));
  assert.match(top, /amountCents: b\.amount_cents/);
});

// ---- Decision 151, build 4: the flyer link, signed out, not on, the Sales card ----
import {
  bestieTag, bestiePath, bestieFlyerLink, bestieAuthLinks, bestieCardRows, bestieTopSchools,
  BESTIE_SIGNED_OUT, BESTIE_NOT_ON, BESTIE_TAG_COOKIE,
} from "../lib/bestie.mjs";
import { safeNext } from "../lib/auth-redirect.mjs";

test("only the word flyer is ever kept as a tag", () => {
  assert.equal(bestieTag("flyer"), "flyer");
  assert.equal(bestieTag(["flyer", "x"]), "flyer");
  for (const v of ["Flyer", "insta", "", null, undefined, "flyer ", "<script>", 7]) assert.equal(bestieTag(v), null);
});

test("the exact flyer link", () => {
  assert.equal(bestieFlyerLink("https://reformcollective.studiior.app"), "https://reformcollective.studiior.app/bestie?from=flyer");
  assert.equal(bestieFlyerLink("https://reformcollective.studiior.app/"), "https://reformcollective.studiior.app/bestie?from=flyer");
  assert.equal(bestiePath(null), "/bestie");
});

test("the tag survives the return address through sign-in and sign-up", () => {
  const l = bestieAuthLinks("flyer");
  assert.equal(l.signup, "/signup?next=%2Fbestie%3Ffrom%3Dflyer");
  assert.equal(l.login, "/login?next=%2Fbestie%3Ffrom%3Dflyer");
  const next = new URLSearchParams(l.signup.split("?")[1]).get("next");
  assert.equal(safeNext(next), "/bestie?from=flyer");
  assert.equal(bestieTag(new URL("https://x.test" + safeNext(next)).searchParams.get("from")), "flyer");
  assert.equal(bestieAuthLinks(null).login, "/login?next=%2Fbestie");
});

test("signed out: the offer in words, no prices, no em dash", () => {
  const all = [BESTIE_SIGNED_OUT.title, BESTIE_SIGNED_OUT.lead, ...BESTIE_SIGNED_OUT.points,
    BESTIE_SIGNED_OUT.signup, BESTIE_SIGNED_OUT.login].join(" ");
  assert.ok(!/₱|PHP|\d{3}/.test(all));
  assert.ok(!all.includes("\u2014"));
  assert.match(all, /students/i);
  assert.match(all, /2 to 6/);
});

test("the signed-out page reads nothing but the public studio, and the page never errors when not on", () => {
  const page = readFileSync(new URL("../app/member/bestie/page.tsx", import.meta.url), "utf8");
  const out = page.slice(page.indexOf("if (!(await currentUserId()))"), page.indexOf("await memberScreen()"));
  assert.ok(!/\.rpc\(|\.from\(/.test(out), "no database read in the signed-out branch");
  assert.match(out, /buyStudio\(\)/);
  assert.match(page, /BESTIE_NOT_ON\.href/);
  assert.match(page, /offerRaw \?\? \{ on: false \}/);
  assert.equal(BESTIE_NOT_ON.href, "/book");
  assert.equal(BESTIE_NOT_ON.title, "Bestie Pass is not on right now");
  assert.ok(!Object.values(BESTIE_NOT_ON).join(" ").includes("\u2014"));
});

test("the backup cookie holds only the word flyer", () => {
  const src = readFileSync(new URL("../app/member/bestie/flyer-tag.tsx", import.meta.url), "utf8");
  assert.equal(BESTIE_TAG_COOKIE, "bestie_from");
  assert.match(src, /\$\{BESTIE_TAG_COOKIE\}=\$\{BESTIE_FLYER_TAG\}; Max-Age=/);
  assert.match(src, /SameSite=Lax/);
});

test("the Sales card rows, and no card before Bestie Pass was ever on", () => {
  const p = (c) => `₱${(c / 100).toLocaleString("en-US")}`;
  assert.deepEqual(bestieCardRows({ shown: false }, p), []);
  assert.deepEqual(bestieCardRows(null, p), []);
  const rows = bestieCardRows({ shown: true, groups: 3, cancelled: 1, students: 6, income_cents: 418000,
    credit_cents: 251000, owed_cents: 0, people: 6, returned: 3, flyer_groups: 1, flyer_signups: 1 }, p);
  assert.deepEqual(rows.map((r) => `${r.label}: ${r.value}`), [
    "Groups sold: 3", "Students: 6", "Income: ₱4,180", "Credit given back: ₱2,510",
    "Owed, not yet collected: ₱0", "Returned within 60 days: 3 of 6",
    "Groups from the flyer: 1", "Sign-ups from the flyer: 1", "Groups cancelled: 1",
  ]);
});

test("8 (f): Top schools on the Sales card, five at most, in the order given", () => {
  assert.deepEqual(bestieTopSchools(null), []);
  assert.deepEqual(bestieTopSchools({ shown: false }), []);
  const six = ["UP Diliman", "Ateneo", "DLSU", "FEU", "Mapua", "UST"].map((school, i) => ({ school, students: 6 - i }));
  assert.deepEqual(bestieTopSchools(six).map((r) => `${r.school} ${r.students}`),
    ["UP Diliman 6", "Ateneo 5", "DLSU 4", "FEU 3", "Mapua 2"]);
  assert.deepEqual(bestieTopSchools([{ school: " ", students: 2 }, { school: "UST", students: 0 }, { school: "FEU", students: 1 }]),
    [{ school: "FEU", students: 1 }]);
  const page = readFileSync(new URL("../app/staff/sales/page.tsx", import.meta.url), "utf8");
  assert.match(page, /rpc\("bestie_top_schools"/);
  assert.match(page, /Top schools/);
});
