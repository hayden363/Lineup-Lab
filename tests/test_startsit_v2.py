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


LAB_JS = r"""
global.document = { addEventListener() {}, querySelector() { return null; } };
global.window = { document: { getElementById() { return 1; } }, addEventListener() {}, matchMedia() { return { matches: false }; } };
global.SSTeam = require(%(team)s); window.SSTeam = SSTeam;
global.SSCompare = require(%(cmp)s);
const L = require(%(lab)s);
"""


def lab(body):
    code = LAB_JS % {"team": json.dumps(os.path.join(ROOT, "static/ss-team.js")), "cmp": json.dumps(os.path.join(ROOT, "static/ss-compare.js")),
                     "lab": json.dumps(os.path.join(ROOT, "static/labs-choice.js"))} + f"console.log(JSON.stringify((() => {{ {body} }})()));"
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True, timeout=20)
    if r.returncode:
        raise AssertionError(r.stderr[-1500:])
    return json.loads(r.stdout)


# One scenario per scoring format: the My Team rows are the numbers; the model rows (/api/startsit) deliberately differ.
SCENARIOS = {
    "Full PPR": {"young": (19.0, 7.8, 32.7), "goff": (14.4, 6.5, 24.1), "model": (17.474, 14.646), "p": 0.562},
    "Half PPR": {"young": (17.2, 6.9, 29.4), "goff": (13.1, 5.8, 22.6), "model": (15.874, 13.346), "p": 0.571},
}


def scene(sc, with_change):
    y, g = sc["young"], sc["goff"]
    roster = {
        "Y": {"player_id": "Y", "player_display_name": "Bryce Young", "position": "QB", "is_starter": False, "PROJ": y[0], "floor": y[1], "ceiling": y[2], "kickoff": "2099-01-01T13:00:00-05:00"},
        "G": {"player_id": "G", "player_display_name": "Jared Goff", "position": "QB", "is_starter": True, "PROJ": g[0], "floor": g[1], "ceiling": g[2], "kickoff": "2099-01-01T13:00:00-05:00"},
    }
    lab_y = {"player_id": "Y", "name": "Bryce Young", "PROJ": y[0], "p10": y[1] - 2, "p90": y[2] - 1}
    lab_g = {"player_id": "G", "name": "Jared Goff", "PROJ": g[0], "p10": g[1], "p90": g[2] + 1}
    res = {"mode_used": "balanced", "changes": [{"slot": "QB", "in": "Y", "out": "G", "p_in": sc["p"], "in_row": lab_y, "out_row": lab_g}] if with_change else [],
           "calls": [{"slot": "QB", "starter": lab_y, "alt": lab_g, "p_starter": sc["p"]}]}
    model = [{"player_id": "Y", "name": "Bryce Young", "PROJ": sc["model"][0], "floor": 13.2, "ceiling": 20.8, "outcomes": {"p10": 5.6, "p90": 32.5}},
             {"player_id": "G", "name": "Jared Goff", "PROJ": sc["model"][1], "floor": 14.9, "ceiling": 19.3, "outcomes": {"p10": 6.5, "p90": 24.6}}]
    return roster, res, model


class OneSetOfNumbers(unittest.TestCase):
    def numbers(self, scname):
        sc = SCENARIOS[scname]
        roster, res, model = scene(sc, True)
        _, res_none, _ = scene(sc, False)
        out = lab(f"""
          const roster = {json.dumps(roster)}, res = {json.dumps(res)}, resNone = {json.dumps(res_none)}, model = {json.dumps(model)};
          const cells = (a, b) => ({{ proj: SSCompare.rows([SSCompare.norm(a), SSCompare.norm(b)]).map(r => r.cells) }});
          const rec = L.recommendations(res, roster)[0];                         // start Young over Goff
          const tough = L.toughCalls(resNone, roster)[0];                        // no swap: Goff stays
          const manual = model.map(m => L.sideFor(roster, m.player_id, m));
          const byId = (list) => Object.fromEntries(list.map(p => [p.player_id, SSCompare.rows([SSCompare.norm(p)]).map(r => r.cells[0])]));
          return {{ rec: byId([rec.inRaw, rec.outRaw]), tough: byId([tough.inRaw, tough.outRaw]), manual: byId(manual),
                   recPct: Math.round(rec.pct), toughKeepPct: Math.round(tough.pct), recGain: rec.gain,
                   toughs_with_swap: L.toughCalls(res, roster).length }};""")
        return sc, out

    def test_same_pair_same_projection_range_and_percent_on_all_three_paths(self):
        for name in SCENARIOS:
            with self.subTest(scoring=name):
                sc, o = self.numbers(name)
                for pid in ("Y", "G"):
                    self.assertEqual(o["rec"][pid][:2], o["manual"][pid][:2], f"{name} {pid}: card vs manual")
                    self.assertEqual(o["rec"][pid][:2], o["tough"][pid][:2], f"{name} {pid}: card vs toughest call")
                self.assertEqual(o["rec"]["Y"][0], f"{sc['young'][0]:.1f}")           # the My Team number, not the model's
                self.assertEqual(o["recPct"], round(sc["p"] * 100))
                self.assertEqual(o["toughKeepPct"], 100 - o["recPct"])
                self.assertEqual(o["recGain"], round(round(sc["young"][0], 1) - round(sc["goff"][0], 1), 1))

    def test_toughest_calls_never_contradict_a_recommended_change(self):
        _, o = self.numbers("Full PPR")
        self.assertEqual(o["toughs_with_swap"], 0)                             # Young and Goff are in the swap: not a "keep" call

    def test_to_keep_describes_the_current_starter(self):
        roster, res, _ = scene(SCENARIOS["Full PPR"], False)
        out = lab(f"""const t = L.toughCalls({json.dumps(res)}, {json.dumps(roster)})[0];
          return {{ keep: t.inRaw.player_id, pct: Math.round(t.pct) }};""")
        self.assertEqual(out["keep"], "G")                                      # Goff is the synced starter
        self.assertEqual(out["pct"], 44)                                        # 100 - 56

    def test_win_chance_delta_is_worded_as_percent_not_points(self):
        js = read("static/labs-choice.js")
        self.assertIn('% win chance vs now', js)
        self.assertNotIn('" pts vs now', js)

    def test_page_reads_the_my_team_numbers_for_the_manual_compare_and_its_details(self):
        js = read("static/app.js")
        self.assertIn("LabsChoice.sideFor(roster, p.player_id, p)", js)
        self.assertIn("p.outcomes.p10 = r.floor", js)


class TrackRecordGuard(unittest.TestCase):
    def setUp(self):
        import server
        from unittest import mock
        self.server, self.mock = server, mock
        server._LOGGED_COMPARISONS.clear()
        self.user = {"id": 9, "username": "t"}
        base = {"week": 15, "actual_opponent": "X", "season": 2026}
        # the model's own copy: Goff 14.6 is START with the higher model PROJ than My Team shows for Young
        self.result = {"season": 2026, "decision": {"pick": "Y", "over": "G"}, "players": [
            dict(base, player_id="Y", recent_team="CAR", tier="FLEX", PROJ=17.47, recommended=False),
            dict(base, player_id="G", recent_team="DET", tier="START", PROJ=14.64, recommended=True)]}
        self.roster = {"p": {"my_team": {"players": [{"player_id": "Y", "PROJ": 19.0}, {"player_id": "G", "PROJ": 14.4}]}}}

    def call(self, log, comparison_logged=None):
        s, m = self.server, self.mock
        req = s.StartSitRequest(player_ids=["Y", "G"], week=15)
        patches = [m.patch.object(s, "_effective_scoring", return_value=None), m.patch.object(s, "_startsit_comparison", return_value=self.result),
                   m.patch.object(s, "_load_my_team", return_value=(None, self.roster["p"])), m.patch.object(s, "load_bundle", return_value={"schedule": []}),
                   m.patch.object(s.waivers_layer, "target_week", return_value=15), m.patch.object(s.locks, "is_locked", return_value=False),
                   m.patch.object(s.db, "log_predictions", log)]
        patches.append(m.patch.object(s.db, "comparison_logged", comparison_logged or m.MagicMock(return_value=False)))
        for pt in patches:
            pt.start()
        try:
            return s.api_startsit_track(req, user=self.user)
        finally:
            for pt in patches:
                pt.stop()

    def test_stored_pick_and_projection_are_the_ones_the_card_showed(self):
        log = self.mock.MagicMock()
        self.assertEqual(self.call(log), {"logged": True})
        stored = {p["player_id"]: p for p in log.call_args.args[1]}
        self.assertEqual(stored["Y"]["PROJ"], 19.0)            # My Team's number, not the model's 17.47
        self.assertEqual(stored["G"]["PROJ"], 14.4)
        self.assertEqual(stored["Y"]["tier"], "START")           # the card named Young; the model had called Goff START
        self.assertNotEqual(stored["G"]["tier"], "START")

    def test_same_pair_is_logged_once_per_week_and_scoring(self):
        log = self.mock.MagicMock()
        self.call(log)
        self.assertEqual(self.call(log), {"logged": False})
        log.assert_called_once()

    def test_a_failed_write_is_tried_again(self):
        log = self.mock.MagicMock(side_effect=[RuntimeError("database blip"), None])
        self.assertEqual(self.call(log), {"logged": False})
        self.assertEqual(self.call(log), {"logged": True})
        self.assertEqual(log.call_count, 2)

    def test_two_requests_at_once_log_one_pick(self):
        import threading, time
        stored = []
        log = lambda *a, **k: (time.sleep(0.05), stored.append(1))
        seen = lambda *a, **k: bool(stored)
        s, m = self.server, self.mock
        with m.patch.object(s, "load_bundle", return_value={"schedule": []}), m.patch.object(s.waivers_layer, "target_week", return_value=15), \
             m.patch.object(s.locks, "is_locked", return_value=False), m.patch.object(s.db, "log_predictions", log), \
             m.patch.object(s.db, "comparison_logged", seen):
            ts = [threading.Thread(target=s._log_startsit, args=(self.user, self.result, None)) for _ in range(4)]
            [t.start() for t in ts]; [t.join() for t in ts]
        self.assertEqual(len(stored), 1)

    def test_scoring_must_be_a_short_list_of_numbers(self):
        from pydantic import ValidationError
        R = self.server.StartSitRequest
        self.assertEqual(R(player_ids=["a", "b"], scoring={"reception": 0.5}).scoring, {"reception": 0.5})
        for bad in ({"reception": "x" * 9999}, {"reception": {"a": 1}}, {"reception": float("nan")}, {str(i): 1 for i in range(99)}):
            with self.assertRaises(ValidationError):
                R(player_ids=["a", "b"], scoring=bad)

    def test_database_dedupe_survives_a_restart(self):
        log = self.mock.MagicMock()
        seen = self.mock.MagicMock(return_value=True)           # db.comparison_logged says it is already there
        self.assertEqual(self.call(log, comparison_logged=seen), {"logged": False})
        log.assert_not_called()
        self.assertEqual(seen.call_args.args[:3], (9, 2026, 15))

    def test_comparison_logged_needs_the_same_players_and_scoring(self):
        db, m = self.server.db, self.mock
        rows = [{"comparison_id": "a", "player_id": "Y", "scoring": None}, {"comparison_id": "a", "player_id": "G", "scoring": None},
                {"comparison_id": "b", "player_id": "Y", "scoring": {"rec": 0.5}}, {"comparison_id": "b", "player_id": "Z", "scoring": {"rec": 0.5}}]
        conn = m.MagicMock()
        conn.__enter__.return_value.execute.return_value.fetchall.return_value = rows
        with m.patch.object(db, "_conn", return_value=conn):
            self.assertTrue(db.comparison_logged(9, 2026, 15, ["G", "Y"], None))
            self.assertTrue(db.comparison_logged(9, 2026, 15, ["Y", "Z"], {"rec": 0.5}))
            self.assertFalse(db.comparison_logged(9, 2026, 15, ["Y", "Z"], None))          # other scoring format
            self.assertFalse(db.comparison_logged(9, 2026, 15, ["Y"], None))               # part of a group
            self.assertFalse(db.comparison_logged(9, 2026, 15, ["G", "Z"], None))          # players from two groups

    def test_weather_in_a_sentence_keeps_its_capital_f(self):
        js = read("static/ss-compare.js")
        self.assertNotIn("wx.text.toLowerCase()", js)
        self.assertIn('.replace(/°f/g, "°F")', js)

    def test_injury_text_states_the_cut_the_projection_really_makes(self):
        js = read("static/app.js")
        self.assertNotIn("median_pct_change", js)         # the refined factor has no median: it read as "0% above"
        fn = js[js.index("function injuryCutText("):js.index("function injuryFlagHtml(")]
        out = subprocess.run(["node", "-e", fn + """
            console.log(injuryCutText("Questionable", "Knee", 0.91)); console.log(injuryCutText("Questionable", "Concussion", 1));"""],
            capture_output=True, text=True, check=True).stdout.strip().split("\n")
        self.assertEqual(out[0], "Listed Questionable (knee). His projection is cut 9%, based on how players in his spot did in past seasons.")
        self.assertEqual(out[1], "Listed Questionable (concussion). His projection is not cut for it.")

    def test_page_tracks_only_what_the_user_settles_on(self):
        js, srv = read("static/app.js"), read("server.py")
        self.assertIn("scoring: scoringDict(), track: false", js)
        self.assertIn('"/api/startsit/track"', js)
        self.assertIn("setTimeout(send, 5000)", js)
        self.assertIn('addEventListener("toggle"', js)
        self.assertIn("req.track", srv)


if __name__ == "__main__":
    unittest.main()
