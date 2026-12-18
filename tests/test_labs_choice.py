"""The Lab's Choice: engine/labs_choice.py, /api/startsit/labs-choice, static/labs-choice.js and the Waiver Add! wiring."""
import json
import os
import subprocess
import unittest
from unittest import mock

import numpy as np
from fastapi.testclient import TestClient

import server
from engine import labs_choice as lc

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
read = lambda p: open(os.path.join(ROOT, p), encoding="utf-8").read()  # noqa: E731


def P(name, pos, proj, p10=None, p90=None, team="AAA"):
    return {"name": name, "position": pos, "team": team, "PROJ": proj,
            "outcomes": {"mean": proj, "p10": p10 if p10 is not None else proj * .5, "p50": proj, "p90": p90 if p90 is not None else proj * 1.5}}


class PickTests(unittest.TestCase):
    def test_underdog_gets_the_fat_tail_lineup(self):
        rng = np.random.default_rng(1)
        steady = 20 + rng.normal(0, 1, 4000)                # 20 +- 1
        boom = np.where(rng.random(4000) < .3, 40, 10.0)    # mean 19, big tail
        players = {"s": P("S", "WR", 20), "b": P("B", "WR", 19)}
        opp = (30.0, 4.0)                                    # needs a big week to win
        plays = lambda pid: True  # noqa: E731
        steady_p = lc.sample_win_chance(["s"], {"s": steady}, players, plays, opp)
        boom_p = lc.sample_win_chance(["b"], {"b": boom}, players, plays, opp)
        self.assertGreater(boom_p, steady_p)

    def test_favorite_gets_the_steady_lineup(self):
        rng = np.random.default_rng(2)
        steady = 20 + rng.normal(0, 1, 4000)
        boom = np.where(rng.random(4000) < .3, 40, 10.0)
        players = {"s": P("S", "WR", 20), "b": P("B", "WR", 19)}
        plays = lambda pid: True  # noqa: E731
        opp = (15.0, 4.0)
        self.assertGreater(lc.sample_win_chance(["s"], {"s": steady}, players, plays, opp),
                           lc.sample_win_chance(["b"], {"b": boom}, players, plays, opp))

    def test_no_opponent_means_no_chance_and_the_balanced_lineup(self):
        self.assertIsNone(lc.sample_win_chance(["s"], {}, {"s": P("S", "WR", 20)}, lambda p: True, None))
        self.assertEqual(lc.choose({}, {"balanced": None, "safe": None, "upside": None}, None, lambda m: None), "balanced")

    def test_another_lens_must_clear_the_margin(self):
        shared = lambda m: 0.5  # noqa: E731
        near = {"balanced": .50, "safe": .505, "upside": .40}
        far = {"balanced": .50, "safe": .40, "upside": .53}
        self.assertEqual(lc.choose({}, near, .4, shared), "balanced")
        self.assertEqual(lc.choose({}, far, .4, shared), "upside")

    def test_never_trades_the_shared_win_probability_down(self):
        far = {"balanced": .50, "safe": .40, "upside": .53}
        self.assertEqual(lc.choose({}, far, .6, lambda m: .55), "balanced")

    def test_why_line_names_the_real_reason(self):
        self.assertIn("No opponent", lc.why_line("balanced", {}, True, False, True))
        self.assertIn("upside", lc.why_line("upside", {}, False, True, True))
        self.assertIn("dud", lc.why_line("safe", {}, True, True, True))
        self.assertIn("already", lc.why_line("balanced", {}, True, True, False))


class ToughestCallsTests(unittest.TestCase):
    def run_calls(self, chosen, players, locked=(), limit=3):
        slots = ["QB", "RB", "FLEX"][:len(chosen)]
        with mock.patch.object(lc.lineup_advisor.locks, "kickoff", return_value=1):
            return lc.toughest_calls(slots, chosen, players, {}, lambda pid: True, lambda pid: pid in locked, limit)

    def test_closest_gap_first_and_far_gaps_are_not_calls(self):
        players = {"q": P("Q", "QB", 20), "q2": P("Q2", "QB", 12), "r": P("R", "RB", 14), "r2": P("R2", "RB", 13.2),
                   "w": P("W", "WR", 9), "w2": P("W2", "WR", 8.9)}
        out = self.run_calls(["q", "r", "w"], players)
        self.assertEqual([(c["starter"], c["alt"]) for c in out], [("w", "w2"), ("r", "r2")])   # QB gap is 8: not a toughest call
        self.assertEqual(out[0]["margin"], 0.1)

    def test_kicked_off_starters_are_not_decisions(self):
        players = {"r": P("R", "RB", 14), "r2": P("R2", "RB", 13.9)}
        self.assertEqual(self.run_calls(["r"], players, locked=("r",)), [])

    def test_the_same_bench_player_is_not_used_twice(self):
        players = {"r": P("R", "RB", 14), "w": P("W", "WR", 13.5), "x": P("X", "RB", 13.9)}
        out = lc.toughest_calls(["RB", "FLEX"], ["r", "w"], players, {}, lambda p: True, lambda p: False)
        self.assertEqual(len(out), 1)

    def test_outscore_probability_uses_the_simulated_weeks(self):
        players = {"a": P("A", "WR", 10), "b": P("B", "WR", 10)}
        a, b = np.array([1, 5, 9.0]), np.array([2, 4, 8.0])
        self.assertAlmostEqual(lc.outscore_prob("a", "b", {"a": a, "b": b}, players), 2 / 3)
        self.assertAlmostEqual(lc.outscore_prob("a", "b", {}, players), 0.5)       # equal projection and spread

    def test_confidence_words(self):
        self.assertEqual(lc.confidence_label(.52), "Toss-up")
        self.assertEqual(lc.confidence_label(.8), "Slam dunk")
        self.assertIsNone(lc.confidence_label(None))


class EndpointTests(unittest.TestCase):
    def setUp(self):
        server.app.dependency_overrides[server.require_user] = lambda: {"id": 1}
        self.client = TestClient(server.app)

    def tearDown(self):
        server.app.dependency_overrides.clear()

    def test_endpoint_returns_lineup_before_after_and_calls(self):
        mk = lambda pid, pos, proj, st, slot: {"player_id": pid, "player_display_name": pid.upper(), "position": pos, "recent_team": "AAA",  # noqa: E731
                                               "PROJ": proj, "is_starter": st, "slot": slot, "headshot_url": None, "injury_status": None}
        my = {"nfl_week": 6, "league_name": "L", "my_team": {"players": [mk("q1", "QB", 20, True, "QB"), mk("w1", "WR", 8, True, "WR"), mk("w2", "WR", 15, False, None), mk("w3", "WR", 14.5, False, None)]},
              "opponent": {"team_name": "Them", "players": [mk("o1", "QB", 30, True, "QB")]}}
        rows = [{"player_id": pid, "outcomes": {"mean": m, "p10": m * .5, "p50": m, "p90": m * 1.5, "_samples": np.full(50, m)},
                 "opponent": "BBB", "home": True, "fpts_per_game": m, "environment": {"game": {"roof": "dome"}}} for pid, m in (("q1", 20), ("w1", 8), ("w2", 15), ("w3", 14.5))]
        with mock.patch.object(server, "_load_my_team", return_value=({}, my)), \
             mock.patch.object(server, "_effective_scoring", return_value=None), \
             mock.patch.object(server.tools, "start_sit", return_value={"players": rows}), \
             mock.patch.object(server, "load_bundle", return_value={"schedule": None}), \
             mock.patch.object(server.lineup_advisor.locks, "kickoff", return_value=1), \
             mock.patch.object(server.lineup_advisor.locks, "is_locked", return_value=False):
            r = self.client.get("/api/startsit/labs-choice")
        self.assertEqual(r.status_code, 200, r.text)
        d = r.json()
        self.assertEqual([x["player_id"] for x in d["lineup"]], ["q1", "w2"])
        self.assertTrue(d["changed"])
        self.assertGreater(d["after"]["projected"], d["before"]["projected"])
        self.assertGreater(d["after"]["win_prob"], d["before"]["win_prob"])
        self.assertEqual(d["lineup"][1]["weather"], {"label": "Indoors"})
        self.assertEqual([(c["starter"]["player_id"], c["alt"]["player_id"]) for c in d["calls"]], [("w2", "w3")])
        self.assertIn("generated_at", d)

    def test_old_lineup_endpoint_still_takes_a_mode(self):
        self.assertEqual(self.client.get("/api/startsit/lineup?mode=wild").status_code, 422)


class MarkupTests(unittest.TestCase):
    def test_the_lens_buttons_are_gone(self):
        html, app = read("static/index.html"), read("static/app.js")
        for text in ("Safe floor", "High ceiling", "ss-mode", 'data-mode="safe"'):
            self.assertNotIn(text, html)
        for text in ("ADVISOR_MODES", "lineupMode", "ssMode", "#ss-mode"):
            self.assertNotIn(text, app)
        self.assertNotIn("mode: state", app)

    def test_new_script_is_loaded_and_cached(self):
        self.assertIn('<script src="/labs-choice.js"></script>', read("static/index.html"))
        sw = read("static/sw.js")
        self.assertIn('"/labs-choice.js"', sw)
        self.assertNotIn("shell-v25", sw)

    def test_big_board_pills_span_the_row(self):
        self.assertIn('class="pill-group fill" id="pos-pills"', read("static/index.html"))
        css = read("static/style.css")
        self.assertIn(".pill-group.fill .pill { flex: 1 1 0;", css)

    def test_motion_respects_reduced_motion(self):
        css, js = read("static/style.css"), read("static/labs-choice.js")
        self.assertIn("prefers-reduced-motion: reduce", css)
        self.assertIn("reduced()", js)
        self.assertIn("shouldAnimate(lab.intro, key, reduced())", js)
        self.assertIn("IntersectionObserver", js)

    def test_waiver_add_is_wired_from_the_bench_to_the_waivers_tab(self):
        app, ss, html = read("static/app.js"), read("static/ss-team.js"), read("static/index.html")
        self.assertIn('data-wa="1"', app)
        self.assertIn('data-wa="1"', ss)
        self.assertIn("window.mountWaiverAdd", ss)
        self.assertIn("(d.smart_match || []).find((s) => s.gain_ros > 0)", app)        # only a real, improving pickup
        self.assertIn('switchTab("waivers")', app)
        self.assertIn('id="wv-fits"', html)
        self.assertIn("wvSpotlight", app)


def run_js(body):
    code = f'const L = require({json.dumps(os.path.join(ROOT, "static/labs-choice.js"))}); console.log(JSON.stringify((() => {{ {body} }})()));'
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
    if r.returncode:
        raise AssertionError(r.stderr[-1500:])
    return json.loads(r.stdout)


class JsHelperTests(unittest.TestCase):
    def test_range_bar_uses_one_shared_scale(self):
        self.assertEqual(run_js("return L.rangeBar(5, 25, 15, 50);"), {"left": 10, "width": 40, "mark": 30})
        self.assertIsNone(run_js("return L.rangeBar(null, 25, 15, 50);"))
        self.assertEqual(run_js("return L.scaleMax([{p90: 30, PROJ: 20}, {p90: 10, PROJ: 40}]);"), 42)

    def test_weather_text_only_says_what_the_data_has(self):
        self.assertEqual(run_js("return L.weatherText({label: 'Indoors'});"), "Indoors")
        self.assertEqual(run_js("return L.weatherText({label: 'none', temp: 51, wind: 3});"), "51°F, 3 mph wind")
        self.assertIsNone(run_js("return L.weatherText({});"))
        self.assertIsNone(run_js("return L.weatherText(null);"))

    def test_call_rows_skip_missing_data_and_light_the_better_side(self):
        rows = run_js("return L.callRows({starter: {PROJ: 15, p10: 5, p90: 28, opponent: 'DEN', home: true}, alt: {PROJ: 14.9, p10: 3, p90: 30, opponent: 'PHI', home: false, fpts_per_game: 13}});")
        by = {r["label"]: r for r in rows}
        self.assertEqual(by["Projection"]["win"], "a")
        self.assertEqual(by["Matchup"]["b"], "@ PHI")
        self.assertNotIn("Weather", by)
        self.assertNotIn("Expert rank", by)

    def test_gate_waits_for_every_image_then_reveals(self):
        code = """
          const L = require(%s);
          const mk = (complete, w) => { const l = {}; return { complete, naturalWidth: w, src: 'a', dataset: { fb: 'fb' }, l, addEventListener(t, f) { l[t] = f; } }; };
          const ok = mk(true, 10), slow = mk(false, 0), bad = mk(false, 0);
          let resolved = false;
          const p = L.waitForImages([ok, slow, bad], 5000).then(() => { resolved = true; });
          (async () => {
            await null; const before = resolved;
            slow.l.load(); bad.l.error(); await null;
            const swapped = bad.src, mid = resolved;
            bad.l.load(); await p;
            console.log(JSON.stringify({ before, swapped, mid, after: resolved }));
          })();""" % json.dumps(os.path.join(ROOT, "static/labs-choice.js"))
        r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr[-800:])
        self.assertEqual(json.loads(r.stdout), {"before": False, "swapped": "fb", "mid": False, "after": True})

    def test_gate_never_hangs_on_a_dead_image(self):
        out = run_js("""return 1;""")
        code = """
          const L = require(%s);
          const dead = { complete: false, naturalWidth: 0, src: 'a', dataset: { fb: 'fb' }, addEventListener() {} };
          L.waitForImages([dead], 30).then(() => console.log(JSON.stringify({ src: dead.src })));""" % json.dumps(os.path.join(ROOT, "static/labs-choice.js"))
        r = subprocess.run(["node", "-e", code], capture_output=True, text=True, timeout=10)
        self.assertEqual(json.loads(r.stdout), {"src": "fb"})
        self.assertEqual(out, 1)

    def test_no_images_reveals_at_once(self):
        code = 'const L = require(%s); L.waitForImages([], 50).then(() => console.log("1"));' % json.dumps(os.path.join(ROOT, "static/labs-choice.js"))
        self.assertEqual(subprocess.run(["node", "-e", code], capture_output=True, text=True, timeout=10).stdout.strip(), "1")

    def test_entrance_plays_once_per_pick_and_never_when_reduced(self):
        self.assertTrue(run_js("return L.shouldAnimate({}, 'k', false);"))
        self.assertFalse(run_js("return L.shouldAnimate({k: true}, 'k', false);"))
        self.assertFalse(run_js("return L.shouldAnimate({}, 'k', true);"))

    def test_only_the_newest_render_may_reveal(self):
        self.assertEqual(run_js("const g = L.makeGate(); const a = g.begin(), b = g.begin(); return [g.valid(a), g.valid(b)];"), [False, True])

    def test_spotlight_uses_real_swap_else_top_projection(self):
        res = "{lineup: [{player_id: 'a', PROJ: 10}, {player_id: 'b', PROJ: 20}], changes: %s}"
        self.assertEqual(run_js("return L.spotlightOf(%s).row.player_id;" % (res % "[{in: 'a', out_name: 'X', delta_mean: 1.5}]")), "a")
        self.assertEqual(run_js("const s = L.spotlightOf(%s); return [s.row.player_id, s.kind];" % (res % "[]")), ["b", "top"])
        self.assertIsNone(run_js("return L.spotlightOf({lineup: [{player_id: null}]});"))

    def test_gauge_angle_maps_real_percent_only(self):
        self.assertEqual(run_js("return [L.gaugeAngle(0), L.gaugeAngle(50), L.gaugeAngle(100), L.gaugeAngle(null)];"), [-180, -90, 0, None])

    def test_card_is_built_off_screen_and_errors_hide_it(self):
        js = read("static/labs-choice.js")
        self.assertIn("function buildCard", js)
        self.assertIn("waitForImages(el.querySelectorAll(\"img\")", js)
        self.assertIn("hideHost(host)", js)
        self.assertIn('loading="eager"', js)


if __name__ == "__main__":
    unittest.main()
