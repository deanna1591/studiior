"""Decision 135 (a): DELETE and UPDATE statements without a WHERE. See the .sh."""
import glob
import json
import os
import re
import subprocess
import sys

ALLOW = "scripts/safe-writes-allow.txt"
DB = os.environ.get("STUDIIOR_LOCAL_DB_URL", "postgresql://postgres:postgres@127.0.0.1:54322/postgres")

WRITE = re.compile(
    r"\bdelete\s+from\s+(?:only\s+)?[\w.\"%]+"
    r"|\bupdate\s+(?:only\s+)?(?!set\b)[\w.\"%]+(?:\s*\*)?(?:\s+(?:as\s+)?(?!set\b)\w+)?\s+set\b", re.I)
# "where current of" has a WHERE too. RETURNING and a FOR's LOOP end the search:
# a WHERE after them belongs to something else.
DOLLAR = re.compile(r"\$\w*\$")
END = re.compile(r"\b(where|returning|loop)\b", re.I)


def blank(s):
    return re.sub(r"[^\n]", " ", s)


def strip_sql(s):
    """Comments blanked, string literals blanked. Dollar-quoted bodies are kept:
    they are code. Returns (code, literals as (offset, text))."""
    out, lits, i, n = [], [], 0, len(s)
    while i < n:
        if s.startswith("--", i):
            j = s.find("\n", i)
            j = n if j < 0 else j
            out.append(blank(s[i:j]))
        elif s.startswith("/*", i):
            j = s.find("*/", i)
            j = n if j < 0 else j + 2
            out.append(blank(s[i:j]))
        elif s[i] == "'":
            j = i + 1
            while j < n:
                if s[j] == "'":
                    if s[j + 1:j + 2] == "'":
                        j += 2
                        continue
                    break
                j += 1
            lits.append((i, s[i + 1:j]))
            j = min(j + 1, n)
            out.append("'" + blank(s[i + 1:j - 1]) + "'" if j - i > 1 else s[i:j])
        else:
            j = i + 1
            out.append(s[i])
        i = j
    return "".join(out), lits


def one_line(s):
    return re.sub(r"\s+", " ", s).strip().rstrip(";").strip()


def scan_code(code, source):
    """(offset, statement) for each write with no WHERE of its own."""
    hits = []
    for m in WRITE.finditer(code):
        depth, i, ok = 0, m.end(), False
        while i < len(code):
            c = code[i]
            if c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth < 0:
                    break
            elif c == ";" and depth == 0:
                break
            elif c == "$" and depth == 0 and DOLLAR.match(code, i):
                break
            elif depth == 0 and not (code[i - 1].isalnum() or code[i - 1] == "_"):
                k = END.match(code, i)
                if k:
                    ok = k.group(1).lower() == "where"
                    break
            i += 1
        if not ok:
            hits.append((m.start(), one_line(source[m.start():i])))
    return hits


def scan_sql(source):
    code, lits = strip_sql(source)
    hits = scan_code(code, source)
    for off, text in lits:
        # Only a literal that is itself run: execute '...' or execute format('...').
        if re.search(r"\bexecute\s+(?:format\s*\(\s*)?$", code[max(0, off - 60):off], re.I):
            text = text.replace("''", "'")
            hits += [(off, "execute: " + st) for _, st in scan_code(strip_sql(text)[0], text)]
    return hits


FILTER = re.compile(r"\.(eq|neq|in|is|match|filter|lt|lte|gt|gte|or|not|like|ilike|contains|containedBy|overlaps)\(")


def scan_js(source):
    hits = []
    for m in re.finditer(r"\.(delete|update)\(", source):
        # A table write: .from("table") sits just before it in the same chain.
        head = re.search(r"\.from\(\s*[\"'`](\w+)[\"'`][^)]*\)\s*$", source[max(0, m.start() - 120):m.start()])
        if not head:
            continue
        # The rest of the chain: up to the statement's end at this depth.
        depth, i, quote = 0, m.end() - 1, None
        while i < len(source):
            c = source[i]
            if quote:
                if c == "\\":
                    i += 1
                elif c == quote:
                    quote = None
            elif c in "\"'`":
                quote = c
            elif c in "([{":
                depth += 1
            elif c in ")]}":
                depth -= 1
                if depth < 0:
                    break
            elif depth == 0 and c in ";,":
                break
            i += 1
        # Only filters on the chain itself count, not one inside an argument.
        chain, flat, d = source[m.end() - 1:i], [], 0
        for c in chain:
            if c in ")]}":
                d -= 1
            if d == 0:
                flat.append(c)
            if c in "([{":
                d += 1
        if not FILTER.search("".join(flat).replace("()", "(")):
            hits.append((m.start(), f'from("{head.group(1)}").{m.group(1)}() with no filter'))
    # SQL written in a string: read to the quote that closes it.
    for m in WRITE.finditer(source):
        line = source[source.rfind("\n", 0, m.start()) + 1:m.start()]
        quote = next((c for c in reversed(line) if c in "\"'`"), None)
        if not quote or re.match(r"\s*(//|\*|/\*|\{/\*)", line):
            continue
        end = source.find(quote, m.end())
        text = source[m.start():end if end > 0 else len(source)]
        hits += [(m.start(), "sql: " + st) for _, st in scan_code(strip_sql(text)[0], text)]
    return hits


def db_functions():
    q = ("select coalesce(json_agg(json_build_object('n', p.proname, 's', p.prosrc) order by p.proname, p.oid), '[]') "
         "from pg_proc p join pg_namespace n on n.oid = p.pronamespace join pg_language l on l.oid = p.prolang "
         "where n.nspname = 'public' and l.lanname in ('sql', 'plpgsql')")
    r = subprocess.run(["psql", DB, "-tAX", "-c", q], capture_output=True, text=True)
    if r.returncode:
        sys.exit("SAFE WRITES FAIL: the local database did not answer; run supabase start and db reset first\n" + r.stderr)
    rows = json.loads(r.stdout)
    if not rows:
        sys.exit("SAFE WRITES FAIL: the local database has no functions, so nothing was checked")
    return rows


def load_allow():
    out = {}
    for n, line in enumerate(open(ALLOW), 1):
        line = line.rstrip("\n")
        if not line.strip() or line.startswith("#"):
            continue
        body, sep, reason = line.partition("  # ")
        where, bar, st = body.partition(" | ")
        if not sep or not bar or not reason.strip():
            sys.exit(f"SAFE WRITES FAIL: {ALLOW}:{n} needs \"where | statement  # reason\"")
        out[(where.strip(), st.strip())] = reason.strip()
    return out


def main():
    args = sys.argv[1:]
    found = []
    if args and args[0] == "--file":        # for the gate's own test
        for f in args[1:]:
            src = open(f).read()
            found += [(f, src.count("\n", 0, o) + 1, st) for o, st in (scan_sql(src) if f.endswith(".sql") else scan_js(src))]
        for f, ln, st in found:
            print(f"SAFE WRITES FAIL: {f}:{ln} has no WHERE: {st[:200]}")
        sys.exit(1 if found else 0)

    allow, used = load_allow(), set()
    fns = db_functions()
    for r in fns:
        found += [(f"function {r['n']}", None, st) for _, st in scan_sql(r["s"])]
    sql = sorted(glob.glob("supabase/migrations/*.sql")) + ["supabase/seed.sql"]
    for f in sql:
        src = open(f).read()
        found += [(os.path.basename(f), src.count("\n", 0, o) + 1, st) for o, st in scan_sql(src)]
    js = subprocess.run(["git", "ls-files", "-co", "--exclude-standard", "app", "components", "lib", "scripts", "middleware.ts"],
                        capture_output=True, text=True).stdout.split()
    js = [f for f in js if re.search(r"\.(tsx?|mjs|jsx?)$", f) and os.path.exists(f)]
    for f in js:
        src = open(f).read()
        found += [(f, src.count("\n", 0, o) + 1, st) for o, st in scan_js(src)]

    bad = []
    for where, ln, st in found:
        key = (where, st)
        if key in allow:
            used.add(key)
            if "--list" in args:
                print(f"excepted: {where} | {st[:120]}  # {allow[key]}")
        else:
            bad.append((where, ln, st))
    for where, ln, st in bad:
        print(f"SAFE WRITES FAIL: {where}{':' + str(ln) if ln else ''} has no WHERE: {st}")
    for where, st in sorted(set(allow) - used):
        print(f"SAFE WRITES FAIL: an exception matches nothing, remove it: {where} | {st}")
        bad.append((where, None, st))
    if bad:
        sys.exit(1)
    print(f"safe writes ok: {len(fns)} functions, {len(sql)} SQL files and {len(js)} app files; "
          f"{len(used)} named exceptions, all in migrations already applied" if all(w.endswith('.sql') for w, _ in used)
          else f"safe writes ok: {len(fns)} functions, {len(sql)} SQL files, {len(js)} app files, {len(used)} exceptions")


main()
