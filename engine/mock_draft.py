"""
Mock Draft (2027 NFL Draft, round 1)
====================================
The committed data file (mock_draft_2027.json) holds only fetched facts: each prospect's rank on public big boards,
ESPN college stats and photo, and a first-round order projected from real standings. This module has the pure logic
(consensus, draft order, validation, ADP) and the small amount of Postgres the "Lineup Lab ADP" needs.
scripts/refresh_mock_draft.py writes the data file.

Consensus = average rank across the boards that list the player.
Team needs come from a second committed file (mock_draft_needs_2027.json, built from real snap, contract and play
data: see team_needs.py) and are served with the board, never fetched per request.
Lineup Lab ADP = average pick number where PEOPLE took the player in mocks finished here (computer picks never count),
one counted mock per account per board version, shown only from MIN_DRAFTS picks.
"""

import json
import os
import re
import time
import unicodedata

DATA_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mock_draft_2027.json")
DRAFT_YEAR = 2027
ROUND_PICKS = 32
MIN_DRAFTS = 20
MIN_SOURCES = 4
BOARD_SIZE = 64
POSITIONS = ("QB", "RB", "WR", "TE", "OT", "IOL", "EDGE", "DL", "LB", "CB", "S")
PHOTO_RE = re.compile(r"^https://a\.espncdn\.com/i/headshots/college-football/players/full/(\d+)\.png$")

# ---- names -----------------------------------------------------------------------------------------------
_SCHOOL_ALIASES = {"mississippi": "ole miss", "miami (fl)": "miami", "miami (fla.)": "miami", "miami (fla)": "miami",
                   "oklahoma st.": "oklahoma state", "mississippi st.": "mississippi state",
                   "miss. state": "mississippi state", "arizona st.": "arizona state", "asu": "arizona state",
                   "cal": "california", "southern cal": "usc"}
# one player spelled differently by different boards (checked by hand against school and position)
_NAME_ALIASES = {"kelly jones": "kelley jones", "ryan williams": "ryan coleman williams",
                 "tae johnson": "brauntae johnson", "samuel omosigho": "sammy omosigho",
                 "romanas “oj” frederique": "oj frederique"}
_POS_ALIASES = {"DT": "DL", "DL1T": "DL", "DL3T": "DL", "DL5T": "DL", "NT": "DL", "DT/EDGE": "DL",
                "DE": "EDGE", "OG": "IOL", "OC": "IOL", "C": "IOL", "G": "IOL",
                "SAF": "S", "SAFETY": "S", "FS": "S", "SS": "S", "ILB": "LB", "OLB": "LB",
                "CBN": "CB", "NB": "CB", "RB/LB": "RB", "WRS": "WR"}


def name_key(name):
    n = unicodedata.normalize("NFKD", name or "").lower().replace(".", "").replace("’", "").replace("'", "")
    n = re.sub(r"\s+(jr|sr|ii|iii|iv|v)$", "", n.strip()).replace("-", " ")
    return _NAME_ALIASES.get(n, n)


def school_key(school):
    s = (school or "").lower().strip()
    return _SCHOOL_ALIASES.get(s, s)


def position_of(raw):
    p = (raw or "").upper().strip()
    p = _POS_ALIASES.get(p, p)
    return p if p in POSITIONS else None


def slug(name):
    return re.sub(r"[^a-z0-9]+", "-", name_key(name)).strip("-")


# ---- consensus -------------------------------------------------------------------------------------------
def build_consensus(sources, min_sources=MIN_SOURCES, size=BOARD_SIZE):
    """sources: [{"id": ..., "list": [[name, position, school, class?] or null, ...]}] in rank order.
    Returns the top `size` players listed by at least `min_sources` boards, by average rank."""
    players = {}
    for src in sources:
        for rank, row in enumerate(src["list"], 1):
            if not row:
                continue
            name, pos, school = row[0], row[1], row[2]
            key = (name_key(name), school_key(school))
            p = players.setdefault(key, {"ranks": {}, "names": [], "positions": [], "schools": [], "classes": []})
            p["ranks"].setdefault(src["id"], rank)
            p["names"].append(name)
            p["schools"].append(school)
            if position_of(pos):
                p["positions"].append(position_of(pos))
            if len(row) > 3 and row[3]:
                p["classes"].append((src["id"], row[3]))

    def common(values):
        return max(values, key=lambda v: (values.count(v), -values.index(v))) if values else None

    out = []
    for key, p in players.items():
        if len(p["ranks"]) < min_sources or not p["positions"]:
            continue
        name = common(p["names"])
        out.append({"id": slug(name), "name": name, "position": common(p["positions"]),
                    "school": common(p["schools"]), "class": p["classes"][0][1] if p["classes"] else None,
                    "class_source": p["classes"][0][0] if p["classes"] else None,
                    "aliases": sorted(set(p["names"]) - {name}), "ranks": p["ranks"],
                    "sources_count": len(p["ranks"]),
                    "avg_rank": round(sum(p["ranks"].values()) / len(p["ranks"]), 1)})
    out.sort(key=lambda p: (p["avg_rank"], -p["sources_count"], p["name"]))
    out = out[:size]
    for i, p in enumerate(out, 1):
        p["consensus_rank"] = i
    return out


# ---- draft order -----------------------------------------------------------------------------------------
def _pct(t):
    games = t["wins"] + t["losses"] + t["ties"]
    return (t["wins"] + 0.5 * t["ties"]) / games if games else 0.0


def record_text(t):
    return "%d-%d" % (t["wins"], t["losses"]) + ("-%d" % t["ties"] if t["ties"] else "")


def project_order(teams, trades):
    """Round 1 projected from current standings: the 18 teams outside the 14 playoff seeds pick first, then the
    playoff seeds; within each group worst record first, ties broken by the weaker schedule (the NFL's first
    tiebreaker). teams: [{abbr,name,wins,losses,ties,seed,sos}]. trades: see the data file's order.trades."""
    ranked = sorted(teams, key=lambda t: (t["seed"] <= 7, _pct(t), t["sos"], t["abbr"]))
    by_abbr = {t["abbr"]: t for t in teams}
    originals = [t["abbr"] for t in ranked]
    owner = {a: a for a in originals}
    for tr in trades:
        if "original" in tr:
            owner[tr["original"]] = tr["to"]
    for tr in trades:
        if "earlier_of" in tr:          # the receiver gets whichever of these slots comes first
            owner[min(tr["earlier_of"], key=originals.index)] = tr["to"]
    picks = []
    for i, orig in enumerate(originals, 1):
        t = by_abbr[owner[orig]]
        picks.append({"pick": i, "team": t["abbr"], "name": t["name"], "original": orig,
                      "record": record_text(t), "original_record": record_text(by_abbr[orig])})
    return picks


# ---- data file -------------------------------------------------------------------------------------------
_cache = {"mtime": None, "data": None}


def load():
    """The committed data file, re-read only when it changes on disk."""
    mtime = os.path.getmtime(DATA_PATH)
    if _cache["mtime"] != mtime:
        with open(DATA_PATH, encoding="utf-8") as f:
            _cache["data"], _cache["mtime"] = json.load(f), mtime
    return _cache["data"]


NEEDS_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mock_draft_needs_2027.json")
_needs_cache = {"mtime": None, "data": None}


def load_needs():
    """Team needs computed offline by scripts/build_team_needs.py (rule: engine/team_needs.py). None when the file is
    missing or fails validation, so the page simply shows no needs rather than wrong ones."""
    try:
        mtime = os.path.getmtime(NEEDS_PATH)
        if _needs_cache["mtime"] != mtime:
            from engine import team_needs
            with open(NEEDS_PATH, encoding="utf-8") as f:
                doc = json.load(f)
            _needs_cache["data"] = None if team_needs.validate_needs(doc, POSITIONS) else doc
            _needs_cache["mtime"] = mtime
        return _needs_cache["data"]
    except (OSError, ValueError):
        return None


def validate_data(data):
    """List of problems; empty means the file is safe to serve."""
    bad = []
    if data.get("draft_year") != DRAFT_YEAR or not re.match(r"^\d{4}-\d{2}-\d{2}$", str(data.get("updated"))):
        bad.append("draft_year/updated")
    sources = data.get("board", {}).get("sources", [])
    ids = {s.get("id") for s in sources}
    if len(sources) < 3:
        bad.append("fewer than 3 board sources")
    for s in sources:
        if not str(s.get("url", "")).startswith("https://") or not s.get("fetched") or not s.get("name"):
            bad.append("source %s is missing url/name/fetched" % s.get("id"))
    prospects = data.get("prospects", [])
    if len(prospects) < ROUND_PICKS:
        bad.append("fewer than %d prospects" % ROUND_PICKS)
    for field in ("id", "name", "espn_id", "photo"):
        values = [p.get(field) for p in prospects if p.get(field) is not None]
        if len(values) != len(set(values)):
            bad.append("duplicate %s" % field)
    for i, p in enumerate(prospects, 1):
        who = p.get("id") or "#%d" % i
        if not p.get("id") or not p.get("name") or not p.get("school"):
            bad.append("%s: id/name/school" % who)
        if p.get("position") not in POSITIONS:
            bad.append("%s: position" % who)
        if p.get("consensus_rank") != i:
            bad.append("%s: consensus_rank out of order" % who)
        ranks = p.get("ranks") or {}
        if not ranks or set(ranks) - ids or p.get("sources_count") != len(ranks):
            bad.append("%s: ranks/sources" % who)
        elif abs(p.get("avg_rank", -1) - sum(ranks.values()) / len(ranks)) > 0.051:
            bad.append("%s: avg_rank" % who)
        if p.get("photo") is not None:
            m = PHOTO_RE.match(p["photo"])
            if not m or m.group(1) != p.get("espn_id"):
                bad.append("%s: photo url" % who)
        if p.get("school_espn_id") is not None and not re.match(r"^\d{1,6}$", str(p["school_espn_id"])):
            bad.append("%s: school_espn_id" % who)
        for cat in p.get("stats") or []:
            if any(len(r["values"]) != len(cat["labels"]) for r in cat["rows"]):
                bad.append("%s: stats %s" % (who, cat.get("name")))
    by_school = {}
    for p in prospects:
        by_school.setdefault(school_key(p.get("school")), set()).add(p.get("school_espn_id"))
    if any(len(v) > 1 for v in by_school.values()):
        bad.append("one school has two school_espn_id values")
    picks = data.get("order", {}).get("picks", [])
    if [k.get("pick") for k in picks] != list(range(1, ROUND_PICKS + 1)):
        bad.append("order must have picks 1-32")
    if sorted(k.get("original") or "" for k in picks) != sorted(set(k.get("original") or "" for k in picks)):
        bad.append("order repeats an original team")
    if not data.get("order", {}).get("as_of"):
        bad.append("order as_of")
    return bad


# ---- submissions and ADP ---------------------------------------------------------------------------------
def validate_mock(data, mode, team, pick_ids, updated):
    """Check a finished round-1 mock. Returns the pick numbers the person made; raises ValueError with a plain reason."""
    if updated != data["updated"]:
        raise ValueError("The board was updated while you were drafting.")
    if mode not in ("all", "team"):
        raise ValueError("Unknown mode.")
    known = {p["id"] for p in data["prospects"]}
    if not isinstance(pick_ids, list) or len(pick_ids) != ROUND_PICKS:
        raise ValueError("A round 1 mock has exactly 32 picks.")
    if any(not isinstance(i, str) or i not in known for i in pick_ids):
        raise ValueError("Unknown player.")
    if len(set(pick_ids)) != ROUND_PICKS:
        raise ValueError("A player can only be picked once.")
    if mode == "all":
        if team:
            raise ValueError("No team applies when drafting for every team.")
        return list(range(1, ROUND_PICKS + 1))
    own = [k["pick"] for k in data["order"]["picks"] if k["team"] == team]
    if not own:
        raise ValueError("That team has no first round pick.")
    return own


def public_adp(aggregates, minimum=MIN_DRAFTS):
    """{player_id: {"adp", "drafts"}} from [(player_id, average_pick, picks_counted)], only at `minimum` or more."""
    return {pid: {"adp": round(float(avg), 1), "drafts": int(n)} for pid, avg, n in aggregates if int(n) >= minimum}


def _db():
    from engine import db      # imported on use, so the refresh script and the pure logic need no database library
    return db


def save_mock(user_id, board_updated, mode, pick_ids, own, now=None):
    """One counted mock per account per board version: a newer one replaces it. Stores no other personal data."""
    db = _db()
    with db._conn() as c:
        c.execute(
            "INSERT INTO mock_draft_results (draft_year, board_updated, user_id, mode, picks, own_picks, created_at) "
            "VALUES (%s, %s, %s, %s, %s, %s, %s) ON CONFLICT (user_id, draft_year, board_updated) DO UPDATE SET "
            "mode = EXCLUDED.mode, picks = EXCLUDED.picks, own_picks = EXCLUDED.own_picks, "
            "created_at = EXCLUDED.created_at",
            (DRAFT_YEAR, board_updated, user_id, mode, db.Jsonb(pick_ids), own, now or time.time()))
    _adp_cache["at"] = 0.0


def user_mocks(user_id):
    """A player's own saved mocks, for the account data export. Empty when the table isn't there."""
    try:
        with _db()._conn() as c:
            c.execute("SELECT draft_year, board_updated::text AS board_updated, mode, picks, own_picks, created_at "
                      "FROM mock_draft_results WHERE user_id = %s ORDER BY created_at", (user_id,))
            return [dict(r) for r in c.fetchall()]
    except Exception:
        return []


_adp_cache = {"at": 0.0, "value": None}
ADP_TTL = 60


def adp_aggregates():
    with _db()._conn() as c:
        c.execute(
            "SELECT e.player_id, AVG(e.pick) AS adp, COUNT(*) AS n FROM mock_draft_results r, "
            "jsonb_array_elements_text(r.picks) WITH ORDINALITY AS e(player_id, pick) "
            "WHERE r.draft_year = %s AND e.pick = ANY(r.own_picks) GROUP BY e.player_id", (DRAFT_YEAR,))
        return [(r["player_id"], r["adp"], r["n"]) for r in c.fetchall()]


def lineup_lab_adp():
    """(available, {id: {...}}). Never raises: no database or no table just means the number isn't available."""
    if not _db().DATABASE_URL:
        return False, {}
    if time.time() - _adp_cache["at"] < ADP_TTL:
        return _adp_cache["value"]
    try:
        value = (True, public_adp(adp_aggregates()))
    except Exception as e:
        print("[mockdraft] adp unavailable: %s" % type(e).__name__)
        value = (False, {})
    _adp_cache.update(at=time.time(), value=value)
    return value
