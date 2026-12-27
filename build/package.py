#!/usr/bin/env python3
"""Build the Marked For Death release zip, the same one the private release script builds.

The zip holds one folder, MarkedForDeath, which extracts into Interface/AddOns:

  MarkedForDeath/MarkedForDeath.toc   rewritten (below), not the one in this repo
  MarkedForDeath/...                  every file of MarkedForDeath/ as it is here
  MarkedForDeath/Libs/ICKit/...       the ICKit files its .toc marks between
                                      "# embed begin" and "# embed end"

The built .toc drops ICKit from ## Dependencies, names it first under ## OptionalDeps (so a
standalone ICKit, if installed, loads first), turns "## Group: ICKit" into
"## Group: MarkedForDeath" and lists the embedded files before the addon's own.

It refuses to write a zip on any mismatch: versions (the .toc, Core.lua's load message, the
zip name, the tag when one is given, ICKit's .toc against its Kit.lua), the interface, and
.toc against files (every listed file exists, every .lua shipped is listed, nothing ships
that the client does not load).

Standard library only.

  python3 build/package.py
  python3 build/package.py --tag v0.7.8 --out dist --changelog-out dist/changelog.md
"""

import argparse
import os
import re
import sys
import zipfile

ADDON = "MarkedForDeath"
LIBRARY = "ICKit"
INTERFACE = "16001"
# What the client loads. Anything else in the folder is a mistake to ship.
SHIPPABLE = {".lua", ".toc", ".xml", ".tga", ".blp", ".ttf", ".ogg", ".mp3"}


class BuildError(Exception):
    pass


def read_lines(path):
    """A text file's lines the way PowerShell's Get-Content gives them: BOM dropped, CRLF or
    LF, and no empty last line for a trailing newline."""
    with open(path, "rb") as f:
        data = f.read()
    text = data.decode("utf-8-sig")
    if text.endswith("\r\n"):
        text = text[:-2]
    elif text.endswith("\n"):
        text = text[:-1]
    if text == "":
        return []
    return re.split(r"\r?\n", text)


def toc_files(lines):
    """The files a .toc loads, in order: every line that is not blank and not a comment."""
    out = []
    for line in lines:
        t = line.strip()
        if t and not t.startswith("#"):
            out.append(t)
    return out


def toc_field(lines, field):
    """The first "## Field:" value, or None."""
    for line in lines:
        m = re.match(r"^##\s*" + re.escape(field) + r":\s*(.+)$", line, re.I)
        if m:
            return m.group(1).strip()
    return None


def toc_field_last(lines, field):
    """The last "## Field:" value, or None (release.ps1 reads Version and Interface this way)."""
    value = None
    for line in lines:
        m = re.match(r"^## " + re.escape(field) + r":\s*(.+)$", line, re.I)
        if m:
            value = m.group(1).strip()
    return value


def lua_version(path):
    """The `local VERSION = "..."` in a Lua file, or None."""
    if not os.path.isfile(path):
        return None
    with open(path, "r", encoding="utf-8-sig", errors="replace") as f:
        m = re.search(r'local\s+VERSION\s*=\s*"([^"]+)"', f.read())
    return m.group(1) if m else None


def embed_files(lib_dir):
    """The library files to embed: the .toc lines between "# embed begin" and "# embed end"."""
    inside = False
    files = []
    for line in read_lines(os.path.join(lib_dir, LIBRARY + ".toc")):
        t = line.strip()
        if re.match(r"^#\s*embed begin", t, re.I):
            inside = True
            continue
        if re.match(r"^#\s*embed end", t, re.I):
            inside = False
            continue
        if inside and t and not t.startswith("#"):
            files.append(t)
    if not files:
        raise BuildError(LIBRARY + ".toc marks no files to embed (# embed begin ... # embed end)")
    return files


def split_names(value):
    return [n.strip() for n in value.split(",") if n.strip()]


def same(a, b):
    return a.lower() == b.lower()


def embedded_toc(lines, embeds):
    """The addon's .toc with the library embedded, line for line as release.ps1 writes it."""
    out = []
    has_optional = any(re.match(r"^## OptionalDeps:", l, re.I) for l in lines)
    in_header = True
    for line in lines:
        m = re.match(r"^## (Dependencies|RequiredDeps):\s*(.*)$", line, re.I)
        if m:
            rest = [n for n in split_names(m.group(2)) if not same(n, LIBRARY)]
            if rest:
                out.append("## %s: %s" % (m.group(1), ", ".join(rest)))
            continue
        m = re.match(r"^## Group:\s*(.+)$", line, re.I)
        if m and same(m.group(1).strip(), LIBRARY):
            out.append("## Group: " + ADDON)
            continue
        m = re.match(r"^## OptionalDeps:\s*(.*)$", line, re.I)
        if m:
            rest = [n for n in split_names(m.group(1)) if not same(n, LIBRARY)]
            out.append("## OptionalDeps: " + ", ".join([LIBRARY] + rest))
            continue
        if in_header and not line.startswith("##"):
            in_header = False
            if not has_optional:
                out.append("## OptionalDeps: " + LIBRARY)
            out.append("")
            out.append("# %s, embedded by scripts/release.ps1; a standalone %s loads first if installed"
                       % (LIBRARY, LIBRARY))
            for f in embeds:
                out.append("Libs\\%s\\%s" % (LIBRARY, f))
        out.append(line)
    return out


def norm(rel):
    """A .toc or zip path as a lower-case, forward-slash key."""
    return rel.replace("\\", "/").lower()


def build(root, tag=None):
    """Returns (version, files) where files maps zip entry name -> bytes, after every check."""
    src = os.path.join(root, ADDON)
    lib = os.path.join(root, LIBRARY)
    for d in (src, lib):
        if not os.path.isdir(d):
            raise BuildError("no folder " + d)

    files = {}
    for dirpath, dirnames, filenames in os.walk(src):
        dirnames.sort()
        for name in sorted(filenames):
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, src).replace(os.sep, "/")
            with open(full, "rb") as f:
                files[rel] = f.read()

    embeds = embed_files(lib)
    for f in embeds:
        path = os.path.join(lib, *f.replace("\\", "/").split("/"))
        if not os.path.isfile(path):
            raise BuildError("%s.toc marks %s to embed, which is not in %s/" % (LIBRARY, f, LIBRARY))
        rel = "Libs/%s/%s" % (LIBRARY, f.replace("\\", "/"))
        if rel in files:
            raise BuildError("%s/%s already exists; the embed would overwrite it" % (ADDON, rel))
        with open(path, "rb") as fh:
            files[rel] = fh.read()

    toc_name = ADDON + ".toc"
    toc_lines = embedded_toc(read_lines(os.path.join(src, toc_name)), embeds)
    files[toc_name] = ("\n".join(toc_lines) + "\n").encode("utf-8")

    lib_toc = read_lines(os.path.join(lib, LIBRARY + ".toc"))
    lib_version = toc_field(lib_toc, "Version")
    kit_version = lua_version(os.path.join(lib, "Kit.lua"))
    if kit_version and kit_version != lib_version:
        raise BuildError("%s Kit.lua says %s, its .toc says %s" % (LIBRARY, kit_version, lib_version))

    # The .toc against the files: every listed file exists, every .lua shipped is listed,
    # nothing ships that the client does not load.
    keys = {norm(rel): rel for rel in files}
    listed = set()
    for entry in toc_files(toc_lines):
        key = norm(entry)
        listed.add(key)
        if key not in keys:
            raise BuildError("%s lists %s, which is not in the build" % (toc_name, entry))
    for rel in sorted(files):
        ext = os.path.splitext(rel)[1].lower()
        if ext == ".lua" and norm(rel) not in listed:
            raise BuildError("%s ships %s, which its .toc never loads" % (ADDON, rel))
        if ext not in SHIPPABLE:
            raise BuildError("%s ships %s; only what the client loads belongs in the zip" % (ADDON, rel))

    version = toc_field_last(toc_lines, "Version") or "dev"
    interface = toc_field_last(toc_lines, "Interface") or "?"
    core_version = lua_version(os.path.join(src, "Core.lua"))
    if core_version and core_version != version:
        raise BuildError("%s Core.lua says %s, the .toc says %s" % (ADDON, core_version, version))
    if interface != INTERFACE:
        raise BuildError("%s targets interface %s, WoW Forever is %s" % (ADDON, interface, INTERFACE))
    if not re.match(r"^\d+(\.\d+)+$", version):
        raise BuildError("%s version %r is not a release version" % (ADDON, version))
    if tag is not None and tag != "v" + version:
        raise BuildError("tag %s does not match %s %s (expected tag v%s)" % (tag, ADDON, version, version))
    return version, lib_version, files


def write_zip(path, files):
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        for rel in sorted(files):
            info = zipfile.ZipInfo(ADDON + "/" + rel, date_time=(2026, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, files[rel])


def check_zip(path):
    """Refuses a zip that is not one MarkedForDeath folder, or whose .toc names a missing file."""
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        for n in names:
            if not n.startswith(ADDON + "/"):
                raise BuildError("%s holds %s, outside the %s folder" % (os.path.basename(path), n, ADDON))
        keys = {n.lower(): n for n in names}
        toc_key = ("%s/%s.toc" % (ADDON, ADDON)).lower()
        if toc_key not in keys:
            raise BuildError("%s has no %s/%s.toc" % (os.path.basename(path), ADDON, ADDON))
        text = z.read(keys[toc_key]).decode("utf-8-sig")
        for f in toc_files(re.split(r"\r?\n", text)):
            if (ADDON + "/" + f.replace("\\", "/")).lower() not in keys:
                raise BuildError("%s: the .toc lists %s, which the zip does not hold"
                                 % (os.path.basename(path), f))
        return len(names)


def changelog_section(path, version):
    """The body of the "## <version>" section of CHANGELOG.md. Refuses a missing or empty one."""
    if not os.path.isfile(path):
        raise BuildError("no CHANGELOG.md")
    lines = read_lines(path)
    head = re.compile(r"^##\s+v?" + re.escape(version) + r"(\s|$)")
    body = None
    for line in lines:
        if body is None:
            if head.match(line):
                body = []
            continue
        if line.startswith("## "):
            break
        body.append(line)
    if body is None:
        raise BuildError("CHANGELOG.md has no '## %s' section" % version)
    text = "\n".join(body).strip()
    if not text:
        raise BuildError("CHANGELOG.md's '## %s' section is empty" % version)
    return text + "\n"


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--root", default=os.path.dirname(here), help="repo root (default: this repo)")
    ap.add_argument("--out", default="dist", help="folder for the zip (default: dist)")
    ap.add_argument("--tag", help="the release tag, which must be v<version>")
    ap.add_argument("--changelog-out", help="write the version's CHANGELOG.md section here")
    args = ap.parse_args()

    try:
        version, lib_version, files = build(args.root, args.tag)
        changelog = None
        if args.changelog_out or args.tag:
            changelog = changelog_section(os.path.join(args.root, "CHANGELOG.md"), version)
        os.makedirs(args.out, exist_ok=True)
        zip_name = "%s-%s.zip" % (ADDON, version)
        zip_path = os.path.join(args.out, zip_name)
        if os.path.exists(zip_path):
            os.remove(zip_path)
        write_zip(zip_path, files)
        count = check_zip(zip_path)
        if args.changelog_out:
            with open(args.changelog_out, "w", encoding="utf-8", newline="\n") as f:
                f.write(changelog)
    except BuildError as e:
        print("error: " + str(e), file=sys.stderr)
        return 1

    print("Built %s (%s %s, carries %s %s, %d files)" % (zip_path, ADDON, version, LIBRARY, lib_version, count))
    gh_out = os.environ.get("GITHUB_OUTPUT")
    if gh_out:
        with open(gh_out, "a", encoding="utf-8") as f:
            f.write("version=%s\nzip=%s\n" % (version, zip_path))
    return 0


if __name__ == "__main__":
    sys.exit(main())
