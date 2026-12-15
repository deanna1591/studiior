#!/usr/bin/env python3
"""Decision 143: every list of dated items is ordered by its start, then a unique key.

SQL half. Reads the newest definitions from the live LOCAL database and, for every
function in public that returns a set of rows carrying a start or a date (a TABLE or
SETOF with such a column, or a jsonb_agg whose objects carry one), checks that the
ORDER BY governing those rows ends in a unique key. Client half. Fails a list screen
that sorts or groups on a formatted time or label, or on a UTC day.

Exit 1 on anything not in scripts/list-order-allow.txt. --list prints every finding.
"""
import json, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DB = os.environ.get("STUDIIOR_DB", "postgresql://postgres:postgres@127.0.0.1:54322/postgres")
STARTS = r"(?:starts_at|local_date|visit_date|class_date|c_starts|start_at|occurs_at)"
# The last ORDER BY term must be one of these: a row id, or a row that IS one per key.
UNIQUE = re.compile(r"(?:^|[.\s(>'])(?:id|\w*_id|iid|rid|ord)'?\)?(?:::\w+)?(?:\s+(?:asc|desc))?(?:\s+nulls\s+(?:first|last))?$", re.I)


def blank(src):
    """Comments and string contents blanked, same length, so offsets hold."""
    out = list(src); i = 0; n = len(src)
    while i < n:
        if src.startswith("--", i):
            while i < n and src[i] != "\n":
                out[i] = " "; i += 1
        elif src.startswith("/*", i):
            j = src.find("*/", i); j = n if j < 0 else j + 2
            for k in range(i, j): out[k] = " "
            i = j
        else:
            i += 1
    return "".join(out)


def close(src, i):
    """Index of the ) matching the ( at i."""
    d = 0; q = False
    for j in range(i, len(src)):
        c = src[j]
        if c == "'": q = not q
        elif q: continue
        elif c == "(": d += 1
        elif c == ")":
            d -= 1
            if d == 0: return j
    return len(src)


def top_order(text):
    """The last ORDER BY at depth 0 of text, up to limit or the end; None if absent."""
    d = 0; q = False; at = None; i = 0
    while i < len(text):
        c = text[i]
        if c == "'": q = not q
        elif not q:
            if c == "(": d += 1
            elif c == ")": d -= 1
            elif d == 0:
                m = re.match(r"order\s+by\s+", text[i:], re.I)
                if m and (i == 0 or not (text[i-1].isalnum() or text[i-1] == "_")):
                    at = i + m.end()
                elif at and re.match(r"(limit|offset|union|for\s+update)\b", text[i:], re.I) and not (text[i-1].isalnum() or text[i-1] == "_"):
                    return text[at:i].strip()
        i += 1
    return text[at:].strip() if at else None


def last_term(order):
    d = 0; cut = 0
    for i, c in enumerate(order):
        if c == "(": d += 1
        elif c == ")": d -= 1
        elif c == "," and d == 0: cut = i + 1
    return re.sub(r"\s+", " ", order[cut:]).strip()


def functions():
    sql = """select coalesce(json_agg(json_build_object('n',p.proname,'args',pg_get_function_identity_arguments(p.oid),
      'ret',pg_get_function_result(p.oid),'src',p.prosrc) order by p.proname, p.oid),'[]')
      from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='public' and p.prokind='f' and p.prorettype<>'trigger'::regtype
        and not exists (select 1 from pg_depend d where d.objid=p.oid and d.deptype='e')"""
    r = subprocess.run(["psql", DB, "-Atc", sql], capture_output=True, text=True)
    if r.returncode: sys.exit("check-list-order: the local database could not be read: " + r.stderr)
    return json.loads(r.stdout)


def check_function(f):
    """[(kind, order by or None)] for each dated list this function returns that is not ordered to a unique key."""
    src = blank(f["src"]); bad = []
    if re.match(r"table|setof", f["ret"], re.I):
        if not re.search(STARTS, f["ret"], re.I) and not re.search(r"\bdate\b", f["ret"], re.I): return bad
        parts = re.split(r"\breturn\s+query\b", src, flags=re.I)
        for body in (parts[1:] or [src]):
            body = re.split(r";", body)[0]
            if re.match(r"\s*execute\b", body, re.I): continue
            o = top_order(body)
            if o is None or not UNIQUE.search(last_term(o)): bad.append(("rows", o))
        return bad
    for m in re.finditer(r"\bjsonb?_agg\s*\(", src, re.I):
        i = m.end() - 1; j = close(src, i); inner = src[i + 1:j]
        if re.match(r"\s*distinct\b", inner, re.I): continue
        o = top_order(inner)
        keyed = re.search(r"'" + STARTS + r"'", inner, re.I)
        timed = o and re.search(r"\b" + STARTS + r"\b|starts", o, re.I)
        if not (keyed or timed): continue
        if o is None or not UNIQUE.search(last_term(o)): bad.append(("json", o))
    return bad


# ---- The client half ---------------------------------------------------------
FORMATTED = (r"local_start|local_end|local_when|local_time|when_label|time_label|day_label|startLabel|timeLabel"
             r"|\.when\b|\.time\b|fmtTime|fmtClock|toLocale(?:Time|Date)?String|DateTimeFormat")
UTC_DAY = re.compile(r"starts_at\)?!?\)?(?:\.toISOString\(\))?\.(?:slice|substring|substr)\(0, ?10\)|starts_at\)?!?\.split\(\"T\"\)")
READ = re.compile(r"\.from\(\"class_occurrences\"\)")


def check_text(path, src):
    """[(path:line, what)] for one screen."""
    out = []
    line = lambda i: src[:i].count("\n") + 1
    code = re.sub(r"(^|\s)//[^\n]*", lambda m: " " * len(m.group(0)) if "\n" not in m.group(0) else "\n" + " " * (len(m.group(0)) - 1), src)
    for m in re.finditer(r"\.(?:sort|toSorted)\(", code):
        body = code[m.end() - 1:close(code, m.end() - 1)]
        if re.search(FORMATTED, body): out.append((line(m.start()), "sorts on a formatted time"))
    for m in UTC_DAY.finditer(code): out.append((line(m.start()), "takes a UTC day from a start time"))
    for m in READ.finditer(code):
        q = re.split(r";\s*\n|\n\s*supabase\b|(?<=\)),\n|\n\n", code[m.start():m.start() + 1200])[0]
        o = re.findall(r"\.order\(([^)]*)\)", q)
        if o and "starts_at" in "".join(o) and not re.search(r'"id"', o[-1]) and not re.search(r"aybeSingle|\.single\(|limit\(1\)", q):
            out.append((line(m.start()), "reads classes by start time with no id after it"))
    return [(f"{path}:{n}", path, w) for n, w in out]


def client(root):
    out = []
    for top in ("app", "components", "lib", "embed"):
        for d, dirs, files in os.walk(os.path.join(root, top)):
            dirs[:] = [x for x in dirs if x not in ("node_modules", "out")]
            for f in sorted(files):
                if f.endswith((".ts", ".tsx", ".mjs", ".html")) and not f.endswith("database.types.ts"):
                    p = os.path.join(d, f)
                    out += check_text(os.path.relpath(p, root), open(p, encoding="utf-8").read())
    return out


def main():
    args = sys.argv[1:]
    root = args[args.index("--root") + 1] if "--root" in args else ROOT
    allow = {}
    af = os.path.join(root, "scripts", "list-order-allow.txt")
    if os.path.exists(af):
        for raw in open(af, encoding="utf-8"):
            if not raw.strip() or raw.startswith("#"): continue
            key, _, why = raw.partition("  # ")
            if not why.strip(): sys.exit(f"check-list-order: an allowlist line has no reason: {raw.strip()}")
            allow[key.strip()] = why.strip()
    found = []
    if "--client-only" not in args:
        for f in functions():
            for kind, o in check_function(f):
                key = f"{f['n']} | {re.sub(chr(92) + 's+', ' ', o) if o else 'NO ORDER BY'}"
                found.append((key, f"{key}: a dated list whose ORDER BY does not end in a unique key"))
    for where, path, what in client(root):
        found.append((f"{path} | {what}", f"{where}: {what}"))
    bad = [m for k, m in found if k not in allow]
    if "--list" in args:
        for k, m in found: print(("ALLOWED  " if k in allow else "FAULT    ") + m + (f"  ({allow[k]})" if k in allow else ""))
    stale = [k for k in allow if k not in {f[0] for f in found}] if "--client-only" not in args else []
    for m in bad: print("FAULT  " + m)
    for k in stale: print("STALE  allowlist entry matches nothing any more, remove it: " + k)
    if bad or stale:
        print("\nOrder in SQL by the start time then the row's id; on a screen use lib/schedule-order.mjs (Decision 143).")
        sys.exit(1)
    print(f"IN ORDER: every dated list ends in a unique key ({len(allow)} named exceptions), and no screen sorts on a formatted time.")


if __name__ == "__main__":
    main()
