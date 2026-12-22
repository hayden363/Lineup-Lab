"""engine.board._injury_multiplier_col / _injury_sample_col — the glue that feeds the injury adjustment into PROJ.

test_injury_impact.py covers the lookup itself. These two functions apply it row by row to a board DataFrame and
must degrade to neutral values (1.0 / None) when the injury columns are missing or a row has no usable designation.
The bucket used is read from engine/injury_impact_factors.json at test time, so a legitimate regeneration does
not break the suite.

Found while writing these: unadjusted rows of _injury_sample_col come back as NaN, not the None its docstring
promises (pandas turns None into NaN, here with or without the injury columns). Harmless today:
server._clean() maps NaN to JSON null and static/app.js only reads injury_sample_n when injury_factor != 1. So
the tests assert "missing" (None or NaN), not a specific sentinel.

    .venv/bin/python -m unittest discover -s tests -t . -v
"""

import unittest
from unittest import mock

import pandas as pd

from engine import injury_context as ic, injury_impact as ii, proj_context
from engine.board import _injury_multiplier_col, _injury_sample_col


def _bucket(position="RB", status="Questionable"):
    for key, entry in ii._FACTORS.items():
        pos, part, st = key.split("|")
        if pos == position and st == status:
            return part, entry
    raise unittest.SkipTest(f"no {position}/{status} bucket in injury_impact_factors.json")


def _board():
    part, _ = _bucket()
    return pd.DataFrame(
        {
            "name": ["real bucket", "out", "no body part", "unknown body part", "healthy"],
            "injury_status": ["Questionable", "Out", "Questionable", "Questionable", None],
            "injury_body_part": [part, part, None, "Toenail", None],
        },
        index=[10, 11, 12, 13, 14],
    )


class MissingColumns(unittest.TestCase):
    def test_neutral_and_index_preserved_without_injury_columns(self):
        board = pd.DataFrame({"name": ["a", "b", "c"]}, index=[5, 7, 9])
        mult = _injury_multiplier_col(board, "RB")
        samp = _injury_sample_col(board, "RB")
        self.assertEqual(list(mult.index), [5, 7, 9])
        self.assertEqual(list(mult), [1.0, 1.0, 1.0])
        self.assertEqual(list(samp.index), [5, 7, 9])
        self.assertTrue(samp.isna().all())

    def test_either_column_missing_is_enough_to_go_neutral(self):
        for keep in ("injury_status", "injury_body_part"):
            board = pd.DataFrame({"name": ["a", "b"], keep: ["Questionable", "x"]}, index=[1, 2])
            self.assertEqual(list(_injury_multiplier_col(board, "RB")), [1.0, 1.0], keep)
            self.assertTrue(_injury_sample_col(board, "RB").isna().all(), keep)


class RowByRow(unittest.TestCase):
    """The old table's behaviour, with the `injury_refine` flag pinned off."""

    def setUp(self):
        p = mock.patch.object(proj_context, "piece_on", side_effect=lambda n: False)
        p.start()
        self.addCleanup(p.stop)

    def test_real_bucket_applies_its_multiplier_and_reports_its_sample_size(self):
        _, entry = _bucket()
        board = _board()
        mult = _injury_multiplier_col(board, "RB")
        samp = _injury_sample_col(board, "RB")
        self.assertEqual(mult[10], round(1.0 + entry["median_pct_change"], 4))
        self.assertLess(mult[10], 1.0)                      # an injury never raises a projection
        self.assertEqual(samp[10], entry["n"])

    def test_out_status_no_body_part_unknown_part_and_healthy_are_all_neutral(self):
        board = _board()
        mult = _injury_multiplier_col(board, "RB")
        samp = _injury_sample_col(board, "RB")
        for idx in (11, 12, 13, 14):
            self.assertEqual(mult[idx], 1.0, idx)
            self.assertTrue(pd.isna(samp[idx]), idx)

    def test_nan_body_part_is_neutral(self):
        part, _ = _bucket()
        board = pd.DataFrame({"injury_status": ["Questionable"], "injury_body_part": [float("nan")]}, index=[3])
        self.assertEqual(_injury_multiplier_col(board, "RB")[3], 1.0)
        self.assertTrue(pd.isna(_injury_sample_col(board, "RB")[3]))

    def test_position_without_a_bucket_is_neutral_even_with_a_real_body_part(self):
        part, _ = _bucket()
        board = pd.DataFrame({"injury_status": ["Questionable"], "injury_body_part": [part]}, index=[1])
        self.assertEqual(_injury_multiplier_col(board, "QB")[1], 1.0)     # QB has no bucket that clears the sample bar
        self.assertTrue(pd.isna(_injury_sample_col(board, "QB")[1]))

    def test_multiplier_and_sample_columns_agree_on_which_rows_were_adjusted(self):
        board = _board()
        adjusted = [i for i, m in _injury_multiplier_col(board, "RB").items() if m != 1.0]
        with_n = [i for i, n in _injury_sample_col(board, "RB").items() if not pd.isna(n)]
        self.assertEqual(adjusted, with_n)
        self.assertEqual(adjusted, [10])


if __name__ == "__main__":
    unittest.main()


class RefinedOn(unittest.TestCase):
    """`injury_refine` on: Questionable players with a body part get the mean-based factor INSTEAD of the median one."""
    CELLS = {"RB|Questionable": {"n": 600, "median": -0.24, "mean": -0.09},
             "RB|Questionable|Ankle": {"n": 100, "median": -0.30, "mean": -0.10},
             "RB|Doubtful": {"n": 50, "median": -0.5, "mean": -0.2},
             "WR|Questionable": {"n": 600, "median": -0.2, "mean": 0.05}}

    def setUp(self):
        for p in (mock.patch.object(proj_context, "piece_on", side_effect=lambda n: n == "injury_refine"),
                  mock.patch.object(ic, "_CELLS", self.CELLS)):
            p.start()
            self.addCleanup(p.stop)

    def _board(self, status, part="Ankle"):
        return pd.DataFrame({"injury_status": [status], "injury_body_part": [part]}, index=[1])

    def test_questionable_uses_the_mean_cell_not_the_median(self):
        mult = _injury_multiplier_col(self._board("Questionable"), "RB")[1]
        self.assertAlmostEqual(mult, 1.0 + ic.estimate("RB", "Questionable", "Ankle")[0], places=3)
        self.assertGreater(mult, 0.88)                       # the old median factor for this spot is 0.70
        self.assertEqual(_injury_sample_col(self._board("Questionable"), "RB")[1], 100)

    def test_never_a_boost(self):
        self.assertEqual(_injury_multiplier_col(self._board("Questionable"), "WR")[1], 1.0)

    def test_doubtful_and_out_keep_todays_behaviour(self):
        with mock.patch.object(proj_context, "piece_on", side_effect=lambda n: n == "injury_refine"):
            board = self._board("Doubtful")
            self.assertEqual(_injury_multiplier_col(board, "RB")[1],
                             ii.injury_multiplier("RB", "Doubtful", "Ankle"))
            self.assertEqual(_injury_multiplier_col(self._board("Out"), "RB")[1], 1.0)

    def test_no_body_part_is_neutral(self):
        self.assertEqual(_injury_multiplier_col(self._board("Questionable", None), "RB")[1], 1.0)

    def test_no_cell_falls_back_to_the_files_mean_never_the_median(self):
        part, entry = _bucket("RB")
        with mock.patch.object(ic, "_CELLS", {}):
            mult = _injury_multiplier_col(self._board("Questionable", part), "RB")[1]
        self.assertEqual(mult, round(min(1.0, 1.0 + entry["mean_pct_change"]), 4))
        self.assertNotEqual(mult, round(1.0 + entry["median_pct_change"], 4))

    def test_off_switch_restores_the_old_factor(self):
        part, entry = _bucket("RB")
        with mock.patch.object(proj_context, "piece_on", side_effect=lambda n: False):
            self.assertEqual(_injury_multiplier_col(self._board("Questionable", part), "RB")[1],
                             round(1.0 + entry["median_pct_change"], 4))

    def test_context_states_the_applied_figure(self):
        ctx = ic.context("RB", "Questionable", "Ankle", applied=True)
        self.assertTrue(ctx["applied"])
        self.assertIsNone(ctx["pct_live"])
        self.assertAlmostEqual(ctx["pct_applied"], ic.applied_factor("RB", "Questionable", "Ankle")[0] - 1.0, places=3)
        self.assertIn(f"{abs(round(ctx['pct_applied'] * 100))}% below projection", ctx["note"])
        self.assertFalse(ic.context("RB", "Doubtful", "Ankle", applied=True)["applied"])      # Doubtful is not covered
        self.assertEqual(ic.context("WR", "Questionable", "Ankle", applied=True)["pct_applied"], 0.0)   # capped, no boost
