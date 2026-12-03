// Decision 127: the RPC Pilates Studio native shell.
//
//   1. The shell's config is derived from native/studio.json, and every place
//      the studio shows up in the iOS and Android projects agrees with it.
//   2. Every link the app is opened with (the email links, the Xendit return)
//      resolves to the right member screen, and nothing else is taken in.
//   3. Delete my account is reachable in the app and gated.
//
// Pure file reads plus native/lib/shell.mjs; no build, no network.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  shellConfig, resolveDeepLink, memberHost, memberOrigin, validateStudio, CHECKOUT_HOSTS,
} from "../native/lib/shell.mjs";
import { buildAuthCallback } from "../lib/auth-redirect.mjs";
import { isDeleteConfirmed } from "../lib/account-delete.mjs";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const read = (p) => readFileSync(join(root, p), "utf8");
const studio = JSON.parse(read("native/studio.json"));
const origin = memberOrigin(studio);

// ---------------------------------------------------------------- 1. config

test("studio.json is this build: reformcollective, RPC Pilates Studio, app.studiior.reformcollective", () => {
  validateStudio(studio);
  assert.equal(studio.slug, "reformcollective");
  assert.equal(studio.displayName, "RPC Pilates Studio");
  assert.equal(studio.appId, "app.studiior.reformcollective");
  assert.equal(studio.icon, "../brand/rpc-app-icon-1024.png");
  assert.ok(existsSync(resolve(root, "native", studio.icon)), "the icon file is in the repo");
});

test("the committed capacitor.config.json is exactly shellConfig(studio.json)", () => {
  assert.deepEqual(JSON.parse(read("native/capacitor.config.json")), shellConfig(studio));
});

test("the config follows the file: id, name, host, colours, offline page", () => {
  const c = shellConfig(studio);
  assert.equal(c.appId, studio.appId);
  assert.equal(c.appName, studio.displayName);
  assert.equal(c.server.url, undefined, "no server.url: the bundled launcher opens the member app");
  assert.deepEqual(c.server.allowNavigation, ["reformcollective.studiior.app", ...CHECKOUT_HOSTS]);
  assert.equal(c.server.errorPath, "offline.html");
  assert.equal(c.plugins.SplashScreen.backgroundColor, studio.background);
  assert.equal(c.plugins.StatusBar.backgroundColor, studio.background);
  assert.equal(c.plugins.StatusBar.style, "LIGHT", "dark text on the blush");
  assert.equal(c.plugins.StudiiorShell.memberHost, "reformcollective.studiior.app");
});

test("another studio.json gives another app, with nothing of Reform's left", () => {
  const other = { ...studio, slug: "lotus", displayName: "Lotus Yoga", appId: "app.studiior.lotus", background: "#112233" };
  const c = shellConfig(other);
  const text = JSON.stringify(c);
  assert.equal(c.appId, "app.studiior.lotus");
  assert.deepEqual(c.server.allowNavigation.slice(0, 1), ["lotus.studiior.app"]);
  assert.ok(!/reformcollective|RPC/.test(text), "no trace of the first studio");
});

test("studio.json is validated, with a sentence naming the bad field", () => {
  assert.throws(() => validateStudio({ ...studio, slug: "Reform Collective" }), /slug/);
  assert.throws(() => validateStudio({ ...studio, appId: "reformcollective" }), /appId/);
  assert.throws(() => validateStudio({ ...studio, background: "pink" }), /background/);
  assert.throws(() => validateStudio({ ...studio, displayName: " " }), /displayName/);
  assert.throws(() => validateStudio({ ...studio, statusBarText: "pink" }), /statusBarText/);
});

test("the iOS and Android projects carry the same studio as studio.json", () => {
  const host = memberHost(studio);
  const ent = read("native/ios/App/App/App.entitlements");
  assert.ok(ent.includes(`<string>applinks:${host}</string>`));
  assert.ok(ent.includes(`<string>webcredentials:${host}</string>`));
  const pbx = read("native/ios/App/App.xcodeproj/project.pbxproj");
  assert.ok(pbx.includes(`PRODUCT_BUNDLE_IDENTIFIER = ${studio.appId};`));
  assert.ok(pbx.includes("CODE_SIGN_ENTITLEMENTS = App/App.entitlements;"));
  assert.ok(!/DEVELOPMENT_TEAM = [A-Z0-9]{10}/.test(pbx), "no Apple team is committed; it comes from Deanna's Xcode");
  const manifest = read("native/android/app/src/main/AndroidManifest.xml");
  assert.match(manifest, new RegExp(`android:autoVerify="true">[\\s\\S]*?android:host="${host.replace(/\./g, "\\.")}"`));
  assert.ok(read("native/android/app/build.gradle").includes(`applicationId "${studio.appId}"`));
  assert.ok(read("native/android/app/src/main/res/values/strings.xml").includes(`<string name="app_name">${studio.displayName}</string>`));
});

test("nothing secret is committed under native/", () => {
  const ignore = read("native/.gitignore");
  assert.match(ignore, /^www\/config\.js$/m, "config.js (publishable key) is ignored");
  assert.ok(!existsSync(join(root, "native/android/app/upload.jks")));
  const gradle = read("native/android/app/build.gradle");
  assert.ok(!/storePassword\s+["']/.test(gradle), "no keystore password in build.gradle");
  assert.ok(gradle.includes("STUDIIOR_UPLOAD_PROPERTIES"), "signing comes from a file outside the repo");
});

test("iOS declares standard HTTPS only (ITSAppUsesNonExemptEncryption false)", () => {
  const plist = read("native/ios/App/App/Info.plist");
  assert.match(plist, /<key>ITSAppUsesNonExemptEncryption<\/key>\s*<false\/>/);
});

test("the offline page says Reconnect to book right under its heading", () => {
  const html = read("native/www/offline.html");
  assert.match(html, /<h1 id="title">You're offline<\/h1>\s*<p id="reconnect">Reconnect to book<\/p>/);
  assert.ok(!read("native/www/offline.mjs").includes("reconnect"), "offline.mjs never rewrites it");
});

// ---------------------------------------------------------- 2. deep links

// The member screen a member-host path lands on: the app/member route folder.
function routeFor(path) {
  const p = path.split("?")[0].replace(/\/$/, "") || "/";
  if (p === "/") return "app/member/page.tsx";
  const segs = p.split("/").filter(Boolean);
  let dir = "app/member";
  for (const s of segs) {
    if (existsSync(join(root, dir, s))) { dir = join(dir, s); continue; }
    const dyn = ["[id]", "[token]", "[slug]", "[plan]"].find((d) => existsSync(join(root, dir, d)));
    if (!dyn) return null;
    dir = join(dir, dyn);
  }
  for (const f of ["page.tsx", "route.ts"]) if (existsSync(join(root, dir, f))) return join(dir, f);
  return null;
}

const LINKS = [
  // email links: the callback the three templates now point at
  ["signup confirmation", buildAuthCallback(origin, "/") + "&token_hash=abc&type=email", "app/member/auth/callback/route.ts"],
  ["password reset", buildAuthCallback(origin, "/reset") + "&token_hash=abc&type=recovery", "app/member/auth/callback/route.ts"],
  ["email change", buildAuthCallback(origin, "/account") + "&token_hash=abc&type=email_change", "app/member/auth/callback/route.ts"],
  ["claim link", `${origin}/claim/tok123`, "app/member/claim/[token]/page.tsx"],
  ["the reset page itself", `${origin}/reset`, "app/member/reset/page.tsx"],
  ["a class from an email", `${origin}/class/0e908fb4-f3ec-4ca4-bd57-3f425129d842`, "app/member/class/[id]/page.tsx"],
  // the Xendit returns (app/member/actions.ts, app/member/shop/actions.ts)
  ["checkout return, class", `${origin}/?paid=1`, "app/member/page.tsx"],
  ["checkout return, plan", `${origin}/account?paid=1`, "app/member/account/page.tsx"],
  ["shop purchase return", `${origin}/purchase/9b1c2d3e-0000-4000-8000-000000000001`, "app/member/purchase/[id]/page.tsx"],
];

for (const [name, url, screen] of LINKS) {
  test(`deep link: ${name} opens in the app on ${screen}`, () => {
    const to = resolveDeepLink(url, studio);
    assert.equal(to, url, "loaded exactly as sent");
    assert.equal(routeFor(new URL(to).pathname), screen);
  });
}

test("deep links: anything not https on exactly this member host is left to the system", () => {
  for (const url of [
    "http://reformcollective.studiior.app/account",
    "https://other.studiior.app/account",
    "https://reformcollective.studiior.app.evil.com/account",
    "https://evil.com/reformcollective.studiior.app",
    "https://user:pw@reformcollective.studiior.app/account",
    "https://reformcollective.studiior.app:8443/account",
    "app.studiior.reformcollective://account",
    "javascript:alert(1)",
    "not a url",
    null,
  ]) assert.equal(resolveDeepLink(url, studio), null, String(url));
  assert.equal(resolveDeepLink("https://REFORMCOLLECTIVE.studiior.app/account", studio), `${origin}/account`);
});

test("the email templates link straight to the member host callback with a token the callback accepts", () => {
  const callback = read("app/member/auth/callback/route.ts");
  for (const [file, type] of [["confirmation", "email"], ["recovery", "recovery"], ["email_change", "email_change"]]) {
    const html = read(`supabase/templates/${file}.html`);
    const body = html.split("-->").slice(1).join("-->");
    assert.ok(!body.includes("{{ .ConfirmationURL }}"), `${file}: no Supabase-domain link left`);
    assert.ok(body.includes(`href="{{ .RedirectTo }}&amp;token_hash={{ .TokenHash }}&amp;type=${type}"`), `${file}: button`);
    assert.ok(body.includes(`{{ .RedirectTo }}&token_hash={{ .TokenHash }}&type=${type}`), `${file}: copy-paste link`);
    assert.ok(!body.includes("—"), `${file}: no em dash in what the member reads`);
    assert.ok(callback.includes(`"${type}"`), `callback verifies type=${type}`);
  }
  assert.ok(buildAuthCallback(origin, "/").includes("?"), "RedirectTo already carries ?next, so & appends");
});

test("the native handlers and the launcher apply the same rule as resolveDeepLink", () => {
  const swift = read("native/ios/App/App/SceneDelegate.swift");
  assert.ok(swift.includes('getPluginConfig("StudiiorShell").getString("memberHost")'));
  assert.ok(swift.includes('url.scheme == "https"'));
  const java = read("native/android/app/src/main/java/app/studiior/reformcollective/MainActivity.java");
  assert.ok(java.includes('getPluginConfiguration("StudiiorShell").getString("memberHost", "")'));
  assert.ok(java.includes('"https".equals(url.getScheme())'));
  for (const f of ["native/www/launcher.mjs", "native/www/offline.mjs"]) {
    assert.ok(read(f).includes('import { resolveDeepLink } from "./shell.mjs"'), f);
  }
});

// ------------------------------------------------------ 3. delete my account

test("Delete my account is on the member Profile and opens inside the app", () => {
  const profile = read("app/member/account/profile/page.tsx");
  assert.match(profile, /href="\/account\/delete"[\s\S]{0,200}Delete my account/);
  assert.equal(routeFor("/account/delete"), "app/member/account/delete/page.tsx");
  assert.equal(resolveDeepLink(`${origin}/account/delete`, studio), `${origin}/account/delete`);
  assert.ok(shellConfig(studio).server.allowNavigation.includes(memberHost(studio)), "the member host stays in the app");
});

test("Delete my account is gated: signed in, typed DELETE, staff refused", () => {
  const page = read("app/member/account/delete/page.tsx");
  assert.ok(page.includes("await memberScreen()"), "the page needs a signed-in member");
  const member = read("lib/member.ts");
  assert.match(member, /export async function memberScreen[\s\S]{0,1200}redirect\(uid \? "\/signup" : "\/login"\)/);
  const action = read("app/member/account/delete/actions.ts");
  assert.match(action, /if \(!ctx\) return \{ error: "You are not signed in\." \}/);
  assert.match(action, /if \(!isDeleteConfirmed\(typed\)\) return \{ error: "Type DELETE to confirm\." \}/);
  assert.match(action, /error\.code === "PT403"/, "a staff or instructor login is refused");
  assert.match(action, /supabase\.rpc\("delete_my_account"\)/, "the existing soft-delete path (Decision 69)");
  assert.equal(isDeleteConfirmed(""), false);
  assert.equal(isDeleteConfirmed("delete"), true);
});
