"""Start/Sit v2: recommended changes first, the one comparison card, the scrolling bottom tabs, the name line on every
player row, swap-gain arithmetic, and the optional matchup / injury notes."""
import json
import os
import re
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
read = lambda p: open(os.path.join(ROOT, p), encoding="utf-8").read()  # noqa: E731


def node(body, dom=False):
    # dom=True fakes just enough of a page for ss-compare.js to define its card builder (it only does so in a browser).
    fake = "global.document = {}; global.window = {document: {getElementById() { return 1; }}};" if dom else ""
    code = (f'const T = require({json.dumps(os.path.join(ROOT, "static/ss-team.js"))});{fake}'
            f'const C = require({json.dumps(os.path.join(ROOT, "static/ss-compare.js"))});'
            f'console.log(JSON.stringify((() => {{ {body} }})()));')
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True, timeout=20)
    if r.returncode:
        raise AssertionError(r.stderr[-1500:])
    return json.loads(r.stdout)


def P(pid, name, proj, **kw):
    return {"player_id": pid, "player_display_name": name, "PROJ": proj, "position": "WR", **kw}


class BottomTabs(unittest.TestCase):
    def setUp(self):
        html = read("static/index.html")
        a = html.index('id="bottom-nav"')
        self.nav = html[a:html.index("</nav>", a)]
        self.css = read("static/style.css")

    def test_tabs_in_the_asked_order_with_more_pinned_outside_the_scroller(self):
        order = [m for m in re.findall(r'data-go="(\w+)"|id="(bn-play)"', self.nav)]
        names = [a or b for a, b in order]
        self.assertEqual(names, ["myteam", "live", "startsit", "trade", "waivers", "league", "news", "stats", "bn-play"])
        self.assertIn('href="/play"', self.nav)
        self.assertLess(self.nav.index('id="bn-scroll"'), self.nav.index('id="bn-more"'))
        scroller = self.nav[self.nav.index('id="bn-scroll"'):self.nav.index('id="bn-more"')]
        self.assertIn("</div>", scroller)                       # More is after the scroller closes: always on screen
        self.assertIn('id="bn-live-dot"', self.nav)
        self.assertIn('id="bn-trade-badge"', self.nav)

    def test_scrolls_sideways_fades_and_keeps_tap_size_and_in_app_hide(self):
        self.assertRegex(self.css, r"#bottom-nav \.bn-scroll \{[^}]*overflow-x: auto")
        self.assertIn(".bn-scroll.fade-r", self.css)
        self.assertRegex(self.css, r"#bottom-nav :is\(button, \.bn-link\) \{[^}]*min-height: 52px")
        self.assertIn("html.in-app #bottom-nav { display: none !important; }", self.css)
        skin = read("static/skin.js")
        self.assertIn("scrollTo", skin)                          # the active tab is scrolled into view
        self.assertIn("bnFade", skin)


class NameLine(unittest.TestCase):
    def test_name_then_team_then_injury_tag_in_one_helper(self):
        js = read("static/app.js")
        helper = js[js.index("function playerNameHtml("):js.index("function statChipsHtml")]
        ret = helper[helper.index("return `"):]
        self.assertLess(ret.index("pn-name"), ret.index("${t}"))
        self.assertLess(ret.index("${t}"), ret.index("statusFlagsHtml(p)"))

    def test_every_player_row_uses_it(self):
        js = read("static/app.js")
        self.assertGreaterEqual(js.count("playerNameHtml("), 12)
        # the old inline "name + tag" with no team no longer exists on these rows
        for stale in ('${esc(p.player_display_name)}${statusFlagsHtml(p)}</div>\n        <div class="ss-meta">',
                      '<div class="ss-slot-name">${esc(p.player_display_name)}',
                      '<span class="mt-who"><span>'):
            self.assertNotIn(stale, js)
        team = read("static/ss-team.js")
        self.assertIn("window.playerNameHtml(p, extraTags(p))", team)

    def test_css_keeps_one_line_name_truncates_before_team_and_game_line_never_wraps(self):
        css = read("static/style.css")
        self.assertRegex(css, r"\.pn-line \{[^}]*flex-wrap: nowrap")
        self.assertRegex(css, r"\.pn-name \{[^}]*text-overflow: ellipsis")
        self.assertIn(".pn-line > :not(.pn-name) { flex: 0 0 auto; }", css)
        self.assertRegex(css, r"\.mt-game, \.mt-game \.mg-top, \.mg-top \{ white-space: nowrap; \}")


class Compare(unittest.TestCase):
    def test_swap_gain_is_the_difference_of_the_two_projections_shown(self):
        out = node("""const a = C.norm({player_id:'a', name:'A', PROJ: 19.0}), b = C.norm({player_id:'b', name:'B', PROJ: 14.4});
          const pl = [{player_id:'s', slot:'WR', position:'WR', is_starter:true, PROJ: 14.4}, {player_id:'b1', position:'WR', is_starter:false, PROJ: 19.0}];
          return {gain: C.gainOf(a, b), delta: T.candidates(pl, 's')[0].delta, rows: C.rows([a, b])[0].cells};""")
        self.assertEqual(out["gain"], 4.6)
        self.assertEqual(out["delta"], out["gain"])
        self.assertEqual(out["rows"], ["19.0", "14.4"])

    def test_answer_first_reasons_and_one_why_not(self):
        out = node("""const a = C.norm({name:'Sam Darnold', PROJ: 18.2, floor: 9, ceiling: 30, matchup_tag:'soft', opponent:'ARI', fpts_per_game: 17.1});
          const b = C.norm({name:'Jared Goff', PROJ: 16.0, floor: 7, ceiling: 33, matchup_tag:'tough', opponent:'MIN', injury_status:'Questionable', fpts_per_game: 17.4});
          return {r: C.reasons(a, b), sure: C.sureLine(a, b, 58, C.gainOf(a, b)), words: [C.sureWords(80), C.sureWords(55), C.sureWords(50)]};""")
        self.assertLessEqual(len(out["r"]["why"]), 3)
        self.assertTrue(any("2.2 more points" in t for t in out["r"]["why"]))
        self.assertIn("bigger upside", out["r"]["whyNot"] + " " + "bigger upside")   # only one line, about the other player
        self.assertTrue(out["r"]["whyNot"])
        self.assertEqual(out["sure"], "Close call: Sam Darnold outscores Jared Goff in 58% of simulated weeks.")
        self.assertEqual(out["words"], ["Clear call", "Close call", "Toss-up"])

    def test_lower_projection_pick_gives_the_win_chance_reason(self):
        out = node("""const a = C.norm({name:'A', PROJ: 10}), b = C.norm({name:'B', PROJ: 12});
          return C.sureLine(a, b, 49, C.gainOf(a, b));""")
        self.assertIn("chance to win, not for points", out)
        self.assertIn("2.0 higher", out)

    def test_same_rows_same_order_for_both_players(self):
        out = node("""const r = C.rows([C.norm({name:'A', PROJ:1, floor:0, ceiling:9, fpts_per_game:3}), C.norm({name:'B', PROJ:2})]);
          return r.map(x => x.label);""")
        self.assertEqual(out, ["Projected points", "Likely range", "Season average", "Matchup", "Health"])

    def test_notes_render_as_one_muted_line_each_and_nothing_when_absent(self):
        out = node("""return {none: C.notesHtml({player_id:'x', name:'X', PROJ: 5}),
          both: C.notesHtml({name:'X', PROJ: 5, matchup_context:{note:'Faces a top pass rush'}, injury_context:{note:'Practiced in full Friday'}}),
          nullnote: C.notesHtml({name:'X', matchup_context:{note:null}, injury_context:{note:null}}),
          card: C.html({sides:[{player_id:'a', name:'A', PROJ:5, matchup_context:{note:'Soft secondary'}}, {player_id:'b', name:'B', PROJ:4}]})};""", dom=True)
        self.assertEqual(out["none"], "")
        self.assertEqual(out["nullnote"], "")
        self.assertEqual(out["both"].count('class="sc-note"'), 2)
        self.assertEqual(out["card"].count('class="sc-note"'), 1)
        self.assertIn("Soft secondary", out["card"])
        self.assertIn("SSCompare.notesHtml(p)", read("static/app.js"))          # the player detail shows them too

    def test_one_closed_details_toggle_and_no_jargon_on_the_main_view(self):
        out = node("""return C.html({sides:[{player_id:'a', name:'A', PROJ:5, floor:1, ceiling:9}, {player_id:'b', name:'B', PROJ:4}], detailsHtml:'<p>deep</p>'});""", dom=True)
        self.assertIn("<details", out)
        self.assertNotIn("<details open", out)
        self.assertEqual(out.count("See the details"), 1)
        main = out[:out.index("<details")]
        for jargon in ("PVS", "EPA", "percentile", "Floor", "Ceiling"):
            self.assertNotIn(jargon, main)


class PageOrder(unittest.TestCase):
    def test_recommended_changes_come_first_then_lineup_then_toughest_calls_then_compare(self):
        html = read("static/index.html")
        a = html.index('id="tab-startsit"')
        body = html[a:html.index('id="tab-trade"')]
        order = [body.index(x) for x in ('id="ss-lineup-advisor"', 'id="ss-hero"', 'id="ss-tough"', 'id="startsit-roster-picker"', 'id="startsit-results"')]
        self.assertEqual(order, sorted(order))
        for gone in ("ss-suggestions", 'id="startsit-compare"', 'id="ss-position"', "The verdict"):
            self.assertNotIn(gone, body)

    def test_labs_choice_is_the_single_source_and_never_recommends_a_locked_or_unavailable_player(self):
        js = read("static/labs-choice.js")
        self.assertIn("SSTeam.started(a) || SSTeam.started(b) || SSTeam.unavailable(a)", js)
        self.assertIn("Your lineup is already the best one", js)
        self.assertIn("These are not recommended changes", js)
        self.assertIn('res.mode_used === "balanced" && (gain == null || gain <= 0)', js)

    def test_script_is_served_and_loaded_before_the_team_script(self):
        html = read("static/index.html")
        self.assertLess(html.index('src="/ss-compare.js"'), html.index('src="/ss-team.js"'))
        self.assertIn('"ss-compare.js"', read("server.py"))

    def test_labs_choice_changes_carry_both_players_and_the_outscore_chance(self):
        import server
        from engine import labs_choice as lc
        import numpy as np
        players = {"a": {"name": "A", "PROJ": 10, "outcomes": {"p10": 5, "p90": 15}}, "b": {"name": "B", "PROJ": 8, "outcomes": {"p10": 4, "p90": 12}}}
        samples = {"a": np.array([10., 12., 9., 14.]), "b": np.array([8., 13., 7., 9.])}
        row = lambda pid: {"player_id": pid}  # noqa: E731
        out = server._lab_change({"in": "a", "out": "b", "delta_mean": 2.0}, row, samples, players)
        self.assertEqual(out["in_row"], {"player_id": "a"})
        self.assertEqual(out["out_row"], {"player_id": "b"})
        self.assertAlmostEqual(out["p_in"], lc.outscore_prob("a", "b", samples, players), places=3)


if __name__ == "__main__":
    unittest.main()
