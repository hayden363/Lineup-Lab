"""
STATS API (Stats tab): GET /api/v1/stats/teams | players | awards
=================================================================
Thin layer over engine/stats_data.py. The Pydantic models below are the contract
the front end (static/stats.js) reads; the team model is generated from
TEAM_FIELDS so the list of fields exists in exactly one place.

Public, read-only, same answer for everyone. server.py adds a rate limit and
the public cache header.
"""

import math
from typing import Dict, List, Optional

from fastapi import APIRouter, HTTPException, Query
from pydantic import BaseModel, create_model

from engine import awards_engine, player_analytics, stats_data

router = APIRouter(prefix="/api/v1/stats", tags=["stats"])

TEAM_TEXT = ["team", "name", "nick", "conf", "division", "color", "logo"]
TEAM_FIELDS = [
    "wins", "losses", "ties",
    "off_epa_play", "off_dropback_epa", "off_rush_epa", "off_success",
    "def_epa_play", "def_dropback_epa", "def_rush_epa", "def_success_allowed", "net_epa_play",
    "edpf", "edpf_expected", "edpf_over_expected",
    "pressure_rate_allowed", "sack_rate_allowed", "time_to_throw", "adjusted_line_yards", "stuffed_run_rate",
    "pass_pro_pct", "run_block_pctile",
    "pressure_rate_generated", "ypa_allowed", "explosive_rate_allowed", "rz_td_pct_allowed",
]
_TEAM_RENAME = {"team_name": "name", "team_nick": "nick", "team_conf": "conf", "team_division": "division",
                "team_color": "color", "team_logo_espn": "logo"}

TeamRow = create_model(
    "TeamRow",
    **{k: (Optional[str], None) for k in TEAM_TEXT if k != "team"},
    team=(str, ...),
    **{k: (Optional[float], None) for k in TEAM_FIELDS},
)


class TeamsResponse(BaseModel):
    season: int
    through_week: int
    teams: List[TeamRow]
    omitted: List[str] = []
    assumptions: Dict[str, object]


class ColumnSpec(BaseModel):
    key: str
    label: str
    view: str
    fmt: str
    proxy: bool = False
    tip: str = ""


class PlayerRow(BaseModel):
    id: str
    name: Optional[str] = None
    team: Optional[str] = None
    position: Optional[str] = None
    headshot: Optional[str] = None
    games: Optional[int] = None
    snap_pct: Optional[float] = None
    values: Dict[str, Optional[float]]


class PlayersResponse(BaseModel):
    season: int
    through_week: int
    position: str
    sort_by: str
    min_snaps: float
    columns: List[ColumnSpec]
    players: List[PlayerRow]
    total: int
    proxies: Dict[str, str]
    omitted: List[str] = []


class AwardCandidate(BaseModel):
    rank: int
    id: str
    name: Optional[str] = None
    team: Optional[str] = None
    position: Optional[str] = None
    headshot: Optional[str] = None
    probability: float
    prev_probability: float
    delta: float
    one_in: Optional[int] = None
    score: float
    z: Dict[str, float]
    stats: Dict[str, Optional[float]]
    case_for: List[str]
    case_against: List[str]
    benchmark: Optional[Dict[str, object]] = None


class AwardRace(BaseModel):
    name: str
    candidates: List[AwardCandidate]
    pool: int = 0
    labels: Dict[str, str] = {}
    note: Optional[str] = None


class AwardsResponse(BaseModel):
    season: int
    through_week: int
    awards: Dict[str, AwardRace]
    method: Dict[str, object]


def _num(v):
    """A JSON-safe float: NaN, inf and missing all become None."""
    if v is None:
        return None
    try:
        f = float(v)
    except (TypeError, ValueError):
        return None
    return None if math.isnan(f) or math.isinf(f) else f


def _text(v):
    return None if v is None or (isinstance(v, float) and math.isnan(v)) else str(v)


def _unavailable(what, exc):
    print(f"[stats] {what} failed: {type(exc).__name__}: {exc}")
    raise HTTPException(503, "Stats are warming up. Try again in a minute.")


# ----------------------------------------------------------------------
@router.get("/teams", response_model=TeamsResponse)
def teams():
    """All 32 teams: EPA splits, line and defense units."""
    try:
        r = stats_data.team_table()
    except Exception as e:
        _unavailable("teams", e)
    df = r["teams"].rename(columns=_TEAM_RENAME)
    rows = []
    for tm, row in df.iterrows():
        d = {"team": tm}
        d.update({k: _text(row.get(k)) for k in TEAM_TEXT if k != "team"})
        d.update({k: _num(row.get(k)) for k in TEAM_FIELDS})
        rows.append(d)
    rows.sort(key=lambda x: (x["net_epa_play"] is None, -(x["net_epa_play"] or 0)))
    return {
        "season": r["season"], "through_week": r["through_week"], "teams": rows, "omitted": r.get("omitted", []),
        "assumptions": {
            "sources": r["sources"],
            "proxies": {"pass_pro_pct": "100 x (1 - pressure rate allowed), pressures counted by Pro Football Reference. Not ESPN's pass-block win rate, which is not published free.",
                        "run_block_pctile": "Percentile of Adjusted Line Yards among the 32 teams. Not a run-block win rate (not published free); not opponent-adjusted.",
                        "pressure_rate_generated": "Pro Football Reference pressures per opponent dropback."},
        },
    }


# ----------------------------------------------------------------------
@router.get("/players", response_model=PlayersResponse)
def players(position: str = Query("ALL", description="ALL, QB, RB, WR, TE or K"),
            sort_by: Optional[str] = Query(None, description="a metric key from the returned columns"),
            min_snaps: float = Query(0, ge=0, le=100, description="minimum offensive snap share, 0-100 (kickers exempt)"),
            limit: int = Query(50, ge=1, le=300)):
    """Position leaderboards: box-score totals and Lineup Lab advanced metrics."""
    pos = position.upper()
    if pos not in player_analytics.COLUMNS:
        raise HTTPException(400, f"position must be one of {', '.join(player_analytics.COLUMNS)}")
    cols = player_analytics.COLUMNS[pos]
    default_sort = next((c["key"] for c in cols if c["view"] == "advanced"), cols[0]["key"])
    sort_key = sort_by or default_sort
    try:
        r = stats_data.player_tables()
    except Exception as e:
        _unavailable("players", e)
    if not any(len(t) and t["snap_pct"].notna().any() for t in r["tables"].values() if "snap_pct" in t.columns):
        min_snaps = 0                      # no snap counts: a snap filter would empty the board
    try:
        board = player_analytics.leaderboard(r["tables"], pos, sort_key, min_snaps, limit=10_000)
    except ValueError as e:
        raise HTTPException(400, str(e))
    total = len(board)
    # A metric whose feed is missing or behind has no values at all: leave its column off.
    table = r["tables"].get(pos)
    if pos == "ALL":
        table = player_analytics.all_skill_table(r["tables"])
    if table is not None and len(table):
        cols = [c for c in cols if c["key"] not in table.columns or table[c["key"]].notna().any()]
    out = []
    for pid, row in board.head(limit).iterrows():
        out.append({"id": str(pid), "name": _text(row.get("name")), "team": _text(row.get("team")), "position": _text(row.get("position")),
                    "headshot": _text(row.get("headshot_url")), "games": int(row["games"]) if _num(row.get("games")) is not None else None,
                    "snap_pct": _num(row.get("snap_pct")), "values": {c["key"]: _num(row.get(c["key"])) for c in cols}})
    return {"season": r["season"], "through_week": r["through_week"], "position": pos, "sort_by": sort_key, "min_snaps": min_snaps,
            "columns": cols, "players": out, "total": total, "proxies": r["proxies"],
            "omitted": r.get("omitted", [])}


# ----------------------------------------------------------------------
@router.get("/awards", response_model=AwardsResponse)
def awards(award: Optional[str] = Query(None, description="MVP, OPOY, DPOY, OROY, DROY, CPOY or COTY; omit for all seven")):
    """Award races: ranked candidates with model win share, week-over-week movement and the case for and against."""
    code = award.upper() if award else None
    if code and code not in awardsengine_codes():
        raise HTTPException(400, f"award must be one of {', '.join(awardsengine_codes())}")
    try:
        r = stats_data.awards_races()
    except Exception as e:
        _unavailable("awards", e)
    races = {code: r["awards"][code]} if code else r["awards"]
    return {"season": r["season"], "through_week": r["through_week"], "awards": races, "method": r["method"]}


def awardsengine_codes():
    return awards_engine.AWARDS
