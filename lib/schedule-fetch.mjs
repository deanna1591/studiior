// @@schedule-fetch begin
// Decision 123 (2): the embed never shows a blank box when it has had a schedule
// before. Fetch; on a failure retry once after about 1.5 s; if that fails too,
// show the last schedule this device loaded (with its date) and keep retrying
// quietly every 30 s. "Could not load" only when there is no saved copy at all.
// Written in plain ES5 because this block is copied verbatim into the website
// embed (scripts/build-embed.mjs); test/schedule-fetch.test.mjs proves the copy
// and this file are the same text.
function makeScheduleLoader(o) {
  var RETRY_MS = o.retryMs == null ? 1500 : o.retryMs;
  var BACKGROUND_MS = o.backgroundMs == null ? 30000 : o.backgroundMs;
  var maxBackground = o.maxBackground == null ? Infinity : o.maxBackground;
  var now = o.now || function () { return Date.now(); };
  function readSaved() {
    try {
      if (!o.storage) return null;
      var raw = o.storage.getItem(o.key);
      if (!raw) return null;
      var v = JSON.parse(raw);
      return v && v.data ? v : null;
    } catch (e) { return null; }
  }
  function save(data) {
    try {
      if (o.storage && data && data.found) o.storage.setItem(o.key, JSON.stringify({ at: now(), data: data }));
    } catch (e) { /* a full or blocked storage never breaks the schedule */ }
  }
  function attempt() {
    return Promise.resolve().then(o.fetchOnce).then(function (d) { save(d); return d; });
  }
  function background(left) {
    if (left <= 0) return Promise.resolve("gave_up");
    return o.wait(BACKGROUND_MS).then(attempt).then(function (d) {
      o.onData(d, { stale: false });
      return "recovered";
    }, function () { return background(left - 1); });
  }
  function start() {
    return attempt().then(function (d) {
      o.onData(d, { stale: false });
      return "fresh";
    }, function () {
      return o.wait(RETRY_MS).then(attempt).then(function (d) {
        o.onData(d, { stale: false });
        return "fresh";
      }, function () {
        var saved = readSaved();
        if (saved) o.onData(saved.data, { stale: true, savedAt: saved.at });
        else o.onFail();
        var shown = saved ? "saved" : "failed";
        var bg = background(maxBackground);
        if (o.onBackground) o.onBackground(bg);
        return shown;
      });
    });
  }
  return { start: start };
}
// @@schedule-fetch end

export { makeScheduleLoader };
