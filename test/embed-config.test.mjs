// Step 62b: a configured embed file is written only with the hosted project's
// URL and publishable key. The 11 Dec 2026 fault was a file generated with the
// local stack's address.
import test from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { hostedProjectUrl, embedUrlRefusal, embedConfigRefusal } from "../lib/embed-config.mjs";

// Made-up values: no real project and no real key appear in this file.
const HOSTED = { url: "https://abcdefghijklmnopqrst.supabase.co", key: "sb_publishable_EXAMPLEexampleEXAMPLE" };

test("the hosted project URL is built from the ref", () => {
  assert.equal(hostedProjectUrl("abcdefghijklmnopqrst\n"), HOSTED.url);
});

test("localhost is refused", () => {
  for (const url of ["http://127.0.0.1:54321", "http://localhost:54321", "https://localhost", "http://[::1]:54321",
                     "https://app.localhost", "http://0.0.0.0:54321"]) {
    const why = embedConfigRefusal({ url, key: HOSTED.key }, HOSTED);
    assert.match(why ?? "", /this computer or a private address/, url);
    assert.match(embedUrlRefusal(url) ?? "", /Refused/, url);
  }
});

test("a private address is refused", () => {
  for (const url of ["http://10.0.0.5:54321", "https://192.168.1.20", "http://172.16.4.1", "http://172.31.255.1",
                     "http://169.254.1.1", "https://studio.local", "https://8.8.8.8"]) {
    assert.match(embedConfigRefusal({ url, key: HOSTED.key }, HOSTED) ?? "", /Refused/, url);
  }
});

test("anything other than the hosted project URL is refused", () => {
  assert.match(embedConfigRefusal({ url: "https://zzzzzzzzzzzzzzzzzzzz.supabase.co", key: HOSTED.key }, HOSTED) ?? "",
    /not the hosted project URL/);
  assert.match(embedConfigRefusal({ url: "http://abcdefghijklmnopqrst.supabase.co", key: HOSTED.key }, HOSTED) ?? "",
    /must be https/);
  assert.match(embedConfigRefusal({ url: "not a url", key: HOSTED.key }, HOSTED) ?? "", /not a URL/);
});

test("a wrong key is refused, and the message never carries a key", () => {
  const other = "sb_publishable_SOMEOTHERprojectKEY";
  const why = embedConfigRefusal({ url: HOSTED.url, key: other }, HOSTED);
  assert.match(why ?? "", /not the hosted project's publishable key/);
  assert.ok(!why.includes(other) && !why.includes(HOSTED.key));
  assert.match(embedConfigRefusal({ url: HOSTED.url, key: "eyJhbGciOi.not.publishable" }, HOSTED) ?? "", /not a publishable key/);
  assert.match(embedConfigRefusal({ url: HOSTED.url, key: "" }, HOSTED) ?? "", /not a publishable key/);
});

test("nothing is written when the hosted values cannot be read", () => {
  assert.match(embedConfigRefusal({ url: HOSTED.url, key: HOSTED.key }, null) ?? "", /could not be read/);
});

test("the hosted values are accepted", () => {
  assert.equal(embedConfigRefusal({ url: HOSTED.url, key: HOSTED.key }, HOSTED), null);
  assert.equal(embedConfigRefusal({ url: HOSTED.url + "/", key: HOSTED.key }, HOSTED), null);
});

test("the builder exits non-zero and writes no file for a localhost URL", () => {
  const out = join(mkdtempSync(join(tmpdir(), "embed-")), "embed.html");
  const script = fileURLToPath(new URL("../scripts/build-embed.mjs", import.meta.url));
  for (const flag of ["--out", "--chat-out"]) {
    const r = spawnSync(process.execPath,
      [script, flag, out, "--url", "http://127.0.0.1:54321", "--key", HOSTED.key, "--slug", "example"],
      { encoding: "utf8" });
    assert.notEqual(r.status, 0, flag);
    assert.match(r.stderr, /Refused: the Supabase URL points at this computer/, flag);
    assert.match(r.stderr, /Nothing was written\./, flag);
    assert.equal(existsSync(out), false, flag);
  }
});
