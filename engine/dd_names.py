"""THE DAILY DRIVE - every player name the game can accept, for the typing helper (the typeahead on /play).

The list is the union of the offline answer sources (the banded + plain history snapshots, and the weekly fantasy
history), NOT the answers of any one prompt, so the dropdown can never hint which names are right. Names only: no ids,
teams or stats. Deduped on dd.norm_name ("DJ Wonnum" and "D.J. Wonnum" are one entry) and ordered most-seen first, so
a tie in the browser's matcher falls to the better known player. Built once, then cached."""
import gzip
import json
import os
import threading

from engine import daily_drive as dd

_HERE = os.path.dirname(os.path.abspath(__file__))
_ROOT = os.path.dirname(_HERE)
_CACHE = {}
_LOCK = threading.Lock()


def _counts(root=_ROOT):
    """{display name: how many times the sources show it}."""
    seen = {}

    def add(name):
        if isinstance(name, str) and len(name.strip()) >= 3:
            name = " ".join(name.split())
            seen[name] = seen.get(name, 0) + 1

    try:
        with gzip.open(os.path.join(root, "engine", "dd_history_bands.json.gz"), "rt", encoding="utf-8") as f:
            for by_scope in json.load(f)["prompts"].values():
                for variants in by_scope.values():
                    for q in variants:
                        for r in q.get("rows", ()):
                            add(r[1])
    except Exception as e:
        print(f"[dd_names] banded snapshot unavailable: {type(e).__name__}")
    try:
        with gzip.open(os.path.join(root, "engine", "dd_history_snapshot.json.gz"), "rt", encoding="utf-8") as f:
            for by_scope in json.load(f)["prompts"].values():
                for q in by_scope.values():
                    for a in q.get("answers", ()):
                        add(a.get("name"))
    except Exception as e:
        print(f"[dd_names] plain snapshot unavailable: {type(e).__name__}")
    try:
        import pandas as pd
        path = os.path.join(root, "history_data", "skill_weekly.parquet")
        if os.path.exists(path):
            for name in pd.read_parquet(path, columns=["player_display_name"])["player_display_name"].dropna().unique():
                add(name)
    except Exception as e:
        print(f"[dd_names] weekly history unavailable: {type(e).__name__}")
    return seen


def build(root=_ROOT):
    """The deduped name list, most-seen first (ties: A-Z). Of two spellings of one name the plainer one is kept."""
    best, totals = {}, {}
    for name, n in _counts(root).items():
        k = dd.norm_name(name)
        if len(k) < 3:
            continue
        totals[k] = totals.get(k, 0) + n
        rank = (-n, name.count(".") + name.count("'"), name)
        if k not in best or rank < best[k][0]:
            best[k] = (rank, name)
    return [best[k][1] for k in sorted(best, key=lambda k: (-totals[k], best[k][1]))]


def all_names():
    if "names" not in _CACHE:
        with _LOCK:
            if "names" not in _CACHE:      # double-checked: a cold burst of requests builds the list once
                _CACHE["names"] = build()
    return _CACHE["names"]
