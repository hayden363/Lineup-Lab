"""Award races (engine/awards_engine.py): probabilities, scaling, pools, eligibility."""
import unittest

import numpy as np
import pandas as pd

from engine import awards_engine as A

OFF = ["passing_epa", "rushing_epa", "receiving_epa", "attempts", "sacks", "carries", "targets", "fantasy_points"]
DEF = list(A.DEF_POINTS)


def wk_rows(pid, name, pos, team, weeks, **vals):
    base = dict.fromkeys(OFF + DEF, 0.0)
    base.update(vals)
    return [dict(base, player_id=pid, player_display_name=name, position=pos, recent_team=team, headshot_url="", week=w,
                 season_type="REG") for w in weeks]


def qb(pid, team, epa_per_play, fp, weeks=range(1, 8), plays=30):
    return wk_rows(pid, pid, "QB", team, weeks, passing_epa=epa_per_play * plays, attempts=plays, fantasy_points=fp)


def results(**win_pct):
    df = pd.DataFrame({"win_pct": pd.Series(win_pct), "games": 7.0, "margin": 0.0, "coach": "x"})
    df["wins"], df["losses"] = df["win_pct"] * 7, 7 - df["win_pct"] * 7
    return df


def pop_of(rows, res, **kw):
    return A.offense_population(pd.DataFrame(rows), 7, res, **kw)


class Probabilities(unittest.TestCase):
    def test_sum_to_one_hundred_percent(self):
        for scores in ([1.2, 0.4, -0.3, -1.0], [0.0, 0.0, 0.0], [5.0], [-3.0, -3.1, 2.0, 0.5, 0.5]):
            self.assertAlmostEqual(A.win_probabilities(scores, 7).sum(), 1.0)
            self.assertAlmostEqual(100 * A.win_probabilities(scores, 12).sum(), 100.0)

    def test_higher_score_means_higher_probability(self):
        p = A.win_probabilities([0.2, 1.5, -0.4], 8)
        self.assertEqual(list(np.argsort(-p)), [1, 0, 2])

    def test_early_season_is_flatter_than_late_season(self):
        scores = [1.0, 0.0, -1.0]
        self.assertLess(A.win_probabilities(scores, 3)[0], A.win_probabilities(scores, 17)[0])

    def test_empty_pool(self):
        self.assertEqual(len(A.win_probabilities([], 5)), 0)

    def test_race_probabilities_sum_to_one_over_the_pool(self):
        rows = []
        for i in range(8):
            rows += qb(f"q{i}", f"T{i}", 0.30 - 0.04 * i, 150 - 8 * i)
        res = results(**{f"T{i}": 0.9 - 0.1 * i for i in range(8)})
        out = A.race(pop_of(rows, res), 7, top_n=3, pool_size=6)
        full = A.race(pop_of(rows, res), 7, top_n=6, pool_size=6)
        self.assertAlmostEqual(sum(c["probability"] for c in full), 1.0)
        self.assertLess(sum(c["probability"] for c in out), 1.0)
        self.assertEqual([c["rank"] for c in out], [1, 2, 3])


class Scaling(unittest.TestCase):
    def _two(self, a, b, res):
        rows = qb("a", "TA", *a) + qb("b", "TB", *b)
        for i in range(6):                       # fillers so z scores have a real field to compare against
            rows += qb(f"f{i}", f"F{i}", 0.05, 100)
        res = pd.concat([res, results(**{f"F{i}": 0.5 for i in range(6)})])
        return A.race(pop_of(rows, res), 7, top_n=2)

    def test_better_efficiency_ranks_higher_all_else_equal(self):
        top = self._two((0.35, 140), (0.15, 140), results(TA=0.7, TB=0.7))
        self.assertEqual(top[0]["id"], "a")
        self.assertGreater(top[0]["probability"], top[1]["probability"])

    def test_better_team_record_ranks_higher_all_else_equal(self):
        top = self._two((0.2, 140), (0.2, 140), results(TA=0.3, TB=0.9))
        self.assertEqual(top[0]["id"], "b")

    def test_more_production_ranks_higher_all_else_equal(self):
        top = self._two((0.2, 190), (0.2, 100), results(TA=0.7, TB=0.7))
        self.assertEqual(top[0]["id"], "a")

    def test_a_small_sample_is_pulled_toward_the_average(self):
        rows = qb("big", "TA", 0.20, 100, weeks=range(1, 8), plays=30) + qb("tiny", "TB", 0.20, 100, weeks=range(1, 8), plays=6)
        for i in range(6):
            rows += qb(f"f{i}", f"F{i}", 0.0, 100, plays=30)
        res = pd.concat([results(TA=0.6, TB=0.6), results(**{f"F{i}": 0.5 for i in range(6)})])
        pop = pop_of(rows, res)
        self.assertAlmostEqual(pop.loc["big", "efficiency"], pop.loc["tiny", "efficiency"])       # same raw rate
        self.assertGreater(pop.loc["big", "z_efficiency"], pop.loc["tiny", "z_efficiency"])       # but more evidence behind it

    def test_score_is_the_weighted_sum_of_the_four_z_scores(self):
        rows = qb("a", "TA", 0.3, 160) + qb("b", "TB", 0.1, 120) + qb("c", "TC", -0.1, 90)
        pop = pop_of(rows, results(TA=0.8, TB=0.5, TC=0.2))
        r = pop.loc["a"]
        want = 0.40 * r.z_efficiency + 0.25 * r.z_counting + 0.25 * r.z_wins + 0.10 * r.z_momentum
        self.assertAlmostEqual(r.score, want)
        self.assertAlmostEqual(sum(A.WEIGHTS.values()), 1.0)


class Pools(unittest.TestCase):
    def test_a_player_who_missed_too_many_games_is_not_a_candidate(self):
        rows = qb("full", "TA", 0.2, 120) + qb("part", "TB", 0.4, 120, weeks=range(1, 3))
        pop = pop_of(rows, results(TA=0.6, TB=0.6))
        self.assertEqual(list(pop.index), ["full"])

    def test_rookie_filter(self):
        rows = qb("vet", "TA", 0.2, 120) + qb("rook", "TB", 0.1, 90)
        self.assertEqual(list(pop_of(rows, results(TA=0.6, TB=0.6), rookies={"rook"}).index), ["rook"])

    def test_position_adjusted_scoring_lets_a_receiver_compete_with_quarterbacks(self):
        rows = []
        for i in range(4):
            rows += qb(f"q{i}", f"Q{i}", 0.05 + 0.1 * i, 100 + 15 * i)
        for i in range(4):
            rows += wk_rows(f"w{i}", f"w{i}", "WR", f"W{i}", range(1, 8), receiving_epa=(0.1 + 0.2 * i) * 8, targets=8,
                            fantasy_points=40 + 12 * i)
        res = results(**{f"Q{i}": 0.5 for i in range(4)}, **{f"W{i}": 0.5 for i in range(4)})
        raw = pop_of(rows, res)
        adj = pop_of(rows, res, mode="position")
        raw = pop_of(rows, res, mode="mvp")
        self.assertGreater(raw.loc["q3", "z_counting"], raw.loc["w3", "z_counting"])     # total EPA: QB volume beats WR volume
        self.assertGreater(adj.loc["w3", "z_counting"], adj.loc["q0", "z_counting"])     # best WR vs WRs beats worst QB vs QBs

    def test_momentum_is_last_three_weeks_against_the_season(self):
        hot = wk_rows("p", "p", "QB", "TA", range(1, 5), passing_epa=0.0, attempts=30, fantasy_points=15) + \
              wk_rows("p", "p", "QB", "TA", range(5, 8), passing_epa=15.0, attempts=30, fantasy_points=15)
        pop = pop_of(hot, results(TA=0.5))
        season = (15.0 * 3) / (30 * 7)
        self.assertAlmostEqual(pop.loc["p", "momentum"], 0.5 - season)

    def test_comeback_pool_is_veterans_who_missed_most_of_last_year(self):
        now = qb("back", "TA", 0.3, 150) + qb("steady", "TB", 0.3, 150)
        prior = pd.DataFrame(wk_rows("back", "back", "QB", "TA", range(1, 5), attempts=30, fantasy_points=10) +
                             wk_rows("steady", "steady", "QB", "TB", range(1, 17), attempts=30, fantasy_points=10))
        pop = A.offense_population(pd.DataFrame(now), 7, results(TA=0.6, TB=0.6), prior_weekly=prior, comeback=True)
        self.assertEqual(list(pop.index), ["back"])
        self.assertAlmostEqual(pop.loc["back", "momentum"], 150 - 10)      # 150 points a game now vs 10 a game last year


class Defense(unittest.TestCase):
    def test_impact_points_use_the_documented_weights(self):
        rows = wk_rows("edge", "edge", "DE", "TA", range(1, 8), def_sacks=1, def_tackles_solo=3) + \
               wk_rows("lb", "lb", "LB", "TB", range(1, 8), def_tackles_solo=8, def_tackle_assists=4)
        pop = A.defense_population(pd.DataFrame(rows), 7, results(TA=0.6, TB=0.6))
        d = A.DEF_POINTS
        self.assertAlmostEqual(pop.loc["edge", "efficiency"], d["def_sacks"] + 3 * d["def_tackles_solo"])
        self.assertAlmostEqual(pop.loc["lb", "counting"], (8 * d["def_tackles_solo"] + 4 * d["def_tackle_assists"]) * 7)

    def test_a_sack_is_worth_far_more_than_a_tackle(self):
        d = A.DEF_POINTS
        self.assertGreater(d["def_sacks"], 5 * d["def_tackles_solo"])
        self.assertGreater(d["def_interceptions"], 5 * d["def_tackles_solo"])

    def test_offensive_players_are_not_defensive_candidates(self):
        rows = qb("q", "TA", 0.2, 100) + wk_rows("edge", "edge", "DE", "TA", range(1, 8), def_sacks=1)
        self.assertEqual(list(A.defense_population(pd.DataFrame(rows), 7, results(TA=0.6)).index), ["edge"])


class Coaches(unittest.TestCase):
    def test_results_and_coach_population(self):
        sched = pd.DataFrame({"game_type": "REG", "week": [1, 2, 3], "home_team": ["AAA", "BBB", "AAA"], "away_team": ["BBB", "CCC", "CCC"],
                              "home_score": [24, 10, 30], "away_score": [20, 17, 3], "home_coach": ["Ann", "Bo", "Ann"], "away_coach": ["Bo", "Cy", "Cy"]})
        res = A.team_results(sched, 3)
        self.assertEqual((res.loc["AAA", "wins"], res.loc["AAA", "losses"], res.loc["AAA", "coach"]), (2, 0, "Ann"))
        self.assertAlmostEqual(res.loc["AAA", "margin"], (4 + 27) / 2)
        net = pd.Series({"AAA": 0.2, "BBB": -0.05, "CCC": -0.1})
        prior = pd.DataFrame({"win_pct": [0.2, 0.5, 0.5]}, index=["AAA", "BBB", "CCC"])
        pop = A.coach_population(res, net, prior)
        self.assertAlmostEqual(pop.loc["AAA", "momentum"], 1.0 - 0.2)
        self.assertEqual(pop.sort_values("score").index[-1], "AAA")


class RaceOutput(unittest.TestCase):
    def setUp(self):
        rows = []
        for i in range(6):
            rows += qb(f"q{i}", f"T{i}", 0.30 - 0.05 * i, 150 - 10 * i)
        self.res = results(**{f"T{i}": 0.85 - 0.1 * i for i in range(6)})
        self.pop = pop_of(rows, self.res)

    def test_delta_is_current_minus_previous_week_and_new_entrants_start_at_zero(self):
        prev = self.pop.drop(index="q0")
        out = {c["id"]: c for c in A.race(self.pop, 7, prev_pop=prev, prev_week=6, top_n=6)}
        self.assertAlmostEqual(out["q0"]["prev_probability"], 0.0)
        self.assertAlmostEqual(out["q0"]["delta"], out["q0"]["probability"])
        self.assertAlmostEqual(out["q1"]["delta"], out["q1"]["probability"] - out["q1"]["prev_probability"])

    def test_cases_cite_strengths_and_weaknesses(self):
        top = A.race(self.pop, 7, top_n=6)
        leader, last = top[0], top[-1]
        self.assertTrue(any("Efficiency" in s for s in leader["case_for"]))
        self.assertTrue(any("Team success" in s for s in last["case_against"]))
        self.assertEqual(leader["benchmark"], None)

    def test_missed_games_show_up_as_a_case_against(self):
        rows = qb("a", "T0", 0.3, 150, weeks=range(2, 8)) + qb("b", "T1", 0.1, 100)
        pop = pop_of(rows, results(T0=0.7, T1=0.5))
        pop["team_games"] = 7
        top = A.race(pop, 7, top_n=2)
        a = next(c for c in top if c["id"] == "a")
        self.assertTrue(any("Missed 1 of his team's 7 games" in s for s in a["case_against"]))


if __name__ == "__main__":
    unittest.main()
