#!/usr/bin/env python3
"""SG-81: does the bar catch plausible wrong versions of the removed-type notice?

Each mutant is a wrong version of src/capacity/SGCapacity.lua and must turn
SG-81-removed_type_notice_test.lua RED with a named FAIL row (a Lua error alone does not count).
Only the files that reach SGCapacity through the bar's own load list are run per mutant:
`run-tests.mjs --loads src/capacity/SGCapacity.lua` would take in every test that loads main.lua, so
the runner here runs the new bar and the admission bar (SG-6) through SEL, a copy of the runner that
takes a list of test file names; see SELFILE below.
Every edit asserts it applied exactly once; the source is restored and proved by sha256.
Anchors are written with "\\n"; in a CRLF file they are matched as "\\r\\n".

Run (from the repo root):  python3 tools/test/mutate_sg81_removed_type_notice.py [id ...]
"""
import hashlib, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
F = "src/capacity/SGCapacity.lua"
BAR = "SG-81-removed_type_notice_test.lua"
SIBLING = "SG-6-admission_spec_test.lua"

MUTANTS = [
 ("M1", "the removed-type notice is never used (the old text with the code)",
  [("    if self.reasonCode == \"SAVED_MAPPING_REMOVED\" then return self:removedNotice() end\n", "", 1)]),
 ("M2", "the removed types are not sorted",
  [("                table.sort(gone)\n", "", 1)]),
 ("M3", "only the first removed type is collected",
  [("                    if byLower[savedName] == nil then gone[#gone + 1] = savedName end\n",
    "                    if byLower[savedName] == nil and #gone == 0 then gone[#gone + 1] = savedName end\n", 1)]),
 ("M4", "the list is not cut",
  [("        if i > SGCapacity.REMOVED_NAMES_SHOWN then shown[#shown + 1] = \"...\" break end\n", "", 1)]),
 ("M5", "the cut shows no mark",
  [("shown[#shown + 1] = \"...\" break end", "break end", 1)]),
 ("M6", "the engine's missing-key marker is taken for a text",
  [(" or string.sub(text, 1, 9) == \"Missing '\" then return default end", " then return default end", 1)]),
 ("M7", "a translated text that cannot be formatted gives an empty notice",
  [("    if not ok then text = string.format(SGCapacity.REMOVED_DEFAULT_TEXT, list) end\n", "    if not ok then text = \"\" end\n", 1)]),
 ("M8", "the names are shown in lower case",
  [("        shown[#shown + 1] = string.upper(tostring(n))\n", "        shown[#shown + 1] = tostring(n)\n", 1)]),
 ("M9", "the raw reason code is appended to the notice",
  [("    return text\nend\n\nfunction SGCapacity:noticeText()", "    return text .. \" \" .. tostring(self.reasonCode)\nend\n\nfunction SGCapacity:noticeText()", 1)]),
 ("M10", "`offending` is the first type the loop meets, not the first sorted",
  [("return self:fail(\"SAVED_MAPPING_REMOVED\", gone[1] or lname)", "return self:fail(\"SAVED_MAPPING_REMOVED\", lname)", 1)]),
 ("M11", "the removed types are not stored",
  [("                self.removedTypes = gone\n", "", 1)]),
 ("M12", "thirteen names are shown",
  [("SGCapacity.REMOVED_NAMES_SHOWN = 12", "SGCapacity.REMOVED_NAMES_SHOWN = 13", 1)]),
 ("M13", "the default text is used even when the language has the text",
  [("    return text\nend\n\nSGCapacity.REMOVED_NAMES_SHOWN", "    return default\nend\n\nSGCapacity.REMOVED_NAMES_SHOWN", 1)]),
 ("M14", "a new controller starts with a removed list",
  [("    self.offending = nil\n    self.removedTypes = nil\n", "    self.offending = nil\n    self.removedTypes = { \"x\" }\n", 1)]),
]

def sha(b): return hashlib.sha256(b).hexdigest()

def run(selfile):
    env = dict(os.environ, SELFILE=selfile)
    r = subprocess.run(["node", ".run-one.mjs"], cwd=os.path.join(ROOT, "tools", "test"), capture_output=True,
                       text=True, encoding="utf-8", errors="replace", env=env)
    out = (r.stdout + r.stderr).splitlines()
    named = [l.strip() for l in out if l.strip().startswith("FAIL ") and not l.strip().startswith("FAIL -")]
    return r.returncode, named

tt = os.path.join(ROOT, "tools", "test")
runner = os.path.join(tt, ".run-one.mjs")
made_runner = False
if not os.path.exists(runner):
    s = open(os.path.join(tt, "run-tests.mjs"), "rb").read().decode("utf-8")
    old = 'const allTests = readdirSync(LUA_DIR).filter((f) => f.endsWith("_test.lua")).sort();'
    assert s.count(old) == 1
    new = ('const SELSET = process.env.SELFILE ? new Set(readFileSync(process.env.SELFILE, "utf8").split(String.fromCharCode(10)).map((x) => x.trim()).filter(Boolean)) : null;\n'
           'const allTests = readdirSync(LUA_DIR).filter((f) => f.endsWith("_test.lua") && (SELSET === null || SELSET.has(f))).sort();')
    open(runner, "wb").write(s.replace(old, new).encode("utf-8"))
    made_runner = True
fd, selfile = tempfile.mkstemp(suffix=".txt")
os.write(fd, (BAR + "\n" + SIBLING + "\n").encode("utf-8")); os.close(fd)

only = sys.argv[1:]
path = os.path.join(ROOT, F)
orig = open(path, "rb").read()
crlf = b"\r\n" in orig
enc = lambda s: (s.replace("\n", "\r\n") if crlf else s).encode("utf-8")
killed = survived = bad = 0
try:
    rc, _ = run(selfile)
    assert rc == 0, "baseline is not green"
    for mid, why, edits in MUTANTS:
        if only and mid not in only:
            continue
        data = orig
        for x, y, n in edits:
            xb, yb = enc(x), enc(y)
            assert data.count(xb) == n, (mid, "anchor count", data.count(xb))
            data = data.replace(xb, yb)
        assert data != orig, (mid, "no change")
        open(path, "wb").write(data)
        try:
            rc, named = run(selfile)
        finally:
            open(path, "wb").write(orig)
        assert sha(open(path, "rb").read()) == sha(orig), "restore hash"
        if rc != 0 and named:
            killed += 1; print("KILLED   %-4s %s | %s" % (mid, why, named[0][:110]))
        elif rc != 0:
            bad += 1; print("CRASHED  %-4s %s (no named row failed)" % (mid, why))
        else:
            survived += 1; print("SURVIVED %-4s %s" % (mid, why))
finally:
    open(path, "wb").write(orig)
    os.remove(selfile)
    if made_runner: os.remove(runner)
ran = len(only) if only else len(MUTANTS)
print("%d killed, %d survived, %d without a named row, of %d run" % (killed, survived, bad, ran))
sys.exit(0 if killed == ran else 1)
