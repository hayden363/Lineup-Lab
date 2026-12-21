"""Mock Draft team needs: the rule on tiny fake frames, team-name mapping, the committed JSON, the server field and the
needs-aware computer pick (run under node). No network, no database.

    .venv/bin/python -m unittest tests.test_team_needs -v
"""

import json
import os
import shutil
import subprocess
import unittest

import pandas as pd
from fastapi.testclient import TestClient

import server
from engine import mock_draft as md, team_needs as tn

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def player(name, share=0.9, age=26, end=2029, option=False):
    return {"player": name, "share": share, "age": age, "contract_end": end, "option": option}


class TeamNames(unittest.TestCase):
    def test_abbreviations_nicknames_and_spellings_map_to_one_key(self):
        for raw, want in [("LA", "LAR"), ("LAR", "LAR"), ("Rams", "LAR"), ("WAS", "WSH"), ("WSH", "WSH"),
                          ("Commanders", "WSH"), ("JAC", "JAX"), ("Jaguars", "JAX"), ("49ers", "SF"), ("sf", "SF"),
                          ("Bengals", "CIN"), ("OAK", "LV"), ("LV", "LV")]:
            self.assertEqual(tn.team_key(raw), want, raw)

    def test_multi_team_or_unknown_is_none(self):
        for raw in ["ARI/HOU", "", None, "Hawks", "XYZ"]:
            self.assertIsNone(tn.team_key(raw), raw)

    def test_all_32_nicknames_and_the_pick_order_agree(self):
        self.assertEqual(len(set(tn._NICKNAMES.values()) - {"WSH"}), 31)
        self.assertEqual(set(tn._NICKNAMES.values()), set(tn.TEAMS))
        order = {k["team"] for k in md.load()["order"]["picks"]}
        self.assertTrue(order <= set(tn.TEAMS))


class Positions(unittest.TestCase):
    def test_contract_position_wins_then_snap_position(self):
        self.assertEqual(tn.position_group("ED", "LB"), "EDGE")
        self.assertEqual(tn.position_group("IDL", "DL"), "DL")
        self.assertEqual(tn.position_group("LG", "G"), "IOL")
        self.assertEqual(tn.position_group("C", None), "IOL")
        self.assertEqual(tn.position_group("RT", "T"), "OT")
        self.assertEqual(tn.position_group(None, "T"), "OT")
        self.assertEqual(tn.position_group(None, "DE"), "EDGE")
        self.assertEqual(tn.position_group(None, "NT"), "DL")
        self.assertIsNone(tn.position_group("K", "K"))
        self.assertTrue(set(tn._CONTRACT_POS.values()) | set(tn._SNAP_POS.values()) <= set(md.POSITIONS))

    def test_names_and_age(self):
        self.assertEqual(tn.short_name("Tyron Smith Jr."), "T. Smith")
        self.assertEqual(tn.short_name("Amon-Ra St. Brown"), "A. St. Brown")
        self.assertEqual(tn.age_at_draft("1996-04-29"), 31)       # birthday on draft day counts
        self.assertEqual(tn.age_at_draft("1996-04-30"), 30)
        self.assertIsNone(tn.age_at_draft(None))
        self.assertIsNone(tn.age_at_draft(float("nan")))


class SnapShare(unittest.TestCase):
    def test_window_traded_and_injured_players(self):
        rows = []
        for w in range(1, 9):
            rows.append(dict(team="AAA", player="Starter", week=w, group="OT", offense_pct=1.0, defense_pct=0))
            if w <= 3:   # traded away / hurt: not in the last 6 games (weeks 3..8) except week 3
                rows.append(dict(team="AAA", player="Gone", week=w, group="OT", offense_pct=1.0, defense_pct=0))
            if w >= 6:   # arrived mid-window: counted from his first game with the team
                rows.append(dict(team="AAA", player="Newbie", week=w, group="OT", offense_pct=0.8, defense_pct=0))
            if w in (4, 8):   # injured in between: the missed weeks count as 0
                rows.append(dict(team="AAA", player="Gappy", week=w, group="OT", offense_pct=0.6, defense_pct=0))
        out = tn.recent_shares(pd.DataFrame(rows)).set_index("player")["share"]
        self.assertAlmostEqual(out["Starter"], 1.0)
        self.assertAlmostEqual(out["Newbie"], 0.8)
        self.assertAlmostEqual(out["Gone"], 1.0 / 6)           # only week 3 is inside weeks 3..8
        self.assertAlmostEqual(out["Gappy"], 1.2 / 5)          # from week 4: 0.6 + 0 + 0 + 0 + 0.6 over 5 weeks

    def test_defense_uses_defense_pct(self):
        rows = [dict(team="AAA", player="Edge", week=1, group="EDGE", offense_pct=0.0, defense_pct=0.7)]
        self.assertAlmostEqual(tn.recent_shares(pd.DataFrame(rows)).iloc[0]["share"], 0.7)


class TheRule(unittest.TestCase):
    def flags(self, players, slots=2, min_share=0.4, old=31):
        return tn.team_group_flags(sorted(players, key=lambda p: -p["share"]), slots, min_share, old)

    def test_a_settled_young_group_has_no_need(self):
        score, reasons = self.flags([player("A One"), player("B Two")])
        self.assertEqual((score, reasons), (0.0, []))

    def test_missing_starter_counts_per_empty_spot(self):
        score, reasons = self.flags([player("A One"), player("B Two", share=0.1)])
        self.assertEqual(score, tn.W_NO_STARTER)
        self.assertIn("1 of 2 starter spots", reasons[0])
        score, _ = self.flags([player("A One")])
        self.assertEqual(score, tn.W_NO_STARTER)           # a missing row is an empty spot too
        score, _ = self.flags([], slots=2)
        self.assertEqual(score, 2 * tn.W_NO_STARTER)

    def test_contract_ends_names_the_starter_and_skips_a_first_round_option(self):
        score, reasons = self.flags([player("Tyron Smith", end=2026), player("B Two", end=2027)])
        self.assertEqual(score, tn.W_CONTRACT)
        self.assertEqual(reasons, ["starter's deal ends after 2026 (T. Smith)"])
        score, _ = self.flags([player("Tyron Smith", end=2026, option=True), player("B Two")])
        self.assertEqual(score, 0.0)

    def test_age_threshold_and_running_back_threshold(self):
        score, reasons = self.flags([player("A One", age=31), player("B Two", age=30)])
        self.assertEqual(score, tn.W_AGE)
        self.assertIn("A. One (31)", reasons[0])
        score, _ = self.flags([player("Back Man", age=29)], slots=1, old=29)
        self.assertEqual(score, tn.W_AGE)
        score, _ = self.flags([player("Back Man", age=28)], slots=1, old=29)
        self.assertEqual(score, 0.0)

    def test_a_backup_does_not_count_only_starters_do(self):
        score, _ = self.flags([player("A One"), player("B Two"), player("Old Backup", share=0.2, age=38, end=2026)])
        self.assertEqual(score, 0.0)

    def roster(self, teams):
        rows = []
        for team, qb in teams.items():
            rows.append(dict(team=team, player="Q " + team, group="QB", share=qb, age=26, contract_end=2030, option=False))
            for g in tn.GROUPS[1:]:
                for i in range(tn.STARTERS[g]):
                    rows.append(dict(team=team, player="%s%d %s" % (g, i, team), group=g, share=0.9, age=26,
                                     contract_end=2030, option=False))
        return pd.DataFrame(rows)

    def test_bad_qb_epa_and_top_pick_qb_change(self):
        teams = {"T%02d" % i: 0.95 for i in range(20)}
        epa = {t: 0.2 - i * 0.02 for i, t in enumerate(teams)}                # T00 best ... T19 worst
        needs = tn.compute_needs(self.roster(teams), epa, {"T00": True, "T19": True}, {"T00", "T19"})
        worst = needs["T19"][0]
        self.assertEqual(worst["pos"], "QB")
        self.assertTrue(any("20th of 20 teams in EPA per dropback" in r for r in worst["reasons"]))
        self.assertTrue(any(r.startswith("QB change") for r in worst["reasons"]))
        self.assertEqual(worst["score"], round((tn.W_QB_PLAY + tn.W_QB_CHANGE) * tn.GROUP_WEIGHT["QB"], 2))
        best = needs["T00"][0]                                                  # best EPA: only the change flag
        self.assertEqual((best["pos"], best["score"]), ("QB", round(tn.W_QB_CHANGE * tn.GROUP_WEIGHT["QB"], 2)))
        self.assertFalse(any("EPA" in r for r in best["reasons"]))
        self.assertEqual([n["pos"] for n in needs["T05"]], [])                  # mid-table and settled: nothing flagged

    def test_a_change_without_a_top_pick_is_not_a_need(self):
        teams = {"T%02d" % i: 0.95 for i in range(20)}
        epa = {t: 0.2 - i * 0.02 for i, t in enumerate(teams)}
        needs = tn.compute_needs(self.roster(teams), epa, {"T01": True}, {"T00"})
        self.assertFalse(any(n["pos"] == "QB" for n in needs["T01"]))

    def test_cutoffs_order_and_minimum_three(self):
        teams = {"T%02d" % i: 0.95 for i in range(20)}
        epa = {t: 0.2 - i * 0.02 for i, t in enumerate(teams)}
        r = self.roster(teams)
        r = r[r["team"] == "T00"]
        r.loc[r["group"] == "OT", "contract_end"] = 2026              # OT: two expiring deals -> 3.0 x 1.1
        r.loc[(r["group"] == "CB") & (r["player"].str.startswith("CB0")), "age"] = 33
        out = tn.compute_needs(r, epa, {}, set())["T00"]
        self.assertEqual([n["pos"] for n in out], ["OT", "CB"])        # only 2 groups flagged: fewer than 3 -> kept as is
        r.loc[(r["group"] == "S") & (r["player"].str.startswith("S0")), "age"] = 33
        out = tn.compute_needs(r, epa, {}, set())["T00"]
        self.assertEqual([n["pos"] for n in out], ["OT", "CB", "S"])
        self.assertEqual([n["score"] for n in out], sorted([n["score"] for n in out], reverse=True))


class NeedsFile(unittest.TestCase):
    doc = json.load(open(md.NEEDS_PATH, encoding="utf-8"))

    def test_shape_and_validation(self):
        self.assertEqual(tn.validate_needs(self.doc, md.POSITIONS), [])
        self.assertEqual(sorted(self.doc["teams"]), sorted(tn.TEAMS))
        self.assertRegex(self.doc["as_of"], r"^\d{4}-\d{2}-\d{2}$")
        self.assertGreater(len(self.doc["method"]), 100)
        for t, lst in self.doc["teams"].items():
            self.assertTrue(3 <= len(lst) <= 5, t)
            for n in lst:
                self.assertIn(n["pos"], md.POSITIONS)
                self.assertTrue(n["reasons"] and all(isinstance(r, str) for r in n["reasons"]))

    def test_every_reason_is_one_of_the_known_facts(self):
        pat = ("starter's deal ends after 2026", "starter age", "have no player at", "no player at", "QB play:", "QB change:")
        for t, lst in self.doc["teams"].items():
            for n in lst:
                for r in n["reasons"]:
                    self.assertTrue(any(p in r for p in pat), (t, n["pos"], r))

    def test_validation_catches_problems(self):
        bad = json.loads(json.dumps(self.doc))
        del bad["teams"]["MIA"]
        bad["teams"]["ARI"][0]["pos"] = "DT"
        bad["teams"]["ATL"][0]["reasons"] = []
        bad["method"] = ""
        problems = " | ".join(tn.validate_needs(bad, md.POSITIONS))
        for word in ("teams must be all 32", "position DT", "reasons", "method"):
            self.assertIn(word, problems)

    def test_served_with_the_board_and_never_wrong_when_missing(self):
        r = TestClient(server.app).get("/api/mockdraft")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["needs"]["as_of"], self.doc["as_of"])
        self.assertEqual(len(r.json()["needs"]["teams"]), 32)
        from unittest import mock
        with mock.patch.object(md, "NEEDS_PATH", os.path.join(ROOT, "no-such-file.json")):
            md._needs_cache.update(mtime=None, data=None)
            self.assertIsNone(md.load_needs())
        md._needs_cache.update(mtime=None, data=None)


@unittest.skipUnless(shutil.which("node"), "node not installed")
class NeedAwareComputer(unittest.TestCase):
    def node(self, body):
        code = ("const c = require(%s); const data = require(%s);\n" % (
            json.dumps(os.path.join(ROOT, "static/mockdraft.js")), json.dumps(md.DATA_PATH))) + body
        r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr[-900:])
        return json.loads(r.stdout)

    def test_need_filler_inside_the_window_goes_first_outside_it_does_not(self):
        out = self.node("""
          const mk = (id, pos, r) => ({ id, position: pos, consensus_rank: r });
          const ps = [mk("a","WR",1), mk("b","WR",2), mk("c","QB",3), mk("d","WR",4), mk("e","CB",10), mk("f","OT",30)];
          const s = { order: ["AAA", "BBB"], picks: [], mode: "all", team: null };
          const first = () => 0;                       // the weights then favour the front of the pool
          const take = (needs) => c.autoPick(s, ps, first, needs).id;
          console.log(JSON.stringify([
            take(undefined), take({}), take({ AAA: ["QB"] }),           // QB is 2 spots below the best: inside the window
            take({ AAA: ["CB"] }),                                       // CB is rank 10, 9 spots below: outside
            take({ AAA: ["OT", "CB"] }), take({ AAA: ["WR"] }), take({ BBB: ["QB"] }),
            c.NEED_WINDOW]));""")
        self.assertEqual(out, ["a", "a", "c", "a", "a", "a", "a", 6])

    def test_boundary_is_inclusive_and_only_listed_needs_count(self):
        out = self.node("""
          const mk = (id, pos, r) => ({ id, position: pos, consensus_rank: r });
          const ps = [mk("a","WR",1), mk("b","WR",2), mk("g","CB",7), mk("h","CB",8)];
          const s = { order: ["AAA"], picks: [], mode: "all", team: null };
          console.log(JSON.stringify([c.autoPick(s, ps, () => 0, { AAA: ["CB"] }).id]));""")
        self.assertEqual(out, ["g"])        # rank 7 is exactly 6 spots behind rank 1

    def test_best_available_ignores_needs_and_the_full_auto_run_is_valid(self):
        out = self.node("""
          const needs = c.needsMap({ needs: { teams: { MIA: [{ pos: "QB" }, { pos: "OT" }], ATL: [{ pos: "EDGE" }] } } });
          const s = c.newState(data, "all", null, null, true);
          const best = c.bestAvailable(s, data.prospects).id;
          const noNeeds = data.order.picks.map(k => k.team);
          let n = 0;
          while (!c.isDone(s)) { c.userPick(s, c.bestAvailable(s, data.prospects).id, data.prospects, null, true, needs); n++; }
          const ids = s.picks.map(p => p.id);
          console.log(JSON.stringify([best, ids[0] === best, new Set(ids).size, needs.MIA, needs.ATL]));""")
        self.assertEqual(out[1:], [True, 32, ["QB", "OT"], ["EDGE"]])

    def test_computer_fills_needs_more_often_and_stays_close_to_the_board(self):
        out = self.node("""
          const needs = c.needsMap(Object.assign({}, data, { needs: JSON.parse(require("fs").readFileSync(%s, "utf8")) }));
          let hit = 0, hitBase = 0, total = 0, worst = 0;
          const rng = (() => { let x = 7; return () => (x = (x * 16807) %% 2147483647) / 2147483647; })();
          for (let n = 0; n < 200; n++) {
            const withN = c.newState(data, "team", "MIA", rng, false), base = c.newState(data, "team", "MIA", rng, false);
            for (const [s, m] of [[withN, needs], [base, {}]]) {
              while (!c.isDone(s)) c.userPick(s, c.available(s, data.prospects)[0].id, data.prospects, rng, false, m);
              s.picks.forEach((p, i) => { if (p.own) return; const pr = data.prospects.find(q => q.id === p.id);
                total += s === withN ? 1 : 0;
                if (needs[s.order[i]].includes(pr.position)) { if (s === withN) hit++; else hitBase++; }
                if (s === withN) worst = Math.max(worst, pr.consensus_rank - (i + 1)); });
            }
          }
          console.log(JSON.stringify([hit > hitBase, worst]));""" % json.dumps(md.NEEDS_PATH))
        self.assertTrue(out[0])
        self.assertLessEqual(out[1], 40)


if __name__ == "__main__":
    unittest.main()
