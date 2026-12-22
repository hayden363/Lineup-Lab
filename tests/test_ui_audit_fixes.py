"""Regression tests for the UI audit fixes (session expiry, News text, password meter, Start/Sit range, request races,
landing page, Draft Board menu, Big Board phone layout, link previews). No browser in the test run: the pure helpers
are run under node when it is installed, the rest are source-level guards."""
import json
import os
import re
import shutil
import subprocess
import unittest

from fastapi.testclient import TestClient

import server
from engine import security

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


APP, LIVE, CHAT, STATS = read("static/app.js"), read("static/live.js"), read("static/chat.js"), read("static/stats.js")
HTML, CSS, LANDING = read("static/index.html"), read("static/style.css"), read("static/landing.js")
NODE = shutil.which("node")


def js_function(src, name):
    """The source of `function name(...) {...}` (or async function), found by brace matching."""
    m = re.search(r"(?:async )?function " + re.escape(name) + r"\(", src)
    assert m, name
    i = src.index("{", src.index(")", m.end()))
    depth = 0
    for j in range(i, len(src)):
        depth += {"{": 1, "}": -1}.get(src[j], 0)
        if depth == 0:
            return src[m.start():j + 1]
    raise AssertionError("unbalanced " + name)


def run_node(code):
    r = subprocess.run([NODE, "-e", code], capture_output=True, text=True, timeout=30)
    if r.returncode:
        raise AssertionError(r.stderr[-1500:])
    return json.loads(r.stdout)


@unittest.skipUnless(NODE, "node not installed")
class FrontendHelperTests(unittest.TestCase):
    def test_time_ago(self):
        code = js_function(APP, "timeAgo") + """
const now = 1_800_000_000_000, s = now / 1000;
console.log(JSON.stringify([timeAgo(s - 30, "x", now), timeAgo(s - 7200, "x", now), timeAgo(s - 3 * 86400, "x", now),
  timeAgo(0, "Tue, 15 Dec 2026 21:17:28 EST", now), timeAgo(s - 600, "", now)]));"""
        got = run_node(code)
        self.assertEqual(got[:2], ["just now", "2h ago"])
        self.assertEqual(got[2], "3d ago")
        self.assertEqual(got[3], "Tue, 15 Dec 2026 21:17:28 EST")        # no timestamp: the feed's own text, not blank
        self.assertEqual(got[4], "10m ago")

    def test_news_cards_use_relative_times(self):
        self.assertIn("timeAgo(it.ts, it.published)", js_function(APP, "newsCardHtml"))
        self.assertIn("timeAgo(it.ts, it.published)", js_function(APP, "playerNewsCardHtml"))

    def password_js(self):
        i = APP.index("const COMMON_PASSWORDS")
        return APP[i:APP.index("// 0-4 strength score")]

    def test_meter_blocklist_matches_the_server(self):
        got = run_node(self.password_js() + "console.log(JSON.stringify([...COMMON_PASSWORDS].sort()));")
        self.assertEqual(got, sorted(security.COMMON_PASSWORDS))

    def test_meter_rejects_exactly_what_the_server_rejects(self):
        cases = [("password123", "", ""), ("Football1", "", ""), ("aaaaaaaa", "", ""), ("Xk7!mQ2vLr9", "", ""),
                 ("sleeperfan", "SleeperFan", ""), ("jordan2020", "", "jordan2020@mail.com"), ("correct horse battery", "", "")]
        code = self.password_js() + "console.log(JSON.stringify(%s.map(([p, u, e]) => passwordRejection(p, u, e))));" % json.dumps(cases)
        got = run_node(code)
        for (pw, user, email), rejection in zip(cases, got):
            self.assertEqual(rejection is not None, security.check_password(pw, user, email) is not None, pw)

    def test_meter_uses_the_rejection_before_calling_a_password_fair(self):
        self.assertIn("passwordRejection(v, uField.value, eField.value)", APP)

    def test_start_sit_range_is_one_range_everywhere(self):
        code = js_function(APP, "ssRange") + js_function(APP, "ssReasonLines") + """
console.log(JSON.stringify([
  ssRange({PROJ: 15, floor: 10, ceiling: 20, outcomes: {p10: 6.5, p90: 31}}),
  ssRange({PROJ: 15, floor: 10, ceiling: 20}),
  ssRange({PROJ: 0, floor: 10, ceiling: 20, outcomes: {out: true, p10: 0, p90: 0}}),
  ssReasonLines(["Boom-or-bust week to week", "Safe floor (17.4)", "Plays 80% of snaps"]),
  ssReasonLines(["Safe floor (17.4)", "High ceiling (30.1)"])]));"""
        got = run_node(code)
        self.assertEqual(got[0], {"lo": 6.5, "hi": 31})                  # the chart's 10th-90th, not the 25th-75th
        self.assertEqual(got[1], {"lo": 10, "hi": 20})
        self.assertEqual(got[2], {"lo": 10, "hi": 20})                   # ruled out: no fake outcome range
        self.assertEqual(got[3], ["Boom-or-bust week to week", "Plays 80% of snaps"])
        self.assertEqual(got[4], ["Safe floor", "High ceiling"])
        self.assertNotIn("Low week", APP)
        self.assertNotIn("25th and 75th", APP)

    def test_api_hands_a_401_to_the_one_session_handler(self):
        api_src = js_function(APP, "api")
        code = """
let handled = 0;
const state = { user: { id: 1 } };
const handleSessionExpired = () => { handled++; };
const adoptPvs = (x) => x;
const sampleMode = () => null;
const API_TIMEOUT_MS = 90000;
let status = 401;
const fetch = async () => ({ ok: false, status, json: async () => ({ detail: "sign in required" }) });
""" + api_src + """
(async () => {
  const out = [];
  for (const path of ["/api/myteam", "/api/auth/login", "/api/myteam"]) {
    if (path === "/api/myteam" && out.length === 2) state.user = null;      // already signed out: not an "expired" event
    try { await api(path); } catch (e) { out.push([e.status, !!e.sessionExpired]); }
  }
  console.log(JSON.stringify([out, handled]));
})();"""
        out, handled = run_node(code)
        self.assertEqual(out, [[401, True], [401, False], [401, False]])
        self.assertEqual(handled, 1)

    def test_session_expired_signs_out_cleanly_and_says_sign_in_again(self):
        src = js_function(APP, "handleSessionExpired")
        self.assertIn("clearSignedInState()", src)
        self.assertIn("renderGateAuth", src)
        self.assertIn("Sign in again", src)
        # chat and live go through api(), and stay quiet about the expiry the handler already announced
        self.assertIn("e.sessionExpired", CHAT)
        self.assertIn("e.sessionExpired", LIVE + js_function(APP, "loadDraftBoard"))
        self.assertIn("LiveTab.resetRoster()", js_function(APP, "clearSignedInState"))

    def test_sign_out_does_not_silently_fail_offline(self):
        src = js_function(APP, "doSignOut")
        self.assertIn("catch", src)
        self.assertIn("showToast", src)
        self.assertLess(src.index("showToast"), src.index("clearSignedInState"))


class SourceGuardTests(unittest.TestCase):
    def test_stats_logos_do_not_use_an_inline_handler(self):
        self.assertNotIn("onerror=", STATS)
        self.assertIn('data-fb-invisible="1"', STATS)
        self.assertIn("fbInvisible", APP)

    def test_signed_in_users_are_not_told_to_sign_in(self):
        self.assertIn("state.user ?", js_function(read("static/moves.js"), "renderWaiverAnswer"))
        self.assertIn("state.user ?", js_function(APP, "renderNews"))
        self.assertIn("draftGateTitle", APP)

    def test_ios_web_view_reloads_its_own_url_after_the_page_is_killed(self):
        swift = read("ios/LineupLab/Web/WebView.swift")
        body = swift[swift.index("webViewWebContentProcessDidTerminate"):]
        self.assertIn("webView.url == nil", body)
        self.assertIn("webView.load(URLRequest(url: parent.url))", body)

    def test_my_team_draft_and_game_center_ignore_stale_answers(self):
        mt = js_function(APP, "loadMyTeam")
        self.assertIn("const request = ++myTeamVersion", mt)
        self.assertGreaterEqual(mt.count("request !== myTeamVersion"), 2)
        db = js_function(APP, "loadDraftBoard")
        self.assertIn("epoch !== draftEpoch", db)
        self.assertIn("fails >= 5", db)                      # one failed refresh no longer ends the poll
        self.assertNotIn("catch (e) { stopDraftPolling(); }", db)
        self.assertIn("state.tab !== \"draft\"", db)           # and it never keeps running off the tab
        self.assertIn("gcGame.game_id !== gid", js_function(LIVE, "refreshGame"))

    def test_no_hard_coded_player_game_claim_as_if_live(self):
        self.assertNotIn("this season: 13%", APP)
        self.assertIn("one-time past check of 662 player-games (not recalculated live)", APP)

    def test_landing_page_phone_buttons_one_headline_open_app_and_honest_esp(self):
        self.assertIn('className="lab-cta"', LANDING)
        self.assertIn("Sign up free", LANDING)
        self.assertIn("Connect your Sleeper or ESPN league", LANDING)
        self.assertIn("Open app", LANDING)
        self.assertIn("/api/auth/me", LANDING)               # the page notices a signed-in visitor
        self.assertNotIn("Stop losing weeks", LANDING)       # the second headline
        self.assertEqual(LANDING.count("<h1"), 1)
        self.assertNotIn("30 seconds", LANDING)
        self.assertIn("ESPN is in beta", LANDING)
        self.assertNotIn("const user=null", LANDING)

    def test_draft_board_has_a_menu_item_and_mock_draft_says_nfl(self):
        self.assertIn('data-tab="draft"', HTML.split('class="sidebar-nav"')[1].split("sidebar-middle")[0])
        self.assertIn('<span class="nav-label">Draft Board</span>', HTML)
        self.assertIn('<span class="nav-label">NFL Mock Draft</span>', HTML)
        self.assertIn("<h1>NFL Mock Draft</h1>", HTML)
        self.assertIn("state.teams.length", js_function(APP, "renderSidebarTeams"))

    def test_big_board_phone_layout_keeps_the_numbers_in_view(self):
        phone = CSS[CSS.index("One line per player"):]
        phone = phone[:phone.index("}\n\n")]
        for col in ("nth-child(3)", "nth-child(4)", "nth-child(5)", "nth-child(6)"):
            self.assertIn(col, phone)
        self.assertIn("table-layout: fixed", phone)
        self.assertIn("text-overflow: ellipsis", phone)
        self.assertIn('classList.add("board-overall")', js_function(APP, "renderOverallBoard"))
        self.assertIn('classList.remove("board-overall")', js_function(APP, "renderBoardHead"))

    def test_link_preview_tags(self):
        client = TestClient(server.app)
        for path, html in (("/welcome", None), ("/", None)):
            page = client.get(path).text
            for tag in ('property="og:title"', 'property="og:description"', 'property="og:image"', 'name="twitter:card"'):
                self.assertIn(tag, page, f"{path} {tag}")
            m = re.search(r'property="og:image" content="([^"]+)"', page)
            self.assertTrue(m.group(1).startswith("https://"), "preview image must be an absolute URL")
            self.assertEqual(client.get(m.group(1).replace(security.DEFAULT_BASE_URL, "")).status_code, 200)


if __name__ == "__main__":
    unittest.main()
