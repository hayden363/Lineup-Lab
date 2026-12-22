"""Player search that forgives spelling (engine/name_match.py, engine/board.search_players)."""
import unittest
from unittest import mock

import pandas as pd

from engine import board, name_match

NAMES = ["Patrick Mahomes", "Chase Brown", "Ja'Marr Chase", "A.J. Brown", "Amon-Ra St. Brown", "Jaxon Smith-Njigba", "Nico Collins"]


class NameMatch(unittest.TestCase):
    def first(self, q):
        hits = name_match.closest(q, NAMES)
        return NAMES[hits[0]] if hits else None

    def test_common_misspellings(self):
        for typed, want in (("mahomez", "Patrick Mahomes"), ("chase brwn", "Chase Brown"), ("jamarr chase", "Ja'Marr Chase"),
                            ("aj brown", "A.J. Brown"), ("smith njgiba", "Jaxon Smith-Njigba"), ("nico colins", "Nico Collins")):
            self.assertEqual(self.first(typed), want, typed)

    def test_nonsense_and_short_words_find_nothing(self):
        for typed in ("", "zzzzzz", "xq", "("):
            self.assertEqual(name_match.closest(typed, NAMES), [])

    def test_search_keeps_exact_results_and_survives_symbols(self):
        wk = pd.DataFrame({"player_id": [str(i) for i in range(len(NAMES))], "player_display_name": NAMES, "position": "WR",
                           "recent_team": "KC", "headshot_url": None, "week": 1})
        with mock.patch.object(board, "load_bundle", return_value={"wk": wk}):
            got = lambda q: [r["player_display_name"] for r in board.search_players(q)]
            self.assertEqual(sorted(got("chase")), ["Chase Brown", "Ja'Marr Chase"])
            self.assertEqual(got("mahomez"), ["Patrick Mahomes"])
            self.assertEqual(got("a.j."), ["A.J. Brown"])
            self.assertEqual(got("("), [])


if __name__ == "__main__":
    unittest.main()
