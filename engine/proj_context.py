"""
ROSTER-AWARE PAST MATCHUPS
==========================
engine/history.h2h_factor weighs every past meeting with an opponent the same, even when almost nobody who played
in that game is still there. This module scores how much a past meeting still resembles the one coming up, so a
meeting against a defense that has turned over (or with a different QB or team) counts for little.

Each past meeting m of player P against opponent O is compared with the upcoming game g (season S, week W):

  defense   O's top CORE_N defenders in m by defensive-snap share (nflverse snap counts), and what share of
            those snaps belongs to defenders who (a) played for O in O's last PRESENT_GAMES games before g
            with at least PRESENT_MIN_SHARE of the snaps and (b) are not listed Out/Doubtful in week W's report.
  team      P's team in m against P's team now.
  QB        the QB who threw the most passes for his team in m against the one who did in his team's latest
            game before g (only compared when the team is the same).

    weight = (SIM_FLOOR + (1 - SIM_FLOOR) x defenders_back_share)
             x (1 if same team else TEAM_CHANGED_W)
             x (1 if same QB (or team changed) else QB_CHANGED_W)

Anything not known (no snap data for that meeting, fewer than MIN_CURRENT_GAMES of O's games this season, ...) leaves
that part of the weight at 1.0, so with no roster data the result is exactly engine/history.h2h_factor. Everything
read is from games before g plus week W's pre-game injury report.

The weighted factor is the same formula as history.h2h_factor with the weights in it: weighted average over his
average in the same seasons, shrunk by the effective number of meetings (sum of the weights), capped.

A second, separate test lives here too: when O's key defenders are out this week, does the defense factor ease?
Both pieces are switched on or off by engine/proj_context_params.json, which scripts/proj_context_tuner.py writes
from its walk-forward backtest. The constants below were fixed before that backtest was run and are not tuned.
"""
import gzip
import json
import os
import threading
import time

from . import history

HERE = os.path.dirname(os.path.abspath(__file__))
PARAMS_PATH = os.path.join(HERE, "proj_context_params.json")
ROSTERS_PATH = os.path.join(HERE, "proj_context_rosters.json.gz")

CORE_N = 11               # defenders compared per meeting
PRESENT_GAMES = 3         # opponent games before this one that define "on that defense now"
PRESENT_MIN_SHARE = 0.20  # defensive-snap share that counts as having played in one of those games
MIN_CURRENT_GAMES = 2     # fewer opponent games than this this season: no read on the current defense
SIM_FLOOR = 0.20          # weight a meeting keeps when none of its defenders are back
TEAM_CHANGED_W = 0.30
QB_CHANGED_W = 0.60
OUT_STATUSES = ("Out", "Doubtful")

_LOCK = threading.Lock()
_PARAMS = None
_ROSTERS = None
_LIVE = {}
_LIVE_LIMIT = 6


# ---- switches written by the tuner -------------------------------------------
def params():
    """{"roster_h2h": {"on": bool, ...}, "defense_ease": {"on": bool, "beta": ...}, "injury_refine": {...}} or {}."""
    global _PARAMS
    if _PARAMS is None:
        try:
            with open(PARAMS_PATH) as f:
                _PARAMS = json.load(f).get("pieces", {})
        except (OSError, ValueError):
            _PARAMS = {}
    return _PARAMS


def piece_on(name):
    return bool((params().get(name) or {}).get("on"))


# ---- pure pieces (the tuner backtests exactly these) -------------------------
def core_defenders(shares, n=CORE_N):
    """{player: snap share} for the n defenders with the biggest share."""
    top = sorted(shares.items(), key=lambda kv: -kv[1])[:n]
    return {p: float(s) for p, s in top if s and s > 0}


def present_now(recent_games):
    """Defenders who took PRESENT_MIN_SHARE of the snaps in at least one of the recent games.
    recent_games: [{player: share}] (newest game(s) before the one being projected)."""
    out = set()
    for g in recent_games:
        out.update(p for p, s in g.items() if s >= PRESENT_MIN_SHARE)
    return out


def current_core(recent_games, n=CORE_N):
    """The defense as it is now: average snap share over the recent games, top n."""
    if not recent_games:
        return {}
    tot = {}
    for g in recent_games:
        for p, s in g.items():
            tot[p] = tot.get(p, 0.0) + s
    return core_defenders({p: v / len(recent_games) for p, v in tot.items()}, n)


def defense_overlap(past_core, present, out):
    """(share, n_back, n_total) for one past meeting: the share of its core defenders' snaps that belongs to
    players still on the defense and expected to play; share is None when there is no past core."""
    if not past_core:
        return None, 0, 0
    tot = sum(past_core.values())
    if tot <= 0:
        return None, 0, 0
    back = [p for p in past_core if p in present and p not in out]
    return sum(past_core[p] for p in back) / tot, len(back), len(past_core)


def meeting_weight(back_share, same_team, same_qb):
    """Weight of one past meeting in [SIM_FLOOR*..., 1]. Unknown parts (None) leave their factor at 1."""
    w = 1.0 if back_share is None else SIM_FLOOR + (1.0 - SIM_FLOOR) * back_share
    if same_team is False:
        return w * TEAM_CHANGED_W
    if same_qb is False:
        w *= QB_CHANGED_W
    return w


def weighted_h2h(games, opponent, baseline_ppg, weights, current=None):
    """history.h2h_factor with a weight per meeting.

    weights: {(season, week): w} for the meetings against `opponent`; a meeting missing from it counts 1.0.
    Returns (factor, n_eff) where n_eff is the sum of the weights. Same window, minimum meetings, shrink and cap as
    history.h2h_factor, so all weights 1.0 gives its exact answer."""
    games = history._recent(games, current)
    mine = [g for g in games if g["opponent"] == opponent]
    if len(mine) < history.H2H_MIN_GAMES or not baseline_ppg or baseline_ppg <= 0:
        return 1.0, 0.0
    seasons = {g["season"] for g in mine}
    same = [g["points"] for g in games if g["season"] in seasons]
    ref = sum(same) / len(same) if same else baseline_ppg
    if ref <= 0:
        return 1.0, 0.0
    w = [weights.get((g["season"], g["week"]), 1.0) for g in mine]
    n_eff = float(sum(w))
    if n_eff <= 0:
        return 1.0, 0.0
    raw = (sum(wi * g["points"] for wi, g in zip(w, mine)) / n_eff) / ref - 1.0
    shrink = n_eff / (n_eff + history.H2H_SHRINK)
    return round(1.0 + max(-history.H2H_CAP, min(history.H2H_CAP, raw * shrink)), 3), n_eff


def build_game_tables(snaps, stats):
    """Per-game lookup tables from nflverse snap counts and weekly stats (regular season only).

    returns ({(season, week, team): {pfr_id: defensive snap share}}, {(season, week, team): gsis QB id})"""
    defense, qb = {}, {}
    if snaps is not None and len(snaps):
        s = snaps[(snaps["game_type"] == "REG") & (snaps["defense_snaps"] > 0)] if "game_type" in snaps.columns else snaps
        for r in s[["season", "week", "team", "pfr_player_id", "defense_pct"]].itertuples(index=False):
            if r.defense_pct == r.defense_pct and r.pfr_player_id:
                defense.setdefault((int(r.season), int(r.week), r.team), {})[r.pfr_player_id] = float(r.defense_pct)
    if stats is not None and len(stats):
        q = stats[(stats["position"] == "QB") & (stats["attempts"].fillna(0) >= 5)]
        if "season_type" in q.columns:
            q = q[q["season_type"] == "REG"]
        q = q.sort_values("attempts", ascending=False).drop_duplicates(["season", "week", "recent_team"])
        for r in q[["season", "week", "recent_team", "player_id"]].itertuples(index=False):
            qb[(int(r.season), int(r.week), r.recent_team)] = r.player_id
    return defense, qb


# ---- compact past-season file -----------------------------------------------
def save_rosters(defense, qb, seasons, path=ROSTERS_PATH):
    """Write the core defenders and the QB of every team-game in `seasons` (the tuner calls this)."""
    out = {"seasons": sorted(seasons), "core_n": CORE_N, "def": {}, "qb": {}}
    for (s, w, t), shares in defense.items():
        if s in seasons:
            out["def"][f"{s}|{w}|{t}"] = {p: round(v, 3) for p, v in core_defenders(shares).items()}
    for (s, w, t), p in qb.items():
        if s in seasons:
            out["qb"][f"{s}|{w}|{t}"] = p
    with gzip.open(path, "wt") as f:
        json.dump(out, f, separators=(",", ":"))
    return len(out["def"]), len(out["qb"])


def _rosters():
    global _ROSTERS
    if _ROSTERS is None:
        try:
            with gzip.open(ROSTERS_PATH, "rt") as f:
                _ROSTERS = json.load(f)
        except (OSError, ValueError):
            _ROSTERS = {"def": {}, "qb": {}, "seasons": []}
    return _ROSTERS


# ---- the tables a comparison reads ------------------------------------------
class Tables:
    """What a comparison needs, keyed by (season, week, team): defenders' snap shares, the QB, and who is listed
    out this week. The tuner builds one for all seasons; at request time `runtime_tables` builds one from the compact
    past-season file plus this season's live data."""

    def __init__(self, defense, qb, out_pfr):
        self.defense = defense        # {(season, week, team): {pfr_id: share}}
        self.qb = qb                  # {(season, week, team): gsis_id}
        self.out_pfr = out_pfr        # {(week, team): {pfr_id}} for the season being projected
        self.weeks = {}
        for (s, w, t) in defense:
            self.weeks.setdefault((s, t), []).append(w)
        for k in self.weeks:
            self.weeks[k].sort()

    def games_before(self, season, team, week):
        return [w for w in self.weeks.get((int(season), team), []) if w < week]

    def shares(self, season, week, team):
        return self.defense.get((int(season), int(week), team))

    def core(self, season, week, team):
        sh = self.shares(season, week, team)
        return core_defenders(sh) if sh else None

    def qb_of(self, season, week, team):
        return self.qb.get((int(season), int(week), team))


class _RuntimeTables(Tables):
    """Past seasons come from the compact file, the current season from live data."""

    def __init__(self, season, defense, qb, out_pfr):
        super().__init__(defense, qb, out_pfr)
        self.season = int(season)
        self.complete, self.refresh_at = False, 0.0     # set by runtime_tables

    def core(self, season, week, team):
        if int(season) == self.season:
            return super().core(season, week, team)
        return _rosters()["def"].get(f"{int(season)}|{int(week)}|{team}")

    def qb_of(self, season, week, team):
        if int(season) == self.season:
            return super().qb_of(season, week, team)
        return _rosters()["qb"].get(f"{int(season)}|{int(week)}|{team}")


OUT_TTL = 3600       # seconds between re-reads of the injury report
RETRY_TTL = 600      # seconds before a failed build is tried again


def _out_list(season, force=False):
    """{(week, team): {pfr_id}} of players listed Out/Doubtful on the weekly injury report. force=True downloads the
    report again: without it data.load_injuries hands back the copy this process already holds, however old."""
    from . import data
    cw = data.load_pfr_crosswalk()
    gsis_to_pfr = dict(zip(cw["gsis_id"], cw["pfr_id"]))
    inj = data.load_injuries(season, force=force)
    inj = inj[inj["report_status"].isin(OUT_STATUSES)]
    out = {}
    for r in inj[["week", "team", "gsis_id"]].itertuples(index=False):
        if r.gsis_id in gsis_to_pfr:
            out.setdefault((int(r.week), r.team), set()).add(gsis_to_pfr[r.gsis_id])
    return out


def _refresh_out(tables, season):
    try:
        tables.out_pfr = _out_list(season, force=True)
    except Exception as e:
        print(f"[proj_context] injury report not refreshed ({e})")


def _in_background(fn, *args):
    threading.Thread(target=fn, args=args, daemon=True).start()


def runtime_tables(season, bundle):
    """Tables for the season being projected from the data already on disk for the bundle: snap counts, this
    season's weekly stats and the weekly injury report. The game tables are cached per (season, newest week). The
    out-list is re-read every OUT_TTL, because a week's report only fills in from Wednesday to Friday, after the
    tables for it were built. A failure leaves the tables empty (the caller then keeps the plain head-to-head) and is
    tried again after RETRY_TTL instead of being kept all week."""
    wk = bundle.get("wk") if bundle is not None else None
    newest = int(wk["week"].max()) if wk is not None and len(wk) else 0
    key = (int(season), newest)
    now = time.time()
    with _LOCK:
        hit = _LIVE.get(key)
        if hit is not None:
            if now < hit.refresh_at:
                return hit
            hit.refresh_at = now + (OUT_TTL if hit.complete else RETRY_TTL)   # this caller does it; the rest use `hit`
    if hit is not None and hit.complete:
        _in_background(_refresh_out, hit, season)         # no request waits on the download
        return hit
    defense, qb, out, complete = {}, {}, {}, False
    try:
        from . import data
        stats = wk.assign(season=int(season)) if wk is not None and "season" not in wk.columns else wk
        defense, qb = build_game_tables(data.load_snap_counts(season), stats)
        out = _out_list(season)
        complete = True
    except Exception as e:
        print(f"[proj_context] live roster tables unavailable ({e})")
    val = _RuntimeTables(season, defense, qb, out)
    val.complete, val.refresh_at = complete, now + (OUT_TTL if complete else RETRY_TTL)
    with _LOCK:
        if len(_LIVE) >= _LIVE_LIMIT:
            _LIVE.clear()
        _LIVE[key] = val
    return val


def defense_out_share(tables, opponent, season, week):
    """Share of the opponent's current core defenders (snap-share weighted, over its last PRESENT_GAMES games before
    `week`) who are listed Out/Doubtful for `week`; None when there is no read on its current defense."""
    wks = tables.games_before(int(season), opponent, int(week))[-PRESENT_GAMES:]
    if len(wks) < MIN_CURRENT_GAMES:
        return None
    core_now = current_core([tables.shares(int(season), w, opponent) or {} for w in wks])
    tot = sum(core_now.values())
    if tot <= 0:
        return None
    out_pfr = tables.out_pfr.get((int(week), opponent), set())
    return sum(s for p, s in core_now.items() if p in out_pfr) / tot


def meetings_context(games, opponent, team, season, week, tables):
    """Similarity of each past meeting with `opponent` to the game in `week` of `season`.

    games: [{season, week, opponent, points, team?}]; `team` is his team now; `tables` a Tables.
    Returns {"weights": {(season, week): w}, "rows": [per-meeting detail], "out_share": share of the opponent's
    current core listed Out/Doubtful or None, "have_def": bool, "qb_now": gsis or None}, or None with no meetings."""
    if season is None or week is None or not opponent:
        return None
    season, week = int(season), int(week)
    # only games played before this one: a meeting at or after it is the future, whatever the caller passed
    meets = [g for g in history._recent(games, season) if g["opponent"] == opponent and (g["season"], g["week"]) < (season, week)]
    if not meets:
        return None
    recent_wks = tables.games_before(season, opponent, week)[-PRESENT_GAMES:]
    out_pfr = tables.out_pfr.get((week, opponent), set())
    have_def = len(recent_wks) >= MIN_CURRENT_GAMES
    recent = [tables.shares(season, w, opponent) or {} for w in recent_wks] if have_def else []
    present = present_now(recent)
    out_share = defense_out_share(tables, opponent, season, week)
    my_wks = tables.games_before(season, team, week) if team else []
    qb_now = tables.qb_of(season, my_wks[-1], team) if my_wks else None
    weights, rows = {}, []
    for g in meets:
        past = tables.core(g["season"], g["week"], opponent) if have_def else None
        share, n_back, n_tot = defense_overlap(past, present, out_pfr)
        then_team = g.get("team")
        same_team = None if not then_team or not team else (then_team == team)
        same_qb = None
        if same_team:
            q_then = tables.qb_of(g["season"], g["week"], then_team)
            if q_then and qb_now:
                same_qb = (q_then == qb_now)
        w = meeting_weight(share, same_team, same_qb)
        weights[(g["season"], g["week"])] = w
        rows.append({"season": g["season"], "week": g["week"], "weight": round(w, 3), "defenders_back": n_back,
                     "defenders_total": n_tot, "same_team": same_team, "same_qb": same_qb, "share": share})
    return {"weights": weights, "rows": rows, "out_share": out_share, "have_def": have_def, "qb_now": qb_now,
            "opponent": opponent}


MAX_NOTE = 90      # the longest sentence the UI gets


def context_payload(ctx, applied, factor_plain, factor_roster):
    """The short explanation block for the UI, or None when there is nothing honest to say."""
    if not ctx or not ctx["rows"]:
        return None
    rows = ctx["rows"]
    last = rows[-1]
    known = [r for r in rows if r["share"] is not None]
    w_avg = sum(r["weight"] for r in rows) / len(rows)
    qb_changed = None if last["same_qb"] is None and last["same_team"] is not False else (
        True if last["same_team"] is False or last["same_qb"] is False else False)
    n = len(rows)
    opp = ctx.get("opponent") or "them"
    first = min(r["season"] for r in rows)
    note = f"Faced {opp} {n} times since {first}." if n != 1 else f"Faced {opp} once ({first}); too few to count."
    extra = []
    if known:
        extra.append(f"{last['defenders_back']} of their {last['defenders_total']} main defenders "
                     f"{'is' if last['defenders_back'] == 1 else 'are'} back.")
    if last["same_team"] is False:
        extra.append("He was on another team then.")
    elif last["same_qb"] is False:
        extra.append("New QB since.")
    out_share = ctx.get("out_share")
    if out_share is not None and out_share >= 0.10:
        extra.append("Key defenders are out.")
    for e in extra:                                  # one short line: add a clause only while it still fits
        if len(note) + 1 + len(e) <= MAX_NOTE:
            note += " " + e
    return {"games": n, "weight": round(w_avg, 2), "defenders_back": last["defenders_back"] if known else None,
            "defenders_total": last["defenders_total"] if known else None, "qb_changed": qb_changed,
            "factor": factor_roster if applied else factor_plain, "applied": bool(applied) and n >= history.H2H_MIN_GAMES,
            "note": note}


def h2h(games, opponent, baseline_ppg, team, season, week, bundle):
    """(factor, matchup_context) for one upcoming game: the head-to-head multiplier to use and the short explanation
    block. With the roster-aware piece off, or no roster data, the factor is exactly history.h2h_factor."""
    plain = history.h2h_factor(games, opponent, baseline_ppg, current=season)
    on = piece_on("roster_h2h")
    try:
        mc = meetings_context(games, opponent, team, season, week, runtime_tables(season, bundle))
        if not mc:
            return plain, None
        roster, _ = weighted_h2h(games, opponent, baseline_ppg, mc["weights"], current=season)
    except Exception as e:   # never let context break a projection
        print(f"[proj_context] matchup context skipped ({e})")
        return plain, None
    return (roster if on else plain), context_payload(mc, on, plain, roster)


def defense_ease(position_beta, out_share):
    """Multiplier from the opponent's key defenders being out: 1 + beta x share of the core out, within the cap
    stored with the fitted beta. 1.0 when the piece is off or nothing is known."""
    p = params().get("defense_ease") or {}
    if not p.get("on") or out_share is None:
        return 1.0
    beta = (p.get("beta") or {}).get(position_beta)
    if beta is None:
        return 1.0
    cap = float(p.get("cap", 0.06))
    return round(1.0 + max(-cap, min(cap, float(beta) * out_share)), 3)
