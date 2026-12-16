"""
PLAYER ANALYTICS (Stats tab -> Player Stats)
============================================
Skill positions only (QB, RB, WR, TE, K); offensive line and team defense live
in engine/team_analytics.py. Pure functions: DataFrames in, DataFrames out.

What is real and what is a stand-in (every stand-in is flagged in PROXIES and
shown with an asterisk on the screen):

  real      EPA/dropback, CPOE, air yards/att, red-zone TD%, explosive run rate,
            high-value touches, target share, air-yard share, WOPR, RYOE/att
            (Next Gen Stats), pressure-to-sack rate (PFR), kicker splits.
  stand-in  xFP  - nflverse's expected-fantasy-points table is not published for
                   this season, so xFP here is each carry's and target's league-
                   average fantasy points for its situation (field position for
                   carries, depth of target x red zone for targets), summed.
            YPRR, 1D/RR, route participation - nobody publishes routes run for
                   free. The stand-in divides by estimated on-field pass snaps
                   (offensive snaps x the team's dropback rate); checked against
                   exact 2025 on-field pass snaps it is within 8-13% for WR/TE/RB,
                   but it counts every pass snap as a route, so TE and RB values
                   run low (they block on some of them).
"""

import numpy as np
import pandas as pd

RED_ZONE = 20
EXPLOSIVE_RUN = 10                 # spec: runs of more than 10 yards
PPR_REC, PPR_YD, TD_PTS = 1.0, 0.1, 6.0
POSITIONS = ["QB", "RB", "WR", "TE", "K"]
PROXIES = {
    "xfp": "Opportunity-based expected PPR points: league-average points for each carry and target situation, summed.",
    "yprr": "Yards per estimated pass snap; routes run are not published, so every pass snap counts as a route.",
    "first_downs_per_route": "First downs per estimated pass snap (see yprr).",
}
STANDARD_COLS = {
    "QB": ["completions", "attempts", "passing_yards", "passing_tds", "interceptions", "carries", "rushing_yards", "rushing_tds"],
    "RB": ["carries", "rushing_yards", "rushing_tds", "targets", "receptions", "receiving_yards", "receiving_tds"],
    "WR": ["targets", "receptions", "receiving_yards", "receiving_tds", "carries", "rushing_yards"],
    "TE": ["targets", "receptions", "receiving_yards", "receiving_tds"],
    "K": ["fg_made", "fg_att", "fg_long", "pat_made", "pat_att"],
}


def _c(key, label, view, fmt, proxy=False, tip=""):
    return {"key": key, "label": label, "view": view, "fmt": fmt, "proxy": proxy, "tip": tip}


_XFP = _c("xfp", "xFP", "advanced", "dec1", True, PROXIES["xfp"])
_FPOE = _c("fp_over_expected", "FP over exp.", "advanced", "dec1", True, "Actual PPR points from rushing and receiving minus xFP.")
_REC_STD = [_c("targets", "Tgt", "standard", "int"), _c("receptions", "Rec", "standard", "int"),
            _c("receiving_yards", "Rec Yds", "standard", "int"), _c("receiving_tds", "Rec TD", "standard", "int")]
_REC_ADV = [_c("target_share", "Tgt share", "advanced", "pct", False, "Share of his team's pass targets."),
            _c("air_yard_share", "Air-yd share", "advanced", "pct", False, "Share of his team's air yards."),
            _c("wopr", "WOPR", "advanced", "dec2", False, "1.5 x target share + 0.7 x air-yard share."),
            _c("yprr", "Yds/pass snap*", "advanced", "dec2", True, PROXIES["yprr"]),
            _c("first_downs_per_route", "1D/pass snap*", "advanced", "dec2", True, PROXIES["first_downs_per_route"]),
            _c("rz_target_share", "RZ tgt share", "advanced", "pct", False, "Share of his team's targets inside the 20."),
            _XFP]
COLUMNS = {
    "QB": [_c("attempts", "Att", "standard", "int"), _c("completions", "Cmp", "standard", "int"),
           _c("passing_yards", "Pass Yds", "standard", "int"), _c("passing_tds", "Pass TD", "standard", "int"),
           _c("interceptions", "INT", "standard", "int"),
           _c("epa_per_dropback", "EPA/dropback", "advanced", "dec2", False, "Expected points added per dropback (sacks and scrambles included)."),
           _c("cpoe", "CPOE", "advanced", "dec1", False, "Completion % over expected."),
           _c("pressure_to_sack_pct", "P2S %", "advanced", "pct", False, "Sacks per pressure faced (Pro Football Reference)."),
           _c("air_yards_per_att", "Air yd/att", "advanced", "dec1"),
           _c("rz_td_pct", "RZ TD %", "advanced", "pct", False, "Touchdown passes per red-zone attempt.")],
    "RB": [_c("carries", "Car", "standard", "int"), _c("rushing_yards", "Rush Yds", "standard", "int"),
           _c("rushing_tds", "Rush TD", "standard", "int"), _c("receptions", "Rec", "standard", "int"),
           _c("receiving_yards", "Rec Yds", "standard", "int"),
           _XFP, _FPOE,
           _c("ryoe_per_att", "RYOE/att", "advanced", "dec2", False, "Rush yards over expected per attempt (Next Gen Stats)."),
           _c("explosive_run_rate", "Explosive run %", "advanced", "pct", False, "Share of carries gaining more than 10 yards."),
           _c("high_value_touches", "HVT", "advanced", "int", False, "Red-zone carries + red-zone targets.")],
    "WR": _REC_STD + _REC_ADV,
    "TE": _REC_STD + _REC_ADV,
    "K": [_c("fg_made", "FGM", "standard", "int"), _c("fg_att", "FGA", "standard", "int"), _c("fg_long", "Long", "standard", "int"),
          _c("pat_made", "XPM", "standard", "int"), _c("pat_att", "XPA", "standard", "int"),
          _c("fg_pct_50", "FG % 50+", "advanced", "pct", False, "Field goals made from 50+ yards."),
          _c("fg_att_50", "FGA 50+", "advanced", "int"),
          _c("fg_epa", "FG EPA", "advanced", "dec1", False, "Expected points added by field-goal attempts."),
          _c("xp_pct", "XP %", "advanced", "pct")],
    "ALL": [_c("passing_yards", "Pass Yds", "standard", "int"), _c("passing_tds", "Pass TD", "standard", "int"),
            _c("carries", "Car", "standard", "int"), _c("rushing_yards", "Rush Yds", "standard", "int"),
            _c("rushing_tds", "Rush TD", "standard", "int"), _c("targets", "Tgt", "standard", "int"),
            _c("receptions", "Rec", "standard", "int"), _c("receiving_yards", "Rec Yds", "standard", "int"),
            _c("receiving_tds", "Rec TD", "standard", "int"),
            _XFP, _FPOE],
}


def all_skill_table(tables):
    """QB, RB, WR and TE rows in one frame for the 'All Skill' view (kickers excluded)."""
    return pd.concat([tables[p].assign(position=p) for p in ("QB", "RB", "WR", "TE") if p in tables], sort=False)


def _reg(pbp):
    return pbp[pbp["season_type"] == "REG"] if "season_type" in pbp.columns else pbp


def _carries(pbp):
    """Designed rushes by a player (scrambles are quarterback dropbacks)."""
    p = _reg(pbp)
    return p[(p["play_type"] == "run") & (p["qb_dropback"] != 1) & p["rusher_player_id"].notna()]


def _targets(pbp):
    p = _reg(pbp)
    return p[(p["pass_attempt"] == 1) & p["receiver_player_id"].notna()]


def _share(num, team_of_num, den_by_team):
    return num / team_of_num.map(den_by_team)


# ----------------------------------------------------------------------
# xFP (opportunity-based expected fantasy points)
# ----------------------------------------------------------------------
def _rush_points(c):
    return PPR_YD * c["yards_gained"] + TD_PTS * c["rush_touchdown"].fillna(0)


def _target_points(t):
    comp = (t["complete_pass"] == 1).astype(float)
    return comp * (PPR_REC + PPR_YD * t["yards_gained"]) + TD_PTS * t["pass_touchdown"].fillna(0)


def _rush_bucket(c):
    return pd.cut(c["yardline_100"], [-1, 5, 10, 20, 101], labels=False)


def _target_bucket(t):
    depth = pd.cut(t["air_yards"].fillna(0), [-100, -0.1, 5, 12, 20, 100], labels=False)
    return depth.astype("Int64").astype(str) + np.where(t["yardline_100"] <= RED_ZONE, "r", "o")


def expected_points(pbp):
    """{player_id: (xFP, actual PPR points from rushing + receiving)} using the
    league's own average points for each carry / target situation."""
    c, t = _carries(pbp).copy(), _targets(pbp).copy()
    c["fp"], c["bucket"] = _rush_points(c), _rush_bucket(c)
    t["fp"], t["bucket"] = _target_points(t), _target_bucket(t)
    c["xfp"] = c.groupby("bucket")["fp"].transform("mean")
    t["xfp"] = t.groupby("bucket")["fp"].transform("mean")
    xr = c.groupby("rusher_player_id")[["xfp", "fp"]].sum()
    xt = t.groupby("receiver_player_id")[["xfp", "fp"]].sum()
    return xr.add(xt, fill_value=0.0)


# ----------------------------------------------------------------------
# Position tables
# ----------------------------------------------------------------------
def qb_table(pbp, pfr_pass=None, crosswalk=None):
    p = _reg(pbp)
    db = p[(p["qb_dropback"] == 1) & p["passer_player_id"].notna() & p["epa"].notna()]
    att = p[(p["pass_attempt"] == 1) & p["passer_player_id"].notna()]
    rz = att[att["yardline_100"] <= RED_ZONE]
    g = db.groupby("passer_player_id")
    out = pd.DataFrame({"dropbacks": g.size(), "epa_per_dropback": g["epa"].mean()})
    out["cpoe"] = att.groupby("passer_player_id")["cpoe"].mean()
    out["air_yards_per_att"] = att.groupby("passer_player_id")["air_yards"].mean()
    out["rz_attempts"] = rz.groupby("passer_player_id").size()
    out["rz_td_pct"] = rz.groupby("passer_player_id")["pass_touchdown"].sum() / out["rz_attempts"]
    out["pressure_to_sack_pct"] = np.nan
    if pfr_pass is not None and len(pfr_pass) and crosswalk is not None and len(crosswalk):
        to_gsis = dict(zip(crosswalk["pfr_id"], crosswalk["gsis_id"]))
        f = pfr_pass.assign(gsis=pfr_pass["pfr_player_id"].map(to_gsis)).dropna(subset=["gsis"])
        s = f.groupby("gsis")[["times_sacked", "times_pressured"]].sum()
        out["pressure_to_sack_pct"] = (s["times_sacked"] / s["times_pressured"].where(s["times_pressured"] > 0)).reindex(out.index)
    return out


def rb_table(pbp, ryoe=None):
    c = _carries(pbp)
    g = c.groupby("rusher_player_id")
    out = pd.DataFrame({"carries": g.size(), "explosive_run_rate": g["yards_gained"].apply(lambda y: (y > EXPLOSIVE_RUN).mean())})
    out["ryoe_per_att"] = ryoe.reindex(out.index) if ryoe is not None else np.nan
    rz_c = c[c["yardline_100"] <= RED_ZONE].groupby("rusher_player_id").size()
    t = _targets(pbp)
    rz_t = t[t["yardline_100"] <= RED_ZONE].groupby("receiver_player_id").size()
    out["rz_carries"] = rz_c.reindex(out.index).fillna(0)
    out["rz_targets"] = rz_t.reindex(out.index).fillna(0)
    out["high_value_touches"] = out["rz_carries"] + out["rz_targets"]
    return out


def receiver_table(pbp):
    t = _targets(pbp)
    team = t["posteam"]
    team_targets = t.groupby("posteam").size()
    team_air = t.groupby("posteam")["air_yards"].sum()
    rz = t[t["yardline_100"] <= RED_ZONE]
    team_rz = rz.groupby("posteam").size()
    g = t.groupby("receiver_player_id")
    out = pd.DataFrame({"targets_pbp": g.size(), "team": g["posteam"].agg(lambda s: s.mode().iat[0]),
                        "air_yards": g["air_yards"].sum(),
                        "first_downs": g["first_down_pass"].sum()})
    out["target_share"] = out["targets_pbp"] / out["team"].map(team_targets)
    out["air_yard_share"] = out["air_yards"] / out["team"].map(team_air)
    out["wopr"] = 1.5 * out["target_share"] + 0.7 * out["air_yard_share"]
    rzt = rz.groupby("receiver_player_id").size()
    out["rz_targets"] = rzt.reindex(out.index).fillna(0)
    out["rz_target_share"] = out["rz_targets"] / out["team"].map(team_rz)
    return out


def kicker_table(pbp):
    p = _reg(pbp)
    fg = p[(p["field_goal_attempt"] == 1) & p["kicker_player_id"].notna()].copy()
    fg["made"] = (fg["field_goal_result"] == "made").astype(float)
    long = fg[fg["kick_distance"] >= 50]
    g = fg.groupby("kicker_player_id")
    out = pd.DataFrame({"fg_att_pbp": g.size(), "fg_pct": g["made"].mean(), "fg_epa": g["epa"].sum()})
    out["fg_att_50"] = long.groupby("kicker_player_id").size().reindex(out.index).fillna(0)
    out["fg_pct_50"] = (long.groupby("kicker_player_id")["made"].mean()).reindex(out.index)
    xp = p[(p["extra_point_attempt"] == 1) & p["kicker_player_id"].notna()]
    out["xp_att"] = xp.groupby("kicker_player_id").size().reindex(out.index).fillna(0)
    out["xp_pct"] = (xp.assign(g=(xp["extra_point_result"] == "good").astype(float))
                     .groupby("kicker_player_id")["g"].mean()).reindex(out.index)
    return out


# ----------------------------------------------------------------------
# Context: names, snaps, standard stats
# ----------------------------------------------------------------------
def _context(weekly, snaps, crosswalk, pbp):
    w = weekly[weekly["season_type"] == "REG"] if "season_type" in weekly.columns else weekly
    w = w.sort_values("week")
    latest = w.groupby("player_id").last()
    ctx = latest[["player_display_name", "position", "recent_team", "headshot_url"]].rename(
        columns={"player_display_name": "name", "recent_team": "team"})
    ctx["games"] = w.groupby("player_id")["week"].nunique()
    num = [c for sub in STANDARD_COLS.values() for c in sub if c in w.columns and c != "fg_long"]
    totals = w.groupby("player_id")[sorted(set(num))].sum()
    if "fg_long" in w.columns:
        totals["fg_long"] = w.groupby("player_id")["fg_long"].max()
    ctx = ctx.join(totals)
    ctx["snap_pct"] = np.nan
    ctx["pass_snaps_est"] = np.nan
    if snaps is not None and len(snaps) and crosswalk is not None and len(crosswalk):
        s = snaps[snaps["game_type"] == "REG"] if "game_type" in snaps.columns else snaps
        s = s.assign(gsis=s["pfr_player_id"].map(dict(zip(crosswalk["pfr_id"], crosswalk["gsis_id"])))).dropna(subset=["gsis"])
        pct = pd.to_numeric(s["offense_pct"], errors="coerce")
        if pct.max() > 1.5:
            pct = pct / 100.0
        played = s.assign(pct=pct)[pct > 0]
        ctx["snap_pct"] = played.groupby("gsis")["pct"].mean().reindex(ctx.index)
        db_rate = _team_dropback_rate(pbp)
        tot = played.groupby("gsis").agg(snaps=("offense_snaps", "sum"), team=("team", "last"))
        ctx["pass_snaps_est"] = (tot["snaps"] * tot["team"].map(db_rate)).reindex(ctx.index)
    return ctx


def _team_dropback_rate(pbp):
    p = _reg(pbp)
    p = p[p["play_type"].isin(["pass", "run"]) & p["epa"].notna()]
    return (p["qb_dropback"] == 1).groupby(p["posteam"]).mean()


def build_player_tables(pbp, weekly, snaps=None, crosswalk=None, ngs_rushing=None, pfr_pass=None):
    """{position: DataFrame indexed by player_id}. Columns: name, team, headshot_url,
    games, snap_pct, the position's metrics, and standard box-score totals."""
    ctx = _context(weekly, snaps, crosswalk, pbp)
    xfp = expected_points(pbp)
    ryoe = None
    if ngs_rushing is not None and len(ngs_rushing):
        season_row = ngs_rushing[ngs_rushing["week"] == 0]
        ryoe = season_row.set_index("player_gsis_id")["rush_yards_over_expected_per_att"]
    rec = receiver_table(pbp)
    tables = {}

    def finish(pos, metrics):
        df = ctx[ctx["position"] == pos].join(metrics, how="inner", rsuffix="_m")
        if "team_m" in df.columns:
            df = df.drop(columns=["team_m"])
        return df

    qb = finish("QB", qb_table(pbp, pfr_pass, crosswalk))
    tables["QB"] = qb
    rb = finish("RB", rb_table(pbp, ryoe))
    rb = rb.join(xfp.rename(columns={"xfp": "xfp", "fp": "fp_actual"}), how="left")
    rb["fp_over_expected"] = rb["fp_actual"] - rb["xfp"]
    tables["RB"] = rb
    for pos in ("WR", "TE"):
        df = finish(pos, rec)
        df = df.join(xfp.rename(columns={"fp": "fp_actual"}), how="left")
        df["fp_over_expected"] = df["fp_actual"] - df["xfp"]
        rcv_yards = df["receiving_yards"]
        df["yprr"] = rcv_yards / df["pass_snaps_est"]
        df["first_downs_per_route"] = df["first_downs"] / df["pass_snaps_est"]
        tables[pos] = df
    rb["route_participation"] = rb["snap_pct"]
    for pos in ("WR", "TE"):
        tables[pos]["route_participation"] = tables[pos]["snap_pct"]
    tables["K"] = finish("K", kicker_table(pbp))
    return tables


def leaderboard(tables, position, sort_by, min_snap_pct=0.0, limit=50, ascending=False):
    """Sorted rows for one position. min_snap_pct is 0-100 (kickers are exempt);
    unknown sort columns raise ValueError so the API can answer 400."""
    if position == "ALL":
        df = all_skill_table(tables)
    elif position in tables:
        df = tables[position]
    else:
        raise ValueError(f"unknown position {position!r}")
    if sort_by not in df.columns:
        raise ValueError(f"unknown metric {sort_by!r} for {position}")
    if position != "K" and min_snap_pct:
        df = df[(df["snap_pct"] * 100) >= min_snap_pct]
    return df.sort_values(sort_by, ascending=ascending, na_position="last").head(limit)
