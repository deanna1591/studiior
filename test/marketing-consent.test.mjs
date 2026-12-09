// Step 57, Decision 114 (a): the sign-up box's value, and where the one question sits.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { boxTicked, marketingMetadata, finishBoxDefault, showMarketingSheet } from "../lib/marketing-consent.mjs";

const read = (p) => readFileSync(new URL("../" + p, import.meta.url), "utf8");
const form = (v) => { const f = new FormData(); if (v !== undefined) f.set("marketing_opt_in", v); return f; };

test("the box's value travels with the studio it was given at", () => {
  assert.equal(boxTicked(form("on")), true);
  assert.equal(boxTicked(form()), false);
  assert.deepEqual(marketingMetadata(form("on"), "reform"), { marketing_opt_in: true, marketing_studio: "reform" });
  assert.deepEqual(marketingMetadata(form(), "reform"), { marketing_opt_in: false, marketing_studio: "reform" });
  assert.deepEqual(marketingMetadata(form("on"), null), {}, "no studio, no answer");
});

test("the first screen asks, ticked by default, and signUp carries it", () => {
  const f = read("app/member/signup/form.tsx");
  assert.match(f, /name="marketing_opt_in" defaultChecked\n/);
  assert.ok(f.includes("Send me studio news and offers."));
  assert.ok(f.indexOf('name="password"') < f.indexOf("marketing_opt_in"));
  assert.ok(read("app/member/actions.ts").includes("password_set: true, ...marketingMetadata(fd, currentSlug())"));
});

test("the finish screen keeps its box: ticked, unless unticked on the first screen here", () => {
  assert.equal(finishBoxDefault({}, "reform"), true);
  assert.equal(finishBoxDefault(undefined, "reform"), true);
  assert.equal(finishBoxDefault({ marketing_opt_in: true, marketing_studio: "reform" }, "reform"), true);
  assert.equal(finishBoxDefault({ marketing_opt_in: false, marketing_studio: "reform" }, "reform"), false);
  assert.equal(finishBoxDefault({ marketing_opt_in: false, marketing_studio: "other" }, "reform"), true);
});

test("(7) no member screen updates members by studio alone", () => {
  const files = readdirSync(new URL("../app/member", import.meta.url), { recursive: true }).filter((f) => /\.tsx?$/.test(f));
  assert.ok(files.length > 50);
  for (const f of files) {
    for (const m of read("app/member/" + f).matchAll(/from\("members"\)\s*\.update\([\s\S]*?;/g)) {
      assert.ok(/\.eq\("(id|user_id)"/.test(m[0]), `${f}: ${m[0]}`);
      assert.ok(!m[0].includes("marketing_opt_in"), `${f}: consent goes through member_answer_marketing`);
    }
  }
});

test("order on Home: phone sheet, waiver card, this question, then push", () => {
  const ready = { ask: true, hasPhone: true, needsWaiver: false };
  assert.equal(showMarketingSheet(ready), true);
  assert.equal(showMarketingSheet({ ...ready, hasPhone: false }), false, "the phone sheet first");
  assert.equal(showMarketingSheet({ ...ready, needsWaiver: true }), false, "the waiver card first");
  assert.equal(showMarketingSheet({ ...ready, ask: false }), false);
  assert.ok(read("components/member/marketing-sheet.tsx").includes("data-push-hold"), "push waits for the next open");
});

test("the sheet's words, and Home is the only page that draws it", () => {
  const s = read("components/member/marketing-sheet.tsx");
  for (const t of ["Get studio news and offers?", "Class drops, promos and studio updates, about once a week.", "Yes, please", "No thanks"]) {
    assert.ok(s.includes(t), t);
  }
  const uses = readdirSync(new URL("../app", import.meta.url), { recursive: true })
    .filter((f) => /\.tsx$/.test(f) && read("app/" + f).includes("marketing-sheet"));
  assert.deepEqual(uses, ["member/page.tsx"]);
});

test("the suite runs the migration's own backfill", () => {
  const mig = read("supabase/migrations/20260834210000_decision114a_marketing_consent.sql");
  const bf = read("test/consent_114a_test.sql").split("-- backfill:start\n")[1].split("\n-- backfill:end")[0];
  assert.ok(bf.length > 400 && mig.includes(bf));
  assert.ok(!/set[^;]*marketing_opt_in\s*=/.test(bf), "never a consent");
});
