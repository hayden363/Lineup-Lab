"""
AWARD RACES (Stats tab -> Award Races)
======================================
Pure functions: DataFrames in, ranked candidates out, no network.

    Award Score = 0.40 Z_efficiency + 0.25 Z_counting + 0.25 Z_team_wins + 0.10 Z_momentum

Each Z is measured against every eligible player (or team) that season, so a
score means "how far above the field", not "how far above the other finalists".
The top candidates' scores are turned into a win probability with a softmax.

Read the probabilities as MODEL SHARE, not as a forecast. The temperature is an
assumed constant and the model has not been calibrated against past voting; it
only flattens early in the season (scores are noisier with fewer games) and
sharpens as weeks pile up. Voters also weigh things the data cannot see, which
is why the "case against" bullets exist.

What each Z means:
  offense (MVP, OPOY, OROY, CPOY)
    efficiency  EPA per play (passing + rushing + receiving EPA over attempts, sacks,
                carries and targets), measured against players at the same position:
                a +0.3 receiver and a +0.3 quarterback are not equally rare. Blended with
                SHRINK_PLAYS plays of the position's average (assumed) so a small hot
                sample does not outrank a full-workload player
    counting    MVP: total EPA added, the one volume measure that means the same at every
                position (so quarterbacks lead, as they do in the real vote).
                OPOY / OROY / CPOY: standard fantasy points, again against the same position
    momentum    EPA/play over the last three weeks minus the season's (CPOY uses the
                change in fantasy points per game versus last season instead)
    Rookies and comebacks are scored against the whole league's players first and filtered
    afterwards, so a rookie class of three is not graded only against itself.
  defense (DPOY, DROY)
    efficiency  impact points per game, counting  season total impact points, where
                impact points weigh tackles lightly and sacks, takeaways, tackles for loss,
                passes defended and forced fumbles heavily (DEF_POINTS - ASSUMED weights,
                chosen to look like how the award is voted, not fitted). Free data has no
                per-snap defender grades, so these two inputs are correlated; the screen
                says so.
    momentum    impact points/game over the last three weeks minus the season's
  coaches (COTY)
    efficiency  team net EPA/play    counting  average scoring margin
    momentum    change in win percentage versus last season
"""

import numpy as np
import pandas as pd

AWARDS = ["MVP", "OPOY", "DPOY", "OROY", "DROY", "CPOY", "COTY"]
AWARD_NAMES = {"MVP": "Most Valuable Player", "OPOY": "Offensive Player of the Year", "DPOY": "Defensive Player of the Year",
               "OROY": "Offensive Rookie of the Year", "DROY": "Defensive Rookie of the Year",
               "CPOY": "Comeback Player of the Year", "COTY": "Coach of the Year"}
WEIGHTS = {"efficiency": 0.40, "counting": 0.25, "wins": 0.25, "momentum": 0.10}
BASE_TEMPERATURE = 0.5          # ASSUMED; the softmax temperature at a full 17-game season
SEASON_GAMES = 17
POOL_SIZE = 20
RECENT_WEEKS = 3
MIN_RECENT_PLAYS = 15
MIN_GAME_SHARE = 0.6            # share of the team's games a candidate must have played
MIN_PLAYS_PER_GAME = 5
SHRINK_PLAYS = 40               # ASSUMED: efficiency is blended with 40 plays of the position's average, so 30 hot targets count less than 300 plays
Z_CAP = 3.0                     # no single input can move a score by more than three standard deviations
OFFENSE_POS = ("QB", "RB", "WR", "TE")
DEFENSE_POS = ("DE", "DT", "NT", "DL", "LB", "ILB", "OLB", "MLB", "CB", "DB", "S", "SAF", "FS", "SS")
DEF_POINTS = {  # ASSUMED weights (impact-weighted, closer to how DPOY is voted than fantasy IDP scoring); not fitted
    "def_tackles_solo": 0.5, "def_tackle_assists": 0.25, "def_tackles_for_loss": 2.0, "def_sacks": 6.0,
    "def_qb_hits": 1.5, "def_interceptions": 6.0, "def_pass_defended": 2.0, "def_fumbles_forced": 4.0, "def_tds": 6.0,
}
STAT_LABELS = {
    "MVP": {"efficiency": "EPA/play", "counting": "Total EPA", "momentum": "EPA/play, last 3 wks vs season"},
    "OPOY": {"efficiency": "EPA/play", "counting": "Fantasy pts", "momentum": "EPA/play, last 3 wks vs season"},
    "OROY": {"efficiency": "EPA/play", "counting": "Fantasy pts", "momentum": "EPA/play, last 3 wks vs season"},
    "CPOY": {"efficiency": "EPA/play", "counting": "Fantasy pts", "momentum": "Fantasy pts/game vs last season"},
    "DPOY": {"efficiency": "Impact pts/game", "counting": "Impact pts", "momentum": "Impact pts/game, last 3 wks vs season"},
    "DROY": {"efficiency": "Impact pts/game", "counting": "Impact pts", "momentum": "Impact pts/game, last 3 wks vs season"},
    "COTY": {"efficiency": "Net EPA/play", "counting": "Avg scoring margin", "momentum": "Win % vs last season"},
}
COMPONENTS = [("efficiency", "z_efficiency"), ("counting", "z_counting"), ("wins", "z_wins"), ("momentum", "z_momentum")]


def zscore(s):
    s = pd.to_numeric(s, errors="coerce")
    sd = s.std(ddof=0)
    if not sd or np.isnan(sd):
        return pd.Series(0.0, index=s.index)
    return ((s - s.mean()) / sd).fillna(0.0).clip(-Z_CAP, Z_CAP)


def _group_z(values, groups):
    return values.groupby(groups).transform(zscore)


def _col(df, name):
    """A numeric column, or zeros when the feed does not carry it."""
    return pd.to_numeric(df[name], errors="coerce").fillna(0) if name in df.columns else pd.Series(0.0, index=df.index)


# ----------------------------------------------------------------------
# Candidate populations
# ----------------------------------------------------------------------
def _reg(weekly, through_week):
    w = weekly[weekly["season_type"] == "REG"] if "season_type" in weekly.columns else weekly
    return w[w["week"] <= through_week]


def team_games_played(schedule, through_week):
    s = schedule[(schedule["game_type"] == "REG") & (schedule["week"] <= through_week)].dropna(subset=["home_score", "away_score"])
    return pd.concat([s["home_team"], s["away_team"]]).value_counts()


def team_results(schedule, through_week):
    """Per team: wins, losses, games, win_pct, margin (points per game), coach."""
    s = schedule[(schedule["game_type"] == "REG") & (schedule["week"] <= through_week)].dropna(subset=["home_score", "away_score"]).sort_values("week")
    rows = []
    for r in s.itertuples():
        rows.append((r.home_team, r.home_score, r.away_score, r.home_coach))
        rows.append((r.away_team, r.away_score, r.home_score, r.away_coach))
    d = pd.DataFrame(rows, columns=["team", "pf", "pa", "coach"])
    if d.empty:
        return pd.DataFrame(columns=["wins", "losses", "games", "win_pct", "margin", "coach"])
    d["win"] = (d["pf"] > d["pa"]) + 0.5 * (d["pf"] == d["pa"])
    g = d.groupby("team")
    return pd.DataFrame({"wins": g["win"].sum(), "games": g.size(), "win_pct": g["win"].mean(),
                         "margin": (d["pf"] - d["pa"]).groupby(d["team"]).mean(), "coach": g["coach"].last()}).assign(
        losses=lambda x: x["games"] - x["wins"])


def _recent_weeks(w):
    return sorted(w["week"].unique())[-RECENT_WEEKS:]


def offense_population(weekly, through_week, results, rookies=None, mode="mvp", prior_weekly=None, comeback=False, exclude=None):
    """One row per eligible offensive player with the four award inputs and their Z scores.
    mode "mvp": efficiency vs same-position peers, counting = total EPA (cross-position).
    mode "position": both measured against same-position peers (counting = fantasy points)."""
    w = _reg(weekly, through_week)
    w = w[w["position"].isin(OFFENSE_POS + ("FB",))].copy()
    w["position"] = w["position"].replace({"FB": "RB"})
    for c in ("passing_epa", "rushing_epa", "receiving_epa", "attempts", "sacks", "carries", "targets", "fantasy_points"):
        w[c] = _col(w, c)
    w["epa"] = w["passing_epa"] + w["rushing_epa"] + w["receiving_epa"]
    w["plays"] = w["attempts"] + w["sacks"] + w["carries"] + w["targets"]
    w = w[w["plays"] > 0]
    recent = w[w["week"].isin(_recent_weeks(w))] if len(w) else w
    g = w.groupby("player_id")
    pop = g.agg(name=("player_display_name", "last"), team=("recent_team", "last"), position=("position", "last"),
                headshot=("headshot_url", "last"), games=("week", "nunique"), plays=("plays", "sum"),
                epa=("epa", "sum"), fantasy_points=("fantasy_points", "sum"))
    pop["efficiency"] = pop["epa"] / pop["plays"]
    pop["counting"] = pop["epa"] if mode == "mvp" else pop["fantasy_points"]
    rg = recent.groupby("player_id")
    r_plays, r_epa = rg["plays"].sum(), rg["epa"].sum()
    recent_eff = (r_epa / r_plays).where(r_plays >= MIN_RECENT_PLAYS)
    pop["momentum"] = (recent_eff.reindex(pop.index) - pop["efficiency"]).fillna(0.0)
    pop["team_games"] = pop["team"].map(results["games"])
    pop["team_win_pct"] = pop["team"].map(results["win_pct"])
    pop = pop[(pop["games"] >= MIN_GAME_SHARE * pop["team_games"]) & (pop["plays"] >= MIN_PLAYS_PER_GAME * pop["games"])
              & pop["team_win_pct"].notna()]
    pop["efficiency_adj"] = _shrunk(pop)
    pop = _with_z(pop, mode)                       # scored against every eligible player first
    if rookies is not None:
        pop = pop[pop.index.isin(rookies)]
    if exclude is not None:
        pop = pop[~pop.index.isin(exclude)]
    if comeback:
        pop = _rescore_momentum(_comeback(pop, prior_weekly))
    return pop


def _shrunk(pop):
    """EPA/play pulled toward the position average by how few plays it rests on."""
    mean = (pop["epa"].groupby(pop["position"]).transform("sum") / pop["plays"].groupby(pop["position"]).transform("sum"))
    return (pop["epa"] + SHRINK_PLAYS * mean) / (pop["plays"] + SHRINK_PLAYS)


def _comeback(pop, prior_weekly):
    """Veterans who missed a lot of last season (<= 10 games) and are producing again.
    Momentum becomes the change in fantasy points per game versus last year."""
    if prior_weekly is None or prior_weekly.empty:
        return pop.iloc[0:0]
    prior = prior_weekly[prior_weekly["season_type"] == "REG"] if "season_type" in prior_weekly.columns else prior_weekly
    pg = prior[(_col(prior, "attempts") + _col(prior, "carries") + _col(prior, "targets")) > 0].copy()
    pg["fantasy_points"] = _col(pg, "fantasy_points")
    pg = pg.groupby("player_id")
    games = pg["week"].nunique().reindex(pop.index).fillna(0)
    ppg_prior = (pg["fantasy_points"].sum() / pg["week"].nunique()).reindex(pop.index).fillna(0.0)
    keep = (games <= 10) & (pop["games"] >= 4)
    out = pop[keep].copy()
    out["prior_games"] = games[keep]
    out["momentum"] = out["fantasy_points"] / out["games"] - ppg_prior[keep]
    return out


def defense_population(weekly, through_week, results, rookies=None):
    w = _reg(weekly, through_week)
    w = w[w["position"].isin(DEFENSE_POS)].copy()
    w["points"] = sum(_col(w, c) * k for c, k in DEF_POINTS.items())
    recent = w[w["week"].isin(_recent_weeks(w))] if len(w) else w
    g = w.groupby("player_id")
    pop = g.agg(name=("player_display_name", "last"), team=("recent_team", "last"), position=("position", "last"),
                headshot=("headshot_url", "last"), games=("week", "nunique"), counting=("points", "sum"))
    pop["efficiency"] = pop["counting"] / pop["games"]
    rg = recent.groupby("player_id")
    recent_pg = (rg["points"].sum() / rg["week"].nunique()).where(rg["week"].nunique() >= 2)
    pop["momentum"] = (recent_pg.reindex(pop.index) - pop["efficiency"]).fillna(0.0)
    pop["team_games"] = pop["team"].map(results["games"])
    pop["team_win_pct"] = pop["team"].map(results["win_pct"])
    pop = pop[(pop["games"] >= MIN_GAME_SHARE * pop["team_games"]) & pop["team_win_pct"].notna()]
    pop = _with_z(pop, "league")
    if rookies is not None:
        pop = pop[pop.index.isin(rookies)]
    return pop


def coach_population(results, team_net_epa, prior_results):
    pop = results.copy()
    pop["name"] = pop["coach"]
    pop["efficiency"] = team_net_epa.reindex(pop.index)
    pop["counting"] = pop["margin"]
    pop["team_win_pct"] = pop["win_pct"]
    prior = prior_results["win_pct"].reindex(pop.index) if prior_results is not None and len(prior_results) else pd.Series(np.nan, index=pop.index)
    pop["momentum"] = (pop["win_pct"] - prior).fillna(0.0)
    pop["team"] = pop.index
    pop["position"] = "HC"
    pop["headshot"] = None
    return _with_z(pop.dropna(subset=["efficiency"]), "league")


def population_for(code, weekly, through_week, results, team_net_epa=None, rookies=None, prior_weekly=None, prior_results=None):
    """The scored candidate population for one award as of `through_week`.
    Shared by the live Stats tab and the historical backtest so they cannot drift apart."""
    if code == "MVP":
        return offense_population(weekly, through_week, results)
    if code == "OPOY":
        return offense_population(weekly, through_week, results, mode="position")
    if code == "DPOY":
        return defense_population(weekly, through_week, results)
    if code == "OROY":
        return offense_population(weekly, through_week, results, rookies=rookies, mode="position")
    if code == "DROY":
        return defense_population(weekly, through_week, results, rookies=rookies)
    if code == "CPOY":
        return offense_population(weekly, through_week, results, mode="position", prior_weekly=prior_weekly, comeback=True, exclude=rookies)
    if code == "COTY":
        return coach_population(results, team_net_epa, prior_results)
    raise ValueError(f"unknown award {code!r}")


def _with_z(pop, mode):
    pop = pop.copy()
    if pop.empty:
        for _, col in COMPONENTS:
            pop[col] = []
        pop["score"] = []
        return pop
    eff = pop["efficiency_adj"] if "efficiency_adj" in pop.columns else pop["efficiency"]
    if mode == "league":
        pop["z_efficiency"], pop["z_counting"] = zscore(eff), zscore(pop["counting"])
    else:
        pop["z_efficiency"] = _group_z(eff, pop["position"])
        pop["z_counting"] = zscore(pop["counting"]) if mode == "mvp" else _group_z(pop["counting"], pop["position"])
    pop["z_wins"], pop["z_momentum"] = zscore(pop["team_win_pct"]), zscore(pop["momentum"])
    pop["score"] = sum(WEIGHTS[k] * pop[col] for k, col in COMPONENTS)
    return pop


def _rescore_momentum(pop):
    """Momentum that only exists inside a filtered set (comeback = change vs last year)."""
    pop = pop.copy()
    if len(pop):
        pop["z_momentum"] = zscore(pop["momentum"])
        pop["score"] = sum(WEIGHTS[k] * pop[col] for k, col in COMPONENTS)
    return pop


# ----------------------------------------------------------------------
# Probabilities
# ----------------------------------------------------------------------
def temperature(week, base=BASE_TEMPERATURE):
    """Flatter early (few games, noisy scores), the assumed base at a full season."""
    return base * float(np.sqrt(SEASON_GAMES / max(int(week), 1)))


def win_probabilities(scores, week, base=BASE_TEMPERATURE):
    """Softmax over scores; sums to exactly 1 (100%) across the candidates given."""
    s = np.asarray(scores, dtype=float)
    if s.size == 0:
        return np.array([])
    z = (s - s.max()) / temperature(week, base)
    e = np.exp(z)
    return e / e.sum()


def race(pop, week, prev_pop=None, prev_week=None, top_n=5, pool_size=POOL_SIZE, benchmark=None):
    """Ranked candidates for one award. The pool is the `pool_size` best scores; probabilities
    are a softmax over that pool; `delta` is the change versus the same calculation one week
    earlier (a candidate absent then counts as 0%)."""
    pool = pop.sort_values("score", ascending=False).head(pool_size).copy()
    pool["probability"] = win_probabilities(pool["score"], week)
    prev_prob = pd.Series(dtype=float)
    if prev_pop is not None and len(prev_pop):
        pp = prev_pop.sort_values("score", ascending=False).head(pool_size)
        prev_prob = pd.Series(win_probabilities(pp["score"], prev_week if prev_week is not None else week - 1), index=pp.index)
    pool["prev_probability"] = prev_prob.reindex(pool.index).fillna(0.0)
    pool["delta"] = pool["probability"] - pool["prev_probability"]
    top = pool.head(top_n)
    rows = []
    for rank, (pid, r) in enumerate(top.iterrows(), start=1):
        case_for, case_against = cases(r, pool)
        rows.append({"rank": rank, "id": pid, "name": r.get("name"), "team": r.get("team"), "position": r.get("position"),
                     "headshot": r.get("headshot"), "probability": float(r["probability"]), "prev_probability": float(r["prev_probability"]),
                     "delta": float(r["delta"]), "score": float(r["score"]),
                     "one_in": int(round(1 / r["probability"])) if r["probability"] > 0 else None,
                     "z": {k: float(r[col]) for k, col in COMPONENTS},
                     "stats": {k: _num(r.get(k)) for k in ("games", "plays", "efficiency", "counting", "team_win_pct", "momentum", "prior_games")
                               if k in r.index},
                     "case_for": case_for, "case_against": case_against, "benchmark": benchmark})
    return rows


def _num(v):
    return None if v is None or (isinstance(v, float) and np.isnan(v)) else float(v)


_LABEL = {"efficiency": "Efficiency", "counting": "Production", "wins": "Team success", "momentum": "Recent momentum"}


def cases(r, pool):
    """Plain-language 'for' and 'against' bullets from the candidate's component Z scores."""
    comps = sorted(((k, float(r[col])) for k, col in COMPONENTS), key=lambda kv: kv[1], reverse=True)
    ranks = {k: int((pool[col] > r[col]).sum()) + 1 for k, col in COMPONENTS}
    n = len(pool)
    fore = [f"{_LABEL[k]}: {z:+.1f} sd above the field, #{ranks[k]} of the top {n}" for k, z in comps if z >= 0.5][:2]
    against = [f"{_LABEL[k]}: {z:+.1f} sd versus the field, #{ranks[k]} of the top {n}" for k, z in reversed(comps) if z <= -0.25][:2]
    if "team_games" in r.index and r.get("games") is not None and r.get("team_games") and r["games"] < r["team_games"]:
        against.append(f"Missed {int(r['team_games'] - r['games'])} of his team's {int(r['team_games'])} games")
    if not fore:
        fore = ["No single category stands out; the score comes from a balanced profile"]
    return fore, against
