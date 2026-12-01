// @@chat-widget begin
// Decision 125: the website chat widget's pure parts, written in plain ES5
// because this block is copied verbatim into the website embed
// (scripts/build-embed.mjs); test/chat-widget.test.mjs proves the copy and this
// file are the same text.
//
// The server (website_message_begin) is the real check; these only save a
// visitor a round trip, and use the same limits and the same sentences.
var CHAT_MAX = 2000;
function chatValidate(f) {
  var first = String((f && f.firstName) || "").trim();
  var email = String((f && f.email) || "").trim();
  var phone = String((f && f.phone) || "").trim();
  var message = String((f && f.message) || "").trim();
  var errors = {};
  if (!first || first.length > 80) errors.firstName = "Please add your first name.";
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email) || email.length > 254) errors.email = "Please check your email address.";
  if (phone && (phone.length > 40 || !/^[0-9+() .-]+$/.test(phone))) errors.phone = "Please check your phone number.";
  if (!message) errors.message = "Please write a message.";
  else if (message.length > CHAT_MAX) errors.message = "Keep your message to 2000 characters or fewer.";
  var ok = true;
  for (var k in errors) { if (errors.hasOwnProperty(k)) ok = false; }
  return { ok: ok, errors: errors, value: { firstName: first, email: email, phone: phone, message: message } };
}
function chatSuccessLines(firstName, appLogin) {
  var lines = ["Thanks, " + firstName + "! We've got your message and will reply by email."];
  if (appLogin) lines.push("You can also see our reply in the app.");
  return lines;
}
function chatFailureLine(contactEmail) {
  return contactEmail
    ? "That didn't send. Please try again or email " + contactEmail + "."
    : "That didn't send. Please try again.";
}
function chatRgb(hex) {
  var m = /^#?([0-9a-f]{6})$/i.exec(String(hex || "").trim());
  if (!m) return null;
  var n = parseInt(m[1], 16);
  return [n >> 16, (n >> 8) & 255, n & 255];
}
function chatLum(c) {
  var s = c.map(function (v) { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); });
  return 0.2126 * s[0] + 0.7152 * s[1] + 0.0722 * s[2];
}
function chatRatio(a, b) { var x = chatLum(a) + 0.05, y = chatLum(b) + 0.05; return x > y ? x / y : y / x; }
function chatHex(c) {
  return "#" + c.map(function (v) { var h = Math.max(0, Math.min(255, Math.round(v))).toString(16); return h.length < 2 ? "0" + h : h; }).join("").toUpperCase();
}
// The button and Send fill with the text that sits on it, a measured pair: the
// accent as it is when dark ink or white clears 4.5:1 on it, otherwise the
// accent darkened step by step until white does.
function chatButtonColors(accent) {
  var ink = [22, 19, 17], white = [255, 255, 255];
  var c = chatRgb(accent) || [22, 19, 17];
  if (chatRatio(c, white) >= 4.5) return { fill: chatHex(c), ink: "#FFFFFF" };
  if (chatRatio(c, ink) >= 4.5) return { fill: chatHex(c), ink: "#161311" };
  var d = c.slice();
  while (chatRatio(d, white) < 4.5 && (d[0] + d[1] + d[2]) > 12) {
    d = [d[0] * 0.92, d[1] * 0.92, d[2] * 0.92];
  }
  return { fill: chatHex(d), ink: "#FFFFFF" };
}
// @@chat-widget end

/** A ready-to-paste chat block for one studio (the publishable key only). */
function configureChat(html, o) {
  const { url, key, slug, contact = "", position = "right" } = o;
  return html
    .replace('"https://YOUR-PROJECT.supabase.co"', JSON.stringify(url))
    .replace('"YOUR-PUBLISHABLE-KEY"', JSON.stringify(key))
    .replace('"your-studio-slug"', JSON.stringify(slug))
    .replace('var CONTACT_EMAIL     = "";', `var CONTACT_EMAIL     = ${JSON.stringify(contact)};`)
    .replace('var POSITION          = "right";', `var POSITION          = ${JSON.stringify(position === "left" ? "left" : "right")};`);
}

export { configureChat, CHAT_MAX, chatValidate, chatSuccessLines, chatFailureLine, chatButtonColors, chatRatio, chatRgb };
