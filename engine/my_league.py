"""
MY LEAGUE — the "where does everyone stand" tab
================================================
One payload for the My League tab: standings with a live playoff line, the
playoff picture, power rankings, every team's roster strengths, league activity
(trades and adds/drops with a quick grade), a weekly recap and a trade
look-back with a per-manager report card.

Everything here is computed from the league's own data: Sleeper rosters, the
weekly matchups (real points per player) and the transactions feed, plus the
app's existing player values (the same ones the Trade tab uses). Nothing is
invented. When a number can't be computed (a league that hasn't started, an
ESPN field we don't get) the section says so in `unavailable` instead.

The maths is pure functions (no network) so it can be tested with small fake
leagues; `build_sleeper` / `build_espn` do the fetching and call them.
"""

import math
import threading
import time
from concurrent.futures import ThreadPoolExecutor

import numpy as np

from . import lineup as lineup_layer, optimizer
from .flight import FLIGHT

CACHE_TTL = 300
_CACHE = {}                 # (platform, league_id) -> (computed_at, payload)
_CACHE_LOCK = threading.Lock()

BENCH_SLOTS = ("BN", "IR", "TAXI")
GRADES = ["A+", "A", "A-", "B+", "B", "B-", "C+", "C", "C-", "D", "F"]


# ------------------------------------------------------------ small helpers ----
def _f(v, d=1):
    return None if v is None else round(float(v), d)


def _wins(t):
    return t["wins"] + 0.5 * t["ties"]


def _games(t):
    return t["wins"] + t["losses"] + t["ties"]


def _pct(t):
    g = _games(t)
    return _wins(t) / g if g else 0.0


def grade_from_share(share):
    """Letter for one side of a two-sided comparison: `share` is that side's part of
    the total value that changed hands (0.5 is dead even)."""
    if share is None:
        return None
    for floor, g in ((0.70, "A+"), (0.64, "A"), (0.60, "A-"), (0.56, "B+"), (0.53, "B"),
                     (0.50, "B-"), (0.47, "C+"), (0.44, "C"), (0.40, "C-"), (0.33, "D")):
        if share >= floor:
            return g
    return "F"


def grade_points(g):
    return None if g not in GRADES else (len(GRADES) - 1 - GRADES.index(g))


def grade_from_average_share(shares):
    shares = [s for s in shares if s is not None]
    return grade_from_share(sum(shares) / len(shares)) if shares else None


# ---------------------------------------------------------------- standings ----
def rank_teams(teams, seed_by_points=False):
    """Teams in seed order: win percentage, then points scored (Sleeper's default
    tiebreak). With `seed_by_points` the league seeds by points scored alone."""
    if seed_by_points:
        return sorted(teams, key=lambda t: (-t["pf"], t["roster_id"]))
    return sorted(teams, key=lambda t: (-_pct(t), -t["pf"], t["roster_id"]))


def clinch_flags(rows, n, all_done):
    """{roster_id: 'clinched' | 'eliminated' | None}, only where the arithmetic proves it.

    Every team's wins can only go up, so:
      * eliminated: at least `n` other teams already have MORE wins than this team could
        reach by winning out (equal wins would be a tiebreak, which is not proof);
      * clinched: fewer than `n` other teams could even TIE this team's wins today if they
        won out, so at most n-1 can finish ahead of it, even if it loses every game left.
    Once nobody has a game left the standings are final and seeds decide it.
    """
    out = {}
    for t in rows:
        if t.get("rem") is None:
            out[t["roster_id"]] = None
            continue
        others = [o for o in rows if o is not t]
        if all_done:
            out[t["roster_id"]] = "clinched" if t["rank"] <= n else "eliminated"
            continue
        reach = t["w"] + t["rem"]
        if sum(1 for o in others if o["w"] > reach) >= n:
            out[t["roster_id"]] = "eliminated"
        elif sum(1 for o in others if o["w"] + o["rem"] >= t["w"]) < n:
            out[t["roster_id"]] = "clinched"
        else:
            out[t["roster_id"]] = None
    return out


def build_standings(teams, playoff_teams, reg_weeks, seed_by_points=False):
    """Ranked rows with the playoff line as it stands now.

    `status`: in (inside the line with more than a game of room), bubble (within one game
    of the line either side), out. `clinch` is only set where the maths proves it."""
    ranked = rank_teams(teams, seed_by_points)
    n = int(playoff_teams) if playoff_teams else 0
    rows = []
    for i, t in enumerate(ranked, start=1):
        g = _games(t)
        rem = max(0, int(reg_weeks) - g) if reg_weeks else None
        rows.append({**t, "rank": i, "w": _wins(t), "games": g, "rem": rem, "pf_pg": _f(t["pf"] / g) if g else None})
    if not n:
        for r in rows:
            r.update(status=None, clinch=None, games_back=None)
        return rows, None
    last_in = rows[n - 1]["w"] if len(rows) >= n else None
    first_out = rows[n]["w"] if len(rows) > n else None
    all_done = all(r["rem"] == 0 for r in rows) if rows and rows[0]["rem"] is not None else False
    flags = clinch_flags(rows, n, all_done)
    for r in rows:
        r["clinch"] = flags[r["roster_id"]]
        if r["rank"] <= n:
            room = None if first_out is None else r["w"] - first_out
            r["status"] = "bubble" if room is not None and room <= 1 and r["clinch"] != "clinched" else "in"
        else:
            r["status"] = "bubble" if last_in is not None and last_in - r["w"] <= 1 and r["clinch"] != "eliminated" else "out"
        r["games_back"] = None if last_in is None or r["rank"] <= n else round(last_in - r["w"], 1)
        r.pop("w")
    return rows, n


ODDS_SIMS = 4000
ODDS_MIN_WEEKS = 3          # fewer scored weeks than this says too little about anyone
SCORE_SD = (12.0, 24.0, 40.0)   # (low, used when a league has too few weeks to measure its own, high) weekly swing in points
MEAN_PRIOR = 4              # weeks of league-average scoring each team's own average is blended with


def playoff_odds(teams, weekly, schedule, n, seed_by_points=False, sims=ODDS_SIMS, seed=7):
    """Each team's chance to finish in the top `n`, by playing out the games that are left.

    `teams`: standings rows (roster_id, wins, ties, pf); `weekly`: {roster_id: [points per scored week]};
    `schedule`: [[(roster_id, roster_id), ...], ...], the league's own remaining pairings, next week first.
    A team's weekly score is Normal around its scoring average, pulled toward the league's (a few weeks prove little), with
    the swing measured from this league's own weeks. That average is itself uncertain, so it is drawn once per season.
    Seeds are wins then points, as in the standings (or points alone when the league seeds that way).

    {roster_id: {odds, if_win, if_lose}} in 0..1; if_win and if_lose split on the next game and are None without one, or
    when one side of the split almost never happens. None when there is nothing left to play or too little to go on."""
    ids = [t["roster_id"] for t in teams]
    counts = [len(weekly.get(r) or []) for r in ids]
    if not n or n >= len(ids) or not schedule or not counts or min(counts) < ODDS_MIN_WEEKS:
        return None
    at = {r: i for i, r in enumerate(ids)}
    rng = np.random.default_rng(seed)
    avg = np.array([float(np.mean(weekly[r])) for r in ids])
    g = np.array(counts, dtype=float)
    dev = np.concatenate([np.asarray(weekly[r], dtype=float) - avg[i] for i, r in enumerate(ids)])
    df = dev.size - len(ids)
    lo, usual, hi = SCORE_SD
    sd = min(hi, max(lo, math.sqrt(float((dev ** 2).sum()) / df))) if df >= 12 else usual
    mean = (avg * g + avg.mean() * MEAN_PRIOR) / (g + MEAN_PRIOR)
    mean = mean + rng.normal(size=(sims, len(ids))) * (sd / np.sqrt(g + MEAN_PRIOR))
    wins = np.tile(np.array([_wins(t) for t in teams], dtype=float), (sims, 1))
    pf = np.tile(np.array([float(t["pf"]) for t in teams]), (sims, 1))
    first = np.full((sims, len(ids)), np.nan)
    for w, pairs in enumerate(schedule):
        pts = np.maximum(0.0, mean + rng.normal(size=mean.shape) * sd)
        for a, b in pairs:
            if a not in at or b not in at:
                continue
            i, j = at[a], at[b]
            won = pts[:, i] > pts[:, j]
            wins[:, i] += won
            wins[:, j] += ~won
            pf[:, i] += pts[:, i]
            pf[:, j] += pts[:, j]
            if w == 0:
                first[:, i], first[:, j] = won, ~won
    key = pf if seed_by_points else wins * 1e6 + pf
    rank = (-key).argsort(axis=1).argsort(axis=1)
    made = rank < n
    out = {}
    for r, i in at.items():
        def given(v):
            hit = first[:, i] == v
            return round(float(made[hit, i].mean()), 3) if hit.sum() >= sims * 0.02 else None
        out[r] = {"odds": round(float(made[:, i].mean()), 3), "if_win": given(1), "if_lose": given(0)}
    return out


def pairings(entries):
    """One week's head-to-head pairs from its matchup entries, played or not."""
    by = {}
    for e in entries or []:
        if e.get("matchup_id") is not None:
            by.setdefault(e["matchup_id"], []).append(e["roster_id"])
    return [tuple(p) for p in by.values() if len(p) == 2]


def add_odds(out, standings, weekly, schedule, n, next_week, seed_by_points=False):
    """Puts the simulated odds on the standings rows and next week's stakes on the payload. A team the maths has already
    settled keeps its proof (a simulation never gets to say 100% or 0%, the clinch flags do)."""
    odds = playoff_odds(standings, weekly, schedule, n, seed_by_points)
    if not odds:
        return
    for r in standings:
        o = odds[r["roster_id"]]
        r["odds"] = 1.0 if r.get("clinch") == "clinched" else 0.0 if r.get("clinch") == "eliminated" else o["odds"]
        r["if_win"], r["if_lose"] = (o["if_win"], o["if_lose"]) if not r.get("clinch") else (None, None)
    out["standings"]["odds_note"] = (f"Playoff odds play out the {len(schedule)} regular-season week{'s' if len(schedule) != 1 else ''} left "
                                     f"{ODDS_SIMS:,} times from your league's own schedule and each team's scoring so far. They don't know about injuries or trades.")
    out["stakes"] = {"week": next_week, "games": [list(p) for p in schedule[0]]}


def seed_order(size):
    """Seed numbers down a fixed bracket of `size` (a power of two): 1v8, 4v5, 2v7, 3v6."""
    order = [1]
    while len(order) < size:
        m = len(order) * 2 + 1
        order = [x for s in order for x in (s, m - s)]
    return order


def build_bracket(n):
    """The playoff bracket for `n` teams as rounds of matchups. Top seeds get byes when `n`
    isn't a power of two. A side is {seed}, {bye: True, seed} (advanced without playing) or
    {winner_of: [round_index, matchup_index]}. A fixed bracket (no re-seeding)."""
    if not n or n < 2:
        return []
    size = 1
    while size < n:
        size *= 2
    order = seed_order(size)
    cur = []
    for i in range(0, size, 2):
        a, b = order[i], order[i + 1]
        cur.append({"a": {"seed": a}, "b": {"seed": b} if b <= n else None})
    rounds = [cur]
    while len(cur) > 1:
        nxt = []
        for i in range(0, len(cur), 2):
            sides = []
            for j in (i, i + 1):
                m = cur[j]
                sides.append({"seed": m["a"]["seed"], "bye": True} if m["b"] is None else {"winner_of": [len(rounds) - 1, j]})
            nxt.append({"a": sides[0], "b": sides[1]})
        rounds.append(nxt)
        cur = nxt
    return rounds


# ------------------------------------------------------- results from matchups ----
def week_results(entries):
    """One week's matchup entries -> {roster_id: {pf, pa, result}}; only head-to-head pairs with points count."""
    by = {}
    for e in entries or []:
        if e.get("matchup_id") is not None:
            by.setdefault(e["matchup_id"], []).append(e)
    out = {}
    for pair in by.values():
        if len(pair) != 2:
            continue
        a, b = pair
        pa_, pb_ = float(a.get("points") or 0), float(b.get("points") or 0)
        if pa_ == 0 and pb_ == 0:
            continue
        for x, y, px, py in ((a, b, pa_, pb_), (b, a, pb_, pa_)):
            out[x["roster_id"]] = {"pf": px, "pa": py, "result": "W" if px > py else "L" if px < py else "T"}
    return out


def records_through(weeks, upto):
    """{roster_id: {wins, losses, ties, pf, pa, streak, form}} from the weekly matchups up to `upto`."""
    rec = {}
    for w in sorted(k for k in weeks if k <= upto):
        for rid, r in week_results(weeks[w]).items():
            d = rec.setdefault(rid, {"wins": 0, "losses": 0, "ties": 0, "pf": 0.0, "pa": 0.0, "seq": [], "pts": []})
            d[{"W": "wins", "L": "losses", "T": "ties"}[r["result"]]] += 1
            d["pf"] += r["pf"]
            d["pa"] += r["pa"]
            d["seq"].append(r["result"])
            d["pts"].append(r["pf"])
    for d in rec.values():
        seq = d["seq"]
        n = 0
        while n < len(seq) and seq[-1 - n] == seq[-1]:
            n += 1
        d["streak"] = f"{n}{seq[-1]}" if seq else None
        d["form"] = "".join(seq[-5:])
        d["last3"] = round(sum(d["pts"][-3:]) / len(d["pts"][-3:]), 1) if d["pts"] else None
    return rec


# ----------------------------------------------------------- power rankings ----
def _norm(vals):
    lo, hi = min(vals.values()), max(vals.values())
    return {k: (50.0 if hi == lo else (v - lo) / (hi - lo) * 100.0) for k, v in vals.items()}


def power_scores(entries):
    """`entries`: [{roster_id, strength, pf_pg, pct}] -> {roster_id: {score, rank}}.

    Half roster strength (best legal lineup of projected points per game), 30% points scored per
    game, 20% win percentage; each scaled across the league so the weights mean what they say."""
    if not entries:
        return {}
    s = _norm({e["roster_id"]: e["strength"] for e in entries})
    p = _norm({e["roster_id"]: e["pf_pg"] or 0.0 for e in entries})
    w = _norm({e["roster_id"]: e["pct"] or 0.0 for e in entries})
    score = {k: 0.5 * s[k] + 0.3 * p[k] + 0.2 * w[k] for k in s}
    order = sorted(score, key=lambda k: (-score[k], k))
    return {k: {"score": round(score[k], 1), "rank": order.index(k) + 1} for k in score}


# --------------------------------------------------------------- position groups ----
def position_groups(players, league_players, slots):
    """Per-position projected points for one team's best `k` players vs the league average.
    `players`: valued entries {position, value}; `league_players`: list of those lists, one per team."""
    counts = {"QB": 0, "RB": 0, "WR": 0, "TE": 0}
    flex = 0
    for s in slots:
        if s in counts:
            counts[s] += 1
        elif s in ("FLEX", "WRRB_FLEX", "REC_FLEX", "RB/WR/TE", "RB/WR", "WR/TE"):
            flex += 1
        elif s in ("SUPER_FLEX", "OP"):
            counts["QB"] += 1
    depth = {pos: max(1, counts[pos]) for pos in counts}
    if flex:
        for pos in ("RB", "WR"):
            depth[pos] += 1 if flex == 1 else (flex + 1) // 2

    def total(ps, pos):
        vals = sorted((p["value"] for p in ps if p["position"] == pos and p.get("value") is not None), reverse=True)
        return sum(vals[:depth[pos]])

    out = {}
    for pos in counts:
        mine = total(players, pos)
        avg = sum(total(ps, pos) for ps in league_players) / max(1, len(league_players))
        delta = None if avg <= 0 else (mine - avg) / avg
        out[pos] = {"pts": _f(mine), "avg": _f(avg), "delta_pct": _f(delta * 100, 0) if delta is not None else None,
                    "label": None if delta is None else "strong" if delta >= 0.10 else "weak" if delta <= -0.10 else "average"}
    return out


# ------------------------------------------------------------------ weekly recap ----
def optimal_total(points, positions, slots):
    """Most points a legal lineup could have scored: `points` {player_id: pts}, `positions` {player_id: pos}."""
    players = [{"player_id": pid, "position": positions.get(pid), "pts": pts} for pid, pts in points.items() if positions.get(pid)]
    total, _ = optimizer.best_assignment(slots, players, lineup_layer.eligible, key="pts")
    return total


def lineup_efficiency(entry, positions, slots, names):
    """Points a team's real starters scored vs the best lineup it could have fielded that week."""
    pp = entry.get("players_points") or {}
    starters = [s for s in (entry.get("starters") or []) if s and s != "0"]
    actual = sum(float(pp.get(s) or 0) for s in starters)
    pool = {pid: float(v or 0) for pid, v in pp.items() if pid in (entry.get("players") or [])}
    best = optimal_total(pool, positions, slots)
    bench = sorted(((float(pp.get(pid) or 0), pid) for pid in (entry.get("players") or []) if pid not in starters), reverse=True)
    top_bench = bench[0] if bench else None
    left = max(0.0, best - actual)
    return {"roster_id": entry["roster_id"], "actual": round(actual, 2), "best": round(best, 2), "left": round(left, 2),
            "perfect": left < 0.05,
            "top_bench": {"name": names(top_bench[1]), "pts": round(top_bench[0], 2)} if top_bench and left >= 0.05 else None}


def weekly_recap(week, entries, txs, team_name, positions, slots, names):
    """What happened in one finished week. `entries` is that week's matchup list; `txs` that
    week's transactions; `positions`/`names` look a Sleeper player id up. None if nothing was scored."""
    res = week_results(entries)
    if not res:
        return None
    pair = {}
    for e in entries:
        if e.get("matchup_id") is not None:
            pair.setdefault(e["matchup_id"], []).append(e["roster_id"])
    games = []
    for rids in pair.values():
        if len(rids) == 2 and all(r in res for r in rids):
            a, b = rids
            games.append({"winner": a if res[a]["pf"] >= res[b]["pf"] else b, "loser": b if res[a]["pf"] >= res[b]["pf"] else a,
                          "margin": round(abs(res[a]["pf"] - res[b]["pf"]), 2)})
    for g in games:
        g["winner_pts"], g["loser_pts"] = round(res[g["winner"]]["pf"], 2), round(res[g["loser"]]["pf"], 2)
        g["winner_name"], g["loser_name"] = team_name(g["winner"]), team_name(g["loser"])
        g.pop("winner"), g.pop("loser")
    top = max(res.items(), key=lambda kv: kv[1]["pf"])
    low = min(res.items(), key=lambda kv: kv[1]["pf"])
    by_entry = {e["roster_id"]: e for e in entries}
    eff = [lineup_efficiency(by_entry[r], positions, slots, names) for r in res if r in by_entry and by_entry[r].get("starters")]
    for e in eff:
        e["team"] = team_name(e["roster_id"])
    best_call = min(eff, key=lambda e: (e["left"], -e["actual"])) if eff else None
    worst_call = max(eff, key=lambda e: e["left"]) if eff else None
    pickups = []
    for tx in txs or []:
        if tx.get("type") not in ("waiver", "free_agent") or tx.get("status") != "complete":
            continue
        for pid, rid in (tx.get("adds") or {}).items():
            e = by_entry.get(rid)
            pp = (e or {}).get("players_points") or {}
            if not e or pid not in (e.get("players") or []):
                continue
            pickups.append({"name": names(pid), "position": positions.get(pid), "team": team_name(rid), "pts": round(float(pp.get(pid) or 0), 2),
                            "started": pid in (e.get("starters") or []),
                            "bid": (tx.get("settings") or {}).get("waiver_bid")})
    pickups.sort(key=lambda p: -p["pts"])
    return {
        "week": week,
        "top_score": {"team": team_name(top[0]), "pts": round(top[1]["pf"], 2)},
        "low_score": {"team": team_name(low[0]), "pts": round(low[1]["pf"], 2)},
        "blowout": max(games, key=lambda g: g["margin"]) if games else None,
        "closest": min(games, key=lambda g: g["margin"]) if games else None,
        "best_lineup": best_call, "worst_lineup": worst_call if worst_call and worst_call["left"] >= 0.05 else None,
        "pickups": [p for p in pickups if p["pts"] > 0][:5],
    }


# ---------------------------------------------------------------- trade look-back ----
def trade_hindsight(trade, weeks, last_scored, value_of, weeks_left):
    """Both sides of one trade, now that games have been played.

    For each player a side received: points he has scored on that roster from the trade's week to
    the last scored week (`points`), the part of that while in the starting lineup (`started`), and his
    projected points over the weeks that are left (`ros`, projected points per game x weeks left).
    A side's share is what it got of everything the trade moved. Draft picks carry no points, so a
    trade with picks is flagged and graded only on the players."""
    leg = trade.get("week")
    if leg is None:
        return None
    per_player = {}
    sides = []
    for side in trade["sides"]:
        rid = side["roster_id"]
        got = []
        for item in side["receives"]:
            if item["kind"] != "player":
                continue
            pid = item["player_id"]
            pts = started = 0.0
            games = 0
            for w in range(int(leg), int(last_scored) + 1):
                e = next((x for x in weeks.get(w, []) if x.get("roster_id") == rid), None)
                if not e or pid not in (e.get("players") or []):
                    continue
                p = float((e.get("players_points") or {}).get(pid) or 0)
                pts += p
                games += 1
                if pid in (e.get("starters") or []):
                    started += p
            v = value_of(pid)
            ros = None if v is None else round(v * max(0, weeks_left), 1)
            row = {"name": item["name"], "player_id": pid, "points": round(pts, 1), "started": round(started, 1), "weeks": games, "ros": ros}
            per_player[pid] = row
            got.append(row)
        sides.append({"roster_id": rid, "team": side["team"], "got": got, "gave_ids": [x["player_id"] for x in side["gives"] if x["kind"] == "player"],
                      "picks_in": sum(1 for x in side["receives"] if x["kind"] == "pick"), "picks_out": sum(1 for x in side["gives"] if x["kind"] == "pick")})
    has_picks = any(s["picks_in"] or s["picks_out"] for s in sides)
    for s in sides:
        gave = [per_player[p] for p in s["gave_ids"] if p in per_player]
        s["gave"] = [{"name": g["name"], "points": g["points"], "ros": g["ros"]} for g in gave]
        s["points_in"] = round(sum(g["points"] for g in s["got"]), 1)
        s["points_out"] = round(sum(g["points"] for g in gave), 1)
        s["ros_in"] = round(sum(g["ros"] or 0 for g in s["got"]), 1)
        s["ros_out"] = round(sum(g["ros"] or 0 for g in gave), 1)
        s["net_points"] = round(s["points_in"] - s["points_out"], 1)
        s["net_ros"] = round(s["ros_in"] - s["ros_out"], 1)
        s["unpriced"] = sum(1 for g in s["got"] + gave if g["ros"] is None)
        s.pop("gave_ids")
    for s in sides:
        total_in = s["points_in"] + s["ros_in"]
        total_out = s["points_out"] + s["ros_out"]
        moved = total_in + total_out
        s["share"] = round(total_in / moved, 3) if moved >= 1 else None
        s["grade"] = grade_from_share(s["share"])
    if len(sides) == 2:
        a, b = sides
        for x, y in ((a, b), (b, a)):
            if x["share"] is None:
                x["verdict"] = None
            else:
                x["verdict"] = "won" if x["share"] >= 0.55 and y["share"] <= 0.45 else "lost" if x["share"] <= 0.45 and y["share"] >= 0.55 else "even"
    else:
        for s in sides:
            s["verdict"] = None if s["share"] is None else "won" if s["share"] >= 0.6 else "lost" if s["share"] <= 0.4 else "even"
    return {"id": trade["id"], "week": leg, "at": trade.get("at"), "has_picks": has_picks, "sides": sides}


def report_cards(hindsights, team_name):
    """Per-manager trade report card from every graded trade."""
    cards = {}
    for h in hindsights:
        for s in h["sides"]:
            if s["share"] is None:
                continue
            c = cards.setdefault(s["roster_id"], {"roster_id": s["roster_id"], "team": team_name(s["roster_id"]), "trades": 0,
                                                  "won": 0, "lost": 0, "even": 0, "net_points": 0.0, "net_ros": 0.0, "shares": []})
            c["trades"] += 1
            c[s["verdict"] or "even"] += 1
            c["net_points"] += s["net_points"]
            c["net_ros"] += s["net_ros"]
            c["shares"].append(s["share"])
    out = []
    for c in cards.values():
        c["grade"] = grade_from_average_share(c.pop("shares"))
        c["net_points"], c["net_ros"] = round(c["net_points"], 1), round(c["net_ros"], 1)
        out.append(c)
    out.sort(key=lambda c: (-(grade_points(c["grade"]) or 0), -c["net_points"]))
    return out


# ------------------------------------------------------------- quick grades ----
def quick_trade_grade(receives, gives, value_of, profile="standard"):
    """Today's trade-value verdict for one side (the Trade tab's package weighting): a letter and the
    share of value it got. None when a side holds nothing we can price."""
    from .trade_engine import effective_value
    def side(items):
        vals = [{"trade": v} for v in (value_of(i["player_id"]) for i in items if i["kind"] == "player") if v is not None]
        return effective_value(vals, profile) if vals else 0.0
    inc, out = side(receives), side(gives)
    if inc + out < 1:
        return None, None
    share = inc / (inc + out)
    return grade_from_share(share), round(share, 3)


def quick_add_grade(added, dropped):
    """Letter for a waiver/free-agent move from the trade value of the player added vs the one dropped."""
    if added is None:
        return None
    net = added - (dropped or 0.0)
    for floor, g in ((30, "A+"), (20, "A"), (12, "B+"), (6, "B"), (0, "C+"), (-6, "C"), (-15, "D")):
        if net >= floor:
            return g
    return "F"


# ------------------------------------------------------------------ the builders ----
def _cache_get(key, force):
    if force:
        return None
    with _CACHE_LOCK:
        hit = _CACHE.get(key)
    return hit[1] if hit and time.time() - hit[0] < CACHE_TTL else None


def _cache_put(key, payload):
    with _CACHE_LOCK:
        if len(_CACHE) > 60:
            _CACHE.clear()
        _CACHE[key] = (time.time(), payload)


def _unavailable(reason):
    return {"available": False, "reason": reason}


def build_sleeper(league_id, my_roster_id, force=False):
    """The whole My League payload for a Sleeper league."""
    key = ("sleeper", str(league_id))
    hit = _cache_get(key, force)
    if hit:
        return {**hit, "my_roster_id": my_roster_id}
    with FLIGHT.hold(("my_league", key)):      # simultaneous first opens share one build
        hit = _cache_get(key, force)
        payload = hit or _build_sleeper(league_id, force)
        _cache_put(key, payload)
    return {**payload, "my_roster_id": my_roster_id}


def _build_sleeper(league_id, force):
    from . import league_trades, sleeper, tools, trade_engine
    from .flight import HEAVY

    league = sleeper.get_league(league_id, force=force)
    settings = league.get("settings") or {}
    snap = sleeper.league_snapshot(league_id)
    teams_info = {t["roster_id"]: t for t in snap["teams"]}
    raw_rosters = sleeper.get_rosters(league_id)
    state = {}
    try:
        state = sleeper.get_nfl_state() or {}
    except Exception:
        pass
    playoff_teams = settings.get("playoff_teams")
    reg_weeks = (settings.get("playoff_week_start") or 15) - 1
    last = settings.get("last_scored_leg")
    if last is None:
        last = max(0, int(state.get("week") or 1) - 1) if str(league.get("season")) == str(state.get("season")) else 0
    last = max(0, min(int(last), 18))
    started = league.get("status") not in ("pre_draft", "drafting") and (last > 0 or any(
        int((r.get("settings") or {}).get("wins") or 0) + int((r.get("settings") or {}).get("losses") or 0) for r in raw_rosters))

    def name_of(rid):
        return (teams_info.get(rid) or {}).get("team_name") or f"Team {rid}"

    # weekly matchups and transactions, fetched together (six at a time)
    cur_week = int(state.get("week") or last or 1) if str(league.get("season")) == str(state.get("season")) else last
    tx_weeks = list(range(1, min(18, max(last, cur_week)) + 1)) if started else []

    def get_week(w):
        try:
            return w, sleeper.get_matchups(league_id, w, ttl=3600 if w < last else None) or []
        except Exception:
            return w, []

    def get_tx(w):
        try:
            return w, sleeper.get_transactions(league_id, w, force=force) or []
        except Exception:
            return w, []

    with ThreadPoolExecutor(max_workers=6) as pool:
        weeks = dict(pool.map(get_week, range(1, last + 1))) if last else {}
        txs = dict(pool.map(get_tx, tx_weeks))
    weeks = {w: e for w, e in weeks.items() if week_results(e)}

    # standings
    rec_all = records_through(weeks, reg_weeks)
    teams = []
    for r in raw_rosters:
        rid = r.get("roster_id")
        st = r.get("settings") or {}
        info = teams_info.get(rid, {})
        pf = float(st.get("fpts") or 0) + float(st.get("fpts_decimal") or 0) / 100
        pa = float(st.get("fpts_against") or 0) + float(st.get("fpts_against_decimal") or 0) / 100
        teams.append({"roster_id": rid, "name": name_of(rid), "owner": info.get("owner"), "avatar": info.get("avatar_url") or info.get("owner_avatar_url"),
                      "wins": int(st.get("wins") or 0), "losses": int(st.get("losses") or 0), "ties": int(st.get("ties") or 0),
                      "pf": round(pf, 2), "pa": round(pa, 2),
                      "streak": (rec_all.get(rid) or {}).get("streak") or (r.get("metadata") or {}).get("streak"),
                      "form": (rec_all.get(rid) or {}).get("form")})
    seed_pts = settings.get("playoff_seed_type") == 1
    standings, n = build_standings(teams, playoff_teams, reg_weeks, seed_by_points=seed_pts)
    out = {"platform": "sleeper", "league_name": league.get("name"), "season": league.get("season"), "league_avatar": snap.get("league_avatar_url"),
           "week": {"last_scored": last, "regular_season_weeks": reg_weeks}, "started": bool(started), "notes": []}
    out["standings"] = {"available": True, "rows": standings, "playoff_teams": n}
    if not n:
        out["standings"]["note"] = "This league doesn't list how many teams make the playoffs, so the playoff line is left off."
    # What is left of the regular season, from the league's own schedule. A league that also plays the median every week, or
    # seeds by division, is not simulated: those games are not in the schedule feed.
    left = list(range(last + 1, reg_weeks + 1)) if started and n and last >= ODDS_MIN_WEEKS else []
    if left and not settings.get("league_average_match") and not settings.get("divisions"):
        try:
            with ThreadPoolExecutor(max_workers=6) as pool:
                ahead = [pairings(e) for e in pool.map(lambda w: sleeper.get_matchups(league_id, w, ttl=3600) or [], left)]
            if all(ahead):
                add_odds(out, standings, {rid: d["pts"] for rid, d in rec_all.items()}, ahead, n, left[0], seed_pts)
        except Exception as e:
            print(f"[my_league] playoff odds unavailable: {type(e).__name__}")
    seed_note = ("Seeds go by points scored (this league's setting)." if seed_pts else
                 "Seeds go by record, ties broken by points scored. Division winners and custom tiebreakers aren't read.")
    out["playoffs"] = ({"available": True, "playoff_teams": n, "bracket": build_bracket(n), "seeds": [
        {"seed": r["rank"], "roster_id": r["roster_id"], "name": r["name"], "avatar": r["avatar"], "record": _rec_text(r), "clinch": r["clinch"]}
        for r in standings[:n]], "bubble": [{"seed": r["rank"], "roster_id": r["roster_id"], "name": r["name"], "avatar": r["avatar"],
                                             "record": _rec_text(r), "games_back": r["games_back"], "clinch": r["clinch"]}
                                            for r in standings[n:n + 3]], "note": seed_note,
                        "weeks_left": max(0, reg_weeks - last)} if n else _unavailable("This league doesn't list how many teams make the playoffs."))

    # player values (the Trade tab's), then everything that needs them
    with HEAVY.hold():
        _, valued_rosters, ctx = tools._trade_setup(league_id)
    valued = ctx.get("valued") or {}
    cw = sleeper.id_crosswalk()
    players = sleeper.all_players()
    slots = ctx["slots"]
    all_slots = [s for s in (league.get("roster_positions") or []) if s not in BENCH_SLOTS]

    def gsis(raw):
        return cw.get(str(raw))

    def pname(raw):
        v = valued.get(gsis(raw))
        if v:
            return v["name"]
        p = players.get(str(raw)) or {}
        if p.get("position") == "DEF":
            return f"{raw} D/ST"
        return p.get("full_name") or " ".join(x for x in (p.get("first_name"), p.get("last_name")) if x) or str(raw)

    def ppos(raw):
        v = valued.get(gsis(raw))
        return v["position"] if v else (players.get(str(raw)) or {}).get("position")

    def value_of(raw):
        v = valued.get(gsis(raw))
        return None if not v else v["value"]

    def trade_of(raw):
        v = valued.get(gsis(raw))
        return None if not v else v["trade"]

    weeks_left = max(0, reg_weeks - last)

    # power rankings (and last week's, from last week's rosters and results)
    def strength_for(raw_ids):
        ps = [{"player_id": g, "position": valued[g]["position"], "value": valued[g]["value"]} for g in (gsis(x) for x in raw_ids) if g in valued]
        return round(trade_engine.lineup(ps, slots)[0], 1) if ps else 0.0

    def power_for(upto, roster_ids_by_team):
        rec = records_through(weeks, upto) if upto > 0 else {}
        ents = []
        for rid, ids in roster_ids_by_team.items():
            d = rec.get(rid)
            g = (d["wins"] + d["losses"] + d["ties"]) if d else 0
            ents.append({"roster_id": rid, "strength": strength_for(ids), "pf_pg": (d["pf"] / g) if g else 0.0,
                         "pct": ((d["wins"] + 0.5 * d["ties"]) / g) if g else 0.0})
        return power_scores(ents), rec

    now_ids = {r["roster_id"]: [p for p in (r.get("players") or []) if p not in set(r.get("reserve") or []) | set(r.get("taxi") or [])] for r in raw_rosters}
    upto = min(last, reg_weeks)
    pw_now, rec_now = power_for(upto, now_ids)
    prev_week = upto - 1
    pw_prev = None
    if prev_week >= 1 and prev_week in weeks and upto in weeks:
        prev_ids = {e["roster_id"]: e.get("players") or [] for e in weeks[prev_week]}
        if set(prev_ids) == set(now_ids):
            pw_prev, _ = power_for(prev_week, prev_ids)
    prow = []
    for t in standings:
        rid = t["roster_id"]
        now = pw_now.get(rid, {})
        d = rec_now.get(rid) or {}
        prow.append({"roster_id": rid, "name": t["name"], "avatar": t["avatar"], "rank": now.get("rank"), "score": now.get("score"),
                     "move": (pw_prev[rid]["rank"] - now["rank"]) if pw_prev and rid in pw_prev and now else None,
                     "strength": strength_for(now_ids[rid]), "pf_pg": t["pf_pg"], "record": _rec_text(t), "form": d.get("form"), "last3": d.get("last3")})
    prow.sort(key=lambda r: r["rank"] or 99)
    out["power"] = {"available": True, "rows": prow, "has_movement": pw_prev is not None,
                    "note": ("Roster strength (50%): the best legal lineup of each team's projected points per game. Scoring (30%) and win rate (20%) come from games played."
                             + (" Movement compares with last week's ranking rebuilt from last week's rosters and results." if pw_prev else
                                " Movement shows once a second week has been scored."))}

    # teams
    league_lists = [t["players"] for t in valued_rosters.values()]
    team_rows = []
    by_roster = {r["roster_id"]: r for r in raw_rosters}

    def card(raw, slot=None):
        v = valued.get(gsis(raw))
        p = players.get(str(raw)) or {}
        return {"slot": slot, "id": str(raw), "name": pname(raw), "position": ppos(raw), "team": (v or {}).get("team") or p.get("team"),
                "proj": _f(v["value"]) if v else None, "trade": _f(v["trade"]) if v else None, "headshot": (v or {}).get("headshot_url"),
                "injury": (v or {}).get("injury_status") or p.get("injury_status")}

    for t in standings:
        rid = t["roster_id"]
        r = by_roster[rid]
        starters = [s for s in (r.get("starters") or []) if s and s != "0"]
        reserve = set(r.get("reserve") or []) | set(r.get("taxi") or [])
        start_cards = [card(s, all_slots[i] if i < len(all_slots) else None) for i, s in enumerate(r.get("starters") or []) if s and s != "0"]
        bench = [card(p) for p in (r.get("players") or []) if p not in starters and p not in reserve]
        bench.sort(key=lambda c: -(c["proj"] or 0))
        groups = position_groups((valued_rosters.get(rid) or {}).get("players") or [], league_lists, slots)
        strong = [p for p, g in groups.items() if g["label"] == "strong"]
        weak = [p for p, g in groups.items() if g["label"] == "weak"]
        team_rows.append({"roster_id": rid, "name": t["name"], "owner": t["owner"], "avatar": t["avatar"], "record": _rec_text(t), "rank": t["rank"],
                          "starters": start_cards, "bench": bench, "injured_reserve": [card(p) for p in reserve],
                          "groups": groups, "strong": strong, "weak": weak})
    out["teams"] = {"available": True, "rows": team_rows,
                    "note": "Projections are the app's own points per game; position groups count each team's best players for the league's starting slots."}

    # weekly recap(s)
    if weeks:
        recaps = {}
        for w, entries in weeks.items():
            rc = weekly_recap(w, entries, txs.get(w), name_of, {pid: ppos(pid) for e in entries for pid in (e.get("players") or [])},
                              all_slots, pname)
            if rc:
                recaps[w] = rc
        out["recap"] = {"available": bool(recaps), "weeks": sorted(recaps), "latest": max(recaps) if recaps else None,
                        "by_week": {str(w): rc for w, rc in recaps.items()}}
        if not recaps:
            out["recap"] = _unavailable("No week has been scored yet.")
    else:
        out["recap"] = _unavailable("No week has been scored yet.")

    # trades (hindsight + report cards) and activity
    names_by_rid = {rid: name_of(rid) for rid in teams_info}
    trades = []
    for w, tx_list in txs.items():
        for tx in tx_list:
            t = league_trades.parse_trade(tx, names_by_rid, pname)
            if t:
                trades.append(t)
    trades.sort(key=lambda t: t.get("at") or 0, reverse=True)
    hind = [h for h in (trade_hindsight(t, weeks, last, value_of, weeks_left) for t in trades) if h]
    if started and last >= 1:
        out["hindsight"] = {"available": True, "trades": hind, "cards": report_cards(hind, name_of), "weeks_left": weeks_left,
                            "note": ("Points are what each player scored on his new team from the trade's week through the last scored week. "
                                     "Outlook is his projected points per game times the weeks left. The grade is each side's share of both, "
                                     "so an even trade lands near a B-. Draft picks aren't priced.")}
    else:
        out["hindsight"] = _unavailable("No games have been scored yet, so there's nothing to look back on.")
    profile = ctx.get("profile") or "standard"
    activity = []
    for t in trades:
        sides = []
        for s in t["sides"]:
            g, share = quick_trade_grade(s["receives"], s["gives"], trade_of, profile)
            sides.append({**s, "grade": g, "share": share})
        activity.append({"kind": "trade", "id": t["id"], "week": t.get("week"), "at": t.get("at"), "sides": sides})
    for w, tx_list in txs.items():
        for tx in tx_list:
            if tx.get("type") not in ("waiver", "free_agent") or tx.get("status") != "complete":
                continue
            for rid in sorted({*(tx.get("adds") or {}).values(), *(tx.get("drops") or {}).values()}):
                add = [p for p, r in (tx.get("adds") or {}).items() if r == rid]
                drop = [p for p, r in (tx.get("drops") or {}).items() if r == rid]
                best_add = max((trade_of(p) for p in add if trade_of(p) is not None), default=None)
                best_drop = max((trade_of(p) for p in drop if trade_of(p) is not None), default=None)
                activity.append({"kind": "move", "id": f"{tx.get('transaction_id')}-{rid}", "week": w, "at": tx.get("status_updated") or tx.get("created"),
                                 "team": name_of(rid), "roster_id": rid, "method": tx.get("type"),
                                 "bid": (tx.get("settings") or {}).get("waiver_bid"),
                                 "added": [{"name": pname(p), "position": ppos(p), "proj": _f(value_of(p))} for p in add],
                                 "dropped": [{"name": pname(p), "position": ppos(p), "proj": _f(value_of(p))} for p in drop],
                                 "grade": quick_add_grade(best_add, best_drop) if add else None})
    activity.sort(key=lambda a: a.get("at") or 0, reverse=True)
    out["activity"] = {"available": bool(activity), "items": activity[:80],
                       "reason": None if activity else "No trades, adds or drops in this league yet.",
                       "note": "Trade grades use today's trade values (the Trade tab's). Add and drop grades compare the player added with the one dropped."}
    return out


def _rec_text(t):
    return f"{t['wins']}-{t['losses']}" + (f"-{t['ties']}" if t["ties"] else "")


# -------------------------------------------------------------------- ESPN ----
def espn_team_row(team):
    """One espn_api Team as a standings input row (None for fields ESPN doesn't give)."""
    sl, st = getattr(team, "streak_length", None), getattr(team, "streak_type", None)
    return {"roster_id": getattr(team, "team_id", None), "name": (getattr(team, "team_name", None) or "").strip() or f"Team {getattr(team, 'team_id', '')}",
            "owner": None, "avatar": getattr(team, "logo_url", None) or None,
            "wins": int(getattr(team, "wins", 0) or 0), "losses": int(getattr(team, "losses", 0) or 0), "ties": int(getattr(team, "ties", 0) or 0),
            "pf": round(float(getattr(team, "points_for", 0) or 0), 2), "pa": round(float(getattr(team, "points_against", 0) or 0), 2),
            "streak": f"{sl}{'W' if str(st).upper().startswith('W') else 'L' if str(st).upper().startswith('L') else 'T'}" if sl and st else None, "form": None}


def espn_schedule(teams, reg_weeks):
    """(scores so far, remaining pairings, next week) from espn_api teams, whose `scores`, `outcomes` ('U' = not played) and
    `schedule` (opponents) run one entry per matchup week. Anything that doesn't line up gives no schedule at all."""
    weekly, played = {}, []
    for t in teams:
        done = [i for i, o in enumerate((getattr(t, "outcomes", None) or [])[:reg_weeks or 0]) if o != "U"]
        weekly[t.team_id] = [float(t.scores[i]) for i in done]
        played.append(len(done))
    if not played or len(set(played)) != 1 or not reg_weeks:
        return weekly, [], None
    ahead = []
    for w in range(played[0], reg_weeks):
        opp = {t.team_id: getattr(t.schedule[w], "team_id", t.schedule[w]) for t in teams}
        pairs = [(a, b) for a, b in opp.items() if a < b and opp.get(b) == a]
        if len(pairs) != len(teams) // 2:
            return weekly, [], None
        ahead.append(pairs)
    return weekly, ahead, played[0] + 1


def build_espn(league_id, my_roster_id, league, espn_s2=None, swid=None, force=False):
    """My League for an ESPN league: standings, the playoff picture, power rankings and the teams page.
    Weekly matchup points, per-player history and the transaction feed aren't read for ESPN, so the
    recap, look-back and activity sections say so."""
    key = ("espn", str(league_id))
    hit = _cache_get(key, force)
    if hit:
        return {**hit, "my_roster_id": my_roster_id}
    from . import espn as espn_layer, tools, trade_engine

    settings = getattr(league, "settings", None)
    n = getattr(settings, "playoff_team_count", None)
    reg_weeks = getattr(settings, "reg_season_count", None)
    teams = [espn_team_row(t) for t in league.teams]
    standings, n = build_standings(teams, n, reg_weeks)
    out = {"platform": "espn", "league_name": getattr(settings, "name", None), "season": getattr(league, "year", None),
           "week": {"last_scored": None, "regular_season_weeks": reg_weeks}, "started": any(_games(t) for t in teams), "notes": []}
    out["standings"] = {"available": True, "rows": standings, "playoff_teams": n}
    try:
        weekly, ahead, next_week = espn_schedule(league.teams, reg_weeks)
        if ahead and len(getattr(settings, "division_map", None) or {}) < 2:      # division winners would be seeded first
            add_odds(out, standings, weekly, ahead, n, next_week)
    except Exception as e:
        print(f"[my_league] ESPN playoff odds unavailable: {type(e).__name__}")
    out["playoffs"] = ({"available": True, "playoff_teams": n, "bracket": build_bracket(n),
                        "seeds": [{"seed": r["rank"], "roster_id": r["roster_id"], "name": r["name"], "avatar": r["avatar"], "record": _rec_text(r), "clinch": r["clinch"]} for r in standings[:n]],
                        "bubble": [{"seed": r["rank"], "roster_id": r["roster_id"], "name": r["name"], "avatar": r["avatar"], "record": _rec_text(r),
                                    "games_back": r["games_back"], "clinch": r["clinch"]} for r in standings[n:n + 3]],
                        "note": "Seeds go by record, ties broken by points scored. ESPN's own tiebreaker setting isn't read.",
                        "weeks_left": None if reg_weeks is None else max(0, reg_weeks - max((r["games"] for r in standings), default=0))}
                       if n else _unavailable("ESPN didn't say how many teams make the playoffs."))
    try:
        _, valued_rosters, ctx = tools._trade_setup_espn(league_id, None, None, getattr(league, 'year', None), espn_s2, swid)
    except Exception as e:
        print(f"[my_league] ESPN values unavailable: {e}")
        valued_rosters, ctx = None, None
    if valued_rosters:
        slots = ctx["slots"]
        rows = []
        for t in standings:
            ps = (valued_rosters.get(t["roster_id"]) or {}).get("players") or []
            rows.append({"roster_id": t["roster_id"], "name": t["name"], "avatar": t["avatar"], "record": _rec_text(t),
                         "strength": round(trade_engine.lineup(ps, slots)[0], 1) if ps else 0.0, "pf_pg": t["pf_pg"], "pct": _pct(t)})
        pw = power_scores(rows)
        prow = [{**{k: r[k] for k in ("roster_id", "name", "avatar", "record", "strength", "pf_pg")}, "rank": pw[r["roster_id"]]["rank"],
                 "score": pw[r["roster_id"]]["score"], "move": None, "form": None, "last3": None} for r in rows]
        prow.sort(key=lambda r: r["rank"])
        out["power"] = {"available": True, "rows": prow, "has_movement": False,
                        "note": "Roster strength (50%), points per game (30%) and win rate (20%). Week-by-week history isn't read from ESPN, so there's no movement arrow."}
        lists = [t["players"] for t in valued_rosters.values()]
        trows = []
        for t in standings:
            ps = (valued_rosters.get(t["roster_id"]) or {}).get("players") or []
            g = position_groups(ps, lists, slots)
            ordered = sorted(ps, key=lambda p: -p["value"])
            trows.append({"roster_id": t["roster_id"], "name": t["name"], "owner": None, "avatar": t["avatar"], "record": _rec_text(t), "rank": t["rank"],
                          "starters": [], "bench": [{"id": p["player_id"], "name": p["name"], "position": p["position"], "team": p["recent_team"],
                                                     "proj": _f(p["value"]), "trade": _f(p["trade"]), "headshot": p.get("headshot_url"), "injury": p.get("injury_status")}
                                                    for p in ordered], "injured_reserve": [],
                          "groups": g, "strong": [k for k, v in g.items() if v["label"] == "strong"], "weak": [k for k, v in g.items() if v["label"] == "weak"]})
        out["teams"] = {"available": True, "rows": trows, "roster_only": True,
                        "note": "ESPN doesn't give this page each team's starting lineup, so players are listed best-first instead."}
    else:
        out["power"] = _unavailable("Couldn't price this ESPN league's players right now.")
        out["teams"] = _unavailable("Couldn't price this ESPN league's players right now.")
    why = "ESPN doesn't share the weekly player points this needs."
    out["recap"] = _unavailable(why)
    out["hindsight"] = _unavailable(why)
    out["activity"] = _unavailable("ESPN's trade and add/drop history needs your ESPN login, so it stays on the Trade tab for now.")
    _cache_put(key, out)
    return {**out, "my_roster_id": my_roster_id}
