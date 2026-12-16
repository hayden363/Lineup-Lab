"""
PRE-KICKOFF CAPTURE
===================
engine/pregame.py can only freeze a projection that somebody computed before kickoff. This computes it for every player
in every connected league shortly before each kickoff, so it does not depend on anyone opening My Team in time.
engine/refresh_scheduler.py calls run_once() every few minutes; it does work only when a game kicks off within
WINDOW_SECONDS and that kickoff has not been captured yet. Nothing is computed for a game that has started, so a missed
kickoff (the app was down) stays empty.

Bounded on purpose: each league is computed once per (league, scoring), at most PREGAME_CAPTURE_MAX leagues (default 40,
most recently active first; 0 turns capture off), one at a time with a short pause so visitors keep being served.
Needs DATABASE_URL: without a database there are no connected leagues to read.
"""
import os
import time
from datetime import datetime

from . import data, db, locks, pregame
from .scoring import PRESETS

WINDOW_SECONDS = 75 * 60        # after inactives are out (about 90 minutes before kickoff)
TICK_SECONDS = 10 * 60
PAUSE_SECONDS = 2
_DONE = set()                   # kickoff timestamps already captured by this process


def max_leagues():
    try:
        return max(0, int(os.environ.get("PREGAME_CAPTURE_MAX", "40")))
    except ValueError:
        return 40


def upcoming_kickoffs(schedule, now):
    """{kickoff epoch seconds: week} for regular-season games starting within WINDOW_SECONDS after `now`."""
    games = schedule[schedule["game_type"] == "REG"] if "game_type" in schedule.columns else schedule
    out = {}
    for week, day, clock in zip(games["week"], games["gameday"], games["gametime"]):
        if not isinstance(day, str) or not isinstance(clock, str):
            continue
        try:
            at = datetime.strptime(f"{day} {clock}", "%Y-%m-%d %H:%M").replace(tzinfo=locks.ET).timestamp()
        except ValueError:
            continue
        if now < at <= now + WINDOW_SECONDS:
            out[at] = int(week)
    return out


def leagues(rows, limit):
    """One row per (platform, league, scoring preset): that is one set of projections."""
    seen, out = set(), []
    for r in rows:
        key = (r.get("platform") or "sleeper", str(r["league_id"]), r.get("scoring_preset") or "")
        if key not in seen:
            seen.add(key)
            out.append(r)
    return out[:limit]


def _capture_league(row, week):
    from . import tools          # imported here: tools pulls in the whole engine
    scoring = PRESETS.get(row.get("scoring_preset") or "")          # None = the league's own rules, as My Team does
    if row.get("platform") == "espn":
        espn_s2, swid = db.get_espn_secrets(row["user_id"])
        tools.my_team_espn(row["league_id"], int(row["roster_id"]), scoring=scoring, week=week,
                           espn_s2=espn_s2, swid=swid, every_roster=True)
    else:
        tools.my_team(row["league_id"], int(row["roster_id"]), scoring=scoring, week=week, every_roster=True)


def run_once(now=None, schedule=None, sleep=time.sleep):
    """Capture any kickoff that is coming up. Returns the number of leagues computed; one bad league never stops the rest."""
    limit = max_leagues()
    if not db.DATABASE_URL or not limit:
        return 0
    now = time.time() if now is None else now
    due = upcoming_kickoffs(data.load_schedule() if schedule is None else schedule, now)
    due = {at: week for at, week in due.items() if at not in _DONE}
    if not due:
        return 0
    targets = leagues(db.capture_targets(), limit)
    done = failed = 0
    for week in sorted(set(due.values())):
        for row in targets:
            try:
                _capture_league(row, week)
                done += 1
            except Exception as e:
                failed += 1
                print(f"[pregame] capture skipped one league: {type(e).__name__}")
            pregame.flush()
            sleep(PAUSE_SECONDS)
    _DONE.update(due)
    print(f"[pregame] captured {done} league(s) before kickoff, {failed} skipped")
    return done
