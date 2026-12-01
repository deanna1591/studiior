// Decision 126 item 7: on resume the Book list refreshes its data in place only
// after a minute or more in the background; nothing reloads the route.
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import { resumeShouldRefresh, RESUME_REFRESH_MS } from "../lib/resume.mjs";

test("a minute away refreshes the list data; a glance away does not", () => {
  assert.equal(RESUME_REFRESH_MS, 60_000);
  assert.equal(resumeShouldRefresh(0, 59_999), false);
  assert.equal(resumeShouldRefresh(0, 60_000), true);
  assert.equal(resumeShouldRefresh(null, 120_000), false);
});

test("resume uses router.refresh, never a reload of the route", () => {
  const src = fs.readFileSync(new URL("../components/member/sheet-data.tsx", import.meta.url), "utf8");
  assert.ok(src.includes("router.refresh()"));
  assert.ok(!/location\.reload|location\.assign|location\.href\s*=/.test(src));
});
