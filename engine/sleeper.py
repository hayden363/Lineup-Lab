"""
LEAGUE SYNC — Sleeper
=======================
WalterPicks' other core pitch is "advice custom to your exact league" via
platform sync. Sleeper's API is fully public and read-only (just a league
ID — no login, no OAuth, no credentials), so it's the cleanest place to
start. ESPN/Yahoo/CBS support is the natural next step (their private
leagues need a cookie the user copies from their own browser session --
never something we'd collect via a login form).

Player identity crosswalk (Sleeper's numeric IDs -> our gsis-based
player_id) comes from nfl_data_py.import_ids(), which is itself a free,
public table nflverse maintains -- it links dozens of platforms' IDs
together, including Sleeper's. We only ever use it as an ID map, never to
pull grades from any paid source.
"""

import gc
import json
import os
import re
import sys
import threading
import time

import pandas as pd
import requests

from .data import CACHE_DIR
from .flight import FLIGHT
from .scoring import ScoringSettings

SLEEPER_BASE = "https://api.sleeper.app/v1"
AVATAR_BASE = "https://sleepercdn.com/avatars/thumbs"
JSON_TTL = 15 * 60         # league settings and users: refresh every 15 min
ROSTER_TTL = 60            # rosters and weekly lineups change on every add, drop and lineup save: look again each minute
PLAYERS_MISS_REFETCH = 60 * 60   # a rostered id missing from the cached player list refetches it, at most hourly
CROSSWALK_TTL = 24 * 60 * 60  # id crosswalk: refresh daily
TRENDING_TTL = 30 * 60     # trending adds/drops: refresh every 30 min
PLAYERS_TTL = 24 * 60 * 60    # full player list (~5-15MB): Sleeper asks for at most once/day
# A forced refresh asks for the player list and the id crosswalk from three places in a row (retired ids, injury
# status, injury body part). Within this window a forced request reuses what was just fetched instead of
# downloading and parsing the same data again: same data, a third of the memory peak. Kept short so a separate
# manual refresh a little later still fetches fresh data.
FORCE_REUSE_SECONDS = 30   # the three steps run within ~10 s of each other (the whole refresh is ~11 s on Render)

# The only per-player fields anything in this app reads from Sleeper's player list (all_players() callers:
# live_injury_statuses, live_injury_body_parts, inactive_gsis_ids, resolve_unscored_player, league_trades). The
# list holds 53 fields for every player who ever played; the full list stays on disk untouched. If new code
# needs another field from all_players(), add it here or it will read as missing.
PLAYER_FIELDS = ("first_name", "last_name", "full_name", "position", "team",
                 "injury_status", "injury_body_part", "depth_chart_order")


def _slim_players(raw):
    """Sleeper player list -> the same list with only PLAYER_FIELDS per player (a field the player lacks stays
    absent, so .get() behaves exactly as it did on the full record)."""
    return {pid: {f: p[f] for f in PLAYER_FIELDS if f in p} for pid, p in raw.items()}


def _release_memory():
    """Hand memory freed by a big parse back to the OS. Matters on Linux (Render), where glibc keeps freed pages."""
    gc.collect()
    if sys.platform.startswith("linux"):
        try:
            import ctypes
            ctypes.CDLL("libc.so.6").malloc_trim(0)
        except Exception:
            pass

# accepts a bare league ID or any Sleeper URL that has one in it, e.g.
# https://sleeper.com/leagues/289646328504385536  or  .../leagues/289646328504385536/team
LEAGUE_ID_RE = re.compile(r"(\d{10,25})")


def parse_league_id(raw):
    """Bare ID or a pasted Sleeper league URL -> the numeric league ID, or
    None if nothing that looks like one is found."""
    if not raw:
        return None
    raw = raw.strip()
    m = LEAGUE_ID_RE.search(raw)
    return m.group(1) if m else None


# a Sleeper username (optionally typed with an @); anything with a slash, dot or space is a URL, and digits alone are an ID
USERNAME_RE = re.compile(r"^@?([A-Za-z0-9_]{2,40})$")


def parse_username(raw):
    """The username in what was typed into the connect box, or None when it should be read as a league URL or ID."""
    m = USERNAME_RE.match((raw or "").strip())
    if not m or m.group(1).isdigit():
        return None
    return m.group(1)


def _public_get(url, timeout=15):
    """One uncached read of Sleeper's public API. None when Sleeper has nothing there."""
    resp = requests.get(url, timeout=timeout)
    if resp.status_code == 404:
        return None
    resp.raise_for_status()
    return resp.json()


def user_leagues(username):
    """A Sleeper user's NFL leagues for the current season, from the public API (no sign-in, nothing stored):
    {"user_id", "season", "leagues": [{league_id, name, total_rosters}]}, or None when there is no such user.
    Not cached on disk: the name is free text from a visitor."""
    user = _public_get(f"{SLEEPER_BASE}/user/{username}")
    if not user or not user.get("user_id"):
        return None
    state = get_nfl_state()
    season = str(state.get("league_season") or state.get("season") or "")
    rows = _public_get(f"{SLEEPER_BASE}/user/{user['user_id']}/leagues/nfl/{season}") or []
    leagues = [{"league_id": str(lg["league_id"]), "name": lg.get("name") or "Unnamed league",
                "total_rosters": lg.get("total_rosters")} for lg in rows if lg.get("league_id")]
    return {"user_id": str(user["user_id"]), "season": season, "leagues": leagues}


def avatar_url(avatar_id):
    return f"{AVATAR_BASE}/{avatar_id}" if avatar_id else None


def _json_cache_path(name):
    return os.path.join(CACHE_DIR, f"sleeper_{name}.json")


# Process-lifetime in-memory front-cache, same idea as data.py's _MEM —
# without it, a "cache hit" here still meant re-reading and re-parsing the
# on-disk JSON from scratch on every single call. Harmless for the small
# per-league payloads, but all_players() (~5-15MB, every NFL player ever)
# is called once per unscored roster slot (DEF/K/crosswalk-miss) — a real
# league sync calls it dozens of times per request (measured: 97 calls,
# 8.2s of an 11.4s my_team() request, almost entirely JSON parsing the
# same bytes over and over). Keyed by cache_name, same as the disk cache.
_MEM: dict = {}


# When Sleeper is slow or down, a saved copy stands in: for live points only briefly, for everything else for hours.
STALE_MAX = 6 * 60 * 60
LIVE_STALE_MAX = 5 * 60
STALE_TIMEOUT = 4           # with a copy to fall back on, a request is not held longer than this
RETRY_AFTER = 10            # after a failed read, Sleeper is not asked for the same thing again for this long
MEM_MAX = 500               # entries kept in memory (a handful per league); the files stay on disk
_FAILED: dict = {}          # cache_name -> (failed_at, exception)


def _remember(cache_name, fetched_at, data):
    if cache_name not in _MEM and len(_MEM) >= MEM_MAX:
        oldest = sorted((k for k in list(_MEM) if k != "all_players"), key=lambda k: _MEM.get(k, (0,))[0])
        for k in oldest[:MEM_MAX // 5]:
            _MEM.pop(k, None)
    _MEM[cache_name] = (fetched_at, data)


def _saved(cache_name, ttl, slim):
    """(fetched_at, data) no older than `ttl`, from memory or else disk; None without one."""
    mem = _MEM.get(cache_name)
    if mem and (time.time() - mem[0]) < ttl:
        return mem
    path = _json_cache_path(cache_name)
    try:
        mtime = os.path.getmtime(path)
        if (time.time() - mtime) >= ttl:
            return None
        with open(path) as f:
            data = json.load(f)
    except (OSError, ValueError):
        return None
    if slim:
        data = slim(data)
        _release_memory()
    _remember(cache_name, mtime, data)
    return mtime, data


def _fetch(url, cache_name, timeout, slim):
    resp = requests.get(url, timeout=timeout)
    resp.raise_for_status()
    data = resp.json()
    del resp
    path = _json_cache_path(cache_name)
    tmp = f"{path}.{threading.get_ident()}.tmp"
    with open(tmp, "w") as f:
        json.dump(data, f)
    os.replace(tmp, path)          # another request reading this file sees the old copy or the new one, never half
    if slim:
        data = slim(data)
        _release_memory()
    _remember(cache_name, time.time(), data)
    return data


def _cached_get(url, cache_name, ttl, force=False, timeout=15, slim=None):
    """`slim`, when given, shrinks the parsed payload before it is kept in memory; the file on disk stays complete.

    However many requests find the same entry expired, one of them asks Sleeper. The rest use the copy that just
    expired if there is one, and otherwise wait for that one answer. A failed or slow read falls back on the saved
    copy too. `force` always asks Sleeper and reports its failure."""
    if "/league/sample" in url:                      # the made-up sample league lives in memory (engine/sample_league.py)
        from . import sample_league
        made_up = sample_league.response(url)
        if made_up is not None:
            return made_up
    if force:
        return _fetch(url, cache_name, timeout, slim)
    hit = _saved(cache_name, ttl, slim)
    if hit:
        return hit[1]
    old = _saved(cache_name, LIVE_STALE_MAX if ttl <= LIVE_MATCHUP_TTL else ttl + STALE_MAX, slim)
    key = ("sleeper", cache_name)
    if old and FLIGHT.busy(key):
        return old[1]
    with FLIGHT.hold(key):
        hit = _saved(cache_name, ttl, slim)          # someone else may have fetched it while we waited
        if hit:
            return hit[1]
        failed = _FAILED.get(cache_name)
        if failed and (time.time() - failed[0]) < RETRY_AFTER:
            if old:
                return old[1]
            raise failed[1].with_traceback(None)
        try:
            data = _fetch(url, cache_name, STALE_TIMEOUT if old else timeout, slim)
        except Exception as e:
            if len(_FAILED) > MEM_MAX:
                _FAILED.clear()
            _FAILED[cache_name] = (time.time(), e)
            if old:
                print(f"[sleeper] {cache_name}: using the copy from {int((time.time() - old[0]) / 60)} min ago "
                      f"({type(e).__name__})")
                return old[1]
            raise
        _FAILED.pop(cache_name, None)
        return data


def get_league(league_id, force=False):
    return _cached_get(f"{SLEEPER_BASE}/league/{league_id}", f"league_{league_id}", JSON_TTL, force)


def get_rosters(league_id, force=False):
    return _cached_get(f"{SLEEPER_BASE}/league/{league_id}/rosters", f"rosters_{league_id}", ROSTER_TTL, force)


TRADE_TTL = 120   # trades should show up within a couple of minutes


def get_transactions(league_id, week, force=False):
    """Every transaction (trade, waiver, free agent) in one week/round."""
    return _cached_get(f"{SLEEPER_BASE}/league/{league_id}/transactions/{week}",
                       f"tx_{league_id}_{week}", TRADE_TTL, force)


def get_users(league_id, force=False):
    return _cached_get(f"{SLEEPER_BASE}/league/{league_id}/users", f"users_{league_id}", JSON_TTL, force)


BRACKET_TTL = 120   # a finished round settles within minutes; live scores come from the matchups feed instead


def get_bracket(league_id, which="winners", force=False):
    """Sleeper's own playoff bracket for a league: a list of {r, m, t1, t2, w, l, t1_from, t2_from, p}.
    `which` is "winners" (the title bracket) or "losers" (the consolation bracket)."""
    if which not in ("winners", "losers"):
        raise ValueError("which must be winners or losers")
    return _cached_get(f"{SLEEPER_BASE}/league/{league_id}/{which}_bracket", f"bracket_{which}_{league_id}", BRACKET_TTL, force)


def get_nfl_state(force=False):
    """Sleeper's live 'what week is it' — the real NFL calendar, independent
    of which season our own stats engine has data for."""
    return _cached_get(f"{SLEEPER_BASE}/state/nfl", "nfl_state", 60 * 60, force)


def get_league_drafts(league_id, force=False):
    return _cached_get(f"{SLEEPER_BASE}/league/{league_id}/drafts", f"drafts_{league_id}", JSON_TTL, force)


def get_draft(draft_id, force=False):
    """Live drafts refresh fast — short TTL so pick tracking feels real-time."""
    return _cached_get(f"{SLEEPER_BASE}/draft/{draft_id}", f"draft_{draft_id}", 15, force)


def get_draft_picks(draft_id, force=False):
    return _cached_get(f"{SLEEPER_BASE}/draft/{draft_id}/picks", f"draftpicks_{draft_id}", 15, force)


def build_pick_order(draft):
    """The full pick_no -> roster_id schedule for a snake draft, computed
    from slot_to_roster_id (who sits in which draft slot) — Sleeper's
    /picks endpoint only tells you picks already made, not who's on the
    clock next, so this fills in the rest of the board."""
    slot_to_roster = {int(k): v for k, v in (draft.get("slot_to_roster_id") or {}).items()}
    teams = draft.get("settings", {}).get("teams") or len(slot_to_roster)
    rounds = draft.get("settings", {}).get("rounds") or 15
    is_snake = draft.get("type", "snake") == "snake"

    order = []
    pick_no = 1
    for rnd in range(1, rounds + 1):
        slots = range(1, teams + 1)
        if is_snake and rnd % 2 == 0:
            slots = range(teams, 0, -1)
        for slot in slots:
            order.append({"pick_no": pick_no, "round": rnd, "draft_slot": slot,
                           "roster_id": slot_to_roster.get(slot)})
            pick_no += 1
    return order


def clear_league_caches(league_id):
    """Forget the cached rosters and weekly lineups for one league, so the next read refetches them."""
    prefixes = (f"rosters_{league_id}", f"matchups_{league_id}_")
    for name in [k for k in _MEM if k.startswith(prefixes)]:
        _MEM.pop(name, None)
    try:
        import glob
        for pre in prefixes:
            for f in glob.glob(os.path.join(CACHE_DIR, f"sleeper_{pre}*.json")):
                os.remove(f)
    except OSError as e:
        print(f"[sleeper] couldn't clear cached files for league {league_id}: {e}")


def get_matchups(league_id, week, force=False, ttl=None):
    """Head-to-head fantasy matchups for one week: a list of per-roster
    entries sharing a matchup_id with their opponent. `ttl` overrides the
    default ROSTER_TTL for a caller that needs fresher data (see live_matchups)."""
    return _cached_get(f"{SLEEPER_BASE}/league/{league_id}/matchups/{week}",
                        f"matchups_{league_id}_{week}", ROSTER_TTL if ttl is None else ttl, force)


LIVE_MATCHUP_TTL = 30   # points move by the minute on game days; every viewer of a league shares one fetch per window


def live_matchups(league_id, week):
    """Matchups with players_points for live scoring: the same cache entry as get_matchups, accepted for only 30 s."""
    return get_matchups(league_id, week, ttl=LIVE_MATCHUP_TTL)


def get_trending(kind="add", lookback_hours=48, limit=50, force=False):
    """Real platform-wide add/drop counts over the last `lookback_hours` —
    Sleeper's own 'who's trending' signal, not something we're inferring."""
    url = f"{SLEEPER_BASE}/players/nfl/trending/{kind}?lookback_hours={lookback_hours}&limit={limit}"
    return _cached_get(url, f"trending_{kind}_{lookback_hours}_{limit}", TRENDING_TTL, force)


def trending_gsis_counts(kind="add", lookback_hours=48, limit=100):
    """{gsis_player_id: add/drop count} — trending data translated through
    the id crosswalk so it can be joined onto our board by player_id."""
    crosswalk = id_crosswalk()
    raw = get_trending(kind=kind, lookback_hours=lookback_hours, limit=limit)
    out = {}
    for row in raw:
        gsis = crosswalk.get(str(row.get("player_id")))
        if gsis:
            out[gsis] = row.get("count", 0)
    return out


def all_players(force=False):
    """Sleeper's full player list — the same data every real Sleeper league
    (including yours) is built on. Cached at most once/day per Sleeper's own
    guidance for this endpoint.

    This is the freshest 'is this player actually still in the league'
    signal available to us: our own season stats lag (see engine/data.py —
    the app may be valuing players off a season that isn't the live one),
    so a player who retired or went unsigned after that season would still
    look fine by the numbers alone. Sleeper's live `team` field catches
    that: no current NFL team means they can't really be added in any
    fantasy league right now, whatever the reason."""
    if force:
        mem = _MEM.get("all_players")
        if mem and (time.time() - mem[0]) < FORCE_REUSE_SECONDS:
            force = False   # fetched seconds ago by an earlier step of this same refresh: nothing newer exists
    return _cached_get(f"{SLEEPER_BASE}/players/nfl", "all_players", PLAYERS_TTL, force, slim=_slim_players)


def live_injury_statuses(force=False):
    """gsis_id -> current injury designation (Out/Doubtful/Questionable/...),
    straight from Sleeper's live player list — the actual "is this real
    person playing this week" signal, refreshed on Sleeper's own cadence
    (see all_players), not tied to whatever stat season the app's box-score
    data happens to be pinned to (engine/data.py's season resolver, which
    can genuinely lag a full season behind — see README). A player's own
    box-score-derived metrics can be perfectly real and still describe a
    season that's over; this field describes right now."""
    players = all_players(force=force)
    crosswalk = id_crosswalk(force=force)
    out = {}
    for sleeper_id, p in players.items():
        status = p.get("injury_status")
        if not status:
            continue
        gsis_id = crosswalk.get(sleeper_id)
        if gsis_id:
            out[gsis_id] = status
    return out


def live_teams(force=False):
    """gsis_id -> the NFL team Sleeper lists him on right now (nflverse spelling, LAR -> LA). The stats table only knows
    the team he last played a game for, so a player who has since signed elsewhere needs this."""
    players = all_players(force=force)
    crosswalk = id_crosswalk(force=force)
    out = {}
    for sleeper_id, p in players.items():
        team = p.get("team")
        gsis_id = crosswalk.get(sleeper_id) if team else None
        if gsis_id:
            out[gsis_id] = {"LAR": "LA", "WSH": "WAS"}.get(team, team)
    return out


def live_injury_body_parts(force=False):
    """gsis_id -> current real injury body part (e.g. "Hamstring",
    "Ankle"), from Sleeper's own `injury_body_part` field — already
    present on the raw player object, just not previously extracted by
    anything in this app. Same real-time cadence/reasoning as
    live_injury_statuses above; a separate function (not folded into
    that one's return shape) since it existed and had exactly one caller
    before this, and every existing caller of live_injury_statuses stays
    unaffected. See engine/injury_impact.py for how this gets matched
    against the real historical factor table — this function only
    reports the real, raw value Sleeper gives us, no normalization."""
    players = all_players(force=force)
    crosswalk = id_crosswalk(force=force)
    out = {}
    for sleeper_id, p in players.items():
        body_part = p.get("injury_body_part")
        if not body_part:
            continue
        gsis_id = crosswalk.get(sleeper_id)
        if gsis_id:
            out[gsis_id] = body_part
    return out


_INACTIVE_GSIS_IDS = None


def inactive_gsis_ids(force=False):
    """gsis_ids (our player_id, same as everywhere else in this app) for
    players Sleeper currently has no NFL team on record for — retired,
    released-and-unsigned, whatever the reason, they're not addable in a
    real league right now."""
    global _INACTIVE_GSIS_IDS
    if _INACTIVE_GSIS_IDS is not None and not force:
        return _INACTIVE_GSIS_IDS
    players = all_players(force=force)
    crosswalk = id_crosswalk(force=force)
    out = set()
    for sleeper_id, p in players.items():
        if not p.get("team"):
            gsis_id = crosswalk.get(sleeper_id)
            if gsis_id:
                out.add(gsis_id)
    _INACTIVE_GSIS_IDS = out
    return out


_CROSSWALK = None
_CROSSWALK_AT = 0.0


def id_crosswalk(force=False):
    """sleeper_id (str) -> gsis player_id, cached to disk (~12k rows, cheap)."""
    global _CROSSWALK, _CROSSWALK_AT
    if _CROSSWALK is not None and not force:
        return _CROSSWALK
    if force and _CROSSWALK is not None and (time.time() - _CROSSWALK_AT) < FORCE_REUSE_SECONDS:
        return _CROSSWALK   # downloaded seconds ago by an earlier step of this same refresh

    path = os.path.join(CACHE_DIR, "id_crosswalk.parquet")
    if not force and os.path.exists(path) and (time.time() - os.path.getmtime(path)) < CROSSWALK_TTL:
        df = pd.read_parquet(path)
    else:
        import nfl_data_py as nfl
        df = nfl.import_ids()
        df.to_parquet(path)
        _CROSSWALK_AT = time.time()   # only a real download counts: a load from the disk file may be a day old

    df = df.dropna(subset=["sleeper_id", "gsis_id"]).copy()
    df["sleeper_id"] = df["sleeper_id"].astype(float).astype(int).astype(str)
    _CROSSWALK = dict(zip(df["sleeper_id"], df["gsis_id"]))
    return _CROSSWALK


SLEEPER_SCORING_MAP = {
    "rec": "reception",
    "pass_yd": "pass_yard",
    "pass_td": "pass_td",
    "pass_int": "interception",
    "rush_yd": "rush_yard",
    "rush_td": "rush_td",
    "rec_yd": "rec_yard",
    "rec_td": "rec_td",
    "fum_lost": "fumble_lost",
    "rush_2pt": "two_pt",
    # Individual special-teams TD. Present (6.0) in both real synced leagues.
    # kr_td/pr_td are left unmapped on purpose: one real league sets them to 0
    # while st_td is 6, so mapping them too could count one TD twice.
    "st_td": "return_td",
    "bonus_rec_te": "te_reception",
    "pass_fd": "pass_fd", "rush_fd": "rush_fd", "rec_fd": "rec_fd",
    "bonus_pass_yd_300": "bonus_pass_300", "bonus_pass_yd_400": "bonus_pass_400",
    "bonus_rush_yd_100": "bonus_rush_100", "bonus_rush_yd_200": "bonus_rush_200",
    "bonus_rec_yd_100": "bonus_rec_100", "bonus_rec_yd_200": "bonus_rec_200",
}


def scoring_from_sleeper(scoring_settings: dict) -> ScoringSettings:
    overrides = {}
    for sleeper_key, our_key in SLEEPER_SCORING_MAP.items():
        if sleeper_key in scoring_settings:
            overrides[our_key] = scoring_settings[sleeper_key]
    return ScoringSettings.from_dict(overrides)


def league_snapshot(league_id, force=False):
    """Everything a client needs to render 'your league': scoring settings
    (mapped to our ScoringSettings), and each roster's players translated
    to our gsis player_id, joined to owner display names."""
    league = get_league(league_id, force=force)
    rosters = get_rosters(league_id, force=force)
    users = get_users(league_id, force=force)
    crosswalk = id_crosswalk()

    user_by_id = {u["user_id"]: u for u in users}
    teams = []
    all_rostered = set()
    for r in rosters:
        sleeper_players = r.get("players") or []
        gsis_players = [crosswalk[p] for p in sleeper_players if p in crosswalk]
        all_rostered.update(gsis_players)
        owner = user_by_id.get(r.get("owner_id"), {})
        team_name = (owner.get("metadata") or {}).get("team_name") or owner.get("display_name") or f"Team {r.get('roster_id')}"
        # a custom team logo (roster.metadata.avatar) wins if the league set
        # one; otherwise fall back to the owner's own Sleeper profile picture
        team_avatar = (r.get("metadata") or {}).get("avatar") or owner.get("avatar")
        teams.append({
            "roster_id": r.get("roster_id"),
            "owner_id": r.get("owner_id"),
            "co_owner_ids": r.get("co_owners") or [],
            "owner": owner.get("display_name"),
            "owner_avatar_url": avatar_url(owner.get("avatar")),
            "team_name": team_name,
            "avatar_url": avatar_url(team_avatar),
            "player_ids": gsis_players,
        })

    settings = scoring_from_sleeper(league.get("scoring_settings") or {})
    return {
        "league_id": league_id,
        "league_name": league.get("name"),
        "league_avatar_url": avatar_url(league.get("avatar")),
        "season": league.get("season"),
        "total_rosters": league.get("total_rosters"),
        "scoring": settings.as_dict(),
        "teams": teams,
        "rostered_player_ids": sorted(all_rostered),
    }


def matchups_for_week(league_id, week):
    """Every real head-to-head pairing in the league for one week, from the
    league's own schedule — [{matchup_id, roster_ids: [a, b]}, ...]. A bye
    (odd roster count, or a team with no pair) comes back with one entry
    and a single roster_id."""
    matchups = get_matchups(league_id, week)
    by_matchup = {}
    for m in matchups:
        mid = m.get("matchup_id")
        if mid is None:
            continue  # team has no matchup set this week (bye / not scheduled)
        by_matchup.setdefault(mid, []).append(m["roster_id"])
    return [{"matchup_id": mid, "roster_ids": roster_ids} for mid, roster_ids in by_matchup.items()]


EMPTY_SLOT = "0"      # Sleeper's own marker for a starting slot with nobody in it


def starters_for_week(league_id, week):
    """roster_id -> ordered list of starting player_ids (Sleeper's own raw
    ids, not yet translated to our gsis player_id) for that specific week —
    straight from Sleeper's matchup data, so it reflects whatever real
    lineup the league is actually configured with (including multi-FLEX),
    not something we reconstruct ourselves. An empty slot keeps its place as
    the placeholder "0": dropping it would pair the shorter list with the
    league's full slot list and shift every later player into the wrong slot."""
    matchups = get_matchups(league_id, week)
    out = {}
    for m in matchups:
        rid = m.get("roster_id")
        if rid is None:
            continue
        out[rid] = [pid if pid else EMPTY_SLOT for pid in (m.get("starters") or [])]
    return out


def roster_level_starters(league_id, force=False):
    """roster_id -> current default starting lineup, straight from the
    roster object itself rather than a specific week's matchup. Fallback
    for weeks Sleeper doesn't have week-specific matchup data for yet (far
    enough into the future that lineups haven't locked)."""
    rosters = get_rosters(league_id, force=force)
    return {r.get("roster_id"): [pid if pid else EMPTY_SLOT for pid in (r.get("starters") or [])] for r in rosters}


def raw_roster_players(league_id, force=False):
    """roster_id -> raw (untranslated) Sleeper player_ids on that roster.
    Needed alongside league_snapshot's gsis-translated roster list because
    our stat engine only scores QB/RB/WR/TE — defense and kicker ids have
    no gsis crosswalk entry and get silently dropped by that translation,
    but a roster/lineup display still needs to know they're there."""
    rosters = get_rosters(league_id, force=force)
    return {r.get("roster_id"): (r.get("players") or []) for r in rosters}


def _players_cache_age():
    """Seconds since the cached Sleeper player list was fetched (infinite when there is none)."""
    mem = _MEM.get("all_players")
    if mem:
        return time.time() - mem[0]
    path = _json_cache_path("all_players")
    return time.time() - os.path.getmtime(path) if os.path.exists(path) else float("inf")


def resolve_unscored_player(sleeper_id, force=False):
    """Name/team/photo for a roster slot our own stat engine can't price —
    defenses (Sleeper's own id for a D/ST is just the team code, e.g.
    "PHI"), kickers, and (this is the important one) any other player
    Sleeper knows about that our gsis id crosswalk simply doesn't cover.
    That crosswalk (nfl_data_py.import_ids()) isn't exhaustive — an older
    or journeyman player can be for-real on a roster and still miss it,
    and the old behavior of only handling DEF/K here meant anyone else in
    that gap just silently vanished from the lineup instead of showing up
    unscored. No position restriction now: if Sleeper has them, they show.

    Real photos, not a generic icon: Sleeper hosts team logos and player
    photos directly, at a predictable URL, independent of our own data —
    https://sleepercdn.com/images/team_logos/nfl/{abbr}.png for a defense,
    https://sleepercdn.com/content/nfl/players/thumb/{sleeper_id}.jpg for
    a person (kicker or otherwise)."""
    players = all_players(force=force)
    p = players.get(sleeper_id)
    if not p and not force and _players_cache_age() > PLAYERS_MISS_REFETCH:
        # A player who just signed or was added can be on a roster before our cached copy of Sleeper's player list
        # (kept a day, because Sleeper asks for the full list rarely) knows him: refetch it once, at most hourly.
        try:
            p = all_players(force=True).get(sleeper_id)
        except Exception as e:
            print(f"[sleeper] couldn't refresh the player list for {sleeper_id}: {e}")
    if not p:
        return None
    pos = p.get("position") or "?"
    if pos == "DEF":
        name = f"{p.get('first_name', '')} {p.get('last_name', '')}".strip() or f"{sleeper_id} D/ST"
        headshot = f"https://sleepercdn.com/images/team_logos/nfl/{sleeper_id.lower()}.png"
    else:
        name = p.get("full_name") or f"{p.get('first_name', '')} {p.get('last_name', '')}".strip() or sleeper_id
        headshot = f"https://sleepercdn.com/content/nfl/players/thumb/{sleeper_id}.jpg"
    # nflverse's team code (LAR -> LA), the spelling every priced player's
    # recent_team already uses and the one the schedule, kicker baseline and
    # role baseline are keyed by — with Sleeper's "LAR" a Rams kicker or
    # rookie read as "no NFL team" on the lineup page and lost his
    # team-based PROJ. A D/ST's own id IS its team code; anyone else with no
    # current team (a free agent) gets None rather than his numeric Sleeper
    # id dressed up as a team.
    from .defense_scoring import to_nflverse_team
    team = p.get("team") or (sleeper_id if pos == "DEF" else None)
    return {"position": pos, "player_display_name": name, "recent_team": to_nflverse_team(team),
            "headshot_url": headshot,
            # Live current depth-chart slot (e.g. RB1/RB2) — Sleeper's own,
            # refreshed on the same cadence as everything else in
            # all_players(). Real signal for a player with no personal
            # stat history yet: see engine/role_baseline.py.
            "depth_chart_order": p.get("depth_chart_order")}
