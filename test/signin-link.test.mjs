// Step 39: Decision 134 (h), a creator can always sign in.
// Runs with zero deps:  node --test test/signin-link.test.mjs
//
//  - the "Set a password" card rule: a session opened by link without the
//    password_set mark shows it; the mark hides it for good; Later hides it for
//    this visit only; a password session never sees it;
//  - what Save does with Supabase's answer (the not-recent line, too short,
//    the same password);
//  - the login pages' link sender: the neutral sentence, an empty address;
//  - the coach next skips the member claim;
//  - the wiring: where the mark is written, the sender's shouldCreateUser,
//    the card on /creator, the link on both login pages.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  showPasswordCard, openedByLink, hasPasswordMark, passwordProblem, saveOutcome, linkRequest,
  REAUTH_LINE, SHORT_LINE, LINK_SENT, LINK_EMAIL, LATER_KEY,
} from "../lib/password-card.mjs";
import { isCoachNext } from "../lib/auth-redirect.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const link = [{ method: "otp", timestamp: 1 }];
const signup = [{ method: "email/signup", timestamp: 1 }];
const pw = [{ method: "password", timestamp: 1 }];

test("the lines, as recorded", () => {
  assert.equal(REAUTH_LINE, "Open your sign-in link again to set a password.");
  assert.equal(LINK_SENT, "If that email has an account, the link is on its way");
  assert.equal(SHORT_LINE, "Pick a password of at least 8 characters.");
});

test("link sign-in without a password: the card", () => {
  assert.equal(showPasswordCard({ amr: link, meta: {}, later: false }), true);
  assert.equal(showPasswordCard({ amr: link, meta: null, later: false }), true);
  assert.equal(showPasswordCard({ amr: [{ method: "magiclink" }], meta: {}, later: false }), true);
  assert.equal(showPasswordCard({ amr: signup, meta: { full_name: "Ana" }, later: false }), true,
    "a new creator's confirm-signup link");
});

test("password set: gone for good", () => {
  assert.equal(showPasswordCard({ amr: link, meta: { password_set: true }, later: false }), false);
  assert.equal(hasPasswordMark({ password_set: "true" }), false, "only a real true counts");
});

test("Later: hidden this visit, back on the next", () => {
  assert.equal(showPasswordCard({ amr: link, meta: {}, later: true }), false);
  assert.equal(showPasswordCard({ amr: link, meta: {}, later: false }), true, "a new visit has no Later");
  assert.equal(LATER_KEY, "studiior.pw.later");
  assert.ok(read("components/member/set-password-card.tsx").includes("sessionStorage.setItem(LATER_KEY"),
    "Later lives in sessionStorage, which ends with the visit");
});

test("a password session never sees it", () => {
  assert.equal(showPasswordCard({ amr: pw, meta: {}, later: false }), false);
  for (const amr of [null, undefined, [], "otp", [{}]]) assert.equal(openedByLink(amr), false, String(amr));
});

test("Save: too short, not recent, same password, done", () => {
  assert.equal(passwordProblem("short"), SHORT_LINE);
  assert.equal(passwordProblem("12345678"), null);
  assert.deepEqual(saveOutcome(null), { done: true });
  assert.deepEqual(saveOutcome({ code: "reauthentication_needed", message: "Password update requires reauthentication" }),
    { done: false, line: REAUTH_LINE });
  assert.deepEqual(saveOutcome({ message: "Password update requires reauthentication." }), { done: false, line: REAUTH_LINE });
  assert.deepEqual(saveOutcome({ code: "same_password", message: "New password should be different from the old password." }),
    { done: true });
  assert.deepEqual(saveOutcome({ code: "weak_password", message: "Password should be at least 8 characters." }),
    { done: false, line: SHORT_LINE });
});

test("the link sender: one neutral sentence, an empty address asks", () => {
  assert.deepEqual(linkRequest(""), { error: LINK_EMAIL });
  assert.deepEqual(linkRequest("not-an-email"), { error: LINK_EMAIL });
  assert.deepEqual(linkRequest("  Ana@Example.com "), { email: "ana@example.com" });
  const actions = read("app/member/actions.ts");
  const sender = actions.slice(actions.indexOf("export async function sendSignInLink"));
  assert.ok(sender.includes("shouldCreateUser: false"), "existing logins only");
  assert.ok(sender.includes("buildAuthCallback(origin, next)"), "next carried through the callback");
  assert.ok(!/if \(error\)/.test(sender), "never branches on Supabase's answer");
  const ui = read("components/member/signin-link.tsx");
  assert.ok(ui.includes("{ ok: true, line: LINK_SENT }"));
  assert.ok(ui.includes("Email me a sign-in link"));
});

test("a coach next skips the member claim", () => {
  assert.equal(isCoachNext("/instructor"), true);
  assert.equal(isCoachNext("/instructor/schedule"), true);
  assert.equal(isCoachNext("/"), false);
  assert.equal(isCoachNext("/creator"), false);
  assert.equal(isCoachNext("/instructors-club"), false);
  assert.equal(isCoachNext("//evil.example/instructor"), false);
  const cb = read("app/member/auth/callback/route.ts");
  assert.ok(cb.indexOf("isCoachNext(next)") < cb.indexOf("claim_member_by_email"), "before the claim");
});

test("the wiring", () => {
  const actions = read("app/member/actions.ts");
  assert.ok(actions.includes("await markPasswordSet(supabase, signed.user?.user_metadata)"), "member password sign-in");
  assert.ok(actions.includes("data: { full_name: fullName, password_set: true }"), "sign-up");
  assert.ok(actions.includes('password: String(fd.get("password") ?? ""), data: { password_set: true }'), "member reset");
  assert.ok(read("app/staff/actions.ts").includes("data: { password_set: true }"), "staff reset");
  assert.ok(read("app/member/instructor/login/actions.ts").includes("await markPasswordSet(supabase"), "coach sign-in");
  assert.ok(read("components/member/set-password-card.tsx").includes("updateUser({ password: pw, data: { password_set: true } })"),
    "Save sets the password and the mark in one client call");
  assert.ok(read("components/member/set-password-card.tsx").includes("if (out.done) await supabase.auth.refreshSession()"),
    "the session token is renewed so the mark is seen on the next visit");
  assert.ok(read("components/member/set-password-card.tsx").includes("if (out.done && error) await supabase.auth.updateUser({ data: { password_set: true } })"),
    "the same password: the mark is written on its own");
  const page = read("app/member/creator/page.tsx");
  assert.ok(page.includes("supabase.auth.getClaims()") && page.includes("{askPassword && <SetPasswordCard />}"));
  assert.ok(page.includes("await supabase.auth.getUser()"), "the login, not the token, has the last word on the mark");
  assert.ok(read("app/member/login/form.tsx").includes('<SignInLink next={next} role="member"'));
  assert.ok(read("app/member/instructor/login/form.tsx").includes('<SignInLink next="/instructor" role="instructor"'));
});
