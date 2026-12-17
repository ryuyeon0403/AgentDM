# Helper for check-l10n.sh. argv[1] = folder with data/*.stringsdata and <lang>.<table>.json
import glob, json, os, re, sys

T = sys.argv[1]
HANGUL = re.compile("[\u3131-\u318e\uac00-\ud7a3]")
PLACE = re.compile(r"%(?:\d+\$)?(@|lld|llu|d|lf|f)")
bad = 0


def fail(msg):
    global bad
    bad += 1
    print("✗", msg)


def table(lang, name):
    p = f"{T}/{lang}.{name}.json"
    return json.load(open(p)) if os.path.exists(p) else {}


def strip_comments(src):
    """Swift/JS source without comments; string contents are kept."""
    out, i = [], 0
    pat = re.compile(r'"""[\s\S]*?"""|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'|//[^\n]*|/\*[\s\S]*?\*/')
    for m in pat.finditer(src):
        out.append(src[i:m.start()])
        s = m.group(0)
        out.append("\n" * s.count("\n") if s[:2] in ("//", "/*") else s)
        i = m.end()
    return "".join(out) + src[i:]


keys = set()
for p in glob.glob(f"{T}/data/*.stringsdata"):
    for entries in json.load(open(p)).get("tables", {}).values():
        # Symbols, bare numbers and URL examples need no translation.
        keys |= {e["key"] for e in entries if re.search("[A-Za-z]", PLACE.sub("", e["key"])) and not e["key"].startswith("https://")}

js = set()
for p in glob.glob("dashboard/**/*.js", recursive=True):
    if not p.endswith("i18n.js"):
        js |= set(re.findall(r"\b(?:t|tr)\('([^']+)'", strip_comments(open(p).read())))
html = re.sub(r"<style>[\s\S]*?</style>|<!--[\s\S]*?-->", "", open("dashboard/index.html").read())
page = {s.strip() for s in re.findall(r">([^<>]+)<", html) + re.findall(r'(?:title|aria-label|placeholder)="([^"]+)"', html)}

langs = sorted(os.path.basename(d)[:-6] for d in glob.glob("Resources/*.lproj"))
for lang in langs:
    plural = table(lang, "Localizable.stringsdict")
    for k in plural:
        if k not in keys:
            fail(f"{lang}: unused plural entry {k!r}")
    if lang == "en":
        continue
    tr = table(lang, "Localizable.strings")
    for k in sorted(keys - set(tr) - set(plural)):
        fail(f"{lang}: missing {k!r}")
    for k, v in sorted(tr.items()):
        if k not in keys:
            fail(f"{lang}: unused {k!r}")
        elif sorted(PLACE.findall(k)) != sorted(PLACE.findall(v)):
            fail(f"{lang}: placeholders differ {k!r} → {v!r}")
    dash = table(lang, "Dashboard.strings")
    for k in sorted(js - set(dash)):
        fail(f"{lang}: dashboard missing {k!r}")
    for k in sorted(set(dash) - js - page):
        fail(f"{lang}: dashboard unused {k!r}")
    for f in os.listdir("Resources/en.lproj"):
        if f.endswith((".txt", ".md")) and not os.path.exists(f"Resources/{lang}.lproj/{f}"):
            fail(f"{lang}: missing file {f}")
    print(f"{lang}: {len(tr)} strings, {len(dash)} dashboard strings")

# Not shown on screen: Jira status names used to sort issues, and the Hangul input-method self-test.
ALLOWED = {"Sources/Dashboard.swift": 7, "Sources/Harness.swift": 3}
for p in sorted(glob.glob("Sources/*.swift") + glob.glob("dashboard/**/*.js", recursive=True)):
    hits = [(n + 1, l.strip()) for n, l in enumerate(strip_comments(open(p).read()).split("\n")) if HANGUL.search(l)]
    if len(hits) > ALLOWED.get(p, 0):
        for n, l in hits:
            fail(f"hardcoded Korean {p}:{n}: {l[:120]}")
    elif hits:
        print(f"{p}: {len(hits)} allowed data lines")
if HANGUL.search(html):
    fail("hardcoded Korean in dashboard/index.html")

print("OK" if not bad else f"{bad} problem(s)")
sys.exit(1 if bad else 0)
