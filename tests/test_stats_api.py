"""/api/v1/stats/* (engine/stats_api.py): shapes, validation, NaN safety, error handling."""
import unittest
from unittest import mock

import numpy as np
import pandas as pd
from fastapi.testclient import TestClient

import server
from engine import awards_engine as AW
from engine import player_analytics as PA
from engine import stats_data
from engine import team_analytics as T
from tests.test_awards_engine import pop_of, qb, results
from tests.test_team_analytics import frame, play


def team_payload():
    pbp = frame([play("AAA", "BBB", "pass", epa=0.6), play("AAA", "BBB", "run", epa=0.2, yards=4),
                 play("BBB", "AAA", "pass", epa=-0.3), play("BBB", "AAA", "run", epa=0.0, yards=2)])
    teams = T.build_team_table(pbp)
    teams["team_name"] = ["Alphas", "Betas"]
    return {"season": 2026, "through_week": 7, "teams": teams, "omitted": ["Time to throw"], "sources": {"pressure": "Pro Football Reference"}}


def player_payload():
    wr = pd.DataFrame({"name": ["Wide One", "Wide Two", "Wide Three"], "team": ["AAA", "BBB", "CCC"], "position": "WR",
                       "headshot_url": "", "games": [7, 7, 7], "snap_pct": [0.9, 0.4, np.nan], "targets": [50, 20, 10],
                       "yprr": [2.0, 3.0, np.nan], "xfp": [80.0, 30.0, 10.0]}, index=["w1", "w2", "w3"])
    qbs = pd.DataFrame({"name": ["Qb One"], "team": ["AAA"], "position": "QB", "headshot_url": "", "games": [7], "snap_pct": [1.0],
                        "epa_per_dropback": [0.25]}, index=["q1"])
    return {"season": 2026, "through_week": 7, "tables": {"WR": wr, "QB": qbs, "RB": wr.iloc[0:0], "TE": wr.iloc[0:0], "K": wr.iloc[0:0]},
            "proxies": PA.PROXIES}


def awards_payload():
    rows = []
    for i in range(6):
        rows += qb(f"q{i}", f"T{i}", 0.3 - 0.04 * i, 150 - 8 * i)
    pop = pop_of(rows, results(**{f"T{i}": 0.9 - 0.1 * i for i in range(6)}))
    cands = AW.race(pop, 7, prev_pop=pop.drop(index="q0"), prev_week=6, top_n=5)
    races = {code: {"name": AW.AWARD_NAMES[code], "candidates": cands, "pool": 6, "labels": AW.STAT_LABELS[code]} for code in AW.AWARDS}
    return {"season": 2026, "through_week": 7, "awards": races, "method": {"calibrated": False, "weights": AW.WEIGHTS}}


class TeamsEndpoint(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(server.app)

    def get(self):
        with mock.patch.object(stats_data, "team_table", return_value=team_payload()):
            return self.client.get("/api/v1/stats/teams")

    def test_shape_and_sort_order(self):
        r = self.get()
        self.assertEqual(r.status_code, 200)
        body = r.json()
        self.assertEqual([t["team"] for t in body["teams"]], ["AAA", "BBB"])       # AAA has the better net EPA
        self.assertGreater(body["teams"][0]["net_epa_play"], body["teams"][1]["net_epa_play"])
        self.assertEqual(body["teams"][0]["name"], "Alphas")
        self.assertEqual(body["season"], 2026)

    def test_missing_values_are_null_not_nan(self):
        t = self.get().json()["teams"][0]
        self.assertIsNone(t["time_to_throw"])                                     # no Next Gen feed in this fixture

    def test_no_estimated_injury_numbers_are_served(self):
        body = self.get().json()
        self.assertNotIn("biggest_injury_deficit", body)
        self.assertNotIn("health_adjusted_net_epa", body["teams"][0])

    def test_proxies_and_left_out_feeds_are_published(self):
        body = self.get().json()
        self.assertIn("pass_pro_pct", body["assumptions"]["proxies"])
        self.assertIn("run_block_pctile", body["assumptions"]["proxies"])
        self.assertEqual(body["omitted"], ["Time to throw"])

    def test_signed_out_reads_get_the_public_cache_header(self):
        self.assertIn("s-maxage", self.get().headers.get("cache-control", ""))

    def test_an_upstream_failure_is_a_503_not_a_stack_trace(self):
        with mock.patch.object(stats_data, "team_table", side_effect=RuntimeError("nflverse down")):
            r = self.client.get("/api/v1/stats/teams")
        self.assertEqual(r.status_code, 503)
        self.assertNotIn("nflverse", r.text)


class PlayersEndpoint(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(server.app)

    def get(self, qs=""):
        with mock.patch.object(stats_data, "player_tables", return_value=player_payload()):
            return self.client.get("/api/v1/stats/players" + qs)

    def test_sorted_by_the_requested_metric_with_nulls_last(self):
        body = self.get("?position=WR&sort_by=yprr").json()
        self.assertEqual([p["name"] for p in body["players"]], ["Wide Two", "Wide One", "Wide Three"])
        self.assertIsNone(body["players"][2]["values"]["yprr"])

    def test_min_snaps_is_a_percent_and_unknown_snap_rows_drop_out(self):
        body = self.get("?position=WR&sort_by=xfp&min_snaps=50").json()
        self.assertEqual([p["id"] for p in body["players"]], ["w1"])
        self.assertEqual(body["total"], 1)

    def test_limit(self):
        self.assertEqual(len(self.get("?position=WR&sort_by=xfp&limit=2").json()["players"]), 2)

    def test_all_skill_view_mixes_positions(self):
        body = self.get("?position=ALL&sort_by=xfp").json()
        self.assertEqual(body["position"], "ALL")
        self.assertEqual({p["position"] for p in body["players"]}, {"WR", "QB"})

    def test_columns_carry_the_proxy_flags_the_screen_needs(self):
        cols = {c["key"]: c for c in self.get("?position=WR&sort_by=xfp").json()["columns"]}
        self.assertTrue(cols["yprr"]["proxy"] and cols["xfp"]["proxy"])
        self.assertFalse(cols["wopr"]["proxy"])
        self.assertEqual({c["view"] for c in cols.values()}, {"standard", "advanced"})

    def test_a_metric_with_no_data_has_no_column(self):
        payload = player_payload()
        payload["tables"]["WR"]["yprr"] = np.nan
        with mock.patch.object(stats_data, "player_tables", return_value=payload):
            keys = [c["key"] for c in self.client.get("/api/v1/stats/players?position=WR&sort_by=xfp").json()["columns"]]
        self.assertNotIn("yprr", keys)
        self.assertIn("xfp", keys)

    def test_without_snap_counts_the_snap_filter_is_ignored(self):
        payload = player_payload()
        for table in payload["tables"].values():
            table["snap_pct"] = np.nan
        with mock.patch.object(stats_data, "player_tables", return_value=payload):
            body = self.client.get("/api/v1/stats/players?position=WR&sort_by=xfp&min_snaps=50").json()
        self.assertEqual(body["total"], 3)

    def test_bad_input_is_a_400(self):
        self.assertEqual(self.get("?position=OL").status_code, 400)
        self.assertEqual(self.get("?position=WR&sort_by=nope").status_code, 400)
        self.assertEqual(self.get("?min_snaps=150").status_code, 422)

    def test_every_position_has_a_catalog_and_a_default_sort(self):
        for pos in ("ALL", "QB", "RB", "WR", "TE", "K"):
            self.assertTrue(PA.COLUMNS[pos], pos)
            self.assertEqual({c["view"] for c in PA.COLUMNS[pos]}, {"standard", "advanced"}, pos)


class AwardsEndpoint(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(server.app)

    def get(self, qs=""):
        with mock.patch.object(stats_data, "awards_races", return_value=awards_payload()):
            return self.client.get("/api/v1/stats/awards" + qs)

    def test_all_seven_awards_by_default(self):
        body = self.get().json()
        self.assertEqual(set(body["awards"]), set(AW.AWARDS))
        self.assertEqual(len(AW.AWARDS), 7)

    def test_single_award_filter_is_case_insensitive(self):
        body = self.get("?award=mvp").json()
        self.assertEqual(list(body["awards"]), ["MVP"])
        c = body["awards"]["MVP"]["candidates"]
        self.assertEqual(len(c), 5)
        self.assertEqual([x["rank"] for x in c], [1, 2, 3, 4, 5])

    def test_candidate_fields_the_cards_render(self):
        c = self.get("?award=MVP").json()["awards"]["MVP"]["candidates"][0]
        for k in ("probability", "delta", "one_in", "z", "case_for", "case_against", "stats", "headshot"):
            self.assertIn(k, c)
        self.assertIn("efficiency", self.get("?award=MVP").json()["awards"]["MVP"]["labels"])

    def test_unknown_award_is_a_400(self):
        self.assertEqual(self.get("?award=heisman").status_code, 400)

    def test_method_says_the_model_is_not_calibrated(self):
        self.assertFalse(self.get().json()["method"]["calibrated"])


class FreshFeedsOnly(unittest.TestCase):
    def test_a_feed_more_than_a_week_behind_is_left_off(self):
        week = lambda w: pd.DataFrame({"week": [1, w]})
        self.assertIsNotNone(stats_data._current(week(13), 14))
        self.assertIsNone(stats_data._current(week(12), 14))
        self.assertIsNone(stats_data._current(week(13), 14, lag=0))
        self.assertIsNone(stats_data._current(None, 14))

    def test_stale_pressure_feed_means_no_pressure_numbers(self):
        pbp = frame([play("AAA", "BBB", "pass", epa=0.6), play("BBB", "AAA", "pass", epa=-0.3)])
        pbp["week"] = 9
        behind = pd.DataFrame({"team": ["AAA"], "week": [4], "times_pressured": [1], "def_pressures": [1]})
        def offline(*args, **kwargs):
            raise RuntimeError("offline")

        with mock.patch.object(stats_data, "_TABLES", {}), \
             mock.patch.object(stats_data, "load_stats_pbp", return_value=pbp), \
             mock.patch.object(stats_data, "load_pfr_adv", return_value=behind), \
             mock.patch.object(stats_data, "load_team_desc", offline), \
             mock.patch.object(stats_data.data_layer, "load_ngs", offline), \
             mock.patch.object(stats_data.data_layer, "load_schedule", offline):
            out = stats_data.team_table(season=2026)
        self.assertEqual(out["omitted"], ["Pressure allowed", "Pressure generated", "Time to throw"])
        self.assertTrue(out["teams"]["pass_pro_pct"].isna().all())
        self.assertTrue(out["teams"]["pressure_rate_generated"].isna().all())


if __name__ == "__main__":
    unittest.main()
