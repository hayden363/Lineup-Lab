"""Team analytics (engine/team_analytics.py): EPA splits, line and defense units."""
import unittest

import numpy as np
import pandas as pd

from engine import team_analytics as T


def play(posteam="AAA", defteam="BBB", play_type="pass", epa=0.0, yards=5, down=1, ydstogo=10, wp=0.5,
         secs=1500, dropback=None, sack=0, qb_hit=0, yardline=50, td=0, td_team=None, game="g1", drive=1, pid=0):
    db = (play_type == "pass") if dropback is None else dropback
    return {"season_type": "REG", "game_id": game, "play_id": pid, "drive": drive, "posteam": posteam,
            "defteam": defteam, "play_type": play_type, "epa": epa, "yards_gained": yards, "down": down,
            "ydstogo": ydstogo, "wp": wp, "half_seconds_remaining": secs, "qb_dropback": int(db),
            "pass_attempt": int(play_type == "pass" and not sack), "sack": sack, "qb_hit": qb_hit,
            "yardline_100": yardline, "touchdown": td, "td_team": td_team}


def frame(rows):
    df = pd.DataFrame(rows)
    df["play_id"] = range(len(df))
    return df


class Efficiency(unittest.TestCase):
    def setUp(self):
        self.pbp = frame([
            play("AAA", "BBB", "pass", epa=0.8), play("AAA", "BBB", "pass", epa=-0.2),
            play("AAA", "BBB", "run", epa=0.1), play("AAA", "BBB", "run", epa=-0.5),
            play("BBB", "AAA", "pass", epa=-0.4), play("BBB", "AAA", "run", epa=-0.2),
        ])
        self.e = T.efficiency(self.pbp)

    def test_epa_per_play_and_splits(self):
        a = self.e.loc["AAA"]
        self.assertAlmostEqual(a.off_epa_play, (0.8 - 0.2 + 0.1 - 0.5) / 4)
        self.assertAlmostEqual(a.off_dropback_epa, 0.3)
        self.assertAlmostEqual(a.off_rush_epa, -0.2)

    def test_success_rate_is_share_of_positive_epa(self):
        self.assertAlmostEqual(self.e.loc["AAA"].off_success, 0.5)
        self.assertAlmostEqual(self.e.loc["BBB"].off_success, 0.0)

    def test_defense_mirrors_the_opponent_offense_and_net_is_the_difference(self):
        self.assertAlmostEqual(self.e.loc["BBB"].def_epa_play, self.e.loc["AAA"].off_epa_play)
        self.assertAlmostEqual(self.e.loc["BBB"].def_success_allowed, 0.5)
        for tm in ("AAA", "BBB"):
            r = self.e.loc[tm]
            self.assertAlmostEqual(r.net_epa_play, r.off_epa_play - r.def_epa_play)

    def test_qb_kneels_and_penalty_only_rows_are_ignored(self):
        extra = self.pbp.copy()
        extra.loc[len(extra)] = play("AAA", "BBB", "qb_kneel", epa=-0.1) | {"play_id": 99}
        extra.loc[len(extra)] = play("AAA", "BBB", "pass", epa=np.nan) | {"play_id": 98}
        self.assertAlmostEqual(T.efficiency(extra).loc["AAA"].off_epa_play, self.e.loc["AAA"].off_epa_play)


class EarlyDownPassFrequency(unittest.TestCase):
    def test_neutral_script_only_and_over_expected(self):
        rows = ([play("AAA", "BBB", "pass", down=1)] * 3 + [play("AAA", "BBB", "run", down=1)] +
                [play("BBB", "AAA", "pass", down=1)] * 1 + [play("BBB", "AAA", "run", down=1)] * 3)
        # garbage time and a third down must not count
        rows += [play("AAA", "BBB", "run", down=1, wp=0.97), play("AAA", "BBB", "run", down=3)]
        out = T.early_down_pass_frequency(frame(rows))
        self.assertAlmostEqual(out.loc["AAA"].edpf, 0.75)
        self.assertEqual(int(out.loc["AAA"].neutral_plays), 4)
        self.assertAlmostEqual(out.loc["AAA"].edpf_over_expected, 0.25)     # league rate in that bucket is 0.5
        self.assertAlmostEqual(out.loc["BBB"].edpf_over_expected, -0.25)


class OffensiveLine(unittest.TestCase):
    def test_aly_weights(self):
        np.testing.assert_allclose(T.adjusted_line_yards([-2, 0, 3, 7, 15]), [-2.4, 0, 3, 5.5, 7])

    def test_run_metrics_use_designed_runs_only(self):
        rows = [play("AAA", "BBB", "run", yards=y) for y in (-2, 0, 3, 7)]
        rows += [play("AAA", "BBB", "run", yards=40, dropback=True)]       # a scramble is a dropback, not a run
        ol = T.offensive_line(frame(rows))
        self.assertEqual(int(ol.loc["AAA"].designed_runs), 4)
        self.assertAlmostEqual(ol.loc["AAA"].adjusted_line_yards, (-2.4 + 0 + 3 + 5.5) / 4)
        self.assertAlmostEqual(ol.loc["AAA"].stuffed_run_rate, 0.5)

    def test_pressure_uses_pfr_when_given_and_falls_back_to_sack_plus_hit(self):
        rows = ([play("AAA", "BBB", "pass")] * 6 + [play("AAA", "BBB", "pass", sack=1)] + [play("AAA", "BBB", "pass", qb_hit=1)] +
                [play("CCC", "BBB", "pass")] * 4)
        pbp = frame(rows)
        base = T.offensive_line(pbp)
        self.assertEqual(base.loc["AAA"].pressure_source, "sack+hit")
        self.assertAlmostEqual(base.loc["AAA"].pressure_rate_allowed, 2 / 8)
        pfr = pd.DataFrame({"team": ["AAA", "AAA"], "times_pressured": [1, 2]})
        ol = T.offensive_line(pbp, pfr_pass=pfr)
        self.assertEqual(ol.loc["AAA"].pressure_source, "pfr")
        self.assertAlmostEqual(ol.loc["AAA"].pressure_rate_allowed, 3 / 8)
        self.assertAlmostEqual(ol.loc["AAA"].pass_pro_pct, 100 * (1 - 3 / 8))
        self.assertEqual(ol.loc["CCC"].pressure_source, "sack+hit")        # no PFR row -> honest fallback

    def test_time_to_throw_is_attempt_weighted_and_skips_the_season_row(self):
        ngs = pd.DataFrame({"team_abbr": ["AAA"] * 3, "week": [0, 1, 2],
                            "avg_time_to_throw": [9.9, 2.0, 3.0], "attempts": [100, 10, 30]})
        pbp = frame([play("AAA", "BBB", "pass")])
        self.assertAlmostEqual(T.offensive_line(pbp, ngs_passing=ngs).loc["AAA"].time_to_throw, (2 * 10 + 3 * 30) / 40)

    def test_next_gen_stats_la_rams_code_is_mapped_to_play_by_play_code(self):
        ngs = pd.DataFrame({"team_abbr": ["LAR"], "week": [1], "avg_time_to_throw": [2.6], "attempts": [30]})
        pbp = frame([play("LA", "BBB", "pass")])
        self.assertAlmostEqual(T.offensive_line(pbp, ngs_passing=ngs).loc["LA"].time_to_throw, 2.6)

    def test_better_run_line_gets_the_higher_percentile(self):
        rows = [play("AAA", "ZZZ", "run", yards=6)] * 5 + [play("BBB", "ZZZ", "run", yards=1)] * 5
        ol = T.offensive_line(frame(rows))
        self.assertGreater(ol.loc["AAA"].run_block_pctile, ol.loc["BBB"].run_block_pctile)


class DefenseUnits(unittest.TestCase):
    def test_explosive_thresholds_ypa_and_sacks(self):
        rows = [play("AAA", "BBB", "run", yards=12), play("AAA", "BBB", "run", yards=11),
                play("AAA", "BBB", "pass", yards=20), play("AAA", "BBB", "pass", yards=19),
                play("AAA", "BBB", "pass", yards=-7, sack=1)]
        d = T.defense_units(frame(rows))
        self.assertAlmostEqual(d.loc["BBB"].explosive_rate_allowed, 2 / 5)
        self.assertAlmostEqual(d.loc["BBB"].ypa_allowed, (20 + 19) / 2)    # the sack is not an attempt
        self.assertAlmostEqual(d.loc["BBB"].pressure_rate_generated, 1 / 3)

    def test_red_zone_td_pct_counts_trips_not_plays(self):
        rows = [play("AAA", "BBB", "run", yardline=10, drive=1), play("AAA", "BBB", "pass", yardline=3, drive=1, td=1, td_team="AAA"),
                play("AAA", "BBB", "pass", yardline=15, drive=2), play("AAA", "BBB", "run", yardline=8, drive=2)]
        self.assertAlmostEqual(T.defense_units(frame(rows)).loc["BBB"].rz_td_pct_allowed, 0.5)

    def test_pick_six_is_not_an_offensive_red_zone_td(self):
        rows = [play("AAA", "BBB", "pass", yardline=10, td=1, td_team="BBB")]
        self.assertEqual(T.defense_units(frame(rows)).loc["BBB"].rz_td_pct_allowed, 0.0)

    def test_blitz_split_needs_ftn_and_uses_five_or_more_rushers(self):
        rows = [play("AAA", "BBB", "pass", sack=1), play("AAA", "BBB", "pass"), play("AAA", "BBB", "pass"), play("AAA", "BBB", "pass", qb_hit=1)]
        pbp = frame(rows)
        self.assertTrue(np.isnan(T.defense_units(pbp).loc["BBB"].sackhit_rate_blitz))
        ftn = pd.DataFrame({"nflverse_game_id": ["g1"] * 4, "nflverse_play_id": range(4), "n_pass_rushers": [5, 4, 4, 6]})
        d = T.defense_units(pbp, ftn=ftn)
        self.assertAlmostEqual(d.loc["BBB"].sackhit_rate_blitz, 1.0)
        self.assertAlmostEqual(d.loc["BBB"].sackhit_rate_no_blitz, 0.0)


def snaps(rows):
    cols = ["team", "week", "player", "pfr_player_id", "position", "offense_pct", "defense_pct"]
    df = pd.DataFrame(rows, columns=cols)
    df["game_type"] = "REG"
    return df


class CoveredGames(unittest.TestCase):
    def test_pressure_rate_counts_only_the_games_the_feed_has(self):
        # Two games of dropbacks, but Pro Football Reference has published only the first.
        pbp = frame([play("AAA", "BBB", "pass", epa=0.1, game="g1"), play("AAA", "BBB", "pass", epa=0.1, game="g1"),
                     play("AAA", "BBB", "pass", epa=0.1, game="g2"), play("AAA", "BBB", "pass", epa=0.1, game="g2")])
        offense = T.offensive_line(pbp, pd.DataFrame({"team": ["AAA"], "game_id": ["g1"], "times_pressured": [1]}))
        self.assertAlmostEqual(offense.loc["AAA"].pressure_rate_allowed, 0.5)
        defense = T.defense_units(pbp, pd.DataFrame({"team": ["BBB"], "game_id": ["g1"], "def_pressures": [1]}))
        self.assertAlmostEqual(defense.loc["BBB"].pressure_rate_generated, 0.5)


class Assembly(unittest.TestCase):
    def test_team_table_has_every_unit_and_the_record(self):
        pbp = frame([play("AAA", "BBB", "pass", epa=0.3, down=1), play("AAA", "BBB", "run", epa=0.1, yards=4),
                     play("BBB", "AAA", "pass", epa=-0.2), play("BBB", "AAA", "run", epa=0.0, yards=2)])
        sched = pd.DataFrame({"game_type": ["REG"], "home_team": ["AAA"], "away_team": ["BBB"], "home_score": [24], "away_score": [20]})
        t = T.build_team_table(pbp, schedule=sched)
        for col in ("off_epa_play", "def_epa_play", "net_epa_play", "edpf", "adjusted_line_yards", "pass_pro_pct",
                    "pressure_rate_generated", "explosive_rate_allowed", "wins", "losses"):
            self.assertIn(col, t.columns)
        self.assertEqual((int(t.loc["AAA"].wins), int(t.loc["AAA"].losses)), (1, 0))
        self.assertEqual((int(t.loc["BBB"].wins), int(t.loc["BBB"].losses)), (0, 1))


if __name__ == "__main__":
    unittest.main()
