// Decision 144 (the waiver banner) and 143 (b) (the group sale purchase date).
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { showWaiverBanner, waiverHref, waiverReturnWords, WAIVER_BANNER_TEXT, WAIVER_BANNER_BUTTON } from "../lib/waiver-banner.mjs";
import { safeNext } from "../lib/auth-redirect.mjs";

const read = (f) => readFileSync(f, "utf8");
const files = (d) => readdirSync(d).flatMap((n) => {
  const p = join(d, n);
  return statSync(p).isDirectory() ? files(p) : /\.(tsx|ts)$/.test(n) ? [p] : [];
});

test("the recorded words", () => {
  assert.equal(WAIVER_BANNER_TEXT, "Please sign our studio waiver before your first class.");
  assert.equal(WAIVER_BANNER_BUTTON, "Sign now");
});

test("shown while unsigned, hidden once signed, never on a signed-out frame or the waiver page", () => {
  assert.equal(showWaiverBanner({ waiverNeeded: true }), true);
  assert.equal(showWaiverBanner({ waiverNeeded: false }), false);
  assert.equal(showWaiverBanner({}), false);
  assert.equal(showWaiverBanner({ waiverNeeded: null }), false);
  assert.equal(showWaiverBanner({ waiverNeeded: true, bare: true }), false);
  assert.equal(showWaiverBanner({ waiverNeeded: true, onWaiverPage: true }), false);
});

test("Sign now comes back to the same screen, search included", () => {
  for (const at of ["/", "/book", "/book?d=2026-12-17&all=1", "/account", "/account/profile", "/class/abc"]) {
    const [path, search] = at.split("?");
    const href = waiverHref(path, search ? `?${search}` : "");
    const next = new URL(href, "https://x.test").searchParams.get("next");
    assert.equal(safeNext(next), at);
  }
  assert.equal(waiverHref("/waiver", "?next=/book"), "/waiver");
  assert.equal(waiverHref("//evil.test"), "/waiver");
});

test("the words for going back", () => {
  assert.equal(waiverReturnWords("/checkin/reform").link, "Back to check in");
  assert.equal(waiverReturnWords("/class/abc").link, "Back to check in");
  assert.equal(waiverReturnWords("/book").link, "Back to where you were");
  for (const n of ["/book", "/class/a"]) assert.ok(!/—/.test(Object.values(waiverReturnWords(n)).join()));
});

test("every tab draws the one member frame, and the frame draws the banner", () => {
  const shell = read("components/member/shell.tsx");
  assert.match(shell, /showWaiverBanner\(\{ waiverNeeded, bare, onWaiverPage \}\) && <WaiverStrip \/>/);
  for (const p of ["page.tsx", "book/page.tsx", "account/page.tsx", "account/profile/page.tsx", "check-in/page.tsx",
                   "account/plan/page.tsx", "class/[id]/page.tsx", "shop/page.tsx", "messages/page.tsx", "challenges/page.tsx"]) {
    const s = read(`app/member/${p}`);
    assert.match(s, /<MemberShell/, p);
    assert.ok(!/<MemberShell[^>]*\bonWaiverPage\b/.test(s), p);
  }
  assert.match(read("app/member/waiver/page.tsx"), /onWaiverPage>/);
  assert.match(read("components/member/cached-book.tsx"), /shell\.waiverNeeded && <WaiverStrip \/>/);
});

test("it cannot be dismissed", () => {
  assert.ok(!/dismiss|close|useState|localStorage/i.test(read("components/member/waiver-strip.tsx").replace(/\/\*[\s\S]*?\*\//g, "")));
});

test("never on the staff app or the coach app", () => {
  for (const f of [...files("app/staff"), ...files("app/member/instructor"), ...files("components/instructor"), ...files("components/staff")]) {
    assert.ok(!/WaiverStrip|member\/shell"/.test(read(f)), f);
  }
});

test("signing clears the banner on every screen", () => {
  assert.match(read("app/member/waiver/actions.ts"), /revalidatePath\("\/", "layout"\)/);
});

test("once signed, the member is taken back, from the form or from the card that replaces it, once", () => {
  assert.match(read("components/member/waiver-sign.tsx"), /onSubmit=\{\(\) => rememberSigning\(nextPath\)\}/);
  const card = read("components/member/waiver-return.tsx");
  assert.match(card, /if \(!isSigningFor\(nextPath\)\) return;/);
  assert.match(card, /takeSigning\(\); window\.location\.assign\(nextPath\)/);
  assert.match(read("app/member/waiver/page.tsx"), /nextPath && <WaiverReturn nextPath=\{nextPath\} \/>/);
});

test("143 (b): a group sale before 8:00 AM Manila shows the Manila day", () => {
  const sales = read("app/staff/sales/page.tsx");
  assert.match(sales, /\{d\(g\.created_at\)\}/);
  assert.ok(!/created_at\.slice\(0, 10\)/.test(sales));
  const day = (iso, timeZone) => new Intl.DateTimeFormat("en-GB", { timeZone, day: "numeric", month: "short" }).format(new Date(iso));
  assert.equal(day("2026-12-14T23:30:00Z", "Asia/Manila"), "15 Dec");
  assert.equal(day("2026-12-15T16:30:00Z", "Asia/Manila"), "16 Dec");
  // the page's own formatter passes the studio zone
  assert.match(sales, /dayMonthParts\(iso, ctx\.timeZone\)/);
});
