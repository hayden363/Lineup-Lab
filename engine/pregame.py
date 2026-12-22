"""
PRE-GAME PROJECTIONS, FROZEN AT KICKOFF
========================================
My Team's projection is computed live from today's data. Once a game starts that number can move with what happens in
it (an injury tag, a new stat line), and after the game it is replaced by the real score. To compare a player with what
we said BEFORE kickoff, the last value computed while his game had not started is kept here and never written again.

Kept in memory, in data_cache/pregame_proj/ and (with DATABASE_URL set) in the pregame_projections table, so it
survives a redeploy. The database copy is written in batches by flush(), and refuses a value computed at or after the
kickoff stored with the row. Until the migration is applied, or while the database is unreachable, memory and disk
carry on alone. A player nobody computed before his kickoff (see engine/pregame_capture.py) has no stored value, and
the app then shows none: nothing is ever filled in afterwards.
"""
import json
import os
import threading
import time

from . import data, db
from .flight import FLIGHT

DIR = os.path.join(data.CACHE_DIR, "pregame_proj")
_LOCK = threading.Lock()
_MEM = {}       # path -> {player_id: points}
MAX_STORES = 300            # one per (week, scoring, league); dropped ones are read back from disk or the database
MAX_PENDING = 20000         # rows waiting for the database
DB_RETRY_SECONDS = 600      # after a failed database call (most likely the migration is not applied yet)
_PENDING = {}               # (store_key, player_id) -> (points, recorded_at, kickoff_at)
_DB_LOADED = set()          # store keys whose database rows are already merged into _MEM
_db_retry_at = 0.0
_MEMORY_ONLY = set()        # store keys never written to disk or the database (the sample league's)


def keep_in_memory(key):
    """Projections under this key belong to nobody's league: keep them in this process only."""
    _MEMORY_ONLY.add(key)


def _path(key):
    return os.path.join(DIR, f"{key}.json")


def _load(path):
    if path not in _MEM:
        if len(_MEM) >= MAX_STORES:
            _MEM.clear()
            _DB_LOADED.clear()
        try:
            with open(path) as fh:
                _MEM[path] = json.load(fh)
        except (OSError, ValueError):
            _MEM[path] = {}
    return _MEM[path]


def _db_usable():
    return bool(db.DATABASE_URL) and time.time() >= _db_retry_at


def _db_failed(e):
    global _db_retry_at
    _db_retry_at = time.time() + DB_RETRY_SECONDS
    print(f"[pregame] database unavailable, keeping projections locally: {type(e).__name__}")


def _merge_from_db(key):
    """Read one store's rows from the database, once per process (one reader at a time)."""
    path = _path(key)
    if key in _MEMORY_ONLY or path in _DB_LOADED or not _db_usable():
        return
    with FLIGHT.hold(("pregame", key)):
        if path in _DB_LOADED or not _db_usable():
            return
        try:
            rows = db.load_pregame_projections(key)
        except Exception as e:
            _db_failed(e)
            return
        with _LOCK:
            store = _load(path)
            for pid, points in rows.items():
                if (key, pid) not in _PENDING:          # a newer pre-kickoff value of ours is still on its way
                    store[pid] = points
            _DB_LOADED.add(path)


def lookup(key, player_id):
    _merge_from_db(key)
    with _LOCK:
        return _load(_path(key)).get(str(player_id))


def record(key, player_id, points, kickoff_at=None, now=None):
    """Remember `points` as the latest pre-kickoff projection. The caller only calls this before kickoff; `kickoff_at`
    (epoch seconds) goes with the database row so a later write can never replace it."""
    _merge_from_db(key)
    path, pid = _path(key), str(player_id)
    with _LOCK:
        store = _load(path)
        if store.get(pid) == points:
            return
        store[pid] = points
        if key in _MEMORY_ONLY:
            return
        if db.DATABASE_URL and kickoff_at and len(_PENDING) < MAX_PENDING:
            _PENDING[(key, pid)] = (float(points), float(now if now is not None else time.time()), float(kickoff_at))
        try:
            os.makedirs(DIR, exist_ok=True)
            tmp = f"{path}.tmp"
            with open(tmp, "w") as fh:
                json.dump(store, fh)
            os.replace(tmp, path)
        except (OSError, TypeError, ValueError) as e:
            print(f"[pregame] could not save: {type(e).__name__}")


def flush():
    """Write every pre-kickoff projection recorded since the last flush to the database, in one batch. Never raises."""
    if not _db_usable():
        return
    with _LOCK:
        if not _PENDING:
            return
        batch = dict(_PENDING)
        _PENDING.clear()
    try:
        db.save_pregame_projections([(key, pid, *values) for (key, pid), values in batch.items()])
    except Exception as e:
        _db_failed(e)
        with _LOCK:                                      # try again later; anything recorded meanwhile is newer
            for k, v in batch.items():
                _PENDING.setdefault(k, v)


def reset():
    """Forget everything held in memory (tests, and a simulated restart)."""
    global _db_retry_at
    with _LOCK:
        _MEM.clear()
        _DB_LOADED.clear()
        _PENDING.clear()
        _db_retry_at = 0.0
