#!/usr/bin/env python3
"""Archive the factorio-guard dist zip into the bench dist tree.

Applies the artifact-naming spec to the bench-side archive. The release
zip keeps its engine-mandated name (factorio-guard_<version>.zip -- the
Factorio mods loader requires modname_version.zip); it is archived under

    <project-root>/.bench/dist/<version>+build.<N>.<gitshort>.<date>/

with BUILD_INFO.json (full audit block) and SHA256SUMS (integrity).
build.N is allocated by scanning existing dist dirs: max + 1, claimed
on disk the moment the directory is created (failed N not recycled).

Usage (from the checkout root, after scripts/build_release.py):
    python3 scripts/archive_release.py
"""
import hashlib, json, os, re, shutil, subprocess, sys, time

ROOT = os.getcwd()
MODDIR = os.path.join(ROOT, "factorio-guard")
DIST = os.path.join(ROOT, "dist")

def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr

def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

# project root = parent of the common git dir (worktree-safe)
rc, out = run(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"])
if rc != 0:
    print("GATE-FAIL: not a git checkout: " + out[:200])
    sys.exit(1)
project_root = os.path.dirname(os.path.abspath(out.strip()))

info = json.load(open(os.path.join(MODDIR, "info.json"), encoding="utf-8"))
version = info["version"]
zpath = os.path.join(DIST, "factorio-guard_%s.zip" % version)
if not os.path.exists(zpath):
    print("GATE-FAIL: %s not found (run scripts/build_release.py first)" % zpath)
    sys.exit(1)

rc, out = run(["git", "rev-parse", "HEAD"])
if rc != 0:
    print("GATE-FAIL: git HEAD: " + out[:200])
    sys.exit(1)
commit = out.strip()
short = commit[:7]
date = time.strftime("%Y%m%d")

bench_dist = os.path.join(project_root, ".bench", "dist")
os.makedirs(bench_dist, exist_ok=True)
build = 0
for d in os.listdir(bench_dist):
    m = re.match(r"^%s\+build\.(\d+)\." % re.escape(version), d)
    if m:
        build = max(build, int(m.group(1)))
build += 1

arc_dir = os.path.join(bench_dist, "%s+build.%d.%s.%s" % (version, build, short, date))
if os.path.exists(arc_dir):
    print("GATE-FAIL: archive dir exists: " + arc_dir)
    sys.exit(1)
os.makedirs(arc_dir)
shutil.copy2(zpath, os.path.join(arc_dir, os.path.basename(zpath)))

rc, out = run(["git", "status", "--porcelain", "factorio-guard/"])
clean = (rc == 0 and not out.strip())

build_info = {
    "project": info["name"],
    "version": version,
    "build": build,
    "git_commit": commit,
    "git_commit_short": short,
    "built_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
    "source_tree_clean_under_factorio_guard": clean,
    "built_by": "scripts/build_release.py + scripts/archive_release.py",
    "dist_zip_sha256": sha256(zpath),
}
with open(os.path.join(arc_dir, "BUILD_INFO.json"), "w", encoding="utf-8") as f:
    json.dump(build_info, f, indent=2, sort_keys=True)
    f.write("\n")

lines = []
for fn in sorted(os.listdir(arc_dir)):
    if fn == "SHA256SUMS":
        continue
    lines.append("%s  %s" % (sha256(os.path.join(arc_dir, fn)), fn))
with open(os.path.join(arc_dir, "SHA256SUMS"), "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")

print("ARCHIVE: PASS")
print("dir: %s" % arc_dir)
for l in lines:
    print("  " + l)
