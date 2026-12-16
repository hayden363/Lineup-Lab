"""An empty starting slot stays visible in its real place (audit a1): it used to be dropped, which shifted every later
player into the wrong slot label and hid the most expensive lineup mistake there is."""
import json
import os
import subprocess
import unittest
from unittest import mock

import pandas as pd

from engine import sleeper, tools

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUNDLE = {"season": 2026, "schedule": pd.DataFrame(columns=["week", "home_team", "away_team"]), "wk": pd.DataFrame()}


def _resolve(sid):
    return {"position": "WR", "player_display_name": f"Player {sid}", "recent_team": None, "headshot_url": None}


class SleeperPlaceholderTests(unittest.TestCase):
    def test_the_empty_marker_keeps_its_place_in_the_starters(self):
        matchups = [{"roster_id": 1, "starters": ["11", "0", "22"]}]
        with mock.patch.object(sleeper, "get_matchups", return_value=matchups):
            self.assertEqual(sleeper.starters_for_week("L", 15)[1], ["11", sleeper.EMPTY_SLOT, "22"])
        with mock.patch.object(sleeper, "get_rosters", return_value=[{"roster_id": 1, "starters": ["11", None, "22"]}]):
            self.assertEqual(sleeper.roster_level_starters("L")[1], ["11", sleeper.EMPTY_SLOT, "22"])


class RosterRowTests(unittest.TestCase):
    def rows(self):
        return tools._roster_players(["11", "22", "33"], BUNDLE, lambda pos: None, None, crosswalk={},
                                     starters=["11", sleeper.EMPTY_SLOT, "22"], slot_labels=["QB", "FLEX", "WR"],
                                     resolve_unscored=_resolve, week=15)

    def test_players_after_the_gap_keep_their_own_slot(self):
        rows, total = self.rows()
        starters = [(r["slot"], r.get("empty", False), r["player_id"]) for r in rows if r["is_starter"]]
        self.assertEqual(starters, [("QB", False, "11"), ("FLEX", True, "empty:1"), ("WR", False, "22")])
        self.assertEqual(total, 0.0)

    def test_the_empty_row_scores_zero_and_is_a_starter(self):
        rows, _ = self.rows()
        empty = next(r for r in rows if r.get("empty"))
        self.assertEqual((empty["PROJ"], empty["is_starter"], empty["position"]), (0.0, True, None))
        self.assertIn("FLEX", empty["player_display_name"])
        self.assertEqual([r["player_id"] for r in rows if not r["is_starter"]], ["33"])

    def test_the_lineup_advisor_keeps_the_gap_in_its_slot(self):
        import server
        rows, _ = self.rows()
        slots, ids, players = server._lineup_inputs({"my_team": {"players": rows}})
        self.assertEqual(slots, ["QB", "FLEX", "WR"])
        self.assertEqual(ids, ["11", None, "22"])
        self.assertFalse(any(k.startswith("empty") for k in players))

    def test_team_total_skips_the_placeholder_without_a_lookup(self):
        with mock.patch.object(sleeper, "resolve_unscored_player", side_effect=AssertionError("looked up the placeholder")):
            self.assertEqual(tools._team_total([], BUNDLE, lambda pos: None, None, starters=[sleeper.EMPTY_SLOT]), 0.0)


def node(body):
    code = f'const S = require({json.dumps(os.path.join(ROOT, "static/ss-team.js"))}); console.log(JSON.stringify((() => {{ {body} }})()));'
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
    if r.returncode:
        raise AssertionError(r.stderr[-1500:])
    return json.loads(r.stdout)


class StartSitTeamTests(unittest.TestCase):
    SETUP = ('const me = [{player_id:"a",slot:"QB",position:"QB",PROJ:20,is_starter:true},'
             '{player_id:"empty:1",slot:"FLEX",position:null,PROJ:0,is_starter:true,empty:true},'
             '{player_id:"c",slot:null,position:"RB",PROJ:9,is_starter:false}];')

    def test_status_counts_the_empty_slot_as_open_not_as_a_bye(self):
        out = node(self.SETUP + "return S.status(me);")
        self.assertEqual(out, {"active": 1, "open": 1, "empty": 1, "offline": 0})

    def test_a_bench_player_can_fill_it_and_nobody_is_benched(self):
        out = node(self.SETUP + 'const n = S.swap(me, "empty:1", "c"); return [S.candidates(me, "empty:1").map(c => c.player.player_id), n.map(p => p.player_id + ":" + p.is_starter + ":" + p.slot), S.total(n)];')
        self.assertEqual(out[0], ["c"])
        self.assertEqual(out[1], ["a:true:QB", "c:true:FLEX"])
        self.assertEqual(out[2], 29)

    def test_a_solved_lineup_that_leaves_a_slot_unfilled_still_shows_it(self):
        out = node(self.SETUP + 'const n = S.applyLineup(me, [{slot:"QB",player_id:"a"},{slot:"FLEX",player_id:null}]); return n.filter(p => p.is_starter).map(p => p.slot + ":" + !!p.empty);')
        self.assertEqual(out, ["QB:false", "FLEX:true"])


if __name__ == "__main__":
    unittest.main()
