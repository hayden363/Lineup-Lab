"""
Walk-forward backtest and table builder for the projection-context pieces:

  1a  roster-aware past matchups   (engine/proj_context.py: similarity-weighted head-to-head)
  1b  opponent's key defenders out (engine/proj_context.py: defense_ease)
  2   Questionable players refined by practice status and return state (engine/injury_context.py)

  .venv/bin/python scripts/proj_context_fetch.py          # once: raw nflverse tables -> data_cache/proj_context_raw
  .venv/bin/python scripts/proj_context_tuner.py          # dry run: prints the backtest
  .venv/bin/python scripts/proj_context_tuner.py --write  # also writes engine/proj_context_params.json,
                                                          #   engine/injury_context_factors.json, engine/proj_context_rosters.json.gz

NO LOOK-AHEAD. Every test season t is predicted from things known before each game:
  * the baseline is the engine/projmodel regression, refit for each t on seasons < t only (opportunity values too);
  * the defense stand-in factor and its slope are fit on seasons < t;
  * the injury cells and the defender-out slope are fit on seasons < t;
  * head-to-head and roster similarity read only games before the game, plus week W's pre-game injury report.
The similarity constants (engine/proj_context.py) and the shrink constant (engine/injury_context.py) were fixed before
this was run and are not tuned.

THE RULE THAT DECIDES WHAT SHIPS (written before the first run). A piece is ON only if
  (a) overall: its MAE change against the current method is not worse than +0.002 points and the bootstrap 95%
      interval's upper end is below +0.01 (helps or neutral);
  (b) its affected subset improves: mean change < 0 with the paired-bootstrap 95% interval entirely below 0, and the
      piece is better in at least 60% of the test seasons that have subset games.
Otherwise its multiplier stays OFF and its explanation is still shown as information. At most one revision per piece.

TIGHTENED AFTER RUN 2 (a flaw in the test, not a new variant of a piece). Our baseline predicts a MEAN; fantasy scores
are right-skewed, so the median game sits about 20% below the mean and MAE rewards shrinking any prediction. A factor
that merely lowers predictions on some games therefore "helps" MAE without knowing anything. Run 2's defender-out
slope hit its lower bound (-6% on every affected game, the opposite of the hypothesis) and was exactly that. So the rule
gained two clauses, and both pieces had to pass them:
  (c) the piece must beat a control on its affected games, MAE delta < 0 with the 95% interval below 0:
        1b  the same factor with out_share shuffled among games of the same season-week
        2   the same games adjusted by only the position-wide median offset (no body part, practice or return state)
  (d) its RMSE on the affected games must not be more than 1% worse than the current method's (the projection is a
      mean, used in totals and rankings, so a method that only wins on MAE by lowering the numbers is not accepted).

Predictions are for players who PLAYED (a stat line exists), the same population the shrunk injury cells describe, so
nothing here touches the chance he plays (engine/play_prob.py).
"""
import argparse
import bisect
import datetime as dt
import json
import os
import sys
import warnings

import numpy as np
import pandas as pd

warnings.filterwarnings("ignore")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

from engine import history, injury_context as IC, projmodel as P, proj_context as PC  # noqa: E402

RAW = os.environ.get("PROJ_CONTEXT_RAW") or os.path.join(ROOT, "data_cache", "proj_context_raw")
FIRST, LAST = 2010, 2025
FIRST_BASE = 2013          # first season with a walk-forward baseline
TEST_SEASONS = list(range(2016, 2026))
SNAP_FIRST = 2013
POS = ("QB", "RB", "WR", "TE")
MIN_WEEK = 4               # the projection model needs 3 games this season
FIX = {"LAR": "LA", "STL": "LA", "SD": "LAC", "OAK": "LV", "LVR": "LV", "ARZ": "ARI", "BLT": "BAL", "CLV": "CLE",
       "HST": "HOU", "SL": "LA"}
OLD_MIN_N = 30             # engine/injury_impact_tuner.py's bar for a trusted cell
RNG = np.random.default_rng(20261218)
DUMP = None
EASE_CAP = 0.06
EASE_FIT = os.environ.get("EASE_FIT", "ols")   # "lad" is the MAE-fit variant tried in run 2 (see the docstring)


def fix_team(s):
    return s.map(lambda t: FIX.get(t, t) if isinstance(t, str) else t)


# ---- data ---------------------------------------------------------------------
def load_raw():
    def cat(name, seasons):
        frames = []
        for s in seasons:
            p = os.path.join(RAW, f"{name}_{s}.parquet")
            if os.path.exists(p):
                frames.append(pd.read_parquet(p))
        return pd.concat(frames, ignore_index=True) if frames else pd.DataFrame()

    stats = cat("stats", range(FIRST, LAST + 1))
    stats = stats[(stats["season_type"] == "REG") & stats["position"].isin(POS)].copy()
    stats["recent_team"] = fix_team(stats["recent_team"])
    stats["opponent_team"] = fix_team(stats["opponent_team"])
    stats = stats.dropna(subset=["fantasy_points_ppr", "opponent_team"])
    snaps = cat("snaps", range(SNAP_FIRST, LAST + 1))
    snaps = snaps[snaps["game_type"] == "REG"].copy()
    snaps["team"] = fix_team(snaps["team"])
    inj = cat("inj", range(FIRST, LAST + 1))
    inj = inj[inj["game_type"] == "REG"].copy()
    inj["team"] = fix_team(inj["team"])
    sched = cat("sched", range(FIRST, LAST + 1))
    sched = sched[sched["game_type"] == "REG"].copy()
    sched["home_team"], sched["away_team"] = fix_team(sched["home_team"]), fix_team(sched["away_team"])
    cw_path = os.path.join(RAW, "ids.parquet")
    if not os.path.exists(cw_path):
        import nfl_data_py as nfl
        nfl.import_ids()[["gsis_id", "pfr_id"]].dropna().to_parquet(cw_path)
    cw = pd.read_parquet(cw_path)
    return stats, snaps, inj, sched, cw


def practice_level(s):
    s = str(s or "")
    return "full" if s.startswith("Full") else "limited" if s.startswith("Limited") else "dnp" if s.startswith("Did Not") else None


BODY_ALIAS = {"Quadricep": "Quadriceps", "Rib": "Ribs"}


def body_of(raw):
    return None if not isinstance(raw, str) or not raw.strip() or raw.strip() == "\\n" else BODY_ALIAS.get(raw.strip(), raw.strip())


# ---- walk-forward baseline ------------------------------------------------------
def walk_forward_base(stats):
    """One row per player-game for seasons >= FIRST_BASE with `base` = projmodel's capped rate from a model fit on
    earlier seasons only."""
    df = stats[["player_id", "position", "season", "week", "targets", "carries", "fantasy_points_ppr"]].rename(
        columns={"fantasy_points_ppr": "fpts_active"})
    df[["targets", "carries"]] = df[["targets", "carries"]].fillna(0.0)
    df = df.sort_values(["player_id", "season", "week"]).reset_index(drop=True)
    out = []
    for t in range(FIRST_BASE, LAST + 1):
        ppo = P._opportunity_values(df[df["season"] < t])
        rows = P._training_rows(df[df["season"] <= t].reset_index(drop=True), ppo)
        coef = P.fit(rows[rows["season"] < t])
        test = rows[rows["season"] == t].copy()
        test["base"] = np.nan
        test["pred"] = np.nan
        for pos, c in coef.items():
            idx = test["position"] == pos
            x = np.column_stack([np.ones(idx.sum())] + [test.loc[idx, f].to_numpy(float) for f in P.FEATURES])
            test.loc[idx, "pred"] = x @ c
            test.loc[idx, "base"] = P.baseline_rate(c, test.loc[idx, "ppg"], test.loc[idx, "opp_ppg"], test.loc[idx, "prior"])
        test["capped"] = P.cap_recency(test["pred"], test["base"])
        out.append(test[["player_id", "position", "season", "week", "fpts_active", "ppg", "capped"]])
    return pd.concat(out, ignore_index=True).dropna(subset=["capped"])


def add_defense_factor_input(rows, stats):
    """defn: how many points the opponent has allowed to this position (last season in full + this season before this
    week) relative to the league over the same games, minus 1. Needs 20+ player-games, else 0."""
    g = stats.groupby(["opponent_team", "position", "season", "week"])["fantasy_points_ppr"].agg(["sum", "count"]).reset_index()
    season_tot = g.groupby(["opponent_team", "position", "season"])[["sum", "count"]].sum()
    g = g.sort_values(["opponent_team", "position", "season", "week"])
    g["cs"] = g.groupby(["opponent_team", "position", "season"])["sum"].cumsum() - g["sum"]
    g["cn"] = g.groupby(["opponent_team", "position", "season"])["count"].cumsum() - g["count"]
    # the league over the same window
    lg_prev = stats.groupby(["position", "season"])["fantasy_points_ppr"].agg(["sum", "count"])
    lg_week = stats.groupby(["position", "season", "week"])["fantasy_points_ppr"].agg(["sum", "count"]).reset_index().sort_values(["position", "season", "week"])
    lg_week["cs"] = lg_week.groupby(["position", "season"])["sum"].cumsum() - lg_week["sum"]
    lg_week["cn"] = lg_week.groupby(["position", "season"])["count"].cumsum() - lg_week["count"]
    gi = g.set_index(["opponent_team", "position", "season", "week"])
    li = lg_week.set_index(["position", "season", "week"])
    defn = []
    for r in rows.itertuples(index=False):
        opp, pos, s, w = r.opponent_team, r.position, int(r.season), int(r.week)
        ps, pn = (season_tot.loc[(opp, pos, s - 1)] if (opp, pos, s - 1) in season_tot.index else (0.0, 0.0))
        cs, cn = (gi.loc[(opp, pos, s, w), ["cs", "cn"]] if (opp, pos, s, w) in gi.index else (0.0, 0.0))
        lps, lpn = lg_prev.loc[(pos, s - 1)] if (pos, s - 1) in lg_prev.index else (0.0, 0.0)
        lcs, lcn = li.loc[(pos, s, w), ["cs", "cn"]] if (pos, s, w) in li.index else (0.0, 0.0)
        n, lgn = pn + cn, lpn + lcn
        defn.append(((ps + cs) / n) / ((lps + lcs) / lgn) - 1.0 if n >= 20 and lgn > 0 else 0.0)
    rows["defn"] = np.clip(defn, -0.4, 0.4)
    return rows


# ---- per-row context --------------------------------------------------------------
def build_player_games(stats):
    out = {}
    for pid, g in stats.sort_values(["season", "week"]).groupby("player_id"):
        recs = [{"season": int(s), "week": int(w), "opponent": o, "points": float(p), "team": t}
                for s, w, o, p, t in zip(g["season"], g["week"], g["opponent_team"], g["fantasy_points_ppr"], g["recent_team"])]
        out[pid] = (recs, [(r["season"], r["week"]) for r in recs])
    return out


def games_before(pg, pid, season, week):
    recs, keys = pg[pid]
    i = bisect.bisect_left(keys, (season, week))
    lo = bisect.bisect_left(keys, (season - history.H2H_SEASONS, 0))
    return recs[lo:i]


def return_states(rows, stats, sched):
    team_wks = {}
    for r in sched[["season", "week", "home_team", "away_team"]].itertuples(index=False):
        for t in (r.home_team, r.away_team):
            team_wks.setdefault((int(r.season), t), []).append(int(r.week))
    for k in team_wks:
        team_wks[k] = sorted(set(team_wks[k]))
    mine = stats.groupby(["player_id", "season"])["week"].apply(lambda s: set(int(x) for x in s)).to_dict()
    out = []
    for r in rows.itertuples(index=False):
        wks = [w for w in team_wks.get((int(r.season), r.recent_team), []) if w < r.week]
        if int(r.week) < 2 or not wks:
            out.append(None)
            continue
        m = mine.get((r.player_id, int(r.season)), set())
        out.append("back1" if wks[-1] not in m else "back2" if len(wks) >= 2 and wks[-2] not in m else "through")
    return out


def old_injury_cells(rows):
    """The shipped method rebuilt on `rows`: median % change vs his own same-season healthy-week baseline, by
    position|body|status, kept at 30+ games."""
    flagged = rows["status"].isin(["Questionable", "Doubtful"]) & rows["body"].notna()
    healthy = rows[~rows["status"].isin(["Questionable", "Doubtful"])].groupby(["player_id", "season"])["fpts_active"].mean().rename("hb")
    f = rows[flagged].merge(healthy, on=["player_id", "season"], how="inner")
    f = f[f["hb"] > 2.0]
    f["pct"] = (f["fpts_active"] - f["hb"]) / f["hb"]
    agg = f.groupby(["position", "body", "status"])["pct"].agg(["size", "median"]).reset_index()
    agg = agg[agg["size"] >= OLD_MIN_N]
    return {f"{r.position}|{r.body}|{r.status}": float(r.median) for r in agg.itertuples(index=False)}


def new_injury_cells(rows):
    """Nested cells of the median (actual / pre-game projection - 1) of listed players who played."""
    f = rows[rows["status"].isin(["Questionable", "Doubtful"]) & (rows["capped"] > 2.0)].copy()
    f["pct"] = f["fpts_active"] / f["capped"] - 1.0
    cells = {}

    def add(keys, g):
        agg = g.groupby(keys).agg(n=("pct", "size"), median=("pct", "median"), act=("fpts_active", "sum"), base=("capped", "sum"))
        for idx, r in agg.iterrows():
            if r["n"] >= IC.MIN_CELL_N:
                idx = idx if isinstance(idx, tuple) else (idx,)
                cells["|".join(str(i) for i in idx)] = {"n": int(r["n"]), "median": round(float(r["median"]), 4),
                                                        "mean": round(float(r["act"] / r["base"] - 1.0), 4)}

    add(["position", "status"], f)
    fb = f[f["body"].notna()]
    add(["position", "status", "body"], fb)
    fp = fb[fb["practice"].notna()]
    add(["position", "status", "body", "practice"], fp)
    fr = fp[fp["ret"].notna()]
    add(["position", "status", "body", "practice", "ret"], fr)
    return cells


def new_injury_pct(table, r, stat="mean"):
    body = r.body if isinstance(r.body, str) else None
    pct, _ = IC.estimate(r.position, r.status, body, r.practice if isinstance(r.practice, str) else None,
                         r.ret if isinstance(r.ret, str) else None, table=table, stat=stat)
    return pct


def ci_of(d, reps=2000):
    d = np.asarray(d, float)
    if len(d) < 5:
        return (float("nan"), float("nan"))
    idx = RNG.integers(0, len(d), size=(reps, len(d)))
    m = d[idx].mean(axis=1)
    return float(np.percentile(m, 2.5)), float(np.percentile(m, 97.5))


def compare(df, cur_col, new_col, mask, label):
    """Paired MAE comparison of two prediction columns on `mask` (also RMSE and mean error, for the record)."""
    d = df[mask]
    e_cur, e_new = (d["fpts_active"] - d[cur_col]).abs(), (d["fpts_active"] - d[new_col]).abs()
    diff = (e_new - e_cur).to_numpy()
    lo, hi = ci_of(diff)
    sq = ((e_new ** 2) - (e_cur ** 2)).to_numpy()
    slo, shi = ci_of(sq)
    sq_by = {int(s_): float(x.mean()) for s_, x in pd.Series(sq, index=d.index).groupby(d["season"])}
    by_season = {int(s): (float(x.mean()), int(len(x))) for s, x in pd.Series(diff, index=d.index).groupby(d["season"])}
    rm = lambda col: float(np.sqrt(((d["fpts_active"] - d[col]) ** 2).mean())) if len(d) else float("nan")
    return {"label": label, "n": int(len(d)), "mae_cur": float(e_cur.mean()), "mae_new": float(e_new.mean()),
            "rmse_cur": rm(cur_col), "rmse_new": rm(new_col),
            "bias_cur": float((d["fpts_active"] - d[cur_col]).mean()) if len(d) else float("nan"),
            "bias_new": float((d["fpts_active"] - d[new_col]).mean()) if len(d) else float("nan"),
            "mse_delta": float(sq.mean()) if len(sq) else float("nan"), "mse_ci": [slo, shi],
            "mse_better_seasons": int(sum(1 for v in sq_by.values() if v < 0)),
            "delta": float(diff.mean()) if len(diff) else float("nan"), "ci": [lo, hi], "by_season": by_season,
            "better_seasons": int(sum(1 for v, n in by_season.values() if v < 0)), "seasons": int(len(by_season))}


def verdict(overall, subset, control=None):
    ok_overall = overall["delta"] <= 0.002 and overall["ci"][1] < 0.01
    share = subset["better_seasons"] / subset["seasons"] if subset["seasons"] else 0.0
    ok_subset = subset["delta"] < 0 and subset["ci"][1] < 0 and share >= 0.60
    ok_control = control is None or (control["delta"] < 0 and control["ci"][1] < 0)
    ok_rmse = subset["rmse_new"] <= subset["rmse_cur"] * 1.01
    return bool(ok_overall and ok_subset and ok_control and ok_rmse), ok_overall, ok_subset, ok_control, ok_rmse


def verdict_mean(overall, subset, vs_none):
    """Gate for the mean-based injury revision (written after run 3, once the median-vs-mean flaw was found: the
    projection is a mean, so squared error is the score that matters for it). ON only if overall MAE is not worse than
    +0.002 (CI upper < +0.01), the affected games' squared error falls with the 95% interval below 0 and in >= 60% of
    seasons, it also beats doing nothing the same way, and its MAE on the affected games is no more than 0.10 worse."""
    ok_overall = overall["delta"] <= 0.002 and overall["ci"][1] < 0.01
    ok_sub = subset["mse_delta"] < 0 and subset["mse_ci"][1] < 0 and subset["mse_better_seasons"] / max(1, subset["seasons"]) >= 0.60
    ok_none = vs_none["mse_delta"] < 0 and vs_none["mse_ci"][1] < 0
    ok_mae = subset["delta"] <= 0.10
    return bool(ok_overall and ok_sub and ok_none and ok_mae), ok_overall, ok_sub, ok_none, ok_mae


def show(r):
    ps = " ".join(f"{s}:{v:+.3f}" for s, (v, n) in sorted(r["by_season"].items()))
    print(f"  {r['label']:<44} n={r['n']:>6}  MAE {r['mae_cur']:.4f} -> {r['mae_new']:.4f}  delta {r['delta']:+.4f} "
          f"[{r['ci'][0]:+.4f}, {r['ci'][1]:+.4f}]  better in {r['better_seasons']}/{r['seasons']} seasons")
    print(f"      RMSE {r['rmse_cur']:.3f} -> {r['rmse_new']:.3f}   squared-error change {r['mse_delta']:+.3f} [{r['mse_ci'][0]:+.3f}, {r['mse_ci'][1]:+.3f}] "
          f"better in {r['mse_better_seasons']}/{r['seasons']} seasons   mean error (actual - predicted) {r['bias_cur']:+.3f} -> {r['bias_new']:+.3f}")
    print(f"      per season: {ps}")


def fit_stage(tr):
    """Slopes fit on `tr` (earlier seasons): the defense stand-in per position and the pooled defender-out slope."""
    bdef = {}
    for pos in POS:
        g = tr[tr["position"] == pos]
        e = g["capped"] * g["defn"]
        bdef[pos] = float((e * (g["fpts_active"] - g["capped"])).sum() / (e * e).sum()) if len(g) > 100 else 0.0
    trp = tr.dropna(subset=["out_share"]).copy()
    trp["p"] = trp["capped"] * np.clip(1.0 + trp["position"].map(bdef) * trp["defn"], 0.8, 1.2) * trp["h2h_cur"]
    if not len(trp):
        return bdef, 0.0
    if EASE_FIT == "ols":
        es = trp["p"] * trp["out_share"]
        return bdef, float((es * (trp["fpts_active"] - trp["p"])).sum() / (es * es).sum()) if (es * es).sum() > 0 else 0.0
    # REVISION 1 (the one allowed) for piece 1b: the first run fit the slope by least squares and the factor made the
    # MAE worse in 9 of 10 seasons (see the log in the report). The score is MAE, so fit the slope to MAE directly,
    # on the training seasons only, through the same cap the app applies.
    grid = np.linspace(-1.0, 1.0, 81)
    act, p, o = trp["fpts_active"].to_numpy(), trp["p"].to_numpy(), trp["out_share"].to_numpy()
    mae = [np.abs(act - p * np.clip(1.0 + b * o, 1 - EASE_CAP, 1 + EASE_CAP)).mean() for b in grid]
    return bdef, float(grid[int(np.argmin(mae))])


# ---- main ---------------------------------------------------------------------------
def run(write=False):
    print("loading raw tables ...")
    stats, snaps, inj, sched, cw = load_raw()
    gsis_to_pfr = dict(zip(cw["gsis_id"], cw["pfr_id"]))
    defense, qb = PC.build_game_tables(snaps, stats)
    print(f"  stats {len(stats)}  defense team-games {len(defense)}  qb team-games {len(qb)}  injuries {len(inj)}")

    print("walk-forward baseline ...")
    rows = walk_forward_base(stats)
    rows = rows.merge(stats[["player_id", "season", "week", "recent_team", "opponent_team"]], on=["player_id", "season", "week"], how="left")
    rows = add_defense_factor_input(rows, stats)

    # injury report for each player-game (the report for that game week, known before it)
    i = inj.copy()
    i["practice"] = i["practice_status"].map(practice_level)
    i["body"] = i["report_primary_injury"].map(body_of)
    i = i.dropna(subset=["gsis_id"]).drop_duplicates(["gsis_id", "season", "week"], keep="last")
    i = i.rename(columns={"gsis_id": "player_id", "report_status": "status"})[["player_id", "season", "week", "status", "practice", "body"]]
    rows = rows.merge(i, on=["player_id", "season", "week"], how="left")
    rows["ret"] = return_states(rows, stats, sched)
    pg = build_player_games(stats)

    # who is listed Out/Doubtful, by pfr id, for every season-week-team
    out_by_season = {}
    oi = inj[inj["report_status"].isin(PC.OUT_STATUSES)].dropna(subset=["gsis_id"])
    for r in oi[["season", "week", "team", "gsis_id"]].itertuples(index=False):
        p = gsis_to_pfr.get(r.gsis_id)
        if p:
            out_by_season.setdefault(int(r.season), {}).setdefault((int(r.week), r.team), set()).add(p)
    tables = {s: PC.Tables(defense, qb, out_by_season.get(s, {})) for s in range(SNAP_FIRST, LAST + 1)}

    # per-row current head-to-head, similarity-weighted head-to-head, defender-out share
    print("matchup similarity for every test game ...")
    cur_f, new_f, n_meet, out_sh, n_eff, back_share = [], [], [], [], [], []
    for r in rows.itertuples(index=False):
        if r.week < MIN_WEEK or r.season < SNAP_FIRST + 2:
            cur_f.append(1.0); new_f.append(1.0); n_meet.append(0); out_sh.append(np.nan); n_eff.append(0.0); back_share.append(np.nan)
            continue
        games = games_before(pg, r.player_id, int(r.season), int(r.week))
        meets = [g for g in games if g["opponent"] == r.opponent_team]
        n_meet.append(len(meets))
        tb = tables[int(r.season)]
        out_sh.append(PC.defense_out_share(tb, r.opponent_team, r.season, r.week) if r.opponent_team else np.nan)
        if len(meets) >= history.H2H_MIN_GAMES:
            f_cur = history.h2h_factor(games, r.opponent_team, r.capped, current=int(r.season))
            ctx = PC.meetings_context(games, r.opponent_team, r.recent_team, r.season, r.week, tb)
            f_new, ne = PC.weighted_h2h(games, r.opponent_team, r.capped, ctx["weights"] if ctx else {}, current=int(r.season))
            bs = [x["share"] for x in ctx["rows"] if x["share"] is not None] if ctx else []
            cur_f.append(f_cur); new_f.append(f_new); n_eff.append(ne); back_share.append(float(np.mean(bs)) if bs else np.nan)
        else:
            cur_f.append(1.0); new_f.append(1.0); n_eff.append(0.0); back_share.append(np.nan)
    rows["h2h_cur"], rows["h2h_new"], rows["n_meet"], rows["out_share"] = cur_f, new_f, n_meet, out_sh
    rows["n_eff"], rows["back_share"] = n_eff, back_share

    # ---- walk-forward predictions ----
    rows = rows[rows["capped"] > 0].copy()
    pred = {k: np.full(len(rows), np.nan) for k in ("none", "cur", "p1", "p2", "p2m", "p1b", "cur_noh2h", "p1b_shuf", "p2_generic")}
    ease = np.full(len(rows), 1.0)
    old_f, new_inj_f = np.ones(len(rows)), np.ones(len(rows))
    info = {"beta_def": {}, "beta_ease": {}}
    rows = rows.reset_index(drop=True)
    for t in TEST_SEASONS:
        tr = rows[(rows["season"] < t) & (rows["week"] >= MIN_WEEK)]
        te_idx = rows.index[(rows["season"] == t) & (rows["week"] >= MIN_WEEK)]
        te = rows.loc[te_idx]
        bdef, beta_e = fit_stage(tr)
        fdef = np.clip(1.0 + te["position"].map(bdef) * te["defn"], 0.8, 1.2)
        p0 = te["capped"] * fdef
        old_cells = old_injury_cells(tr)
        new_cells = new_injury_cells(tr)
        trg = tr[tr["capped"] > 2.0]
        generic = (trg["fpts_active"] / trg["capped"] - 1.0).groupby(trg["position"]).median().to_dict()
        info["beta_def"][t], info["beta_ease"][t] = bdef, beta_e
        tp_idx = te.index
        f_old = np.array([1.0 + old_cells.get(f"{r.position}|{r.body}|{r.status}", 0.0) if (r.status in ("Questionable", "Doubtful") and isinstance(r.body, str)) else 1.0
                          for r in te.itertuples(index=False)])
        f_new = np.array([1.0 + new_injury_pct(new_cells, r, "median") if r.status in ("Questionable", "Doubtful") else 1.0 for r in te.itertuples(index=False)])
        f_newm = np.array([1.0 + new_injury_pct(new_cells, r, "mean") if r.status in ("Questionable", "Doubtful") else 1.0 for r in te.itertuples(index=False)])
        e_f = np.clip(1.0 + beta_e * te["out_share"].fillna(0.0), 1.0 - EASE_CAP, 1.0 + EASE_CAP)
        base_cur = p0 * te["h2h_cur"] * f_old
        shuf = te["out_share"].fillna(0.0).groupby([te["season"], te["week"]]).transform(lambda x: RNG.permutation(x.to_numpy()))
        e_shuf = np.clip(1.0 + beta_e * shuf, 1.0 - EASE_CAP, 1.0 + EASE_CAP)
        flagged_body = (te["status"].isin(["Questionable", "Doubtful"]) & te["body"].map(lambda b: isinstance(b, str))).to_numpy()
        f_gen = np.where(flagged_body, 1.0 + te["position"].map(generic).fillna(0.0), 1.0)
        pred["p1b_shuf"][te_idx] = base_cur * e_shuf
        pred["p2_generic"][te_idx] = p0 * te["h2h_cur"] * f_gen
        pred["none"][te_idx] = p0
        pred["cur_noh2h"][te_idx] = p0 * f_old
        pred["cur"][te_idx] = base_cur
        pred["p1"][te_idx] = p0 * te["h2h_new"] * f_old
        pred["p2"][te_idx] = p0 * te["h2h_cur"] * f_new
        pred["p2m"][te_idx] = p0 * te["h2h_cur"] * f_newm
        pred["p1b"][te_idx] = base_cur * e_f
        old_f[te_idx], new_inj_f[te_idx], ease[te_idx] = f_old, f_new, e_f
    for k, v in pred.items():
        rows[f"pred_{k}"] = v
    rows["f_old"], rows["f_new"], rows["f_ease"] = old_f, new_inj_f, ease
    if DUMP:
        rows.drop(columns=["practice"], errors="ignore").assign(practice=rows["practice"]).to_parquet(DUMP)
    T = rows[rows["season"].isin(TEST_SEASONS) & (rows["week"] >= MIN_WEEK) & rows["pred_cur"].notna()]
    print(f"\ntest games: {len(T)} across {T['season'].nunique()} seasons {min(TEST_SEASONS)}-{max(TEST_SEASONS)}")
    print(f"baseline MAE (base x defense only, no h2h, no injury): {(T['fpts_active'] - T['pred_none']).abs().mean():.4f}")

    results = {}
    # -------- piece 1a
    print("\n== PIECE 1a: roster-aware past matchups (replaces the plain head-to-head factor)")
    overall = compare(T, "pred_cur", "pred_p1", T.index == T.index, "all games")
    sub = (T["n_meet"] >= 2).to_numpy()
    subset = compare(T, "pred_cur", "pred_p1", sub, "2+ past meetings (the affected games)")
    changed = compare(T, "pred_cur", "pred_p1", sub & ((T["h2h_new"] - T["h2h_cur"]).abs() > 0.0005).to_numpy(), "2+ meetings and the factor moved")
    plain = compare(T, "pred_none", "pred_cur", sub, "reference: plain h2h vs NO h2h, 2+ meetings")
    for r in (overall, subset, changed, plain):
        show(r)
    on, ok_o, ok_s, _, ok_r = verdict(overall, subset)
    results["roster_h2h"] = {"on": on, "overall": overall, "subset": subset, "changed": changed, "ok_overall": ok_o, "ok_subset": ok_s, "ok_rmse": ok_r}
    print(f"  -> ON: {on} (overall ok {ok_o}, subset ok {ok_s}, rmse ok {ok_r}); mean similarity weight on affected games "
          f"{(T.loc[sub, 'n_eff'] / T.loc[sub, 'n_meet']).mean():.2f}; mean defenders-back share {T['back_share'].mean():.2f}")

    # -------- piece 1b
    print("\n== PIECE 1b: opponent's key defenders out -> defense factor eases (applied on top of the current method)")
    overall = compare(T, "pred_cur", "pred_p1b", T.index == T.index, "all games")
    aff = (T["out_share"].fillna(0.0) >= 0.10).to_numpy()
    subset = compare(T, "pred_cur", "pred_p1b", aff, "key defenders out (>=10% of core snaps)")
    control = compare(T, "pred_p1b_shuf", "pred_p1b", T.index == T.index,
                      "CONTROL (all games): real out_share vs shuffled within season-week")
    for r in (overall, subset, control):
        show(r)
    on, ok_o, ok_s, ok_c, ok_r = verdict(overall, subset, control)
    results["defense_ease"] = {"on": on, "overall": overall, "subset": subset, "control": control, "ok_overall": ok_o, "ok_subset": ok_s,
                               "ok_control": ok_c, "ok_rmse": ok_r,
                               "beta_by_test_season": {str(k): round(v, 3) for k, v in info["beta_ease"].items()}}
    print(f"  -> ON: {on} (overall ok {ok_o}, subset ok {ok_s}, beats control {ok_c}, rmse ok {ok_r}); fitted slopes by test season: "
          + " ".join(f"{k}:{v:+.2f}" for k, v in info["beta_ease"].items()))

    # -------- piece 2
    print("\n== PIECE 2: Questionable players, practice + return state (replaces the old position+body+status median)")
    q = (T["status"] == "Questionable").to_numpy()
    qb_ = q & T["body"].notna().to_numpy()
    print(" -- original design (cells hold the MEDIAN % change), gate as pre-registered + control:")
    overall = compare(T, "pred_cur", "pred_p2", T.index == T.index, "all games")
    subset = compare(T, "pred_cur", "pred_p2", qb_, "Questionable, body part known, played")
    qall = compare(T, "pred_cur", "pred_p2", q, "Questionable, played (any)")
    dsub = compare(T, "pred_cur", "pred_p2", (T["status"] == "Doubtful").to_numpy(), "Doubtful, played")
    for r in (overall, subset, qall, dsub):
        show(r)
    ref2 = compare(T, "pred_none", "pred_cur_noh2h", qb_, "reference: OLD factor vs no injury factor (neg = old helps)")
    show(ref2)
    refn = compare(T, "pred_none", "pred_p2", qb_, "reference: median-cells factor vs no injury factor")
    show(refn)
    control = compare(T, "pred_p2_generic", "pred_p2", qb_, "CONTROL: median cells vs only the position-wide median offset")
    show(control)
    gen_vs_old = compare(T, "pred_cur", "pred_p2_generic", qb_, "reference: position-wide median offset alone vs the OLD factor")
    show(gen_vs_old)
    on0, ok_o, ok_s, ok_c, ok_r = verdict(overall, subset, control)
    print(f"  -> original design ON: {on0} (overall ok {ok_o}, subset ok {ok_s}, beats control {ok_c}, rmse ok {ok_r})")
    print(" -- REVISION 1 (the one allowed): cells hold the MEAN % change (sum actual / sum projected - 1); gate = verdict_mean:")
    overall_m = compare(T, "pred_cur", "pred_p2m", T.index == T.index, "all games")
    subset_m = compare(T, "pred_cur", "pred_p2m", qb_, "Questionable, body part known, played")
    vs_none = compare(T, "pred_none", "pred_p2m", qb_, "CONTROL: mean cells vs no injury factor at all")
    vs_cells = compare(T, "pred_p2m", "pred_p2", qb_, "reference: median cells vs mean cells")
    for r in (overall_m, subset_m, vs_none, vs_cells):
        show(r)
    on, ok_o, ok_s, ok_c, ok_r = verdict_mean(overall_m, subset_m, vs_none)
    results["injury_refine"] = {"on": on, "overall": overall_m, "subset": subset_m, "vs_none": vs_none,
                                "ok_overall": ok_o, "ok_subset_mse": ok_s, "ok_beats_none": ok_c, "ok_mae_guard": ok_r,
                                "original_median_design": {"on": on0, "overall": overall, "subset": subset, "qall": qall, "control": control,
                                                           "old_vs_none": ref2, "generic_vs_old": gen_vs_old}}
    print(f"  -> mean-cell revision ON: {on} (overall MAE ok {ok_o}, subset squared error ok {ok_s}, beats no-factor {ok_c}, MAE guard {ok_r})")
    # by return state / practice for the record
    print("  affected games by return state:", T.loc[qb_, "ret"].value_counts(dropna=False).to_dict())
    print("  affected games by practice:", T.loc[qb_, "practice"].value_counts(dropna=False).to_dict())

    if not write:
        return results
    # ---- final tables: fit on every season with a baseline (these are fits; the flags come from the walk-forward above)
    allr = rows[rows["week"] >= MIN_WEEK]
    cells = new_injury_cells(allr)
    _, beta_all = fit_stage(allr)
    seasons_roster = {LAST - 2, LAST - 1, LAST}
    nd, nq = PC.save_rosters(defense, qb, seasons_roster)
    with open(IC.FACTORS_PATH, "w") as f:
        json.dump({"generated_at": dt.datetime.now().isoformat(timespec="seconds"), "k": IC.SHRINK_K,
                   "seasons": [FIRST_BASE, LAST], "method": "mean (sum actual / sum walk-forward pre-game projection - 1) and median of listed players "
                   "who played, nested position|status|body|practice|return, min 8 games per cell", "cells": cells}, f, indent=1, sort_keys=True)
    pieces = {
        "roster_h2h": {"on": results["roster_h2h"]["on"]},
        "defense_ease": {"on": results["defense_ease"]["on"], "beta": {p: round(beta_all, 3) for p in POS}, "cap": EASE_CAP},
        # LEAD OVERRIDE (2026-12-18): on although the gate above says off; see engine/injury_context.py. The gate result stays recorded.
        "injury_refine": {"on": True, "gate_on": results["injury_refine"]["on"], "override": "lead, 2026-12-18",
                          "reason": "Projections are means, so the old median cut is the wrong statistic. The mean-based cells beat the live factor on squared error (-1.47 [-2.45, -0.50], better in 8/10 seasons) with bias +0.06 vs +0.15.",
                          "limits": "Pre-registered gate said OFF (does not beat no injury factor: squared-error change -0.54 [-1.43, +0.39]). MAE gain over live not significant (-0.058 [-0.124, +0.008]). Seasons 2016-2025 were reused for this decision. Questionable only; Doubtful keeps the old table.",
                          "switch_back": "set on to false"},
    }
    with open(PC.PARAMS_PATH, "w") as f:
        json.dump({"generated_at": dt.datetime.now().isoformat(timespec="seconds"), "test_seasons": TEST_SEASONS,
                   "rule": "ON only if overall MAE delta<=+0.002 and CI upper<+0.01; subset MAE delta<0 with CI upper<0 and better in >=60% of seasons; beats its control (CI upper<0); subset RMSE no more than 1% worse",
                   "pieces": pieces, "backtest": results, "roster_file_counts": [nd, nq]}, f, indent=1, default=str)
    print(f"\nwrote {PC.PARAMS_PATH}, {IC.FACTORS_PATH} ({len(cells)} cells), {PC.ROSTERS_PATH} ({nd} team-games)")
    return results


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--dump", help="also save the scored test rows to this parquet path")
    a = ap.parse_args()
    DUMP = a.dump
    run(a.write)
