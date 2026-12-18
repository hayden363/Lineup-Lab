"""The league's real fantasy playoff bracket, from Sleeper's winners_bracket / losers_bracket.

Nothing here is invented: a matchup has a winner only when Sleeper says so, a score appears only when the week's
matchup feed has one, and a slot whose team is not decided yet stays a TBD slot that says where it comes from.
Seeds are the regular-season order the My League tab already uses (record, then points; points first when the
league seeds by points). A round that spans two NFL weeks (a two-week final) shows the first week's score only,
so its score line is left off rather than guessed."""
from . import my_league, sleeper


def _label(n, rounds):
    """Broadcast-style name for a round: Final / Semifinals / Quarterfinals / Round N."""
    left = rounds - n
    return {0: "Final", 1: "Semifinals", 2: "Quarterfinals"}.get(left, f"Round {n}")


def _people(league_id, raw_rosters, settings):
    snap = sleeper.league_snapshot(league_id)
    info = {t["roster_id"]: t for t in snap["teams"]}
    teams = []
    for r in raw_rosters:
        st = r.get("settings") or {}
        rid = r.get("roster_id")
        teams.append({"roster_id": rid, "wins": int(st.get("wins") or 0), "losses": int(st.get("losses") or 0),
                      "ties": int(st.get("ties") or 0),
                      "pf": float(st.get("fpts") or 0) + float(st.get("fpts_decimal") or 0) / 100,
                      "pa": float(st.get("fpts_against") or 0) + float(st.get("fpts_against_decimal") or 0) / 100})
    ranked = my_league.rank_teams(teams, settings.get("playoff_seed_type") == 1)
    seeds = {t["roster_id"]: i for i, t in enumerate(ranked, start=1)}
    rec = {t["roster_id"]: f'{t["wins"]}-{t["losses"]}' + (f'-{t["ties"]}' if t["ties"] else "") for t in teams}
    out = {}
    for rid in seeds:
        i = info.get(rid) or {}
        out[rid] = {"roster_id": rid, "name": i.get("team_name") or f"Team {rid}", "avatar": i.get("avatar_url"),
                    "seed": seeds[rid], "record": rec.get(rid)}
    return out


def _unavailable(reason, **extra):
    return {"available": False, "reason": reason, **extra}


def build_sleeper(league_id, my_roster_id, which="winners", force=False):
    """{available, ...}. available is False (with a plain reason) when there is no bracket to show yet."""
    league = sleeper.get_league(league_id, force=force)
    settings = league.get("settings") or {}
    start = settings.get("playoff_week_start")
    if not start:
        return _unavailable("This league has no playoff bracket.")
    state = {}
    try:
        state = sleeper.get_nfl_state() or {}
    except Exception:
        pass
    same_season = str(league.get("season")) == str(state.get("season") or league.get("season"))
    cur_week = int(state.get("week") or 0) if same_season else 0
    raw = sleeper.get_bracket(league_id, which, force=force) or []
    if not raw:
        return _unavailable("The bracket is set when the regular season ends.", opens_week=int(start))
    decided = any(m.get("w") is not None for m in raw)
    if not decided and cur_week and cur_week < int(start) - 1 and league.get("status") != "complete":
        return _unavailable("The bracket opens when the playoffs start.", opens_week=int(start))

    people = _people(league_id, sleeper.get_rosters(league_id), settings)
    n_rounds = max(m["r"] for m in raw)
    mine = int(my_roster_id) if my_roster_id is not None else None

    rtype = settings.get("playoff_round_type") or 0       # 0 one week a round, 1 two-week final, 2 two weeks a round

    def week_of(r):
        return int(start) + (2 * (r - 1) if rtype == 2 else r - 1)

    def multi_week(r):
        return rtype == 2 or (rtype == 1 and r == n_rounds)

    # one score read per round that has started: the live feed (30 s) for this week, the long cache for old weeks
    points = {}
    for r in range(1, n_rounds + 1):
        wk = week_of(r)
        if cur_week and wk > cur_week:
            continue
        # live feed (30 s) for the current week and the week before it (a finished round can still be settling);
        # the long cache only for older weeks, which can no longer change
        recent = bool(cur_week) and wk >= cur_week - 1
        try:
            rows = sleeper.live_matchups(league_id, wk) if recent else sleeper.get_matchups(league_id, wk, ttl=3600)
        except Exception:
            rows = []
        points[wk] = {e.get("roster_id"): e.get("points") for e in (rows or [])}

    by_id = {m["m"]: m for m in raw}
    rounds = []
    for r in range(1, n_rounds + 1):
        wk = week_of(r)
        ms = []
        for m in sorted((x for x in raw if x["r"] == r), key=lambda x: x["m"]):
            sides = []
            for key in ("t1", "t2"):
                rid = m.get(key)
                src = m.get(key + "_from") or {}
                side = {"roster_id": rid, "tbd": rid is None}
                kind, ref = next(iter(src.items()), (None, None))
                side["from_kind"], side["from_match"] = kind, ref       # which earlier match feeds this slot (draws the connector)
                if rid is not None:
                    side.update(people.get(rid) or {"name": f"Team {rid}", "avatar": None, "seed": None, "record": None})
                    side["roster_id"] = rid
                else:
                    side["name"] = None
                    side["from"] = (f'{"Winner" if kind == "w" else "Loser"} of match {ref}' if ref else "To be decided")
                sides.append(side)
            both = all(s["roster_id"] is not None for s in sides)
            scores = [(points.get(wk) or {}).get(s["roster_id"]) for s in sides]
            started = both and any(sc for sc in scores if sc)
            winner = m.get("w")
            if winner is not None:
                status = "done"
            elif started and cur_week and wk <= cur_week:
                status = "live"
            else:
                status = "set" if both else "tbd"
            show = status in ("done", "live") and not multi_week(r)
            for s, sc in zip(sides, scores):
                s["score"] = round(float(sc), 2) if show and sc is not None else None
                s["won"] = winner is not None and s["roster_id"] == winner
                s["lost"] = winner is not None and s["roster_id"] is not None and s["roster_id"] != winner
                s["is_mine"] = mine is not None and s["roster_id"] == mine
            ms.append({"id": m["m"], "round": r, "place": m.get("p"), "status": status, "winner": winner,
                       "is_mine": any(s["is_mine"] for s in sides), "teams": sides})
        r_status = ("done" if all(x["status"] == "done" for x in ms) else
                    "live" if any(x["status"] == "live" for x in ms) else "upcoming")
        rounds.append({"round": r, "week": wk, "label": _label(r, n_rounds) if which == "winners" else f"Round {r}",
                       "status": r_status, "matchups": ms})

    champ = None
    if which == "winners":
        title = next((m for m in raw if m.get("p") == 1), None)
        if title and title.get("w") is not None:
            champ = dict(people.get(title["w"]) or {"name": f"Team {title['w']}", "roster_id": title["w"]})
    # my road: every match I am in, and whether the run is still alive
    path = [m["id"] for rd in rounds for m in rd["matchups"] if m["is_mine"]]
    alive = None
    if mine is not None and path:
        # alive/next come from title-path matches only: the 3rd-place game (p=3) is a loser's game, not a run
        # still alive. The losers (consolation) bracket has no title, so every one of its matches counts.
        run = [i for i in path if which != "winners" or by_id[i].get("p") in (None, 1)]
        if run:
            last = by_id[run[-1]]
            alive = last.get("w") is None or last.get("w") == mine
        else:
            alive = False
    return {"available": True, "which": which, "league_name": league.get("name"), "season": league.get("season"),
            "my_roster_id": mine, "in_bracket": bool(path), "my_path": path, "alive": alive,
            "has_live": any(rd["status"] == "live" for rd in rounds), "champion": champ,
            "rounds": rounds, "current_week": cur_week or None,
            "note": "Seeds follow regular-season record, then points." if which == "winners" else None}
