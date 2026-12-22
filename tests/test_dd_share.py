"""Daily Drive growth (2026-12-09): a better share (drive number, yards, emoji row, the rarest pick from real rarity,
a ?src=dd-share link; the share sheet or a visible "Copied") and an end-screen card that leads signed-out players to
sign up and signed-in players with no league to the app's connect step."""
import json
import os
import re
import shutil
import subprocess
import unittest
from unittest import mock

from engine import daily_drive as dd

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


def js_function(src, name):
    """The source of `function name(...) {...}` from play.js, by brace matching."""
    i = src.index("function " + name + "(")
    j = src.index("{", i)
    depth = 0
    for k in range(j, len(src)):
        depth += {"{": 1, "}": -1}.get(src[k], 0)
        if depth == 0:
            return src[i:k + 1]
    raise AssertionError(name + " not closed")


def node(code):
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
    if r.returncode:
        raise AssertionError(r.stderr[-900:])
    return json.loads(r.stdout)


PLAY = read("static/play.js")
TIER_SRC = PLAY[PLAY.index("var TIER = {"):PLAY.index("var TIER_COLOR")]
SHARE_SRC = TIER_SRC + 'var SACK = "%s"; var window = {location: {origin: "https://lineup-lab-awdv.onrender.com"}};\n' % \
    dd.SACKED_EMOJI + "\n".join(js_function(PLAY, n) for n in ("prettyDate", "yardsOf", "rarestShareLine", "shareUrl", "shareText")) + "\n"


class ShareTextEngineTests(unittest.TestCase):
    def test_drive_number_counts_from_launch(self):
        self.assertEqual(dd.drive_number("2026-11-16"), 1)
        self.assertEqual(dd.drive_number("2026-12-09"), 24)
        self.assertIsNone(dd.drive_number("2026-11-15"))

    def test_launch_date_matches_the_title_screen(self):
        self.assertIn('Date.parse("%sT00:00:00Z")' % dd.DRIVE_START, read("static/play-title.js"))

    def test_rarest_line_uses_real_numbers_and_no_name(self):
        s = dd.share_text("2026-12-09", [6, 3, 0, 4, 2, 5, 3], rarest={"n": 3, "players": 80, "pct": 4})
        lines = s.splitlines()
        self.assertEqual(lines[0], "The Daily Drive #24 · 320 yds")
        self.assertEqual(lines[2], "Rarest pick: 4% of players had it")
        self.assertEqual(lines[3], "https://lineup-lab-awdv.onrender.com/play?src=dd-share")
        small = dd.share_text("2026-12-09", [1] * 7, rarest={"n": 1, "players": 6, "pct": 17})
        self.assertIn("Rarest pick: 1 of 6 players had it", small)

    def test_no_rarity_means_no_rarity_line(self):
        for r in (None, {"n": 0, "players": 0, "pct": None}):
            s = dd.share_text("2026-12-09", [1] * 7, rarest=r)
            self.assertEqual(len(s.splitlines()), 3)
            self.assertNotIn("Rarest", s)


@unittest.skipUnless(shutil.which("node"), "node not installed")
class ShareTextPageTests(unittest.TestCase):
    def run_share(self, puzzle, tiers, rarest):
        return node(SHARE_SRC + "console.log(JSON.stringify(shareText(%s, %s, %s)));" % (
            json.dumps(puzzle), json.dumps(tiers), json.dumps(rarest)))

    def test_page_and_server_build_the_same_text(self):
        tiers, rarest = [6, 3, 0, 4, 2, 5, 3], {"n": 3, "players": 80, "pct": 4}
        page = self.run_share({"date": "2026-12-09", "number": 24,
                               "share_url": "https://lineup-lab-awdv.onrender.com/play?src=dd-share"}, tiers, rarest)
        self.assertEqual(page, dd.share_text("2026-12-09", tiers, rarest=rarest))
        small = {"n": 1, "players": 6, "pct": 17}
        self.assertEqual(self.run_share({"date": "2026-12-09", "number": 24}, tiers, small),
                         dd.share_text("2026-12-09", tiers, rarest=small))

    def test_page_falls_back_to_its_own_origin_and_skips_missing_rarity(self):
        page = self.run_share({"date": "2026-12-09", "number": 24}, [1] * 7, None)
        self.assertEqual(page.splitlines()[-1], "https://lineup-lab-awdv.onrender.com/play?src=dd-share")
        self.assertNotIn("Rarest", page)

    def test_share_uses_the_share_sheet_then_a_visible_copied(self):
        share = js_function(PLAY, "shareResult")
        self.assertIn("navigator.share({ text: text })", share)
        self.assertIn('"AbortError"', share)                        # closing the sheet doesn't copy
        self.assertIn("copyText(text, btn)", share)
        copy = js_function(PLAY, "copyText")
        self.assertIn('"Copied"', copy)
        self.assertIn("announce(", copy)
        self.assertIn("btn.textContent = label", copy)               # restores "Share result", not "Copy result"
        self.assertIn(".dd-btn.copied", read("static/play.css"))

    def test_rarity_reaches_the_share_from_both_sources(self):
        self.assertIn("plays.fill(saved.rarity, rareLine, gotRarest)", PLAY)      # today: from the saved score
        self.assertIn("plays.fill(fromSheets, rareLine, gotRarest)", PLAY)        # past days: from the answer sheets
        self.assertIn("shareResult(text(), share)", PLAY)                         # built at click time, with rarity


@unittest.skipUnless(shutil.which("node"), "node not installed")
class GrowCardTests(unittest.TestCase):
    def card(self, board, preview=None):
        stub = ("function h(tag, attrs){var el={tag:tag,attrs:attrs||{},kids:[].slice.call(arguments,2),style:{},"
                "appendChild:function(c){this.kids.push(c)}}; if (el.attrs.style) el.style.display='none'; return el;}\n")
        stub += "function api(p){return p === '/api/sample/preview' && %s ? Promise.resolve(%s) : Promise.reject(new Error('down'));}\n" % (
            json.dumps(bool(preview)), json.dumps(preview))
        code = stub + js_function(PLAY, "growCall") + "var GROW_LINE = %s;\n" % re.search(r'var GROW_LINE = ("[^"]+");', PLAY).group(1) + \
            js_function(PLAY, "growCard") + """
var box = growCard(%s);
setTimeout(function () {
  var a = box.kids.filter(function (k) { return k.tag === "a"; })[0];
  var p = box.kids.filter(function (k) { return k.tag === "p"; })[0];
  console.log(JSON.stringify({shown: box.style.display !== "none", href: a ? a.attrs.href : null,
    title: box.kids[0] ? box.kids[0].kids[0] : null,
    links: box.kids.filter(function (k) { return k.tag === "a"; }).map(function (k) { return k.attrs.href; }),
    label: a ? a.kids[0] : null, line: p ? p.kids[0] : null}));
}, 10);""" % ("Promise.resolve(%s)" % json.dumps(board) if board != "reject" else "Promise.reject(new Error('x'))")
        return node(code)

    def test_signed_out_gets_sign_up_with_src(self):
        r = self.card({"signed_in": False, "leagues": []})
        self.assertTrue(r["shown"])
        self.assertEqual(r["href"], "/?auth=signup&src=dd-endscreen")
        self.assertEqual(r["label"], "Sign up free")
        self.assertIn("get this week's call for your own roster", r["line"])

    def test_shows_the_real_sample_call_and_still_asks_when_it_cannot_load(self):
        side = lambda n: {"name": n, "team": "NYG", "proj": 12.04}
        r = self.card({"signed_in": False}, {"week": 16, "call": {"start": side("A"), "sit": side("B")}})
        self.assertEqual((r["title"], r["line"]), ("Who would you start in week 16?", "Our real call for a sample roster."))
        self.assertEqual(r["links"][-1], "/?sample=1&tab=startsit&src=dd-endscreen")
        for preview in (None, {"week": 18, "call": None}):               # down, or the season is over
            r = self.card({"signed_in": False}, preview)
            self.assertTrue(r["shown"])
            self.assertEqual(r["title"], "Now set your lineup")

    def test_signed_in_without_a_league_gets_connect(self):
        r = self.card({"signed_in": True, "available": True, "leagues": []})
        self.assertTrue(r["shown"])
        self.assertEqual(r["href"], "/?src=dd-endscreen")
        self.assertEqual(r["label"], "Connect your league")

    def test_nothing_with_a_league_unknown_state_or_failure(self):
        lg = {"league_id": "1", "platform": "sleeper", "league_name": "L", "players": []}
        for board in ({"signed_in": True, "available": True, "leagues": [lg]},
                      {"signed_in": True, "available": False, "leagues": []}, None, "reject"):
            r = self.card(board)
            self.assertFalse(r["shown"], board)
            self.assertIsNone(r["href"])

    def test_card_sits_under_the_score_and_shares_the_board_request(self):
        self.assertIn("h(\"div\", { \"class\": \"dd-res-l\" }, sum, growCard(boardReq),", PLAY)
        self.assertIn("leagueCard(boardReq, text)", PLAY)
        self.assertEqual(PLAY.count('api("/api/play/league-board'), 1)

    def test_connect_link_lands_on_the_apps_connect_step(self):
        app = read("static/app.js")
        gate = js_function(app, "proceedPastGate")
        self.assertIn("if (!state.teams.length) { renderGateConnectLeague(); return; }", gate)
        self.assertIn('get("auth") === "signup"', gate)
        self.assertIn('q.get("src")', app)                 # the src tag is kept for users.signup_source


class DailyEndpointTests(unittest.TestCase):
    def test_daily_sends_the_number_and_the_public_share_link(self):
        import server
        from fastapi.testclient import TestClient
        today = dd.today_et().isoformat()
        from tests.test_daily_drive import _pool
        prompts = dd.pick_day(today, _pool())
        server._RATE_BUCKETS.clear()
        with mock.patch.object(server.daily_drive, "get_puzzle", lambda d, cache: {"date": d, "prompts": prompts}), \
                mock.patch.dict(os.environ, {"PUBLIC_BASE_URL": "https://lineup-lab-awdv.onrender.com"}):
            j = TestClient(server.app).get("/api/play/daily").json()
        self.assertEqual(j["number"], dd.drive_number(today))
        self.assertEqual(j["share_url"], "https://lineup-lab-awdv.onrender.com/play?src=dd-share")


if __name__ == "__main__":
    unittest.main()
