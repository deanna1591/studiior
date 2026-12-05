// Decision 130: "The app is here". The rule behind the Home card, the Settings
// "Your app" links and the /install store button, in one place.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  BANNER_HIDE_DAYS, BANNER_LINE, appIconSrc, bannerHidden, bannerKey, bannerNameOk, bannerTitle,
  hasStoreLink, isAppStoreUrl, isGooglePlayUrl, oldInstallCardShows, platformOf, readDismissed,
  showAppBanner, storeFor, storeLabel, writeDismissed,
} from "../lib/app-banner.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const DAY = 86400e3;
const APPLE = "https://apps.apple.com/us/app/rpc-pilates-studio/id6819538216";
const PLAY = "https://play.google.com/store/apps/details?id=app.studiior.reform";
const UA = {
  iphone: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 Version/18.1 Mobile/15E148 Safari/604.1",
  ipadOld: "Mozilla/5.0 (iPad; CPU OS 16_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
  ipadDesk: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/18.1 Safari/605.1.15",
  android: "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36",
  mac: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/131.0 Safari/537.36",
  windows: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36",
};
const memStore = () => { const m = new Map(); return { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => m.set(k, String(v)) }; };

test("a fresh web member sees the card when the link is set", () => {
  const store = storeFor(platformOf({ userAgent: UA.iphone }), { appStoreUrl: APPLE, googlePlayUrl: null });
  assert.deepEqual(store, { store: "app_store", url: APPLE });
  assert.equal(showAppBanner({ native: false, store, dismissedAt: null, now: Date.now() }), true);
});

test("under the shell flag the card never shows", () => {
  const store = { store: "app_store", url: APPLE };
  for (const dismissedAt of [null, Date.now() - 40 * DAY, Date.now()]) {
    assert.equal(showAppBanner({ native: true, store, dismissedAt, now: Date.now() }), false);
  }
});

test("✕ hides it for 30 days on this device, then it shows again", () => {
  const s = memStore(); const key = bannerKey("reformcollective"); const t0 = Date.UTC(2026, 11, 3);
  assert.equal(BANNER_HIDE_DAYS, 30);
  writeDismissed(s, key, t0);
  assert.equal(readDismissed(s, key), t0);
  const store = { store: "app_store", url: APPLE };
  assert.equal(showAppBanner({ native: false, store, dismissedAt: readDismissed(s, key), now: t0 + DAY }), false);
  assert.equal(showAppBanner({ native: false, store, dismissedAt: readDismissed(s, key), now: t0 + 29 * DAY }), false);
  assert.equal(showAppBanner({ native: false, store, dismissedAt: readDismissed(s, key), now: t0 + 30 * DAY }), true);
  assert.equal(bannerHidden(null, t0), false);
});

test("storage that throws never breaks the card", () => {
  const bad = { getItem() { throw new Error("private mode"); }, setItem() { throw new Error("quota"); } };
  assert.equal(readDismissed(bad, "k"), null);
  assert.doesNotThrow(() => writeDismissed(bad, "k", 1));
  assert.equal(readDismissed(null, "k"), null);
  assert.equal(readDismissed({ getItem: () => "garbage" }, "k"), null);
});

test("the right store by platform", () => {
  const both = { appStoreUrl: APPLE, googlePlayUrl: PLAY };
  assert.equal(platformOf({ userAgent: UA.iphone }), "ios");
  assert.equal(platformOf({ userAgent: UA.ipadOld }), "ios");
  assert.equal(platformOf({ userAgent: UA.ipadDesk, maxTouchPoints: 5 }), "ios");
  assert.equal(platformOf({ userAgent: UA.mac, maxTouchPoints: 0 }), "other");
  assert.equal(platformOf({ userAgent: UA.android }), "android");
  assert.equal(platformOf({ userAgent: UA.windows }), "other");
  assert.equal(storeFor("ios", both).store, "app_store");
  assert.equal(storeFor("android", both).store, "google_play");
  assert.equal(storeFor("other", both).store, "app_store");
  assert.equal(storeFor("other", { appStoreUrl: null, googlePlayUrl: PLAY }).store, "google_play");
  // Nothing when that platform's link is empty.
  assert.equal(storeFor("android", { appStoreUrl: APPLE, googlePlayUrl: null }), null);
  assert.equal(storeFor("ios", { appStoreUrl: null, googlePlayUrl: PLAY }), null);
  assert.equal(storeFor("ios", { appStoreUrl: "  ", googlePlayUrl: null }), null);
  assert.equal(storeLabel("app_store"), "Get it on the App Store →");
  assert.equal(storeLabel("google_play"), "Get it on Google Play →");
});

test("the old card shows only when neither link is set", () => {
  assert.equal(oldInstallCardShows({ appStoreUrl: null, googlePlayUrl: null }), true);
  assert.equal(oldInstallCardShows({ appStoreUrl: "", googlePlayUrl: "" }), true);
  assert.equal(oldInstallCardShows({ appStoreUrl: APPLE, googlePlayUrl: null }), false);
  assert.equal(oldInstallCardShows({ appStoreUrl: null, googlePlayUrl: PLAY }), false);
  assert.equal(hasStoreLink({ appStoreUrl: APPLE }), true);
});

test("the title uses the name on the banner, else the studio name", () => {
  assert.equal(bannerTitle("RPC", "Reform Pilates Collective"), "The RPC app is here! 🎀");
  assert.equal(bannerTitle(null, "Lumen Yoga"), "The Lumen Yoga app is here! 🎀");
  assert.equal(bannerTitle("   ", "Lumen Yoga"), "The Lumen Yoga app is here! 🎀");
  assert.equal(BANNER_LINE, "By popular demand. Faster booking, your plan at a glance, and a ping when your class is confirmed.");
});

test("the icon: Reform's shipped icon, else the studio's own", () => {
  assert.equal(appIconSrc("reformcollective"), "/app-icons/reformcollective.png");
  assert.equal(appIconSrc("lumen"), "/icon/192");
});

test("the form checks match the database checks", () => {
  assert.equal(isAppStoreUrl(APPLE), true);
  assert.equal(isAppStoreUrl("http://apps.apple.com/x"), false);
  assert.equal(isAppStoreUrl("https://evil.example/apps.apple.com/"), false);
  assert.equal(isGooglePlayUrl(PLAY), true);
  assert.equal(isGooglePlayUrl("https://play.google.co/x"), false);
  assert.equal(bannerNameOk("RPC"), true);
  assert.equal(bannerNameOk("x".repeat(31)), false);
  assert.equal(bannerNameOk("  "), false);
});

test("Home, Settings and /install all use the one rule", () => {
  const home = src("app/member/page.tsx");
  assert.match(home, /oldInstallCardShows\(/);
  assert.match(home, /<AppBanner /);
  assert.match(home, /<InstallCard /);
  const card = src("components/member/app-banner.tsx");
  assert.match(card, /isNativeShell\(window\)/);
  assert.match(card, /showAppBanner\(/);
  assert.match(card, /storeFor\(/);
  assert.match(src("app/member/settings/page.tsx"), /<YourAppLinks /);
  // Decision 130 (b): /install goes through installPage (installStores, which is storeFor on a phone).
  assert.match(src("app/member/install/view.tsx"), /installPage\(platformOf\(/);
  // Both /install pages render the one view.
  assert.match(src("app/member/install/page.tsx"), /InstallView/);
  assert.match(src("app/member/instructor/install/page.tsx"), /InstallView/);
});

test("/install: in store mode the store replaces the home-screen steps (130 (b))", () => {
  const v = src("app/member/install/view.tsx");
  const storeAt = v.indexOf('data-testid="install-store"');
  const elseAt = v.indexOf("{welcome}");
  const stepsAt = v.indexOf("{isIOS && <>{Ios}");
  assert.ok(storeAt > 0 && elseAt > storeAt && stepsAt > elseAt, `${storeAt} ${elseAt} ${stepsAt}`);
  assert.equal(v.includes("Or add it to your home screen"), false);
  // Store mode is inside InstallSteps, so the shell still sees its one line.
  assert.ok(v.indexOf("<InstallSteps") < storeAt);
});

test("none of the new copy has an em dash", () => {
  for (const p of ["lib/app-banner.mjs", "components/member/app-banner.tsx", "app/staff/settings/store-apps/form.tsx"]) {
    const s = src(p);
    const fromHere = p.endsWith("form.tsx") ? s.slice(s.indexOf("Decision 130")) : s;
    assert.equal(fromHere.includes("—"), false, p);
  }
  const v = src("app/member/install/view.tsx");
  const head = v.slice(v.indexOf("// Decision 130 (b): store mode"), v.indexOf("googlePlayUrl: studio.google_play_url"));
  assert.ok(head.length > 50);
  const block = v.slice(v.indexOf("{page.storeMode ? ("), v.indexOf("Desktop only: the QR of this page"));
  assert.ok(block.length > 100);
  assert.equal(head.includes("—") || block.includes("—"), false);
  const a = src("app/staff/settings/actions.ts");
  const msgs = a.slice(a.indexOf("Decision 130: the store links"), a.indexOf("const { data, error } = await createClient().from(\"studios\")", a.indexOf("Decision 130: the store links")));
  assert.equal(msgs.includes("—"), false);
});
