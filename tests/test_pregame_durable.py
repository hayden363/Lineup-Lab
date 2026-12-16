"""The pre-kickoff projection survives a redeploy, is captured without anyone opening My Team, and is never written
after the player's kickoff."""
import datetime
import sqlite3
import contextlib
import tempfile
import unittest
from unittest import mock

import pandas as pd

from engine import db, locks, pregame, pregame_capture, tools

KICK = datetime.datetime(2026, 9, 27, 13, tzinfo=locks.ET)
ROW = {"player_id": "p", "recent_team": "DET", "PROJ": 14.2, "SCORE": 60}


class _Table:
    """The migration's table in SQLite, behind engine.db._conn, so the real SQL in db.py runs."""

    def __init__(self, applied=True):
        self.sql = sqlite3.connect(":memory:", check_same_thread=False)
        self.sql.row_factory = lambda cur, row: {d[0]: row[i] for i, d in enumerate(cur.description)}
        if applied:
            self.sql.execute("CREATE TABLE pregame_projections (store_key text, player_id text, points real, "
                             "recorded_at real, kickoff_at real, PRIMARY KEY (store_key, player_id), "
                             "CHECK (recorded_at < kickoff_at))")

    @contextlib.contextmanager
    def conn(self):
        cur = self.sql.cursor()
        table = self

        class Cur:
            def execute(self, q, params=()):
                cur.execute(q.replace("%s", "?"), params)

            def executemany(self, q, rows):
                cur.executemany(q.replace("%s", "?"), rows)

            def fetchall(self):
                return cur.fetchall()

        yield Cur()
        table.sql.commit()

    def rows(self):
        return self.sql.execute("SELECT * FROM pregame_projections").fetchall()


class _Base(unittest.TestCase):
    applied = True

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.table = _Table(self.applied)
        for p in (mock.patch.object(pregame, "DIR", self.tmp.name), mock.patch.object(db, "_conn", self.table.conn),
                  mock.patch.object(db, "DATABASE_URL", "postgres://test-only"),
                  mock.patch.object(locks, "kickoff", return_value=KICK)):
            p.start()
            self.addCleanup(p.stop)
        pregame.reset()
        self.addCleanup(pregame.reset)

    def actuals(self):
        a = tools._Actuals.__new__(tools._Actuals)
        a.week, a.schedule, a.key, a.final_teams = 3, None, "k", set()
        return a

    def redeploy(self):
        """A new server: empty memory and an empty disk."""
        pregame.reset()
        other = tempfile.TemporaryDirectory()
        self.addCleanup(other.cleanup)
        pregame.DIR = other.name


class DurableTests(_Base):
    def test_survives_a_redeploy(self):
        self.actuals().freeze(ROW, now=KICK - datetime.timedelta(hours=2))
        pregame.flush()
        self.redeploy()
        live = self.actuals().freeze({**ROW, "PROJ": 3.0}, now=KICK + datetime.timedelta(hours=1))
        self.assertEqual((live["pregame_proj"], live["PROJ"]), (14.2, 14.2))

    def test_a_later_value_before_kickoff_replaces_it_and_none_after(self):
        a = self.actuals()
        a.freeze(ROW, now=KICK - datetime.timedelta(hours=3))
        pregame.flush()
        a.freeze({**ROW, "PROJ": 11.0}, now=KICK - datetime.timedelta(minutes=5))
        pregame.flush()
        self.redeploy()
        a.freeze({**ROW, "PROJ": 30.0}, now=KICK + datetime.timedelta(minutes=1))
        pregame.flush()
        self.assertEqual([r["points"] for r in self.table.rows()], [11.0])
        after = (KICK + datetime.timedelta(minutes=1)).timestamp()
        db.save_pregame_projections([("k", "p", 30.0, after, KICK.timestamp()),
                                     ("k", "p", 31.0, after, after + 3600)])      # a moved kickoff can't reopen it
        self.assertEqual([r["points"] for r in self.table.rows()], [11.0])

    def test_never_backfilled_after_kickoff(self):
        out = self.actuals().freeze(ROW, now=KICK + datetime.timedelta(hours=1))
        pregame.flush()
        self.assertIsNone(out["pregame_proj"])
        self.assertEqual(self.table.rows(), [])


class NoMigrationTests(_Base):
    applied = False

    def test_app_keeps_working_without_the_table(self):
        a = self.actuals()
        a.freeze(ROW, now=KICK - datetime.timedelta(hours=2))
        pregame.flush()
        live = a.freeze({**ROW, "PROJ": 3.0}, now=KICK + datetime.timedelta(hours=1))
        self.assertEqual(live["pregame_proj"], 14.2)


class CaptureTests(unittest.TestCase):
    SCHED = pd.DataFrame([{"game_type": "REG", "week": 3, "gameday": "2026-09-27", "gametime": "13:00"}])
    TEAMS = [{"platform": "sleeper", "league_id": "L1", "roster_id": 1, "user_id": 1, "scoring_preset": None},
             {"platform": "sleeper", "league_id": "L1", "roster_id": 2, "user_id": 2, "scoring_preset": None},
             {"platform": "espn", "league_id": "9", "roster_id": 4, "user_id": 3, "scoring_preset": "half_ppr"}]

    def setUp(self):
        pregame_capture._DONE.clear()
        self.sleeper, self.espn = mock.Mock(), mock.Mock()
        for p in (mock.patch.object(db, "DATABASE_URL", "postgres://test-only"),
                  mock.patch.object(db, "capture_targets", return_value=self.TEAMS),
                  mock.patch.object(db, "get_espn_secrets", return_value=("a", "b")),
                  mock.patch.object(tools, "my_team", self.sleeper),
                  mock.patch.object(tools, "my_team_espn", self.espn),
                  mock.patch.object(pregame, "flush")):
            p.start()
            self.addCleanup(p.stop)

    def run_at(self, delta):
        return pregame_capture.run_once(now=(KICK - delta).timestamp(), schedule=self.SCHED, sleep=lambda s: None)

    def test_each_league_once_per_kickoff(self):
        self.assertEqual(self.run_at(datetime.timedelta(minutes=60)), 2)
        self.assertEqual(self.run_at(datetime.timedelta(minutes=50)), 0)
        self.assertEqual(self.sleeper.call_count, 1)
        self.assertEqual(self.sleeper.call_args.kwargs, {"scoring": None, "week": 3, "every_roster": True})
        self.assertEqual(self.espn.call_args.kwargs["scoring"]["reception"], 0.5)

    def test_nothing_far_ahead_or_after_kickoff(self):
        self.assertEqual(self.run_at(datetime.timedelta(hours=5)), 0)
        self.assertEqual(self.run_at(datetime.timedelta(minutes=-1)), 0)
        self.sleeper.assert_not_called()

    def test_one_broken_league_does_not_stop_the_rest(self):
        self.sleeper.side_effect = RuntimeError("sleeper down")
        self.assertEqual(self.run_at(datetime.timedelta(minutes=30)), 1)


if __name__ == "__main__":
    unittest.main()
