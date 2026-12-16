"""A rush of visitors: one upstream call per expired entry, saved copies when a league site is slow or down,
a cap on heavy computations, and a health check that never waits for a worker thread."""
import inspect
import json
import os
import subprocess
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

import requests

import server
from engine import boxscore, flight, live_scores, sleeper, tools

ROOT = Path(__file__).resolve().parent.parent
URL = "https://api.sleeper.app/v1/league/1/rosters"


class _Resp:
    def __init__(self, payload):
        self._p = payload

    def raise_for_status(self):
        pass

    def json(self):
        return self._p


def _together(n, fn):
    """fn() on n threads at once; the results, or the exception each raised."""
    out, gate = [None] * n, threading.Barrier(n)

    def run(i):
        gate.wait()
        try:
            out[i] = fn()
        except Exception as e:
            out[i] = e

    threads = [threading.Thread(target=run, args=(i,)) for i in range(n)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(10)
    return out


def _slow(payload, seconds=0.2):
    def get(*a, **kw):
        time.sleep(seconds)
        return _Resp(payload)
    return get


class SleeperUnderLoad(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        p = mock.patch.object(sleeper, "_json_cache_path", lambda name: os.path.join(self.tmp, f"{name}.json"))
        p.start()
        self.addCleanup(p.stop)
        for store in (sleeper._MEM, sleeper._FAILED):
            store.clear()
            self.addCleanup(store.clear)

    def _save(self, name, data, age):
        path = os.path.join(self.tmp, f"{name}.json")
        with open(path, "w") as f:
            json.dump(data, f)
        os.utime(path, (time.time() - age, time.time() - age))

    def _get(self, ttl=60, **kw):
        return sleeper._cached_get(URL, "rosters_1", ttl, **kw)

    def test_twenty_visitors_at_once_make_one_call(self):
        with mock.patch.object(sleeper.requests, "get", side_effect=_slow(["new"])) as get:
            out = _together(20, self._get)
        self.assertEqual(out, [["new"]] * 20)
        self.assertEqual(get.call_count, 1)
        self.assertEqual(os.listdir(self.tmp), ["rosters_1.json"])      # written whole, no temp file left

    def test_visitors_take_the_just_expired_copy_while_one_refreshes(self):
        self._save("rosters_1", ["old"], age=120)
        with mock.patch.object(sleeper.requests, "get", side_effect=_slow(["new"], 0.5)) as get:
            started = threading.Thread(target=self._get)
            started.start()
            time.sleep(0.1)
            t = time.time()
            self.assertEqual(self._get(), ["old"])
            self.assertLess(time.time() - t, 0.3)
            started.join()
        self.assertEqual(get.call_count, 1)
        self.assertEqual(self._get(), ["new"])

    def test_a_failed_read_falls_back_on_the_saved_copy_and_is_not_repeated_at_once(self):
        self._save("rosters_1", ["old"], age=600)
        with mock.patch.object(sleeper.requests, "get", side_effect=requests.ConnectionError("down")) as get:
            self.assertEqual(self._get(), ["old"])
            self.assertEqual(self._get(), ["old"])
        self.assertEqual(get.call_count, 1)
        self.assertEqual(get.call_args.kwargs["timeout"], sleeper.STALE_TIMEOUT)

    def test_with_nothing_saved_the_failure_is_reported_once_to_everyone_without_queueing(self):
        def fail(*a, **kw):
            time.sleep(0.2)
            raise requests.Timeout("slow")

        with mock.patch.object(sleeper.requests, "get", side_effect=fail) as get:
            t = time.time()
            out = _together(10, self._get)
        self.assertTrue(all(isinstance(e, requests.Timeout) for e in out), out)
        self.assertEqual(get.call_count, 1)
        self.assertLess(time.time() - t, 1.0)          # not ten slow calls one after another

    def test_old_live_points_and_day_old_rosters_are_not_passed_off_as_current(self):
        with mock.patch.object(sleeper.requests, "get", side_effect=requests.ConnectionError("down")):
            self._save("rosters_1", ["old"], age=sleeper.LIVE_STALE_MAX + 60)
            with self.assertRaises(requests.ConnectionError):
                self._get(ttl=sleeper.LIVE_MATCHUP_TTL)
            sleeper._FAILED.clear()
            sleeper._MEM.clear()
            self._save("rosters_1", ["old"], age=24 * 60 * 60)
            with self.assertRaises(requests.ConnectionError):
                self._get()

    def test_a_forced_refresh_reports_its_failure(self):
        self._save("rosters_1", ["old"], age=10)
        with mock.patch.object(sleeper.requests, "get", side_effect=requests.ConnectionError("down")):
            with self.assertRaises(requests.ConnectionError):
                self._get(force=True)

    def test_memory_cache_stays_bounded(self):
        with mock.patch.object(sleeper, "MEM_MAX", 10):
            sleeper._remember("all_players", 0, {})
            for i in range(50):
                sleeper._remember(f"rosters_{i}", i + 1, [])
        self.assertLessEqual(len(sleeper._MEM), 10)
        self.assertIn("all_players", sleeper._MEM)
        self.assertIn("rosters_49", sleeper._MEM)


class ScoresUnderLoad(unittest.TestCase):
    def test_an_expired_scoreboard_is_fetched_once(self):
        saved = dict(live_scores._CACHE)
        self.addCleanup(live_scores._CACHE.update, saved)
        for at in (0, 1):                               # first ever fetch, then an expired one
            live_scores._CACHE.update(at=at, games=[])
            with mock.patch.object(live_scores.requests, "get", side_effect=_slow({"events": []})) as get:
                out = _together(15, live_scores.live_scoreboard)
            self.assertEqual(out, [[]] * 15)
            self.assertEqual(get.call_count, 1)

    def test_a_box_score_is_fetched_once(self):
        for store in (boxscore._CACHE, boxscore._RAW):
            store.clear()
            self.addCleanup(store.clear)
        with mock.patch.object(boxscore.requests, "get", side_effect=_slow({})) as get:
            _together(15, lambda: boxscore.game_boxscore("401000001"))
        self.assertEqual(get.call_count, 1)


class HeavyWork(unittest.TestCase):
    def test_no_more_than_the_slots_run_at_once(self):
        gate, running, peak, lock = flight.Gate(3, wait_seconds=10), [0], [0], threading.Lock()

        @gate.limit
        def work():
            with lock:
                running[0] += 1
                peak[0] = max(peak[0], running[0])
            time.sleep(0.05)
            with gate.hold():                            # asking again from inside must not deadlock
                pass
            with lock:
                running[0] -= 1
            return True

        self.assertEqual(_together(12, work), [True] * 12)
        self.assertEqual(peak[0], 3)

    def test_a_waiter_goes_ahead_rather_than_hang(self):
        gate = flight.Gate(1, wait_seconds=0.1)
        release = threading.Event()

        def hog():
            with gate.hold():
                release.wait(5)

        t = threading.Thread(target=hog)
        t.start()
        time.sleep(0.05)
        with gate.hold() as got:
            self.assertFalse(got)
        release.set()
        t.join()

    def test_my_team_and_the_trade_finder_are_gated(self):
        for fn in (tools.my_team, tools.my_team_espn, tools.trade_finder, tools.trade_finder_espn):
            self.assertTrue(hasattr(fn, "__wrapped__"), fn.__name__)

    def test_a_players_games_are_worked_out_once_for_everyone(self):
        bundle = {"season": 2026, "wk": None}
        with mock.patch.object(tools.history, "player_games", return_value=[]) as games:
            for _ in range(3):
                tools._scored_games("00-1", None, bundle)
            tools._scored_games("00-1", {"rec": 0.5}, bundle)
        self.assertEqual(games.call_count, 2)


class StaysUp(unittest.TestCase):
    def test_health_check_is_answered_on_the_event_loop(self):
        self.assertTrue(inspect.iscoroutinefunction(server.healthz))

    def test_a_request_that_never_answers_ends_in_an_error_message(self):
        src = (ROOT / "static" / "app.js").read_text()
        start = src.index("const API_TIMEOUT_MS")
        code = src[start:src.index("\n}\n", src.index("async function api(")) + 3].replace("90000", "20")
        script = code + """
const adoptPvs = (x) => x;
global.fetch = (p, o) => new Promise((_, reject) => o.signal.addEventListener("abort", () => reject(new Error("aborted"))));
api("/x").then(() => process.exit(2), (e) => { console.log(e.message); });
"""
        out = subprocess.run(["node", "-e", script], capture_output=True, text=True, timeout=10)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertIn("taking too long", out.stdout)


if __name__ == "__main__":
    unittest.main()
