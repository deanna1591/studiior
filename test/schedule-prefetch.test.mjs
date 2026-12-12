// Decision 126 (c) part 4: the previous and next periods are prefetched only
// when the pointer hovers, or the keyboard focuses, Back or Next. Never on touch.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { navDirection, prefetchOnIntent } from "../lib/schedule-prefetch.mjs";

const mouse = { kind: "pointer", pointerType: "mouse", hoverCapable: true, view: "week", target: "2026-12-21" };

test("Back and Next are told apart by the calendar's own labels; nothing else counts", () => {
  assert.equal(navDirection("Back"), -1);
  assert.equal(navDirection(" next "), 1);
  for (const l of ["Today", "Day", "Week", "Month", "", null, undefined]) assert.equal(navDirection(l), 0);
});

test("the mouse resting on Back or Next fetches that period", () => {
  assert.equal(prefetchOnIntent(mouse), "/schedule?d=2026-12-21&view=week");
  assert.equal(prefetchOnIntent({ ...mouse, view: "day", target: "2026-12-13" }), "/schedule?d=2026-12-13&view=day");
});

test("keyboard focus fetches it too", () => {
  assert.equal(prefetchOnIntent({ ...mouse, kind: "focus", pointerType: "" }), "/schedule?d=2026-12-21&view=week");
});

test("the instructor filter travels with the prefetch, as it does with the navigation", () => {
  assert.equal(prefetchOnIntent({ ...mouse, instructorParam: "a b" }), "/schedule?d=2026-12-21&view=week&instructor=a%20b");
});

test("never on a touch device", () => {
  assert.equal(prefetchOnIntent({ ...mouse, hoverCapable: false }), null);
  assert.equal(prefetchOnIntent({ ...mouse, hoverCapable: false, kind: "focus", pointerType: "" }), null);
});

test("never for a finger, even on a laptop with a touch screen", () => {
  assert.equal(prefetchOnIntent({ ...mouse, pointerType: "touch" }), null);
  // The focus that follows a tap carries the tap's pointer type.
  assert.equal(prefetchOnIntent({ ...mouse, kind: "focus", pointerType: "touch" }), null);
});

test("a month is not fetched ahead (as before), and nothing is without a target or an intent", () => {
  assert.equal(prefetchOnIntent({ ...mouse, view: "month" }), null);
  assert.equal(prefetchOnIntent({ ...mouse, target: null }), null);
  assert.equal(prefetchOnIntent({ ...mouse, kind: "render" }), null);
});

test("the calendar prefetches only from the intent handler, never from an effect on render", () => {
  const cal = readFileSync(new URL("../app/staff/schedule/calendar.tsx", import.meta.url), "utf8");
  assert.equal((cal.match(/router\.prefetch\(/g) ?? []).length, 1, "one prefetch call in the file");
  const at = cal.indexOf("router.prefetch(");
  const handler = cal.lastIndexOf("const onNavIntent = useCallback(", at);
  const effect = cal.lastIndexOf("useEffect(", at);
  assert.ok(handler > 0 && handler > effect, "and it sits inside onNavIntent, not inside a useEffect");
  assert.match(cal, /prefetchOnIntent\(\{/);
  assert.match(cal, /onPointerOver=\{\(e\) => onNavIntent\("pointer", e\.target, e\.pointerType\)\}/);
  assert.match(cal, /onFocus=\{\(e\) => onNavIntent\("focus", e\.target, lastPointer\.current\)\}/);
  assert.match(cal, /window\.matchMedia\("\(hover: hover\) and \(pointer: fine\)"\)/);
});
