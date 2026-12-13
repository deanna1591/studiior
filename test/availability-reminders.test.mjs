// Decision 140: reminding coaches to send their availability.
//
// The pure pieces (status words, button and toast sentences, the form link,
// the safe return path after sign-in, the push) and source pins on the pages
// and the migration, so the wiring cannot drift from the decision unnoticed.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import {
  STATUS_LABEL, statusLabel, REMINDER_SENTENCE, remindLabel, remindConfirm, remindToast,
  validPeriod, coachFormPath, statusDetail,
} from "../lib/availability-reminders.mjs";
import { coachReturn, safeNext, isCoachNext, buildAuthCallback } from "../lib/auth-redirect.mjs";
import { PUSH_TEMPLATES, pushContent } from "../lib/push.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const MIG_NAME = readdirSync(new URL("../supabase/migrations/", import.meta.url))
  .find((f) => f.endsWith("_decision140_availability_reminders.sql"));
const MIG = read(`supabase/migrations/${MIG_NAME}`);

test("the status list uses the decided words", () => {
  assert.deepEqual(STATUS_LABEL, {
    none: "Not started", draft: "Draft", submitted: "Sent",
    changes_requested: "Changes requested", approved: "Approved",
    pattern: "On file (weekly pattern)",
  });
  assert.equal(statusLabel("pattern"), "On file (weekly pattern)");
  assert.equal(statusLabel("something else"), "Not started");
});

test("the button shows how many will receive it, and the toast how many did", () => {
  assert.equal(remindLabel(7), "Remind coaches (7)");
  assert.equal(remindLabel(0), "Remind coaches (0)");
  assert.equal(remindConfirm(7, "January"), "Send a reminder to 7 coaches to send their January availability?");
  assert.equal(remindConfirm(1, "January"), "Send a reminder to 1 coach to send their January availability?");
  assert.equal(remindToast(7), "Reminder sent to 7 coaches.");
  assert.equal(remindToast(1), "Reminder sent to 1 coach.");
  assert.equal(remindToast(0), "Nobody to remind today.");
});

test("the page sentence is the decided one", () => {
  assert.equal(REMINDER_SENTENCE, "Reminders go out 3 days before, on the due date and for 5 days after.");
});

test("a month is the 1st of it", () => {
  assert.ok(validPeriod("2027-01-01"));
  for (const bad of ["2027-01-02", "2027-13-01", "2027-1-01", "January", "", null, undefined, 20270101,
    "2027-01-01/../x", "2027-01-01&next=//evil.example"]) {
    assert.equal(validPeriod(bad), false, String(bad));
  }
});

test("the form link carries the month", () => {
  assert.equal(coachFormPath("2027-01-01"), "/instructor/availability?p=2027-01-01");
  assert.equal(coachFormPath(null), "/instructor/availability");
  assert.equal(coachFormPath("nonsense"), "/instructor/availability");
});

test("status detail: the status date, then the last reminder", () => {
  const fmt = (iso) => iso.slice(0, 10);
  assert.equal(statusDetail({ state_at: "2026-12-13T02:00:00Z", last_reminded_at: "2026-12-17T02:00:00Z", has_login: true }, fmt),
    "2026-12-13 · Last reminded 2026-12-17");
  assert.equal(statusDetail({ state_at: null, last_reminded_at: null, has_login: true }, fmt), "");
  assert.equal(statusDetail({ state_at: null, last_reminded_at: "2026-12-17T02:00:00Z", has_login: true }, fmt),
    "Last reminded 2026-12-17");
  assert.equal(statusDetail({ state_at: null, last_reminded_at: null, has_login: false }, fmt),
    "no login, so no reminder can reach them");
});

test("after sign-in a coach returns to the form on the linked month", () => {
  assert.equal(coachReturn("/instructor/availability?p=2027-01-01"), "/instructor/availability?p=2027-01-01");
  assert.equal(coachReturn("/instructor/availability"), "/instructor/availability");
  assert.equal(coachReturn("/instructor"), "/instructor");
  // The email sign-in link carries the same path through the callback.
  assert.ok(isCoachNext("/instructor/availability?p=2027-01-01"));
  assert.equal(buildAuthCallback("https://reformcollective.studiior.app", "/instructor/availability?p=2027-01-01"),
    "https://reformcollective.studiior.app/auth/callback?next=%2Finstructor%2Favailability%3Fp%3D2027-01-01");
});

test("the return path cannot leave the coach app or loop on the login", () => {
  for (const bad of [undefined, null, "", "https://evil.example/instructor", "//evil.example/instructor",
    "/\\evil.example", "/account", "/", "/book", "/instructors", "/instructor/login",
    "/instructor/login?next=/instructor/login", "/instructor\n/x", 42]) {
    assert.equal(coachReturn(bad), "/instructor", String(bad));
  }
  assert.equal(safeNext("/instructor/availability?p=2027-01-01"), "/instructor/availability?p=2027-01-01");
});

test("the push: title, the reminder sentence, and the form on the month", () => {
  assert.ok(PUSH_TEMPLATES.includes("availability_due"));
  const origin = "https://reformcollective.studiior.app";
  const c = pushContent({
    template: "availability_due", subject: "Kai, please send your January availability",
    links: { push_body: "Please send your January availability by 20 December.",
             url: `${origin}/instructor/availability?p=2027-01-01` },
  }, origin);
  assert.equal(c.title, "Your availability");
  assert.equal(c.body, "Please send your January availability by 20 December.");
  assert.equal(c.url, `${origin}/instructor/availability?p=2027-01-01`);
  // A link that is not on the member host is not followed.
  const off = pushContent({ template: "availability_due", subject: "s",
    links: { url: "https://evil.example/instructor/availability" } }, origin);
  assert.equal(off.url, `${origin}/instructor/availability`);
});

test("the staff page: button, status list, copy link and the true sentence", () => {
  const page = read("app/staff/availability/page.tsx");
  assert.ok(page.includes('supabase.rpc("availability_reminder_board"'), "reads the board");
  assert.ok(page.includes("<RemindCoaches"), "renders the button");
  assert.ok(page.includes("statusLabel(c.state)") && page.includes("statusDetail(c, stamp)"), "status and dates");
  assert.ok(page.includes("board?.reminders_running ? ` ${REMINDER_SENTENCE}` : \"\""), "sentence only while running");
  assert.ok(!page.includes("being reminded daily"), "the old sentence is gone");
  const remind = read("app/staff/availability/remind.tsx");
  assert.ok(remind.includes("window.confirm(remindConfirm(count, month))"), "confirms with the count");
  assert.ok(remind.includes("remindToast(r.sent)"), "toast with the number reached");
  assert.ok(remind.includes("navigator.clipboard.writeText(link)") && remind.includes("Copy link"), "copy link");
  const actions = read("app/staff/my/actions.ts");
  assert.ok(actions.includes('supabase.rpc("send_availability_reminders"'), "the action calls the manager function");
});

test("the coach side: the login honours the return path and the form opens on the linked month", () => {
  const lib = read("lib/instructor.ts");
  assert.ok(lib.includes("`/instructor/login?next=${encodeURIComponent(coachReturn(returnTo))}`"));
  const login = read("app/member/instructor/login/page.tsx");
  assert.ok(login.includes("<LoginForm next={coachReturn(searchParams?.next)} />"));
  const form = read("app/member/instructor/login/form.tsx");
  assert.ok(form.includes("useAuthAction(instructorSignIn, next)"));
  assert.ok(form.includes('<SignInLink next={next} role="instructor"'));
  const page = read("app/member/instructor/availability/page.tsx");
  assert.ok(page.includes("const linked = validPeriod(searchParams.p) ? searchParams.p : null;"));
  assert.ok(page.includes("await instructorScreen(coachFormPath(linked))"));
  assert.ok(page.includes("const period = linked ?? nextMonth.toISOString().slice(0, 10);"));
});

test("the migration: cadence, one a day, the approved lock, the wording and no send", () => {
  assert.ok(MIG_NAME, "the Decision 140 migration exists");
  assert.ok(MIG.includes("if not (v_off = -3 or v_off between 0 and 5) then"), "cadence days");
  assert.ok(MIG.includes("(p_now at time zone v_tz)::time < time '09:30'"), "the 09:30 run");
  assert.ok(MIG.includes("v_send := greatest(p_now, (v_today + time '10:00') at time zone v_tz);"), "leaves at 10:00 studio time");
  assert.ok(!MIG.includes("cron.alter_job"), "the sweep's schedule is unchanged");
  assert.ok(MIG.includes("'avail_due:' || p_instructor_id || ':' || p_today"), "one key per coach per day");
  assert.ok(MIG.includes("coalesce(availability_month_open_run(p_studio_id, v_period), false)"), "month open, coalesced");
  assert.ok(MIG.includes("in ('none', 'changes_requested')"), "who is asked");
  assert.ok(MIG.includes("'Your % availability is approved. Ask the studio to reopen it if something has changed.'"));
  // The approved test sits before the upsert.
  assert.ok(MIG.indexOf("availability is approved. Ask the studio") < MIG.indexOf("on conflict (instructor_id, period_start) do update"));
  assert.ok(MIG.includes("'{first_name}, please send your {month} availability'"), "subject");
  assert.ok(MIG.includes("Hi Coach {first_name},\\n\\nPlease send your {month} availability by {due_date}. It takes about two minutes."));
  assert.ok(MIG.includes("Thank you!\\n\\nRPC Studio"), "Reform sign-off with a blank line between");
  assert.ok(MIG.includes("'availability.reminder_sent'"), "audited");
  assert.ok(MIG.includes("'availability_due']"), "push list");
  // The migration itself queues nothing: it never calls the job or the button.
  const body = MIG.replace(/--.*$/gm, "");
  assert.equal((body.match(/\b(select|perform)\s+(queue_availability_reminders|send_availability_reminders|sweep_availability_reminders)/g) || []).length, 0);
});
