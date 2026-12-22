"""Game Plan (static/game-plan.js), My League's four views (static/league.js) and the playoff odds behind them."""
import json
import os
import re
import subprocess
import unittest
from types import SimpleNamespace

from engine import my_league

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


def node(body):
    r = subprocess.run(["node", "-e", body], capture_output=True, text=True, cwd=ROOT)
    if r.returncode:
        raise AssertionError(r.stderr)
    return json.loads(r.stdout)


# A one-QB, two-RB, one-FLEX team. h(n) = kicks off n hours from now.
PLAN = """
const G = require("./static/game-plan.js"), now = Date.now();
const h = (n) => new Date(now + n * 3600000).toISOString();
const P = (id, position, slot, PROJ, kick, extra) => Object.assign({ player_id: id, player_display_name: id, position, slot: slot || position,
  is_starter: !!slot, PROJ, kickoff: kick == null ? null : h(kick) }, extra);
const base = (o) => { o = o || {}; return [P("QB1", "QB", "QB", 18, 30, o.QB1), P("RB1", "RB", "RB", 14, 30, o.RB1), P("RB2", "RB", "RB", 10, 30, o.RB2),
  P("FX", "WR", "FLEX", 9, 30, o.FX), P("BN", "RB", null, 8, 30, o.BN), P("BW", "WR", null, 7, 30, o.BW)]; };
const ctx = (players, extra) => Object.assign({ players, opp: null, inputs: null, now, week: 10, live: true, lab: null, waivers: null, alerts: [], next: null, failed: {} }, extra);
const brief = (p) => ({ phase: p.phase, keys: p.items.map((i) => i.key), kinds: p.items.map((i) => i.kind) });
const out = (v) => console.log(JSON.stringify(v));
"""


class Plan(unittest.TestCase):
    def test_a_set_lineup_has_nothing_to_do_and_claims_only_what_was_checked(self):
        r = node(PLAN + """const c = ctx(base(), { lab: { mode_used: "balanced", changes: [] } }), p = G.build(c);
          out([brief(p), G.restLine(p, c), G.restLine(p, ctx(base(), { waivers: { has_league: true } })), G.restLine(p, ctx(base(), { failed: { lab: true } }))])""")
        self.assertEqual(r[0], {"phase": "open", "keys": [], "kinds": []})
        self.assertNotIn("waivers", r[1][1])
        self.assertIn("waivers", r[2][1])
        self.assertIn("projects better", r[3][1])        # the Lab failed: only the projections were compared

    def test_dead_slots_come_first_and_are_covered_before_the_lab_answers(self):
        r = node(PLAN + """const p = G.build(ctx(base({ RB2: { on_bye: true, PROJ: 0, kickoff: null } }), {
            waivers: { has_league: true, smart_match: [{ player_id: "W", name: "W", gain_ros: 3, drop: { player_id: "BW", name: "BW" } }] } }));
          out([brief(p), p.items[0].move.gain, p.items[0].move.out.player_id])""")
        self.assertEqual(r[0]["keys"], ["lineup:BN", "waiver:W"])
        self.assertEqual(r[1:], [8, "RB2"])

    def test_an_empty_slot_nobody_can_fill_points_to_waivers(self):
        r = node(PLAN + """const p = G.build(ctx(base({ QB1: { empty: true, position: null, PROJ: 0, kickoff: null } })));
          out([brief(p), p.items[0].slot])""")
        self.assertEqual(r[0]["kinds"], ["gap"])
        self.assertEqual(r[1], "QB")

    def test_the_lab_is_filtered_the_way_start_sit_filters_it(self):
        lab = """{ mode_used: MODE, changes: [{ slot: "RB", in: "BN", out: "RB2" }, { slot: "FLEX", in: "BW", out: "FX" }] }"""
        r = node(PLAN + """const up = base({ BN: { PROJ: 13 } }), late = base({ BN: { PROJ: 13, kickoff: h(-1) } });
          const run = (pl, m) => brief(G.build(ctx(pl, { lab: %s }))).keys;
          out([run(up, "balanced"), run(up, "upside"), run(late, "balanced")])""" % lab.replace("MODE", "m"))
        self.assertEqual(r[0], ["lineup:BN"])                       # the lower projection is dropped in a points lens
        self.assertEqual(sorted(r[1]), ["lineup:BN", "lineup:BW"])  # but kept when the lens is upside
        self.assertEqual(r[2], [])                                  # never a man whose game has started

    def test_without_the_lab_the_plan_falls_back_to_projections(self):
        r = node(PLAN + """const pl = base({ BN: { PROJ: 13 } }); out([brief(G.build(ctx(pl))).keys, brief(G.build(ctx(pl, { failed: { lab: true } }))).keys])""")
        self.assertEqual(r, [[], ["lineup:BN"]])

    def test_a_started_starter_is_never_swapped_even_if_he_was_out(self):
        r = node(PLAN + """out(brief(G.build(ctx(base({ RB2: { kickoff: h(-2), injury_status: "Out", PROJ: 0 } })))))""")
        self.assertEqual(r["keys"], [])

    def test_questionable_starter_deadline_is_the_last_cover_not_his_own_kickoff(self):
        r = node(PLAN + """const q = { injury_status: "Questionable", p_play: 0.6, kickoff: h(20) };
          const trap = G.build(ctx(base({ RB2: q, BN: { kickoff: h(4) } }))).items[0];
          const safe = G.build(ctx(base({ RB2: q, BN: { kickoff: h(22) } }))).items[0];
          const far = G.build(ctx(base({ RB2: { ...q, kickoff: h(90) }, BN: { kickoff: h(92) } }))).items;
          out([trap.trap, Math.round((trap.deadline - now) / 3600000), trap.cover.player_id, safe.trap, Math.round((safe.deadline - now) / 3600000), far.length])""")
        self.assertEqual(r, [True, 4, "BN", False, 20, 0])

    def test_urgency_reorders_and_expired_items_go(self):
        r = node(PLAN + """const i = (key, value, hrs) => ({ key, value, deadline: hrs == null ? null : now + hrs * 3600000 });
          out(G.rank([i("big-later", 4, 100), i("small-now", 2, 1), i("none", 4, null), i("gone", 99, -1)], now).map((x) => x.key))""")
        self.assertEqual(r, ["small-now", "big-later", "none"])

    def test_locked_and_finished_weeks_never_advise_on_played_games(self):
        r = node(PLAN + """const all = (e) => Object.fromEntries(["QB1", "RB1", "RB2", "FX", "BN", "BW"].map((k) => [k, e]));
          const locked = G.build(ctx(base({ ...all({ kickoff: h(-1) }), BN: { kickoff: h(-1), PROJ: 40 } })));
          const doneP = base({ ...all({ kickoff: h(-20), final: true }), BN: { kickoff: h(-20), final: true, PROJ: 40 } });
          const next = { week: 11, players: base({ BN: { PROJ: 15 } }), opp: base(), inputs: null, oppName: "Foe" };
          const c = ctx(doneP), ahead = G.build(ctx(doneP, { next }));
          const bye = ctx(doneP, { next: { week: 11, players: base({ BN: { PROJ: 15 } }), opp: null } });
          out([brief(locked), brief(G.build(c)), brief(ahead), ahead.items[0].next, ahead.week, brief(G.build(bye)), G.restLine(G.build(bye), bye)[1]])""")
        self.assertEqual(r[0], {"phase": "locked", "keys": [], "kinds": []})
        self.assertEqual(r[1], {"phase": "ahead", "keys": [], "kinds": []})
        self.assertEqual(r[2]["keys"], ["lineup:BN"])
        self.assertEqual(r[3:5], [True, 11])
        self.assertEqual(r[5]["keys"], [])
        self.assertIn("Week 11 matchup", r[6])

    def test_waivers_never_drop_the_man_the_plan_starts_and_small_gains_are_noise(self):
        r = node(PLAN + """const w = (drop, gain) => ({ has_league: true, league: { next_run: h(10) }, smart_match: [{ player_id: "W", name: "W", gain_ros: gain, drop: { player_id: drop, name: drop } }] });
          const pl = base({ BN: { PROJ: 13 } });
          out([w("BN", 3), w("BW", 3), w("BW", 0.3)].map((x) => brief(G.build(ctx(pl, { waivers: x }))).kinds.filter((k) => k === "waiver").length))""")
        self.assertEqual(r, [0, 1, 0])

    def test_only_a_pending_offer_that_involves_me_is_a_move(self):
        r = node(PLAN + """const a = (id, kind, me, status) => ({ id, kind, involves_me: me, trade: { status } });
          out(brief(G.build(ctx(base(), { alerts: [a(1, "offer", true, "Proposed"), a(2, "league_trade", false, "Completed"), a(3, "offer", true, "Completed"), a(4, "my_trade", true, "Completed")] }))).keys)""")
        self.assertEqual(r, ["trade:1"])

    def test_win_chance_uses_my_teams_own_model(self):
        r = node(PLAN + """const S = require("./static/ss-team.js"), opp = base(), pl = base({ BN: { PROJ: 16 } }), inputs = {};
          opp.concat(pl).forEach((p) => { inputs[p.player_id] = { mean: p.PROJ, var: 36 }; });
          const c = ctx(pl, { opp, inputs, lab: { mode_used: "balanced", changes: [{ slot: "RB", in: "BN", out: "RB2" }] } }), p = G.build(c);
          const after = pl.map((x) => x.player_id === "BN" ? { ...x, is_starter: true } : x.player_id === "RB2" ? { ...x, is_starter: false } : x);
          out([p.before, S.winProb(pl, opp, inputs), p.after, S.winProb(after, opp, inputs)])""")
        self.assertAlmostEqual(r[0], r[1])
        self.assertAlmostEqual(r[2], r[3])
        self.assertGreater(r[2], r[0])
        self.assertEqual(node(PLAN + "out([G.pct(0.999), G.pct(0.001), G.wpGain(0.004), G.wpGain(0.031)])"), [99, 1, None, 3])

    def test_it_is_wired_in_and_never_waited_for(self):
        app, sw, html, srv = (read(f) for f in ("static/app.js", "static/sw.js", "static/index.html", "server.py"))
        for src in (sw, html, srv):
            self.assertIn("game-plan.js", src)
        self.assertNotIn("await GamePlan", app)
        self.assertIn("GamePlan.slotHtml(data)", app)


LEAGUE = """
global.window = { location: { search: "" } }; global.document = { getElementById: () => null, addEventListener: () => {} };
global.state = {}; global.esc = String;
require("./static/league.js"); const L = window.LeagueTab, out = (v) => console.log(JSON.stringify(v));
const row = (id, rank, w, l, e) => Object.assign({ roster_id: id, name: "T" + id, rank, wins: w, losses: l, ties: 0, rem: 3 }, e);
const D = (rows, n, e) => Object.assign({ my_roster_id: 3, standings: { rows, playoff_teams: n }, week: {} }, e);
"""


class LeagueViews(unittest.TestCase):
    def test_every_old_section_name_still_opens_the_right_view(self):
        r = node(LEAGUE + """out(["standings", "playoffs", "power", "teams", "activity", "week", "lookback", "constructor", "nope"].map((v) => { const x = L.resolve(v); return [x.view, x.feed, x.jump]; }))""")
        self.assertEqual(r, [["standings", None, None], ["standings", None, "lg-playoffs"], ["teams", None, None], ["teams", None, None], ["activity", None, None],
                             ["week", None, None], ["activity", "graded", None], ["standings", None, None], ["standings", None, None]])
        js = read("static/league.js")
        self.assertEqual(len(re.findall(r'\["\w+", "[^"]+"\]', js[js.index("var VIEWS"):js.index("var ALIAS")])), 4)

    def test_playoff_answer(self):
        r = node(LEAGUE + """const a = (mine, e) => L.playoffAnswer(D([row(1, 1, 8, 2), row(2, 2, 6, 4), mine], 2, e)).head;
          out([a(row(3, 3, 5, 5, { games_back: 1, odds: 0.4 })), a(row(3, 3, 5, 5, { games_back: 1 })), a(row(3, 3, 1, 9, { games_back: 5, clinch: "eliminated" })),
            a(row(3, 3, 5, 5, { games_back: 1, rem: 0 })), L.playoffAnswer(D([row(3, 1, 8, 2, { clinch: "clinched" }), row(1, 2, 5, 5)], 1)).head,
            L.playoffAnswer(D([row(3, 1, 8, 2), row(1, 2, 5, 5)], 2)).head, L.playoffAnswer(D([row(1, 1, 8, 2)], 1)),
            L.playoffAnswer(D([row(1, 1, 8, 2), row(2, 2, 6, 4), row(3, 3, 5, 5, { games_back: 1, odds: 0.4 })], 2)).line])""")
        self.assertEqual(r[:7], ["Work to do", "Out, as it stands", "You're out", "You missed the playoffs", "You're in", "You're in", None])
        self.assertEqual(r[7], "You're 3rd, 1 game behind T2 for the last spot, with 3 games left.")

    def test_only_proof_reads_as_certain(self):
        self.assertEqual(node(LEAGUE + "out([L.oddsText(1, null), L.oddsText(0, null), L.oddsText(0.5), L.oddsText(1, 'clinched'), L.oddsText(null)])"),
                         [">99%", "<1%", "50%", "100%", None])

    def test_stakes_come_from_my_own_next_game(self):
        r = node(LEAGUE + """const d = D([row(1, 1, 8, 2), row(3, 2, 6, 4, { if_win: 0.8, if_lose: 0.35 })], 1, { stakes: { week: 12, games: [[1, 3]] } });
          out([L.stakesAnswer(d), L.stakesAnswer(D([row(3, 1, 1, 1)], 1))])""")
        self.assertEqual((r[0]["head"], r[0]["win"], r[0]["lose"], r[0]["swing"]), ("Week 12 vs T1", "80%", "35%", 45))
        self.assertIsNone(r[1])

    def test_trade_grades_are_visible(self):
        # --gd is set with its unit; multiplying it by 1ms voided the animation, and the letter never appeared
        self.assertNotRegex(read("static/league.css"), r"var\(--gd[^)]*\) \* 1ms")


class PlayoffOdds(unittest.TestCase):
    def teams(self, wins):
        return [{"roster_id": i, "wins": w, "losses": 10 - w, "ties": 0, "w": w, "l": 10 - w, "t": 0, "pf": 1000.0 + w, "pct": w / 10} for i, w in enumerate(wins)]

    def test_adds_up_to_the_spots_and_a_win_never_hurts(self):
        weekly = {i: [90 + 5 * i, 110 + 5 * i, 100 + 5 * i, 95 + 5 * i] for i in range(4)}
        o = my_league.playoff_odds(self.teams([5, 5, 5, 5]), weekly, [[(0, 1), (2, 3)], [(0, 2), (1, 3)]], 2)
        self.assertAlmostEqual(sum(x["odds"] for x in o.values()), 2, places=1)
        self.assertGreater(o[3]["odds"], o[0]["odds"])
        for x in o.values():
            self.assertGreater(x["if_win"], x["if_lose"])
        self.assertEqual(o, my_league.playoff_odds(self.teams([5, 5, 5, 5]), weekly, [[(0, 1), (2, 3)], [(0, 2), (1, 3)]], 2))

    def test_says_nothing_without_enough_to_go_on(self):
        t, w, s = self.teams([5, 5, 5, 5]), {i: [100.0] * 4 for i in range(4)}, [[(0, 1), (2, 3)]]
        self.assertIsNone(my_league.playoff_odds(t, w, [], 2))
        self.assertIsNone(my_league.playoff_odds(t, w, s, 4))
        self.assertIsNone(my_league.playoff_odds(t, {i: [100.0] * 2 for i in range(4)}, s, 2))
        self.assertIsNone(my_league.playoff_odds(t, w, s, None))

    def test_a_locked_race_is_locked(self):
        o = my_league.playoff_odds(self.teams([10, 9, 1, 0]), {i: [100.0, 110.0, 90.0] for i in range(4)}, [[(0, 1), (2, 3)]], 2)
        self.assertEqual([o[i]["odds"] for i in range(4)], [1.0, 1.0, 0.0, 0.0])

    def test_espn_schedule_must_line_up(self):
        def team(i, opps, outcomes):
            return SimpleNamespace(team_id=i, schedule=[SimpleNamespace(team_id=o) for o in opps], outcomes=outcomes, scores=[100.0, 90.0, 0, 0])
        good = [team(1, [2, 3, 4, 2], ["W", "L", "U", "U"]), team(2, [1, 4, 3, 1], ["L", "W", "U", "U"]),
                team(3, [4, 1, 2, 4], ["W", "W", "U", "U"]), team(4, [3, 2, 1, 3], ["L", "L", "U", "U"])]
        weekly, ahead, nxt = my_league.espn_schedule(good, 4)
        self.assertEqual((ahead, nxt, weekly[1]), ([[(1, 4), (2, 3)], [(1, 2), (3, 4)]], 3, [100.0, 90.0]))
        good[0].schedule[2] = SimpleNamespace(team_id=2)
        self.assertEqual(my_league.espn_schedule(good, 4)[1], [])


class LabCache(unittest.TestCase):
    def test_key_changes_when_anything_the_lab_reads_changes(self):
        import server
        p = {"player_id": "1", "slot": "RB", "is_starter": True, "PROJ": 10.0, "kickoff": "2026-12-20T18:00:00+00:00"}
        r = {"league_id": "L", "nfl_week": 15, "my_team": {"players": [p]}, "opponent": None}
        at = lambda hour: server.datetime.datetime(2026, 12, 20, hour, tzinfo=server.datetime.timezone.utc)
        k = server._lab_key(1, r, {}, at(17))
        self.assertEqual(k, server._lab_key(1, r, {}, at(16)))
        self.assertNotEqual(k, server._lab_key(1, r, {}, at(19)))
        self.assertNotEqual(k, server._lab_key(2, r, {}, at(17)))
        self.assertNotEqual(k, server._lab_key(1, dict(r, my_team={"players": [dict(p, injury_status="Out")]}), {}, at(17)))


if __name__ == "__main__":
    unittest.main()
