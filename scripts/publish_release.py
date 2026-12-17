#!/usr/bin/env python3
"""Create a repository release for the tag and attach the zip.

Platform-adaptive: works on GitHub Actions and Gitea Actions.
- GitHub lane: api.github.com + uploads.github.com, "Bearer" auth.
- Gitea lane:  $GITHUB_SERVER_URL/api/v1 + same host, "token" auth.
Idempotent: reuses an existing release for the tag, replaces a
same-named asset instead of failing.
"""
import json, os, sys, urllib.request, urllib.error, uuid

tag = sys.argv[1]
zip_path = sys.argv[2]
server = (os.environ.get("GITHUB_SERVER_URL") or "").rstrip("/")
repo = os.environ.get("GITHUB_REPOSITORY") or ""
token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GITEA_TOKEN") or ""

if not server or not repo:
    print("FATAL: GITHUB_SERVER_URL / GITHUB_REPOSITORY missing")
    sys.exit(1)
if not token:
    print("FATAL: no GITHUB_TOKEN/GITEA_TOKEN in environment")
    sys.exit(1)

is_github = "github.com" in server
name = os.path.basename(zip_path)
payload = open(zip_path, "rb").read()

def req(url, data=None, headers=None, method=None):
    r = urllib.request.Request(url, data=data, method=method)
    for k, v in (headers or {}).items():
        r.add_header(k, v)
    try:
        resp = urllib.request.urlopen(r, timeout=120)
        body = resp.read().decode("utf-8", "replace")
        return resp.status, body
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")

if is_github:
    auth = {"Authorization": "Bearer " + token, "Accept": "application/vnd.github+json"}
    base = "https://api.github.com/repos/" + repo
    upbase = "https://uploads.github.com/repos/" + repo
else:
    auth = {"Authorization": "token " + token}
    base = server + "/api/v1/repos/" + repo

code, body = req(base + "/releases", headers=auth)
if code != 200:
    print("FATAL: list releases HTTP %d %s" % (code, body[:300]))
    sys.exit(1)
releases = json.loads(body)
rel = None
for r in releases:
    if r.get("tag_name") == tag:
        rel = r
        break
body_txt = "Built from tag %s. Gates: luac, no _test seam, no CJK, info.json fields, no hardcoded prints." % tag

if rel is None:
    data = json.dumps({"tag_name": tag, "name": "factorio-guard " + tag, "body": body_txt}).encode()
    code, body = req(base + "/releases", data, dict(auth, **{"Content-Type": "application/json"}))
    if code not in (200, 201):
        print("FATAL: create release HTTP %d %s" % (code, body[:300]))
        sys.exit(1)
    rel = json.loads(body)
    print("release created: %s (id %s)" % (tag, rel.get("id")))
else:
    print("release exists, reusing: %s (id %s)" % (tag, rel.get("id")))
rid = rel["id"]

# Find existing same-named asset and delete it (idempotent re-upload)
code, body = req(base + "/releases/%d" % rid, headers=auth)
if code != 200:
    print("FATAL: release detail HTTP %d %s" % (code, body[:300]))
    sys.exit(1)
detail = json.loads(body)
assets = detail.get("assets") or detail.get("attachments") or []
for a in assets:
    an = a.get("name")
    if an == name:
        del_url = None
        if is_github:
            del_url = base + "/releases/assets/" + str(a["id"])
        else:
            del_url = base + "/releases/%d/assets/%s" % (rid, a["id"])
        code, body = req(del_url, b"", dict(auth, **{"Content-Type": "application/json"}), "DELETE")
        print("old asset deleted: %s (HTTP %d)" % (an, code))

boundary = "----zg" + uuid.uuid4().hex
head = ("--%s\r\nContent-Disposition: form-data; name=\"%s\"; filename=\"%s\"\r\n"
        "Content-Type: application/zip\r\n\r\n" % (boundary, "attachment" if not is_github else "file", name)).encode("utf-8")
data = head + payload + ("--%s--\r\n" % boundary).encode("utf-8")

if is_github:
    up_url = upbase + "/releases/%d/assets?name=%s" % (rid, name)
    up_hdr = dict(auth, **{"Content-Type": "application/zip"})
    code, body = req(up_url, payload, up_hdr, "POST")
else:
    up_url = base + "/releases/%d/assets?name=%s" % (rid, name)
    up_hdr = dict(auth, **{"Content-Type": "multipart/form-data; boundary=" + boundary})
    code, body = req(up_url, data, up_hdr, "POST")

if code not in (200, 201):
    print("FATAL: asset upload HTTP %d %s" % (code, body[:400]))
    sys.exit(1)
print("asset uploaded: %s (%d bytes)" % (name, len(payload)))
print("RELEASE-PUBLISH: PASS (%s)" % ("github" if is_github else "gitea"))
