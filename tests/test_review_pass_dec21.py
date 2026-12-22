"""Review pass, Dec 21: finished weeks read as finished, phone tables show names and numbers, navy logos are visible."""
import json
import os
import re
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


def node(src):
    return json.loads(subprocess.run(["node", "-e", src], capture_output=True, text=True, check=True).stdout)


class FinishedWeeks(unittest.TestCase):
    def test_week_is_final_only_when_both_teams_are_done(self):
        js = read("static/app.js")
        fn = js[js.index("function myTeamWeekLabel(data)"):js.index("async function loadMyTeam(")]
        out = node(fn + """
          const p = (final, extra) => ({ is_starter: true, final, ...extra });
          const t = (...players) => ({ players });
          console.log(JSON.stringify([
            myTeamWeekLabel({ my_team: t(p(true)), opponent: t(p(null)) }),
            myTeamWeekLabel({ my_team: t(p(true)), opponent: t(p(true), p(null, { on_bye: true })) }),
            myTeamWeekLabel({ my_team: t(p(null)), opponent: t(p(true)) }),
            myTeamWeekLabel({ my_team: t(p(true)), opponent: null }),
          ]))""")
        self.assertIn("opponent still has some left", out[0])
        self.assertNotIn("final", out[0])
        self.assertIn("final", out[1])
        self.assertIn("in progress", out[2])
        self.assertIn("final", out[3])

    def test_verdict_card_never_calls_a_real_score_projected(self):
        js = read("static/labs-choice.js")
        fn = js[js.index("function lineupState("):js.index("function gameToday(")]
        out = node(fn + """
          const res = (locked) => ({ lineup: [{ player_id: "a" }, { player_id: "b" }, { player_id: null }], locked_slots: Array(locked).fill("WR") });
          const r = (a, b) => ({ a: { final: a }, b: { final: b } });
          console.log(JSON.stringify([
            lineupState(res(0), r(null, null), 0), lineupState(res(1), r(true, null), 0), lineupState(res(2), r(true, null), 0),
            lineupState(res(2), r(true, true), 0), lineupState(res(1), r(true, null), 1), lineupState({ lineup: [] }, {}, 0),
          ]))""")
        self.assertEqual([o["phase"] for o in out], ["open", "open", "locked", "final", "open", "open"])
        self.assertEqual([o["points"] for o in out[:4]],
                         ["projected points", "actual + projected", "actual + projected", "final points"])
        self.assertIn("Your lineup is locked", js)
        self.assertIn("Your games are final", js)


class PhoneTablesAndLogos(unittest.TestCase):
    def test_names_wrap_with_the_team_tag_and_the_waiver_bar_is_gone_on_phones(self):
        css = read("static/style.css").split("/* Review pass, Dec 21 */")[1]
        self.assertIn(".wv-table .score-bar { display: none; }", css)
        self.assertRegex(css, r"\.pn-team\) \{ display: inline; white-space: normal; overflow: visible; \}")

    def test_navy_logos_use_the_version_made_for_dark_backgrounds(self):
        themes = read("static/team-themes.js")
        for team in ("nyg", "lar"):
            self.assertIn(f"/nfl/500-dark/{team}.png", themes)
            self.assertNotIn(f"/nfl/500/{team}.png", themes)
        for f in ("static/app.js", "static/stats.js"):
            self.assertRegex(read(f), re.escape("(nyg|lar)"))

    def test_bottom_bar_only_recenters_when_the_tab_changes(self):
        js = read("static/skin.js")
        self.assertIn("strip.dataset.tab !== tab", js)
        self.assertIn('strip.dataset.tapped ? "smooth" : "auto"', js)


class ScriptsRefreshAfterADeploy(unittest.TestCase):
    def test_every_script_on_the_page_is_served_no_cache(self):
        from fastapi.testclient import TestClient
        import server
        client = TestClient(server.app)
        scripts = re.findall(r'<script[^>]* src="(/[^"?]+\.js)', read("static/index.html"))
        self.assertIn("/moves.js", scripts)
        for src in scripts:
            r = client.get(src)
            self.assertEqual((r.status_code, r.headers.get("cache-control")), (200, "no-cache"), src)


class NoMergeLeftovers(unittest.TestCase):
    def test_no_conflict_markers_in_shipped_files(self):
        files = [os.path.join(d, f) for top in ("static", "engine") for d, _, fs in os.walk(os.path.join(ROOT, top))
                 for f in fs if f.endswith((".js", ".css", ".html", ".py"))] + [os.path.join(ROOT, "server.py")]
        for path in files:
            with open(path) as f:
                self.assertIsNone(re.search(r"^(<{7} |={7}$|>{7} )", f.read(), re.M), path)


if __name__ == "__main__":
    unittest.main()
