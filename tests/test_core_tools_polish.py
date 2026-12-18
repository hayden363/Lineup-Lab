"""Round 2 of the polish pass: the weekly tools (My Team, Start/Sit, Waivers, Trade) and the account/league
error paths. No network, no database. Server behaviour is exercised through TestClient with Sleeper mocked;
front-end behaviour is pinned at string level in the style of test_ease_of_use_markup.py."""
import os
import re
import unittest
from unittest import mock

from fastapi.testclient import TestClient

import server

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = "HTTPSConnectionPool(host='api.sleeper.app', port=443): Max retries exceeded with url: /v1/league/1"


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


def block(src, start, end):
    i = src.index(start)
    return src[i:src.index(end, i)]


class LeagueErrorsArePlain(unittest.TestCase):
    def setUp(self):
        server._RATE_BUCKETS.clear()
        server.app.dependency_overrides[server.current_user] = lambda: {"id": 1, "username": "tester"}
        self.addCleanup(server.app.dependency_overrides.clear)
        self.addCleanup(server._RATE_BUCKETS.clear)
        self.client = TestClient(server.app)

    def test_a_sleeper_outage_is_a_502_with_no_exception_text(self):
        with mock.patch.object(server.sleeper_layer, "league_snapshot", side_effect=ConnectionError(RAW)):
            r = self.client.get("/api/sleeper/123456789012345678")
        self.assertEqual(r.status_code, 502)
        detail = r.json()["detail"]
        self.assertNotIn("HTTPSConnectionPool", detail)
        self.assertNotIn("api.sleeper.app", detail)
        self.assertNotIn("123456789012345678", detail)
        self.assertIn("Try again", detail)

    def test_connect_lookup_outage_is_plain_and_retryable(self):
        with mock.patch.object(server.sleeper_layer, "league_snapshot", side_effect=ConnectionError(RAW)):
            r = self.client.post("/api/teams/lookup", json={"league_id_or_url": "123456789012345678", "platform": "sleeper"})
        self.assertEqual(r.status_code, 502)
        self.assertNotIn("HTTPSConnectionPool", r.json()["detail"])

    def test_username_lookup_outage_is_a_502(self):
        with mock.patch.object(server.sleeper_layer, "user_leagues", side_effect=ConnectionError(RAW)):
            r = self.client.post("/api/teams/lookup", json={"league_id_or_url": "gridironguru", "platform": "sleeper"})
        self.assertEqual(r.status_code, 502)
        self.assertNotIn("HTTPSConnectionPool", r.json()["detail"])

    def test_an_unknown_league_id_is_a_400_you_can_fix_not_an_outage(self):
        with mock.patch.object(server.sleeper_layer, "league_snapshot", side_effect=AttributeError("'NoneType' object has no attribute 'get'")):
            r = self.client.post("/api/teams/lookup", json={"league_id_or_url": "123456789012345678", "platform": "sleeper"})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(r.json()["detail"], "Couldn't find that league. Check the ID or URL and try again.")

    def test_a_404_from_the_league_site_reads_as_not_found(self):
        err = Exception("404 Client Error: Not Found for url: https://api.sleeper.app/v1/league/9")
        err.response = mock.Mock(status_code=404)
        with mock.patch.object(server.sleeper_layer, "league_snapshot", side_effect=err):
            r = self.client.get("/api/sleeper/9")
        self.assertEqual(r.status_code, 400)
        self.assertNotIn("api.sleeper.app", r.json()["detail"])

    def test_a_valueerror_written_for_users_still_gets_through_as_a_400(self):
        e = server._league_http_error(ValueError("Pick one or two players to shop at a time."), "find trades")
        self.assertEqual((e.status_code, e.detail), (400, "Pick one or two players to shop at a time."))

    def test_a_team_that_left_the_league_gets_a_reconnect_hint_not_ids(self):
        e = server._league_http_error(ValueError("roster_id 7 not found in league 1234"), "load your team")
        self.assertEqual(e.status_code, 400)
        self.assertNotIn("roster_id", e.detail)
        self.assertIn("reconnect", e.detail)

    def test_unexpected_errors_never_leak_their_text(self):
        e = server._league_http_error(KeyError("secret_internal_key"), "load your team")
        self.assertEqual(e.status_code, 502)
        self.assertNotIn("secret_internal_key", e.detail)

    def test_espn_message_has_no_raw_exception(self):
        msg = server._espn_error_message(RuntimeError(RAW))
        self.assertNotIn("HTTPSConnectionPool", msg)

    def test_no_route_hands_str_e_of_a_league_failure_to_the_user(self):
        src = read("server.py")
        league_part = src[src.index('@app.get("/api/sleeper/{league_id}")'):]
        self.assertNotIn("couldn't load Sleeper league {league_id}: {e}", league_part)
        self.assertNotIn("waiver engine failed: {e}", league_part)


class FailureCardsHaveTryAgain(unittest.TestCase):
    def setUp(self):
        self.js = read("static/app.js")

    def test_retry_box_helper_exists(self):
        helper = block(self.js, "function retryBox(", "\nasync function api(")
        self.assertIn("Try again", helper)
        self.assertIn('setAttribute("role", "alert")', helper)

    def test_every_weekly_tool_retries_in_place(self):
        self.assertIn("retryBox(e.message, runStartSit)", self.js)
        self.assertIn("retryBox(e.message, () => openTradeVerdict(ctx))", self.js)   # Analyze trade lands on the shared verdict screen
        self.assertIn("retryBox(e.message, () => loadWaivers())", self.js)
        self.assertIn("retryBox(e.message, () => loadTradeFinder(giveIds))", self.js)
        self.assertIn("retryBox(why, loadStartSitTab)", self.js)

    def test_connect_lookup_retries_only_when_it_is_not_the_users_typo(self):
        look = block(self.js, "async function lookupLeague(", "if (snap.leagues)")
        self.assertIn("isServerFailure(e)", look)
        self.assertIn("retryBox(e.message, again", look)

    def test_start_sit_team_failure_has_no_doubled_prefix(self):
        self.assertNotIn("Couldn\\'t load your team. ' + esc", read("static/ss-team.js"))


class DestructiveActionsNeedNoNativeDialog(unittest.TestCase):
    def test_no_confirm_calls_remain(self):
        for rel in ("static/app.js", "static/chat.js"):
            # a native confirm("...") call (comments that mention the word don't count)
            self.assertIsNone(re.search(r"(?<![\w$.#-])confirm\(\s*[\"'`]", read(rel)), rel)

    def test_delete_account_is_a_two_tap_in_page_confirmation(self):
        js = block(read("static/app.js"), '$("#del-submit").onclick', "renderTeamsList();")
        self.assertIn('classList.contains("armed")', js)
        self.assertIn("Tap again to permanently delete", js)
        # nothing is sent on the first tap, and the typed word is checked before arming
        self.assertLess(js.index("Tap again to permanently delete"), js.index("/api/auth/delete-account"))
        self.assertIn('!== "DELETE"', js)

    def test_deleting_a_chat_message_takes_two_taps(self):
        chat = read("static/chat.js")
        self.assertIn("Tap again to delete", chat)

    def test_ios_web_view_answers_javascript_dialogs(self):
        swift = read("ios/LineupLab/Web/WebView.swift")
        self.assertIn("runJavaScriptConfirmPanelWithMessage", swift)
        self.assertIn("runJavaScriptAlertPanelWithMessage", swift)
        self.assertIn("runJavaScriptTextInputPanelWithPrompt", swift)
        # every handler must call its completion handler on the no-top-view-controller path too
        self.assertIn("completionHandler(false)", swift)


class ResetLinkRecovery(unittest.TestCase):
    def test_an_expired_link_offers_a_new_one(self):
        js = block(read("static/app.js"), "function openResetPasswordModal(token)", "async function onAuthSuccess")
        self.assertIn('id="reset-new-link"', js)
        self.assertIn("invalid or has expired", js)
        self.assertIn('openAuthModal("login")', js)
        self.assertIn("auth-forgot", js)


class WeeklyToolsDetails(unittest.TestCase):
    def setUp(self):
        self.js = read("static/app.js")

    def test_week_picker_includes_playoff_weeks(self):
        sel = block(self.js, "function renderMyTeamWeekSelector(data)", "select.onchange")
        self.assertIn("data.live_week", sel)
        self.assertIn("(playoffs)", sel)
        self.assertIn("Math.max(regular, data.nfl_week", sel)

    def test_last_tool_is_remembered_but_not_settings_or_chat(self):
        self.assertIn('LAST_TAB_KEY = "ll_last_tab"', self.js)
        resumable = block(self.js, "const RESUMABLE_TABS", "];")
        self.assertNotIn("settings", resumable)
        self.assertNotIn("chat", resumable)
        self.assertIn("switchTab(requestedTab())", self.js)   # the iOS test pins this call too

    def test_waivers_phone_table_keeps_pvs_on_screen(self):
        css = read("static/style.css")
        self.assertIn(".wv-table:not(.wv-adv) th:nth-child(4)", css)
        self.assertIn('classList.toggle("wv-adv"', self.js)


if __name__ == "__main__":
    unittest.main()
