#!/usr/bin/env python3
"""Upload a release zip to CurseForge through its upload API. Standard library only.

  CF_API_TOKEN=... CF_PROJECT_ID=... python3 build/curseforge_upload.py \
      --zip dist/MarkedForDeath-0.7.8.zip --version 0.7.8 --changelog dist/changelog.md

Game versions are named in build/game-versions.txt (or the CF_GAME_VERSIONS environment
variable, which replaces it) and looked up by name under the WoW Forever game version type
(CF_GAME_VERSION_TYPE_ID, default 88568) from GET /api/game/versions. Every name must
resolve; an unknown name stops the upload and prints the names CurseForge does know.

--dry-run resolves nothing and uploads nothing: it prints the metadata it would send.
The token is read from the environment and never printed.
"""

import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request
import uuid

API = "https://wow.curseforge.com/api"
# WoW Forever's gameVersionTypeID on CurseForge, as the BigWigs packager uses it.
FOREVER_TYPE_ID = 88568
USER_AGENT = "MarkedForDeath-release/1.0"


class UploadError(Exception):
    pass


def version_names(path):
    raw = os.environ.get("CF_GAME_VERSIONS", "").strip()
    if not raw:
        with open(path, "r", encoding="utf-8") as f:
            raw = "\n".join(l for l in f.read().splitlines() if not l.strip().startswith("#"))
    names = [n.strip() for n in re.split(r"[,\n]", raw) if n.strip()]
    if not names:
        raise UploadError("no game versions named (build/game-versions.txt or CF_GAME_VERSIONS)")
    return names


def request(url, token, data=None, headers=None):
    h = {"X-Api-Token": token, "User-Agent": USER_AGENT, "Accept": "application/json"}
    h.update(headers or {})
    req = urllib.request.Request(url, data=data, headers=h, method="POST" if data is not None else "GET")
    try:
        with urllib.request.urlopen(req, timeout=120) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


def safe(body, token, limit=500):
    """A response body to print, with the token cut out: CurseForge echoes a malformed token
    back in its error message."""
    text = body.decode("utf-8", "replace")[:limit]
    return text.replace(token, "***") if token else text


def resolve_versions(token, names, type_id):
    status, body = request(API + "/game/versions", token)
    if status != 200:
        raise UploadError("GET /game/versions returned %d: %s" % (status, safe(body, token)))
    versions = json.loads(body)
    forever = [v for v in versions if v.get("gameVersionTypeID") == type_id]
    ids = []
    for name in names:
        match = [v["id"] for v in forever if v.get("name") == name]
        if not match:
            known = ", ".join(sorted({v.get("name", "?") for v in forever})) or "(none)"
            raise UploadError("CurseForge has no game version %r under type %d. Known there: %s"
                              % (name, type_id, known))
        ids.append(match[0])
    return ids


def multipart(fields, file_field, file_name, file_bytes):
    boundary = "----mfd" + uuid.uuid4().hex
    out = []
    for key, value in fields.items():
        out.append(("--%s\r\nContent-Disposition: form-data; name=\"%s\"\r\n\r\n" % (boundary, key)).encode())
        out.append(value.encode("utf-8"))
        out.append(b"\r\n")
    out.append(("--%s\r\nContent-Disposition: form-data; name=\"%s\"; filename=\"%s\"\r\n"
                "Content-Type: application/zip\r\n\r\n" % (boundary, file_field, file_name)).encode())
    out.append(file_bytes)
    out.append(("\r\n--%s--\r\n" % boundary).encode())
    return b"".join(out), "multipart/form-data; boundary=" + boundary


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--zip", required=True)
    ap.add_argument("--version", required=True)
    ap.add_argument("--changelog", required=True, help="markdown file with this version's notes")
    ap.add_argument("--versions-file", default=os.path.join(here, "game-versions.txt"))
    ap.add_argument("--release-type", default="release", choices=["alpha", "beta", "release"])
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    try:
        names = version_names(args.versions_file)
        with open(args.changelog, "r", encoding="utf-8") as f:
            changelog = f.read()
        metadata = {
            "changelog": changelog,
            "changelogType": "markdown",
            "displayName": "Marked For Death %s" % args.version,
            "gameVersions": [],
            "releaseType": args.release_type,
        }
        if args.dry_run:
            metadata["gameVersions"] = ["<id of %s>" % n for n in names]
            print("Dry run: would upload %s with metadata:" % os.path.basename(args.zip))
            print(json.dumps(metadata, indent=2))
            return 0

        token = os.environ.get("CF_API_TOKEN", "")
        project = os.environ.get("CF_PROJECT_ID", "").strip()
        if not token or not project:
            raise UploadError("CF_API_TOKEN and CF_PROJECT_ID must both be set")
        if not project.isdigit():
            raise UploadError("CF_PROJECT_ID must be the numeric project id, got %r" % project)
        type_id = int(os.environ.get("CF_GAME_VERSION_TYPE_ID", "").strip() or FOREVER_TYPE_ID)

        ids = resolve_versions(token, names, type_id)
        metadata["gameVersions"] = ids
        print("Game versions: %s -> ids %s" % (", ".join(names), ids))

        with open(args.zip, "rb") as f:
            data = f.read()
        body, ctype = multipart({"metadata": json.dumps(metadata)}, "file", os.path.basename(args.zip), data)
        status, resp = request("%s/projects/%s/upload-file" % (API, project), token, body,
                               {"Content-Type": ctype})
        text = resp.decode("utf-8", "replace")
        if status != 200:
            raise UploadError("upload returned %d: %s" % (status, safe(resp, token)))
        try:
            file_id = json.loads(text).get("id")
        except ValueError:
            file_id = None
        print("Uploaded %s to CurseForge project %s (file id %s)" % (os.path.basename(args.zip), project, file_id))
    except UploadError as e:
        print("error: " + str(e), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
