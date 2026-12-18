"""Playoff Bracket: engine/bracket.py + GET /api/myteam/bracket with a mocked Sleeper bracket (finished, live, TBD),
and the markup/wiring of static/bracket.js. No network."""
import os
import re
import unittest
from unittest import mock

from fastapi.testclient import TestClient

import server
from engine import bracket, sleeper

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


TEAMS = {i: {"roster_id": i, "team_name": f"Team {i}", "avatar_url": None if i % 2 else f"https://sleepercdn.com/avatars/{i}"} for i in range(1, 7)}
ROSTERS = [{"roster_id": i, "settings": {"wins": 12 - i, "losses": i, "fpts": 1500 - i * 10, "fpts_decimal": 0, "fpts_against": 1300}} for i in range(1, 7)]
LEAGUE = {"league_id": "L1", "name": "Test League", "season": "2026", "status": "in_season",
          "settings": {"playoff_week_start": 15, "playoff_teams": 6, "playoff_round_type": 0}}

# 6 teams: seeds 1+2 have byes. Round 1 (week 15) done, round 2 (week 16) as given by each test, round 3 = final + 3rd place.
R1 = [{"r": 1, "m": 1, "t1": 3, "t2": 6, "w": 3, "l": 6, "t1_from": None, "t2_from": None, "p": None},
      {"r": 1, "m": 2, "t1": 4, "t2": 5, "w": 5, "l": 4, "t1_from": None, "t2_from": None, "p": None}]


def bracket_rows(r2_done):
    r2 = [{"r": 2, "m": 3, "t1": 1, "t2": 5, "w": 1 if r2_done else None, "l": 5 if r2_done else None, "t1_from": None, "t2_from": {"w": 2}, "p": None},
          {"r": 2, "m": 4, "t1": 2, "t2": 3, "w": 2 if r2_done else None, "l": 3 if r2_done else None, "t1_from": None, "t2_from": {"w": 1}, "p": None}]
    r3 = [{"r": 3, "m": 5, "t1": 1 if r2_done else None, "t2": 2 if r2_done else None, "w": None, "l": None, "t1_from": {"w": 3}, "t2_from": {"w": 4}, "p": 1},
          {"r": 3, "m": 6, "t1": 5 if r2_done else None, "t2": 3 if r2_done else None, "w": None, "l": None, "t1_from": {"l": 3}, "t2_from": {"l": 4}, "p": 3}]
    return R1 + r2 + r3


def feed(week_pts):
    return lambda lid, wk, *a, **k: [{"roster_id": r, "points": p} for r, p in week_pts.get(wk, {}).items()]


class Patched:
    def __init__(self, rows, nfl_week, pts, status="in_season"):
        league = dict(LEAGUE, status=status)
        snap = {"teams": list(TEAMS.values())}
        self.ps = [mock.patch.object(sleeper, "get_league", return_value=league), mock.patch.object(sleeper, "get_nfl_state", return_value={"season": "2026", "week": nfl_week}),
                   mock.patch.object(sleeper, "get_bracket", return_value=rows), mock.patch.object(sleeper, "get_rosters", return_value=ROSTERS),
                   mock.patch.object(sleeper, "league_snapshot", return_value=snap),
                   mock.patch.object(sleeper, "live_matchups", side_effect=feed(pts)), mock.patch.object(sleeper, "get_matchups", side_effect=feed(pts))]

    def __enter__(self):
        for p in self.ps:
            p.start()

    def __exit__(self, *a):
        for p in self.ps:
            p.stop()


PTS = {15: {3: 120.5, 6: 99.1, 4: 101.0, 5: 130.25}, 16: {1: 110.0, 5: 90.0, 2: 80.0, 3: 85.0}}


class EngineTests(unittest.TestCase):
    def test_finished_round_has_winners_scores_and_my_path(self):
        with Patched(bracket_rows(False), 16, PTS):
            d = bracket.build_sleeper("L1", 5)
        self.assertTrue(d["available"])
        r1, r2, r3 = d["rounds"]
        self.assertEqual((r1["label"], r1["status"], r1["week"]), ("Quarterfinals", "done", 15))
        m1 = r1["matchups"][0]
        self.assertEqual([t["score"] for t in m1["teams"]], [120.5, 99.1])
        self.assertEqual(m1["winner"], 3)
        self.assertTrue(m1["teams"][0]["won"] and m1["teams"][1]["lost"])
        self.assertEqual(d["my_path"], [2, 3])         # team 5 won m2 and plays m3
        self.assertTrue(d["alive"])
        self.assertEqual(r2["label"], "Semifinals")
        self.assertEqual(r3["label"], "Final")

    def test_live_round_shows_running_scores_and_flags_has_live(self):
        with Patched(bracket_rows(False), 16, PTS):
            d = bracket.build_sleeper("L1", 1)
        live = d["rounds"][1]
        self.assertEqual(live["status"], "live")
        self.assertTrue(d["has_live"])
        m3 = live["matchups"][0]
        self.assertEqual((m3["status"], m3["winner"]), ("live", None))
        self.assertEqual([t["score"] for t in m3["teams"]], [110.0, 90.0])
        self.assertTrue(m3["is_mine"] and m3["teams"][0]["is_mine"])

    def test_future_slots_stay_tbd_and_never_invent_a_winner(self):
        with Patched(bracket_rows(False), 16, PTS):
            d = bracket.build_sleeper("L1", 1)
        final = d["rounds"][2]["matchups"][0]
        self.assertEqual(final["place"], 1)
        self.assertEqual(final["status"], "tbd")
        for t, src in zip(final["teams"], ("Winner of match 3", "Winner of match 4")):
            self.assertTrue(t["tbd"])
            self.assertIsNone(t["name"])
            self.assertEqual(t["from"], src)
            self.assertIsNone(t["score"])
        self.assertIsNone(d["champion"])

    def test_champion_and_eliminated_run(self):
        rows = bracket_rows(True)
        rows[-2].update(w=1, l=2)
        with Patched(rows, 17, {**PTS, 17: {1: 140.0, 2: 120.0, 5: 70.0, 3: 60.0}}):
            d = bracket.build_sleeper("L1", 2)
        self.assertEqual(d["champion"]["roster_id"], 1)
        self.assertFalse(d["alive"])
        final = d["rounds"][2]["matchups"][0]
        self.assertEqual([t["score"] for t in final["teams"]], [140.0, 120.0])

    def test_before_playoffs_there_is_no_bracket(self):
        with Patched([], 10, {}):
            d = bracket.build_sleeper("L1", 1)
        self.assertFalse(d["available"])
        self.assertTrue(d["reason"])
        undecided = [dict(m, w=None, l=None) for m in R1]
        with Patched(undecided, 10, {}):
            self.assertFalse(bracket.build_sleeper("L1", 1)["available"])

    def test_two_week_final_leaves_scores_off_rather_than_guess(self):
        league = dict(LEAGUE, settings=dict(LEAGUE["settings"], playoff_round_type=1))
        with Patched(bracket_rows(True), 17, {**PTS, 17: {1: 50.0, 2: 40.0}}), mock.patch.object(sleeper, "get_league", return_value=league):
            d = bracket.build_sleeper("L1", 1)
        final = d["rounds"][2]["matchups"][0]
        self.assertTrue(all(t["score"] is None for t in final["teams"]))

    def test_seeds_follow_record(self):
        with Patched(bracket_rows(False), 16, PTS):
            d = bracket.build_sleeper("L1", 1)
        sides = {t["roster_id"]: t["seed"] for r in d["rounds"] for m in r["matchups"] for t in m["teams"] if not t["tbd"]}
        self.assertEqual(sides[1], 1)
        self.assertEqual(sides[6], 6)


class EndpointTests(unittest.TestCase):
    def setUp(self):
        server.app.dependency_overrides[server.require_user] = lambda: {"id": 1}
        server._RATE_BUCKETS.clear()
        self.client = TestClient(server.app)

    def tearDown(self):
        server.app.dependency_overrides.clear()

    def get(self, active, rows=None, week=16, pts=PTS, path="/api/myteam/bracket"):
        with mock.patch.object(server.db, "get_active_team", return_value=active), Patched(rows if rows is not None else bracket_rows(False), week, pts):
            return self.client.get(path)

    def test_sleeper_league_returns_rounds(self):
        r = self.get({"platform": "sleeper", "league_id": "L1", "roster_id": 5})
        self.assertEqual(r.status_code, 200, r.text)
        d = r.json()
        self.assertTrue(d["available"])
        self.assertEqual([x["label"] for x in d["rounds"]], ["Quarterfinals", "Semifinals", "Final"])
        self.assertEqual(d["my_roster_id"], 5)

    def test_espn_league_gets_a_clean_unavailable(self):
        r = self.get({"platform": "espn", "league_id": "9", "roster_id": 1})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json(), {"available": False, "reason": "Bracket unavailable for this league."})

    def test_not_in_playoffs_is_unavailable_not_half_built(self):
        r = self.get({"platform": "sleeper", "league_id": "L1", "roster_id": 1}, rows=[], week=9)
        d = r.json()
        self.assertFalse(d["available"])
        self.assertNotIn("rounds", d)

    def test_no_league_connected_is_a_400(self):
        r = self.get(None)
        self.assertEqual(r.status_code, 400)

    def test_sleeper_failure_is_a_502_not_an_empty_bracket(self):
        with mock.patch.object(server.db, "get_active_team", return_value={"platform": "sleeper", "league_id": "L1", "roster_id": 1}), \
             mock.patch.object(sleeper, "get_league", side_effect=RuntimeError("down")):
            r = self.client.get("/api/myteam/bracket")
        self.assertGreaterEqual(r.status_code, 500)

    def test_bad_which_is_rejected(self):
        self.assertEqual(self.get({"platform": "sleeper", "league_id": "L1", "roster_id": 1}, path="/api/myteam/bracket?which=x").status_code, 422)

    def test_requires_sign_in(self):
        server.app.dependency_overrides.clear()
        self.assertEqual(TestClient(server.app).get("/api/myteam/bracket").status_code, 401)


class MarkupTests(unittest.TestCase):
    JS, CSS, HTML, APP = read("static/bracket.js"), read("static/style.css"), read("static/index.html"), read("static/app.js")

    def test_script_is_loaded_after_app_and_served(self):
        self.assertLess(self.HTML.index('<script src="/app.js">'), self.HTML.index('<script src="/bracket.js">'))
        self.assertIn('"bracket.js"', read("server.py"))
        self.assertIn("PlayoffBracket.mount(content, data, activeTeam())", self.APP)

    def test_entry_appears_only_after_data_and_in_playoffs(self):
        js = self.JS
        self.assertIn("wk <= reg) return", js)
        self.assertIn('team.platform === "espn"', js)
        self.assertIn("!d.available", js)               # unavailable: no card
        self.assertLess(js.index("fetchBracket(\"winners\").then"), js.index('slot.innerHTML = `<button type="button" class="pb-entry'))

    def test_sheet_is_accessible(self):
        for needle in ('role="dialog"', 'aria-modal="true"', 'aria-label="Close bracket"', 'e.key === "Escape"', 'role="tablist"', "pb-chips"):
            self.assertIn(needle, self.JS)

    def test_every_user_string_is_escaped(self):
        # interpolations into HTML templates must go through esc()/avatar()/sc(); names and reasons are API text
        js = "\n".join(l for l in self.JS.splitlines() if not l.strip().startswith("const aria"))   # aria is escaped where used
        for m in re.finditer(r"\$\{([^}]*)\}", js):
            expr = m.group(1)
            if "t.name" in expr or "d.league_name" in expr or "reason" in expr or "t.from" in expr:
                self.assertTrue("esc(" in expr, expr)

    def test_motion_is_transform_opacity_and_respects_reduced_motion(self):
        css = self.CSS[self.CSS.index("/* ---- Playoff Bracket"):]
        self.assertIn("@media (prefers-reduced-motion: reduce)", css)
        self.assertIn("reduced()", self.JS)
        self.assertIn("scroll-snap-type: x proximity", css)
        self.assertNotRegex(css, r"animation:[^;]*\b(width|height|left|top)\b")

    def test_phone_and_desktop_layouts_exist(self):
        css = self.CSS[self.CSS.index("/* ---- Playoff Bracket"):]
        self.assertIn("@media (min-width: 900px)", css)
        self.assertIn("width: min(80vw, 300px)", css)


if __name__ == "__main__":
    unittest.main()
