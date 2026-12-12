"""A player whose team is on bye this week scores 0 in Start/Sit."""

import unittest

from engine import data, decision, profile, tools, waivers


class ByeStartSitTests(unittest.TestCase):
    def test_bye_player_is_ruled_out_and_never_picked(self):
        bundle = waivers.load_bundle()
        slate = waivers.target_week(bundle["schedule"])
        byes = profile.bye_weeks(bundle["schedule"])
        bye_teams = {t for t, w in byes.items() if w == slate}
        if not bye_teams:
            self.skipTest("no team is on bye in this week's slate")
        # "Playing" means the team's next game comes with no idle week first. From Sunday to Tuesday the app's
        # week is one most teams already played, so a team whose bye is NEXT week (next game two weeks out) is
        # also out in Start/Sit (tools._bye_before_next_game). Excluding only `bye == slate` here once paired
        # the bye QB with another bye QB, both at 0, and the tie went to whichever was listed first.
        def idle(team):
            _, next_wk = data.next_opponent(bundle["schedule"], team)
            return next_wk is None or tools._bye_before_next_game(byes.get(team), slate, next_wk) is not None
        idle_teams = {t for t in set(bundle["schedule"]["home_team"]) | set(bundle["schedule"]["away_team"]) if idle(t)}
        pool, _ = waivers.cached_pool(None, bundle)
        qbs = pool[(pool["position"] == "QB") & pool["injury_status"].isna()]
        on_bye = qbs[qbs["recent_team"].isin(bye_teams)].sort_values("value", ascending=False)
        playing = qbs[~qbs["recent_team"].isin(idle_teams | bye_teams)].sort_values("value")
        if on_bye.empty or playing.empty:
            self.skipTest("no healthy QB on a bye team")
        res = tools.start_sit([on_bye.index[0], playing.index[len(playing) // 2]])
        byp = next(p for p in res["players"] if p["player_id"] == on_bye.index[0])
        self.assertTrue(byp["on_bye"])
        self.assertTrue(byp["outcomes"]["out"])
        self.assertEqual(byp["outcomes"]["reason"], "bye")
        self.assertEqual(byp["decision"]["rating"], 0.0)   # a bye must not read as a strong start
        self.assertEqual(byp["week"], slate)
        self.assertIsNone(byp["opponent"])
        self.assertNotEqual(res["decision"]["pick"], on_bye.index[0])
        self.assertEqual(byp["PROJ"], 0.0)                 # not his next game's number
        self.assertGreater(byp["next_game_proj"], 0)
        self.assertIn(res["decision"]["pick_name"], res["summary"] or "")


class NobodyPlaysIsNotAStart(unittest.TestCase):
    """When no one in the comparison plays (byes, Out, IR), the app must not say "Start X": every option scores 0."""

    @staticmethod
    def playing(pid, mean):
        import numpy as np
        s = np.full(decision.SAMPLES, float(mean))
        return {"player_id": pid, "player_display_name": pid,
                "outcomes": {"p10": mean, "p50": mean, "p90": mean, "mean": mean, "p_10plus": 0, "p_20plus": 0,
                             "_samples": s}}

    @staticmethod
    def out(pid):
        return {"player_id": pid, "player_display_name": pid, "outcomes": decision.ruled_out()}

    def test_verdict_names_no_starter_when_everyone_is_out(self):
        for mode in ("safe", "balanced", "upside"):
            self.assertIsNone(decision.verdict([self.out("a"), self.out("b")], mode), mode)

    def test_a_player_who_plays_beats_an_out_player_even_on_a_tie(self):
        for mode in ("safe", "balanced", "upside"):
            call = decision.verdict([self.out("bye"), self.playing("dud", 0.0)], mode)
            self.assertEqual(call["pick"], "dud", mode)
            self.assertTrue(all(pid == "dud" for pid in call["by_mode"].values()), mode)

    def test_start_sit_with_two_bye_players_recommends_neither(self):
        bundle = waivers.load_bundle()
        slate = waivers.target_week(bundle["schedule"])
        bye_teams = {t for t, w in profile.bye_weeks(bundle["schedule"]).items() if w == slate}
        pool, _ = waivers.cached_pool(None, bundle)
        qbs = pool[(pool["position"] == "QB") & pool["injury_status"].isna() & pool["recent_team"].isin(bye_teams)]
        if len(qbs) < 2:
            self.skipTest("fewer than two healthy QBs on bye this week")
        ids = list(qbs.sort_values("value", ascending=False).index[:2])
        res = tools.start_sit(ids)
        self.assertIsNone(res["decision"])
        self.assertFalse(any(p.get("recommended") for p in res["players"]))
        self.assertTrue(all(p["tier"] == "SIT" for p in res["players"]))
        self.assertTrue(all(p["confidence"] >= 90 for p in res["players"]))   # sitting a bye is not a coin flip
        self.assertNotIn("Start ", res["summary"] or "")
        self.assertIn("plays this week", res["summary"])


class SuggestionsSkipUnavailablePlayers(unittest.TestCase):
    """A player on a bye or ruled out is never one side of a "closest call": nobody weighs starting him."""

    def row(self, pid, pos, proj, starter, slot=None, **kw):
        return dict({"player_id": pid, "position": pos, "PROJ": proj, "is_starter": starter, "slot": slot or pos,
                     "player_display_name": pid}, **kw)

    def run_suggestions(self, roster):
        from unittest import mock
        seen = []

        def fake_start_sit(ids, **kw):
            seen.append(tuple(ids))
            return {"players": [
                {"player_id": pid, "PROJ": 10.0, "rank_value": 10.0, "recommended": i == 0}
                for i, pid in enumerate(ids)
            ]}
        with mock.patch.object(tools, "start_sit", side_effect=fake_start_sit):
            out = tools.start_sit_suggestions_from_roster(roster)
        return out, seen

    def test_a_starter_on_a_bye_is_not_compared_with_a_bench_player(self):
        roster = [self.row("cmc", "RB", 0.0, True, on_bye=True), self.row("sadiq", "RB", 9.0, False),
                  self.row("rb2", "RB", 12.0, True), self.row("rb3", "RB", 8.0, False)]
        out, seen = self.run_suggestions(roster)
        self.assertEqual(seen, [("rb2", "sadiq")])                  # the bye RB is on neither side
        self.assertFalse(any("cmc" in pair for pair in seen))

    def test_a_ruled_out_or_ir_player_is_never_suggested(self):
        roster = [self.row("a", "WR", 14.0, True), self.row("b", "WR", 15.0, False, injury_status="Out"),
                  self.row("c", "WR", 16.0, False, injury_status="IR"), self.row("d", "WR", 9.0, False)]
        _, seen = self.run_suggestions(roster)
        flat = {x for pair in seen for x in pair}
        self.assertFalse({"b", "c"} & flat)

    def test_bench_player_on_a_bye_is_not_offered_for_the_flex(self):
        roster = [self.row("a", "WR", 14.0, True), self.row("flex", "RB", 6.0, True, slot="FLEX"),
                  self.row("byewr", "WR", 20.0, False, on_bye=True), self.row("ok", "WR", 9.0, False)]
        _, seen = self.run_suggestions(roster)
        self.assertFalse(any("byewr" in pair for pair in seen))


class ScheduledMatchupTests(unittest.TestCase):
    def test_exact_week_uses_schedule_and_override_keeps_actual_opponent_separate(self):
        from unittest import mock

        import pandas as pd

        wk = pd.DataFrame([
            {"player_id": "a", "position": "RB"},
            {"player_id": "b", "position": "RB"},
        ])
        schedule = pd.DataFrame([
            {"home_team": "KC", "away_team": "DEN", "week": 7, "home_score": 20},
            {"home_team": "KC", "away_team": "BUF", "week": 8, "home_score": None},
        ])
        bundle = {"schedule": schedule, "season": 2026, "wk": wk}
        board = pd.DataFrame([
            {"recent_team": "KC", "player_display_name": "Scheduled", "injury_status": None},
            {"recent_team": None, "player_display_name": "Unsigned", "injury_status": None},
        ], index=["a", "b"])
        projected = pd.DataFrame([{
            "PROJ": 13.5, "matchup_tag": "Neutral", "matchup_factor": 1,
            "injury_factor": None, "injury_sample_n": None,
        }])
        with mock.patch.object(tools, "load_bundle", return_value=bundle), \
             mock.patch.object(tools, "_board_cache", return_value=lambda _: board), \
             mock.patch.object(tools.weather, "prefetch"), \
             mock.patch.object(tools.profile, "bye_weeks", return_value={}), \
             mock.patch.object(tools, "_weekly_consensus_inputs", return_value=({}, {})), \
             mock.patch.object(tools.context, "usage_trend", return_value=None), \
             mock.patch.object(tools.context, "game_context", return_value=None) as context, \
             mock.patch.object(tools, "_head_to_head", return_value=None), \
             mock.patch.object(tools, "_attach_decisions", return_value=None), \
             mock.patch.object(tools, "project_vs", return_value=projected):
            result = tools.start_sit(["a", "b"], week=7)
            hypothetical = tools.start_sit(["a", "b"], week=7, opponents={"a": "PHI"})
        context.assert_called_once_with(schedule, "KC", 7)
        real, missing = result["players"]
        scenario = hypothetical["players"][0]
        self.assertEqual((real["opponent"], real["actual_opponent"], real["week"]), ("DEN", "DEN", 7))
        self.assertEqual((scenario["opponent"], scenario["actual_opponent"]), ("PHI", "DEN"))
        self.assertTrue(scenario["hypothetical"])
        self.assertIn("error", missing)
        self.assertNotIn("PROJ", missing)
        self.assertFalse(real["recommended"])
        self.assertIsNone(real["tier"])


if __name__ == "__main__":
    unittest.main()
