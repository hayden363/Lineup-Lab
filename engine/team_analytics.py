"""
TEAM ANALYTICS (Stats tab -> Team Stats)
========================================
Pure functions: DataFrames in, DataFrames out, no network. engine/stats_data.py
fetches the nflverse feeds and calls build_team_table(); tests feed it small
synthetic frames.

Every number here is computed from free public nflverse data. Three things the
Stats-tab spec asked for are NOT published anywhere free (they are ESPN / PFF
tracking products), so they are explicit, labeled stand-ins, never passed off
as the real metric:

  * Pass Block Win Rate  -> `pass_pro_pct`, the share of dropbacks that did NOT
    end in a pressure (Pro Football Reference's pressure count). Different scale
    from a true win rate; comparable between teams, not to ESPN's PBWR.
  * Run Block Win Rate   -> `run_block_pctile`, the team's percentile rank in
    Adjusted Line Yards among the 32 teams (Football Outsiders' yardage weights,
    not opponent-adjusted).
  * Time-to-throw        -> real, from Next Gen Stats (attempt-weighted by QB).

An injury-adjusted strength index is deliberately not here: the positional
weights it needs are not measured anywhere free, so its numbers would be guesses.
"""

import numpy as np
import pandas as pd

NEUTRAL_WP = (0.20, 0.80)       # win probability band that counts as a neutral game script
NEUTRAL_MIN_SECONDS = 120       # ignore the last two minutes of each half
EXPLOSIVE_RUN, EXPLOSIVE_PASS = 12, 20
BLITZ_RUSHERS = 5               # five or more pass rushers = a blitz

TEAM_ALIAS = {"LAR": "LA"}      # Next Gen Stats still says LAR; play-by-play says LA


def _scrimmage(pbp):
    """Regular-season pass and run plays that have an EPA value."""
    p = pbp
    if "season_type" in p.columns:
        p = p[p["season_type"] == "REG"]
    p = p[p["play_type"].isin(["pass", "run"]) & p["epa"].notna() & p["posteam"].notna() & p["defteam"].notna()]
    return p


# ----------------------------------------------------------------------
# Efficiency splits
# ----------------------------------------------------------------------
def efficiency(pbp):
    """EPA/play (overall, dropback, rush) and success rate for each team, on
    offense and as the defense allowing them. Success = EPA > 0. Dropbacks are
    pass attempts, sacks and scrambles; rushes are designed runs."""
    p = _scrimmage(pbp)
    p = p.assign(success=(p["epa"] > 0).astype(float), is_db=(p["qb_dropback"] == 1))
    off = p.groupby("posteam").agg(plays=("epa", "size"), off_epa_play=("epa", "mean"), off_success=("success", "mean"))
    off["off_dropback_epa"] = p[p["is_db"]].groupby("posteam")["epa"].mean()
    off["off_rush_epa"] = p[~p["is_db"]].groupby("posteam")["epa"].mean()
    dfn = p.groupby("defteam").agg(def_epa_play=("epa", "mean"), def_success_allowed=("success", "mean"))
    dfn["def_dropback_epa"] = p[p["is_db"]].groupby("defteam")["epa"].mean()
    dfn["def_rush_epa"] = p[~p["is_db"]].groupby("defteam")["epa"].mean()
    out = off.join(dfn, how="outer")
    out["net_epa_play"] = out["off_epa_play"] - out["def_epa_play"]
    out.index.name = "team"
    return out


def early_down_pass_frequency(pbp):
    """Early-down (1st/2nd) dropback rate in neutral game scripts, against what
    an average team does in the same down-and-distance bucket."""
    p = _scrimmage(pbp)
    p = p[p["down"].isin([1, 2]) & p["wp"].between(*NEUTRAL_WP) & (p["half_seconds_remaining"] > NEUTRAL_MIN_SECONDS)]
    if p.empty:
        return pd.DataFrame(columns=["edpf", "edpf_expected", "edpf_over_expected", "neutral_plays"])
    p = p.assign(is_pass=(p["qb_dropback"] == 1).astype(float),
                 bucket=pd.cut(p["ydstogo"], [-1, 3, 6, 9, 100], labels=False))
    p["expected"] = p.groupby(["down", "bucket"])["is_pass"].transform("mean")
    g = p.groupby("posteam")
    out = pd.DataFrame({"edpf": g["is_pass"].mean(), "edpf_expected": g["expected"].mean(), "neutral_plays": g.size()})
    out["edpf_over_expected"] = out["edpf"] - out["edpf_expected"]
    out.index.name = "team"
    return out


# ----------------------------------------------------------------------
# Offensive line
# ----------------------------------------------------------------------
def adjusted_line_yards(yards):
    """Football Outsiders yardage weights: losses count 120%, 0-4 yards 100%,
    5-10 yards 50%, anything past 10 is ignored. Not opponent-adjusted."""
    y = np.asarray(yards, dtype=float)
    return np.where(y < 0, 1.2 * y, np.where(y <= 4, y, 4 + 0.5 * (np.minimum(y, 10) - 4)))


def _same_games(dropbacks, side, feed, total):
    """Dropbacks per team in the games `feed` covers (`total` when the feed doesn't say which games it has)."""
    if "game_id" not in feed.columns or "game_id" not in dropbacks.columns:
        return total
    return dropbacks[dropbacks["game_id"].isin(set(feed["game_id"]))].groupby(side).size()


def offensive_line(pbp, pfr_pass=None, ngs_passing=None):
    """Team-level line results: pressure and sack rate allowed, ALY, stuffed run
    rate, time-to-throw. Pressure comes from PFR when supplied; otherwise the
    sack-plus-QB-hit rate stands in and `pressure_source` says so."""
    p = _scrimmage(pbp)
    db = p[p["qb_dropback"] == 1]
    g = db.groupby("posteam")
    out = pd.DataFrame({
        "dropbacks": g.size(),
        "sack_rate_allowed": g["sack"].mean(),
        "sack_hit_rate_allowed": ((db["sack"] == 1) | (db["qb_hit"] == 1)).groupby(db["posteam"]).mean(),
    })
    out["pressure_rate_allowed"] = out["sack_hit_rate_allowed"]
    out["pressure_source"] = "sack+hit"
    if pfr_pass is not None and len(pfr_pass) and "times_pressured" in pfr_pass.columns:
        pressured = pfr_pass.groupby("team")["times_pressured"].sum()
        pfr_rate = (pressured / _same_games(db, "posteam", pfr_pass, out["dropbacks"])).where(pressured.reindex(out.index).notna())
        have = pfr_rate.reindex(out.index).notna()
        out.loc[have, "pressure_rate_allowed"] = pfr_rate.reindex(out.index)[have]
        out.loc[have, "pressure_source"] = "pfr"
    runs = p[(p["play_type"] == "run") & (p["qb_dropback"] != 1)]
    r = runs.assign(aly=adjusted_line_yards(runs["yards_gained"]), stuffed=(runs["yards_gained"] <= 0).astype(float))
    gr = r.groupby("posteam")
    out["designed_runs"] = gr.size()
    out["adjusted_line_yards"] = gr["aly"].mean()
    out["stuffed_run_rate"] = gr["stuffed"].mean()
    out["time_to_throw"] = _time_to_throw(ngs_passing).reindex(out.index)
    out["pass_pro_pct"] = 100 * (1 - out["pressure_rate_allowed"])
    out["run_block_pctile"] = 100 * out["adjusted_line_yards"].rank(pct=True)
    out.index.name = "team"
    return out


def _time_to_throw(ngs_passing):
    if ngs_passing is None or not len(ngs_passing):
        return pd.Series(dtype=float)
    d = ngs_passing
    if "week" in d.columns:
        d = d[d["week"] > 0]          # week 0 is the season total row; weekly rows already cover it
    d = d.dropna(subset=["avg_time_to_throw", "attempts"])
    w = d["attempts"]
    team = d["team_abbr"].replace(TEAM_ALIAS)
    return (d["avg_time_to_throw"] * w).groupby(team).sum() / w.groupby(team).sum()


# ----------------------------------------------------------------------
# Defense
# ----------------------------------------------------------------------
def defense_units(pbp, pfr_def=None, ftn=None):
    """Pressure generated (blitz vs no blitz), yards per pass attempt allowed,
    explosive-play rate allowed (runs >= 12, passes >= 20) and red-zone TD%
    allowed. Blitz splits need FTN charting and are sack-plus-QB-hit rates
    (hurries are not in play-by-play)."""
    p = _scrimmage(pbp)
    db = p[p["qb_dropback"] == 1]
    out = pd.DataFrame({"opp_dropbacks": db.groupby("defteam").size()})
    sackhit = ((db["sack"] == 1) | (db["qb_hit"] == 1))
    out["pressure_rate_generated"] = sackhit.groupby(db["defteam"]).mean()
    out["pressure_source"] = "sack+hit"
    if pfr_def is not None and len(pfr_def) and "def_pressures" in pfr_def.columns:
        pr = pfr_def.groupby("team")["def_pressures"].sum()
        rate = (pr / _same_games(db, "defteam", pfr_def, out["opp_dropbacks"])).reindex(out.index)
        have = rate.notna()
        out.loc[have, "pressure_rate_generated"] = rate[have]
        out.loc[have, "pressure_source"] = "pfr"
    passes = p[p["pass_attempt"] == 1]
    out["ypa_allowed"] = passes.groupby("defteam")["yards_gained"].sum() / passes.groupby("defteam").size()
    explosive = ((p["play_type"] == "run") & (p["yards_gained"] >= EXPLOSIVE_RUN)) | \
                ((p["pass_attempt"] == 1) & (p["yards_gained"] >= EXPLOSIVE_PASS))
    out["explosive_rate_allowed"] = explosive.groupby(p["defteam"]).mean()
    out["rz_td_pct_allowed"] = _red_zone_td_allowed(p)
    out["sackhit_rate_no_blitz"] = np.nan
    out["sackhit_rate_blitz"] = np.nan
    if ftn is not None and len(ftn) and {"game_id", "play_id"} <= set(db.columns):
        f = ftn.rename(columns={"nflverse_game_id": "game_id", "nflverse_play_id": "play_id"})
        j = db.merge(f[["game_id", "play_id", "n_pass_rushers"]], on=["game_id", "play_id"], how="inner")
        j = j.dropna(subset=["n_pass_rushers"])
        j["hit"] = ((j["sack"] == 1) | (j["qb_hit"] == 1)).astype(float)
        blitz = j["n_pass_rushers"] >= BLITZ_RUSHERS
        out["sackhit_rate_blitz"] = j[blitz].groupby("defteam")["hit"].mean()
        out["sackhit_rate_no_blitz"] = j[~blitz].groupby("defteam")["hit"].mean()
    out.index.name = "team"
    return out


def _red_zone_td_allowed(p):
    """Share of opponent red-zone drive trips (a play snapped inside the 20)
    that ended in an offensive touchdown, by defense."""
    rz = p[p["yardline_100"] <= 20]
    if rz.empty:
        return pd.Series(dtype=float)
    rz = rz.assign(td=((rz["touchdown"] == 1) & (rz["td_team"] == rz["posteam"])).astype(float))
    trips = rz.groupby(["game_id", "drive", "defteam"])["td"].max().reset_index()
    return trips.groupby("defteam")["td"].mean()


# ----------------------------------------------------------------------
# Assembly
# ----------------------------------------------------------------------
def team_records(schedule):
    """W-L-T from completed regular-season games."""
    s = schedule
    if "game_type" in s.columns:
        s = s[s["game_type"] == "REG"]
    s = s.dropna(subset=["home_score", "away_score"])
    rec = {}
    for r in s.itertuples():
        for team, mine, theirs in ((r.home_team, r.home_score, r.away_score), (r.away_team, r.away_score, r.home_score)):
            w, l, t = rec.get(team, (0, 0, 0))
            rec[team] = (w + (mine > theirs), l + (mine < theirs), t + (mine == theirs))
    return pd.DataFrame.from_dict(rec, orient="index", columns=["wins", "losses", "ties"])


def build_team_table(pbp, pfr_pass=None, pfr_def=None, ngs_passing=None, ftn=None, schedule=None):
    """One row per team with every Team Stats metric (see module docstring for
    which are proxies)."""
    t = efficiency(pbp)
    for part in (early_down_pass_frequency(pbp), offensive_line(pbp, pfr_pass, ngs_passing),
                 defense_units(pbp, pfr_def, ftn).rename(columns={"pressure_source": "pressure_gen_source"})):
        t = t.join(part, how="left")
    if schedule is not None and len(schedule):
        t = t.join(team_records(schedule), how="left")
    return t
