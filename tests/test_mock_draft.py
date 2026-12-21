"""Mock Draft: the committed data file, consensus/order/ADP logic, the two API routes, the refresh script's ESPN
matching, and the browser's draft logic (run under node). No network, no database.

    .venv/bin/python -m unittest tests.test_mock_draft -v
"""

import copy
import json
import os
import shutil
import subprocess
import unittest
from unittest import mock

from fastapi.testclient import TestClient

import server
from engine import db, mock_draft as md
from scripts import refresh_mock_draft as refresh

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
USER = {"id": 7, "username": "sam", "email": "sam@example.com", "email_verified": True}


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as f:
        return f.read()


class DataFile(unittest.TestCase):
    data = md.load()

    def test_passes_validation(self):
        self.assertEqual(md.validate_data(self.data), [])

    def test_ids_positions_and_depth(self):
        ps = self.data["prospects"]
        self.assertGreaterEqual(len(ps), 60)
        self.assertEqual(len({p["id"] for p in ps}), len(ps))
        self.assertTrue(all(p["position"] in md.POSITIONS for p in ps))

    def test_photo_urls_belong_to_that_athlete(self):
        for p in self.data["prospects"]:
            if p["photo"] is None:
                continue
            match = md.PHOTO_RE.match(p["photo"])
            self.assertTrue(match, p["photo"])
            self.assertEqual(match.group(1), p["espn_id"])

    def test_school_logo_ids_are_set_and_consistent(self):
        for p in self.data["prospects"]:
            self.assertRegex(p["school_espn_id"], r"^\d+$", p["school"])
        bad = copy.deepcopy(self.data)
        bad["prospects"][0]["school_espn_id"] = "abc"
        self.assertIn("school_espn_id", " | ".join(md.validate_data(bad)))

    def test_every_rank_comes_from_a_listed_source(self):
        sources = self.data["board"]["sources"]
        self.assertGreaterEqual(len(sources), 4)
        for s in sources:
            self.assertTrue(s["url"].startswith("https://") and s["fetched"], s["id"])
        ids = {s["id"] for s in sources}
        for p in self.data["prospects"]:
            self.assertGreaterEqual(p["sources_count"], md.MIN_SOURCES)
            self.assertLessEqual(set(p["ranks"]), ids)

    def test_traded_picks_are_cited_and_applied(self):
        order = self.data["order"]
        self.assertTrue(order["trade_sources"] and all(s["url"].startswith("https://") for s in order["trade_sources"]))
        owner = {k["original"]: k["team"] for k in order["picks"]}
        for t in order["trades"]:
            if "original" in t:
                self.assertEqual(owner[t["original"]], t["to"])

    def test_validation_catches_a_wrong_photo_and_a_duplicate(self):
        bad = json.loads(json.dumps(self.data))
        bad["prospects"][0]["photo"] = bad["prospects"][1]["photo"]
        bad["prospects"][2]["id"] = bad["prospects"][3]["id"]
        problems = " | ".join(md.validate_data(bad))
        self.assertIn("photo url", problems)
        self.assertIn("duplicate id", problems)


class Logic(unittest.TestCase):
    def test_consensus_averages_merges_spellings_and_needs_enough_boards(self):
        def src(i, names):
            return {"id": i, "list": [[n, pos, school] for n, pos, school in names]}
        a = ("Tae Johnson", "SAF", "Notre Dame")
        b = ("Brauntae Johnson", "S", "Notre Dame")
        x = ("Kewan Lacy", "RB", "Mississippi")
        y = ("Kewan Lacy", "RB", "Ole Miss")
        only_once = ("One Board", "QB", "Duke")
        out = md.build_consensus([src("a", [a, x]), src("b", [y, b]), src("c", [b, y, only_once])], min_sources=3)
        self.assertEqual([p["id"] for p in out], ["brauntae-johnson", "kewan-lacy"])
        self.assertEqual((out[0]["avg_rank"], out[0]["position"], out[0]["sources_count"]), (1.3, "S", 3))
        self.assertEqual([p["consensus_rank"] for p in out], [1, 2])

    def test_order_is_worst_first_then_playoff_teams_with_trades(self):
        teams = [{"abbr": "T%02d" % i, "name": "Team %d" % i, "wins": i % 17, "losses": 16 - i % 17, "ties": 0,
                  "seed": 1 if i >= 18 else 9, "sos": 0.5} for i in range(32)]
        teams[1].update(wins=0, losses=16, sos=0.4)          # ties T00 on record with the weaker schedule
        picks = md.project_order(teams, [{"original": "T01", "to": "T20"},
                                         {"earlier_of": ["T02", "T03"], "to": "T31"}])
        self.assertEqual([p["pick"] for p in picks], list(range(1, 33)))
        self.assertEqual((picks[0]["original"], picks[0]["team"]), ("T01", "T20"))
        self.assertEqual(picks[1]["original"], "T00")
        self.assertEqual([p["team"] for p in picks if p["original"] in ("T02", "T03")], ["T31", "T03"])
        playoff = {t["abbr"] for t in teams if t["seed"] <= 7}
        self.assertTrue(all(p["original"] in playoff for p in picks[18:]))

    def test_adp_is_hidden_under_twenty_picks(self):
        out = md.public_adp([("a", 3.25, 20), ("b", 1.0, 19)])
        self.assertEqual(out, {"a": {"adp": 3.2, "drafts": 20}})

    def test_adp_degrades_without_a_database_or_table(self):
        md._adp_cache["at"] = 0.0
        with mock.patch.object(db, "DATABASE_URL", None):
            self.assertEqual(md.lineup_lab_adp(), (False, {}))
        with mock.patch.object(db, "DATABASE_URL", "postgres://unused"), \
                mock.patch.object(md, "adp_aggregates", side_effect=RuntimeError("no such table")):
            self.assertEqual(md.lineup_lab_adp(), (False, {}))
        md._adp_cache["at"] = 0.0

    def test_validate_mock(self):
        data = md.load()
        ids = [p["id"] for p in data["prospects"][:32]]
        updated = data["updated"]
        team = data["order"]["picks"][0]["team"]
        self.assertEqual(md.validate_mock(data, "all", None, ids, updated), list(range(1, 33)))
        self.assertEqual(md.validate_mock(data, "team", team, ids, updated),
                         [k["pick"] for k in data["order"]["picks"] if k["team"] == team])
        for mode, who, picks, when in [("all", None, ids[:31], updated), ("all", None, ids[:31] + ids[:1], updated),
                                       ("all", None, ids[:31] + ["nobody"], updated), ("x", None, ids, updated),
                                       ("team", "XXX", ids, updated), ("all", None, ids, "2000-01-01")]:
            with self.assertRaises(ValueError):
                md.validate_mock(data, mode, who, picks, when)

    def test_migration_is_additive_and_locked_down(self):
        sql = read("migrations/20261215000000_mock_draft.sql")
        self.assertIn("CREATE TABLE IF NOT EXISTS public.mock_draft_results", sql)
        self.assertIn("ENABLE ROW LEVEL SECURITY", sql)
        self.assertIn("ON DELETE CASCADE", sql)
        self.assertNotIn("DROP ", sql)


class Api(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(server.app)
        self.addCleanup(server.app.dependency_overrides.clear)
        server._RATE_BUCKETS.clear()
        self.addCleanup(server._RATE_BUCKETS.clear)
        data = md.load()
        self.body = {"updated": data["updated"], "mode": "all", "team": None,
                     "picks": [p["id"] for p in data["prospects"][:32]]}

    def sign_in(self):
        server.app.dependency_overrides[server.require_user] = lambda: USER

    def test_board_is_readable_and_says_adp_is_unavailable_without_a_database(self):
        with mock.patch.object(md, "lineup_lab_adp", return_value=(False, {})):
            r = self.client.get("/api/mockdraft")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(len(r.json()["order"]["picks"]), 32)
        self.assertEqual(r.json()["lineup_lab"], {"available": False, "min_drafts": 20, "adp": {}})

    def test_submit_needs_sign_in(self):
        self.assertEqual(self.client.post("/api/mockdraft/submit", json=self.body).status_code, 401)

    def test_submit_saves_only_the_persons_picks(self):
        self.sign_in()
        data = md.load()
        team = data["order"]["picks"][0]["team"]
        with mock.patch.object(md, "save_mock") as save:
            r = self.client.post("/api/mockdraft/submit", json=dict(self.body, mode="team", team=team))
        self.assertEqual(r.json(), {"saved": True})
        user_id, updated, mode, picks, own = save.call_args[0]
        self.assertEqual((user_id, mode, len(picks)), (7, "team", 32))
        self.assertEqual(own, [k["pick"] for k in data["order"]["picks"] if k["team"] == team])

    def test_submit_without_the_table_is_not_an_error(self):
        self.sign_in()
        with mock.patch.object(md, "save_mock", side_effect=RuntimeError("no table")):
            r = self.client.post("/api/mockdraft/submit", json=self.body)
        self.assertEqual((r.status_code, r.json()), (200, {"saved": False}))

    def test_submit_rejects_bad_input(self):
        self.sign_in()
        with mock.patch.object(md, "save_mock") as save:
            for change in ({"picks": self.body["picks"][:5]}, {"picks": self.body["picks"] + ["x"]},
                           {"picks": [self.body["picks"][0]] * 32}, {"mode": "both"}, {"updated": "1999-01-01"}):
                r = self.client.post("/api/mockdraft/submit", json=dict(self.body, **change))
                self.assertIn(r.status_code, (400, 422), change)
        save.assert_not_called()

    def test_submit_is_rate_limited(self):
        self.sign_in()
        with mock.patch.object(md, "save_mock"):
            codes = [self.client.post("/api/mockdraft/submit", json=self.body).status_code for _ in range(11)]
        self.assertEqual(codes, [200] * 10 + [429])


class Refresh(unittest.TestCase):
    player = {"name": "Jeremiah Smith", "school": "Ohio State"}

    def search(self, *hits):
        return lambda url: {"items": [{"id": i, "displayName": n, "league": "college-football",
                                       "teamRelationships": [{"core": {"location": s}}]} for i, n, s in hits]}

    def test_athlete_must_match_name_and_school(self):
        right = ("1", "Jeremiah Smith", "Ohio State")
        other = ("2", "Jeremiah Smith", "Louisiana Tech")
        self.assertEqual(refresh.find_athlete(self.player, self.search(right, other)), ("1", "Jeremiah Smith"))
        self.assertIsNone(refresh.find_athlete(self.player, self.search(other)))
        self.assertIsNone(refresh.find_athlete(self.player, self.search(("3", "Jeremiah Smithson", "Ohio State"))))
        self.assertIsNone(refresh.find_athlete(self.player, self.search(right, ("4", "Jeremiah Smith", "Ohio State"))))

    def test_school_logo_id_needs_one_exact_team(self):
        refresh._college_teams.clear()
        payload = {"sports": [{"leagues": [{"teams": [{"team": {"id": "194", "location": "Ohio State"}},
                  {"team": {"id": "1", "location": "Miami"}}, {"team": {"id": "2", "location": "Miami"}}]}]}]}
        get = lambda url: payload
        self.assertEqual(refresh.find_school_id("Ohio State", get), "194")
        self.assertIsNone(refresh.find_school_id("Miami", get))
        self.assertIsNone(refresh.find_school_id("Nowhere", get))
        refresh._college_teams.clear()

    def test_stats_keep_only_what_the_position_needs(self):
        payload = {"teams": {"x": {"id": "194", "location": "Ohio State"}}, "categories": [
            {"name": "receiving", "labels": ["REC"], "statistics": [
                {"season": {"year": 2026}, "teamId": "194", "stats": ["94"]}]},
            {"name": "defensive", "labels": ["TOT"], "statistics": [
                {"season": {"year": 2026}, "teamId": "194", "stats": ["1"]}]}]}
        out = refresh.parse_stats(payload, "WR")
        self.assertEqual([c["name"] for c in out], ["receiving"])
        self.assertEqual(out[0]["rows"], [{"season": 2026, "team": "Ohio State", "values": ["94"]}])
        self.assertIsNone(refresh.parse_stats(payload, "OT"))


@unittest.skipUnless(shutil.which("node"), "node not installed")
class DraftLogic(unittest.TestCase):
    def node(self, body):
        code = ("const c = require(%s); const data = require(%s);\n" % (
            json.dumps(os.path.join(ROOT, "static/mockdraft.js")), json.dumps(md.DATA_PATH))) + body
        r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr[-900:])
        return json.loads(r.stdout)

    def test_computer_never_takes_a_taken_player(self):
        out = self.node("""
          const results = [];
          const teams = [...new Set(data.order.picks.map(k => k.team))];
          for (let n = 0; n < 300; n++) {
            const s = c.newState(data, "team", teams[n % teams.length]);
            while (!c.isDone(s)) c.userPick(s, c.available(s, data.prospects)[0].id, data.prospects);
            const own = s.picks.map((p, i) => p.own ? s.order[i] : null).filter(Boolean);
            results.push([s.picks.length, new Set(s.picks.map(p => p.id)).size, own.every(t => t === s.team),
                          own.length === s.order.filter(t => t === s.team).length]);
          }
          console.log(JSON.stringify(results));""")
        self.assertTrue(all(r == [32, 32, True, True] for r in out))

    def test_computer_stays_near_the_top_of_the_board_and_varies(self):
        out = self.node("""
          const s = {picks: []}, seen = new Set();
          for (let i = 0; i < 400; i++) seen.add(c.autoPick(s, data.prospects).consensus_rank);
          console.log(JSON.stringify([...seen].sort((a, b) => a - b)));""")
        self.assertEqual(out, [1, 2, 3, 4])

    def test_pick_undo_and_restore(self):
        out = self.node("""
          const team = data.order.picks[4].team;
          const s = c.newState(data, "team", team);
          const before = s.picks.length, takenId = s.picks[0].id;
          const refused = !c.userPick(s, takenId, data.prospects) && s.picks.length === before;
          c.userPick(s, c.available(s, data.prospects)[0].id, data.prospects);
          const after = s.picks.length;
          c.undo(s);
          const all = c.newState(data, "all");
          c.userPick(all, data.prospects[0].id, data.prospects);
          c.undo(all);
          const kept = c.restore(JSON.parse(JSON.stringify(s)), data) !== null;
          const gone = c.restore(Object.assign(JSON.parse(JSON.stringify(s)), {picks: [{id: "nobody"}]}), data);
          console.log(JSON.stringify([refused, after > before, s.picks.length === before, all.picks.length,
                                      kept, gone, c.undo(all)]));""")
        self.assertEqual(out, [True, True, True, 0, True, None, False])

    def test_best_available_is_the_top_of_the_consensus_board(self):
        out = self.node("""
          const s = {picks: []};
          const first = c.bestAvailable(s, data.prospects).consensus_rank;
          s.picks.push({id: c.bestAvailable(s, data.prospects).id});
          const second = c.bestAvailable(s, data.prospects).consensus_rank;
          const none = c.bestAvailable({picks: data.prospects.map(p => ({id: p.id}))}, data.prospects);
          console.log(JSON.stringify([first, second, none]));""")
        self.assertEqual(out, [1, 2, None])

    def test_one_at_a_time_computer_picks_stop_on_the_persons_turn(self):
        out = self.node("""
          const team = data.order.picks[9].team;
          const s = c.newState(data, "team", team, null, true);
          const start = s.picks.length;
          let steps = 0;
          while (c.autoStep(s, data.prospects)) steps++;
          const stopped = s.picks.length === s.order.indexOf(team) && c.isUsersTurn(s);
          const all = c.newState(data, "all", null, null, true);
          const none = c.autoStep(all, data.prospects);
          const refused = !c.userPick(c.newState(data, "team", team, null, true), data.prospects[0].id, data.prospects, null, true);
          console.log(JSON.stringify([start, steps, stopped, none, refused]));""")
        self.assertEqual(out, [0, 9, True, None, True])


class Wiring(unittest.TestCase):
    def test_tab_is_in_the_sidebar_and_router(self):
        html = read("static/index.html")
        self.assertIn('data-tab="mockdraft"', html)
        self.assertIn('id="tab-mockdraft"', html)
        self.assertLess(html.index('src="/mockdraft.js"'), html.index('src="/app.js"'))
        app = read("static/app.js")
        self.assertIn('"mockdraft"', app[app.index("const TAB_IDS"):app.index("const TAB_IDS") + 200])
        self.assertIn("MockDraft.load()", app)


if __name__ == "__main__":
    unittest.main()
