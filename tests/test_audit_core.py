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
