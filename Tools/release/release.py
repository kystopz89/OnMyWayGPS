"""Builds the add-on's zip and checks it. Uploads nothing. Standard library only.

  python Tools/release/release.py build [--tag v1.0.0]      dist/OnMyWayGPS-<version>.zip and dist/notes.md

Release notes: Tools/release/notes-<version>.md, or else that version's part of CHANGELOG.md.
"""
import argparse, os, re, sys, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ADDONS = os.environ.get("ADDONS_DIR", ROOT)     # the folder that holds the two add-on folders
DIST = os.path.join(ROOT, "dist")
FOLDERS = ("OnMyWayGPS", "OnMyWayGPS_Grid")
LICENSES = ("LICENSE", "CREDITS.md", "LICENSE-classic-db.md", "LICENSE-Lodestar.txt")
ALLOWED = (".lua", ".toc", ".xml", ".tga", ".md", ".txt")


def die(text):
    sys.exit("ERROR: " + text)


def field(toc, name):
    m = re.search(r"^## %s:\s*(.+?)\s*$" % re.escape(name), open(toc, encoding="utf-8").read(), re.M)
    return m.group(1) if m else die("no '%s' in %s" % (name, toc))


def tocs():
    return [os.path.join(ADDONS, f, f + ".toc") for f in FOLDERS]


def version():
    v = {field(t, "Version") for t in tocs()}
    if len(v) != 1:
        die("the two toc files have different versions: %s" % sorted(v))
    return v.pop()


def game_version():
    n = int(field(tocs()[0], "Interface"))
    return "%d.%d.%d" % (n // 10000, n // 100 % 100, n % 100)


def release_type(v):
    return "alpha" if "alpha" in v else "beta" if "beta" in v else "release"


def notes(v):
    own = os.path.join(ROOT, "Tools", "release", "notes-%s.md" % v)
    if os.path.exists(own):
        return open(own, encoding="utf-8").read().strip() + "\n"
    log = open(os.path.join(ADDONS, FOLDERS[0], "CHANGELOG.md"), encoding="utf-8").read()
    m = re.search(r"^## %s(?!\S).*?(?=^## |\Z)" % re.escape(v), log, re.M | re.S)
    return m.group(0).strip() + "\n" if m else die("CHANGELOG.md has no part for %s" % v)


def zip_path(v):
    return os.path.join(DIST, "OnMyWayGPS-%s.zip" % v)


def build(tag):
    v = version()
    if tag and tag != "v" + v:
        die("the tag is %s but the toc files say %s" % (tag, v))
    files = []
    for folder in FOLDERS:
        base = os.path.join(ADDONS, folder)
        for name in LICENSES:
            if not os.path.exists(os.path.join(base, name)):
                die("%s is missing from %s" % (name, folder))
        for line in open(os.path.join(base, folder + ".toc"), encoding="utf-8"):
            line = line.strip()
            if line and not line.startswith("#") and not os.path.exists(os.path.join(base, *line.split("\\"))):
                die("%s.toc lists %s, which is not there" % (folder, line))
        for d, _, names in os.walk(base):
            for n in names:
                p = os.path.join(d, n)
                if n != "LICENSE" and os.path.splitext(n)[1].lower() not in ALLOWED:
                    die("unexpected file: " + os.path.relpath(p, ADDONS))
                files.append((os.path.relpath(p, ADDONS).replace("\\", "/"), p))
    if not os.path.exists(os.path.join(ADDONS, FOLDERS[0], "VERSION_%s.txt" % v)):
        die("VERSION_%s.txt is missing" % v)
    os.makedirs(DIST, exist_ok=True)
    with zipfile.ZipFile(zip_path(v), "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name, p in sorted(files):
            info = zipfile.ZipInfo(name, (2026, 1, 1, 0, 0, 0))     # fixed date: the same files give the same zip
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            with open(p, "rb") as f:
                z.writestr(info, f.read(), compresslevel=9)
    with open(os.path.join(DIST, "notes.md"), "w", encoding="utf-8", newline="\n") as f:
        f.write(notes(v))
    print("%s: %d files, %.1f MB, %s, game version %s" % (
        os.path.basename(zip_path(v)), len(files), os.path.getsize(zip_path(v)) / 1e6, release_type(v), game_version()))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("what", choices=("build",))
    ap.add_argument("--tag")
    build(ap.parse_args().tag)
