// Step 41: the campaign Settings card confirms every save the way the Settings
// cards do. Runs with zero deps:  node --test test/creator-settings-feedback.test.mjs
//
//  - the result is the shared Notice (lime "Saved.", coral for the database's
//    refusal), by the button, since the top of this long card is off-screen;
//  - Save shows "Saving…" while the action runs;
//  - every success, a repeat save included, fires the page toast, and the
//    campaign page mounts the ToastHost that shows it.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

test("the creator campaign Settings card confirms every save", () => {
  const form = read("app/staff/creators/[id]/settings-form.tsx");
  assert.ok(form.includes('<Notice kind={res.ok ? "ok" : "error"}>{res.message}</Notice>'), "the Settings notice");
  assert.ok(form.includes('role={res.ok ? "status" : "alert"}'), "announced");
  assert.ok(form.includes('{pending ? "Saving…" : "Save settings"}'), "a pending Save");
  assert.ok(form.includes('if (res?.ok) window.dispatchEvent(new CustomEvent("studiior:toast", { detail: res.message }));'),
    "the toast on each success");
  assert.ok(!form.includes('text-coral"}`}>{res.message}'), "the old grey line is gone");
  const page = read("app/staff/creators/[id]/page.tsx");
  assert.ok(page.includes('import ToastHost from "@/components/staff/toast-host";') && page.includes("<ToastHost />"),
    "the page mounts the toast");
  const actions = read("app/staff/creators/actions.ts");
  const save = actions.slice(actions.indexOf("export async function saveSettings"));
  assert.ok(save.includes('if (error) return { ok: false, message: sentence(error) };') && save.includes('return { ok: true, message: "Saved." };'),
    "the action still answers both ways");
});
