import datetime as dt
import unittest
from unittest import mock

import pandas as pd

from engine import waivers as w

ET = w.ET


def P(pid, pos, value, team="AAA", status=None):
    return {"player_id": pid, "position": pos, "value": value, "team": team, "injury_status": status, "week0": 7, "name": pid}


SLOTS = ["QB", "RB", "RB", "WR", "WR", "TE", "FLEX"]


class WaiverRunTest(unittest.TestCase):
    def test_weekly_run_is_next_wednesday_3am_et(self):
        mon = dt.datetime(2026, 10, 19, 14, 0, tzinfo=ET)
        run = w.next_waiver_run({"waiver_day_of_week": 2}, mon)
        self.assertEqual((run.strftime("%a"), run.hour, run.day), ("Wed", 3, 21))

    def test_after_the_run_rolls_to_next_week(self):
        after = dt.datetime(2026, 10, 21, 4, 0, tzinfo=ET)
        self.assertEqual(w.next_waiver_run({"waiver_day_of_week": 2}, after).day, 28)

    def test_daily_waivers(self):
        now = dt.datetime(2026, 10, 19, 14, 0, tzinfo=ET)
        run = w.next_waiver_run({"daily_waivers": 1, "daily_waivers_hour": 5}, now)
        self.assertEqual((run.day, run.hour), (20, 5))

    def test_faab_status(self):
        league = {"settings": {"waiver_type": 2, "waiver_budget": 100, "waiver_day_of_week": 2}}
        rosters = [{"roster_id": 1, "settings": {"waiver_position": 4, "waiver_budget_used": 37}}, {"roster_id": 2}]
        st = w.league_status(league, rosters, 1, dt.datetime(2026, 10, 19, tzinfo=ET))
        self.assertEqual((st["faab_remaining"], st["faab_remaining_pct"], st["priority"], st["teams"]), (63.0, 63.0, 4, 2))

    def test_rolling_has_no_faab(self):
        st = w.league_status({"settings": {"waiver_type": 0}}, [{"roster_id": 1, "settings": {}}], 1)
        self.assertFalse(st["is_faab"])
        self.assertNotIn("faab_remaining", st)


class LineupTest(unittest.TestCase):
    def test_flex_takes_best_leftover(self):
        roster = [P("q", "QB", 20), P("r1", "RB", 15), P("r2", "RB", 12), P("r3", "RB", 11),
                  P("w1", "WR", 14), P("w2", "WR", 9), P("t", "TE", 7)]
        self.assertAlmostEqual(w.lineup_total(SLOTS, roster), 20 + 15 + 12 + 14 + 9 + 7 + 11)

    def test_swap_drops_least_costly_and_reports_gain(self):
        roster = [P("q", "QB", 20), P("r1", "RB", 15), P("r2", "RB", 12), P("r3", "RB", 3),
                  P("w1", "WR", 14), P("w2", "WR", 9), P("t", "TE", 7), P("w3", "WR", 5)]
        drop, gain, _ = w.best_swap(P("new", "TE", 12), roster, SLOTS, True, set(), {}, 7)
        self.assertEqual(drop["player_id"], "r3")
        # new TE starts (12 for 7) and the old TE takes the flex (7 for 5)
        self.assertAlmostEqual(gain, 7.0)

    def test_open_spot_means_no_drop(self):
        roster = [P("q", "QB", 20), P("t", "TE", 7)]
        drop, gain, _ = w.best_swap(P("new", "TE", 12), roster, ["QB", "TE"], False, set(), {}, 7)
        self.assertIsNone(drop)
        self.assertAlmostEqual(gain, 5.0)

    def test_protected_handcuff_not_dropped(self):
        roster = [P("q", "QB", 20), P("r1", "RB", 15), P("cuff", "RB", 2), P("w1", "WR", 4)]
        drop, _, _ = w.best_swap(P("new", "WR", 10), roster, ["QB", "RB", "WR"], True, {"cuff"}, {}, 7)
        self.assertEqual(drop["player_id"], "w1")

    def test_handcuffs_on_own_roster(self):
        depth = {"AAA": {"RB": ["r1", "cuff"]}, "BBB": {"RB": ["x", "y"]}}
        self.assertEqual(w.handcuffs_on([P("r1", "RB", 15), P("cuff", "RB", 2), P("y", "RB", 1)], depth), {"cuff"})


    def test_drop_cannot_leave_another_slot_empty_during_the_window(self):
        roster = [P("qb", "QB", 20, "bye"), P("cover", "QB", 2), P("wr", "WR", 9)]
        drop, gain, gain3 = w.best_swap(P("new", "WR", 14), roster, ["QB", "WR"], True, set(), {"bye": 7}, 7)
        self.assertEqual(drop["player_id"], "wr")
        self.assertEqual((gain, gain3), (5.0, 5.0))

    def test_a_one_week_fill_in_can_help_without_costing_rest_of_season_points(self):
        roster = [P("qb", "QB", 20, "bye")]
        drop, gain, gain3 = w.best_swap(P("cover", "QB", 9), roster, ["QB"], False, set(), {"bye": 7}, 7)
        self.assertEqual((drop, gain, gain3), (None, 0.0, 3.0))

    def test_a_small_gain_does_not_pad_the_recommendations(self):
        roster = [P("qb", "QB", 20)]
        self.assertEqual(w.best_swap(P("new", "QB", 20.25), roster, ["QB"], True, set(), {}, 7),
                         (None, None, None))


class SmartMatchTest(unittest.TestCase):
    def test_outputs_only_positive_moves_and_uses_active_roster_drops(self):
        for upgrades, expected in [([], []), ([16], ["add0"]), ([16, 14, 12], ["add0", "add1", "add2"])]:
            with self.subTest(upgrades=upgrades):
                players = {"starter": 10, "bench": 8, "ir": 40, "taxi": 35, "rival": 30,
                           "flat": 10, "weaker": 5}
                players.update({"add" + str(i): value for i, value in enumerate(upgrades)})
                pool = pd.DataFrame.from_dict({
                    pid: {"player_display_name": pid, "position": "RB", "recent_team": "AAA",
                          "value": value, "fpts_per_game": value, "games": 4, "SCORE": value,
                          "usage_score": 50, "injury_status": None}
                    for pid, value in players.items()
                }, orient="index")
                rosters = [{"roster_id": 1, "players": ["starter", "bench", "ir"], "reserve": ["ir"], "taxi": ["taxi"]},
                           {"roster_id": 2, "players": ["rival"]}]
                with mock.patch.multiple(w,
                                         load_bundle=mock.Mock(return_value={"schedule": None, "season": 2026, "retired_ids": set()}),
                                         cached_pool=mock.Mock(return_value=(pool, {})),
                                         with_weekly_consensus=mock.Mock(side_effect=lambda pool, *_: pool),
                                         target_week=mock.Mock(return_value=7), weekly_snaps=mock.Mock(return_value={}),
                                         depth_by_team=mock.Mock(return_value={}),
                                         schedule_outlook=mock.Mock(return_value={"score": 50, "grade": "C"})), \
                     mock.patch.object(w.profile, "bye_weeks", return_value={}), \
                     mock.patch.multiple(w.sleeper,
                                         get_league=mock.Mock(return_value={"roster_positions": ["RB", "BN"]}),
                                         get_rosters=mock.Mock(return_value=rosters),
                                         id_crosswalk=mock.Mock(return_value={pid: pid for pid in players}),
                                         trending_gsis_counts=mock.Mock(return_value={})):
                    result = w.build("fixture", 1)
                self.assertTrue(result["has_league"])
                self.assertEqual([move["player_id"] for move in result["smart_match"]], expected)
                self.assertTrue({"ir", "taxi", "rival"}.isdisjoint(p["player_id"] for p in result["deep_dive"]))
                for move in result["smart_match"]:
                    self.assertEqual(move["drop"]["player_id"], "bench")
                    self.assertGreater(move["gain_ros"], 0)
                    self.assertEqual(move["gain_ros"], move["swap"]["after"]["proj"] - move["swap"]["before"]["proj"])


class NeedsTest(unittest.TestCase):
    def test_bye_week_shortage_this_week_is_urgent(self):
        roster = [P("q", "QB", 20), P("r1", "RB", 15, "BYE"), P("r2", "RB", 12), P("w1", "WR", 14), P("w2", "WR", 9),
                  P("w3", "WR", 8), P("t", "TE", 7)]
        n = w.needs(roster, SLOTS, [], 7, {"BYE": 7})
        self.assertEqual(n["RB"]["multiplier"], 1.5)
        self.assertIn("Week 7", n["RB"]["reasons"][0])

    def test_weak_starter_vs_league_median(self):
        mine = [P("q", "QB", 20), P("r1", "RB", 15), P("r2", "RB", 12), P("r3", "RB", 10), P("w1", "WR", 14), P("w2", "WR", 9),
                P("w3", "WR", 8), P("t", "TE", 4), P("t2", "TE", 3)]
        others = [[P("t", "TE", 10)] for _ in range(5)]
        n = w.needs(mine, SLOTS, others, 7, {})
        self.assertGreater(n["TE"]["multiplier"], 1.4)
        self.assertEqual(n["QB"]["multiplier"], 1.0)


class FlagTest(unittest.TestCase):
    def test_td_fluke_is_a_trap(self):
        weeks = [{"week": 1, "fpts": 4, "opp": 3, "td_pts": 0}, {"week": 2, "fpts": 18, "opp": 2, "td_pts": 12}]
        self.assertEqual(w.flag(weeks, {2: 25})[0], "trap")

    def test_volume_surge_with_quiet_box_score_is_breakout(self):
        weeks = [{"week": 1, "fpts": 6, "opp": 5, "td_pts": 0}, {"week": 2, "fpts": 7, "opp": 5, "td_pts": 0},
                 {"week": 3, "fpts": 6.5, "opp": 10, "td_pts": 0}]
        self.assertEqual(w.flag(weeks, {})[0], "breakout")

    def test_real_volume_big_game_is_not_a_trap(self):
        weeks = [{"week": 1, "fpts": 8, "opp": 8, "td_pts": 0}, {"week": 2, "fpts": 24, "opp": 12, "td_pts": 12}]
        self.assertIsNone(w.flag(weeks, {2: 80})[0])


class SpecTest(unittest.TestCase):
    def test_wps_weights_are_35_30_25_10(self):
        self.assertEqual(w.WEIGHTS, {"urgency": 0.35, "vorp": 0.30, "usage": 0.25, "schedule": 0.10})
        self.assertAlmostEqual(sum(w.WEIGHTS.values()), 1.0)

    def test_faab_ranges(self):
        by = {k: (lo, hi) for k, _, lo, hi, _ in w.FAAB_TIERS}
        self.assertEqual(by, {"floor": (2, 5), "market": (12, 18), "aggressive": (25, 45)})

    def test_high_points_on_few_snaps_is_a_trap(self):
        # 14 points but only 30% of snaps, and not TD driven
        weeks = [{"week": 1, "fpts": 9, "opp": 9, "td_pts": 0}, {"week": 2, "fpts": 14, "opp": 9, "td_pts": 0}]
        self.assertEqual(w.flag(weeks, {2: 30})[0], "trap")

    def test_high_points_on_normal_snaps_is_not(self):
        weeks = [{"week": 1, "fpts": 9, "opp": 9, "td_pts": 0}, {"week": 2, "fpts": 14, "opp": 9, "td_pts": 0}]
        self.assertIsNone(w.flag(weeks, {2: 60})[0])

    def test_low_points_on_few_snaps_is_not(self):
        weeks = [{"week": 1, "fpts": 9, "opp": 9, "td_pts": 0}, {"week": 2, "fpts": 6, "opp": 3, "td_pts": 0}]
        self.assertNotEqual(w.flag(weeks, {2: 20})[0], "trap")


class BidsTest(unittest.TestCase):
    STATUS = {"is_faab": True, "faab_budget": 100.0, "faab_remaining": 20.0}

    def test_tier_follows_score_and_caps_at_remaining(self):
        tiers = w.bid_tiers(85, 1.0, self.STATUS)
        rec = next(t for t in tiers if t["recommended"])
        self.assertEqual(rec["key"], "aggressive")
        self.assertEqual(rec["dollars"], [20.0, 20.0])
        self.assertEqual(next(t for t in w.bid_tiers(40, 1.0, self.STATUS) if t["recommended"])["key"], "floor")

    def test_desperate_need_bumps_tier(self):
        self.assertEqual(next(t for t in w.bid_tiers(66, 1.5, self.STATUS) if t["recommended"])["key"], "aggressive")

    def test_rivals_who_can_cover_the_top_bid_are_counted(self):
        status = {"is_faab": True, "faab_budget": 100.0, "faab_remaining": 60.0, "rivals_remaining": [90.0, 40.0, 10.0]}
        by = {t["key"]: t for t in w.bid_tiers(70, 1.0, status)}
        self.assertEqual(by["aggressive"]["rivals_can_cover"], 1)   # a 45 bid: only the 90 balance covers it
        self.assertEqual(by["floor"]["rivals_can_cover"], 3)
        self.assertEqual(by["aggressive"]["rivals"], 3)

    def test_no_bids_without_faab(self):
        self.assertIsNone(w.bid_tiers(90, 1.0, {"is_faab": False}))


if __name__ == "__main__":
    unittest.main()
