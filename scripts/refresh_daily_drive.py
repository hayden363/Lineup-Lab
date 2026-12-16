"""Rebuild The Daily Drive's history facts (engine/dd_history_bands.json.gz). Run it once a week during the season,
after Tuesday's stats are in, from the repo root:

    python scripts/refresh_daily_drive.py

It builds into a temporary file, keeps the current file if the new one has shrunk or gone back a season, then runs the
Daily Drive tests. It does not commit or deploy: look at `git diff --stat`, commit, and deploy to make it live.
This is not on the server's scheduler on purpose: the build needs about 200 MB of extra memory, too much for the
running app, and Render's disk would forget the result at the next deploy.
"""
import gzip
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

KEEP_SHARE = 0.95      # weekly stats only add to these lists, so losing 1 in 20 means a source file is broken
TESTS = ("test_daily_drive", "test_daily_drive_mix", "test_daily_drive_variety", "test_daily_drive_history_pool",
         "test_daily_drive_pool", "test_daily_drive_classics", "test_daily_drive_ui", "test_dd_fresh", "test_dd_upgrade",
         "test_dd_nicknames", "test_dd_vault", "test_dd_share", "test_dd_title", "test_dd_stadium")


def sizes(body):
    variants = [q for by_scope in body["prompts"].values() for qs in by_scope.values() for q in qs]
    return {"questions": len(body["prompts"]), "versions": len(variants), "answers": sum(len(q["rows"]) for q in variants)}


def problems(old, new):
    """Reasons the new snapshot must not replace the old one (empty when it may)."""
    out = []
    if new["last"] < old["last"]:
        out.append(f"it only runs through {new['last']}, the current file through {old['last']}")
    a, b = sizes(old), sizes(new)
    if new["last"] == old["last"]:           # a new season starts with fewer of this year's facts
        out += [f"{k} fell from {a[k]} to {b[k]}" for k in a if b[k] < a[k] * KEEP_SHARE]
    return out


def read(path):
    with gzip.open(path, "rt", encoding="utf-8") as f:
        return json.load(f)


def main():
    os.environ.pop("DATABASE_URL", None)                 # never touches the accounts database
    from engine import daily_drive_history_snapshot as snap
    tmp = snap.PATH_BANDED + ".new"
    try:
        snap.build_banded(path=tmp)
        old, new = read(snap.PATH_BANDED), read(tmp)
        bad = problems(old, new)
        if bad:
            print("Kept the current file. The new one looks wrong: " + "; ".join(bad))
            return 1
        os.replace(tmp, snap.PATH_BANDED)
    finally:
        if os.path.exists(tmp):
            os.remove(tmp)
    print(f"Built {new['built']} (was {old['built']}): {sizes(new)}")
    return subprocess.call([sys.executable, "-W", "ignore", "-m", "unittest"] + [f"tests.{t}" for t in TESTS], cwd=ROOT)


if __name__ == "__main__":
    sys.exit(main())
