"""
PRE-GAME PROJECTIONS, FROZEN AT KICKOFF
========================================
My Team's projection is computed live from today's data. Once a game starts that number can move with what happens in
it (an injury tag, a new stat line), and after the game it is replaced by the real score. To compare a player with what
we said BEFORE kickoff, the last value computed while his game had not started is kept here and never written again.

Kept in memory and in data_cache/pregame_proj/, so it survives a process restart but not a fresh deploy (the disk
resets). A player nobody looked up before his kickoff has no stored value, and the app then shows none.
"""
import json
import os
import threading

from . import data

DIR = os.path.join(data.CACHE_DIR, "pregame_proj")
_LOCK = threading.Lock()
_MEM = {}       # path -> {player_id: points}


def _path(key):
    return os.path.join(DIR, f"{key}.json")


def _load(path):
    if path not in _MEM:
        try:
            with open(path) as fh:
                _MEM[path] = json.load(fh)
        except (OSError, ValueError):
            _MEM[path] = {}
    return _MEM[path]


def lookup(key, player_id):
    with _LOCK:
        return _load(_path(key)).get(str(player_id))


def record(key, player_id, points):
    """Remember `points` as the latest pre-kickoff projection. The caller only calls this before kickoff."""
    path = _path(key)
    with _LOCK:
        store = _load(path)
        if store.get(str(player_id)) == points:
            return
        store[str(player_id)] = points
        try:
            os.makedirs(DIR, exist_ok=True)
            tmp = f"{path}.tmp"
            with open(tmp, "w") as fh:
                json.dump(store, fh)
            os.replace(tmp, path)
        except (OSError, TypeError, ValueError) as e:
            print(f"[pregame] could not save: {type(e).__name__}")
