"""The sample league: real screens for a visitor with no account. Read-only, no database, no real user's data, cheap."""
import datetime as dt
import json
import os
import re
import shutil
import subprocess
import time
import unittest
from unittest import mock

import pandas as pd
from fastapi.testclient import TestClient

import server
from engine import db, locks, pregame, sample_league, sleeper

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ET = locks.ET
GETS = ("/api/sample/myteam", "/api/sample/startsit/suggestions", "/api/sample/startsit/labs-choice",
        "/api/sample/waivers/engine", "/api/sample/preview")


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


def schedule(weeks):
    """weeks: {week: [(date, time, scored)]}"""
    rows = [{"season": 2026, "week": w, "game_type": "REG", "gameday": d, "gametime": t, "home_team": "A%d" % i, "away_team": "B%d" % i,
             "home_score": 20.0 if s else None, "away_score": 10.0 if s else None}
            for w, games in weeks.items() for i, (d, t, s) in enumerate(games)]
    return pd.DataFrame(rows)


def pool():
    out = []
    for pos, n in (("QB", 40), ("RB", 80), ("WR", 100), ("TE", 40)):
        for i in range(n):
            # season average falls steadily; this week's value disagrees with it here and there
            out.append({"id": f"{pos}{i:03d}", "position": pos, "ppg": 25 - i * 0.2, "value": 25 - i * 0.2 + (6 if i % 7 == 3 else 0)})
    return out


class Week(unittest.TestCase):
    now = dt.datetime(2026, 12, 21, 20, 0, tzinfo=ET)

    def test_a_week_mostly_played_is_skipped_and_the_end_of_the_season_is_said(self):
        done = [("2026-12-20", "13:00", True)] * 3
        ahead = [("2026-12-27", "13:00", False)] * 3
        self.assertEqual(sample_league.pick_week(schedule({15: done, 16: ahead}), self.now), (16, False))
        self.assertEqual(sample_league.pick_week(schedule({15: done + ahead[:1], 16: ahead}), self.now), (16, False))
        self.assertEqual(sample_league.pick_week(schedule({17: done, 18: done}), self.now), (18, True))

    def test_next_kickoff(self):
        s = schedule({16: [("2026-12-25", "13:00", False), ("2026-12-27", "13:00", False), ("2026-12-20", "13:00", True)]})
        self.assertEqual(sample_league.next_kickoff(s, 16, self.now).day, 25)
        self.assertIsNone(sample_league.next_kickoff(s, 16, self.now + dt.timedelta(days=30)))


class Draft(unittest.TestCase):
    def setUp(self):
        self.players = pool()
        self.rosters = sample_league.draft(self.players, {"QB": 18, "RB": 14, "WR": 13, "TE": 17})
        taken = {p["id"] for r in self.rosters for p in r}
        self.free = [p for p in self.players if p["id"] not in taken]

    def test_ten_full_legal_rosters_and_nobody_twice(self):
        size = len(sample_league.STARTING_SLOTS) + sample_league.BENCH
        self.assertEqual([len(r) for r in self.rosters], [size] * 10)
        ids = [p["id"] for r in self.rosters for p in r]
        self.assertEqual(len(ids), len(set(ids)))
        for r in self.rosters:
            self.assertNotIn("0", sample_league.usual_lineup(r))
            for pos, most in sample_league.MOST.items():
                self.assertLessEqual(sum(p["position"] == pos for p in r), most)

    def test_league_shapes_and_a_different_opponent_each_week(self):
        seen = set()
        for week in range(1, 10):
            lg = sample_league.assemble(2026, week, self.rosters, self.free)
            pairs = {}
            for m in lg["matchups"]:
                pairs.setdefault(m["matchup_id"], []).append(m["roster_id"])
            self.assertEqual(sorted(len(v) for v in pairs.values()), [2] * 5)
            seen.add(next(sum(v) - 1 for v in pairs.values() if 1 in v))
        self.assertEqual(len(seen), 9)
        self.assertEqual(lg["users"][0]["metadata"]["team_name"], "Sample Team")

    def test_a_player_who_cannot_play_is_never_in_the_usual_lineup(self):
        r = [dict(p) for p in self.rosters[0]]
        best = max((p for p in r if p["position"] == "RB"), key=lambda p: p["ppg"])
        best["can_play"] = False
        self.assertNotIn(best["id"], sample_league.usual_lineup(r))


class Preview(unittest.TestCase):
    team = {"nfl_week": 16, "my_team": {"players": [
        {"player_display_name": "A", "position": "QB", "recent_team": "DET", "PROJ": 20.0, "is_starter": True, "slot": "QB"},
        {"player_display_name": "B", "position": "QB", "recent_team": "NYG", "PROJ": 2.0, "is_starter": False}]}}

    @staticmethod
    def row(name, proj):
        return {"name": name, "position": "RB", "team": "NYG", "PROJ": proj}

    def test_biggest_change_then_closest_call_then_nothing(self):
        change = lambda d, n: {"delta_mean": d, "in_row": self.row(n, 12.0), "out_row": self.row("X", 10.0)}
        lab = {"before": {"projected": 100}, "changes": [change(1, "small"), change(3, "big")]}
        out = sample_league.preview(self.team, lab)
        self.assertEqual((out["call"]["kind"], out["call"]["start"]["name"]), ("change", "big"))
        self.assertEqual([s["name"] for s in out["starters"]], ["A"])
        lab = {"changes": [], "calls": [{"starter": self.row("keep", 9.0), "alt": self.row("alt", 8.8)}]}
        self.assertEqual(sample_league.preview(self.team, lab)["call"]["kind"], "close")
        over = sample_league.preview(self.team, {}, True)
        self.assertIsNone(over["call"])
        self.assertIsNone(over["projected"])


class Endpoints(unittest.TestCase):
    def setUp(self):
        server._RATE_BUCKETS.clear(); server._SAMPLE_CACHE.clear(); server._SAMPLE_COMPUTED.clear()
        server._SAMPLE_WEEK.update(at=time.time(), week=16, over=False)
        self.addCleanup(lambda: (server._RATE_BUCKETS.clear(), server._SAMPLE_CACHE.clear(),
                                 server._SAMPLE_WEEK.update(at=0.0, week=None, over=False)))
        self.kickoff = dt.datetime.now(ET) + dt.timedelta(days=2)
        for p in (mock.patch.object(server, "load_bundle", return_value={"schedule": None}),
                  mock.patch.object(sample_league, "league", return_value={}),
                  mock.patch.object(sample_league, "next_kickoff", side_effect=lambda *a: self.kickoff)):
            p.start(); self.addCleanup(p.stop)
        self.client = TestClient(server.app)

    def test_one_computation_is_shared_and_never_outlives_a_kickoff(self):
        calls = []
        with mock.patch.object(server, "api_my_team", side_effect=lambda **k: calls.append(k) or {"nfl_week": 16, "live_week": 16}):
            first = self.client.get("/api/sample/myteam")
            for _ in range(5):
                self.assertEqual(self.client.get("/api/sample/myteam").json(), first.json())
            self.assertEqual(len(calls), 1)
            self.assertIs(calls[0]["user"], server.SAMPLE_USER)
            self.assertIsNone(first.json()["live_week"])
            server._SAMPLE_CACHE.clear()
            self.kickoff = dt.datetime.now(ET) + dt.timedelta(seconds=0.15)
            self.client.get("/api/sample/myteam"); time.sleep(0.25); self.client.get("/api/sample/myteam")
            self.assertEqual(len(calls), 3)

    def test_each_address_is_limited(self):
        with mock.patch.object(server, "api_my_team", return_value={"nfl_week": 16}):
            codes = [self.client.get("/api/sample/myteam").status_code for _ in range(61)]
        self.assertEqual((codes[59], codes[60]), (200, 429))

    def test_the_sample_never_opens_the_database(self):
        with mock.patch.object(db, "_conn", side_effect=AssertionError("database touched")):
            self.assertIs(server._active_team(server.SAMPLE_USER), server.SAMPLE_TEAM)
            pregame.keep_in_memory("sample-test-key")
        self.assertIn("sample-test-key", pregame._MEMORY_ONLY)

    def test_only_the_servers_own_sample_user_gets_the_sample_team(self):
        with mock.patch.object(db, "get_active_team", return_value={"id": 7}) as real:
            self.assertEqual(server._active_team(dict(server.SAMPLE_USER)), {"id": 7})     # a look-alike is not it
        real.assert_called_once()

    def test_read_only_and_real_endpoints_still_need_an_account(self):
        for path in GETS:
            for method in ("post", "put", "delete"):
                self.assertIn(getattr(self.client, method)(path).status_code, (404, 405), path)
        for path in ("/api/myteam", "/api/startsit/suggestions", "/api/startsit/labs-choice", "/api/teams"):
            self.assertEqual(self.client.get(path).status_code, 401, path)
        self.assertEqual(self.client.post("/api/teams", json={"league_id": "sample", "roster_id": 1, "platform": "sleeper"}).status_code, 401)

    def test_sleeper_is_never_asked_for_the_sample_league(self):
        with mock.patch.object(sample_league, "response", return_value={"ok": 1}) as answer:
            self.assertEqual(sleeper._cached_get(f"{sleeper.SLEEPER_BASE}/league/sample/rosters", "x", 60), {"ok": 1})
        answer.assert_called_once()


@unittest.skipUnless(shutil.which("node"), "node not installed")
class FrontEnd(unittest.TestCase):
    def node(self, src):
        r = subprocess.run(["node", "-e", "const S=require(%s);" % json.dumps(os.path.join(ROOT, "static/sample.js")) + src],
                           capture_output=True, text=True, check=True)
        return json.loads(r.stdout)

    def test_only_listed_requests_leave_the_browser(self):
        out = self.node("""
          const p=(path,method,body)=>{const r=S.route(path,{method,body});return r.path||(r.error?"refused":"answered")};
          console.log(JSON.stringify([p("/api/myteam?week=3"),p("/api/startsit/labs-choice"),p("/api/waivers/engine"),
            p("/api/startsit","POST",'{"player_ids":["1","2"],"week":9}'),p("/api/player/00-1/ros"),p("/api/startsit/track","POST"),
            p("/api/teams","POST"),p("/api/teams/5","DELETE"),p("/api/settings"),p("/api/myteam","POST"),p("/api/trade","POST"),p("/api/league-chat")]));""")
        self.assertEqual(out[:6], ["/api/sample/myteam", "/api/sample/startsit/labs-choice", "/api/sample/waivers/engine",
                                   "/api/sample/startsit", "/api/player/00-1/ros", "answered"])
        self.assertEqual(out[6:], ["refused"] * 6)

    def test_the_address_decides(self):
        self.assertEqual(self.node("""console.log(JSON.stringify([S.isSample("?sample=1"),S.isSample("?sample=0"),S.isSample(""),
          S.tabFrom("?tab=waivers"),S.tabFrom("?tab=settings"),S.on]))"""), [True, False, False, "waivers", "myteam", False])

    def test_every_way_in_points_at_it_and_it_is_labeled(self):
        app, html = read("static/app.js"), read("static/index.html")
        self.assertIn('href="/?sample=1"', app[app.index("function renderGateAuth"):app.index("async function onGateAuthSuccess")])
        self.assertIn('href="/?sample=1"', app[app.index("function renderGateConnectLeague("):app.index("\nasync function main()")])
        self.assertEqual(len(re.findall(r'gate-sample" href="/\?sample=1', html)), 2)
        self.assertLess(html.index("/sample.js"), html.index("/app.js"))
        self.assertIn('"/sample.js"', read("static/sw.js"))
        js = read("static/sample.js")
        self.assertIn("Sample league</b>", js)
        self.assertIn("Connect your league</a>", js)


if __name__ == "__main__":
    unittest.main()
