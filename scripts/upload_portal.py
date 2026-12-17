#!/usr/bin/env python3
"""Upload the release zip to the Factorio mod portal.

Uses the documented two-step flow (wiki.factorio.com/Mod_upload_API):
  1. POST /api/v2/mods/releases/init_upload  (Bearer key, form field "mod")
     -> JSON response with "upload_url"
  2. POST upload_url  (multipart field "file") -> {"success": true}

The API key comes from the MOD_TOKEN environment variable and is never
printed. init_upload body form encoding is not documented precisely, so
urlencoded form is tried first and a JSON body second.
"""
import json, os, sys, urllib.request, urllib.error, uuid

MOD_NAME = "factorio-guard"
KEY = os.environ.get("MOD_TOKEN")
if not KEY:
    print("FATAL: MOD_TOKEN environment variable is empty")
    sys.exit(1)

def post(url, data, headers):
    req = urllib.request.Request(url, data=data, method="POST")
    for k, v in headers.items():
        req.add_header(k, v)
    try:
        r = urllib.request.urlopen(req, timeout=60)
        return r.status, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")

def show(tag, code, body):
    print("%s: HTTP %d %s" % (tag, code, body[:400]))

auth = {"Authorization": "Bearer " + KEY}
INIT = "https://mods.factorio.com/api/v2/mods/releases/init_upload"

code, body = post(INIT, ("mod=" + MOD_NAME).encode(), dict(auth, **{"Content-Type": "application/x-www-form-urlencoded"}))
upload_url = None
try:
    j = json.loads(body)
    upload_url = j.get("upload_url")
except ValueError:
    pass
if not upload_url:
    show("init_upload(form)", code, body)
    code, body = post(INIT, json.dumps({"mod": MOD_NAME}).encode(), dict(auth, **{"Content-Type": "application/json"}))
    show("init_upload(json)", code, body)
    try:
        j = json.loads(body)
        upload_url = j.get("upload_url")
    except ValueError:
        pass
if not upload_url:
    print("FATAL: no upload_url obtained")
    sys.exit(1)
print("init_upload: OK (upload_url received)")

zpath = sys.argv[1] if len(sys.argv) > 1 else None
if not zpath or not os.path.exists(zpath):
    print("FATAL: zip path missing: %r" % zpath)
    sys.exit(1)

boundary = "----zg" + uuid.uuid4().hex
with open(zpath, "rb") as f:
    payload = f.read()
head = ("--%s\r\nContent-Disposition: form-data; name=\"file\"; filename=\"%s\"\r\n"
        "Content-Type: application/zip\r\n\r\n" % (boundary, os.path.basename(zpath))).encode("utf-8")
tail = ("--%s--\r\n" % boundary).encode("utf-8")
data = head + payload + b"\r\n" + tail

code, body = post(upload_url, data, dict(auth, **{"Content-Type": "multipart/form-data; boundary=" + boundary}))
show("finish_upload", code, body)
ok = False
try:
    ok = bool(json.loads(body).get("success"))
except ValueError:
    pass
if code == 200 and ok:
    print("UPLOAD: PASS")
else:
    print("FATAL: upload rejected")
    sys.exit(1)
