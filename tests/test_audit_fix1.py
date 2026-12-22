"""Audit fixes 1: Live tab paints before the roster, Start/Sit placeholder and layout, Compare empty state, My Team final label."""
import json
import os
import re
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


class LiveTabPaintsFirst(unittest.TestCase):
    def test_scoreboard_renders_before_roster_and_boxes_load(self):
        js = read("static/live.js")
        load = js[js.index("async function load(quiet)"):js.index("// ------------------------------------------------------------ deep dive")]
        self.assertNotIn("await loadRoster()", load)
        self.assertNotIn("await loadBoxes()", load)
        first_render = load.index("renderGrid(!quiet)")
        self.assertLess(load.index('await api("/api/live-scores")'), first_render)
        self.assertLess(first_render, load.index("loadRoster()"))
        self.assertIn("renderGrid(false)", load)                       # the quiet re-render once roster and boxes are in
        self.assertLess(load.index("loadRoster()"), load.index("loadBoxes()"))   # boxes need the roster's team counts


class StartSitPlaceholderAndLayout(unittest.TestCase):
    def setUp(self):
        self.lc = read("static/labs-choice.js")
        self.css = read("static/style.css")

    def test_placeholder_says_what_is_happening_and_headshots_are_capped(self):
        self.assertIn("Lab is picking your lineup", self.lc)
        self.assertIn('waitForImages(el.querySelectorAll("img"), 1500)', self.lc)
        self.assertIn("timeoutMs == null ? 1500", self.lc)
        self.assertIn(".lc-skel-txt", self.css)

    def test_nothing_to_change_is_one_text_column_beside_the_gauge(self):
        board = self.lc[self.lc.index("function board(res)"):self.lc.index("function homeTough")]
        self.assertIn('class="lc-grid lc-vgrid"', board)
        vt = board[board.index('lc-vtext"'):]
        for part in ("why", "cardHost", "actions", "foot"):
            self.assertIn(part, vt.split("sideCol")[0])
        self.assertIn(".lc-vtext { display: contents; }", self.css)
        self.assertRegex(self.css, r"\.lc-vtext \{ display: flex; flex-direction: column; justify-content: center")

    def test_synced_lineup_never_cuts_a_name_and_uses_the_full_width(self):
        self.assertIn("minmax(min(260px, 100%), 1fr)", self.css)
        self.assertIn(".ss-main:has(> #ss-tough[hidden])", self.css)
        self.assertRegex(self.css, r"\.sst-slot-name \.pn-name \{[^}]*overflow: visible")
        self.assertRegex(self.css, r"\.sst-slot-name \.sst-game \{[^}]*white-space: normal")

    def test_team_strip_hidden_only_for_the_synced_lineup_under_the_verdict_card(self):
        self.assertIn("#ss-lineup-advisor:has(.lc) ~ .ss-main .sst-hero.synced .sst-top { display: none; }", self.css)
        self.assertIn('host.classList.toggle("synced", mine === model.synced)', read("static/ss-team.js"))


class CompareEmptyState(unittest.TestCase):
    def test_no_pair_hides_step_one_and_says_why(self):
        js = read("static/app.js")
        self.assertIn("Every game on your roster is final or locked this week. Compare opens again when next week's games are set.", js)
        chips = js[js.index("function renderStartSitChips"):js.index("// Real numbers turned into a sentence")]
        self.assertLess(chips.index("!options.length"), chips.index("Step 1: tap the first player."))


class MyTeamFinalLabel(unittest.TestCase):
    def view(self, team, lt):
        js = read("static/app.js")
        fn = js[js.index("function liveTeamView(team, lt)"):js.index("// The small line under each player")]
        code = "const FMT = {}; %s console.log(JSON.stringify(liveTeamView(%s, %s)));" % (fn, json.dumps(team), json.dumps(lt))
        r = subprocess.run(["node", "-e", code], capture_output=True, text=True, timeout=10)
        self.assertEqual(r.returncode, 0, r.stderr[-600:])
        return json.loads(r.stdout)

    def test_all_starters_final_is_final_with_no_projection_even_if_scoreboard_says_live(self):
        team = {"total_proj": 101.2, "players": [{"is_starter": True, "final": True}, {"is_starter": True, "final": True}, {"is_starter": True, "empty": True}]}
        lt = {"points_total": 98.4, "live_proj_total": 101.0, "final": False, "players": [{"game_state": "in"}]}
        v = self.view(team, lt)
        self.assertEqual((v["state"], v["main"], v["sub"]), ("post", 98.4, None))

    def test_a_game_still_to_play_stays_live(self):
        team = {"total_proj": 101.2, "players": [{"is_starter": True, "final": True}, {"is_starter": True, "final": None}]}
        lt = {"points_total": 50.0, "live_proj_total": 101.0, "final": False, "players": [{"game_state": "post"}, {"game_state": "pre"}]}
        v = self.view(team, lt)
        self.assertEqual(v["state"], "in")
        self.assertEqual(v["sub"], 101.0)


if __name__ == "__main__":
    unittest.main()
