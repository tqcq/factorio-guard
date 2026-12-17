#!/usr/bin/env python3
"""Build the factorio-guard release zip from a clean checkout.

Steps: verify working tree is clean -> strip the acceptance-test seam
(ZG-SEAM-STRIP markers) -> run release gates (luac, no _test, no CJK,
info.json fields, no hardcoded prints) -> zip into dist/.

Run on the checkout root; the factorio-guard/ subdirectory is the mod.
"""
import json, os, re, shutil, subprocess, sys, zipfile

ROOT = os.getcwd()
MODDIR = os.path.join(ROOT, "factorio-guard")
DIST = os.path.join(ROOT, "dist")
STAGE = "/tmp/zg-rel-stage"

def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr

fails = []
rc, out = run(["git", "status", "--porcelain", "factorio-guard/"])
if rc != 0 or out.strip():
    fails.append("working tree not clean under factorio-guard/: rc=%d out=%r" % (rc, out[:200]))

shutil.rmtree(STAGE, ignore_errors=True)
os.makedirs(STAGE)
shutil.copytree(MODDIR, STAGE + "/factorio-guard")

lua = STAGE + "/factorio-guard/control.lua"
text = open(lua, encoding="utf-8").read()
lines = text.splitlines(keepends=True)
bi = [i for i, l in enumerate(lines) if "ZG-SEAM-STRIP-BEGIN" in l]
ei = [i for i, l in enumerate(lines) if "ZG-SEAM-STRIP-END" in l]
if not (len(bi) == 1 and len(ei) == 1 and bi[0] < ei[0]):
    fails.append("seam markers malformed: begin=%d end=%d" % (len(bi), len(ei)))
else:
    del lines[bi[0]:ei[0] + 1]
    text = "".join(lines)
    open(lua, "w", encoding="utf-8").write(text)
    print("stripped %d seam lines (%d lines remain)" % (ei[0] - bi[0] + 1, len(lines)))

luac = shutil.which("luac") or shutil.which("luac5.4")
if not luac:
    fails.append("luac not found")
else:
    rc, out = run([luac, "-p", lua, STAGE + "/factorio-guard/settings.lua"])
    if rc != 0:
        fails.append("luac: " + out[:300])

if text.count("_test"):
    fails.append("_test occurrences: %d" % text.count("_test"))
if re.findall(r"[\u4e00-\u9fff]", text):
    fails.append("CJK in control.lua")

info = json.load(open(STAGE + "/factorio-guard/info.json", encoding="utf-8"))
for k in ("name", "version", "title", "author", "factorio_version"):
    if not info.get(k):
        fails.append("info.json missing " + k)

rc, out = run(["grep", "-rnP", r"[\x{4e00}-\x{9fff}]", "--include=*.lua",
               "--include=*.cfg", "--include=*.json", STAGE + "/factorio-guard/"])
if rc == 0:
    fails.append("CJK files present")

hard = [l for l in text.splitlines() if 'print("' in l]
if hard:
    fails.append("hardcoded prints: %d" % len(hard))

if fails:
    print("GATE-FAIL:")
    for f in fails:
        print(" -", f)
    sys.exit(1)

os.makedirs(DIST, exist_ok=True)
name = "factorio-guard_%s.zip" % info["version"]
zpath = os.path.join(DIST, name)
if os.path.exists(zpath):
    os.remove(zpath)
with zipfile.ZipFile(zpath, "w", zipfile.ZIP_DEFLATED) as z:
    for root, _, files in os.walk(STAGE + "/factorio-guard"):
        for f in sorted(files):
            full = os.path.join(root, f)
            arc = "factorio-guard/" + os.path.relpath(full, STAGE + "/factorio-guard")
            z.write(full, arc)
print("BUILD: PASS")
print("zip: %s (%d bytes)" % (zpath, os.path.getsize(zpath)))
rc, out = run(["sha256sum", zpath])
print("sha256: " + out.split()[0])
