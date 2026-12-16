"""
STATS DATA (Stats tab)
======================
Fetches the nflverse feeds the Stats tab needs and hands them to the pure
engines (team_analytics, player_analytics, awards_engine). Same rules as
engine/data.py: free nflverse data only, parquet column pushdown so a fetch
never materializes columns we do not use, disk cache with the shared TTL.

The play-by-play frame is the big one. It is read, turned into small summary
tables, and then dropped from the in-memory cache: the summaries are kept for
STATS_TTL, the raw plays are not, because this app has already run a 512MB host
out of memory on a single play-by-play fetch (see the comment in
engine/data.load_pbp).
"""

import hashlib
import threading
import time

import pandas as pd

from engine import data as data_layer

_RELEASE = "https://github.com/nflverse/nflverse-data/releases/download"
STATS_TTL = 30 * 60

# Every play-by-play column the Stats tab reads; the three engines share one fetch.
STATS_PBP_COLUMNS = [
    "season_type", "game_id", "play_id", "week", "drive", "posteam", "defteam", "play_type",
    "epa", "wp", "yards_gained", "down", "ydstogo", "half_seconds_remaining", "yardline_100",
    "qb_dropback", "pass_attempt", "rush_attempt", "sack", "qb_hit", "qb_scramble", "complete_pass",
    "touchdown", "td_team", "pass_touchdown", "rush_touchdown", "interception",
    "air_yards", "yards_after_catch", "cpoe", "first_down_pass", "first_down_rush",
    "passer_player_id", "receiver_player_id", "rusher_player_id",
    "kicker_player_id", "field_goal_attempt", "field_goal_result", "kick_distance",
    "extra_point_attempt", "extra_point_result",
]
# The cache key carries a fingerprint of the column list, so adding a column can never
# be served from an older cached file that lacks it.
_PBP_KIND = "stats_pbp_" + hashlib.md5(",".join(STATS_PBP_COLUMNS).encode()).hexdigest()[:8]


def _release(tag, name, columns=None):
    return pd.read_parquet(f"{_RELEASE}/{tag}/{name}.parquet", columns=columns)


def load_stats_pbp(season, force=False):
    def fetch():
        df = _release("pbp", f"play_by_play_{season}", STATS_PBP_COLUMNS)
        print(f"[stats] fetched play-by-play {season}: {len(df)} rows")
        return df
    return data_layer._disk_cached(_PBP_KIND, season, fetch, force=force)


def drop_stats_pbp(season):
    """Release the raw plays from the in-process cache (the disk copy stays)."""
    data_layer._MEM.pop((_PBP_KIND, season), None)


def load_pfr_adv(kind, season, force=False):
    """Pro Football Reference weekly advanced stats: kind in pass | def | rec | rush."""
    def fetch():
        df = _release("pfr_advstats", f"advstats_week_{kind}_{season}")
        print(f"[stats] fetched PFR {kind} {season}: {len(df)} rows")
        return df
    return data_layer._disk_cached(f"pfr_{kind}", season, fetch, force=force)


def load_team_desc(force=False):
    def fetch():
        import nfl_data_py as nfl
        df = nfl.import_team_desc()
        return df[["team_abbr", "team_name", "team_nick", "team_conf", "team_division",
                   "team_color", "team_color2", "team_logo_espn"]]
    return data_layer._disk_cached("team_desc", "live", fetch, force=force)


def _optional(fn, *args):
    """A feed that may be unpublished or unreachable must not take the tab down."""
    try:
        return fn(*args)
    except Exception as e:
        print(f"[stats] optional feed skipped ({fn.__name__}): {type(e).__name__}: {e}")
        return None


_LOCK = threading.Lock()
_TABLES = {}


def _current(df, through, lag=1):
    """`df` when it runs to within `lag` weeks of the play-by-play, else None: a feed that has fallen behind is
    left off the screen rather than shown under this week's heading."""
    if df is None or not len(df) or "week" not in df.columns:
        return None
    return df if int(df["week"].max()) >= through - lag else None


def _through(pbp):
    return int(pbp.loc[pbp["season_type"] == "REG", "week"].max())


def team_table(season=None, force=False):
    """The Team Stats table. Returns {"season", "through_week", "teams": DataFrame, "omitted": [str], "sources"}."""
    from engine import team_analytics as T
    season = season or data_layer.resolve_season()
    with _LOCK:
        hit = _TABLES.get(("team", season))
        if hit and not force and time.time() - hit["at"] < STATS_TTL:
            return hit["value"]
        pbp = load_stats_pbp(season, force=force)
        try:
            through = _through(pbp)
            pfr_pass = _current(_optional(load_pfr_adv, "pass", season), through)
            pfr_def = _current(_optional(load_pfr_adv, "def", season), through)
            ngs = _current(_optional(data_layer.load_ngs, "passing", season), through)
            sched = _optional(data_layer.load_schedule, season)
            teams = T.build_team_table(pbp, pfr_pass, pfr_def, ngs, None, sched)
        finally:
            drop_stats_pbp(season)
        omitted = []
        # Without Pro Football Reference the engine falls back to sacks + QB hits, which is not pressure.
        if pfr_pass is None:
            teams[["pressure_rate_allowed", "pass_pro_pct"]] = float("nan")
            omitted.append("Pressure allowed")
        if pfr_def is None:
            teams["pressure_rate_generated"] = float("nan")
            omitted.append("Pressure generated")
        if ngs is None:
            omitted.append("Time to throw")
        desc = _optional(load_team_desc)
        if desc is not None:
            teams = teams.join(desc.set_index("team_abbr"), how="left")
        value = {"season": season, "through_week": through, "teams": teams, "omitted": omitted,
                 "sources": {"pressure": "Pro Football Reference"}}
        _TABLES[("team", season)] = {"at": time.time(), "value": value}
        return value


def player_tables(season=None, force=False):
    """{position: DataFrame} for QB/RB/WR/TE/K plus the season and week they run through."""
    from engine import player_analytics as PA
    season = season or data_layer.resolve_season()
    with _LOCK:
        hit = _TABLES.get(("player", season))
        if hit and not force and time.time() - hit["at"] < STATS_TTL:
            return hit["value"]
        pbp = load_stats_pbp(season, force=force)
        try:
            through = _through(pbp)
            weekly = data_layer.load_weekly(season)
            snaps = _current(_optional(data_layer.load_snap_counts, season), through)
            xwalk = _optional(data_layer.load_pfr_crosswalk)
            ngs_rush = _current(_optional(data_layer.load_ngs, "rushing", season), through)
            pfr_pass = _current(_optional(load_pfr_adv, "pass", season), through)
            tables = PA.build_player_tables(pbp, weekly, snaps, xwalk, ngs_rush, pfr_pass)
        finally:
            drop_stats_pbp(season)
        omitted = []
        if snaps is None or xwalk is None:
            omitted.append("Snap share and per-pass-snap rates")
        elif _current(snaps, through, lag=0) is None:
            # Yards through this week over snaps through last week would read high.
            for pos in ("WR", "TE"):
                tables[pos][["yprr", "first_downs_per_route"]] = float("nan")
            omitted.append("Per-pass-snap rates (snap counts are a week behind)")
        if ngs_rush is None:
            omitted.append("Rush yards over expected")
        if pfr_pass is None:
            omitted.append("Pressure-to-sack rate")
        value = {"season": season, "through_week": through, "tables": tables, "proxies": PA.PROXIES, "omitted": omitted}
        _TABLES[("player", season)] = {"at": time.time(), "value": value}
        return value


def load_players_master(force=False):
    def fetch():
        # Not nfl_data_py.import_players(): it reads the 140 MB parquet, which peaked about 500 MB above the app's
        # own use on a 512 MB server. The same release's CSV, two columns only, is under 3 MB to fetch.
        df = pd.read_csv(f"{_RELEASE}/players/players.csv.gz", usecols=["gsis_id", "rookie_season"])
        return df.dropna(subset=["gsis_id"])
    return data_layer._disk_cached("players_master", "live", fetch, force=force)


def _net_epa_by_week(pbp, through):
    """{through_week: Series(team -> net EPA/play)} for the weeks asked for."""
    from engine import team_analytics as T
    out = {}
    for wk in through:
        sub = pbp[pbp["week"] <= wk]
        out[wk] = T.efficiency(sub)["net_epa_play"] if len(sub) else pd.Series(dtype=float)
    return out


def awards_races(season=None, force=False):
    """All seven award races, this week and a week earlier (for movement).
    Returns {"season", "through_week", "awards": {code: {"name", "candidates", ...}}}."""
    from engine import awards_engine as AW
    season = season or data_layer.resolve_season()
    with _LOCK:
        hit = _TABLES.get(("awards", season))
        if hit and not force and time.time() - hit["at"] < STATS_TTL:
            return hit["value"]
        weekly = data_layer.load_weekly(season)
        sched = data_layer.load_schedule(season)
        reg = weekly[weekly["season_type"] == "REG"] if "season_type" in weekly.columns else weekly
        through = int(reg["week"].max())
        prev = through - 1
        prior_weekly = _optional(data_layer.load_weekly, season - 1)
        prior_sched = _optional(data_layer.load_schedule, season - 1)
        master = _optional(load_players_master)
        rookies = set(master.loc[master["rookie_season"] == season, "gsis_id"]) if master is not None else None
        pbp = load_stats_pbp(season)
        try:
            net = _net_epa_by_week(pbp, [through, prev])
        finally:
            drop_stats_pbp(season)
        res_now, res_prev = AW.team_results(sched, through), AW.team_results(sched, prev)
        prior_res = AW.team_results(prior_sched, 99) if prior_sched is not None else None
        bench = _benchmarks()

        def both(builder):
            return builder(through, res_now, net[through]), (builder(prev, res_prev, net[prev]) if prev >= 1 else None)

        awards = {}
        for code in AW.AWARDS:
            if code in ("OROY", "DROY") and rookies is None:
                awards[code] = {"name": AW.AWARD_NAMES[code], "candidates": [], "note": "Rookie list unavailable right now."}
                continue
            now, before = both(lambda wk, res, n, code=code: AW.population_for(
                code, weekly, wk, res, n, rookies=rookies, prior_weekly=prior_weekly, prior_results=prior_res))
            awards[code] = {"name": AW.AWARD_NAMES[code], "candidates": AW.race(now, through, before, prev, top_n=5, benchmark=bench.get(code)),
                            "pool": int(min(len(now), AW.POOL_SIZE)), "labels": AW.STAT_LABELS[code]}
        value = {"season": season, "through_week": through, "awards": awards,
                 "method": {"weights": AW.WEIGHTS, "base_temperature": AW.BASE_TEMPERATURE, "calibrated": False,
                            "defense_point_weights": AW.DEF_POINTS}}
        _TABLES[("awards", season)] = {"at": time.time(), "value": value}
        return value


def _benchmarks():
    """Historical winner benchmarks, if engine/award_benchmarks.json exists."""
    import json
    import os
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "award_benchmarks.json")
    try:
        with open(path) as fh:
            return json.load(fh).get("awards", {})
    except (OSError, ValueError):
        return {}
