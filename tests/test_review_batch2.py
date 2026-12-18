"""Review batch 2 regressions: live score FX (static/live-fx.js, run under node) and trade alerts / verdict wording.

    env -u DATABASE_URL .venv/bin/python -W ignore -m unittest tests.test_review_batch2 -v
"""
import json
import os
import subprocess
import unittest
from unittest import mock

from fastapi.testclient import TestClient

import server
from engine import db, trade_alerts as TA, trade_engine
from tests.test_live_fx import poll
from tests.test_trade_alerts import TEAM, espn_offer, sleeper_trade, use_fake_db

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
JS = os.path.join(ROOT, "static/live-fx.js")


def read(p):
    with open(os.path.join(ROOT, p), encoding="utf-8") as f:
        return f.read()


def node(body):
    r = subprocess.run(["node", "-e", body], capture_output=True, text=True)
    if r.returncode:
        raise AssertionError(r.stderr[-1500:])
    return json.loads(r.stdout)


def browser(body):
    """Run live-fx.js with a stub browser: captured timers, a fake api(), a state object."""
    return node(f"""
      const timers = []; const calls = [];
      global.setTimeout = (fn, ms) => {{ timers.push({{fn, ms}}); return timers.length; }};
      global.clearTimeout = () => {{}};
      global.document = {{ hidden: false, getElementById: () => null }};
      global.window = {{ matchMedia: () => ({{ matches: false }}) }};
      global.state = {{ user: {{id: 1}}, tab: "live" }};
      global.activeTeam = () => ({{ id: 1, roster_id: 2 }});
      global.scoringQS = () => "";
      let responses = {{}};
      global.api = async (url) => {{ calls.push(url.split("?")[0]); const r = responses[url.split("?")[0]]; return typeof r === "function" ? r() : r; }};
      require({json.dumps(JS)});
      const F = window.LiveFx;
      const tick = () => new Promise(r => setImmediate(r));
      (async () => {{ {body} }})().catch(e => {{ console.error(e); process.exit(1); }});""")


class LiveFxFixes(unittest.TestCase):
    def test_a_missing_stat_line_never_makes_a_touchdown(self):
        out = node(f"""const F = require({json.dumps(JS)});
          const a = F.snapshot({json.dumps(poll({"b": (8.0, "in")}, lines={"b": {"stat": "12 car, 60 yds, 1 TD"}}))}, {{}}, "k");
          const b = F.snapshot({json.dumps(poll({"b": (14.4, "in")}, as_of=1030))}, {{}}, "k");    // line missing this poll
          const c = F.snapshot({json.dumps(poll({"b": (14.4, "in")}, as_of=1060, lines={"b": {"stat": "13 car, 66 yds, 1 TD"}}))}, {{}}, "k");
          console.log(JSON.stringify([b.mine.b.td, F.detect(a, b).map(e => e.kind), F.detect(b, c).map(e => e.kind)]));""")
        self.assertEqual(out, [None, ["big"], []])

    def test_a_stale_poll_does_not_move_the_baseline_back(self):
        out = browser("""
          const mk = (pts, as_of) => ({live: true, week: 12, as_of, my_team: {points_total: pts, players: [{player_id: "b", points: pts, game_state: "in"}]}, opponent: null, game_lines: {}});
          F.ingest(mk(8.0, 1000));
          const fresh = F.ingest(mk(9.4, 1030));
          const stale = F.ingest(mk(8.0, 1010));        // an answer from before the last one arrives late
          const next = F.ingest(mk(9.6, 1060));         // must compare against 9.4, not 8.0
          console.log(JSON.stringify([fresh.length, stale.length, next.map(e => e.delta)]));""")
        self.assertEqual(out, [1, 0, [0.2]])

    def test_background_poll_skips_the_live_endpoint_when_no_game_week_is_live(self):
        out = browser("""
          responses["/api/myteam"] = {live_week: null, nfl_week: 3, my_team: {players: []}, opponent: null};
          responses["/api/myteam/live"] = {live: false};
          F.startBackground(); await tick(); await tick();
          const first = calls.slice();
          const wait = timers[timers.length - 1].ms;
          console.log(JSON.stringify([first, wait]));""")
        self.assertEqual(out[0], ["/api/myteam"])
        self.assertEqual(out[1], 600000)

    def test_background_poll_does_poll_live_when_the_week_is_live(self):
        out = browser("""
          responses["/api/myteam"] = {live_week: 12, nfl_week: 12, my_team: {players: []}, opponent: null};
          responses["/api/myteam/live"] = {live: true, scoreboard_ok: true, active: true, week: 12, as_of: 1, my_team: {players: []}, opponent: null};
          F.startBackground(); await tick(); await tick();
          console.log(JSON.stringify([calls, timers[timers.length - 1].ms]));""")
        self.assertEqual(out, [["/api/myteam", "/api/myteam/live"], 30000])

    def test_a_scoreboard_blip_keeps_the_baseline_and_retries_soon(self):
        out = browser("""
          const mk = (pts, as_of) => ({live: true, scoreboard_ok: true, active: true, week: 12, as_of, my_team: {points_total: pts, players: [{player_id: "b", points: pts, game_state: "in"}]}, opponent: null, game_lines: {}});
          responses["/api/myteam"] = {live_week: 12, nfl_week: 12, my_team: {players: []}, opponent: null};
          let n = 0;
          responses["/api/myteam/live"] = () => ++n === 1 ? mk(8.0, 1000) : n === 2 ? {live: true, scoreboard_ok: false, active: false, wake_in_seconds: 5000, week: 12} : mk(9.4, 1030);
          F.startBackground(); await tick(); await tick();
          timers[timers.length - 1].fn(); await tick(); await tick();
          const blipWait = timers[timers.length - 1].ms;
          timers[timers.length - 1].fn(); await tick(); await tick();
          // third poll compares against the first poll's baseline: that is the +1.4
          console.log(JSON.stringify([blipWait, n]));""")
        self.assertEqual(out, [30000, 3])

    def test_a_second_pulse_on_the_same_card_or_row_is_not_lost_or_cut_short(self):
        live, fx = read("static/live.js"), read("static/live-fx.js")
        self.assertIn('if (card.querySelector(".fx-ring")) return false;', live)    # falls back to a toast
        self.assertIn("clearTimeout(row._fxEnd)", fx)                               # the first pulse's timer cannot end the second
        self.assertIn("row._fxEnd = setTimeout", fx)


class TradeAlertFixes(unittest.TestCase):
    def setUp(self):
        use_fake_db(self)

    def test_pending_wording_is_neutral_about_who_offered(self):
        mine = TA.detect_events([espn_offer("e1", 1, 2)], 1, "L1", "espn")[0]
        self.assertEqual(mine["kind"], "offer")
        self.assertNotIn("offers", mine["body"])
        self.assertIn("Pending trade with Bravo", mine["body"])
        self.assertIn("you would get Player B", mine["body"])
        self.assertIn("pending", mine["title"].lower())
        other = TA.detect_events([espn_offer("e2", 3, 4)], 1, "L1", "espn")[0]
        self.assertEqual(other["title"], "Trade pending in your league")
        self.assertIn("have a trade pending", other["body"])
        self.assertNotIn("New trade", other["title"])

    def test_an_offer_that_leaves_the_pending_feed_stops_being_unread(self):
        team = {**TEAM, "platform": "espn"}
        feed = [espn_offer("e1")]
        sync = lambda: TA.sync_user(5, [team], fetch=lambda t, u, s: feed, min_gap=0)
        sync()                                            # first sight: the offer is news
        self.assertEqual(db.count_unread_trade_notifications(5), 1)
        feed.clear()                                      # accepted, voted down or withdrawn
        sync()
        self.assertEqual(db.count_unread_trade_notifications(5), 0)

    def test_a_still_pending_offer_stays_unread(self):
        team = {**TEAM, "platform": "espn"}
        feed = [espn_offer("e1"), espn_offer("e2")]
        sync = lambda: TA.sync_user(5, [team], fetch=lambda t, u, s: feed, min_gap=0)
        sync()
        feed.pop()
        sync()
        self.assertEqual(db.count_unread_trade_notifications(5), 1)

    def test_a_failed_fetch_does_not_expire_offers(self):
        team = {**TEAM, "platform": "espn"}
        TA.sync_user(5, [team], fetch=lambda t, u, s: [espn_offer("e1")], min_gap=0)

        def boom(t, u, s):
            raise RuntimeError("espn down")
        TA.sync_user(5, [team], fetch=boom, min_gap=0)
        self.assertEqual(db.count_unread_trade_notifications(5), 1)

    def test_the_cap_does_not_hide_or_undercount_unread_rows(self):
        db.add_trade_notification(5, {"league_id": "L1", "trade_id": "old-unread", "kind": "league_trade"}, read=False, now=1.0)
        for i in range(35):
            db.add_trade_notification(5, {"league_id": "L1", "trade_id": f"r{i}", "kind": "league_trade"}, read=True, now=100.0 + i)
        items = db.list_trade_notifications(5)
        self.assertEqual(len(items), 30)
        self.assertIn("old-unread", [r["trade_id"] for r in items])        # unread rows sort first, so the cap cannot drop them
        for i in range(31):
            db.add_trade_notification(5, {"league_id": "L1", "trade_id": f"u{i}", "kind": "league_trade"}, read=False, now=200.0 + i)
        self.assertEqual(db.count_unread_trade_notifications(5), 32)       # counted in the database, not from the 30 shown

    def test_baseline_is_written_last_so_a_half_seeded_league_is_not_seeded(self):
        db.add_trade_notification(5, {"league_id": "L1", "trade_id": "t1", "kind": "league_trade"}, read=True)
        self.assertFalse(db.league_has_trade_alerts(5, "L1"))
        calls = []
        real = db.add_trade_notification

        def spy(uid, ev, read=False, now=None):
            calls.append(ev["trade_id"])
            return real(uid, ev, read=read, now=now)
        with mock.patch.object(db, "add_trade_notification", spy):
            TA.sync_user(6, [TEAM], fetch=lambda t, u, s: [sleeper_trade("a"), sleeper_trade("b")], min_gap=0)
        self.assertEqual(calls[-1], TA.BASELINE)
        self.assertTrue(db.league_has_trade_alerts(6, "L1"))

    def test_seeding_fetch_is_strict_so_a_missing_week_is_a_failed_sync(self):
        seen = {}

        def fake(league_id, weeks, force=False, strict=False):
            seen["strict"] = strict
            return []
        with mock.patch.object(TA.league_trades_layer, "league_trades", fake), \
                mock.patch.object(TA.sleeper, "get_nfl_state", return_value={"week": 5}), \
                mock.patch.object(TA.sleeper, "id_crosswalk", return_value={}):
            TA.fetch_trades({"platform": "sleeper", "league_id": "L1"}, 5, True)
            self.assertTrue(seen["strict"])
            TA.fetch_trades({"platform": "sleeper", "league_id": "L1"}, 5, False)
            self.assertFalse(seen["strict"])

    def test_league_trades_strict_raises_on_a_failed_week_and_default_skips_it(self):
        from engine import league_trades as LT

        def tx(league_id, w, force=False):
            if w == 2:
                raise RuntimeError("sleeper hiccup")
            return []
        with mock.patch.object(LT.sleeper, "league_snapshot", return_value={"teams": []}), \
                mock.patch.object(LT.sleeper, "all_players", return_value={}), \
                mock.patch.object(LT.sleeper, "get_transactions", tx):
            LT._RESULT.clear()
            self.assertEqual(LT.league_trades("LX", [1, 2], force=True), [])
            with self.assertRaises(RuntimeError):
                LT.league_trades("LX", [1, 2], force=True, strict=True)

    def test_a_failed_seed_writes_nothing(self):
        def boom(t, u, s):
            raise RuntimeError("week 2 failed")
        TA.sync_user(5, [TEAM], fetch=boom, min_gap=0)
        self.assertFalse(db.league_has_trade_alerts(5, "L1"))
        self.assertEqual(db.list_trade_notifications(5), [])


class AlertEndpointErrors(unittest.TestCase):
    def setUp(self):
        use_fake_db(self)
        server.app.dependency_overrides[server.require_user] = lambda: {"id": 5}
        self.addCleanup(server.app.dependency_overrides.clear)
        server._RATE_BUCKETS.clear()
        for target, val in (("list_connected_teams", [TEAM]), ("get_active_team", TEAM)):
            p = mock.patch.object(db, target, return_value=val)
            p.start()
            self.addCleanup(p.stop)
        p = mock.patch.object(TA, "fetch_trades", lambda team, uid, seeding: [])
        p.start()
        self.addCleanup(p.stop)
        self.client = TestClient(server.app, raise_server_exceptions=False)

    def test_only_a_missing_table_reports_unavailable(self):
        from psycopg import errors as pg_errors
        with mock.patch.object(db, "list_trade_notifications", side_effect=pg_errors.UndefinedTable("nope")):
            r = self.client.get("/api/trade/alerts")
        self.assertEqual((r.status_code, r.json()["available"]), (200, False))

    def test_any_other_failure_is_a_503_not_available_false(self):
        with mock.patch.object(db, "list_trade_notifications", side_effect=RuntimeError("connection reset")):
            r = self.client.get("/api/trade/alerts")
        self.assertEqual(r.status_code, 503)
        self.assertNotIn("available", r.json())

    def test_unread_count_comes_from_the_database_not_the_capped_list(self):
        for i in range(32):
            db.add_trade_notification(5, {"league_id": "L1", "trade_id": f"u{i}", "kind": "league_trade"}, read=False, now=10.0 + i)
        TA._last_sync.clear()
        r = self.client.get("/api/trade/alerts").json()
        self.assertEqual((len(r["items"]), r["unread"]), (30, 32))


class VerdictWording(unittest.TestCase):
    def test_fairness_sentence_is_from_the_users_side_and_names_the_trade_chart(self):
        over = trade_engine._summary("VETOED", ["fairness"], 125.0, 1.0, 1.0, {"name": "Bravo"})
        self.assertIn("on the trade chart you'd be sending more than you get back", over)
        self.assertIn("125", over)
        self.assertNotIn("you overpay", over)
        under = trade_engine._summary("VETOED", ["fairness"], 80.0, 1.0, 1.0, {"name": "Bravo"})
        self.assertIn("on the trade chart you'd be getting more than you send", under)

    def test_fairness_index_direction_matches_who_sends_more(self):
        # fi = 100 * (what the user sends) / (what the user receives): above 100 means the USER sends more.
        import inspect
        src = inspect.getsource(trade_engine.assess)
        self.assertIn("fi = round(100 * v_give / v_get, 1)", src)

    def test_verdict_screen_wording_is_from_the_users_side_and_hedges_unvalued_trades(self):
        app = read("static/app.js")
        self.assertIn("net rest-of-season value to you", app)
        self.assertNotIn("net value for the side that receives", app)
        self.assertIn("Partial read:", app)                                   # unvalued assets: no confident headline
        self.assertIn("the trade chart and the rest-of-season numbers point opposite ways", app.replace("The trade chart", "the trade chart"))
        self.assertIn('selectTradeTool("builder"); loadTradeAnalyzer(); });', app)   # Back to builder loads the builder
        i = app.index("function clearSignedInState")
        body = app[i:i + 2200]
        for needle in ("Object.assign(tradeHub", "closeTradeVerdict()", "renderTradeAlertUi()"):
            self.assertIn(needle, body)


if __name__ == "__main__":
    unittest.main()
