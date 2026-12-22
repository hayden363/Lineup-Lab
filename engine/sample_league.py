"""
THE SAMPLE LEAGUE
=================
A made-up fantasy league of real NFL players, so somebody without an account can use the real My Team, Start/Sit and
Waivers screens before connecting anything. Made up: the league, its team names, who is on which roster and the FAAB
each team has spent. Real: every player, stat, projection and piece of advice, because those come from the same engine
a connected league uses.

It lives entirely in memory, at the Sleeper layer: sleeper._cached_get hands any request for LEAGUE_ID to response()
below instead of the network, so nothing above it (engine/tools.py, engine/waivers.py) needs to know. The id is not a
number, so it can never be a real Sleeper league. Nothing here reads or writes the database, a file or an account.

Rosters are drafted once per NFL week from that week's player values: a ten-team snake draft on value over replacement.
Every lineup is set the way a busy manager would leave it, by season points a game, so the advice has a real job to do.
"""
import datetime as dt
import re
import threading

from .flight import FLIGHT

LEAGUE_ID = "sample"
LEAGUE_NAME = "Sample League"
MY_TEAM_NAME = "Sample Team"
OTHER_TEAMS = ["Fourth & Long", "Hail Marys", "Blitz Brigade", "Waiver Wolves", "Red Zone Crew",
               "Audible Kings", "Hurry Up Club", "Play Action", "Pick Six Crew"]   # short enough to fit a phone
TEAMS = 1 + len(OTHER_TEAMS)
STARTING_SLOTS = ["QB", "RB", "RB", "WR", "WR", "TE", "FLEX", "FLEX"]
BENCH = 6
MOST = {"QB": 2, "RB": 5, "WR": 5, "TE": 2}               # per roster; adds up to the 14 spots
FAAB_SPENT = [38, 61, 12, 74, 45, 90, 27, 55, 83, 20]     # of 100; made up, only sets who can outbid you
SCORING = {"rec": 1.0, "pass_yd": 0.04, "pass_td": 4.0, "pass_int": -2.0, "rush_yd": 0.1, "rush_td": 6.0,
           "rec_yd": 0.1, "rec_td": 6.0, "fum_lost": -2.0, "rush_2pt": 2.0, "st_td": 6.0}

_PATH = re.compile(r"/league/" + LEAGUE_ID + r"(?:/([a-z_]+)(?:/(\d{1,2}))?)?$")
_LOCK = threading.Lock()
_BUILT = {}                                               # (season, week) -> league; only the newest is kept


def is_sample(league_id):
    return str(league_id) == LEAGUE_ID


# ---------------------------------------------------------------- which week ----
def _regular(schedule):
    return schedule[schedule["game_type"] == "REG"] if "game_type" in schedule.columns else schedule


def _kickoffs(schedule, week):
    """[(kickoff or None, started)] for each game of one week."""
    from . import locks
    out = []
    games = _regular(schedule)
    for g in games[games["week"] == week].to_dict("records"):
        out.append((locks.kickoff(schedule, g["home_team"], week), g.get("home_score") == g.get("home_score")
                    and g.get("home_score") is not None))
    return out


def pick_week(schedule, now=None):
    """(week, over). The first week, from the app's "this week" on, with at least half its games still to kick off: a
    sample of a week that is mostly played would have no decisions left in it. When no such week is left the season is
    over: the last week, with its real results."""
    from . import locks, waivers
    now = now or dt.datetime.now(locks.ET)
    last = int(_regular(schedule)["week"].max())
    for week in range(waivers.target_week(schedule, now), last + 1):
        games = _kickoffs(schedule, week)
        ahead = [1 for ko, scored in games if not scored and not (ko and now >= ko)]
        if games and len(ahead) * 2 >= len(games):
            return week, False
    return last, True


def next_kickoff(schedule, week, now=None):
    """The next kickoff in `week`, or None. Advice computed now is only good until then."""
    from . import locks
    now = now or dt.datetime.now(locks.ET)
    ahead = [ko for ko, _ in _kickoffs(schedule, week) if ko and ko > now]
    return min(ahead) if ahead else None


def waiver_clock(schedule, week, now=None):
    """A `now` that makes waivers.build look at `week` (it moves on between Monday and Wednesday by itself)."""
    from . import locks, waivers
    now = now or dt.datetime.now(locks.ET)
    for days in range(0, 8):
        at = now + dt.timedelta(days=days)
        if waivers.claim_week(schedule, at) == week:
            return at
    return now


# ---------------------------------------------------------------- the draft ----
def draft(players, replacement):
    """Ten rosters from [{id, position, ppg}] by a snake draft: each pick is the most season points a game over a
    replacement player, among the positions that roster still has room for. Nobody takes a second QB or TE before the
    bench rounds. Drafting on past points, not on our own values, leaves what real leagues leave: players on the way up
    still on waivers, and benches holding better starts than the lineup."""
    rounds = len(STARTING_SLOTS) + BENCH
    left = sorted(players, key=lambda p: (-(p["ppg"] - replacement.get(p["position"], 0.0)), p["id"]))
    rosters = [[] for _ in range(TEAMS)]
    for rnd in range(rounds):
        order = range(TEAMS) if rnd % 2 == 0 else range(TEAMS - 1, -1, -1)
        for t in order:
            have = {pos: sum(p["position"] == pos for p in rosters[t]) for pos in MOST}
            missing = [pos for pos in MOST if not have[pos]]
            must = missing if rounds - rnd <= len(missing) else None

            def fits(p):
                pos = p["position"]
                if must:
                    return pos in must
                limit = 1 if pos in ("QB", "TE") and rnd < len(STARTING_SLOTS) else MOST[pos]
                return have[pos] < limit
            pick = next((p for p in left if fits(p)), None)
            if pick is None:
                continue
            left.remove(pick)
            rosters[t].append(pick)
    return rosters


def usual_lineup(roster):
    """The lineup a manager who never checks matchups leaves in: the best season average at each spot. Returns ids in
    STARTING_SLOTS order, "0" (Sleeper's empty slot) where nobody fits."""
    from . import lineup
    left = sorted((p for p in roster if p.get("can_play", True)), key=lambda p: (-p["ppg"], p["id"]))
    out = []
    for slot in STARTING_SLOTS:                           # the flex spots come last, so they get what remains
        pick = next((p for p in left if lineup.eligible(slot, p["position"])), None)
        if pick:
            left.remove(pick)
        out.append(pick["id"] if pick else "0")
    return out


def _lineup_gap(roster, starters):
    """How much this week's best lineup beats the usual one, in rest-of-season value: where advice has most to say."""
    from . import waivers
    items = [{"player_id": p["id"], "position": p["position"], "value": p["value"]} for p in roster if p.get("can_play", True)]
    values = {p["id"]: p["value"] for p in roster}
    return waivers.lineup_total(STARTING_SLOTS, items) - sum(values.get(pid, 0.0) for pid in starters)


def _pickup_gain(roster, free):
    """What the best free agent adds to this roster's best lineup."""
    from . import waivers

    def total(players):
        return waivers.lineup_total(STARTING_SLOTS, [{"player_id": p["id"], "position": p["position"], "value": p["value"]}
                                                     for p in players])
    base = total(roster)
    return max([total(roster + [p]) - base for p in free] or [0.0])


def assemble(season, week, rosters, free=()):
    """The league in Sleeper's own JSON shapes. The visitor gets the roster with the most to decide: one that a free
    agent would help, if there is one, and then the one whose usual lineup leaves the most on its bench."""
    lineups = [usual_lineup(r) for r in rosters]
    gaps = [_lineup_gap(r, s) for r, s in zip(rosters, lineups)]
    best_free = [p for pos in MOST for p in sorted((f for f in free if f["position"] == pos), key=lambda f: -f["value"])[:2]]
    helped = [_pickup_gain(r, best_free) >= 0.5 for r in rosters]
    mine = max(range(len(rosters)), key=lambda i: (helped[i], gaps[i], -i))
    order = [mine] + [i for i in range(len(rosters)) if i != mine]        # the visitor's roster is always roster 1
    names = [MY_TEAM_NAME] + OTHER_TEAMS
    out = {"rosters": [], "users": [], "matchups": []}
    ids = list(range(1, len(order) + 1))
    # round robin (circle method), so the opponent changes every week
    turn = (week - 1) % (len(ids) - 1)
    wheel = [ids[0]] + ids[1:][turn:] + ids[1:][:turn]
    pair_of = {rid: k + 1 for k in range(len(ids) // 2) for rid in (wheel[k], wheel[-1 - k])}
    for rid, i in zip(ids, order):
        players = [p["id"] for p in rosters[i]]
        out["rosters"].append({"roster_id": rid, "owner_id": f"{LEAGUE_ID}-{rid}", "league_id": LEAGUE_ID, "players": players,
                               "starters": lineups[i], "reserve": None, "taxi": None,
                               "settings": {"waiver_budget_used": FAAB_SPENT[rid - 1]}})
        out["users"].append({"user_id": f"{LEAGUE_ID}-{rid}", "display_name": names[rid - 1], "avatar": None,
                             "metadata": {"team_name": names[rid - 1]}})
        out["matchups"].append({"roster_id": rid, "matchup_id": pair_of[rid], "players": players, "starters": lineups[i],
                                "points": 0, "players_points": {}})
    out["league"] = {"league_id": LEAGUE_ID, "name": LEAGUE_NAME, "season": str(season), "status": "in_season", "sport": "nfl",
                     "avatar": None, "total_rosters": len(ids), "roster_positions": STARTING_SLOTS + ["BN"] * BENCH,
                     "scoring_settings": dict(SCORING),
                     # playoffs start after the last week: the sample never claims to be in them
                     "settings": {"waiver_type": 2, "waiver_budget": 100, "playoff_week_start": 19, "num_teams": len(ids)}}
    out["week"] = week
    return out


def _build(bundle, week):
    from . import injuries, sleeper, waivers
    scoring = sleeper.scoring_from_sleeper(SCORING).as_dict()
    pool, _ = waivers.cached_pool(scoring, bundle)
    pool = waivers.with_weekly_consensus(pool, bundle["schedule"], week)
    to_sleeper = {}
    for sid, gsis in sleeper.id_crosswalk().items():
        to_sleeper.setdefault(gsis, sid)
    gone = set(bundle.get("retired_ids") or ()) | set(sleeper.inactive_gsis_ids())
    players = []
    for gsis, r in pool.iterrows():
        value, ppg = float(r["value"]), float(r["fpts_per_game"])
        if gsis not in to_sleeper or gsis in gone or r["games"] < 4 or value != value or ppg != ppg:
            continue
        if r.get("injury_status") in waivers.UNAVAILABLE_LONG or injuries.out_long(r, bundle["schedule"]):
            continue
        players.append({"id": to_sleeper[gsis], "position": r["position"], "value": value, "ppg": ppg,
                        "can_play": r.get("injury_status") not in ("Out", "Doubtful")})
    levels = pool.assign(value=pool["fpts_per_game"])[lambda d: d["games"] >= 4]
    replacement = waivers.replacement_levels(levels, STARTING_SLOTS + ["BN"] * BENCH, TEAMS)
    rosters = draft(players, replacement)
    taken = {p["id"] for r in rosters for p in r}
    return assemble(bundle["season"], week, rosters, [p for p in players if p["id"] not in taken])


def league(now=None):
    """The league for the current sample week, drafted on first use and then kept for that week."""
    from . import waivers
    bundle = waivers.load_bundle()
    week, _ = pick_week(bundle["schedule"], now)
    key = (bundle["season"], week)
    hit = _BUILT.get(key)
    if hit:
        return hit
    with FLIGHT.hold(("sample-league", key)):
        hit = _BUILT.get(key)
        if hit is None:
            hit = _build(bundle, week)
            with _LOCK:
                _BUILT.clear()
                _BUILT[key] = hit
    return hit


def preview(team, lab, over=False):
    """The sample in a few lines: the starting lineup, and the one call worth showing: the biggest change the engine
    would make to it, else its closest decision. `call` is None when there is nothing left to decide."""
    def player(row):
        return {"name": row["name"], "position": row["position"], "team": row["team"], "opponent": row.get("opponent"),
                "home": row.get("home"), "matchup_tag": row.get("matchup_tag"), "headshot_url": row.get("headshot_url"), "proj": row.get("PROJ")}
    call = None
    changes = [c for c in lab.get("changes") or [] if c.get("in_row") and c.get("out_row")]
    calls = lab.get("calls") or []
    if changes:
        best = max(changes, key=lambda c: c.get("delta_mean") or 0)
        call = {"kind": "change", "start": player(best["in_row"]), "sit": player(best["out_row"])}
    elif calls:
        call = {"kind": "close", "start": player(calls[0]["starter"]), "sit": player(calls[0]["alt"])}
    starters = [{**player({**p, "name": p.get("player_display_name"), "team": p.get("recent_team")}), "slot": p.get("slot"),
                 "final": bool(p.get("final"))} for p in team["my_team"]["players"] if p.get("is_starter") and not p.get("empty")]
    return {"week": team["nfl_week"], "season_over": over, "starters": starters, "call": call,
            "projected": None if over else (lab.get("before") or {}).get("projected")}


# ---------------------------------------------------------------- the Sleeper side ----
def response(url):
    """Sleeper's answer for a sample-league URL, or None when the URL is not the sample league's."""
    m = _PATH.search(url)
    if not m:
        return None
    part, week = m.group(1), m.group(2)
    built = _BUILT.get(max(_BUILT)) if _BUILT else None
    built = built or league()
    if part is None:
        return built["league"]
    if part == "matchups":
        return built["matchups"] if week and int(week) == built["week"] else []
    return built.get(part, []) if part in ("rosters", "users") else []


def reset():
    _BUILT.clear()
