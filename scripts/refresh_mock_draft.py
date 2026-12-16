#!/usr/bin/env python3
"""
Weekly refresh of engine/mock_draft_2027.json (the Mock Draft tab).

    python scripts/refresh_mock_draft.py                  # ESPN stats/photos + standings order; prints what changed
    python scripts/refresh_mock_draft.py --dry-run        # same, writes nothing
    python scripts/refresh_mock_draft.py --boards FILE    # also rebuild the consensus from new board rankings

Run it once a week, then look at the printed changes, run tests/test_mock_draft.py and commit the data file.
Safe to run twice: with no upstream change nothing is written. A failed fetch keeps the old value; an order with
fewer than 32 teams or a file that fails validation is never written. Needs no API key.

WEEKLY CONSENSUS UPDATE (by hand: these are editorial pages with no API)
  1. Open every page in the data file under board.sources (url), plus check that the list is for 2027.
     Do not add PFF's mock draft, PFF's paid board, or another outlet's "consensus" board (that would count the
     same opinions twice).
  2. Write a JSON file OUTSIDE the repo with the facts only (rank order, name, position, school, class if shown):
       {"fetched": "YYYY-MM-DD",
        "sources": [{"id": "cbs", "name": "CBS Sports", "url": "https://...", "published": "YYYY-MM-DD or null",
                     "list": [["Jeremiah Smith", "WR", "Ohio State", "Jr"], ["Name", "CB", "School"], null, ...]}]}
     "list" is in rank order; use null for a rank you can't read. Never copy the written scouting reports.
  3. python scripts/refresh_mock_draft.py --boards that_file.json
     Consensus = average rank across boards listing the player; a player needs 4 boards; top 64 are kept.
     Two spellings of one player: add the pair to _NAME_ALIASES in engine/mock_draft.py.
  4. TRADED FIRST ROUND PICKS: if a 2027 first round pick was traded or returned, edit order.trades and
     order.trade_sources in the data file (cite where you read it) before running the script.
There is no scheduled task for this yet: someone (or a scheduled agent) has to start it each week.
"""

import argparse
import copy
import datetime as dt
import json
import os
import sys
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from engine import mock_draft as md   # noqa: E402

ESPN_WEB = "https://site.web.api.espn.com/apis/common/v3"
ESPN_SITE = "https://site.api.espn.com/apis"
STANDINGS_URL = ESPN_SITE + "/v2/sports/football/nfl/standings?season=2026"
SCHEDULE_URL = ESPN_SITE + "/site/v2/sports/football/nfl/teams/%s/schedule?season=2026&seasontype=2"
PHOTO_URL = "https://a.espncdn.com/i/headshots/college-football/players/full/%s.png"
COLLEGE_TEAMS_URL = ESPN_SITE + "/site/v2/sports/football/college-football/teams?limit=1000"
STAT_CATEGORIES = {"QB": ("passing", "rushing"), "RB": ("rushing", "receiving"), "WR": ("receiving", "rushing"),
                   "TE": ("receiving", "rushing"), "EDGE": ("defensive",), "DL": ("defensive",), "LB": ("defensive",),
                   "CB": ("defensive",), "S": ("defensive",), "OT": (), "IOL": ()}


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "lineup-lab-refresh"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read(), r.headers.get("Content-Type", "")


def fetch_json(url):
    return json.loads(fetch(url)[0])


# ---- ESPN college athletes -------------------------------------------------------------------------------
def find_athlete(player, get=fetch_json):
    """ESPN athlete id only when BOTH name and school match exactly one athlete; otherwise None (placeholder photo)."""
    names = [player["name"]] + list(player.get("aliases") or [])
    wanted = {md.name_key(n) for n in names}
    school = md.school_key(player["school"])
    for query in names:
        url = ESPN_WEB + "/search?" + urllib.parse.urlencode(
            {"query": query, "limit": 20, "type": "player", "sport": "football", "league": "college-football"})
        hits = set()
        for item in get(url).get("items", []):
            if item.get("league") != "college-football" or md.name_key(item.get("displayName")) not in wanted:
                continue
            for rel in item.get("teamRelationships") or []:
                core = rel.get("core") or {}
                if school in (md.school_key(core.get("location")), md.school_key(core.get("nickname"))):
                    hits.add((str(item["id"]), item["displayName"]))
        if len(hits) == 1:
            return hits.pop()
    return None


def parse_stats(payload, position):
    teams = {str(t.get("id")): t.get("location") or t.get("displayName") for t in (payload.get("teams") or {}).values()}
    out = []
    for wanted in STAT_CATEGORIES.get(position, ()):
        for cat in payload.get("categories") or []:
            if cat.get("name") != wanted or not cat.get("statistics"):
                continue
            rows = [{"season": s["season"]["year"], "team": teams.get(str(s.get("teamId"))), "values": s["stats"]}
                    for s in cat["statistics"] if len(s.get("stats") or []) == len(cat.get("labels") or [])]
            if rows:
                out.append({"name": wanted, "labels": cat["labels"], "rows": sorted(rows, key=lambda r: r["season"])})
    return out or None


def photo_ok(url, get=fetch):
    body, ctype = get(url)
    return ctype.startswith("image/") and len(body) > 1000


_college_teams = {}


def find_school_id(school, get=fetch_json):
    """ESPN college team id (for the school logo) only when the school name matches exactly one team; else None."""
    if not _college_teams:
        data = get(COLLEGE_TEAMS_URL)
        for t in data["sports"][0]["leagues"][0]["teams"]:
            _college_teams.setdefault(md.school_key(t["team"].get("location")), []).append(str(t["team"]["id"]))
    hits = _college_teams.get(md.school_key(school)) or []
    return hits[0] if len(hits) == 1 else None


def refresh_player(p, log):
    """Fill in what ESPN has. Each step keeps the old value if it fails."""
    if not p.get("school_espn_id"):
        try:
            p["school_espn_id"] = find_school_id(p["school"])
        except Exception as e:
            log.append("  ! %s: school logo lookup failed (%s)" % (p["name"], type(e).__name__))
        if not p.get("school_espn_id"):
            log.append("  ? %s: no ESPN team matched school %r (no logo)" % (p["name"], p["school"]))
    if not p.get("espn_id"):
        try:
            found = find_athlete(p)
        except Exception as e:
            log.append("  ! %s: search failed (%s)" % (p["name"], type(e).__name__))
            return
        if not found:
            log.append("  ? %s (%s): no ESPN athlete matched by name and school" % (p["name"], p["school"]))
            return
        p["espn_id"], p["name"] = found
        p["espn_url"] = "https://www.espn.com/college-football/player/_/id/%s" % p["espn_id"]
    base = "%s/sports/football/college-football/athletes/%s" % (ESPN_WEB, p["espn_id"])
    try:
        bio = fetch_json(base).get("athlete") or {}
        p["height"] = bio.get("displayHeight") or p.get("height")
        p["weight"] = bio.get("displayWeight") or p.get("weight")
    except Exception as e:
        log.append("  ! %s: bio failed (%s)" % (p["name"], type(e).__name__))
    try:
        stats = parse_stats(fetch_json(base + "/stats"), p["position"])
        p["stats"] = stats or p.get("stats")
    except urllib.error.HTTPError as e:
        if e.code != 404:
            log.append("  ! %s: stats failed (HTTP %s)" % (p["name"], e.code))
    except Exception as e:
        log.append("  ! %s: stats failed (%s)" % (p["name"], type(e).__name__))
    url = PHOTO_URL % p["espn_id"]
    try:
        if photo_ok(url):
            p["photo"] = url
    except urllib.error.HTTPError as e:
        if e.code == 404:
            p["photo"] = None            # ESPN has no picture: initials, never another player's
    except Exception as e:
        log.append("  ! %s: photo check failed (%s)" % (p["name"], type(e).__name__))


# ---- draft order -----------------------------------------------------------------------------------------
def standings_teams():
    teams = []
    for conf in fetch_json(STANDINGS_URL)["children"]:
        for e in conf["standings"]["entries"]:
            stats = {s["name"]: s.get("value") for s in e["stats"]}
            t = e["team"]
            teams.append({"id": t["id"], "abbr": t["abbreviation"], "name": t["displayName"],
                          "wins": int(stats["wins"]), "losses": int(stats["losses"]),
                          "ties": int(stats.get("ties") or 0), "seed": int(stats["playoffSeed"])})
    if len(teams) != 32:
        raise ValueError("standings returned %d teams" % len(teams))
    return teams


def add_schedule_strength(teams):
    """Combined winning percentage of each team's opponents over its whole regular season schedule."""
    by_abbr = {t["abbr"]: t for t in teams}
    for t in teams:
        events = fetch_json(SCHEDULE_URL % t["id"])["events"]
        wins = games = 0.0
        for ev in events:
            for c in ev["competitions"][0]["competitors"]:
                abbr = c["team"]["abbreviation"]
                if abbr != t["abbr"]:
                    o = by_abbr[abbr]
                    wins += o["wins"] + 0.5 * o["ties"]
                    games += o["wins"] + o["losses"] + o["ties"]
        if len(events) < 16 or not games:
            raise ValueError("schedule for %s looks incomplete" % t["abbr"])
        t["sos"] = round(wins / games, 4)
    return teams


# ---- main ------------------------------------------------------------------------------------------------
def apply_boards(data, boards_file):
    with open(boards_file, encoding="utf-8") as f:
        boards = json.load(f)
    fresh = md.build_consensus(boards["sources"])
    if len(fresh) < md.ROUND_PICKS:
        raise SystemExit("Only %d players made the consensus; data file left alone." % len(fresh))
    fetched = boards["fetched"]
    data["board"]["sources"] = [
        {"id": s["id"], "name": s["name"], "url": s["url"], "published": s.get("published"), "fetched": fetched,
         "listed": sum(1 for r in s["list"] if r)} for s in boards["sources"]]
    old = {p["id"]: p for p in data.get("prospects", [])}
    keep = ("name", "espn_id", "espn_url", "photo", "stats", "height", "weight", "school_espn_id")
    for p in fresh:
        prev = old.get(p["id"])
        if prev and md.school_key(prev["school"]) == md.school_key(p["school"]):
            p.update({k: prev.get(k) for k in keep})
    data["prospects"] = fresh


def changes(old, new):
    out = []
    before = {p["id"]: p for p in old.get("prospects", [])}
    after = {p["id"]: p for p in new["prospects"]}
    out += ["  + new prospect: %s" % after[i]["name"] for i in after if i not in before]
    out += ["  - dropped: %s" % before[i]["name"] for i in before if i not in after]
    for i, p in after.items():
        q = before.get(i)
        if not q:
            continue
        if p["consensus_rank"] != q.get("consensus_rank"):
            out.append("  %s: rank %s -> %s" % (p["name"], q.get("consensus_rank"), p["consensus_rank"]))
        for field in ("photo", "stats", "height", "weight"):
            if p.get(field) != q.get(field):
                out.append("  %s: %s updated" % (p["name"], field))
    a = {k["pick"]: k["team"] for k in old.get("order", {}).get("picks", [])}
    out += ["  pick %d: %s -> %s" % (k["pick"], a.get(k["pick"]), k["team"])
            for k in new["order"]["picks"] if a.get(k["pick"]) != k["team"]]
    if [k["record"] for k in old.get("order", {}).get("picks", [])] != [k["record"] for k in new["order"]["picks"]]:
        out.append("  team records updated")
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.strip().split("\n")[0])
    ap.add_argument("--boards", help="new board rankings (see the header of this file)")
    ap.add_argument("--data", default=md.DATA_PATH)
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    today = dt.date.today().isoformat()
    with open(args.data, encoding="utf-8") as f:
        data = json.load(f)
    old = copy.deepcopy(data)
    log = []
    if args.boards:
        apply_boards(data, args.boards)
    for p in data["prospects"]:
        p.setdefault("espn_id", None)
        for k in ("espn_url", "photo", "stats", "height", "weight", "school_espn_id"):
            p.setdefault(k, None)
        refresh_player(p, log)
    try:
        teams = add_schedule_strength(standings_teams())
        picks = md.project_order(teams, data["order"].get("trades", []))
        if picks != data["order"].get("picks"):
            data["order"].update(picks=picks, as_of=today, standings_url=STANDINGS_URL)
    except Exception as e:
        log.append("  ! draft order kept as before (%s: %s)" % (type(e).__name__, e))

    diff = changes(old, data)
    if diff:
        data["stats_as_of"] = today
    # "updated" is the board version: it moves when the rankings or the order do, not when a stat line does
    board_key = lambda d: ([(p["id"], p["consensus_rank"]) for p in d.get("prospects", [])],
                           [k["team"] for k in d.get("order", {}).get("picks", [])])
    if board_key(old) != board_key(data) or not data.get("updated"):
        data["updated"] = today

    print("\n".join(diff) if diff else "No changes.")
    if log:
        print("Notes:\n" + "\n".join(log))
    with_photo = sum(1 for p in data["prospects"] if p.get("photo"))
    with_stats = sum(1 for p in data["prospects"] if p.get("stats"))
    print("%d prospects, %d with photo, %d with college stats." % (len(data["prospects"]), with_photo, with_stats))
    problems = md.validate_data(data)
    if problems:
        print("NOT written, the result failed validation:\n  " + "\n  ".join(problems[:20]))
        return 1
    if data == old or args.dry_run:
        print("Data file left as it was.")
        return 0
    tmp = args.data + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1, ensure_ascii=False)
        f.write("\n")
    os.replace(tmp, args.data)
    print("Wrote %s" % args.data)
    return 0


if __name__ == "__main__":
    sys.exit(main())
