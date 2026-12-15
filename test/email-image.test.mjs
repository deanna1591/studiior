// Decision 112 (b): images in staff-written emails. The one renderer
// (lib/email-body.mjs) is what the composer preview, the test send, the send and
// the templates editor all call, so these cover all four. A body with no image
// line renders byte for byte as before (checked against a frozen copy of the
// previous renderer over every platform template body).

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { renderBody, imageLine, imageLineProblems, cleanEmailUrl, fillLinkTokens } from "../lib/email-body.mjs";
import { renderBody as renderBefore } from "./fixtures/email-body-before-112b.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const WEBFLOW = "https://cdn.prod.website-files.com/6aa3d85dfc2bb1db97bf6880/6b20a535bdc6069b4d96cb1a_COMEBACK15%20ticket%20(1).png";

test("an image line renders as a centred image up to 560 px, email-client safe", () => {
  const { html, text } = renderBody("![Our studio](https://cdn.example.com/a.jpg)");
  assert.match(html, /<table role="presentation" width="100%"[^>]*><tr><td align="center"/);
  assert.match(html, /<img src="https:\/\/cdn\.example\.com\/a\.jpg" alt="Our studio" width="560" border="0" style="display:block;width:100%;max-width:560px;height:auto;border:0;[^"]*border-radius:12px;/);
  assert.ok(!/class=|background|<style/i.test(html), "inline styles only, no background image");
  assert.equal(text, "Our studio");
});

test("a wrapped image is tappable and the plain part shows the alt text and the link", () => {
  const { html, text } = renderBody("[![15% off with code COMEBACK15](https://cdn.example.com/t.png)](https://reform.studiior.app/book)");
  assert.match(html, /<a href="https:\/\/reform\.studiior\.app\/book" target="_blank" style="display:block;text-decoration:none;border:0;"><img src="https:\/\/cdn\.example\.com\/t\.png"/);
  assert.equal(text, "15% off with code COMEBACK15: https://reform.studiior.app/book");
});

test("a wrapped image may link to a token such as {book_url}", () => {
  const { html, text } = renderBody("[![Book](https://cdn.example.com/t.png)]({book_url})");
  assert.match(html, /<a href="\{book_url\}"/);
  assert.equal(text, "Book: {book_url}");
});

test("the Webflow link with a space and brackets is encoded, not broken", () => {
  const { html } = renderBody(`[![Gift](${WEBFLOW})]({book_url})`);
  assert.match(html, /src="https:\/\/cdn\.prod\.website-files\.com\/[^"]*COMEBACK15%20ticket%20%281%29\.png"/);
  assert.equal(cleanEmailUrl("https://a.com/my pic (2).png"), "https://a.com/my%20pic%20%282%29.png");
  const spaced = renderBody("![x](https://a.com/my pic.png)").html;
  assert.match(spaced, /src="https:\/\/a\.com\/my%20pic\.png"/);
});

test("only https images: http, ftp and javascript stay plain text", () => {
  for (const u of ["http://a.com/i.png", "ftp://a.com/i.png", "javascript:alert(1)"]) {
    const { html, text } = renderBody(`![x](${u})`);
    assert.ok(!/<img|<a /.test(html), u);
    assert.equal(text, `![x](${u})`);
  }
  const { html } = renderBody("[![x](https://a.com/i.png)](http://a.com/go)");
  assert.ok(!/<img/.test(html), "an http link target is refused too");
});

test("a link with a quote or angle bracket is refused and the composer says why", () => {
  assert.equal(cleanEmailUrl('https://a.com/a"b.png'), null);
  const { html } = renderBody('![x](https://a.com/a"b.png)');
  assert.ok(!/<img/.test(html));
  assert.deepEqual(imageLineProblems('![x](https://a.com/a"b.png)'),
    ["That image link has characters an email cannot use. Copy the link again from the image's page."]);
  assert.deepEqual(imageLineProblems("![x](http://a.com/i.png)"), ["An image link must start with https://."]);
  assert.deepEqual(imageLineProblems(`Hi\n\n[![ok](${WEBFLOW})]({book_url})`), []);
});

test("Add image builds the line, with the three Link to choices", () => {
  assert.deepEqual(imageLine(WEBFLOW, "15% off with code COMEBACK15", "book"),
    { line: "[![15% off with code COMEBACK15](https://cdn.prod.website-files.com/6aa3d85dfc2bb1db97bf6880/6b20a535bdc6069b4d96cb1a_COMEBACK15%20ticket%20%281%29.png)]({book_url})" });
  assert.equal(imageLine("https://a.com/i.png", "Plans", "plans").line, "[![Plans](https://a.com/i.png)]({plans_url})");
  assert.equal(imageLine("https://a.com/i.png", "Plain", "none").line, "![Plain](https://a.com/i.png)");
  assert.match(imageLine("http://a.com/i.png", "x").error, /https/);
  assert.match(imageLine("", "x").error, /Paste/);
  assert.match(imageLine("https://a.com/i.png", "").error, /describing/);
  assert.equal(imageLine("https://a.com/i.png", "a [b]\nc").line, "![a b c](https://a.com/i.png)");
});

test("every platform template body renders byte for byte as before (no image lines)", () => {
  const bodies = JSON.parse(src("test/fixtures/template-bodies.json"));
  assert.ok(bodies.length > 150);
  for (const { key, body } of bodies) {
    assert.ok(!/!\[/.test(body ?? ""), `${key} has no image line`);
    for (const opts of [{}, { accent: "{accent}" }]) {
      assert.deepEqual(renderBody(body, opts), renderBefore(body, opts), key);
    }
  }
});

test("bodies with every other block render as before", () => {
  const sample = "Hi **you**,\n\n[a link](https://a.com) and [x]({book_url})\n\n[Book]({book_url}){button}\n\n> a quote — Ana\n\n---\n\n::: card\nname: Pack\nprice: 100\n:::";
  assert.deepEqual(renderBody(sample, { accent: "#336699" }), renderBefore(sample, { accent: "#336699" }));
});

test("a one-off email fills {book_url} and {plans_url} with https member links only", () => {
  const links = { book_url: "https://reform.studiior.app/book", plans_url: "https://reform.studiior.app/account/plan" };
  assert.equal(fillLinkTokens("[Go]({book_url}){button} {plans_url} {first_name}", links),
    "[Go](https://reform.studiior.app/book){button} https://reform.studiior.app/account/plan {first_name}");
  assert.equal(fillLinkTokens("{book_url}", { book_url: "http://localhost:3000/book" }), "{book_url}");
  const act = src("app/staff/campaigns/actions.ts");
  assert.match(act, /staffMemberOrigin/);
  assert.match(act, /fillLinkTokens\(body, \{ book_url: `\$\{origin\}\/book`, plans_url: `\$\{origin\}\/account\/plan` \}\)/);
  assert.equal((act.match(/await renderOneOff\(supabase, id, body\)/g) ?? []).length, 2, "the save and every send (test, now, schedule) render through it");
});

test("the preview, the test send, the send and the templates editor all use this renderer", () => {
  assert.match(src("app/staff/email-image-actions.ts"), /renderBody\(body/);
  assert.match(src("app/staff/settings/templates/actions.ts"), /renderBody\(body/);
  assert.match(src("app/staff/campaigns/actions.ts"), /renderBody\(filled/);
});

test("the composer has Add image with the three choices and shows image problems", () => {
  const c = src("components/staff/email-composer.tsx");
  assert.match(c, /Add image/);
  for (const v of ['value="none">None', 'value="book">Booking page', 'value="plans">Plans']) assert.ok(c.includes(v), v);
  assert.match(c, /imageLineProblems\(body\)/);
  assert.match(c, /imageLine\(addUrl, addAlt, addTo\)/);
});
