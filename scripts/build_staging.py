#!/usr/bin/env python3
"""Build the factorio-guard staging zip (acceptance seam INTACT).

Mirrors build_release.py packaging exactly -- top-level factorio-guard/
directory, sorted walk, ZIP_DEFLATED -- so staging and dist zips differ
ONLY by the seam strip and the release-only gates. Acceptance red suites
run against this artifact; the release smoke runs against the dist zip.
Never hand-roll a mod zip: the engine requires the top-level mod dir.

Usage (from the checkout root):
    python3 scripts/build_staging.py [output.zip]

Default output: staging/factorio-guard_<version>.zip
Gates: luac -p on both lua files, info.json required fields, no CJK,
post-build layout assert (factorio-guard/info.json entry) and seam
assert (ZG-SEAM-STRIP markers + _test interface still present).
"""
import json, os, shutil, subprocess, sys, zipfile

ROOT = os.getcwd()
MODDIR = os.path.join(ROOT, "factorio-guard")

def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr

if not os.path.isdir(MODDIR):
    print("GATE-FAIL: run from the checkout root (factorio-guard/ not found)")
    sys.exit(1)

fails = []
info = json.load(open(os.path.join(MODDIR, "info.json"), encoding="utf-8"))
for k in ("name", "version", "title", "author", "factorio_version"):
    if not info.get(k):
        fails.append("info.json missing " + k)

luac = shutil.which("luac") or shutil.which("luac5.4")
if not luac:
    fails.append("luac not found")
else:
    rc, out = run([luac, "-p", os.path.join(MODDIR, "control.lua"),
                   os.path.join(MODDIR, "settings.lua")])
    if rc != 0:
        fails.append("luac: " + out[:300])

rc, out = run(["grep", "-rnP", r"[\x{4e00}-\x{9fff}]", "--include=*.lua",
               "--include=*.cfg", "--include=*.json", MODDIR])
if rc == 0:
    fails.append("CJK files present")

if fails:
    print("GATE-FAIL:")
    for f in fails:
        print(" -", f)
    sys.exit(1)

out_path = sys.argv[1] if len(sys.argv) > 1 else None
if not out_path:
    os.makedirs(os.path.join(ROOT, "staging"), exist_ok=True)
    out_path = os.path.join(ROOT, "staging",
                            "factorio-guard_%s.zip" % info["version"])
out_path = os.path.abspath(out_path)
os.makedirs(os.path.dirname(out_path), exist_ok=True)
if os.path.exists(out_path):
    os.remove(out_path)

with zipfile.ZipFile(out_path, "w", zipfile.ZIP_DEFLATED) as z:
    for root, _, files in os.walk(MODDIR):
        for f in sorted(files):
            full = os.path.join(root, f)
            arc = "factorio-guard/" + os.path.relpath(full, MODDIR)
            z.write(full, arc)

with zipfile.ZipFile(out_path) as z:
    names = z.namelist()
    if "factorio-guard/info.json" not in names:
        print("GATE-FAIL: layout assert (factorio-guard/info.json entry missing)")
        sys.exit(1)
    ctrl = z.read("factorio-guard/control.lua").decode("utf-8")
    if "ZG-SEAM-STRIP-BEGIN" not in ctrl or "_test" not in ctrl:
        print("GATE-FAIL: seam assert (markers or _test interface missing)")
        sys.exit(1)

print("BUILD: PASS")
print("zip: %s (%d bytes)" % (out_path, os.path.getsize(out_path)))
rc, out = run(["sha256sum", out_path])
print("sha256: " + out.split()[0])
