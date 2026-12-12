"""Fair trade checks and diverse, on-demand Trade Finder pages."""

import unittest
from unittest import mock

from engine import trade_engine as T

SLOTS = ["QB", "RB", "WR"]


def P(pid, pos, value, trade):
    return {"player_id": pid, "name": f"{pid} Player", "position": pos, "value": value, "trade": trade,
            "injury_status": None, "usage": None, "bye": None}


def league():
    mine = [P("mq", "QB", 20, 70), P("mrb", "RB", 16, 60), P("mw", "WR", 12, 45), P("mw2", "WR", 9, 30)]
    theirs = [P("tq", "QB", 19, 66), P("trb", "RB", 11, 40), P("tw", "WR", 15, 60), P("tw2", "WR", 8, 28)]
    rosters = {1: {"name": "Me", "players": mine, "record": {"text": "3-3", "pct": 0.5}},
               2: {"name": "Them", "players": theirs, "record": {"text": "3-3", "pct": 0.5}}}
    T.annotate(rosters, SLOTS)
    ctx = {"slots": SLOTS, "profile": "balanced", "teams": 12, "starters": 3, "week": None}
    return rosters, ctx


class FairFirstTests(unittest.TestCase):
    def test_even_trade_that_helps_nobody_is_listed_first(self):
        rosters, ctx = league()
        found = T.find_trades(rosters, 1, ctx)
        fair = [f for f in found if f["kind"] == "fair"]
        self.assertTrue(fair, "a 60-for-60 swap is dead even and must be offered")
        self.assertEqual(found[0]["kind"], "fair")
        for f in fair:
            self.assertTrue(95 <= f["analysis"]["quantitative_breakdown"]["fairness_index"] <= 105)

    def test_uneven_trade_is_not_fair(self):
        rosters, ctx = league()
        me, opp = rosters[1], rosters[2]
        give, get = [me["players"][3]], [opp["players"][2]]   # 30 for 60
        self.assertIsNone(T.assess(give, get, me, opp, ctx, full=False, fair=True))

    def test_fair_mode_ignores_lineup_gate(self):
        rosters, ctx = league()
        me, opp = rosters[1], rosters[2]
        a = T.assess([me["players"][1]], [opp["players"][2]], me, opp, ctx, full=True, fair=True)
        self.assertNotIn("lineup", [k for k, v in a["gate_audit"].items() if v is False])
        self.assertIsNone(a["gate_audit"]["lineup_delta_passed"])   # shown as "not required", not as a pass

    def test_off_switch_restores_gated_results(self):
        rosters, ctx = league()
        self.assertFalse([f for f in T.find_trades(rosters, 1, ctx, fair_first=False) if f.get("kind") == "fair"])


class FinderPages(unittest.TestCase):
    def setUp(self):
        self.rosters, self.ctx = league()
        for rid in range(3, 8):
            players = [dict(p, player_id=str(rid) + p["player_id"]) for p in self.rosters[2]["players"]]
            self.rosters[rid] = dict(self.rosters[2], name=str(rid), players=players)
        self.cache = mock.patch.object(T, "_shortlists", {})
        self.cache.start()
        self.addCleanup(self.cache.stop)

    def fetch(self, cursor=None, give=None):
        from engine import tools
        setup = ({"season": 2026}, self.rosters, self.ctx)
        result = tools._run_trade_finder(setup, "L", 1, None, give, 6, cursor=cursor)
        return result["suggestions"], result["next_cursor"]

    def test_one_scan_and_only_three_full_analyses_per_page(self):
        with mock.patch.object(T, "assess", wraps=T.assess) as assess:
            first, cursor = self.fetch()
            self.assertEqual(len(first), 3)
            self.assertEqual(sum(c.kwargs["full"] for c in assess.call_args_list), 3)
            self.assertEqual(len({f["opponent_roster_id"] for f in first}), 3)
            self.assertGreater(len({(len(f["you_give"]), len(f["you_get"])) for f in first}), 1)
            self.assertTrue(cursor)
            assess.reset_mock()
            second, _ = self.fetch(cursor)
            self.assertEqual(len(second), 3)
            self.assertEqual(assess.call_count, 3)
            self.assertTrue(all(c.kwargs["full"] for c in assess.call_args_list))
            self.assertFalse(any(f in first for f in second))

    def test_selection_survives_to_last_page_without_repeats(self):
        for give in (["mrb"], ["mrb", "mw"]):
            seen, cursor = set(), None
            while True:
                batch, cursor = self.fetch(cursor, give)
                self.assertTrue(1 <= len(batch) <= 3)
                for f in batch:
                    send = frozenset(p["player_id"] for p in f["you_give"])
                    receive = frozenset(p["player_id"] for p in f["you_get"])
                    self.assertTrue(set(give) <= send)
                    self.assertNotIn((send, receive), seen)
                    seen.add((send, receive))
                if not cursor:
                    break
            self.assertGreater(len(seen), 3)

    def test_changed_rosters_or_filters_do_not_mix_results(self):
        _, cursor = self.fetch()
        with self.assertRaises(ValueError):
            self.fetch(cursor, ["mrb"])
        self.rosters[2]["players"].pop()
        with self.assertRaises(ValueError):
            self.fetch(cursor)


if __name__ == "__main__":
    unittest.main()
