"""
TRADE ALERTS — turn trades in a user's leagues into Lineup Lab notifications
============================================================================
What is real, and what is not (checked, not assumed):

  * Sleeper's public API (https://docs.sleeper.com, read-only, no token) lists a league's transactions by week.
    Real leagues only ever return status "complete" and "failed" (checked against a live league: trades are
    "complete", failed waivers are "failed"). A trade that has been PROPOSED but not accepted is not in that feed;
    Sleeper keeps those behind the account's private login, which Lineup Lab never asks for or stores. So for Sleeper
    the alerts are completed trades: yours (kind "my_trade") and everyone else's in the league ("league_trade").
  * ESPN's `mPendingTransactions` view is public and already used by the League tab, so for ESPN a pending trade
    (proposed, or accepted and in the league's review window) IS a real offer (kind "offer" when it involves you).

Pure event building lives in `detect_events` so it is testable without the network. `sync_user` is the only
function that touches the database; it records each trade once per account (the table's UNIQUE key is the
dedupe), seeds a league's existing trades as already read on first sight, and is rate-limited per account.
"""

import threading
import time

from . import db, league_trades as league_trades_layer, sleeper

SYNC_MIN_GAP = 90         # seconds between polls of one account's leagues (the endpoint can be called as often as the UI likes)
MAX_LEAGUES = 4           # connected teams polled per account
BASELINE = "__baseline__"

_last_sync = {}
_lock = threading.Lock()


def _names(side):
    return [x["name"] for x in side["receives"]] or ["nothing"]


def _join(names):
    return ", ".join(names[:3]) + (f" +{len(names) - 3} more" if len(names) > 3 else "")


def detect_events(trades, my_roster_id, league_id, platform="sleeper", league_name=""):
    """One event per trade, in the same order. A trade is `involves_me` when my roster is on one side of it."""
    out = []
    for t in trades or []:
        sides = t.get("sides") or []
        mine = next((s for s in sides if s.get("roster_id") == my_roster_id), None)
        other = next((s for s in sides if s is not mine), None)
        pending = t.get("status") in ("Proposed", "Under league review")
        # The feed says who is on each side, not who proposed it: pending wording stays neutral about that.
        if mine and pending:
            kind, title = "offer", "A pending trade involves your team"
            body = (f"Pending trade with {other['team'] if other else 'another team'}: you would get {_join(_names(mine))}"
                    f"{', they would get ' + _join(_names(other)) if other else ''}.")
        elif pending:
            kind, title = "league_trade", "Trade pending in your league"
            body = (f"{sides[0]['team']} and {sides[1]['team']} have a trade pending: "
                    + " / ".join(f"{s['team']} would get {_join(_names(s))}" for s in sides[:2]) + ".") if len(sides) >= 2 else "A trade is pending."
        elif mine:
            kind, title = "my_trade", "Your trade went through"
            body = f"You got {_join(_names(mine))}" + (f" from {other['team']}." if other else ".")
        else:
            kind = "league_trade"
            title = "New trade in your league"
            body = " / ".join(f"{s['team']} gets {_join(_names(s))}" for s in sides[:2]) or "A trade was made."
        out.append({"trade_id": str(t["id"]), "league_id": str(league_id), "platform": platform, "kind": kind,
                    "involves_me": mine is not None, "title": title, "body": body, "trade_at": _num(t.get("at")),
                    "payload": {"trade_id": str(t["id"]), "league_id": str(league_id), "league_name": league_name,
                                "platform": platform, "my_roster_id": my_roster_id, "status": t.get("status") or "Completed",
                                "week": t.get("week"), "at": t.get("at"), "votes": t.get("votes"), "sides": sides}})
    return out


def _num(v):
    try:
        return float(v) if v is not None else None
    except (TypeError, ValueError):
        return None


def fetch_trades(team, user_id, seeding):
    """The trades to look at for one connected team. First sight reads the whole season (to record it silently);
    after that only the latest two weeks, so a poll is two cached requests, not a whole season of them."""
    if team.get("platform") == "espn":
        from . import espn as espn_layer
        espn_s2, swid = db.get_espn_secrets(user_id)
        league = espn_layer.get_league(team["league_id"], espn_layer.resolve_year(), espn_s2, swid)
        trades = league_trades_layer.espn_trade_log(league, [])          # pending only: the completed feed needs the user's login
        return _with_gsis(trades, espn_layer.id_crosswalk())
    live = max(1, int(sleeper.get_nfl_state().get("week") or 1))
    weeks = range(1, live + 1) if seeding else range(max(1, live - 1), live + 1)
    # Seeding records a baseline: a week that failed to load must fail the sync (nothing written), not leave a hole
    # that later shows up as a "new" trade.
    return _with_gsis(league_trades_layer.league_trades(team["league_id"], weeks, strict=seeding), sleeper.id_crosswalk())


def _with_gsis(trades, crosswalk):
    """Copies of the trades whose players also carry `gsis_id`, the id this app's values are keyed on (Sleeper and
    ESPN ids are the platforms' own). A player the crosswalk doesn't know gets None and is left out of the verdict."""
    out = []
    for t in trades:
        sides = []
        for s in t["sides"]:
            sd = dict(s)
            for k in ("receives", "gives"):
                sd[k] = [dict(x, gsis_id=crosswalk.get(str(x.get("player_id")))) if x.get("kind") == "player" else dict(x) for x in s[k]]
            sides.append(sd)
        out.append(dict(t, sides=sides))
    return out


def sync_user(user_id, teams, now=None, fetch=None, min_gap=SYNC_MIN_GAP, force=False):
    """Look for trades the account has not been told about and record them. Returns {"new": n, "synced": bool}.
    `synced` is False when the per-account rate limit skipped the poll (the stored alerts are still returned
    by the caller). Failures on one league never stop the others."""
    now = now if now is not None else time.time()
    with _lock:
        last = _last_sync.get(user_id)
        if not force and last is not None and now - last < min_gap:
            return {"new": 0, "synced": False}
        _last_sync[user_id] = now
        if len(_last_sync) > 5000:
            for k in [k for k, v in _last_sync.items() if now - v > 3600]:
                _last_sync.pop(k, None)
    fetch = fetch or fetch_trades
    new = 0
    seen_leagues = set()
    for team in list(teams or [])[:MAX_LEAGUES * 2]:
        key = (team.get("platform") or "sleeper", str(team["league_id"]))
        if key in seen_leagues or len(seen_leagues) >= MAX_LEAGUES:
            continue
        seen_leagues.add(key)
        try:
            seeding = not db.league_has_trade_alerts(user_id, team["league_id"])
            trades = fetch(team, user_id, seeding)
            events = detect_events(trades, int(team["roster_id"]), team["league_id"], key[0], team.get("league_name") or "")
            if seeding:
                # First sight: what already happened is recorded as read. A pending offer to you is still news.
                # The baseline row goes in LAST: it is what says "seeded", so a second request arriving mid-seed
                # still seeds (silently) instead of announcing the history as new.
                for ev in events:
                    db.add_trade_notification(user_id, ev, read=ev["kind"] != "offer", now=now)
                db.add_trade_notification(user_id, {"league_id": team["league_id"], "platform": key[0], "trade_id": BASELINE,
                                                    "kind": "baseline"}, read=True, now=now)
                new += sum(1 for ev in events if ev["kind"] == "offer")
            else:
                for ev in events:
                    if db.add_trade_notification(user_id, ev, read=False, now=now):
                        new += 1
            if key[0] == "espn":
                # ESPN's pending feed is the only source of offers: one that has left it was accepted, voted down or withdrawn.
                db.expire_trade_offers(user_id, team["league_id"], [ev["trade_id"] for ev in events if ev["kind"] == "offer"], now=now)
        except Exception as e:
            print(f"[trade-alerts] couldn't sync a league: {type(e).__name__}")
    return {"new": new, "synced": True}


def public_item(row):
    """A stored notification as the API returns it."""
    return {"id": row["id"], "league_id": row["league_id"], "platform": row["platform"], "trade_id": row["trade_id"],
            "kind": row["kind"], "involves_me": row["involves_me"], "title": row["title"], "body": row["body"],
            "trade": row["payload"], "trade_at": row["trade_at"], "created_at": row["created_at"],
            "unread": row["read_at"] is None}
