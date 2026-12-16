"""Regression tests for the audit fixes in the core tools (Big Board / waivers availability, trade finder, start/sit)."""
import unittest

import numpy as np
import pandas as pd

from engine import pvs, waivers
from tests.test_pvs import _scored


class AvailabilityRankingTests(unittest.TestCase):
    def test_a_player_out_for_the_season_falls_to_the_bottom_of_the_ranking(self):
        # A star on a fully healthy board, then the same star with no games left to play: his past stats stay great
        # but the score has to know he cannot play.
        healthy = _scored()
        allp = healthy.copy()
        allp["availability"] = 1.0
        allp.loc["gibbs", "availability"] = 0.0
        out = pvs.reorder(pvs.add_pvs(allp.drop(columns=["PVS", "PVS_tier"])))
        self.assertGreater(healthy.loc["gibbs", "PVS"], 60)
        self.assertEqual(out.loc["gibbs", "PVS"], 0.0)
        self.assertEqual(out.index[-1], "gibbs")

    def test_a_half_available_player_keeps_half_the_score(self):
        allp = _scored().drop(columns=["PVS", "PVS_tier"])
        allp["availability"] = 1.0
        full = pvs.add_pvs(allp).loc["gibbs", "PVS"]
        allp.loc["gibbs", "availability"] = 0.5
        self.assertAlmostEqual(pvs.add_pvs(allp).loc["gibbs", "PVS"], full / 2, delta=0.1)

    def test_without_the_availability_column_scores_are_unchanged(self):
        allp = _scored().drop(columns=["PVS", "PVS_tier"])
        self.assertTrue(pvs.add_pvs(allp)["PVS"].equals(_scored()["PVS"]))

    def test_waiver_list_leaves_out_long_term_injured_players(self):
        avail = pd.DataFrame({"games": [8, 8, 8, 8, 1], "injury_status": ["IR", "PUP", np.nan, "Questionable", None]},
                             index=["ir", "pup", "healthy", "q", "oneGame"])
        self.assertEqual(list(waivers.rankable(avail).index), ["healthy", "q"])


if __name__ == "__main__":
    unittest.main()


class TradeFinderTests(unittest.TestCase):
    def helping_league(self):
        from tests.test_trade_finder_fair import P, SLOTS
        from engine import trade_engine as T
        mine = [P("mq", "QB", 20, 70), P("mrb", "RB", 9, 35), P("mw", "WR", 17, 62), P("mw2", "WR", 15, 55)]
        theirs = [P("tq", "QB", 19, 66), P("trb", "RB", 16, 60), P("trb2", "RB", 14, 50), P("tw", "WR", 9, 33)]
        rosters = {1: {"name": "Me", "players": mine, "record": {"text": "3-3", "pct": 0.5}},
                   2: {"name": "Them", "players": theirs, "record": {"text": "3-3", "pct": 0.5}}}
        T.annotate(rosters, SLOTS)
        return rosters, {"slots": SLOTS, "profile": "balanced", "teams": 12, "starters": 3, "week": None}

    def test_the_first_result_helps_both_sides_even_when_dead_even_swaps_exist(self):
        from engine import trade_engine as T
        rosters, ctx = self.helping_league()
        found = T.find_trades(rosters, 1, ctx, max_suggestions=10)
        self.assertTrue(any(f["kind"] == "fair" for f in found))          # the dead-even swaps are still offered
        top = found[0]
        self.assertEqual(top["kind"], "approved")
        b = top["analysis"]["quantitative_breakdown"]
        self.assertGreater(float(b["user_starting_delta_ppg"]), 0)
        self.assertGreater(float(b["opponent_starting_delta_ppg"]), 0)

    def test_an_approved_trade_that_hurts_a_lineup_keeps_its_failing_grade(self):
        from engine import trade_engine as T
        from tests.test_trade_finder_fair import league
        rosters, ctx = league()
        me, opp = rosters[1], rosters[2]
        a = T.assess([me["players"][1]], [opp["players"][2]], me, opp, ctx, full=True, fair=True)
        self.assertEqual(a["verdict"]["status"], "APPROVED")
        self.assertLess(float(a["quantitative_breakdown"]["opponent_starting_delta_ppg"]), 0)
        self.assertIn(a["verdict"]["fairness_grade"], ("D", "F"))

    def test_messages_never_claim_negative_starting_points(self):
        from engine import trade_engine as T
        from tests.test_trade_finder_fair import league
        rosters, ctx = league()
        me, opp = rosters[1], rosters[2]
        a = T.assess([me["players"][1]], [opp["players"][2]], me, opp, ctx, full=True, fair=True)
        for text in a["negotiation_scripts"].values():
            self.assertNotRegex(text, r"-\d+\.\d")
            self.assertNotIn("starting points for you", text)
        self.assertNotIn("They gain -", a["verdict"]["summary_reason"])

    def test_a_bye_that_has_already_passed_is_not_listed_as_a_risk(self):
        from engine import trade_engine as T
        from tests.test_trade_finder_fair import P, SLOTS
        mine = [dict(P(f"m{i}", "WR", 10, 40), bye=11) for i in range(5)]
        opp = {"name": "Them", "players": [P("t", "WR", 9, 38)], "record": {"text": "3-3", "pct": 0.5}}
        get = [P("g", "WR", 9, 38)]
        later = T._diagnostics({"players": mine}, opp, [mine[0]], get, [], [], [], [], 0.0, 0.0, [], [], "Unknown", 15)["user_roster_cons"]
        earlier = T._diagnostics({"players": mine}, opp, [mine[0]], get, [], [], [], [], 0.0, 0.0, [], [], "Unknown", 9)["user_roster_cons"]
        self.assertNotIn("bye", later)
        self.assertIn("week 11 bye", earlier)


class ClaimWeekTests(unittest.TestCase):
    SCHED = pd.DataFrame({"game_type": "REG", "week": [14, 14, 15, 15],
                          "gameday": ["2026-12-10", "2026-12-14", "2026-12-17", "2026-12-20"]})

    def at(self, y, m, d, h=12):
        import datetime as dt
        from zoneinfo import ZoneInfo
        return dt.datetime(y, m, d, h, tzinfo=ZoneInfo("America/New_York"))

    def test_monday_and_tuesday_look_at_the_week_the_next_claims_are_for(self):
        for day in (14, 15):                          # Mon Dec 14, Tue Dec 15
            self.assertEqual(waivers.target_week(self.SCHED, self.at(2026, 12, day)), 14)   # the rest of the app: still week 14
            self.assertEqual(waivers.claim_week(self.SCHED, self.at(2026, 12, day)), 15)

    def test_the_rest_of_the_week_matches_the_apps_wednesday_rule(self):
        for day, week in ((16, 15), (17, 15), (20, 15), (13, 14), (10, 14)):       # Wed, Thu, Sun, then the week before
            self.assertEqual(waivers.claim_week(self.SCHED, self.at(2026, 12, day)), week)
            self.assertEqual(waivers.claim_week(self.SCHED, self.at(2026, 12, day)), waivers.target_week(self.SCHED, self.at(2026, 12, day)))

    def test_monday_of_the_final_week_stays_on_the_last_week(self):
        self.assertEqual(waivers.claim_week(self.SCHED, self.at(2026, 12, 21)), 15)


class StartSitDetailTests(unittest.TestCase):
    def test_a_name_with_a_suffix_keeps_the_real_last_name(self):
        from engine import decision
        self.assertEqual(decision.last_name("Marvin Harrison Jr."), "Harrison")
        self.assertEqual(decision.last_name("Kenneth Walker III"), "Walker")
        self.assertEqual(decision.last_name("Josh Allen"), "Allen")

    def test_na_players_are_treated_as_unavailable_like_the_screens_do(self):
        from engine import decision
        for status in ("NA", "DNR", "Out", "IR"):
            self.assertIn(status, decision.WONT_PLAY)
        self.assertNotIn("Questionable", decision.WONT_PLAY)

    def test_home_and_away_come_from_the_schedule(self):
        from engine import tools
        sched = pd.DataFrame({"game_type": "REG", "week": [15, 15], "home_team": ["ATL", "DAL"], "away_team": ["IND", "PHI"]})
        self.assertIs(tools._is_home(sched, "ATL", 15), True)
        self.assertIs(tools._is_home(sched, "IND", 15), False)
        self.assertIsNone(tools._is_home(sched, "KC", 15))
        self.assertIsNone(tools._is_home(sched, "ATL", 16))

    def test_started_players_are_not_offered_in_start_sit_suggestions(self):
        import datetime as dt
        from unittest import mock
        from engine import tools
        past = (dt.datetime.now(dt.timezone.utc) - dt.timedelta(hours=2)).isoformat()
        future = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=40)).isoformat()
        base = {"position": "WR", "SCORE": 50, "PROJ": 10.0, "slot": None, "is_starter": False, "kickoff": future}
        roster = [dict(base, player_id="s", slot="WR", is_starter=True, PROJ=8.0),
                  dict(base, player_id="b_started", PROJ=14.0, kickoff=past),
                  dict(base, player_id="b_open", PROJ=12.0)]
        seen = {}

        def fake_start_sit(ids, **kw):
            seen["ids"] = ids
            raise RuntimeError("stop")
        with mock.patch.object(tools, "start_sit", side_effect=fake_start_sit):
            with self.assertRaises(RuntimeError):
                tools.start_sit_suggestions_from_roster(roster, limit=3)
        self.assertEqual(sorted(seen["ids"]), ["b_open", "s"])

    def test_the_swap_drawer_skips_started_players_and_shows_away_games_with_an_at_sign(self):
        import json
        import os
        import subprocess
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        code = (f'const S = require({json.dumps(os.path.join(root, "static/ss-team.js"))});'
                'const past = new Date(Date.now() - 3600e3).toISOString(), future = new Date(Date.now() + 3600e6).toISOString();'
                'const me = [{player_id:"s",slot:"FLEX",position:"WR",PROJ:8,is_starter:true,kickoff:future},'
                '{player_id:"gone",position:"RB",PROJ:12,is_starter:false,kickoff:past},'
                '{player_id:"ok",position:"RB",PROJ:11,is_starter:false,kickoff:future}];'
                'console.log(JSON.stringify([S.candidates(me,"s").map(c=>c.player.player_id), S.candidates([Object.assign({},me[0],{kickoff:past}),me[2]],"s").length]));')
        out = json.loads(subprocess.run(["node", "-e", code], capture_output=True, text=True, check=True).stdout)
        self.assertEqual(out, [["ok"], 0])


class RefreshClearsLiveCacheTests(unittest.TestCase):
    def test_refresh_roster_drops_that_users_cached_live_base(self):
        from unittest import mock
        from fastapi.testclient import TestClient
        import server
        server.app.dependency_overrides[server.require_user] = lambda: {"id": 7, "username": "t"}
        self.addCleanup(server.app.dependency_overrides.clear)
        server._LIVE_BASE_CACHE[(7, "sleeper", "L1", "1", None, "{}")] = (1e12, {"stale": True})
        server._LIVE_BASE_CACHE[(8, "sleeper", "L1", "1", None, "{}")] = (1e12, {"other": True})
        self.addCleanup(server._LIVE_BASE_CACHE.clear)
        with mock.patch.object(server.db, "get_active_team", return_value={"platform": "sleeper", "league_id": "L1", "roster_id": 1}), \
                mock.patch.object(server.tools, "my_team", return_value={"my_team": {"players": []}}), \
                mock.patch.object(server, "_effective_scoring", return_value=None), \
                mock.patch.object(server.sleeper_layer, "clear_league_caches"):
            self.assertEqual(TestClient(server.app).get("/api/myteam?refresh=1").status_code, 200)
        self.assertEqual([k[0] for k in server._LIVE_BASE_CACHE], [8])        # his is gone, someone else's is untouched


class SmallDataFixTests(unittest.TestCase):
    def test_low_budget_bid_tiers_are_not_three_copies_of_the_same_amount(self):
        st = {"is_faab": True, "faab_budget": 100, "faab_remaining": 3}
        tiers = waivers.bid_tiers(90, 1.0, st)
        amounts = [tuple(t["dollars"]) for t in tiers]
        self.assertEqual(len(amounts), len(set(amounts)))
        self.assertEqual(sum(t["recommended"] for t in tiers), 1)
        self.assertTrue(all(t["dollars"][1] <= 3 for t in tiers))
        full = waivers.bid_tiers(90, 1.0, {**st, "faab_remaining": 100})
        self.assertEqual([t["key"] for t in full], ["floor", "market", "aggressive"])
        self.assertFalse(any(t.get("capped") for t in full))

    def test_a_player_who_moved_teams_shows_his_current_team(self):
        from engine import board
        idx = pd.Index(["jones", "stay", "retired"], name="player_id")
        b = pd.DataFrame({"recent_team": ["ATL", "KC", "DAL"]}, index=idx)
        sched = pd.DataFrame({"home_team": ["IND", "KC"], "away_team": ["ATL", "DAL"]})
        bundle = {"schedule": sched, "live_team": {"jones": "IND", "stay": "KC", "retired": "XXX"}}
        self.assertEqual(list(board._current_team(b, bundle)), ["IND", "KC", "DAL"])      # an unknown team code never wins
        self.assertEqual(list(board._current_team(b, {"schedule": sched})), ["ATL", "KC", "DAL"])

    def test_the_waiver_run_says_how_often_it_repeats(self):
        import datetime as dt
        from zoneinfo import ZoneInfo
        now = dt.datetime(2026, 12, 14, 12, tzinfo=ZoneInfo("America/New_York"))
        league = {"settings": {"waiver_type": 2, "waiver_budget": 100, "waiver_day_of_week": 2}}
        self.assertEqual(waivers.league_status(league, [{"roster_id": 1, "settings": {}}], 1, now)["next_run_every_days"], 7)
        league["settings"] = {"waiver_type": 2, "daily_waivers": True}
        self.assertEqual(waivers.league_status(league, [{"roster_id": 1, "settings": {}}], 1, now)["next_run_every_days"], 1)

    def test_counts_read_k_and_m(self):
        import json
        import os
        import re
        import subprocess
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        src = open(os.path.join(root, "static/app.js")).read()
        fn = re.search(r"function wvCount\(n\) \{.*?\n\}\n", src, re.S).group(0)
        code = fn + "console.log(JSON.stringify([950, 1500, 4027, 9990, 15000, 4027000, 12400000].map(wvCount)));"
        out = json.loads(subprocess.run(["node", "-e", code], capture_output=True, text=True, check=True).stdout)
        self.assertEqual(out, ["950", "1.5k", "4k", "10k", "15k", "4M", "12M"])
