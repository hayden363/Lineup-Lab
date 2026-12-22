"""Stats tab (static/stats.js): images go through the proxy, player rows open the card, phone tables show a scroll cue,
abbreviations are explained on the page, and a failed load can be retried."""
import os
import unittest

from fastapi.testclient import TestClient

import server
from engine import stats_data
from tests.test_stats_api import player_payload
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


class StatsRowsCarryPlayerId(unittest.TestCase):
    def test_player_rows_have_the_id_the_player_card_opens_with(self):
        with mock.patch.object(stats_data, "player_tables", return_value=player_payload()):
            r = TestClient(server.app).get("/api/v1/stats/players?position=WR&sort_by=xfp")
        self.assertEqual(r.status_code, 200, r.text)
        body = r.json()
        self.assertEqual([p["id"] for p in body["players"]], ["w1", "w2", "w3"])
        self.assertTrue(all(p["id"] for p in body["players"]))


class StatsTabMarkup(unittest.TestCase):
    def setUp(self):
        self.js = read("static/stats.js")
        self.css = read("static/style.css")

    def test_images_use_the_proxy_and_a_small_logo(self):
        self.assertIn("proxyImg(stSized(url))", self.js)
        self.assertNotIn('src="${esc(url)}"', self.js)
        self.assertIn("a.espncdn.com/combiner/i?img=", self.js)

    def test_player_rows_and_cards_open_the_player_card(self):
        self.assertIn("openPlayerModal(row.dataset.pid)", self.js)
        self.assertGreaterEqual(self.js.count("data-pid="), 4)   # table rows, hub leaders, award hub list, award cards
        self.assertIn(".st-view [data-pid] { cursor: pointer; }", self.css)

    def test_wide_tables_get_a_scroll_cue(self):
        self.assertEqual(self.js.count('class="st-scrollwrap"'), 2)
        self.assertIn(".st-scrollwrap.st-more::after", self.css)
        self.assertIn("stHint(table)", self.js)

    def test_position_and_games_ride_under_the_name(self):
        self.assertIn("· ${esc(p.games)} GP", self.js)
        self.assertNotIn("<th>GP</th>", self.js)

    def test_sort_and_search_share_a_row(self):
        self.assertIn('<div class="st-pair"><select id="st-t-sort"', self.js)
        self.assertIn('<div class="st-pair"><input type="search" id="st-p-q" placeholder="Search players"', self.js)

    def test_abbreviations_are_explained_on_the_page(self):
        self.assertEqual(self.js.count("stGlossary("), 3)   # definition + teams + players
        self.assertIn("What do these mean?", self.js)
        self.assertIn("* = stand-in measure", self.js)

    def test_errors_offer_try_again_and_clear_the_cache_entry(self):
        self.assertIn('data-st-retry="${esc(url || "")}">Try again', self.js)
        self.assertIn("delete ST.cache[retry.dataset.stRetry]", self.js)
        self.assertNotIn("stErr(e)", self.js)   # every caller passes the url it fetched


if __name__ == "__main__":
    unittest.main()
