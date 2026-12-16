"""engine/award_backtest.py: winner matching, ranking, probabilities and aggregation."""
import math
import unittest

import pandas as pd

from engine import award_backtest as B
from engine import awards_engine as AW


def pop(rows):
    """rows: [(id, name, score)] -> a population frame like the engine's."""
    return pd.DataFrame({"name": [r[1] for r in rows], "score": [r[2] for r in rows]}, index=[r[0] for r in rows])


class Names(unittest.TestCase):
    def test_punctuation_and_suffixes_are_ignored(self):
        self.assertEqual(B.norm_name("C.J. Stroud"), B.norm_name("CJ Stroud"))
        self.assertEqual(B.norm_name("Patrick Surtain II"), "patrick surtain")
        self.assertEqual(B.norm_name("Will Anderson Jr."), "will anderson")
        self.assertEqual(B.norm_name("Kevin O'Connell"), B.norm_name("Kevin OConnell"))

    def test_locate_tries_every_alias(self):
        p = pop([("a", "Ahmad Gardner", 1.0), ("b", "Other Guy", 0.5)])
        self.assertEqual(B.locate(p, ["Sauce Gardner", "Ahmad Gardner"]), "a")
        self.assertIsNone(B.locate(p, ["Nobody Here"]))

    def test_winners_cover_four_seasons_and_all_seven_awards(self):
        self.assertEqual(set(B.WINNERS), {2022, 2023, 2024, 2025})
        for season, awards in B.WINNERS.items():
            self.assertEqual(set(awards), set(AW.AWARDS), season)
        self.assertEqual(B.WINNERS[2023]["OPOY"], ["Christian McCaffrey"])      # the corrected entries
        self.assertEqual(B.WINNERS[2024]["COTY"], ["Kevin O'Connell"])


class Scoring(unittest.TestCase):
    def setUp(self):
        self.p = pop([("a", "Aaa One", 2.0), ("b", "Bbb Two", 1.0), ("c", "Ccc Three", 0.0)])

    def test_rank_and_probability_of_a_winner_who_led(self):
        r = B.score_award(self.p, ["Aaa One"], week=17)
        self.assertTrue(r["found"])
        self.assertEqual(r["rank"], 1)
        expected = AW.win_probabilities([2.0, 1.0, 0.0], 17)[0]
        self.assertAlmostEqual(r["prob"], float(expected))
        self.assertEqual(r["leader"], "Aaa One")

    def test_winner_ranked_third(self):
        r = B.score_award(self.p, ["Ccc Three"], week=17)
        self.assertEqual(r["rank"], 3)
        self.assertLess(r["prob"], r["leader_prob"])

    def test_winner_outside_the_pool_gets_zero_but_keeps_its_rank(self):
        rows = [(f"p{i}", f"Player {i}", 10 - i * 0.1) for i in range(30)]
        r = B.score_award(pop(rows), ["Player 25"], week=17)
        self.assertEqual(r["rank"], 26)
        self.assertEqual(r["prob"], 0.0)
        self.assertIsNone(r["pos"])

    def test_winner_missing_from_the_population_is_not_found(self):
        r = B.score_award(self.p, ["Nobody Here"], week=17)
        self.assertFalse(r["found"])
        self.assertIsNone(r["rank"])
        self.assertEqual(r["prob"], 0.0)


class Aggregation(unittest.TestCase):
    def rows(self):
        p = pop([("a", "Aaa One", 2.0), ("b", "Bbb Two", 1.0), ("c", "Ccc Three", 0.0), ("d", "Ddd Four", -1.0)])
        return [B.score_award(p, ["Aaa One"], 17), B.score_award(p, ["Ccc Three"], 17), B.score_award(p, ["Nobody Here"], 17)]

    def test_hit_rates_and_not_found_counted_as_misses(self):
        s = B.summarize(self.rows())
        self.assertEqual(s["n"], 3)
        self.assertEqual(s["not_found"], 1)
        self.assertAlmostEqual(s["top1"], 1 / 3)
        self.assertAlmostEqual(s["top3"], 2 / 3)

    def test_log_score_is_floored_so_one_miss_cannot_dominate(self):
        self.assertAlmostEqual(B.log_score(0.0), math.log(B.LOG_FLOOR))
        self.assertAlmostEqual(B.log_score(0.5), math.log(0.5))

    def test_a_hotter_temperature_helps_a_leader_and_hurts_a_long_shot(self):
        rows = self.rows()
        leader, longshot = rows[0], rows[1]
        self.assertGreater(B.prob_at(leader, 0.2), B.prob_at(leader, 1.0))
        self.assertLess(B.prob_at(longshot, 0.2), B.prob_at(longshot, 1.0))

    def test_temperature_sweep_returns_one_score_per_grid_point(self):
        sweep = B.temperature_sweep(self.rows(), [0.25, 0.5, 1.0])
        self.assertEqual(set(sweep), {0.25, 0.5, 1.0})
        self.assertEqual(B.temperature_sweep([], [0.5]), {})


if __name__ == "__main__":
    unittest.main()
