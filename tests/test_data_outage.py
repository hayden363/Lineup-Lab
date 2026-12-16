"""A dead or slow source must neither take the app down nor switch it to last season."""
import tempfile
import threading
import time
import unittest
from unittest import mock
from urllib.error import HTTPError, URLError

import pandas as pd

from engine import data

GOOD = pd.DataFrame({"g": [1, 2]})


def missing(*_):
    raise HTTPError("u", 404, "Not Found", None, None)


def slow(*_):
    raise TimeoutError("slow")


def dead(*_):
    raise URLError("no route to host")


class Base(unittest.TestCase):
    def setUp(self):
        d = tempfile.mkdtemp()
        for p in (mock.patch.object(data, "CACHE_DIR", d), mock.patch.object(data, "_MANIFEST_PATH", d + "/manifest.json"),
                  mock.patch.object(data, "_MEM", {}), mock.patch.object(data, "_STALE", {})):
            p.start()
            self.addCleanup(p.stop)

    def save_then_expire(self, kind="schedule"):
        data._disk_cached(kind, 2026, lambda: GOOD)
        m = data._load_manifest()
        m[f"{kind}_2026"]["fetched_at"] = time.time() - 30 * 3600
        data._save_manifest(m)
        data._MEM.clear()                   # a restarted process


class StaleCopy(Base):
    def test_expired_disk_copy_is_served_then_replaced_when_the_source_is_back(self):
        self.save_then_expire()
        self.assertEqual(len(data._disk_cached("schedule", 2026, dead)), 2)
        with mock.patch.object(data, "RETRY_AFTER", 0):
            self.assertEqual(len(data._disk_cached("schedule", 2026, lambda: pd.DataFrame({"g": [1, 2, 3]}))), 3)
        self.assertEqual(data._STALE, {})

    def test_a_dead_source_is_not_asked_again_on_every_request(self):
        self.save_then_expire()
        source = mock.Mock(side_effect=dead)
        for _ in range(5):
            self.assertEqual(len(data._disk_cached("schedule", 2026, source)), 2)
        self.assertEqual(source.call_count, 1)

    def test_others_get_the_saved_copy_while_one_request_waits_on_a_hung_source(self):
        self.save_then_expire()
        data._disk_cached("schedule", 2026, dead)
        started, release = threading.Event(), threading.Event()

        def hung():
            started.set()
            release.wait(5)
            raise TimeoutError("slow")

        with mock.patch.object(data, "RETRY_AFTER", 0):
            first = threading.Thread(target=data._disk_cached, args=("schedule", 2026, hung))
            first.start()
            self.assertTrue(started.wait(5))
            began = time.time()
            other = mock.Mock(side_effect=AssertionError("asked the source twice at once"))
            self.assertEqual(len(data._disk_cached("schedule", 2026, other)), 2)
            self.assertLess(time.time() - began, 1)
            release.set()
            first.join(5)

    def test_forced_refresh_keeps_the_copy_in_memory(self):
        data._disk_cached("schedule", 2026, lambda: GOOD)
        self.assertEqual(len(data._disk_cached("schedule", 2026, slow, force=True)), 2)

    def test_no_copy_at_all_still_raises(self):
        with self.assertRaises(HTTPError):
            data._disk_cached("schedule", 2026, missing)


class DeadSourceAfterARestart(Base):
    def test_the_real_loaders_serve_the_saved_season(self):
        self.save_then_expire("weekly")
        with mock.patch.object(data, "_resolved_season", None), mock.patch.object(data.time, "sleep"), \
                mock.patch.object(data.pd.Timestamp, "now", return_value=pd.Timestamp("2026-12-01")), \
                mock.patch.object(data, "_fetch_stats_player_week", dead):
            self.assertEqual(data.resolve_season(), 2026)
            self.assertEqual(len(data.load_weekly()), 2)


class Season(Base):
    def resolve(self, by_year, known=None, **kw):
        def fetch(y):
            r = by_year.get(y, missing)
            return r() if callable(r) else r
        with mock.patch.object(data, "_resolved_season", known), mock.patch.object(data.time, "sleep"), \
                mock.patch.object(data, "_fetch_stats_player_week", fetch), \
                mock.patch.object(data.pd.Timestamp, "now", return_value=pd.Timestamp("2026-12-01")):
            return data.resolve_season(**kw)

    def test_unpublished_season_falls_back(self):
        self.assertEqual(self.resolve({2025: GOOD}), 2025)

    def test_a_timeout_never_means_last_season(self):
        with self.assertRaises(RuntimeError):
            self.resolve({2026: slow, 2025: GOOD})

    def test_a_single_blip_is_retried(self):
        tries = iter([slow, lambda: GOOD])
        self.assertEqual(self.resolve({2026: lambda: next(tries)(), 2025: GOOD}), 2026)

    def test_refresh_never_moves_backward(self):
        for bad in (slow, missing):
            self.assertEqual(self.resolve({2026: bad, 2025: GOOD}, known=2026, force=True), 2026)

    def test_refresh_still_moves_forward(self):
        self.assertEqual(self.resolve({2026: GOOD, 2025: GOOD}, known=2025, force=True), 2026)


if __name__ == "__main__":
    unittest.main()
