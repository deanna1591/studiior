// Decision 126 item 3: the class sheet payload, kept on the client for the
// session, keyed by occurrence id and the member's last action.
//
// load(id) starts ONE fetch per id per version and hands every caller the same
// promise, so a second tap while loading never duplicates work. setVersion(v)
// takes the member's last action (member_book_list.last_action): when it moves
// (a booking, cancel, hold or purchase) every cached sheet is dropped and the
// next read fetches afresh. invalidate() drops everything at once; the client
// calls it after any booking action on the sheet itself. Pure: the fetcher is
// passed in, so test/sheet-cache.test.mjs drives it with a fake.

export function createSheetCache(fetcher) {
  let version = "";
  const entries = new Map(); // id -> { version, promise, data, done }
  return {
    get version() { return version; },
    /** The cached payload for id at the current version, or undefined. */
    peek(id) {
      const e = entries.get(id);
      return e && e.version === version && e.done ? e.data : undefined;
    },
    /** One fetch per id per version; every caller shares it. */
    load(id) {
      const e = entries.get(id);
      if (e && e.version === version) return e.promise;
      const mine = { version, promise: null, data: undefined, done: false };
      mine.promise = Promise.resolve()
        .then(() => fetcher(id))
        .then((data) => { mine.data = data; mine.done = true; return data; },
              (err) => { if (entries.get(id) === mine) entries.delete(id); throw err; });
      entries.set(id, mine);
      return mine.promise;
    },
    /** The member's last action; a change drops every cached sheet. */
    setVersion(v) {
      const next = v == null ? "" : String(v);
      if (next === version) return false;
      version = next;
      entries.clear();
      return true;
    },
    invalidate() { entries.clear(); },
    size() { return entries.size; },
  };
}
