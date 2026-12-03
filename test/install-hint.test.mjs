// Decision 127 (a): no "Add to home screen" inside the native app. The shell is
// detected the way the push code detects it (window.Capacitor with
// isNativePlatform() true), through the one helper both share.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { isNativeShell, nativeShell, showInstallHint } from "../lib/native-shell.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const shellWin = { Capacitor: { isNativePlatform: () => true, getPlatform: () => "ios" } };

test("the Home card shows on the web for a fresh member", () => {
  assert.equal(showInstallHint({ native: false, dismissed: false, standalone: false }), true);
});

test("on the web it hides once dismissed or when already installed", () => {
  assert.equal(showInstallHint({ native: false, dismissed: true, standalone: false }), false);
  assert.equal(showInstallHint({ native: false, dismissed: false, standalone: true }), false);
});

test("under the shell flag it never shows, in every combination", () => {
  for (const dismissed of [false, true]) for (const standalone of [false, true]) {
    assert.equal(showInstallHint({ native: true, dismissed, standalone }), false, `dismissed=${dismissed} standalone=${standalone}`);
  }
});

test("the shell check is true only for Capacitor on a native platform", () => {
  assert.equal(isNativeShell(shellWin), true);
  assert.equal(nativeShell(shellWin), shellWin.Capacitor);
  assert.equal(isNativeShell({}), false);
  assert.equal(isNativeShell(undefined), false);
  assert.equal(isNativeShell({ Capacitor: { isNativePlatform: () => false, getPlatform: () => "web" } }), false);
  assert.equal(isNativeShell({ Capacitor: {} }), false);
  assert.equal(isNativeShell({ Capacitor: { isNativePlatform: () => { throw new Error("x"); } } }), false);
  // A plain browser tab in standalone display mode is not the shell.
  assert.equal(isNativeShell({ matchMedia: () => ({ matches: true }), navigator: { standalone: true } }), false);
});

test("every install hint and the push code go through the one check", () => {
  const card = src("components/member/install-card.tsx");
  assert.match(card, /showInstallHint\(\{ native: isNativeShell\(window\), dismissed, standalone \}\)/);
  assert.doesNotMatch(card, /if \(dismissed\) return;/, "the shell check must run even when not dismissed");
  assert.match(src("app/member/settings/page.tsx"), /<WebOnlyHint>[\s\S]*Add \{studioName\} to your home screen[\s\S]*<\/WebOnlyHint>/);
  const view = src("app/member/install/view.tsx");
  assert.match(view, /<InstallSteps inShell=\{[\s\S]*You&rsquo;re already in the \{studio\.name\} app\.[\s\S]*\{welcome\}[\s\S]*<InstallActions[\s\S]*<\/InstallSteps>/);
  const hint = src("components/member/install-hint.tsx");
  assert.equal((hint.match(/showInstallHint\(\{ native: isNativeShell\(window\)/g) ?? []).length, 2);
  assert.match(src("lib/push-native.ts"), /return nativeShell<Cap>\(window\);/);
  // No install hint left outside the guarded places.
  for (const f of ["app/member/page.tsx", "components/member/shell.tsx"]) {
    const code = src(f).replace(/\{\/\*[\s\S]*?\*\/\}/g, "").replace(/\/\*[\s\S]*?\*\//g, "").replace(/\/\/.*$/gm, "");
    assert.doesNotMatch(code.replace(/<InstallCard[^>]*\/>/g, ""), /home screen/i, f);
  }
});
