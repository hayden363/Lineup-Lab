"""Regression tests for the audit fixes in the core tools (Big Board / waivers availability, trade finder, start/sit)."""
import unittest

import numpy as np
import pandas as pd

from engine import pvs, waivers
from tests.test_pvs import _scored


class AvailabilityRankingTests(unittest.TestCase):
    def test_a_player_out_for_the_season_falls_to_the_bottom_of_the_ranking(self):
        # A star on a fully healthy board, then the same star with no games left to play: his past stats stay great
        # but the score has to know he cannot play.
        healthy = _scored()
        allp = healthy.copy()
        allp["availability"] = 1.0
        allp.loc["gibbs", "availability"] = 0.0
        out = pvs.reorder(pvs.add_pvs(allp.drop(columns=["PVS", "PVS_tier"])))
        self.assertGreater(healthy.loc["gibbs", "PVS"], 60)
        self.assertEqual(out.loc["gibbs", "PVS"], 0.0)
        self.assertEqual(out.index[-1], "gibbs")

    def test_a_half_available_player_keeps_half_the_score(self):
        allp = _scored().drop(columns=["PVS", "PVS_tier"])
        allp["availability"] = 1.0
        full = pvs.add_pvs(allp).loc["gibbs", "PVS"]
        allp.loc["gibbs", "availability"] = 0.5
        self.assertAlmostEqual(pvs.add_pvs(allp).loc["gibbs", "PVS"], full / 2, delta=0.1)

    def test_without_the_availability_column_scores_are_unchanged(self):
        allp = _scored().drop(columns=["PVS", "PVS_tier"])
        self.assertTrue(pvs.add_pvs(allp)["PVS"].equals(_scored()["PVS"]))

    def test_waiver_list_leaves_out_long_term_injured_players(self):
        avail = pd.DataFrame({"games": [8, 8, 8, 8, 1], "injury_status": ["IR", "PUP", np.nan, "Questionable", None]},
                             index=["ir", "pup", "healthy", "q", "oneGame"])
        self.assertEqual(list(waivers.rankable(avail).index), ["healthy", "q"])


if __name__ == "__main__":
    unittest.main()


class TradeFinderTests(unittest.TestCase):
    def helping_league(self):
        from tests.test_trade_finder_fair import P, SLOTS
        from engine import trade_engine as T
        mine = [P("mq", "QB", 20, 70), P("mrb", "RB", 9, 35), P("mw", "WR", 17, 62), P("mw2", "WR", 15, 55)]
        theirs = [P("tq", "QB", 19, 66), P("trb", "RB", 16, 60), P("trb2", "RB", 14, 50), P("tw", "WR", 9, 33)]
        rosters = {1: {"name": "Me", "players": mine, "record": {"text": "3-3", "pct": 0.5}},
                   2: {"name": "Them", "players": theirs, "record": {"text": "3-3", "pct": 0.5}}}
        T.annotate(rosters, SLOTS)
        return rosters, {"slots": SLOTS, "profile": "balanced", "teams": 12, "starters": 3, "week": None}

    def test_the_first_result_helps_both_sides_even_when_dead_even_swaps_exist(self):
        from engine import trade_engine as T
        rosters, ctx = self.helping_league()
        found = T.find_trades(rosters, 1, ctx, max_suggestions=10)
        self.assertTrue(any(f["kind"] == "fair" for f in found))          # the dead-even swaps are still offered
        top = found[0]
        self.assertEqual(top["kind"], "approved")
        b = top["analysis"]["quantitative_breakdown"]
        self.assertGreater(float(b["user_starting_delta_ppg"]), 0)
        self.assertGreater(float(b["opponent_starting_delta_ppg"]), 0)

    def test_an_approved_trade_that_hurts_a_lineup_keeps_its_failing_grade(self):
        from engine import trade_engine as T
        from tests.test_trade_finder_fair import league
        rosters, ctx = league()
        me, opp = rosters[1], rosters[2]
        a = T.assess([me["players"][1]], [opp["players"][2]], me, opp, ctx, full=True, fair=True)
        self.assertEqual(a["verdict"]["status"], "APPROVED")
        self.assertLess(float(a["quantitative_breakdown"]["opponent_starting_delta_ppg"]), 0)
        self.assertIn(a["verdict"]["fairness_grade"], ("D", "F"))

    def test_messages_never_claim_negative_starting_points(self):
        from engine import trade_engine as T
        from tests.test_trade_finder_fair import league
        rosters, ctx = league()
        me, opp = rosters[1], rosters[2]
        a = T.assess([me["players"][1]], [opp["players"][2]], me, opp, ctx, full=True, fair=True)
        for text in a["negotiation_scripts"].values():
            self.assertNotRegex(text, r"-\d+\.\d")
            self.assertNotIn("starting points for you", text)
        self.assertNotIn("They gain -", a["verdict"]["summary_reason"])

    def test_a_bye_that_has_already_passed_is_not_listed_as_a_risk(self):
        from engine import trade_engine as T
        from tests.test_trade_finder_fair import P, SLOTS
        mine = [dict(P(f"m{i}", "WR", 10, 40), bye=11) for i in range(5)]
        opp = {"name": "Them", "players": [P("t", "WR", 9, 38)], "record": {"text": "3-3", "pct": 0.5}}
        get = [P("g", "WR", 9, 38)]
        later = T._diagnostics({"players": mine}, opp, [mine[0]], get, [], [], [], [], 0.0, 0.0, [], [], "Unknown", 15)["user_roster_cons"]
        earlier = T._diagnostics({"players": mine}, opp, [mine[0]], get, [], [], [], [], 0.0, 0.0, [], [], "Unknown", 9)["user_roster_cons"]
        self.assertNotIn("bye", later)
        self.assertIn("week 11 bye", earlier)
