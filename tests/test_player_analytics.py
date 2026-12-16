"""Player analytics (engine/player_analytics.py): QB/RB/WR/TE/K metrics, xFP, leaderboards."""
import unittest

import numpy as np
import pandas as pd

from engine import player_analytics as P

COLS = ["season_type", "game_id", "play_id", "posteam", "play_type", "epa", "yards_gained", "yardline_100", "qb_dropback",
        "pass_attempt", "complete_pass", "pass_touchdown", "rush_touchdown", "air_yards", "cpoe", "first_down_pass",
        "passer_player_id", "receiver_player_id", "rusher_player_id", "kicker_player_id", "field_goal_attempt",
        "field_goal_result", "kick_distance", "extra_point_attempt", "extra_point_result"]


def ply(kind, team="AAA", **kw):
    base = dict.fromkeys(COLS)
    base.update(season_type="REG", game_id="g1", posteam=team, epa=0.0, yards_gained=0, yardline_100=50, qb_dropback=0,
                pass_attempt=0, complete_pass=0, pass_touchdown=0, rush_touchdown=0, first_down_pass=0,
                field_goal_attempt=0, extra_point_attempt=0)
    if kind == "pass":
        base.update(play_type="pass", qb_dropback=1, pass_attempt=1, passer_player_id="qb1")
    elif kind == "sack":
        base.update(play_type="pass", qb_dropback=1, passer_player_id="qb1")
    elif kind == "run":
        base.update(play_type="run", rusher_player_id="rb1")
    elif kind == "scramble":
        base.update(play_type="run", qb_dropback=1, rusher_player_id="qb1", passer_player_id="qb1")
    elif kind == "fg":
        base.update(play_type="field_goal", field_goal_attempt=1, kicker_player_id="k1")
    elif kind == "xp":
        base.update(play_type="extra_point", extra_point_attempt=1, kicker_player_id="k1")
    base.update(kw)
    return base


def frame(rows):
    df = pd.DataFrame(rows, columns=COLS)
    df["play_id"] = range(len(df))
    return df


class Quarterbacks(unittest.TestCase):
    def setUp(self):
        self.pbp = frame([
            ply("pass", epa=0.5, air_yards=10, cpoe=4.0, yardline_100=15, pass_touchdown=1, complete_pass=1, yards_gained=15),
            ply("pass", epa=-0.1, air_yards=20, cpoe=-2.0, yardline_100=40),
            ply("sack", epa=-1.0, yards_gained=-7),
            ply("scramble", epa=0.4, yards_gained=9),
            ply("pass", epa=0.2, air_yards=5, cpoe=1.0, yardline_100=10),
        ])

    def test_epa_per_dropback_includes_sacks_and_scrambles(self):
        q = P.qb_table(self.pbp).loc["qb1"]
        self.assertEqual(q.dropbacks, 5)
        self.assertAlmostEqual(q.epa_per_dropback, (0.5 - 0.1 - 1.0 + 0.4 + 0.2) / 5)

    def test_cpoe_air_yards_and_red_zone_use_pass_attempts_only(self):
        q = P.qb_table(self.pbp).loc["qb1"]
        self.assertAlmostEqual(q.cpoe, (4.0 - 2.0 + 1.0) / 3)
        self.assertAlmostEqual(q.air_yards_per_att, (10 + 20 + 5) / 3)
        self.assertEqual(q.rz_attempts, 2)
        self.assertAlmostEqual(q.rz_td_pct, 0.5)

    def test_pressure_to_sack_comes_from_pfr_through_the_crosswalk(self):
        pfr = pd.DataFrame({"pfr_player_id": ["P1", "P1"], "times_sacked": [2, 1], "times_pressured": [6, 6]})
        xw = pd.DataFrame({"gsis_id": ["qb1"], "pfr_id": ["P1"]})
        self.assertAlmostEqual(P.qb_table(self.pbp, pfr, xw).loc["qb1"].pressure_to_sack_pct, 3 / 12)
        self.assertTrue(np.isnan(P.qb_table(self.pbp).loc["qb1"].pressure_to_sack_pct))


class RunningBacks(unittest.TestCase):
    def setUp(self):
        self.pbp = frame([
            ply("run", yards_gained=11, yardline_100=30), ply("run", yards_gained=10, yardline_100=12),
            ply("run", yards_gained=2, yardline_100=3, rush_touchdown=1), ply("run", yards_gained=1, yardline_100=60),
            ply("scramble", yards_gained=30),
            ply("pass", receiver_player_id="rb1", yardline_100=8, yards_gained=5, complete_pass=1, air_yards=-1),
            ply("pass", receiver_player_id="rb1", yardline_100=50, yards_gained=0, air_yards=-2),
        ])

    def test_explosive_means_more_than_ten_yards_and_scrambles_are_not_carries(self):
        r = P.rb_table(self.pbp).loc["rb1"]
        self.assertEqual(r.carries, 4)
        self.assertAlmostEqual(r.explosive_run_rate, 0.25)

    def test_high_value_touches_are_red_zone_carries_plus_red_zone_targets(self):
        r = P.rb_table(self.pbp).loc["rb1"]
        self.assertEqual((r.rz_carries, r.rz_targets, r.high_value_touches), (2, 1, 3))

    def test_ryoe_is_passed_through_by_player_id(self):
        r = P.rb_table(self.pbp, ryoe=pd.Series({"rb1": 0.8})).loc["rb1"]
        self.assertAlmostEqual(r.ryoe_per_att, 0.8)


class Receivers(unittest.TestCase):
    def setUp(self):
        self.pbp = frame([
            ply("pass", receiver_player_id="wr1", air_yards=20, yardline_100=15, first_down_pass=1),
            ply("pass", receiver_player_id="wr1", air_yards=10, yardline_100=40),
            ply("pass", receiver_player_id="te1", air_yards=10, yardline_100=8),
            ply("pass", receiver_player_id="te1", air_yards=0, yardline_100=50),
            ply("pass", receiver_player_id="wr2", air_yards=10, yardline_100=60, team="BBB"),
        ])
        self.r = P.receiver_table(self.pbp)

    def test_shares_are_of_the_team_total(self):
        wr = self.r.loc["wr1"]
        self.assertAlmostEqual(wr.target_share, 0.5)
        self.assertAlmostEqual(wr.air_yard_share, 30 / 40)
        self.assertAlmostEqual(self.r.loc["wr2"].target_share, 1.0)            # alone on his team

    def test_wopr_formula(self):
        wr = self.r.loc["wr1"]
        self.assertAlmostEqual(wr.wopr, 1.5 * wr.target_share + 0.7 * wr.air_yard_share)

    def test_red_zone_target_share(self):
        self.assertAlmostEqual(self.r.loc["wr1"].rz_target_share, 0.5)
        self.assertAlmostEqual(self.r.loc["te1"].rz_target_share, 0.5)


class ExpectedPoints(unittest.TestCase):
    def test_situations_are_valued_at_the_league_average_and_points_are_conserved(self):
        pbp = frame([ply("run", yards_gained=1, yardline_100=2, rush_touchdown=1),
                     ply("run", yards_gained=0, yardline_100=2),
                     ply("run", yards_gained=10, yardline_100=70), ply("run", yards_gained=0, yardline_100=70)])
        x = P.expected_points(pbp).loc["rb1"]
        self.assertAlmostEqual(x.xfp, x.fp)                 # one player: expectation sums to what happened
        self.assertAlmostEqual(x.xfp, 0.1 * 11 + 6)

    def test_a_goal_line_carry_is_worth_more_than_a_midfield_carry(self):
        pbp = frame([ply("run", yards_gained=1, yardline_100=2, rush_touchdown=1, ),
                     ply("run", yards_gained=0, yardline_100=2),
                     ply("run", yards_gained=4, yardline_100=60), ply("run", yards_gained=3, yardline_100=60)])
        pbp.loc[[0, 1], "rusher_player_id"] = "goal"
        pbp.loc[[2, 3], "rusher_player_id"] = "mid"
        x = P.expected_points(pbp)
        self.assertGreater(x.loc["goal", "xfp"], x.loc["mid", "xfp"])

    def test_total_expected_equals_total_actual_across_players(self):
        pbp = frame([ply("run", yards_gained=5, yardline_100=40), ply("run", yards_gained=1, yardline_100=4, rush_touchdown=1),
                     ply("pass", receiver_player_id="wr1", air_yards=15, yards_gained=18, complete_pass=1, yardline_100=30),
                     ply("pass", receiver_player_id="wr2", air_yards=15, yardline_100=30),
                     ply("pass", receiver_player_id="te1", air_yards=2, yards_gained=6, complete_pass=1, yardline_100=9, pass_touchdown=1)])
        x = P.expected_points(pbp)
        self.assertAlmostEqual(x["xfp"].sum(), x["fp"].sum())


class Kickers(unittest.TestCase):
    def test_long_range_extra_points_and_epa(self):
        pbp = frame([ply("fg", kick_distance=52, field_goal_result="made", epa=1.0), ply("fg", kick_distance=55, field_goal_result="missed", epa=-3.0),
                     ply("fg", kick_distance=30, field_goal_result="made", epa=0.5),
                     ply("xp", extra_point_result="good"), ply("xp", extra_point_result="good"), ply("xp", extra_point_result="failed")])
        k = P.kicker_table(pbp).loc["k1"]
        self.assertAlmostEqual(k.fg_pct_50, 0.5)
        self.assertEqual(k.fg_att_50, 2)
        self.assertAlmostEqual(k.fg_epa, 1.0 - 3.0 + 0.5)
        self.assertAlmostEqual(k.xp_pct, 2 / 3)


def weekly_rows():
    rows = []
    for pid, name, pos, team, rec_yds, tgts in (("wr1", "Wide One", "WR", "AAA", 90, 8), ("wr2", "Wide Two", "WR", "AAA", 30, 3), ("qb1", "Qb One", "QB", "AAA", 0, 0)):
        for wk in (1, 2):
            rows.append({"player_id": pid, "player_display_name": name, "position": pos, "recent_team": team, "headshot_url": "",
                         "week": wk, "season_type": "REG", "receiving_yards": rec_yds, "targets": tgts, "receptions": tgts - 1,
                         "receiving_tds": 0, "carries": 0, "rushing_yards": 0, "completions": 0, "attempts": 0,
                         "passing_yards": 0, "passing_tds": 0, "interceptions": 0, "rushing_tds": 0})
    return pd.DataFrame(rows)


class Tables(unittest.TestCase):
    def setUp(self):
        self.pbp = frame([ply("pass", receiver_player_id="wr1", air_yards=12, yards_gained=12, complete_pass=1),
                          ply("pass", receiver_player_id="wr2", air_yards=5),
                          ply("run", yards_gained=4)])
        snaps = pd.DataFrame({"game_type": "REG", "pfr_player_id": ["W1", "W1", "W2", "W2"], "week": [1, 2, 1, 2],
                              "team": "AAA", "offense_snaps": [60, 60, 30, 30], "offense_pct": [0.9, 0.9, 0.45, 0.45]})
        xw = pd.DataFrame({"gsis_id": ["wr1", "wr2"], "pfr_id": ["W1", "W2"]})
        self.t = P.build_player_tables(self.pbp, weekly_rows(), snaps, xw)

    def test_yprr_stand_in_divides_by_estimated_pass_snaps(self):
        wr = self.t["WR"].loc["wr1"]
        dropback_rate = 2 / 3                      # 2 of the team's 3 plays are dropbacks
        self.assertAlmostEqual(wr.pass_snaps_est, 120 * dropback_rate)
        self.assertAlmostEqual(wr.yprr, 180 / (120 * dropback_rate))
        self.assertAlmostEqual(wr.route_participation, 0.9)

    def test_standard_stats_and_identity_come_from_the_weekly_table(self):
        wr = self.t["WR"].loc["wr1"]
        self.assertEqual((wr["name"], wr["team"], int(wr["games"])), ("Wide One", "AAA", 2))
        self.assertEqual(wr["receiving_yards"], 180)

    def test_positions_do_not_leak_into_each_other(self):
        self.assertNotIn("qb1", self.t["WR"].index)
        self.assertEqual(set(self.t), set(P.POSITIONS))


class Leaderboards(unittest.TestCase):
    def setUp(self):
        wr = pd.DataFrame({"name": ["a", "b", "c"], "snap_pct": [0.9, 0.4, np.nan], "yprr": [2.0, 3.0, 4.0]}, index=["a", "b", "c"])
        k = pd.DataFrame({"name": ["k"], "snap_pct": [np.nan], "fg_pct_50": [0.7]}, index=["k"])
        self.tables = {"WR": wr, "K": k}

    def test_sorts_descending_and_can_ascend(self):
        self.assertEqual(list(P.leaderboard(self.tables, "WR", "yprr").index), ["c", "b", "a"])
        self.assertEqual(list(P.leaderboard(self.tables, "WR", "yprr", ascending=True).index), ["a", "b", "c"])

    def test_min_snap_percent_filters_and_drops_unknown_snap_rows(self):
        self.assertEqual(list(P.leaderboard(self.tables, "WR", "yprr", min_snap_pct=50).index), ["a"])

    def test_kickers_are_exempt_from_the_snap_filter(self):
        self.assertEqual(list(P.leaderboard(self.tables, "K", "fg_pct_50", min_snap_pct=50).index), ["k"])

    def test_unknown_position_or_metric_is_a_value_error(self):
        with self.assertRaises(ValueError):
            P.leaderboard(self.tables, "OL", "yprr")
        with self.assertRaises(ValueError):
            P.leaderboard(self.tables, "WR", "nope")


if __name__ == "__main__":
    unittest.main()
