"""My League: the pure maths (standings and playoff line, clinch/eliminate proof, bracket, power rankings,
weekly recap, trade look-back and report cards) on small made-up leagues. No network."""
import os
import sys
import types
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from engine import my_league as ml  # noqa: E402


def team(rid, w, l, pf, t=0, pa=0):
    return {"roster_id": rid, "name": f"T{rid}", "avatar": None, "wins": w, "losses": l, "ties": t, "pf": pf, "pa": pa, "streak": None}


class StandingsTests(unittest.TestCase):
    def test_rank_by_record_then_points(self):
        rows, n = ml.build_standings([team(1, 5, 5, 900), team(2, 7, 3, 800), team(3, 5, 5, 1000)], 2, 14)
        self.assertEqual([r["roster_id"] for r in rows], [2, 3, 1])
        self.assertEqual(n, 2)

    def test_seed_by_points_ignores_record(self):
        rows, _ = ml.build_standings([team(1, 9, 1, 800), team(2, 1, 9, 1200)], 1, 14, seed_by_points=True)
        self.assertEqual(rows[0]["roster_id"], 2)

    def test_line_in_bubble_out(self):
        teams = [team(1, 9, 1, 1200), team(2, 6, 4, 1100), team(3, 5, 5, 1000), team(4, 5, 5, 900), team(5, 2, 8, 800)]
        rows, _ = ml.build_standings(teams, 2, 14)
        by = {r["roster_id"]: r["status"] for r in rows}
        self.assertEqual(by[1], "in")        # three wins clear of the first team out
        self.assertEqual(by[2], "bubble")     # inside the line but only one game clear
        self.assertEqual(by[3], "bubble")     # one game behind the line
        self.assertEqual(by[5], "out")
        self.assertEqual({r["roster_id"]: r["games_back"] for r in rows}[5], 4.0)

    def test_no_playoff_count_leaves_line_off(self):
        rows, n = ml.build_standings([team(1, 1, 0, 10)], None, 14)
        self.assertIsNone(n)
        self.assertIsNone(rows[0]["status"])

    def test_ties_count_half(self):
        rows, _ = ml.build_standings([team(1, 5, 4, 900, t=1), team(2, 5, 5, 1000)], 1, 14)
        self.assertEqual(rows[0]["roster_id"], 1)


class ClinchTests(unittest.TestCase):
    def flags(self, teams, n, reg=14):
        rows, _ = ml.build_standings(teams, n, reg)
        return {r["roster_id"]: r["clinch"] for r in rows}

    def test_clinched_only_when_proven(self):
        # 14 game season, 12 played. Team 1 has 11 wins; the best chaser (team 2) can reach at most 7+2=9 < 11.
        teams = [team(1, 11, 1, 1500), team(2, 7, 5, 1000), team(3, 6, 6, 900), team(4, 3, 9, 800)]
        f = self.flags(teams, 2)
        self.assertEqual(f[1], "clinched")
        self.assertIsNone(f[2])   # two chasers could still catch team 2

    def test_not_clinched_when_enough_chasers_can_tie(self):
        teams = [team(1, 8, 4, 1500), team(2, 8, 4, 1400), team(3, 7, 5, 1300), team(4, 7, 5, 1200)]
        f = self.flags(teams, 2)
        self.assertTrue(all(v is None for v in f.values()))

    def test_eliminated_needs_n_teams_strictly_ahead_of_max(self):
        # team 4 can reach 3+2=5 wins; teams 1 and 2 already have 9 and 8
        teams = [team(1, 9, 3, 1500), team(2, 8, 4, 1400), team(3, 6, 6, 1300), team(4, 3, 9, 1000)]
        f = self.flags(teams, 2)
        self.assertEqual(f[4], "eliminated")
        self.assertIsNone(f[3])   # could reach 8 and tie team 2: a tiebreak, not proof

    def test_equal_max_wins_is_not_elimination(self):
        teams = [team(1, 8, 4, 1500), team(2, 8, 4, 1400), team(3, 6, 6, 1300)]
        # team 3 can reach exactly 8 = the others' current wins: not proven out
        self.assertIsNone(self.flags(teams, 2)[3])

    def test_everyone_in_when_playoffs_cover_the_league(self):
        f = self.flags([team(1, 1, 1, 10), team(2, 1, 1, 9)], 2)
        self.assertEqual(set(f.values()), {"clinched"})

    def test_final_standings_decide_it(self):
        teams = [team(1, 10, 4, 1500), team(2, 9, 5, 1400), team(3, 4, 10, 1000)]
        f = self.flags(teams, 2)
        self.assertEqual((f[1], f[2], f[3]), ("clinched", "clinched", "eliminated"))

    def test_unknown_games_left_gives_no_badge(self):
        rows, _ = ml.build_standings([team(1, 5, 0, 10), team(2, 0, 5, 1)], 1, None)
        self.assertIsNone(rows[0]["clinch"])


class BracketTests(unittest.TestCase):
    def test_seed_order(self):
        self.assertEqual(ml.seed_order(8), [1, 8, 4, 5, 2, 7, 3, 6])

    def test_six_teams_give_top_two_byes(self):
        rounds = ml.build_bracket(6)
        first = rounds[0]
        byes = [m["a"]["seed"] for m in first if m["b"] is None]
        self.assertEqual(sorted(byes), [1, 2])
        self.assertEqual(len(rounds), 3)
        self.assertEqual(rounds[1][0]["a"], {"seed": 1, "bye": True})
        self.assertEqual(rounds[1][0]["b"], {"winner_of": [0, 1]})

    def test_four_teams_no_byes(self):
        rounds = ml.build_bracket(4)
        self.assertEqual([len(r) for r in rounds], [2, 1])
        self.assertTrue(all(m["b"] is not None for m in rounds[0]))

    def test_tiny(self):
        self.assertEqual(ml.build_bracket(0), [])
        self.assertEqual(ml.build_bracket(1), [])


def entry(rid, mid, pts, starters, players_points):
    return {"roster_id": rid, "matchup_id": mid, "points": pts, "starters": starters, "players": list(players_points), "players_points": players_points}


WEEK1 = [entry(1, 1, 100, ["a1", "a2"], {"a1": 60, "a2": 40, "a3": 0}),
         entry(2, 1, 90, ["b1", "b2"], {"b1": 50, "b2": 40, "b3": 0}),
         entry(3, 2, 130, ["c1", "c2"], {"c1": 70, "c2": 60, "c3": 5}),
         entry(4, 2, 70, ["d1", "d2"], {"d1": 10, "d2": 5, "d3": 55})]
WEEK2 = [entry(1, 1, 80, ["a1", "a2"], {"a1": 40, "a2": 40}),
         entry(2, 1, 100, ["b1", "b2"], {"b1": 55, "b2": 45}),
         entry(3, 2, 90, ["c1", "c2"], {"c1": 40, "c2": 50}),
         entry(4, 2, 60, ["d1", "d2"], {"d1": 30, "d2": 30})]


class ResultsTests(unittest.TestCase):
    def test_week_results(self):
        r = ml.week_results(WEEK1)
        self.assertEqual((r[1]["result"], r[2]["result"]), ("W", "L"))
        self.assertEqual(r[3]["pa"], 70)

    def test_unscored_week_is_empty(self):
        self.assertEqual(ml.week_results([entry(1, 1, 0, [], {}), entry(2, 1, 0, [], {})]), {})

    def test_records_streak_and_form(self):
        rec = ml.records_through({1: WEEK1, 2: WEEK2}, 2)
        self.assertEqual((rec[1]["wins"], rec[1]["losses"]), (1, 1))
        self.assertEqual(rec[2]["streak"], "1W")
        self.assertEqual(rec[3]["streak"], "2W")
        self.assertEqual(rec[3]["form"], "WW")
        self.assertEqual(rec[3]["pf"], 220)
        self.assertEqual(ml.records_through({1: WEEK1, 2: WEEK2}, 1)[2]["losses"], 1)


class PowerTests(unittest.TestCase):
    def test_weights_and_rank(self):
        out = ml.power_scores([{"roster_id": 1, "strength": 100, "pf_pg": 120, "pct": 1.0},
                               {"roster_id": 2, "strength": 80, "pf_pg": 100, "pct": 0.0}])
        self.assertEqual(out[1]["rank"], 1)
        self.assertEqual(out[1]["score"], 100.0)
        self.assertEqual(out[2]["score"], 0.0)

    def test_roster_can_beat_record(self):
        out = ml.power_scores([{"roster_id": 1, "strength": 200, "pf_pg": 100, "pct": 0.4},
                               {"roster_id": 2, "strength": 100, "pf_pg": 100, "pct": 0.6},
                               {"roster_id": 3, "strength": 150, "pf_pg": 100, "pct": 0.5}])
        self.assertEqual(out[1]["rank"], 1)

    def test_all_equal_is_stable(self):
        out = ml.power_scores([{"roster_id": 1, "strength": 5, "pf_pg": 5, "pct": 0.5}, {"roster_id": 2, "strength": 5, "pf_pg": 5, "pct": 0.5}])
        self.assertEqual({v["score"] for v in out.values()}, {50.0})


class GroupTests(unittest.TestCase):
    def test_strong_and_weak(self):
        mk = lambda qb, rb: [{"position": "QB", "value": qb}, {"position": "RB", "value": rb}]  # noqa: E731
        lg = [mk(20, 5), mk(10, 15)]
        g = ml.position_groups(lg[0], lg, ["QB", "RB"])
        self.assertEqual((g["QB"]["label"], g["RB"]["label"]), ("strong", "weak"))
        self.assertEqual(g["QB"]["avg"], 15.0)
        self.assertEqual(g["WR"]["label"], None)   # nobody has a WR: nothing to compare


POS = {"a1": "QB", "a2": "RB", "a3": "RB", "b1": "QB", "b2": "RB", "b3": "RB", "c1": "QB", "c2": "RB", "c3": "RB", "d1": "QB", "d2": "RB", "d3": "RB"}


class RecapTests(unittest.TestCase):
    def recap(self, txs=None):
        return ml.weekly_recap(1, WEEK1, txs, lambda r: f"T{r}", POS, ["QB", "RB"], lambda p: p.upper())

    def test_headline_picks(self):
        r = self.recap()
        self.assertEqual(r["top_score"], {"team": "T3", "pts": 130})
        self.assertEqual(r["low_score"], {"team": "T4", "pts": 70})
        self.assertEqual(r["blowout"]["margin"], 60)
        self.assertEqual(r["closest"]["margin"], 10)
        self.assertEqual((r["closest"]["winner_name"], r["closest"]["loser_name"]), ("T1", "T2"))

    def test_lineup_decisions_use_real_starters_vs_best(self):
        r = self.recap()
        # T4 started d1 (10) and d2 (5) while d3 scored 55: best QB 10 + RB 55 = 65, started 15, so 50 left
        self.assertEqual(r["worst_lineup"]["team"], "T4")
        self.assertEqual(r["worst_lineup"]["left"], 50.0)
        self.assertEqual(r["worst_lineup"]["top_bench"], {"name": "D3", "pts": 55.0})
        self.assertTrue(r["best_lineup"]["perfect"])
        self.assertEqual(r["best_lineup"]["left"], 0.0)

    def test_pickups_only_those_who_scored_on_the_adding_team(self):
        txs = [{"type": "waiver", "status": "complete", "adds": {"d3": 4}, "settings": {"waiver_bid": 7}},
               {"type": "free_agent", "status": "complete", "adds": {"a3": 1}},
               {"type": "trade", "status": "complete", "adds": {"b1": 1}},
               {"type": "waiver", "status": "failed", "adds": {"c3": 3}}]
        p = self.recap(txs)["pickups"]
        self.assertEqual([x["name"] for x in p], ["D3"])
        self.assertEqual((p[0]["pts"], p[0]["started"], p[0]["bid"]), (55.0, False, 7))

    def test_unscored_week_has_no_recap(self):
        self.assertIsNone(ml.weekly_recap(1, [entry(1, 1, 0, [], {}), entry(2, 1, 0, [], {})], [], lambda r: "x", {}, [], str))


def trade(week, a_gets, b_gets, picks=False):
    side = lambda rid, gets, gives: {"roster_id": rid, "team": f"T{rid}",  # noqa: E731
                                     "receives": [{"kind": "player", "player_id": p, "name": p.upper()} for p in gets],
                                     "gives": [{"kind": "player", "player_id": p, "name": p.upper()} for p in gives]}
    s = [side(1, a_gets, b_gets), side(2, b_gets, a_gets)]
    if picks:
        s[0]["receives"].append({"kind": "pick", "name": "2027 round 1 pick"})
        s[1]["gives"].append({"kind": "pick", "name": "2027 round 1 pick"})
    return {"id": f"tr{week}{a_gets}", "week": week, "at": 1, "sides": s}


def wk(rid_players, pts, starters=()):
    return {"roster_id": rid_players[0], "players": list(rid_players[1]), "players_points": pts, "starters": list(starters)}


class HindsightTests(unittest.TestCase):
    def setUp(self):
        # trade in week 2: team 1 gets "x" (QB), team 2 gets "y" (RB). Weeks 2 and 3 scored.
        self.weeks = {
            2: [wk((1, ["x", "k1"]), {"x": 30, "k1": 5}, ["x"]), wk((2, ["y", "k2"]), {"y": 10, "k2": 5}, ["y"])],
            3: [wk((1, ["x", "k1"]), {"x": 20, "k1": 5}, []), wk((2, ["y", "k2"]), {"y": 12, "k2": 5}, ["y"])],
        }
        self.val = {"x": 20.0, "y": 10.0}.get

    def test_points_since_trade_and_shares(self):
        h = ml.trade_hindsight(trade(2, ["x"], ["y"]), self.weeks, 3, self.val, 4)
        a, b = h["sides"]
        self.assertEqual((a["points_in"], a["points_out"], a["net_points"]), (50.0, 22.0, 28.0))
        self.assertEqual((a["got"][0]["started"], a["got"][0]["weeks"]), (30.0, 2))   # benched in week 3
        self.assertEqual((a["ros_in"], a["ros_out"], a["net_ros"]), (80.0, 40.0, 40.0))
        self.assertEqual((b["points_in"], b["net_points"]), (22.0, -28.0))
        # side A got (50+80) of (130+62) moved
        self.assertAlmostEqual(a["share"], 130 / 192, places=3)
        self.assertAlmostEqual(a["share"] + b["share"], 1.0, places=2)
        self.assertEqual((a["verdict"], b["verdict"]), ("won", "lost"))
        self.assertIn(a["grade"], ("A", "A+", "A-"))
        self.assertIn(b["grade"], ("D", "F", "C-"))

    def test_only_weeks_from_the_trade_on(self):
        weeks = {**self.weeks, 1: [wk((1, ["x"]), {"x": 99}, ["x"]), wk((2, ["y"]), {"y": 99}, [])]}
        h = ml.trade_hindsight(trade(2, ["x"], ["y"]), weeks, 3, self.val, 0)
        self.assertEqual(h["sides"][0]["points_in"], 50.0)

    def test_player_not_on_roster_that_week_scores_nothing(self):
        weeks = {2: [wk((1, ["k1"]), {"k1": 5}), wk((2, ["y"]), {"y": 10}, ["y"])]}
        h = ml.trade_hindsight(trade(2, ["x"], ["y"]), weeks, 2, self.val, 0)
        self.assertEqual(h["sides"][0]["points_in"], 0.0)

    def test_picks_flagged_and_unpriced_counted(self):
        h = ml.trade_hindsight(trade(2, ["x"], ["zz"], picks=True), self.weeks, 3, self.val, 2)
        self.assertTrue(h["has_picks"])
        self.assertEqual(h["sides"][0]["unpriced"], 1)

    def test_nothing_to_grade(self):
        h = ml.trade_hindsight(trade(2, ["x"], ["y"]), {}, 2, lambda p: None, 0)
        self.assertIsNone(h["sides"][0]["grade"])
        self.assertIsNone(h["sides"][0]["verdict"])

    def test_espn_trade_without_week_is_skipped(self):
        self.assertIsNone(ml.trade_hindsight({"id": "e", "week": None, "sides": []}, {}, 3, self.val, 1))

    def test_report_cards(self):
        h1 = ml.trade_hindsight(trade(2, ["x"], ["y"]), self.weeks, 3, self.val, 4)
        h2 = ml.trade_hindsight(trade(2, ["x"], ["y"]), self.weeks, 3, self.val, 4)
        cards = ml.report_cards([h1, h2], lambda r: f"T{r}")
        self.assertEqual([c["roster_id"] for c in cards], [1, 2])
        self.assertEqual((cards[0]["trades"], cards[0]["won"], cards[0]["lost"]), (2, 2, 0))
        self.assertEqual(cards[0]["net_points"], 56.0)
        self.assertEqual(cards[1]["net_points"], -56.0)
        self.assertLess(ml.grade_points(cards[1]["grade"]), ml.grade_points(cards[0]["grade"]))


class GradeTests(unittest.TestCase):
    def test_even_is_middle_of_the_scale(self):
        self.assertEqual(ml.grade_from_share(0.5), "B-")
        self.assertEqual(ml.grade_from_share(0.9), "A+")
        self.assertEqual(ml.grade_from_share(0.1), "F")
        self.assertIsNone(ml.grade_from_share(None))

    def test_quick_trade_grade_uses_package_values(self):
        vals = {"a": 60.0, "b": 20.0, "c": 5.0}
        g, share = ml.quick_trade_grade([{"kind": "player", "player_id": "a"}], [{"kind": "player", "player_id": "b"}, {"kind": "pick"}], vals.get)
        self.assertGreater(share, 0.7)
        self.assertEqual(g, "A+")
        self.assertEqual(ml.quick_trade_grade([{"kind": "player", "player_id": "zz"}], [], vals.get), (None, None))

    def test_quick_add_grade(self):
        self.assertEqual(ml.quick_add_grade(35, None), "A+")
        self.assertEqual(ml.quick_add_grade(10, 40), "F")
        self.assertIsNone(ml.quick_add_grade(None, 3))


class EspnRowTests(unittest.TestCase):
    def test_team_row_defaults(self):
        t = types.SimpleNamespace(team_id=3, team_name=" Hawks ", wins=4, losses=2, ties=0, points_for=512.34, points_against=480.0, streak_type="WIN", streak_length=3, logo_url="")
        r = ml.espn_team_row(t)
        self.assertEqual((r["roster_id"], r["name"], r["wins"], r["pf"], r["streak"]), (3, "Hawks", 4, 512.34, "3W"))
        self.assertIsNone(r["avatar"])
        bare = ml.espn_team_row(types.SimpleNamespace(team_id=1))
        self.assertEqual((bare["wins"], bare["streak"]), (0, None))


if __name__ == "__main__":
    unittest.main()
