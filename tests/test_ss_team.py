"""Start/Sit command center (static/ss-team.js): the pure helpers run under node, plus wiring checks."""
import json
import os
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def run(body):
    code = f'const S = require({json.dumps(os.path.join(ROOT, "static/ss-team.js"))});' \
           f'const P = (id, slot, pos, proj, st, x) => Object.assign({{ player_id: id, slot, position: pos, PROJ: proj, is_starter: st, floor: proj * 0.5, ceiling: proj * 1.6 }}, x || {{}});' \
           f'console.log(JSON.stringify((() => {{ {body} }})()));'
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
    if r.returncode:
        raise AssertionError(r.stderr[-1500:])
    return json.loads(r.stdout)


class HelperTests(unittest.TestCase):
    ROSTER = 'const me = [P("a","QB","QB",20,true), P("b","FLEX","WR",12,true), P("c",null,"RB",14.4,false), P("d",null,"QB",19,false), P("e",null,"WR",9,false,{on_bye:true})];'

    def test_total_counts_starters_only(self):
        self.assertEqual(run(self.ROSTER + "return S.total(me);"), 32)

    def test_a_flex_slot_takes_rb_wr_te_but_a_qb_slot_only_a_qb(self):
        out = run("return [S.eligible('FLEX','RB'), S.eligible('FLEX','QB'), S.eligible('QB','QB'), S.eligible('QB','RB'), S.eligible('SUPER_FLEX','QB'), S.eligible('RB/WR','TE'), S.eligible('D/ST','DEF')];")
        self.assertEqual(out, [True, False, True, False, True, False, True])

    def test_candidates_are_eligible_bench_players_best_first_with_the_point_change(self):
        out = run(self.ROSTER + 'return [S.candidates(me, "b").map(c => [c.player.player_id, c.delta]), S.candidates(me, "a").map(c => [c.player.player_id, c.delta])];')
        self.assertEqual(out[0], [["c", 2.4]])                  # the bye-week WR is not offered, the QB cannot take a FLEX
        self.assertEqual(out[1], [["d", -1.0]])

    def test_swap_moves_the_slot_and_leaves_the_original_untouched(self):
        out = run(self.ROSTER + 'const n = S.swap(me, "b", "c"); return [n.filter(p => p.is_starter).map(p => p.player_id + ":" + p.slot), me.filter(p => p.is_starter).map(p => p.player_id), S.total(n)];')
        self.assertEqual(out[0], ["a:QB", "c:FLEX"])
        self.assertEqual(out[1], ["a", "b"])
        self.assertEqual(out[2], 34.4)

    def test_an_illegal_swap_returns_the_roster_unchanged(self):
        out = run(self.ROSTER + 'return [S.swap(me, "b", "d") === me, S.swap(me, "c", "b") === me, S.swap(me, "zz", "c") === me];')
        self.assertEqual(out, [True, True, True])

    def test_status_counts_active_open_and_bye_or_out(self):
        out = run('const me = [P("a","QB","QB",20,true), P("b","WR","WR",0,true,{on_bye:true}), P("c","RB","RB",8,true,{injury_status:"Out"}), P("d",null,"WR",9,false,{on_bye:true})]; return S.status(me);')
        self.assertEqual(out, {"active": 1, "open": 2, "empty": 0, "offline": 3})

    def test_win_probability_is_built_from_the_servers_per_player_numbers(self):
        out = run('const mk = (id) => [P(id,"QB","QB",99,true)]; const x = (m, v) => ({mean: m, var: v});'
                  'const wp = (a, b) => S.winProb(mk("me"), mk("op"), {me: a, op: b});'
                  'return [wp(x(100,50), x(100,50)), wp(x(120,50), x(100,50)), wp(x(80,50), x(100,50)), wp(x(10,0), x(9,0)),'
                  ' S.winProb(mk("me"), null, {}), S.winProb(mk("me"), mk("op"), null), S.wpShown(0.999), S.wpShown(0.001)];')
        self.assertAlmostEqual(out[0], 0.5, places=6)
        self.assertAlmostEqual(out[1], 0.97725, places=4)          # margin 20 over sd 10: two standard deviations
        self.assertAlmostEqual(out[2], 0.02275, places=4)
        self.assertEqual(out[3:], [1, None, None, 99, 1])

    def test_apply_lineup_reseats_everyone(self):
        out = run(self.ROSTER + 'const n = S.applyLineup(me, [{slot:"QB", player_id:"d"}, {slot:"FLEX", player_id:"c"}]); return n.filter(p => p.is_starter).map(p => p.player_id + ":" + p.slot);')
        self.assertEqual(sorted(out), ["c:FLEX", "d:QB"])


class WiringTests(unittest.TestCase):
    def read(self, rel):
        with open(os.path.join(ROOT, rel)) as f:
            return f.read()

    def test_the_command_center_sits_at_the_top_of_start_sit_with_a_drawer(self):
        html = self.read("static/index.html")
        body = html.index('id="startsit-body"')
        self.assertLess(body, html.index('id="ss-hero"'))
        self.assertLess(html.index('id="ss-hero"'), html.index('id="track-record-strip"'))
        self.assertIn('id="sst-drawer"', html)
        self.assertLess(html.index('src="/ss-team.js"'), html.index('src="/app.js"'))

    def test_start_sit_loads_it_and_never_sends_you_to_the_big_board(self):
        js = self.read("static/app.js")
        body = js[js.index("async function loadStartSitTab"):]
        self.assertIn("SSTeam.load()", body[:900])
        ss = self.read("static/ss-team.js")
        self.assertNotIn("switchTab", ss)
        self.assertNotIn('"board"', ss)

    def test_it_is_precached_and_served_without_caching(self):
        self.assertIn('"/ss-team.js"', self.read("static/sw.js"))
        from fastapi.testclient import TestClient
        import server
        r = TestClient(server.app).get("/ss-team.js")
        self.assertEqual((r.status_code, r.headers.get("cache-control")), (200, "no-cache"))

    def test_motion_is_switched_off_for_reduced_motion(self):
        css = self.read("static/style.css")
        self.assertIn("@keyframes sstSwap", css)
        self.assertIn(".sst-drawer, .sst-scrim { transition: none; }", css)


if __name__ == "__main__":
    unittest.main()


class AvailabilityTests(unittest.TestCase):
    def test_an_unavailable_starter_is_flagged_for_replacement_not_left_as_a_normal_slot(self):
        ss = open(os.path.join(ROOT, "static/ss-team.js")).read()
        self.assertIn("needAlert", ss)
        self.assertIn('"FILL"', ss)
        self.assertIn("can\\'t play this week", ss)

    def test_status_and_live_markers_come_from_the_shared_renderers(self):
        ss = open(os.path.join(ROOT, "static/ss-team.js")).read()
        self.assertIn("window.statusFlagsHtml", ss)
        self.assertIn("LiveTab.liveTeams", ss)
        self.assertIn("live-mark", ss)

    def test_ruled_out_ir_and_pup_starters_count_as_open_slots(self):
        out = run('const me = [P("a","QB","QB",20,true), P("b","RB","RB",0,true,{injury_status:"PUP"}), P("c","WR","WR",0,true,{injury_status:"IR"}), P("d","TE","TE",9,true,{injury_status:"Out"})]; return S.status(me);')
        self.assertEqual(out, {"active": 1, "open": 3, "empty": 0, "offline": 3})


class ReplacementTests(unittest.TestCase):
    ROSTER = ('const me = [P("cmc","RB","RB",0,true,{on_bye:true,player_display_name:"CMC"}), P("w","WR","WR",17,true), P("flex","FLEX","WR",0,true,{injury_status:"IR"}),'
              ' P("sadiq",null,"RB",9,false), P("watkins",null,"WR",8.1,false), P("byewr",null,"WR",20,false,{on_bye:true}), P("te",null,"TE",6,false)];')

    def test_each_starter_who_cannot_play_gets_the_best_eligible_bench_options(self):
        out = run(self.ROSTER + "return S.replacements(me, 2).map(r => [r.starter.player_id, r.options.map(o => [o.player.player_id, o.delta])]);")
        self.assertEqual(out[0], ["cmc", [["sadiq", 9.0]]])                   # only an RB can take the RB slot
        self.assertEqual(out[1][0], "flex")
        self.assertEqual([o[0] for o in out[1][1]], ["sadiq", "watkins"])      # FLEX takes RB/WR/TE, best first; the bye WR is never offered

    def test_nobody_to_replace_means_nothing(self):
        self.assertEqual(run('const me = [P("a","QB","QB",20,true), P("b",null,"QB",10,false)]; return S.replacements(me, 2);'), [])

    def test_a_slot_with_no_eligible_bench_player_still_reports_the_gap(self):
        out = run('const me = [P("k","K","K",0,true,{on_bye:true}), P("b",null,"WR",10,false)]; return S.replacements(me, 2).map(r => [r.starter.player_id, r.options.length]);')
        self.assertEqual(out, [["k", 0]])


class MyTeamBannerTests(unittest.TestCase):
    def test_my_team_names_who_can_take_a_dead_starters_slot_and_links_to_start_sit(self):
        js = open(os.path.join(ROOT, "static/app.js")).read()
        self.assertIn("function replacementBannerHtml", js)
        self.assertIn("SSTeam.replacements", js)
        self.assertIn("can't play this week. Start", js)
        self.assertIn('id="rb-go"', js)
        self.assertIn('switchTab("startsit")', js[js.index('$("#rb-go")'):][:80])


class LayoutTests(unittest.TestCase):
    ROSTER = ('const me = [P("q","QB","QB",20,true), P("r1","RB","RB",15,true), P("r2","RB","RB",12,true), P("w1","WR","WR",17,true), P("w2","WR","WR",14,true), P("w3","WR","WR",9,true),'
              ' P("t","TE","TE",8,true), P("f","FLEX","WR",10,true), P("sf","SUPER_FLEX","QB",18,true), P("k","K","K",7,true), P("d","DEF","DEF",6,true), P("bn",null,"RB",5,false)];')

    def test_rows_stack_vertically_in_football_order(self):
        out = run(self.ROSTER + "return S.layout(me).map(r => r.key);")
        self.assertEqual(out, ["QB", "RB", "WR", "TE", "FLEX", "K", "DEF"])

    def test_each_position_has_its_own_row_with_its_players_side_by_side(self):
        out = run(self.ROSTER + 'const L = S.layout(me); const ids = (k) => L.filter(r => r.key === k)[0].cols.map(c => c.map(p => p.player_id)); return [ids("RB"), ids("WR")];')
        self.assertEqual(out, [[["r1", "r2"]], [["w1", "w2", "w3"]]])

    def test_flex_and_superflex_slots_share_the_flex_row(self):
        out = run(self.ROSTER + 'return S.layout(me).filter(r => r.key === "FLEX")[0].cols[0].map(p => p.player_id);')
        self.assertEqual(out, ["f", "sf"])

    def test_empty_groups_are_skipped_and_bench_players_never_appear(self):
        out = run('const me = [P("q","QB","QB",20,true), P("bn",null,"RB",9,false)]; return S.layout(me).map(r => r.key);')
        self.assertEqual(out, ["QB"])

    def test_only_rbs_or_only_wrs_still_form_a_row(self):
        out = run('const me = [P("r","RB","RB",20,true)]; return S.layout(me).map(r => [r.key, r.cols.length]);')
        self.assertEqual(out, [["RB", 1]])

    def test_espn_slot_labels_group_correctly(self):
        out = run('const me = [P("a","RB/WR/TE","WR",10,true), P("b","D/ST","DEF",5,true), P("c","OP","QB",12,true)]; return S.layout(me).map(r => r.key);')
        self.assertEqual(out, ["FLEX", "DEF"])

    def test_the_lineup_renders_with_the_layout_and_the_cursor_glow_is_off_on_start_sit(self):
        ss = open(os.path.join(ROOT, "static/ss-team.js")).read()
        self.assertIn("layout(mine)", ss)
        self.assertIn("sst-row", ss)
        css = open(os.path.join(ROOT, "static/style.css")).read()
        self.assertIn("#tab-startsit .lab-card::after", css)


class BrowserPreviewTests(unittest.TestCase):
    def run_browser(self, body):
        source = os.path.join(ROOT, "static/ss-team.js")
        fixture = r"""
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const hero = {innerHTML: ""};
const score = {textContent: ""};
const advisorCalls = [];
const team = {
    nfl_week: 6,
    my_team: {team_name: "Fixture team", players: [
        {player_id: "q", player_display_name: "Starter", position: "QB", slot: "QB", is_starter: true, PROJ: 12},
        {player_id: "b", player_display_name: "Backup", position: "QB", is_starter: false, PROJ: 20},
    ]},
};
const context = {
    document: {
        getElementById() {},
        addEventListener() {},
        querySelector(selector) {
            if (selector === "#ss-hero") return hero;
            if (selector === "#sst-me") return score;
            return null;
        },
    },
    matchMedia: () => ({matches: true}),
    headshotAttrs: () => "",
    scoringQS: () => "&rec=1",
    renderLineupAdvisor: (...args) => advisorCalls.push(args),
    api: async (path) => {
        assert.equal(path, "/api/myteam?rec=1");
        return team;
    },
};
context.window = context;
vm.runInNewContext(fs.readFileSync(process.argv[1], "utf8"), context);
const {SSTeam} = context;
const solution = {week: 6, lineup: [{slot: "QB", player_id: "b"}]};

function assertStarter(id, projection) {
    assert.match(hero.innerHTML, new RegExp('class="sst-slot" data-pid="' + id + '"'));
    assert.match(hero.innerHTML, new RegExp('<b>' + projection.replace(".", "[.]") + '</b>'));
}
"""
        script = fixture + "\n(async () => {\n" + body + "\n})().catch(error => {\n" \
            "console.error(error); process.exitCode = 1;\n});"
        result = subprocess.run(["node", "-e", script, source], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_preview_and_restore_render_the_correct_starter(self):
        self.run_browser(r"""
await SSTeam.load();
assert.match(hero.innerHTML, /Synced lineup/);
assertStarter("q", "12.0");
assert.equal(SSTeam.preview(solution), true);
assert.match(hero.innerHTML, /Preview only/);
assert.match(hero.innerHTML, /Restore synced lineup/);
assertStarter("b", "20.0");
SSTeam.restore();
assert.match(hero.innerHTML, /Synced lineup/);
assert.doesNotMatch(hero.innerHTML, /Preview only/);
assertStarter("q", "12.0");
""")

    def test_stale_week_and_unknown_players_leave_the_current_lineup_intact(self):
        self.run_browser(r"""
await SSTeam.load();
assert.equal(SSTeam.preview(solution), true);
const preview = hero.innerHTML;
assert.equal(SSTeam.preview({...solution, week: 5}), false);
assert.equal(SSTeam.preview({week: 6, lineup: [{slot: "QB", player_id: "unknown"}]}), false);
assert.equal(hero.innerHTML, preview);
""")

    def test_reset_invalidates_an_inflight_load_and_allows_a_fresh_load(self):
        self.run_browser(r"""
await SSTeam.load();
assert.equal(SSTeam.preview(solution), true);
SSTeam.reset();
assert.equal(SSTeam.preview(solution), false);
let resolveRoster;
const fixtureApi = context.api;
context.api = () => new Promise(resolve => { resolveRoster = resolve; });
const pending = SSTeam.load();
assert.match(hero.innerHTML, /Loading your team/);
SSTeam.reset();
resolveRoster(team);
await pending;
assert.match(hero.innerHTML, /Loading your team/);
assert.equal(SSTeam.preview(solution), false);
context.api = fixtureApi;
await SSTeam.load();
assertStarter("q", "12.0");
assert.equal(SSTeam.preview(solution), true);
""")
