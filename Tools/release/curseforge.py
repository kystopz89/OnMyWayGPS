"""Uploads the zip that release.py built to CurseForge. Run by .github/workflows/release.yml; needs curl.
The key comes from the environment variable CF_API_KEY and is never printed.

  python Tools/release/curseforge.py check      asks CurseForge for the game version; uploads nothing
  python Tools/release/curseforge.py upload     uploads dist/OnMyWayGPS-<version>.zip
"""
import json, os, subprocess, sys, tempfile
from release import die, game_version, notes, release_type, version, zip_path

PROJECT = "1898952"                             # the CurseForge project id
BY_HAND = ("1.0.0",)                            # already on CurseForge, uploaded by hand: never again
OPTIONAL = ("openmap", "questie")                # optional dependencies, by the name in their page address
SITE = "https://wow.curseforge.com"
FOREVER = 88568                                 # CurseForge's game version type for WoW Forever (from BigWigs packager v2.7.0)


def curl(args):
    """The key goes in through stdin, so it is in no command line and no log."""
    key = os.environ.get("CF_API_KEY", "").strip()
    if not key:
        die("CF_API_KEY is not set")
    r = subprocess.run(["curl", "-sS", "--config", "-", "-w", "\n%{http_code}"] + args,
                       input='header = "x-api-token: %s"\n' % key, capture_output=True, text=True, encoding="utf-8")
    if r.returncode:
        die("curl: " + r.stderr.strip())
    body, _, code = r.stdout.rpartition("\n")
    return code, body


def game_version_id():
    want = game_version()
    code, body = curl(["--retry", "3", SITE + "/api/game/versions"])
    if code != "200":
        die("CurseForge answered %s to the game version question; is the key right?" % code)
    ids = [g["id"] for g in json.loads(body) if g["gameVersionTypeID"] == FOREVER and g["name"] == want]
    if not ids:
        die("CurseForge has no WoW Forever version %s" % want)
    print("CurseForge: WoW Forever %s is game version %d" % (want, ids[0]))
    return ids[0]


def upload():
    v = version()
    if v in BY_HAND:
        die("%s was already uploaded to CurseForge by hand" % v)
    if not os.path.exists(zip_path(v)):
        die("build the zip first")
    meta = {"displayName": "OnMyWay GPS " + v, "gameVersions": [game_version_id()], "releaseType": release_type(v),
            "changelog": notes(v), "changelogType": "markdown",
            "relations": {"projects": [{"slug": n, "type": "optionalDependency"} for n in OPTIONAL]}}
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "metadata.json")
        with open(p, "w", encoding="utf-8") as f:
            json.dump(meta, f)
        # (no --retry here: a second try could upload the file twice)
        code, body = curl(["-F", "metadata=<" + p, "-F", "file=@" + zip_path(v),
                           "%s/api/projects/%s/upload-file" % (SITE, PROJECT)])
    if code != "200":
        die("CurseForge answered %s: %s" % (code, body[:500]))
    print("Uploaded to CurseForge: " + body[:200])


if __name__ == "__main__":
    if sys.argv[1:] == ["check"]:
        game_version_id()
    elif sys.argv[1:] == ["upload"]:
        upload()
    else:
        sys.exit(__doc__)
