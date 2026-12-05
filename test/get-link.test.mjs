// Decision 130 (a): {member host}/get, the one app link.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { getTarget, installStores, GET_LINK_LINE, GET_LINK_EMPTY } from "../lib/app-banner.mjs";
import { areaForPath } from "../lib/app-area.mjs";

const APPLE = "https://apps.apple.com/us/app/rpc-pilates-studio/id6819538216";
const PLAY = "https://play.google.com/store/apps/details?id=com.studiior.reformcollective";
const UA = {
  iphone: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1",
  ipad: "Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
  ipod: "Mozilla/5.0 (iPod touch; CPU iPhone OS 15_0 like Mac OS X) AppleWebKit/605.1.15",
  android: "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36",
  instagram: "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Instagram 330.0.0.0",
  desktop: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
  shell: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 StudiiorApp/1 (reformcollective)",
};
const both = { appStoreUrl: APPLE, googlePlayUrl: PLAY };

test("each platform goes to its own store", () => {
  assert.equal(getTarget({ userAgent: UA.iphone, ...both }), APPLE);
  assert.equal(getTarget({ userAgent: UA.ipad, ...both }), APPLE);
  assert.equal(getTarget({ userAgent: UA.ipod, ...both }), APPLE);
  assert.equal(getTarget({ userAgent: UA.instagram, ...both }), APPLE);
  assert.equal(getTarget({ userAgent: UA.android, ...both }), PLAY);
});

test("desktop and unknown go to /install", () => {
  assert.equal(getTarget({ userAgent: UA.desktop, ...both }), "/install");
  assert.equal(getTarget({ userAgent: "", ...both }), "/install");
  assert.equal(getTarget({ userAgent: null, ...both }), "/install");
  assert.equal(getTarget({ userAgent: "curl/8.0", ...both }), "/install");
});

test("a phone whose own store link is empty goes to /install", () => {
  assert.equal(getTarget({ userAgent: UA.iphone, appStoreUrl: null, googlePlayUrl: PLAY }), "/install");
  assert.equal(getTarget({ userAgent: UA.android, appStoreUrl: APPLE, googlePlayUrl: "" }), "/install");
  // Reform today: App Store set, Google Play empty.
  assert.equal(getTarget({ userAgent: UA.android, appStoreUrl: APPLE, googlePlayUrl: null }), "/install");
  assert.equal(getTarget({ userAgent: UA.iphone, appStoreUrl: APPLE, googlePlayUrl: null }), APPLE);
});

test("neither link set goes to the member home, and so does the native app", () => {
  for (const ua of Object.values(UA)) {
    assert.equal(getTarget({ userAgent: ua, appStoreUrl: null, googlePlayUrl: null }), "/");
    assert.equal(getTarget({ userAgent: ua, appStoreUrl: "  ", googlePlayUrl: "" }), "/");
  }
  assert.equal(getTarget({ userAgent: UA.shell, ...both }), "/");
});

test("/install: both stores on a desktop, one on a phone", () => {
  assert.deepEqual(installStores("other", both).map((s) => s.store), ["app_store", "google_play"]);
  assert.deepEqual(installStores("other", { appStoreUrl: null, googlePlayUrl: PLAY }).map((s) => s.store), ["google_play"]);
  assert.deepEqual(installStores("ios", both).map((s) => s.store), ["app_store"]);
  assert.deepEqual(installStores("android", both).map((s) => s.store), ["google_play"]);
  assert.deepEqual(installStores("android", { appStoreUrl: APPLE, googlePlayUrl: null }), []);
  assert.deepEqual(installStores("other", {}), []);
});

test("the route never caches, sets no cookie and uses the one rule", () => {
  const src = readFileSync(new URL("../app/member/get/route.ts", import.meta.url), "utf8");
  assert.match(src, /export const fetchCache = "force-no-store"/);
  assert.match(src, /export const revalidate = 0/);
  assert.match(src, /export const dynamic = "force-dynamic"/);
  assert.match(src, /"Cache-Control": "private, no-store"/);
  assert.match(src, /status: 302/);
  assert.match(src, /getTarget\(/);
  assert.doesNotMatch(src, /cookies|Set-Cookie|searchParams|utm_/i);
});

test("/get is neutral for the app side", () => {
  assert.equal(areaForPath("/get"), null);
});

test("/install renders every store from the one rule", () => {
  const src = readFileSync(new URL("../app/member/install/view.tsx", import.meta.url), "utf8");
  assert.match(src, /installPage\(platformOf/);
  assert.match(src, /page\.stores\.map\(/);
});

test("Settings, Store apps shows the /get link, Copy and the line", () => {
  assert.equal(GET_LINK_LINE, "Use this one link in your Instagram bio and website buttons.");
  const src = readFileSync(new URL("../app/staff/settings/store-apps/page.tsx", import.meta.url), "utf8");
  assert.match(src, /url=\{`\$\{origin\}\/get`\}/);
  assert.match(src, /button="Copy"/);
  assert.match(src, /hint=\{GET_LINK_LINE\}/);
  assert.match(src, /GET_LINK_EMPTY/);
  for (const t of [GET_LINK_LINE, GET_LINK_EMPTY]) assert.doesNotMatch(t, /—/);
});
