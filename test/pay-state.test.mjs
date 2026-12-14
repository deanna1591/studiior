// Decision 141: the wording for class pay lines once coaches no longer confirm
// classes for pay, and the screens that must not offer the coach's old button.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, existsSync } from "node:fs";
import {
  CHECK_HEADING, RAN_LABEL, NOT_RUN_LABEL, DID_NOT_TEACH_LABEL, PENDING_LABEL,
  taughtByLabel, payLineNote, checkCountLine, unconfirmedLine, csvPayStatus,
} from "../lib/pay-state.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

test("the manager's choices are worded as decided", () => {
  assert.equal(CHECK_HEADING, "Check this class");
  assert.equal(RAN_LABEL, "It ran, pay the coach");
  assert.equal(NOT_RUN_LABEL, "It did not run");
  assert.equal(DID_NOT_TEACH_LABEL, "Did not teach");
  assert.equal(taughtByLabel("Kai"), "Taught by Kai");
  assert.equal(taughtByLabel(null), "Taught by another coach");
});

test("a class line says pending, being confirmed, or to check", () => {
  assert.equal(PENDING_LABEL, "Pending, class not finished");
  assert.equal(payLineNote("pending", "coach"), PENDING_LABEL);
  assert.equal(payLineNote("ready", "staff"), "Being confirmed");
  assert.equal(payLineNote("check", "staff"), "Check this class");
  assert.equal(payLineNote("check", "coach"), "The studio is checking this class");
  assert.equal(payLineNote("confirmed", "coach"), null);
});

test("the Pay page count and the statement line", () => {
  assert.equal(checkCountLine(0), null);
  assert.equal(checkCountLine(1), "1 class to check: nobody was checked in. A period cannot close until each one is settled.");
  assert.match(checkCountLine(3), /^3 classes to check/);
  assert.equal(unconfirmedLine("₱900", 0), null);
  assert.equal(unconfirmedLine("₱900", 1), "₱900 not confirmed yet (1 class not finished or being checked).");
});

test("the CSV pay status", () => {
  assert.equal(csvPayStatus("check"), "Check this class");
  assert.equal(csvPayStatus("pending"), "Pending");
  assert.equal(csvPayStatus("ready"), "Pending");
  assert.equal(csvPayStatus("confirmed"), "Confirmed");
  assert.equal(csvPayStatus(undefined), "Confirmed");
});

test("the coach app no longer offers a check-in for pay", () => {
  assert.equal(existsSync(new URL("../app/member/instructor/pay-checkin.tsx", import.meta.url)), false);
  const schedule = read("app/member/instructor/schedule/page.tsx");
  assert.doesNotMatch(schedule, /PayCheckIn|Checked in for pay|pay depends/i);
  assert.match(schedule, /checked in/);            // the member check-in count stays
  const actions = read("app/member/instructor/actions.ts");
  assert.doesNotMatch(actions, /instructor_confirm_class/);
});

test("no screen uses the old held wording", () => {
  for (const p of ["app/staff/pay/page.tsx", "app/staff/pay/[periodId]/page.tsx", "app/staff/pay/[periodId]/close.tsx",
                   "components/pay/statement.tsx", "app/staff/roster/[occurrenceId]/release-pay.tsx"]) {
    assert.doesNotMatch(read(p), /has not checked in|held until|held — unconfirmed|Ran as scheduled|>held</, p);
  }
  assert.match(read("app/staff/pay/[periodId]/page.tsx"), /pay_check_items/);
  assert.match(read("app/staff/pay/[periodId]/export/route.ts"), /"Pay status"/);
});
