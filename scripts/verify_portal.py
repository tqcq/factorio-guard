#!/usr/bin/env python3
"""Verify the release is live on the mod portal (public endpoint, no key)."""
import json, sys, urllib.request

version = sys.argv[1]
url = "https://mods.factorio.com/api/mods/factorio-guard"
try:
    r = urllib.request.urlopen(url, timeout=30)
    j = json.loads(r.read().decode("utf-8"))
except Exception as e:
    print("FATAL: portal GET failed: %s" % e)
    sys.exit(1)
rels = j.get("releases") or []
tops = [x.get("version") for x in rels]
print("portal mod: %s (%s)" % (j.get("name"), j.get("title")))
print("releases: %s" % tops)
if version not in tops:
    print("FATAL: version %s not live" % version)
    sys.exit(1)
print("VERIFY: PASS (version %s live)" % version)
