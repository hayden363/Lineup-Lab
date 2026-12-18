"""
LEAGUE TRADES — what changed hands, who gave and who got
============================================================
Reads Sleeper's transactions feed and turns each completed trade into a
two-sided summary a person can read: for every team, the players and picks it
received and gave up. Pure parsing lives in `parse_trade` so it can be tested
without the network.
"""

import threading
import time
from concurrent.futures import ThreadPoolExecutor

from . import sleeper

TRADES_TTL = 120          # a finished trade list is reused this long (same as sleeper.TRADE_TTL for the raw weeks)
_RESULT = {}              # (league_id, weeks) -> (computed_at, trades)
_RESULT_LOCK = threading.Lock()


def parse_trade(tx, team_names, player_name):
    """`tx` is one Sleeper transaction dict. `team_names` is {roster_id: name};
    `player_name(sleeper_id)` returns a display name. Returns None unless it's
    a completed trade. Each side lists what that roster RECEIVED."""
    if tx.get("type") != "trade" or tx.get("status") != "complete":
        return None
    sides = {rid: {"roster_id": rid, "team": team_names.get(rid, f"Team {rid}"), "receives": [], "gives": []}
             for rid in tx.get("roster_ids") or []}
    for pid, rid in (tx.get("adds") or {}).items():
        sides.setdefault(rid, {"roster_id": rid, "team": team_names.get(rid, f"Team {rid}"), "receives": [], "gives": []})
        sides[rid]["receives"].append({"kind": "player", "player_id": pid, "name": player_name(pid)})
    for pid, rid in (tx.get("drops") or {}).items():
        sides.setdefault(rid, {"roster_id": rid, "team": team_names.get(rid, f"Team {rid}"), "receives": [], "gives": []})
        sides[rid]["gives"].append({"kind": "player", "player_id": pid, "name": player_name(pid)})
    for pk in tx.get("draft_picks") or []:
        label = f"{pk.get('season')} round {pk.get('round')} pick"
        new_owner, old_owner = pk.get("owner_id"), pk.get("previous_owner_id")
        if new_owner in sides:
            sides[new_owner]["receives"].append({"kind": "pick", "name": label})
        if old_owner in sides:
            sides[old_owner]["gives"].append({"kind": "pick", "name": label})
    return {"id": tx.get("transaction_id"), "week": tx.get("leg"),
            "at": tx.get("status_updated") or tx.get("created"), "sides": list(sides.values())}


def league_trades(league_id, weeks, force=False, strict=False):
    """Completed trades across `weeks` (iterable of week numbers), newest
    first. A week Sleeper has no data for is skipped, not fatal. The weeks are
    fetched in parallel (one request each, a league mid-season is 10+ of them
    and used to be fetched one after another), and the finished list is reused
    for TRADES_TTL seconds so reopening My Team does not refetch everything.
    With strict=True a week that fails to load raises instead of being skipped (a caller recording a baseline
    must not treat a partial history as the whole one)."""
    weeks = list(weeks)
    key = (str(league_id), tuple(weeks))
    if not force:
        with _RESULT_LOCK:
            hit = _RESULT.get(key)
        if hit and time.time() - hit[0] < TRADES_TTL:
            return [dict(t) for t in hit[1]]
    teams = {t["roster_id"]: t["team_name"] for t in sleeper.league_snapshot(league_id)["teams"]}
    players = sleeper.all_players()

    def name(pid):
        p = players.get(pid) or {}
        return p.get("full_name") or " ".join(x for x in (p.get("first_name"), p.get("last_name")) if x) or str(pid)

    def week_txs(w):
        try:
            return sleeper.get_transactions(league_id, w, force=force)
        except Exception:
            if strict:
                raise
            return []

    out = []
    with ThreadPoolExecutor(max_workers=min(6, max(1, len(weeks)))) as pool:
        for txs in pool.map(week_txs, weeks):
            for tx in txs or []:
                t = parse_trade(tx, teams, name)
                if t:
                    out.append(t)
    out.sort(key=lambda t: t.get("at") or 0, reverse=True)
    with _RESULT_LOCK:
        if len(_RESULT) > 200:
            _RESULT.clear()
        _RESULT[key] = (time.time(), out)
    return [dict(t) for t in out]


def parse_espn_trades(activities):
    """ESPN's recent-activity feed as the same two-sided trade summaries.

    Each Activity holds one (team, action, player, bid) tuple per player moved;
    a TRADED action's team is the team that RECEIVED that player. In a
    two-team trade each side's gives are therefore the other side's receives.
    With three or more teams ESPN doesn't say who sent what, so gives stay
    empty rather than guessed."""
    out = []
    for act in activities or []:
        sides = {}
        for team, action, player, _bid in getattr(act, "actions", []) or []:
            if action != "TRADED" or team is None:
                continue
            tid = getattr(team, "team_id", None)
            side = sides.setdefault(tid, {"roster_id": tid, "team": getattr(team, "team_name", None) or f"Team {tid}",
                                          "receives": [], "gives": []})
            pid = getattr(player, "playerId", None)
            side["receives"].append({"kind": "player", "player_id": pid,
                                     "name": getattr(player, "name", None) or str(player)})
        if len(sides) < 2:
            continue
        if len(sides) == 2:
            a, b = sides.values()
            a["gives"], b["gives"] = list(b["receives"]), list(a["receives"])
        ids = sorted(str(x["player_id"]) for sd in sides.values() for x in sd["receives"])
        out.append({"id": f"espn-{getattr(act, 'date', '')}-{'-'.join(ids)}", "week": None,
                    "at": getattr(act, "date", None), "sides": list(sides.values())})
    out.sort(key=lambda t: t.get("at") or 0, reverse=True)
    return out


def parse_espn_pending(pending, team_names, player_name):
    """Trades ESPN lists as pending (proposed, or accepted and sitting in the
    league's review window), from its public `mPendingTransactions` view.
    Each item says which team sends a player to which, so both sides are exact.
    `teamActions` holds every team's response, which becomes the vote tally."""
    out = []
    for tx in pending or []:
        items = [i for i in tx.get("items") or [] if i.get("type") == "TRADE"]
        if not tx.get("type", "").startswith("TRADE") or not items:
            continue
        sides = {}
        def side(tid):
            return sides.setdefault(tid, {"roster_id": tid, "team": team_names.get(tid, f"Team {tid}"),
                                          "receives": [], "gives": []})
        for it in items:
            pl = {"kind": "player", "player_id": it.get("playerId"), "name": player_name(it.get("playerId"))}
            side(it.get("toTeamId"))["receives"].append(pl)
            side(it.get("fromTeamId"))["gives"].append(pl)
        actions = tx.get("teamActions") or {}
        tally = {"approved": 0, "vetoed": 0, "accepted": 0}
        for act in actions.values():
            key = {"APPROVED": "approved", "VETOED": "vetoed", "ACCEPTED": "accepted"}.get(act)
            if key:
                tally[key] += 1
        reviewing = tx.get("type") == "TRADE_ACCEPT"
        out.append({"id": f"espn-{tx.get('id')}", "week": None, "at": tx.get("acceptedDate") or tx.get("proposedDate"),
                    "status": "Under league review" if reviewing else "Proposed",
                    "votes": tally if reviewing else None,
                    "review_ends": tx.get("processDate") if reviewing else None,
                    "sides": list(sides.values())})
    out.sort(key=lambda t: t.get("at") or 0, reverse=True)
    return out


def espn_trade_log(league, activities=None):
    """Pending trades (public, always) followed by completed ones (only when the
    caller passes ESPN's recent activity, which needs the user's ESPN login)."""
    names = {t.team_id: t.team_name for t in league.teams}
    pm = getattr(league, "player_map", {})
    pending = league.espn_request.league_get(params={"view": "mPendingTransactions"}).get("pendingTransactions", [])
    log = parse_espn_pending(pending, names, lambda pid: pm.get(pid) or str(pid))
    done = parse_espn_trades(activities)
    for t in done:
        t.setdefault("status", "Completed")
    return log + done


def new_trades(trades, seen_ids):
    """Trades whose id isn't in `seen_ids` — what to flag as 'new' to the user."""
    seen = set(seen_ids or [])
    return [t for t in trades if t["id"] not in seen]
