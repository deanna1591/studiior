// Decision 130 (b): /install and /instructor/install once the app is in a store.
// The mode rule, the store QR codes (decoded back to the exact store links) and
// the view's shape for both pages.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import jsQR from "jsqr";
import { installPage, storeName, INSTALL_QR_LINE } from "../lib/app-banner.mjs";
import { qrSvg, storeQrs } from "../lib/install-qr.mjs";

const APPLE = "https://apps.apple.com/us/app/rpc-pilates-studio/id6819538216";
const PLAY = "https://play.google.com/store/apps/details?id=app.studiior.reformcollective";
const both = { appStoreUrl: APPLE, googlePlayUrl: PLAY };
const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

/**
 * Decode an SVG drawn by the qrcode library: a viewBox of n modules and one
 * stroked path of horizontal runs ("M x y.5 h k m dx dy ..."). Rasterised at
 * 8 px a module with a white quiet zone, then read with jsQR.
 */
function decodeSvg(svg) {
  const n = Number(/viewBox="0 0 (\d+) \1"/.exec(svg)[1]);
  const d = /<path stroke="[^"]+" d="([^"]+)"/.exec(svg)[1];
  const dark = Array.from({ length: n }, () => new Array(n).fill(false));
  let x = 0, y = 0;
  for (const [, cmd, a, b] of d.matchAll(/([MmHhVv])(-?[\d.]+)(?:\s+(-?[\d.]+))?/g)) {
    if (cmd === "M") { x = Number(a); y = Number(b); }
    else if (cmd === "m") { x += Number(a); y += Number(b); }
    else if (cmd === "h") { for (let i = 0; i < Number(a); i++) dark[Math.floor(y)][x + i] = true; x += Number(a); }
    else throw new Error(`unexpected path command ${cmd}`);
  }
  const s = 8, pad = 4, w = (n + 2 * pad) * s;
  const px = new Uint8ClampedArray(w * w * 4).fill(255);
  for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) {
    if (!dark[r][c]) continue;
    for (let i = 0; i < s; i++) for (let j = 0; j < s; j++) {
      const o = (((r + pad) * s + i) * w + (c + pad) * s + j) * 4;
      px[o] = px[o + 1] = px[o + 2] = 0;
    }
  }
  return jsQR(px, w, w)?.data ?? null;
}

test("store mode: both links, every device", () => {
  const ios = installPage("ios", both);
  assert.deepEqual(ios, { storeMode: true, stores: [{ store: "app_store", url: APPLE }], storeQrs: false });
  const android = installPage("android", both);
  assert.deepEqual(android, { storeMode: true, stores: [{ store: "google_play", url: PLAY }], storeQrs: false });
  const desk = installPage("other", both);
  assert.equal(desk.storeMode, true);
  assert.deepEqual(desk.stores.map((s) => s.store), ["app_store", "google_play"]);
  assert.equal(desk.storeQrs, true);
});

test("store mode: one link set", () => {
  const desk = installPage("other", { appStoreUrl: APPLE, googlePlayUrl: null });
  assert.deepEqual(desk, { storeMode: true, stores: [{ store: "app_store", url: APPLE }], storeQrs: true });
  const deskPlay = installPage("other", { appStoreUrl: "", googlePlayUrl: PLAY });
  assert.deepEqual(deskPlay.stores, [{ store: "google_play", url: PLAY }]);
  assert.equal(installPage("ios", { appStoreUrl: APPLE }).storeMode, true);
  // A phone whose own link is empty keeps today's page (no empty store page).
  assert.deepEqual(installPage("android", { appStoreUrl: APPLE, googlePlayUrl: null }),
    { storeMode: false, stores: [], storeQrs: false });
  assert.equal(installPage("ios", { appStoreUrl: null, googlePlayUrl: PLAY }).storeMode, false);
});

test("no store link: today's page on every device", () => {
  for (const p of ["ios", "android", "other"]) {
    for (const links of [{}, { appStoreUrl: null, googlePlayUrl: null }, { appStoreUrl: "  ", googlePlayUrl: "" }]) {
      assert.deepEqual(installPage(p, links), { storeMode: false, stores: [], storeQrs: false }, p);
    }
  }
});

test("the QR codes decode to exactly the store links, in button order, labelled", async () => {
  const qrs = await storeQrs(installPage("other", both).stores);
  assert.equal(qrs.length, 2);
  assert.deepEqual(qrs.map((q) => decodeSvg(q.svg)), [APPLE, PLAY]);
  assert.deepEqual(qrs.map((q) => storeName(q.store)), ["App Store", "Google Play"]);
  assert.equal(INSTALL_QR_LINE, "Scan with your phone to get the app");
  // The decoder itself is honest: the page QR decodes to the page.
  assert.equal(decodeSvg(await qrSvg("https://reformcollective.studiior.app/install")),
    "https://reformcollective.studiior.app/install");
  const one = await storeQrs(installPage("other", { appStoreUrl: APPLE }).stores);
  assert.deepEqual(one.map((q) => decodeSvg(q.svg)), [APPLE]);
});

test("the view: store mode shows only the store, without it the old page", () => {
  const v = src("app/member/install/view.tsx");
  const code = v.slice(v.indexOf("export default async function InstallView"));
  const storeAt = code.indexOf("{page.storeMode ? (");
  const elseAt = code.indexOf(") : (", storeAt);
  const store = code.slice(storeAt, elseAt);
  const old = code.slice(elseAt, code.indexOf("</InstallSteps>"));
  assert.ok(storeAt > 0 && elseAt > storeAt);
  // Store branch: the buttons and the store QR codes, nothing about the home screen.
  assert.match(store, /page\.stores\.map\(/);
  assert.match(store, /data-testid="install-store-qrs"/);
  assert.match(store, /qrs\.map\(/);
  assert.match(store, /storeName\(q\.store\)/);
  assert.match(store, /\{INSTALL_QR_LINE\}/);
  for (const gone of ["{welcome}", "home screen", "{qrSvg", "Scan to open this page", "{Ios}", "{Android}",
                      "<InstallActions", "Open in browser"]) {
    assert.equal(store.includes(gone), false, gone);
  }
  // Store QRs only when the rule says so (desktop or unknown).
  assert.match(code, /const qrs = page\.storeQrs \? await storeQrs\(page\.stores\) : \[\];/);
  // Old branch: as before.
  for (const kept of ["{welcome}", "{qrSvg && (", "Scan to open this page on your phone.",
                      "{isIOS && <>{Ios}", "{isDesktop && <>{Ios}{Android}</>}", "<InstallActions"]) {
    assert.ok(old.includes(kept), kept);
  }
  // The page QR is never drawn in store mode.
  assert.match(code, /const qrSvg = isDesktop && !page\.storeMode \? await drawQr\(pageUrl\) : null;/);
  // Both branches sit inside InstallSteps, so the shell keeps its 127 (a) line.
  assert.ok(code.indexOf("<InstallSteps inShell=") < storeAt);
  assert.match(code, /You&rsquo;re already in the \{studio\.name\} app\./);
  // None of the new copy has an em dash.
  assert.equal(store.includes("—"), false);
  for (const t of [INSTALL_QR_LINE, storeName("app_store"), storeName("google_play")]) assert.doesNotMatch(t, /—/);
});

test("both pages render the one view", () => {
  assert.match(src("app/member/install/page.tsx"), /<InstallView which="member" \/>/);
  assert.match(src("app/member/instructor/install/page.tsx"), /<InstallView which="instructor" \/>/);
});
