"""Regression tests for the review batch 1 fixes (news image junk filter, weather emoji, bracket alive/TTL/rate bucket,
dd_names lock, no-cache theme scripts, in-app team chip, bracket.js focus/epoch/cache/ResizeObserver)."""
import json
import os
import shutil
import subprocess
import threading
import unittest
from unittest import mock

from fastapi.testclient import TestClient

import server
from engine import bracket, dd_names, sleeper
from tests.test_playoff_bracket import PTS, Patched, bracket_rows

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


def run_app_js(body):
    """Runs `body` with the news-image filter and weatherEmoji lifted out of static/app.js (node)."""
    src = read("static/app.js")
    a, b = src.index("const NEWS_IMG_MIN_W"), src.index("function newsImgGiveUp")
    c, d = src.index("function weatherEmoji"), src.index("// `ctx` (optional, from the row)")
    code = ("const window = { location: { origin: 'https://app.test' } };\n" + src[a:b] + src[c:d] +
            "\nconsole.log(JSON.stringify((() => { " + body + " })()));")
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return json.loads(r.stdout)


@unittest.skipUnless(shutil.which("node"), "node is not installed")
class NewsImageTests(unittest.TestCase):
    def test_real_photo_under_junk_looking_folders_is_kept(self):
        out = run_app_js("""return [
          newsImageOk(1200, 700, "https://cdn.x.com/dims4/default/abc123/2147483647/strip/true/crop/1200x700/photo.jpg?w=1200"),
          newsImageOk(1200, 700, "https://cdn.x.com/brand/icon/generic/stadium-shot.jpg"),
        ];""")
        self.assertEqual(out, [True, True])

    def test_junk_filenames_are_still_rejected(self):
        out = run_app_js("""return ["logo.png", "team-LOGO-big.jpg", "placeholder.jpg", "favicon.ico", "sprite.png", "avatar_1.jpg",
          "blank.gif", "spacer.gif", "noimage.jpg"].map((f) => newsImageOk(1200, 700, "https://cdn.x.com/a/b/" + f + "?x=1#h"));""")
        self.assertEqual(out, [False] * 9)


@unittest.skipUnless(shutil.which("node"), "node is not installed")
class WeatherTests(unittest.TestCase):
    def test_scoreboard_percent_is_not_millimetres(self):
        out = run_app_js("""return [
          weatherEmoji({ temp: 60, wind: 5, precip: 30, summary: "Cloudy" }),
          weatherEmoji({ temp: 60, wind: 5, precip: 59, summary: "" }),
          weatherEmoji({ temp: 60, wind: 5, precip: 60, summary: "" }),
          weatherEmoji({ temp: 60, wind: 5, precip: 10, summary: "Rain showers" }),
          weatherEmoji({ temp: 60, wind: 5, precip_mm: 2.5 }),
          weatherEmoji({ temp: 60, wind: 5, precip_mm: 0, snow_cm: 0 }),
        ].map((x) => x && x.emoji);""")
        self.assertEqual(out[0], None)                      # 30% chance is not rain (and not a claim of dry either)
        self.assertEqual(out[1], None)
        self.assertEqual(out[2], "🌧️")
        self.assertEqual(out[3], "🌧️")
        self.assertEqual(out[4], "🌧️")                      # forecast millimetres still count
        self.assertEqual(out[5], "🌤️")


class BracketEngineTests(unittest.TestCase):
    def test_semifinal_loser_is_not_alive_and_has_no_final_next(self):
        rows = bracket_rows(True)
        rows[-2].update(w=1, l=2)                        # title game decided
        with Patched(rows, 17, {**PTS, 17: {1: 140.0, 2: 120.0, 5: 70.0, 3: 60.0}}):
            d = bracket.build_sleeper("L1", 5)           # team 5 lost the semi, plays 3rd place (p=3)
        self.assertEqual(d["my_path"][-1], 6)
        self.assertFalse(d["alive"])

    def test_semifinal_loser_before_the_third_place_game_finishes_is_still_out(self):
        with Patched(bracket_rows(True), 17, {**PTS, 17: {5: 70.0, 3: 60.0}}):
            d = bracket.build_sleeper("L1", 3)           # team 3 lost the semi; the 3rd-place game is undecided
        self.assertIs(d["alive"], False)

    def test_title_path_team_stays_alive(self):
        with Patched(bracket_rows(True), 17, {**PTS}):
            d = bracket.build_sleeper("L1", 1)
        self.assertTrue(d["alive"])

    def test_losers_bracket_keeps_old_behavior(self):
        rows = [dict(m, p=None) for m in bracket_rows(False)]
        with Patched(rows, 16, PTS):
            d = bracket.build_sleeper("L1", 5, which="losers")
        self.assertTrue(d["alive"])

    def _calls(self, week_now):
        live, old = mock.Mock(side_effect=lambda *a, **k: []), mock.Mock(side_effect=lambda *a, **k: [])
        with Patched(bracket_rows(False), week_now, PTS), mock.patch.object(sleeper, "live_matchups", live), \
             mock.patch.object(sleeper, "get_matchups", old):
            bracket.build_sleeper("L1", 1)
        return live, old

    def test_recent_weeks_use_the_live_ttl_and_older_weeks_the_long_cache(self):
        live, old = self._calls(17)                      # rounds are weeks 15, 16, 17
        self.assertEqual([c.args[1] for c in live.call_args_list], [16, 17])
        self.assertEqual([c.args[1] for c in old.call_args_list], [15])
        self.assertEqual(old.call_args_list[0].kwargs.get("ttl"), 3600)


class ServerTests(unittest.TestCase):
    def test_labs_choice_js_is_served_no_cache(self):
        r = TestClient(server.app).get("/labs-choice.js")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.headers.get("cache-control"), "no-cache")

    def test_bracket_has_its_own_rate_bucket(self):
        server._RATE_BUCKETS.clear()
        server.app.dependency_overrides[server.require_user] = lambda: {"id": 1}
        try:
            c = TestClient(server.app, raise_server_exceptions=False)
            with mock.patch.object(server.db, "get_active_team", return_value={"platform": "espn", "league_id": "9", "roster_id": 1}):
                for _ in range(20):
                    self.assertEqual(c.get("/api/myteam/bracket").status_code, 200)
                self.assertEqual(c.get("/api/myteam/bracket").status_code, 429)
                # the live feed bucket is untouched by bracket calls
                self.assertNotEqual(c.get("/api/myteam/live").status_code, 429)
        finally:
            server.app.dependency_overrides.clear()
            server._RATE_BUCKETS.clear()

    def test_startup_warms_the_names_list_in_a_thread(self):
        src = read("server.py")
        self.assertIn("threading.Thread(target=dd_names.all_names", src)


class DdNamesLockTests(unittest.TestCase):
    def test_cold_burst_builds_once(self):
        dd_names._CACHE.clear()
        calls = []
        gate = threading.Event()

        def slow_build(*a, **k):
            calls.append(1)
            gate.wait(0.2)
            return ["A B"]

        with mock.patch.object(dd_names, "build", slow_build):
            ts = [threading.Thread(target=dd_names.all_names) for _ in range(8)]
            [t.start() for t in ts]
            [t.join() for t in ts]
        dd_names._CACHE.clear()
        self.assertEqual(len(calls), 1)


class ThemeAndBracketJsTests(unittest.TestCase):
    THEME, BR, CSS, APP = read("static/theme.js"), read("static/bracket.js"), read("static/style.css"), read("static/app.js")

    def test_in_app_team_chip_is_not_docked_and_shows_on_my_team_only(self):
        self.assertIn('classList.contains("in-app")', self.THEME)
        self.assertIn("!inApp && !el._docked", self.THEME)
        self.assertIn("html.in-app #team-hero { display: none; }", self.CSS)
        self.assertIn("html.in-app.tab-myteam #team-hero:not(:empty)", self.CSS)
        self.assertIn('classList.toggle("tab-myteam", tab === "myteam")', self.APP)

    def test_mount_never_resets_the_cache_while_open_and_keys_it_by_league_week(self):
        self.assertIn("if (!PB.open && PB.key !== key) { PB.cache = {}", self.BR)
        self.assertNotIn("    PB.cache = {};\n    fetchBracket", self.BR)

    def test_switch_which_bumps_epoch_only_on_success(self):
        body = self.BR[self.BR.index("async function switchWhich"):self.BR.index("function schedule")]
        self.assertNotIn("= ++PB.epoch", body)
        self.assertLess(body.index("showToast"), body.index("PB.epoch++"))

    def test_paint_restores_focus_and_tab_trap_recovers_outside_focus(self):
        self.assertIn("focusSelector(ae)", self.BR)
        self.assertIn("data-jump", self.BR[self.BR.index("function focusSelector"):self.BR.index("function paint")])
        self.assertIn("!overlay.contains(document.activeElement)", self.BR)

    def test_resize_observer_skips_the_first_callback(self):
        body = self.BR[self.BR.index("new ResizeObserver"):self.BR.index("PB.ro.observe")]
        self.assertIn("lw === -1", body)
        self.assertIn("return;", body)


if __name__ == "__main__":
    unittest.main()
