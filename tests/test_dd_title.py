"""The title screen, the kickoff into the game, and the page that never shows yesterday's drive as today's (owner 2026-11-29)."""
import json
import os
import subprocess
import unittest

from fastapi.testclient import TestClient

import server

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


def node(code):
    pre = ("global.window = global; global.document = {getElementById(){return null}, createElement(){return {getContext(){return {}}}}};")
    r = subprocess.run(["node", "-e", pre + read("static/play-title.js") + code], capture_output=True, text=True)
    if r.returncode:
        raise AssertionError(r.stderr[-900:])
    return json.loads(r.stdout)


class ServedTests(unittest.TestCase):
    def test_script_and_sprites_are_served(self):
        c = TestClient(server.app)
        r = c.get("/play-title.js")
        self.assertEqual(r.status_code, 200)
        self.assertIn("javascript", r.headers["content-type"])
        self.assertEqual(c.get("/img/dd-kicker.webp").status_code, 200)

    def test_loads_before_the_game_and_stays_light(self):
        html = read("static/play.html")
        self.assertLess(html.index("play-title.js"), html.index('src="/play.js"'))
        self.assertLess(len(read("static/play-title.js")), 56_000)
        self.assertLess(os.path.getsize(os.path.join(ROOT, "static/img/dd-kicker.webp")), 220_000)


class WiringTests(unittest.TestCase):
    def test_title_shows_only_for_todays_unplayed_drive(self):
        js = read("static/play.js")
        boot = js[js.index("  function boot()"):js.index("// ---------------------------------------------------------------- dev hook")]
        self.assertIn("T.watch(puzzle.today)", boot)
        self.assertLess(boot.index("showResults(puzzle, played); return;"), boot.index("T.show("))      # a played day goes to its results
        self.assertIn("T && puzzle.date === puzzle.today", boot)
        self.assertIn("startDaily(puzzle, null)", boot[boot.index("T.show("):])

    def test_the_rules_are_one_tap_away_and_only_three_things_to_press(self):
        code = read("static/play-title.js")
        self.assertIn('link("How to play"', code)
        self.assertIn('link("Sign in"', code)
        self.assertEqual(code.count("link(\""), 2)

    def test_reduced_motion_and_skip(self):
        code = read("static/play-title.js")
        self.assertIn("if (o.reduced) { finish(); return; }", code)
        self.assertIn('box.addEventListener("pointerdown", skip)', code)
        self.assertIn("root.inert = true", code)

    def test_game_pixels_dissolve_into_the_field(self):
        code = read("static/play-title.js")
        self.assertIn("function mosaic(", code)
        self.assertIn('kick: function () { return { S: S', read("static/play-field.js"))


class HowToPlayTests(unittest.TestCase):
    """Owner 2026-11-29: make it clear how the game works."""

    def test_the_title_says_what_the_game_is(self):
        code = read("static/play-title.js")
        self.assertIn("DAILY NFL TRIVIA", code)
        self.assertIn("The rarer your answer, the bigger the play.", code)

    def test_rules_match_the_real_game(self):
        from engine import daily_drive as dd
        got = node("console.log(JSON.stringify(DDTitle._.how));")
        self.assertEqual([[t[0], t[1]] for t in got["tiers"]], [[dd.TIERS[i][0], dd.TIERS[i][1]] for i in range(1, 7)])
        bank = json.loads(read("engine/dd_classics/first-overall-pick-2000.json"))
        self.assertEqual(got["q"], bank["text"])
        tier = {a["name"]: a["tier"] for a in bank["answers"]}
        self.assertEqual((tier[got["easy"]], tier[got["rare"]]), (1, 6))
        code = read("static/play-title.js")
        self.assertIn("You get 25 seconds", code)
        self.assertIn("ANSWER_MS = 25000", read("static/play.js"))
        self.assertIn("7 plays a day, 700 yards max", code)

    def test_shown_once_before_the_first_kickoff(self):
        code = read("static/play-title.js")
        self.assertIn('btn.addEventListener("click", tap)', code)
        self.assertIn("!seen()) how(true); else begin();", code)

    def test_no_other_games_name_in_the_app(self):
        for f in ("static/play-title.js", "static/play.js", "static/play.html"):
            self.assertNotIn("krillion", read(f).lower())


class KickTests(unittest.TestCase):
    def test_kick_runs_in_order_and_meets_the_ball(self):
        got = node("var f=[]; for (var t=0;t<2.2;t+=1/60) f.push(DDTitle._.kickFrame(t)); console.log(JSON.stringify({f:f,n:DDTitle._.frames.length}));")
        f = got["f"]
        self.assertEqual(f[0], -1)                                   # not on screen yet
        self.assertEqual(f, sorted(f))                               # never jumps backwards
        self.assertLessEqual(max(b - a for a, b in zip(f, f[1:])), 1)  # and never skips a frame
        self.assertIn(31, f)
        self.assertEqual(max(f), got["n"] - 1)


class ReturnTests(unittest.TestCase):
    """Owner 2026-11-29: the kickoff lands in the green team's hands, they run it back to the 5, and the drive starts there."""

    def _drive(self, *tiers):
        js = read("static/play.js")
        fn = js[js.index("  function driveState(tiers) {"):js.index("  function posText(p)")]
        run = "var TIER={1:['',10],2:['',15],3:['',30],4:['',60],5:['',85],6:['',100]};" + fn + f"console.log(JSON.stringify(driveState({json.dumps(list(tiers))})));"
        r = subprocess.run(["node", "-e", run], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr[-400:])
        return json.loads(r.stdout)

    def test_drive_starts_at_the_own_five(self):
        self.assertEqual(self._drive(), {"yards": 0, "p": 5, "down": 1, "dist": 10, "td": 0, "fd": 15})

    def test_yards_are_untouched_and_the_goal_line_is_95_away(self):
        self.assertEqual({k: self._drive(5)[k] for k in ("yards", "p", "td")}, {"yards": 85, "p": 90, "td": 0})
        self.assertEqual({k: self._drive(5, 1)[k] for k in ("yards", "p", "td")}, {"yards": 95, "p": 0, "td": 1})
        self.assertEqual({k: self._drive(6)[k] for k in ("yards", "p", "td")}, {"yards": 100, "p": 5, "td": 1})

    def test_a_perfect_game_is_still_seven_touchdowns(self):
        self.assertEqual({k: self._drive(*[6] * 7)[k] for k in ("yards", "td")}, {"yards": 700, "td": 7})

    def test_the_return_is_posed_by_the_title_and_ends_where_the_game_starts(self):
        code = read("static/play-title.js")
        self.assertIn("var LOS = 5", code)
        self.assertIn('g.held = "rb"', code)
        self.assertIn("rb: [[0, -6.2], [0, -6.2], [2, 5]]", code)
        self.assertIn("if (R && R.fn) R.fn(dt);", read("static/play-field.js"))
        self.assertIn("o.field.setScene(LOS, LOS + 10", code[code.index("function finish()"):])       # skipping lands on the same spot


class NewDayTests(unittest.TestCase):
    def test_day_turns_over_at_midnight_eastern(self):
        got = node("var d=DDTitle._; console.log(JSON.stringify(["
                   "d.etDate(Date.parse('2026-11-30T04:59:59Z')), d.etDate(Date.parse('2026-11-30T05:00:00Z')),"      # standard time
                   "d.etDate(Date.parse('2027-07-01T03:59:59Z')), d.etDate(Date.parse('2027-07-01T04:00:00Z')),"      # daylight time
                   "d.left(Date.parse('2026-11-30T04:59:00Z')), d.clockText(11529)]));")
        self.assertEqual(got, ["2026-11-29", "2026-11-30", "2027-06-30", "2027-07-01", 60, "3:12:09"])

    def test_drive_number(self):
        self.assertEqual(node("console.log(JSON.stringify([DDTitle.dayNumber('2026-11-16'), DDTitle.dayNumber('2026-12-01')]));"), [1, 16])

    def test_a_page_left_open_reloads_but_never_mid_game(self):
        code = """
        var out=[], mode='intro', reloads=0, now=Date.parse('2026-12-01T04:59:00Z');
        Date.now=function(){return now}; global.location={reload(){reloads++}};
        var app={getAttribute(){return mode}, querySelector(){return null}};
        global.document.getElementById=function(id){return id==='app'?app:null}; global.document.addEventListener=function(){}; global.window.addEventListener=function(){};
        var fn; global.setInterval=function(f){fn=f; return 1};
        DDTitle.watch('2026-11-30'); fn(); out.push(reloads);
        now=Date.parse('2026-12-01T05:00:01Z');
        mode='play'; fn(); out.push(reloads); mode='kick'; fn(); out.push(reloads); mode='result'; fn(); out.push(reloads);
        mode='intro'; fn(); out.push(reloads); console.log(JSON.stringify(out));"""
        self.assertEqual(node(code), [0, 0, 0, 0, 1])

class AppTitleScreenTests(unittest.TestCase):
    """Owner 2026-12-15: the old slogan is gone, and the iOS welcome screen is this title screen."""

    def test_old_slogan_is_gone_everywhere_it_showed(self):
        for f in ("static/landing.js", "ios/LineupLab/Auth/WelcomeView.swift"):
            self.assertNotIn("Play football every day", read(f), f)
            self.assertNotIn("Win your league on Sunday", read(f), f)
        self.assertIn("Set the lineup that wins.", read("ios/LineupLab/Auth/WelcomeView.swift"))
        self.assertIn('aria-label="Set the lineup that wins."', read("static/landing.js"))

    def test_app_play_button_opens_the_drive_at_the_kickoff(self):
        self.assertIn('"/play?kick=1"', read("ios/LineupLab/Views/GuestDriveView.swift"))
        self.assertIn("kick=1", read("static/play-title.js"))
        for name in ("TitleArt", "TitleArtShort"):
            self.assertTrue(os.path.isfile(os.path.join(ROOT, "ios/LineupLab/Assets.xcassets", name + ".imageset", name + ".png")), name)


if __name__ == "__main__":
    unittest.main()
