// Decision 126: the structure the speed depends on.
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
const read = (p) => fs.readFileSync(new URL("../" + p, import.meta.url), "utf8");

test("item 0: the whole class card opens the class; only the action takes its own taps", () => {
  const src = read("components/member/class-card.tsx");
  // The text block sits above the link, so it must take no taps itself.
  assert.match(src, /<div className="pointer-events-none relative flex items-start gap-3">/);
  // The link is the full-card overlay.
  assert.match(src, /<SheetLink href=\{href\}/);
  assert.match(read("components/member/sheet-link.tsx"), /className="absolute inset-0"/);
  // Every action wrapper turns taps back on.
  const actions = src.match(/<div className="pointer-events-auto relative z-10[^"]*">/g) ?? [];
  assert.equal(actions.length, 2);
  // Nothing else inside the card takes taps.
  const inner = src.slice(src.indexOf("pointer-events-none relative flex"));
  assert.ok(!/<(a|button|Link)\b/.test(inner.replace(/\{action\}/g, "")), "no other tap target in the card");
});

test("item 4: the Book list makes one database call besides member_bootstrap", () => {
  const src = read("app/member/book/page.tsx");
  const calls = src.match(/supabase\.(rpc|from)\(/g) ?? [];
  assert.equal(calls.length, 1);
  assert.match(src, /supabase\.rpc\("member_book_list"/);
  assert.match(src, /memberScreen\(\{ deferAvatar: true \}\)/);
});

test("items 1 and 2: tapping a class makes no server read before the sheet paints", () => {
  const route = read("app/member/@modal/(.)class/[id]/page.tsx");
  assert.ok(!/supabase|memberScreen|await /.test(route), "the intercepting route reads nothing");
  const store = read("lib/sheet-store.ts");
  assert.match(store, /rpc\("member_class_sheet"/);
  const load = read("app/member/class/[id]/load.ts");
  assert.equal((load.match(/supabase\.(rpc|from)\(/g) ?? []).length, 1);
});
