"""Every arrow and every Start/Sit call has to agree with the number beside it. Each test here fails if a direction is
inverted, or if the app recommends someone against its own numbers without saying why."""

import datetime
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from engine import decision as D
from engine import lineup_advisor, locks, myteam_live, pregame, ros_projection, tools

APP_JS = (Path(__file__).resolve().parent.parent / "static" / "app.js").read_text()


def explain(games, form=0.0, form_mult=1.0, **extra):
    """projection_explain for a made-up player whose weekly points are `games`."""
    player = {"player_display_name": "X", "position": "WR", "recent_team": "AAA", "week": 14, "opponent": "BBB",
              "fpts_per_game": sum(games) / len(games), "FORM": form, "form_mult": form_mult,
              "outcomes": D.outcomes(12, 0.6, seed=1), **extra}
    ros = {"past_games": [{"week": i + 1, "opponent": "BBB", "points": g} for i, g in enumerate(games)]}
    with mock.patch.object(tools, "start_sit", return_value={"players": [player]}), \
            mock.patch.object(ros_projection, "player_ros", return_value=ros):
        return {d["label"]: d for d in tools.projection_explain("p1")["drivers"]}


class ExplainDirectionTests(unittest.TestCase):
    def test_recent_form_follows_his_real_points_not_the_blended_form_number(self):
        down = explain([20, 20, 20, 10, 10, 10, 10], form=8.0)["Recent form"]
        self.assertEqual(down["direction"], "down")
        self.assertIn("below", down["text"])
        up = explain([8, 8, 8, 18, 18, 18, 18], form=-8.0)["Recent form"]
        self.assertEqual(up["direction"], "up")
        self.assertIn("above", up["text"])

    def test_form_claims_no_effect_when_it_did_not_move_the_number(self):
        d = explain([20, 20, 20, 10, 10, 10, 10], form=-15.0, form_mult=1.0)
        self.assertIsNone(d["Recent form"]["effect_pct"])
        self.assertNotIn("Form adjustment", d)
        moved = explain([10] * 7, form_mult=0.9)["Form adjustment"]
        self.assertEqual((moved["direction"], moved["effect_pct"]), ("down", -10))

    def test_matchup_history_and_experts_point_the_way_they_moved_the_number(self):
        h2h = {"factor": 1.05, "avg": 15.0, "meetings": 3}
        d = explain([10] * 7, matchup_factor=0.9, head_to_head=h2h,
                    consensus={"weight": 0.8, "points": 15.0, "model_proj": 10.0, "rank": 9})
        self.assertEqual(d["Matchup"]["direction"], "down")
        self.assertEqual(d["History vs opponent"]["direction"], "up")
        self.assertEqual((d["Expert consensus"]["direction"], d["Expert consensus"]["effect_pct"]), ("up", 40))
        low = explain([10] * 7, consensus={"weight": 0.8, "points": 5.0, "model_proj": 10.0, "rank": 40})
        self.assertEqual(low["Expert consensus"]["direction"], "down")


def player(pid, proj, cv=0.6, seed=1, p_play=1.0):
    return {"player_id": pid, "player_display_name": pid, "PROJ": proj,
            "outcomes": D.outcomes(proj, cv, seed=seed, p_play=p_play)}


class VerdictConsistencyTests(unittest.TestCase):
    def test_any_call_against_the_shown_numbers_states_why(self):
        import random
        rng = random.Random(7)
        odd = 0
        for i in range(120):
            pair = [player(n, round(rng.uniform(6, 16), 1), rng.uniform(0.3, 1.1), seed=2 * i + k,
                           p_play=rng.choice([1.0, 1.0, 0.75]))
                    for k, n in enumerate(("A", "B"))]
            for mode in ("balanced", "safe", "upside"):
                call = D.verdict(pair, mode)
                best = next(p for p in pair if p["player_id"] == call["pick"])
                other = next(p for p in pair if p is not best)
                if other["PROJ"] > best["PROJ"] or (call["win_pct"] < 50 and mode != "upside"):
                    odd += 1
                    self.assertTrue(call["why"], (mode, pair))
                elif call["win_pct"] >= 50:
                    self.assertIsNone(call["why"], (mode, pair))
                # the sentence under the pick never tells the manager to start only the other man
                self.assertTrue(call["line"].startswith(f"Start {best['player_id']} "), (mode, call["line"]))
        self.assertGreater(odd, 10)     # the check above actually ran

    def test_floor_and_ceiling_leader_is_not_named_over_the_average_leader(self):
        steady = {"player_id": "S", "player_display_name": "S", "PROJ": 10.0, "outcomes": D.outcomes(10, 0.3, seed=1)}
        star = {"player_id": "T", "player_display_name": "T", "PROJ": 10.6, "outcomes": D.outcomes(10, 0.3, seed=1)}
        star["outcomes"] = {**star["outcomes"], "mean": 10.6, "p10": 1.0, "p90": 11.0}
        call = D.verdict([steady, star], "balanced")
        self.assertEqual(call["pick"], "T")
        self.assertTrue(call["line"].startswith("Start T"), call["line"])
        self.assertNotEqual(call["archetype"], "Best in every scenario")


class AdvisorTests(unittest.TestCase):
    def test_ruled_out_player_is_worth_nothing_without_outcomes(self):
        for status in ("Out", "IR"):
            p = {"PROJ": 18.0, "injury_status": status}
            self.assertEqual(lineup_advisor.player_value(p, "balanced"), 0.0, status)
            self.assertEqual(lineup_advisor._mean(p), 0.0, status)


class FrozenProjectionTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        patcher = mock.patch.object(pregame, "DIR", self.tmp.name)
        patcher.start()
        self.addCleanup(patcher.stop)
        pregame._MEM.clear()

    def actuals(self):
        a = tools._Actuals.__new__(tools._Actuals)
        a.week, a.schedule, a.key, a.final_teams = 3, None, "k", set()
        return a

    def test_original_projection_is_the_last_one_before_kickoff(self):
        a, kick = self.actuals(), datetime.datetime(2026, 9, 27, 13, tzinfo=locks.ET)
        row = {"player_id": "p", "recent_team": "DET", "PROJ": 14.2, "SCORE": 60}
        with mock.patch.object(locks, "kickoff", return_value=kick):
            a.freeze(row, now=kick - datetime.timedelta(hours=2))
            live = a.freeze({**row, "PROJ": 0.0}, now=kick + datetime.timedelta(hours=1))
            done = a.freeze({**row, "PROJ": 31.0}, now=kick + datetime.timedelta(days=1))
        self.assertEqual((live["pregame_proj"], live["PROJ"]), (14.2, 14.2))
        self.assertEqual(done["pregame_proj"], 14.2)

    def test_never_seen_before_kickoff_means_no_original(self):
        a, kick = self.actuals(), datetime.datetime(2026, 9, 27, 13, tzinfo=locks.ET)
        with mock.patch.object(locks, "kickoff", return_value=kick):
            out = a.freeze({"player_id": "q", "recent_team": "DET", "PROJ": 9.0, "SCORE": 1},
                           now=kick + datetime.timedelta(hours=1))
        self.assertIsNone(out["pregame_proj"])

    def test_live_poll_carries_the_original(self):
        s = {"player_id": "p", "raw_id": "1", "position": "WR", "team": "DET", "proj": 12.0, "original": 14.2,
             "settled": True, "on_bye": False}
        self.assertEqual(myteam_live._player(s, {}, {"1": 22.0})["original_proj"], 14.2)


def js(*names):
    """The named top-level functions / one-line consts from app.js, so the real code is what runs."""
    out = []
    for name in names:
        if f"\nfunction {name}(" in APP_JS:
            start = APP_JS.index(f"\nfunction {name}(")
            out.append(APP_JS[start:APP_JS.index("\n}\n", start) + 3])
        else:
            start = APP_JS.index(f"\nconst {name} = ")
            out.append(APP_JS[start:APP_JS.index(";\n", start) + 2])
    return "".join(out)


@unittest.skipUnless(shutil.which("node"), "node not installed")
class ScreenArrowTests(unittest.TestCase):
    def run_js(self, body):
        script = 'const assert = require("assert");\nconst esc = String;\n' + body
        done = subprocess.run(["node", "-e", script], capture_output=True, text=True, timeout=30)
        self.assertEqual(done.returncode, 0, done.stderr)

    def test_arrows_and_color_scales_point_the_right_way(self):
        self.run_js(js("ecrGapHtml", "matchupTagHtml", "scoutTrend", "scaleHue", "perfHue", "pjAdvice") + '''
assert(ecrGapHtml({ecr: 5, ecr_gap: 12}).includes("▲"));
assert(ecrGapHtml({ecr: 40, ecr_gap: -12}).includes("▼"));
assert(matchupTagHtml(1.1).includes("Soft") && matchupTagHtml(0.9).includes("Tough"));
const trend = (values, higher) => scoutTrend({weekly: values.map((value) => ({value})), higher_is_better: higher}).tag;
assert(trend([1, 1, 1, 5], true).includes('scs-trend up">▲'));
assert(trend([1, 1, 1, 5], false).includes('scs-trend dn">▲'));   // more interceptions: arrow up, shown as bad
assert(trend([5, 5, 5, 1], false).includes('scs-trend up">▼'));
assert(scaleHue(0) === 0 && scaleHue(1) === 130 && scaleHue(0.3) < scaleHue(0.7));
assert(perfHue(5, 10) === 0 && perfHue(15, 10) === 130 && perfHue(8, 10) < perfHue(12, 10));
assert(perfHue(8, null) === null && perfHue(null, 10) === null);
assert(pjAdvice({out: "Out"}, 1.4).includes("do not start"));
assert(pjAdvice({}, 1.2).startsWith("Good") && pjAdvice({}, 0.5).startsWith("Tough"));
''')

    def test_my_team_numbers_before_during_and_after_a_game(self):
        self.run_js('const FMT = {d1: (v) => v.toFixed(1)};\n' + js("scaleHue", "perfHue", "liveRowView") + '''
const pre = liveRowView({PROJ: 12}, null);
assert(pre.main === 12 && pre.sub === null && pre.hue === null);
const live = liveRowView({PROJ: 12, pregame_proj: 12}, {game_state: "in", points: 4, live_proj: 18, original_proj: 12});
assert(live.main === 4 && live.sub === 18 && live.hue === 130);
const done = liveRowView({PROJ: 4, final: true, pregame_proj: 16}, null);
assert(done.main === 4 && done.sub === 16 && done.hue === 0);
const unknown = liveRowView({PROJ: 4, final: true}, null);
assert(unknown.sub === null && unknown.hue === null);
''')


if __name__ == "__main__":
    unittest.main()
