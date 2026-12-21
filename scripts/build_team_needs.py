#!/usr/bin/env python3
"""
Builds engine/mock_draft_needs_2027.json (team needs for the Mock Draft) from real 2026 data. Offline: the server only
serves the committed file. The rule is documented at the top of engine/team_needs.py.

    python scripts/build_team_needs.py             # fetch/read snap counts, play-by-play, contracts, player file; write
    python scripts/build_team_needs.py --dry-run   # print all 32 teams, write nothing

Data (all free, public, nflverse / Over The Cap through nflverse): snap counts, play-by-play, contracts, players file
(birth dates). Run it after each week of games, check the printed teams by eye, run tests and commit the file.
"""

import argparse
import datetime as dt
import json
import os
import sys

import pandas as pd

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from engine import data, mock_draft, team_needs as tn   # noqa: E402

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "engine", "mock_draft_needs_2027.json")


def build(season=tn.SEASON, today=None):
    snaps = data.load_snap_counts(season).copy()
    snaps = snaps[snaps["game_type"] == "REG"]
    snaps["team"] = snaps["team"].map(tn.team_key)
    snaps = snaps[snaps["team"].notna()]
    through = int(snaps["week"].max())

    players = pd.read_csv(data.PLAYERS_CSV, usecols=["gsis_id", "pfr_id", "birth_date", "latest_team", "status"]).dropna(subset=["pfr_id"])
    players = players.drop_duplicates("pfr_id")
    snaps = snaps.merge(players, how="left", left_on="pfr_player_id", right_on="pfr_id", suffixes=("", "_p"))

    import nfl_data_py as nfl
    contracts = nfl.import_contracts()
    contracts = contracts[contracts["gsis_id"].notna()].sort_values(["year_signed", "years"]).drop_duplicates("gsis_id", keep="last")
    contracts = contracts[["gsis_id", "position", "year_signed", "years", "apy_cap_pct", "draft_round", "draft_year"]].rename(
        columns={"position": "contract_pos"})
    snaps = snaps.merge(contracts, how="left", on="gsis_id")
    snaps["group"] = [tn.position_group(c if isinstance(c, str) else None, p) for c, p in zip(snaps["contract_pos"], snaps["position"])]
    snaps = snaps[snaps["group"].notna()]

    shares = tn.recent_shares(snaps)
    starts = tn.season_starts(snaps)
    facts = snaps.drop_duplicates(["team", "player", "group"])[
        ["team", "player", "group", "gsis_id", "birth_date", "latest_team", "status", "year_signed", "years", "apy_cap_pct",
         "draft_round", "draft_year"]]
    roster = starts.merge(shares, how="outer", on=["team", "player", "group"]).merge(facts, how="left", on=["team", "player", "group"])
    roster["starts"] = roster["starts"].fillna(0)
    roster["played"] = roster["played"].fillna(0)
    roster["share"] = roster["share"].fillna(0.0)
    games = snaps.groupby("team")["week"].nunique()
    roster["team_games"] = roster["team"].map(games)
    roster["current"] = (roster["latest_team"].map(tn.team_key) == roster["team"]) & ~roster["status"].isin(["CUT", "RET"])
    roster["age"] = roster["birth_date"].map(tn.age_at_draft)
    roster["contract_end"] = roster["year_signed"] + roster["years"] - 1
    roster["option"] = (roster["draft_round"] == 1) & (roster["year_signed"] == roster["draft_year"]) & (roster["years"] == 4)
    roster["franchise"] = (roster["contract_end"] > season) & (roster["apy_cap_pct"] >= 0.10)

    pbp = data.load_pbp(season)
    pbp = pbp[(pbp["qb_dropback"] == 1) & pbp["posteam"].notna()].copy()
    pbp["team"] = pbp["posteam"].map(tn.team_key)
    own = pbp.groupby("passer_player_id")["epa"].agg(["mean", "size"])
    roster["epa"] = roster["gsis_id"].map(own["mean"])
    roster["dropbacks"] = roster["gsis_id"].map(own["size"])
    changed = {}
    for team, g in pbp.groupby("team"):
        weeks = sorted(g["week"].unique())
        early = g[g["week"] <= 8]["passer_player_id"].value_counts()
        late = g[g["week"] >= weeks[-4]]["passer_player_id"].value_counts()
        changed[team] = bool(len(early) and len(late) and early.index[0] != late.index[0])

    order = mock_draft.load()["order"]["picks"]
    top = {k["team"] for k in order[:tn.TOP_PICKS]}
    needs = tn.compute_needs(roster, changed, top)
    as_of = (today or dt.date.today()).isoformat()
    return {
        "draft_year": tn.DRAFT_YEAR, "as_of": as_of, "season": season, "through_week": through,
        "labels": list(tn.GROUPS),
        "method": ("Computed from real %d data, not opinion. Starters are the players who held each spot most of the season "
                   "(still on the team, so an injured starter stays the starter and his backup does not count), with recent snap share filling any spot nobody held. Recent window: the last %d games. A group is flagged when: a starter spot has no player at "
                   "40%%+ of the snaps (QB 60%%+); a starter's contract ends after %d; a starter will be %d+ at the draft "
                   "(running backs %d+); for QB, the season starter's own EPA per dropback is in the bottom %d of qualified QBs, or the team holds a top-%d "
                   "pick and changed quarterbacks. Flags add up to a score; the top groups are the needs. Hover or tap a "
                   "need to see its reasons.") % (season, tn.WINDOW_GAMES, season, tn.OLD_AGE["WR"], tn.OLD_AGE["RB"],
                                                 tn.QB_BOTTOM, tn.TOP_PICKS),
        "sources": [{"name": "nflverse snap counts (Pro Football Reference)", "url": "https://github.com/nflverse/nflverse-data/releases/tag/snap_counts"},
                    {"name": "nflverse play-by-play", "url": "https://github.com/nflverse/nflverse-data/releases/tag/pbp"},
                    {"name": "Contracts (Over The Cap, via nflverse)", "url": "https://github.com/nflverse/nflverse-data/releases/tag/contracts"},
                    {"name": "nflverse players file (birth dates)", "url": "https://github.com/nflverse/nflverse-data/releases/tag/players"}],
        "teams": {t: [{"pos": n["pos"], "score": n["score"], "reasons": n["reasons"]} for n in lst] for t, lst in needs.items()},
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    doc = build()
    problems = tn.validate_needs(doc)
    for t in sorted(doc["teams"]):
        print("%-4s %s" % (t, " | ".join("%s %.1f: %s" % (n["pos"], n["score"], "; ".join(n["reasons"])) for n in doc["teams"][t])))
    if problems:
        print("NOT WRITTEN, problems:", problems)
        return 1
    if args.dry_run:
        return 0
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=1, ensure_ascii=False)
        f.write("\n")
    print("wrote", OUT)
    return 0


if __name__ == "__main__":
    sys.exit(main())
