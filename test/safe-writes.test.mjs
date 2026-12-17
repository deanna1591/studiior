// Decision 135 (a): the gate refuses a DELETE or UPDATE with no WHERE.
import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const dir = mkdtempSync(join(tmpdir(), "safe-writes-"));
let n = 0;
function check(ext, text) {
  const f = join(dir, `t${n++}.${ext}`);
  writeFileSync(f, text);
  try { execFileSync("python3", ["scripts/check-safe-writes.py", "--file", f], { encoding: "utf8" }); return ""; }
  catch (e) { return e.stdout; }
}
const fn = (body) => `create function f() returns void language plpgsql as $$\nbegin\n  ${body}\nend $$;`;

test("a delete or update with no where is refused, in a function and in a migration", () => {
  for (const sql of [
    "delete from t;", "DELETE FROM public.t ;", "update t set a = 1;", "update t x set a = (select 1 from y where y.id = 2);",
    "delete from t; -- where id = 1", "delete from t returning id;", "with d as (delete from t) select 1 where true;",
    "for r in delete from t returning id loop if exists (select 1 from y where true) then null; end if; end loop;",
    "execute 'delete from t';", "execute format('update %I set a = 1', v);",
  ]) {
    assert.match(check("sql", sql), /has no WHERE/, sql);
    assert.match(check("sql", fn(sql)), /has no WHERE/, `function: ${sql}`);
  }
});

test("a write with its own where passes, and so does what only looks like one", () => {
  for (const sql of [
    "delete from t where id = b.id;", "update t x set a = 1 from y where y.id = x.id;", "delete from t using y\n where y.id = t.id returning t.id;",
    "select * from t where id = 1 for update;", "insert into t values (1) on conflict (id) do update set a = 2;",
    "create trigger x after update on t for each row execute function f();", "raise notice 'delete from t';",
    "execute format('update %I set a = $1 where a = $2', v) using 1, 2;", "-- delete from t;",
  ]) assert.equal(check("sql", sql), "", sql);
});

test("app code: a table write needs a filter on its own chain", () => {
  for (const js of [
    'await s.from("t").delete();', 'await s.from("t")\n  .update({ a: x.eq(1) })\n  .select("id");', "await q(`delete from t`);",
  ]) assert.match(check("ts", js), /has no WHERE/, js);
  for (const js of [
    'await s.from("t").delete().eq("id", id).select("id");', 'await s.from("t")\n  .update({ a: 1 })\n  .in("id", ids);',
    "picked.delete(id);", 'createHash("sha256").update(x);', "await q(`delete from t where id = 1`);", "// delete from t",
  ]) assert.equal(check("ts", js), "", js);
});
