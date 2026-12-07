// Step 49: Decision 88 (g), the intro offer disappears once used.
// Runs with zero deps:  node --test test/intro-offer.test.mjs
//
//  - hideUsedIntro / usedIntroRedirect (lib/intro-offer.mjs): a member who has
//    had the intro offer (member_bootstrap.trial_used) gets no trial plan and is
//    sent from /buy/{trial plan} to /buy; a first-timer and a creator-only member
//    (tryout is a class pack, trial_used false) are unchanged;
//  - the wiring: My plan, the signed-in /buy list and the signed-in /buy/{plan}
//    read trial_used through these helpers, with no sentence in place of Buy;
//    signed-out /buy reads the session only to filter.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { hideUsedIntro, usedIntroRedirect } from "../lib/intro-offer.mjs";

const mk = (id, type, extra = {}) => ({ id, type, ...extra });
// Reform's shape: the Intro Offer (trial), a drop-in, packs, a membership.
const plans = [
  mk("intro", "trial"), mk("drop", "drop_in"), mk("p5", "class_pack"),
  mk("p10", "class_pack"), mk("unl", "recurring"), mk("duo", "group"),
];
const ids = (xs) => xs.map((p) => p.id);
const read = (f) => readFileSync(new URL("../" + f, import.meta.url), "utf8");

test("88 (g): a member who has had the intro gets every plan but the trial, in order", () => {
  assert.deepEqual(ids(hideUsedIntro(plans, true)), ["drop", "p5", "p10", "unl", "duo"]);
  // Every trial plan goes, not only the studio's intro_offer_plan_id.
  assert.deepEqual(ids(hideUsedIntro([mk("a", "trial"), mk("b", "trial"), mk("c", "drop_in")], true)), ["c"]);
});

test("88 (g): a first-timer sees the list exactly as given", () => {
  assert.deepEqual(ids(hideUsedIntro(plans, false)), ids(plans));
  assert.equal(hideUsedIntro(plans, false), plans);
});

test("88 (g): a creator-only member (trial_used false: the tryout is a class pack) is unchanged", () => {
  const withTryout = [...plans, mk("tryout", "class_pack", { restrictions: { creator_campaign_id: "c1" } })];
  assert.deepEqual(ids(hideUsedIntro(withTryout, false)), ids(withTryout));
});

test("88 (g): an unknown flag (signed out, null) never hides anything", () => {
  assert.deepEqual(ids(hideUsedIntro(plans, null)), ids(plans));
  assert.deepEqual(ids(hideUsedIntro(plans, undefined)), ids(plans));
  assert.deepEqual(hideUsedIntro(null, true), []);
  assert.deepEqual(hideUsedIntro(undefined, false), []);
});

test("88 (g): /buy/{trial plan} sends a used-intro member to /buy, and nobody else", () => {
  assert.equal(usedIntroRedirect(mk("intro", "trial"), true), "/buy");
  assert.equal(usedIntroRedirect(mk("intro", "trial"), false), null);   // first-timer
  assert.equal(usedIntroRedirect(mk("intro", "trial"), null), null);
  for (const t of ["drop_in", "class_pack", "recurring", "group"]) {
    assert.equal(usedIntroRedirect(mk("x", t), true), null, t);
  }
  assert.equal(usedIntroRedirect(null, true), null);
});

test("88 (g) wiring: My plan hides the used trial and shows no sentence for it", () => {
  const src = read("app/member/account/plan/page.tsx");
  assert.match(src, /import \{ hideUsedIntro \} from "@\/lib\/intro-offer"/);
  assert.match(src, /const shownCatalogue = hideUsedIntro\([\s\S]*?settings\.trialUsed\);/);
  assert.ok(!src.includes("INTRO_USED_SENTENCE"), "no intro-used sentence on My plan");
});

test("88 (g) wiring: the /buy list filters only for a signed-in member", () => {
  const src = read("app/member/buy/page.tsx");
  assert.match(src, /const ctx = await getMemberContext\(\);/);
  assert.match(src, /const listed = hideUsedIntro\(studio\.listed, ctx\?\.bootstrap\?\.trial_used \?\? false\);/);
  assert.ok(!/studio\.listed\.(map|length)/.test(src), "the page renders the filtered list");
  assert.ok(!src.includes("redirect("), "the list page never redirects");
});

test("88 (g) wiring: /buy/{plan} signed in redirects a used trial, signed out unchanged", () => {
  const src = read("app/member/buy/[plan]/page.tsx");
  const signedIn = src.slice(src.indexOf("// --- Signed in"));
  const signedOut = src.slice(src.indexOf("if (!ctx) {"), src.indexOf("// --- Signed in"));
  assert.match(signedIn, /const introGone = usedIntroRedirect\(plan, settings\.trialUsed\);\s*if \(introGone\) redirect\(introGone\);/);
  assert.ok(!signedOut.includes("usedIntroRedirect") && !signedOut.includes("trial_used"), "signed-out branch untouched");
  assert.ok(!src.includes("INTRO_USED_SENTENCE") && !src.includes("introUsed"), "no intro-used sentence");
  // Signed out still says the offer is once per person (Decision 118: decided at claim).
  assert.ok(signedOut.includes("The intro offer is for first-timers, once per person."));
});

test("88 (g): untouched places keep their own trial handling", () => {
  // Class checkout already hides a used trial (checkoutPlanOrder).
  assert.match(read("lib/checkout.mjs"), /if \(p\.type === "trial" && trialUsed\) return false;/);
  // Record a payment keeps the staff sentence.
  assert.ok(read("app/staff/members/[id]/payment/form.tsx").includes("INTRO_USED_SENTENCE"));
});
