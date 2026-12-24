// Step 101: Decision 152, build 6d. The Wrapped email link ends on the Wrapped
// after sign-in. Runs with zero deps:  node --test test/member-return.test.mjs
//
//  - the member gate hands the login the member page that was asked for;
//  - Home, sign-in and public pages, coach pages and outside addresses do not
//    become a return page;
//  - signed-out /wrapped ends on /wrapped by password and by emailed link;
//  - signed-in behaviour, the coach flow and the no-Wrapped fallback are as before;
//  - the login screen: the second button and the Wrapped line.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, statSync } from "node:fs";
import {
  memberReturn, memberLoginTarget, isWrappedNext, safeNext, buildAuthCallback,
  confirmDestination, coachReturn, isCoachNext,
} from "../lib/auth-redirect.mjs";
import { WRAPPED_COPY } from "../lib/wrapped-copy.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
// What the login page does with ?next=, and what a full address gives back.
const loginNext = (target) => safeNext(new URL(target, "https://x.test").searchParams.get("next"));

test("the gate carries the member page that was asked for", () => {
  assert.equal(memberLoginTarget("/wrapped", ""), "/login?next=%2Fwrapped");
  assert.equal(memberLoginTarget("/book", "?class=abc&d=2026-12-28"), "/login?next=%2Fbook%3Fclass%3Dabc%26d%3D2026-12-28");
  assert.equal(memberReturn("/account/plan", "?x=1"), "/account/plan?x=1");
  assert.equal(memberReturn("/checkout/1b2c", null), "/checkout/1b2c");
  assert.equal(memberReturn("/class/9", undefined), "/class/9");
  // The round trip: what the gate sends is what the login reads back.
  for (const [p, q] of [["/wrapped", ""], ["/book", "?class=abc"], ["/purchase/7", "?status=paid"], ["/bestie", ""]]) {
    assert.equal(loginNext(memberLoginTarget(p, q)), p + q);
  }
});

test("Home and pages that are not member pages give the plain login", () => {
  for (const p of ["/", "", null, undefined, 7, "/login", "/login/x", "/signup", "/forgot", "/reset", "/auth/callback",
    "/buy", "/buy/abc", "/gift", "/claim/tok", "/unsubscribe", "/install", "/get", "/feed/x.ics",
    "/instructor", "/instructor/wrapped", "/instructor/login", "/instructor/availability"]) {
    assert.equal(memberLoginTarget(p, "?a=1"), "/login", String(p));
  }
});

test("an outside address is refused as a return page", () => {
  for (const bad of ["https://evil.example/wrapped", "//evil.example/wrapped", "/\\evil.example", "javascript:alert(1)",
    "evil.example", "/wrapped\u0000", "/wrapped?next=x", "/wrapped#x"]) {
    assert.equal(memberReturn(bad, ""), "/", bad);
    assert.equal(memberLoginTarget(bad, ""), "/login", bad);
  }
  // A query that is not a query is dropped; a control character refuses the lot.
  assert.equal(memberReturn("/wrapped", "//evil.example"), "/wrapped");
  assert.equal(memberReturn("/wrapped", "?a=\u0001"), "/");
  // The login page's own guard, unchanged: an outside address typed into ?next= lands on Home.
  for (const bad of ["https://evil.example/wrapped", "//evil.example", "/\\evil.example"]) {
    assert.equal(loginNext("/login?next=" + encodeURIComponent(bad)), "/", bad);
    assert.equal(isWrappedNext(bad), false);
  }
  assert.ok(read("app/member/login/page.tsx").includes("const next = safeNext(searchParams?.next);"));
});

test("signed-out /wrapped ends on /wrapped by password", () => {
  const next = loginNext(memberLoginTarget("/wrapped", ""));
  assert.equal(next, "/wrapped");
  assert.ok(read("app/member/login/page.tsx").includes("<LoginForm onImage={!!image} next={next} />"));
  // The form navigates to that page once the password sign-in answers ok.
  assert.ok(read("app/member/login/form.tsx").includes("useAuthAction(signIn, next)"));
  assert.match(read("components/member/ui.tsx"), /else window\.location\.assign\(to\);/);
});

test("signed-out /wrapped ends on /wrapped by emailed link", () => {
  const next = loginNext(memberLoginTarget("/wrapped", ""));
  assert.ok(read("app/member/login/form.tsx").includes('<SignInLink next={next} role="member"'));
  assert.ok(read("components/member/signin-link.tsx").includes('fd.set("next", next);'));
  const actions = read("app/member/actions.ts");
  const sender = actions.slice(actions.indexOf("export async function sendSignInLink"));
  assert.ok(sender.includes("buildAuthCallback(origin, next)"));
  // The link in the email, and where the callback sends a member whose link worked.
  const link = buildAuthCallback("https://reformcollective.studiior.app", next);
  assert.equal(link, "https://reformcollective.studiior.app/auth/callback?next=%2Fwrapped");
  const back = safeNext(new URL(link).searchParams.get("next"));
  assert.equal(isCoachNext(back), false, "the member claim runs, as for every member link");
  assert.equal(confirmDestination(true, null, back), "/wrapped");
  assert.equal(confirmDestination(true, "already_claimed", back), "/wrapped");
  assert.equal(confirmDestination(false, null, back), "/login?error=confirm", "a failed link is as before");
  const cb = read("app/member/auth/callback/route.ts");
  assert.ok(cb.includes("confirmDestination(true, claimReason, next)"));
});

test("signed in: the gate does nothing new", () => {
  const member = read("lib/member.ts");
  const gate = member.slice(member.indexOf("export async function memberScreen"), member.indexOf("const supabase = createClient();"));
  // The return page is used in exactly one place: no session at all.
  assert.equal(gate.split("memberLoginTarget(").length - 1, 1);
  assert.match(gate, /if \(!ctx\) \{[\s\S]*if \(!uid\) redirect\(memberLoginTarget\(headers\(\)\.get\(PATH_HEADER\), headers\(\)\.get\(SEARCH_HEADER\)\)\);/);
  // Signed in with no member row: /signup (or the coach side in the app), as before.
  assert.match(gate, /redirect\(noMemberTarget\(\{ shell, coach: shell && \(await isCoachHere\(\)\) \}\)\);/);
  assert.ok(member.includes('if (b?.billing_locked) redirect("/unavailable");'));
});

test("the middleware always sets the query itself", () => {
  const mw = read("middleware.ts");
  assert.ok(mw.includes("forwarded.set(SEARCH_HEADER, request.nextUrl.search);"));
  assert.ok(mw.indexOf("forwarded.set(SEARCH_HEADER") < mw.indexOf('if (request.nextUrl.pathname === "/auth/callback")'),
    "before any return, so a browser's own header never survives");
  assert.ok(read("lib/tenant.ts").includes('export const SEARCH_HEADER = "x-studiior-search";'));
});

test("a member with no Wrapped lands on Home, no error", () => {
  const page = read("app/member/wrapped/page.tsx");
  assert.ok(page.includes('if (!view) redirect("/");'));
  assert.ok(page.includes("await memberScreen({ deferAvatar: true })"));
});

test("the coach flow is as it was", () => {
  const lib = read("lib/instructor.ts");
  assert.ok(lib.includes("`/instructor/login?next=${encodeURIComponent(coachReturn(returnTo))}`"));
  assert.ok(read("app/member/instructor/wrapped/page.tsx").includes('await instructorScreen("/instructor/wrapped")'));
  assert.equal(coachReturn("/instructor/wrapped"), "/instructor/wrapped");
  const form = read("app/member/instructor/login/form.tsx");
  assert.ok(form.includes('<SignInLink next={next} role="instructor" tone="ink" />'), "the coach login keeps the text line");
  assert.ok(!form.includes("variant="));
  assert.ok(!read("app/member/instructor/login/page.tsx").includes("isWrappedNext"));
  // The member gate never names a coach page.
  assert.equal(memberReturn("/instructor/wrapped", ""), "/");
});

test("the login screen: a second button, and the Wrapped line only for /wrapped", () => {
  const form = read("app/member/login/form.tsx");
  assert.ok(form.indexOf("<Submit pending={pending} />") < form.indexOf("<SignInLink next={next}"), "under the password button");
  assert.ok(form.includes('variant="button"'));
  const ui = read("components/member/signin-link.tsx");
  assert.ok(ui.includes('variant = "text"'), "every other place keeps the text line");
  assert.ok(ui.includes("Email me a sign-in link"));
  assert.equal(WRAPPED_COPY.login.line, "Sign in to open your Wrapped");
  const page = read("app/member/login/page.tsx");
  assert.ok(page.includes("{isWrappedNext(next) && ("));
  assert.ok(page.includes("{WRAPPED_COPY.login.line}"));
  assert.equal(isWrappedNext("/wrapped"), true);
  assert.equal(isWrappedNext("/wrapped?x=1"), true);
  for (const n of ["/", "/book", "/wrapped-up", "/instructor/wrapped", null]) assert.equal(isWrappedNext(n), false, String(n));
});

test("every redirect that names its own return page is untouched", () => {
  assert.ok(read("app/member/bestie/join/[token]/page.tsx").includes("if (!(await currentUserId())) redirect(`/login?next=${encodeURIComponent(here)}`);"));
  assert.ok(read("app/member/checkin/[slug]/page.tsx").includes("<Link href={`/login?next=${encodeURIComponent(next)}`}"));
  assert.ok(read("app/member/buy/[plan]/page.tsx").includes("loginHref={`/login?next=${encodeURIComponent(next)}`}"));
  assert.ok(read("app/member/creator/page.tsx").includes("if (!(await currentUserId())) redirect(creatorLoginPath(open));"));
  assert.ok(read("lib/bestie.mjs").includes("login: `/login?next=${next}`"));
  assert.ok(read("components/member/sign-out.tsx").includes('"/login"'));
});

test("every page that calls the member gate is a known one", () => {
  const found = [];
  const walk = (dir) => {
    for (const f of readdirSync(new URL(`../${dir}`, import.meta.url))) {
      const p = `${dir}/${f}`;
      if (statSync(new URL(`../${p}`, import.meta.url)).isDirectory()) walk(p);
      else if (/\.tsx?$/.test(f) && /\bmemberScreen\(/.test(read(p))) found.push(p);
    }
  };
  walk("app/member");
  assert.equal(found.length, 35, "a new caller of the gate: check where it lands signed out, then update this count");
});
