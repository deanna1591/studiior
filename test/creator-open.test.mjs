// Decisions 134 (l) and 134 (m): the open parameter, the login return, the
// reminder wording, and the email tokens ({open_sessions} dropped with its line).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  openValue, creatorPath, creatorLoginPath, creatorTokenPath, openBlock, remindAllConfirm, remindToast,
  lastRemindedLine, AUDIENCES, needsOpenMonth, fillOpenSessions, previewFill, confirmLines, sentToast, pickMonth,
} from "../lib/creator-open.mjs";
import { safeNext, buildAuthCallback } from "../lib/auth-redirect.mjs";
import { renderBody } from "../lib/email-body.mjs";
import { pushContent } from "../lib/push.mjs";

test("the open parameter takes four values and ignores anything else", () => {
  for (const v of ["post", "insights", "fix", "sessions"]) assert.equal(openValue(v), v);
  for (const v of ["", "Post", "admin", "//evil", null, undefined, 3, {}]) assert.equal(openValue(v), null);
  assert.equal(openValue(["sessions", "post"]), "sessions");
  assert.equal(creatorPath("post"), "/creator?open=post");
  assert.equal(creatorPath("nonsense"), "/creator");
  assert.equal(creatorPath(), "/creator");
});

test("a signed-out visitor goes to the login with the full return address", () => {
  assert.equal(creatorLoginPath("insights"), "/login?next=%2Fcreator%3Fopen%3Dinsights");
  assert.equal(creatorLoginPath(null), "/login?next=%2Fcreator");
  const next = new URL("https://x.test" + creatorLoginPath("fix")).searchParams.get("next");
  assert.equal(next, "/creator?open=fix");
  // The login's own guard keeps it, so they land back on the same form.
  assert.equal(safeNext(next), "/creator?open=fix");
});

test("the personal link keeps the place to open through the sign-in email", () => {
  const t = "ab".repeat(24);
  assert.equal(creatorTokenPath(t, "sessions"), `/creator/${t}?open=sessions`);
  assert.equal(creatorTokenPath(t + "/../x", "bad"), `/creator/${t}`);
  const cb = buildAuthCallback("https://reform.studiior.app", creatorTokenPath(t, "sessions"));
  assert.equal(new URL(cb).searchParams.get("next"), `/creator/${t}?open=sessions`);
});

test("fix opens the post unless only the insights have a fix", () => {
  assert.equal(openBlock("fix", { postFix: true, insightsFix: true }), "post");
  assert.equal(openBlock("fix", { postFix: false, insightsFix: true }), "insights");
  assert.equal(openBlock("fix"), "post");
  assert.equal(openBlock("sessions"), "sessions");
  assert.equal(openBlock("x"), null);
});

test("the page and the invite link read the parameter", () => {
  const page = readFileSync(new URL("../app/member/creator/page.tsx", import.meta.url), "utf8");
  assert.match(page, /openValue\(searchParams\?\.open\)/);
  assert.match(page, /redirect\(creatorLoginPath\(open\)\)/);
  const tok = readFileSync(new URL("../app/member/creator/[token]/page.tsx", import.meta.url), "utf8");
  assert.match(tok, /redirect\(creatorPath\(open\)\)/);
  const view = readFileSync(new URL("../app/member/creator/creator-view.tsx", import.meta.url), "utf8");
  assert.match(view, /<OpenAt block=\{at\} \/>/);
});

test("a creator push opens the link it carries, on the member host only", () => {
  const base = "https://reform.studiior.app";
  const at = (links) => pushContent({ template: "creator_post_reminder", subject: "s", links }, base).url;
  assert.equal(at({ url: `${base}/creator?open=post` }), `${base}/creator?open=post`);
  assert.equal(at({ url: "https://evil.example/creator?open=post" }), `${base}/creator`);
  assert.equal(at({}), `${base}/creator`);
  const m = pushContent({ template: "creator_message", subject: "s",
    links: { url: `${base}/creator?open=sessions`, push_body: "January sessions are open" } }, base);
  assert.deepEqual(m, { title: "Creator Collab", body: "January sessions are open", url: `${base}/creator?open=sessions` });
});

test("Remind all says who gets one and who already had one", () => {
  assert.equal(remindAllConfirm(0, 0), "Nobody owes anything right now.");
  assert.equal(remindAllConfirm(3, 0), "Send a reminder to 3 creators?");
  assert.equal(remindAllConfirm(3, 2), "Send a reminder to 1 creator? 2 already reminded today.");
  assert.equal(remindAllConfirm(2, 2), "Everyone who owes something was already reminded today.");
  assert.equal(remindToast({ sent: 3, already_today: 0 }), "Reminder sent to 3 creators.");
  assert.equal(remindToast({ sent: 1, already_today: 2 }), "Reminder sent to 1 creator. 2 already reminded today.");
  assert.equal(remindToast({ sent: 0, already_today: 1 }), "1 already reminded today.");
  assert.equal(remindToast({ sent: 0, nothing_owed: 1 }), "Nothing to remind: nothing is owed.");
  assert.equal(lastRemindedLine("2026-12-14T02:00:00Z", "Asia/Manila"), "Last reminded 14 Dec");
  assert.equal(lastRemindedLine(null, "Asia/Manila"), null);
});

test("five audiences, the first one Haven't booked yet", () => {
  assert.deepEqual(AUDIENCES.map((a) => a.key), ["not_booked", "booked", "owing", "everyone", "ticked"]);
  assert.equal(AUDIENCES[0].label, "Haven't booked yet");
});

const DRAFT = ["Hi {first_name},", "{month} is now open for Creator Collab sessions, and your free class is still waiting for you.",
  "{open_sessions}", "Spots are limited each month, so book yours while they are open.",
  "[Book my session]({creator_link}){button}", "See you at the reformer!🎀", "RPC Studio"].join("\n\n");

test("{open_sessions} becomes one line per session", () => {
  const out = fillOpenSessions(DRAFT, ["Sat 3 Jan, 9:00 AM", "Sun 4 Jan, 10:00 AM"]);
  assert.ok(out.includes("\n\nSat 3 Jan, 9:00 AM\nSun 4 Jan, 10:00 AM\n\n"));
  const html = renderBody(out, { accent: "#000000" }).html;
  assert.match(html, /Sat 3 Jan, 9:00 AM<br\s*\/?>Sun 4 Jan, 10:00 AM/);
});

test("with no sessions the token is dropped with its line, and nothing else moves", () => {
  const out = fillOpenSessions(DRAFT, []);
  assert.ok(!out.includes("{open_sessions}"));
  assert.equal(out.split("\n\n").length, DRAFT.split("\n\n").length - 1);
  assert.ok(!/\n{3,}/.test(out));
  assert.ok(out.includes("still waiting for you.\n\nSpots are limited"));
  // Inside a longer paragraph only its own line goes.
  assert.equal(fillOpenSessions("Open now:\n{open_sessions}\nBook soon.", null), "Open now:\nBook soon.");
});

test("the tokens that need an open month", () => {
  assert.equal(needsOpenMonth("{first_name}, {month} creator sessions are open", ""), true);
  assert.equal(needsOpenMonth("Hello", "{seats_left} left"), true);
  assert.equal(needsOpenMonth("Hello {first_name}", "See {creator_link}"), false);
});

test("the seeded draft renders with every token filled and the button on the creator link", () => {
  const vals = { first_name: "Ana", month: "January", seats_left: 22, campaign_name: "Creator Collab",
    creator_link: "https://reform.studiior.app/creator?open=sessions" };
  const subject = previewFill("{first_name}, {month} creator sessions are open", vals);
  assert.equal(subject, "Ana, January creator sessions are open");
  const r = renderBody(previewFill(fillOpenSessions(DRAFT, ["Sat 3 Jan, 9:00 AM"]), vals), { accent: "#000000" });
  assert.ok(!/\{[a-z_]+\}/.test(r.text), r.text);
  assert.ok(r.html.includes('href="https://reform.studiior.app/creator?open=sessions"'));
  assert.ok(r.text.includes("Book my session: https://reform.studiior.app/creator?open=sessions"));
  assert.ok(!r.text.includes("—"));
  assert.ok(r.text.endsWith("See you at the reformer!🎀\n\nRPC Studio"));
});

test("the confirm sheet", () => {
  const a = { count: 7, unsubscribed: 2, emailed_today: 1, free_used: 4, have_app: 3, sample_first_name: "Ana" };
  assert.deepEqual(confirmLines(a, { audience: "everyone", push: true }), [
    "This will go to 7 creators.", "2 unsubscribed and will be skipped.",
    "1 already had an email from you today and will be skipped.",
    "4 have already used their free class.", "3 have the app."]);
  assert.deepEqual(confirmLines({ ...a, count: 1, unsubscribed: 0, emailed_today: 0 }, { audience: "not_booked" }),
    ["This will go to 1 creator."]);
  assert.equal(sentToast({ sent: 5, skipped: 4 }), "Sent to 5 creators. 4 skipped.");
  assert.equal(sentToast({ sent: 1, skipped: 0 }), "Sent to 1 creator.");
});

test("Step 69a: the confirm sheet names the chosen month", () => {
  const a = { count: 57, unsubscribed: 0, emailed_today: 0, free_used: 0, have_app: 4, sample_first_name: "Ana" };
  assert.equal(confirmLines(a, { audience: "not_booked", month: "January" })[0], "This will go to 57 creators for January sessions.");
  assert.equal(confirmLines({ ...a, count: 1 }, { month: "December" })[0], "This will go to 1 creator for December sessions.");
});

test("Step 69a: the month a draft opens on", () => {
  const both = [{ month_start: "2026-12-01" }, { month_start: "2027-01-01" }];
  // The default from the database (next month when open with seats).
  assert.equal(pickMonth(null, both, "2027-01-01"), "2027-01-01");
  // A saved month still offered wins; Use again restores it.
  assert.equal(pickMonth("2026-12-01", both, "2027-01-01"), "2026-12-01");
  // A saved month no longer offered falls back to the default.
  assert.equal(pickMonth("2026-11-01", both, "2027-01-01"), "2027-01-01");
  // Only this month open: it is the choice.
  assert.equal(pickMonth(null, [{ month_start: "2026-12-01" }], "2026-12-01"), "2026-12-01");
  assert.equal(pickMonth(null, [], null), null);
});

test("Step 69a: the composer has a Month choice and the save carries it", () => {
  const ui = readFileSync(new URL("../app/staff/creators/[id]/outreach.tsx", import.meta.url), "utf8");
  assert.match(ui, /data-testid="email-month"/);
  assert.match(ui, /fillOpenSessions\(body, chosen\?\.sessions \?\? \[\]\)/);
  assert.match(ui, /month: chosen\?\.month/);
  const act = readFileSync(new URL("../app/staff/creators/actions.ts", import.meta.url), "utf8");
  assert.match(act, /month: d\.month \?\? ""/);
});
