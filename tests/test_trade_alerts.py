"""Trade hub alerts: event detection, first-sight seeding, dedupe, rate limit and the endpoint.

The database is an in-memory SQLite stand-in for the one table the feature uses (the same SQL runs on Postgres);
Sleeper and ESPN are never called, the trade lists are handed in.

    env -u DATABASE_URL .venv/bin/python -W ignore -m unittest tests.test_trade_alerts -v
"""
import contextlib
import sqlite3
import threading
import unittest
from unittest import mock

from fastapi.testclient import TestClient

import server
from engine import db
from engine import trade_alerts as TA

SCHEMA = """CREATE TABLE trade_notifications (id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER NOT NULL,
  league_id TEXT NOT NULL, platform TEXT NOT NULL DEFAULT 'sleeper', trade_id TEXT NOT NULL, kind TEXT NOT NULL,
  involves_me BOOLEAN NOT NULL DEFAULT 0, title TEXT NOT NULL DEFAULT '', body TEXT NOT NULL DEFAULT '',
  payload TEXT NOT NULL DEFAULT '{}', trade_at REAL, created_at REAL NOT NULL, read_at REAL,
  UNIQUE (user_id, league_id, trade_id))"""


class _Cur:
    def __init__(self, c):
        self.c = c

    def execute(self, q, params=()):
        self.c.execute(q.replace("%s", "?"), tuple(params or ()))
        return self

    def fetchone(self):
        return self.c.fetchone()

    def fetchall(self):
        return self.c.fetchall()

    @property
    def rowcount(self):
        return self.c.rowcount


def use_fake_db(case):
    sql = sqlite3.connect(":memory:", check_same_thread=False)
    sql.row_factory = lambda cur, row: {d[0]: row[i] for i, d in enumerate(cur.description)}
    sql.execute(SCHEMA)
    lock = threading.RLock()

    @contextlib.contextmanager
    def _conn():
        with lock:
            cur = sql.cursor()
            yield _Cur(cur)
            sql.commit()

    p = mock.patch.object(db, "_conn", _conn)
    p.start()
    case.addCleanup(p.stop)
    TA._last_sync.clear()


def item(kind, pid, name):
    return {"kind": kind, "player_id": pid, "name": name}


def sleeper_trade(tid, a=1, b=2):
    pa, pb = item("player", "A", "Player A"), item("player", "B", "Player B")
    return {"id": tid, "week": 7, "at": 1000, "status": None,
            "sides": [{"roster_id": a, "team": "Alpha", "receives": [pb], "gives": [pa]},
                      {"roster_id": b, "team": "Bravo", "receives": [pa], "gives": [pb]}]}


def espn_offer(tid, me=1, other=2):
    t = sleeper_trade(tid, me, other)
    t["status"] = "Proposed"
    return t


TEAM = {"platform": "sleeper", "league_id": "L1", "league_name": "The League", "roster_id": 1, "id": 10}


class DetectEvents(unittest.TestCase):
    def test_kinds(self):
        mine = TA.detect_events([sleeper_trade("t1")], 1, "L1")[0]
        self.assertEqual((mine["kind"], mine["involves_me"]), ("my_trade", True))
        self.assertIn("Player B", mine["body"])
        other = TA.detect_events([sleeper_trade("t2", 3, 4)], 1, "L1")[0]
        self.assertEqual((other["kind"], other["involves_me"]), ("league_trade", False))
        offer = TA.detect_events([espn_offer("espn-9")], 1, "L1", "espn")[0]
        self.assertEqual((offer["kind"], offer["involves_me"]), ("offer", True))
        self.assertEqual(offer["trade_id"], "espn-9")
        self.assertEqual(len(offer["payload"]["sides"]), 2)

    def test_pending_between_other_teams_is_a_league_trade_not_an_offer_to_me(self):
        ev = TA.detect_events([espn_offer("espn-1", 3, 4)], 1, "L1", "espn")[0]
        self.assertEqual(ev["kind"], "league_trade")


class GsisIds(unittest.TestCase):
    def test_players_carry_the_id_the_values_are_keyed_on_without_touching_the_cached_trade(self):
        t = sleeper_trade("t1")
        t["sides"][0]["receives"].append({"kind": "pick", "name": "2027 round 2 pick"})
        out = TA._with_gsis([t], {"A": "00-0000001"})
        recv = out[0]["sides"][1]["receives"][0]          # Alpha's gives are Bravo's receives: player A
        self.assertEqual((recv["player_id"], recv["gsis_id"]), ("A", "00-0000001"))
        unknown = out[0]["sides"][0]["receives"][0]       # player B is not in the crosswalk
        self.assertIsNone(unknown["gsis_id"])
        self.assertNotIn("gsis_id", t["sides"][0]["receives"][0])      # the shared, cached trade is untouched
        self.assertNotIn("gsis_id", out[0]["sides"][0]["receives"][1])  # picks are not players


class Sync(unittest.TestCase):
    def setUp(self):
        use_fake_db(self)

    def run_sync(self, trades, **kw):
        return TA.sync_user(5, [TEAM], fetch=lambda team, uid, seeding: trades, min_gap=0, **kw)

    def unread(self):
        return sum(1 for r in db.list_trade_notifications(5) if r["read_at"] is None)

    def test_first_sight_records_history_as_read(self):
        r = self.run_sync([sleeper_trade("old1"), sleeper_trade("old2", 3, 4)])
        self.assertEqual(r["new"], 0)
        self.assertEqual(self.unread(), 0)
        self.assertEqual(len(db.list_trade_notifications(5)), 2)       # still listed, just not new

    def test_a_trade_after_first_sight_is_notified_once(self):
        self.run_sync([sleeper_trade("old")])
        trades = [sleeper_trade("old"), sleeper_trade("fresh", 3, 4)]
        self.assertEqual(self.run_sync(trades)["new"], 1)
        self.assertEqual(self.unread(), 1)
        for _ in range(3):                                             # the same trade never notifies again
            self.assertEqual(self.run_sync(trades)["new"], 0)
        self.assertEqual(self.unread(), 1)
        self.assertEqual(len(db.list_trade_notifications(5)), 2)

    def test_dedupe_survives_marking_read(self):
        self.run_sync([])
        self.run_sync([sleeper_trade("fresh")])
        db.mark_trade_notifications_read(5)
        self.assertEqual(self.run_sync([sleeper_trade("fresh")])["new"], 0)
        self.assertEqual(self.unread(), 0)

    def test_empty_league_still_counts_as_seeded(self):
        self.run_sync([])
        self.assertTrue(db.league_has_trade_alerts(5, "L1"))
        self.assertEqual(self.run_sync([sleeper_trade("first")])["new"], 1)

    def test_pending_offer_to_me_is_news_even_on_first_sight(self):
        r = self.run_sync([espn_offer("espn-5"), sleeper_trade("done")])
        self.assertEqual(r["new"], 1)
        self.assertEqual(self.unread(), 1)

    def test_users_are_independent(self):
        self.run_sync([])
        TA.sync_user(6, [TEAM], fetch=lambda t, u, s: [], min_gap=0)
        self.run_sync([sleeper_trade("x")])
        TA.sync_user(6, [TEAM], fetch=lambda t, u, s: [sleeper_trade("x")], min_gap=0)
        self.assertEqual(len(db.list_trade_notifications(5)), 1)
        self.assertEqual(len(db.list_trade_notifications(6)), 1)

    def test_rate_limit_skips_the_poll(self):
        calls = []
        fetch = lambda t, u, s: calls.append(1) or []
        TA.sync_user(5, [TEAM], fetch=fetch, now=1000.0)
        r = TA.sync_user(5, [TEAM], fetch=fetch, now=1010.0)
        self.assertEqual((r["synced"], len(calls)), (False, 1))
        TA.sync_user(5, [TEAM], fetch=fetch, now=1000.0 + TA.SYNC_MIN_GAP + 1)
        self.assertEqual(len(calls), 2)

    def test_a_failing_league_does_not_seed_or_stop_the_others(self):
        other = {**TEAM, "league_id": "L2", "id": 11}

        def fetch(team, uid, seeding):
            if team["league_id"] == "L1":
                raise RuntimeError("sleeper down")
            return []
        TA.sync_user(5, [TEAM, other], fetch=fetch, min_gap=0)
        self.assertFalse(db.league_has_trade_alerts(5, "L1"))
        self.assertTrue(db.league_has_trade_alerts(5, "L2"))


class Endpoint(unittest.TestCase):
    def setUp(self):
        use_fake_db(self)
        server.app.dependency_overrides[server.require_user] = lambda: {"id": 5}
        self.addCleanup(server.app.dependency_overrides.clear)
        server._RATE_BUCKETS.clear()
        for target, val in (("list_connected_teams", [TEAM]), ("get_active_team", TEAM)):
            p = mock.patch.object(db, target, return_value=val)
            p.start()
            self.addCleanup(p.stop)
        self.trades = []
        p = mock.patch.object(TA, "fetch_trades", lambda team, uid, seeding: self.trades)
        p.start()
        self.addCleanup(p.stop)
        self.client = TestClient(server.app)

    def test_alert_flow_and_read(self):
        r = self.client.get("/api/trade/alerts").json()
        self.assertEqual((r["available"], r["unread"], r["items"]), (True, 0, []))
        self.assertIn("Sleeper", r["note"])
        self.trades = [sleeper_trade("t9", 3, 4)]
        TA._last_sync.clear()
        r = self.client.get("/api/trade/alerts").json()
        self.assertEqual(r["unread"], 1)
        it = r["items"][0]
        self.assertEqual((it["kind"], it["unread"], it["trade"]["league_id"]), ("league_trade", True, "L1"))
        self.assertEqual(len(it["trade"]["sides"]), 2)
        # polled again straight away: rate limited, same single alert, not a duplicate
        again = self.client.get("/api/trade/alerts").json()
        self.assertEqual((again["synced"], len(again["items"])), (False, 1))
        self.assertEqual(self.client.post("/api/trade/alerts/read", json={"ids": [it["id"]]}).json()["changed"], 1)
        self.assertEqual(self.client.get("/api/trade/alerts").json()["unread"], 0)

    def test_read_needs_ids_or_all(self):
        self.assertEqual(self.client.post("/api/trade/alerts/read", json={}).status_code, 400)

    def test_requires_sign_in(self):
        server.app.dependency_overrides.clear()
        self.assertEqual(TestClient(server.app).get("/api/trade/alerts").status_code, 401)

    def test_missing_table_degrades_quietly(self):
        from psycopg import errors as pg_errors
        with mock.patch.object(db, "list_trade_notifications", side_effect=pg_errors.UndefinedTable("relation does not exist")):
            r = self.client.get("/api/trade/alerts")
        self.assertEqual(r.status_code, 200)
        self.assertFalse(r.json()["available"])


if __name__ == "__main__":
    unittest.main()
