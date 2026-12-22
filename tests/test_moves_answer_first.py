"""Waivers and Trade open on one plain answer: which move, why, and whether to take a trade (static/moves.js and its engine data)."""
import json
import os
import subprocess
import unittest
from types import SimpleNamespace as NS
from unittest import mock

import pandas as pd

from engine import tools
from engine import waivers as w

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


def run_js(body):
    code = f'const M = require({json.dumps(os.path.join(ROOT, "static/moves.js"))}); console.log(JSON.stringify((() => {{ {body} }})()));'
    return json.loads(subprocess.run(["node", "-e", code], capture_output=True, text=True, check=True).stdout)


def P(pid, pos, value, **kw):
    return {"player_id": pid, "name": pid, "position": pos, "value": value, "team": pid, "injury_status": None, "week0": 7, **kw}


class TradeCall(unittest.TestCase):
    def call(self, **t):
        return run_js(f"return M.tradeCall({json.dumps(t)});")

    def test_an_offer_far_in_your_favor_is_accepted_even_though_the_engine_would_veto_proposing_it(self):
        self.assertEqual(self.call(my="+2.8", fairness=54, net=2.8, status="VETOED")["word"], "Accept")

    def test_every_kind_of_trade_gets_the_answer_that_helps_you(self):
        cases = [
            (dict(my="+1.0", fairness=100, net=1, status="APPROVED"), "accept"),
            (dict(my="+1.0", fairness=112, net=1, status="APPROVED"), "accept"),
            (dict(my="+1.0", fairness=120, net=1, status="VETOED"), "counter"),
            (dict(my="-2.0", fairness=100, net=-2, status="VETOED"), "decline"),
            (dict(my="-2.0", fairness=130, net=-4, status="VETOED"), "decline"),
            (dict(my="-0.8", fairness=80, net=1, status="VETOED"), "counter"),
            (dict(my="-0.8", fairness=80, net=-6, status="VETOED"), "decline"),
            (dict(my="+0.0", fairness=100, net=0, status="APPROVED"), "even"),
            (dict(my="+0.0", fairness=120, net=0, status="VETOED"), "decline"),
            (dict(my="+0.0", fairness=85, net=0, status="VETOED"), "accept"),
            (dict(my="+0.0", fairness=85, net=-5, status="VETOED"), "even"),
            (dict(my="+2.0", fairness=90, net=2, status="VETOED", rosterOk=False), "counter"),
        ]
        for t, key in cases:
            with self.subTest(t=t):
                self.assertEqual(self.call(**t)["key"], key)

    def test_a_trade_you_would_send_uses_sending_words(self):
        self.assertEqual(self.call(my="+1.6", fairness=100, net=1, status="APPROVED", sending=True)["word"], "Send it")
        self.assertEqual(self.call(my="-1.6", fairness=100, net=-1, status="APPROVED", sending=True)["word"], "Skip it")

    def test_who_gains_is_one_sentence(self):
        self.assertEqual(run_js('return [M.gainSentence("+2.8", "-3.2", "Blitz"), M.gainSentence("+0.0", "+0.0", ""), M.gainSentence("-1.0", "+1.4", "")];'),
                         ["You gain 2.8 pts/wk. Blitz loses 3.2.", "Your starting lineup doesn't change. Their lineup doesn't change.", "You lose 1.0 pts/wk. They gain 1.4."])

    def test_a_counter_that_costs_you_points_is_never_suggested(self):
        out = run_js("""const c = (s) => ({ key: s.k }), o = (id, k, g) => ({ id, k, kind: "fair", my_gain: g });
          return [M.pickCounter([o(1, "decline", -1), o(2, "even", 0), o(3, "accept", 1)], c).id, M.pickCounter([o(1, "decline", -1)], c), M.pickCounter([], c)];""")
        self.assertEqual(out, [3, None, None])

    def test_offers_that_help_you_come_before_swaps_that_change_nothing(self):
        out = run_js("""return M.rankOffers([{ id: 1, kind: "fair", my_gain: 0 }, { id: 2, kind: "fair", my_gain: 1.2 }, { id: 3, kind: "approved", my_gain: 0.6 }]).map((s) => s.id);""")
        self.assertEqual(out, [3, 2, 1])


class TypingAPlayer(unittest.TestCase):
    def test_any_part_of_the_name_finds_him_and_punctuation_is_optional(self):
        pool = json.dumps([{"player_display_name": n} for n in ("Justin Jefferson", "Ja'Marr Chase", "Amon-Ra St. Brown", "Chase Brown", "T.J. Hockenson")])
        out = run_js(f"const p = {pool}; return ['jeff', 'jamarr', 'st brown', 'chase', 'tj', 'zzz', ''].map((q) => M.findPlayers(p, q).map((x) => x.player_display_name));")
        self.assertEqual(out, [["Justin Jefferson"], ["Ja'Marr Chase"], ["Amon-Ra St. Brown"], ["Chase Brown", "Ja'Marr Chase"], ["T.J. Hockenson"], [], []])


class WaiverReasons(unittest.TestCase):
    MOVE = {"player_id": "a", "name": "A", "position": "WR", "gain_ros": 1.2, "gain_next3": 1.0, "drop": {"player_id": "d", "name": "D"}, "need_reasons": [],
            "snap_pct": 64, "target_share": 26, "schedule": {"grade": "C", "opponents": [{"opponent": "DAL"}, {"opponent": "WAS"}]},
            "role": {"starts": True, "slot": "FLEX", "weeks": [16, 17], "replaces": {"player_id": "h", "name": "Henry", "ros": 13.8}}}

    def test_reasons_come_only_from_what_the_engine_sent(self):
        self.assertEqual(run_js(f"return M.moveReasons({json.dumps(self.MOVE)});"),
                         ["Starts at flex. Henry (13.8 pts/wk) goes to your bench.", "64% of snaps last game, 26% of his team's targets.",
                          "Next up: DAL and WAS. Average matchups for a WR."])
        self.assertEqual(run_js('return M.moveReasons({ position: "RB", need_reasons: [] });'), [])

    def test_a_fill_in_is_sold_on_the_weeks_he_plays(self):
        s = {**self.MOVE, "gain_ros": 0, "gain_next3": 0.9, "role": {"starts": False, "weeks": [17], "replaces": None}}
        out = run_js(f"const s = {json.dumps(s)}; return [M.moveGain(s), M.moveReasons(s)[0]];")
        self.assertEqual(out, [{"value": 0.9, "when": "pts/wk, next 3 weeks"}, "Fill-in: he starts for you in week 17."])

    def test_backups_already_recommended_are_not_listed_twice(self):
        d = {"smart_match": [{"player_id": "b1"}], "handcuffs": [{"backup_id": b, "yours": y, "available": a} for b, y, a in
                                                                  (("b1", True, True), ("b2", True, True), ("b3", False, True), ("b4", True, False))]}
        self.assertEqual(run_js(f"return M.insurance({json.dumps(d)}).map((c) => c.backup_id);"), ["b2"])


class WaiverEngine(unittest.TestCase):
    def test_moves_are_worth_the_points_they_add_by_season_end(self):
        self.assertEqual(w.season_points(1.0, 2.0, 7), round(2.0 * 3 + 1.0 * 8, 1))
        self.assertEqual(w.season_points(1.0, 2.0, 16), 4.0)             # only two weeks left
        self.assertGreater(w.season_points(1.0, 1.0, 7), w.season_points(0.0, 3.0, 7))   # a season upgrade beats a short fill-in

    def test_role_names_the_starter_who_loses_his_spot(self):
        roster = [P("r1", "RB", 14), P("w1", "WR", 12), P("w2", "WR", 9)]
        role = w.lineup_role(P("new", "WR", 13), roster, roster[2], ["RB", "WR"], {}, 7)
        self.assertEqual((role["starts"], role["slot"], role["replaces"]["player_id"], role["weeks"]), (True, "WR", "w1", [7, 8, 9]))

    def test_role_of_a_bye_week_fill_in(self):
        roster = [P("w1", "WR", 12), P("w2", "WR", 2)]
        role = w.lineup_role(P("new", "WR", 9), roster, roster[1], ["WR"], {"w1": 8}, 7)
        self.assertEqual((role["starts"], role["replaces"], role["weeks"]), (False, None, [8]))

    def test_closest_call_when_nothing_helps(self):
        free = pd.DataFrame({"player_display_name": ["Fa", "Fb"], "position": ["WR", "RB"], "recent_team": ["A", "B"], "value": [11.0, 5.0]}, index=["fa", "fb"])
        c = w.closest_call(free, [P("r1", "RB", 14), P("w1", "WR", 12)], ["RB", "WR"])
        self.assertEqual((c["player_id"], c["gap"], c["starter"]["player_id"]), ("fa", 1.0, "w1"))
        self.assertIsNone(w.closest_call(free, [P("w1", "WR", 10)], ["WR"]))      # he projects higher: "nothing beats your starters" would be false

    def test_backups_to_your_own_backs_are_marked_and_come_first(self):
        pool = pd.DataFrame({"player_display_name": list("abcd"), "value": [20.0, 5.0, 10.0, 4.0], "snap_pct": [None] * 4,
                             "injury_status": [None] * 4}, index=list("abcd"))
        out = w.handcuff_index({"T1": {"RB": ["a", "b"]}, "T2": {"RB": ["c", "d"]}}, pool, {"a", "c"}, limit=1, mine={"c"})
        self.assertEqual([(c["backup_id"], c["yours"], c["available"]) for c in out], [("d", True, True)])


class LeagueNamesAndEspn(unittest.TestCase):
    def test_teams_list_their_players_so_typing_a_name_finds_the_team(self):
        people = {"1": {"position": "WR", "player_display_name": "One", "recent_team": "AAA", "headshot_url": None},
                  "2": {"position": "K", "player_display_name": "Kicker", "recent_team": "AAA", "headshot_url": None}}
        with mock.patch.multiple(tools.sleeper, league_snapshot=mock.Mock(return_value={"teams": [{"roster_id": 4, "team_name": "T"}]}),
                                 id_crosswalk=mock.Mock(return_value={"1": "g1", "2": "g2"}), raw_roster_players=mock.Mock(return_value={4: ["1", "2", "9"]}),
                                 resolve_unscored_player=mock.Mock(side_effect=people.get)):
            self.assertEqual([p["player_id"] for p in tools.league_team_list("L")[0]["players"]], ["g1"])
        with mock.patch.multiple(tools.sleeper, league_snapshot=mock.Mock(return_value={"teams": [{"roster_id": 4, "team_name": "T"}]}),
                                 id_crosswalk=mock.Mock(side_effect=OSError("down"))):
            self.assertEqual(tools.league_team_list("L")[0]["players"], [])        # no names is fine: the page still has the rosters

    def test_espn_teams_list_their_players_too(self):
        roster = [NS(playerId=101, name="One", position="WR", proTeam="AAA"), NS(playerId=102, name="Kicker", position="K", proTeam="AAA"),
                  NS(playerId=999, name="Unknown", position="RB", proTeam="AAA")]
        league = NS(teams=[NS(team_id=7, team_name="T", logo_url="", roster=roster)])
        with mock.patch.multiple("engine.espn", resolve_year=mock.Mock(return_value=2026), get_league=mock.Mock(return_value=league), id_crosswalk=mock.Mock(return_value={"101": "g1", "102": "g2"})):
            out = tools.league_team_list_espn("55")
        self.assertEqual([(p["player_id"], p["player_display_name"]) for p in out[0]["players"]], [("g1", "One")])

    def test_an_espn_trade_gets_the_full_verdict(self):
        import server
        from fastapi.testclient import TestClient
        user = {"id": 1, "username": "t"}
        active = {"platform": "espn", "league_id": "55", "roster_id": 2}
        value = {"side_a": {"players": [], "total_value": 1}, "side_b": {"players": [], "total_value": 1}}
        for dep in (server.current_user, server.require_user):
            server.app.dependency_overrides[dep] = lambda: user
        self.addCleanup(server.app.dependency_overrides.clear)
        with mock.patch.multiple(server.db, get_active_team=mock.Mock(return_value=active), get_espn_secrets=mock.Mock(return_value=("s2", "sw"))), \
                mock.patch.object(server, "_effective_scoring", return_value=None), \
                mock.patch.multiple(server.tools, trade_analyzer=mock.Mock(return_value=value), evaluate_trade_espn=mock.Mock(return_value={"verdict": {}})):
            r = TestClient(server.app).post("/api/trade", json={"side_a": ["a"], "side_b": ["b"], "opponent_roster_id": 3})
            self.assertEqual(r.status_code, 200)
            self.assertEqual(r.json()["evaluation"], {"verdict": {}})
            self.assertEqual(server.tools.evaluate_trade_espn.call_args.args, ("55", 2, 3, ["a"], ["b"]))


class Wiring(unittest.TestCase):
    def test_trade_opens_on_the_checker_and_links_still_reach_their_tool(self):
        app = read("static/app.js")
        fn = app[app.index("function openTradeTools()"):app.index("async function loadTradeAnalyzer(")]
        self.assertIn('tradeHub.pendingAlert != null ? "activity" : state.tradeTool || "builder"', fn)
        self.assertEqual(app.count('state.tradeTool = "finder";'), 2)           # "Find a trade" and "Shop in trades" on the player card

    def test_the_new_file_ships_with_the_page_and_the_offline_shell(self):
        html = read("static/index.html")
        self.assertLess(html.index("/moves.js"), html.index("/app.js"))
        self.assertIn('"/moves.js"', read("static/sw.js"))
        for gone in ("wv-pages", "wv-prev", "datalist"):
            self.assertNotIn(gone, html)



class TradeDeadline(unittest.TestCase):
    def _sleeper(self, value, week):
        from engine import sleeper, tools
        with mock.patch.object(sleeper, "get_league", return_value={"settings": {"trade_deadline": value}}):
            return tools.trade_deadline("1", week=week)

    def test_sleeper_deadline_is_passed_only_after_its_week(self):
        self.assertEqual(self._sleeper(11, 11), {"label": "Week 11", "passed": False})
        self.assertEqual(self._sleeper(11, 12), {"label": "Week 11", "passed": True})
        for none in (99, 0, None):
            self.assertIsNone(self._sleeper(none, 15))

    def test_espn_deadline_is_a_timestamp(self):
        from types import SimpleNamespace as NS
        from engine import espn, tools
        ms = 1764781200000
        for now, passed in ((ms / 1000 - 60, False), (ms / 1000 + 60, True)):
            with mock.patch.object(espn, "get_league", return_value=NS(settings=NS(trade_deadline=ms))):
                self.assertEqual(tools.trade_deadline("1", "espn", now=now)["passed"], passed)

    def test_a_failed_lookup_never_blocks_the_page(self):
        from engine import sleeper, tools
        with mock.patch.object(sleeper, "get_league", side_effect=RuntimeError("down")):
            self.assertIsNone(tools.trade_deadline("1", week=15))


if __name__ == "__main__":
    unittest.main()
