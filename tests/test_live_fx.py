"""Live score FX (static/live-fx.js): the delta detection between two /api/myteam/live polls, run under node, plus wiring
checks. No play type exists in the feed: a TD is claimed only when the box-score TD count went up."""
import json
import os
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
JS = os.path.join(ROOT, "static/live-fx.js")


def node(body):
    code = f"const F = require({json.dumps(JS)});\n{body}"
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
    if r.returncode:
        raise AssertionError(r.stderr[-1500:])
    return json.loads(r.stdout)


def poll(mine=None, opp=None, as_of=1000, week=12, lines=None):
    """A /api/myteam/live body. mine/opp: {pid: (points, state)}."""
    def team(d):
        return {"points_total": sum((v[0] or 0) for v in d.values()), "players": [{"player_id": k, "points": v[0], "game_state": v[1]} for k, v in d.items()]}
    return {"live": True, "week": week, "as_of": as_of, "win_prob": 0.5, "my_team": team(mine or {}), "opponent": team(opp or {}), "game_lines": lines or {}}


def run(polls, names=None):
    """Feed polls through snapshot+detect in order; return the events of each step."""
    return node(f"""
      const polls = {json.dumps(polls)}, names = {json.dumps(names or {"b": {"name": "Bijan Robinson", "team": "ATL"}})};
      let prev = null; const out = [];
      for (const p of polls) {{ const s = F.snapshot(p, names, "t1"); out.push(F.detect(prev, s)); prev = s; }}
      console.log(JSON.stringify(out));""")


class DetectTests(unittest.TestCase):
    def test_first_poll_is_a_baseline_no_animation(self):
        out = run([poll({"b": (14.2, "in")})])
        self.assertEqual(out, [[]])

    def test_a_rise_between_polls_is_an_event_with_the_delta(self):
        out = run([poll({"b": (8.0, "in")}), poll({"b": (9.4, "in")}, as_of=1030)])
        self.assertEqual(out[0], [])
        ev = out[1][0]
        self.assertEqual((ev["side"], ev["pid"], ev["delta"], ev["kind"], ev["name"]), ("mine", "b", 1.4, "score", "Bijan Robinson"))

    def test_no_change_and_a_decrease_make_no_event(self):
        out = run([poll({"b": (8.0, "in")}), poll({"b": (8.0, "in")}, as_of=1030), poll({"b": (7.4, "in")}, as_of=1060)])
        self.assertEqual(out, [[], [], []])

    def test_six_or_more_with_no_td_in_the_box_score_is_a_big_play_never_a_td(self):
        out = run([poll({"b": (8.0, "in")}), poll({"b": (14.4, "in")}, as_of=1030)])
        self.assertEqual((out[1][0]["kind"], out[1][0]["delta"]), ("big", 6.4))

    def test_a_td_needs_the_box_score_td_count_to_rise(self):
        line = lambda s: {"b": {"stat": s}}
        out = run([poll({"b": (8.0, "in")}, lines=line("12 car, 60 yds")),
                   poll({"b": (14.4, "in")}, as_of=1030, lines=line("13 car, 66 yds, 1 TD")),       # TD count 0 -> 1
                   poll({"b": (14.4, "in")}, as_of=1060, lines=line("13 car, 66 yds, 1 TD")),       # same TD, no new points
                   poll({"b": (16.4, "in")}, as_of=1090, lines=line("14 car, 68 yds, 1 TD")),       # +2 rush yds worth, TD unchanged
                   poll({"b": (22.4, "in")}, as_of=1120, lines=line("15 car, 74 yds, 2 TD"))])      # second TD
        self.assertEqual([[e["kind"] for e in step] for step in out], [[], ["td"], [], ["score"], ["td"]])

    def test_a_td_in_the_stat_line_does_not_make_a_small_rise_a_big_play(self):
        out = run([poll({"b": (8.0, "in")}, lines={"b": {"stat": "1 car"}}), poll({"b": (9.0, "in")}, as_of=1030, lines={"b": {"stat": "2 car, 1 TD"}})])
        self.assertEqual((out[1][0]["kind"], out[1][0]["delta"]), ("td", 1.0))

    def test_several_scorers_at_once_all_arrive_biggest_first_with_mine_before_opp(self):
        out = run([poll({"a": (5.0, "in"), "b": (8.0, "in")}, {"o": (3.0, "in")}),
                   poll({"a": (7.0, "in"), "b": (14.5, "in")}, {"o": (9.0, "in")}, as_of=1030)],
                  names={"a": {"name": "A"}, "b": {"name": "B"}, "o": {"name": "O"}})
        self.assertEqual([(e["side"], e["pid"], e["delta"]) for e in out[1]], [("mine", "b", 6.5), ("opp", "o", 6.0), ("mine", "a", 2.0)])

    def test_the_opponents_player_is_tagged_opp(self):
        out = run([poll({}, {"o": (3.0, "in")}), poll({}, {"o": (4.5, "in")}, as_of=1030)], names={"o": {"name": "Rival"}})
        self.assertEqual((out[1][0]["side"], out[1][0]["delta"]), ("opp", 1.5))

    def test_kickoff_pregame_to_first_points_counts_from_zero(self):
        out = run([poll({"b": (None, "pre")}), poll({"b": (2.4, "in")}, as_of=1030)])
        self.assertEqual(out[1][0]["delta"], 2.4)

    def test_a_player_with_no_number_before_is_not_compared(self):
        out = run([poll({"b": (None, "in")}), poll({"b": (9.0, "in")}, as_of=1030)])
        self.assertEqual(out[1], [])

    def test_a_player_new_to_the_roster_and_a_settled_game_make_no_event(self):
        out = run([poll({"b": (10.0, "post")}), poll({"b": (14.0, "post"), "c": (5.0, "in")}, as_of=1030)],
                  names={"b": {"name": "B"}, "c": {"name": "C"}})
        self.assertEqual(out[1], [])

    def test_a_different_week_or_team_is_a_new_baseline(self):
        out = node(f"""
          const a = F.snapshot({json.dumps(poll({"b": (8.0, "in")}))}, {{}}, "t1");
          const nextWeek = F.snapshot({json.dumps(poll({"b": (14.0, "in")}, as_of=1030, week=13))}, {{}}, "t1");
          const otherTeam = F.snapshot({json.dumps(poll({"b": (14.0, "in")}, as_of=1030))}, {{}}, "t2");
          console.log(JSON.stringify([F.detect(a, nextWeek), F.detect(a, otherTeam)]));""")
        self.assertEqual(out, [[], []])

    def test_a_stale_repeat_and_a_long_gap_are_not_events(self):
        out = run([poll({"b": (8.0, "in")}), poll({"b": (12.0, "in")}, as_of=1000),            # same as_of: a repeat
                   poll({"b": (16.0, "in")}, as_of=1000 + 91)])                                 # away for over 90 s: re-baseline
        self.assertEqual(out, [[], [], []])

    def test_a_poll_that_is_not_live_gives_no_snapshot(self):
        self.assertEqual(node('console.log(JSON.stringify([F.snapshot({live:false}, {}, "k"), F.snapshot(null, {}, "k"), F.detect(null, null)]))'), [None, None, []])


class QueueAndLabelTests(unittest.TestCase):
    def test_labels_never_say_td_unless_the_event_is_a_td(self):
        out = node("""const e = (kind, side) => ({kind, side, name: "Bijan Robinson", delta: 6.4});
          console.log(JSON.stringify([F.label(e("td","mine")), F.label(e("big","mine")), F.label(e("score","mine")), F.label(e("score","opp"))]));""")
        self.assertEqual(out, ["Bijan Robinson +6.4 \u00b7 TD", "Bijan Robinson +6.4 \u00b7 BIG PLAY", "Bijan Robinson +6.4", "Opp: Bijan Robinson +6.4"])

    def test_td_count_parses_from_the_stat_line(self):
        out = node("""console.log(JSON.stringify([F.td(""), F.td(null), F.td("22 car, 89 yds"), F.td("22 car, 89 yds, 1 TD \u00b7 3 rec yds"), F.td("25/30, 300 yds, 2 TD \u00b7 20 rush yds, 1 TD")]))""")
        self.assertEqual(out, [0, 0, 0, 1, 3])

    def test_a_crowd_of_scorers_folds_into_one_summary(self):
        out = node("""const evs = [1,2,3,4,5,6].map(i => ({side:"mine", kind:"score", name:"P"+i, delta:i}));
          const c = F.collapse(evs, 4); console.log(JSON.stringify([c.length, c[3].kind, c[3].count, c[3].delta, F.label(c[3]), F.collapse(evs.slice(0,3), 4).length]));""")
        self.assertEqual(out, [4, "summary", 3, 15.0, "3 more scores +15.0", 3])

    def test_the_queue_plays_one_at_a_time_in_order(self):
        out = node("""const played = [], timers = [];
          const q = F.createQueue(ev => played.push(ev.name), (fn) => timers.push(fn));
          q.push([{kind:"td",side:"mine",name:"A",delta:7}, {kind:"score",side:"mine",name:"B",delta:2}]);
          const first = played.slice(), waiting = q.size();
          while (timers.length) timers.shift()();
          console.log(JSON.stringify([first, waiting, played]));""")
        self.assertEqual(out, [["A"], 1, ["A", "B"]])

    def test_a_throwing_effect_does_not_stall_the_queue(self):
        out = node("""const played = [], timers = [];
          const q = F.createQueue(ev => { played.push(ev.name); if (ev.name === "A") throw new Error("x"); }, (fn) => timers.push(fn));
          q.push([{kind:"score",side:"mine",name:"A",delta:3}, {kind:"score",side:"mine",name:"B",delta:2}]);
          while (timers.length) timers.shift()();
          console.log(JSON.stringify(played));""")
        self.assertEqual(out, ["A", "B"])


class WiringTests(unittest.TestCase):
    def read(self, p):
        with open(os.path.join(ROOT, p), encoding="utf-8") as f:
            return f.read()

    def test_script_loads_between_live_js_and_app_js_and_both_pollers_feed_it(self):
        html, app, fx = self.read("static/index.html"), self.read("static/app.js"), self.read("static/live-fx.js")
        self.assertLess(html.index('src="/live.js"'), html.index('src="/live-fx.js"'))
        self.assertLess(html.index('src="/live-fx.js"'), html.index('src="/app.js"'))
        self.assertIn("LiveFx.ingest(live)", app)           # My Team's poll
        self.assertIn("LiveFx.ingest(live)", fx)            # the background poll (every other tab)
        self.assertIn("pulsePlayer", self.read("static/live.js"))

    def test_motion_is_transform_and_opacity_only_and_off_for_reduced_motion(self):
        css = self.read("static/style.css")
        block = css[css.index("LIVE SCORE FX"):]
        for kf in ("fxFlash", "fxFloat", "fxSweep", "fxTick", "fxRing", "fxChip"):
            body = block[block.index("@keyframes " + kf):]
            body = body[:body.index("\n")]
            for prop in ("top:", "left:", "width:", "height:", "box-shadow", "text-shadow", "color:", "background"):
                self.assertNotIn(prop, body, f"{kf} animates {prop}")
        self.assertIn("prefers-reduced-motion: reduce", block)
        self.assertIn("reduced()", self.read("static/live-fx.js"))


if __name__ == "__main__":
    unittest.main()
