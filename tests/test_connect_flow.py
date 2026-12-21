"""First visit to first useful screen: connecting by Sleeper username, and the front-end pieces of that path
(string-level pins in the style of test_ease_of_use_markup.py). No network, no database."""
import os
import unittest
from unittest import mock

from fastapi.testclient import TestClient

import server
from engine import sleeper

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LEAGUE = "123456789012345678"


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


def block(src, start, end):
    i = src.index(start)
    return src[i:src.index(end, i)]


class UsernameOrLeague(unittest.TestCase):
    def test_a_username_is_recognised(self):
        self.assertEqual(sleeper.parse_username("  GridironGuru_7 "), "GridironGuru_7")
        self.assertEqual(sleeper.parse_username("@gridironguru"), "gridironguru")

    def test_ids_and_urls_are_left_to_the_league_parser(self):
        for raw in (LEAGUE, f"https://sleeper.com/leagues/{LEAGUE}/team", f"sleeper.com/leagues/{LEAGUE}",
                    "my league", "../admin", "a", "", None):
            self.assertIsNone(sleeper.parse_username(raw), raw)

    def test_user_leagues_reads_the_current_league_season(self):
        seen = []

        def get(url, timeout=15):
            seen.append(url)
            if url.endswith("/user/guru"):
                return {"user_id": "77"}
            return [{"league_id": LEAGUE, "name": "Work League", "total_rosters": 12}, {"name": "no id"}]

        with mock.patch.object(sleeper, "_public_get", side_effect=get), \
             mock.patch.object(sleeper, "get_nfl_state", return_value={"season": "2025", "league_season": "2026"}):
            found = sleeper.user_leagues("guru")
        self.assertEqual(found["user_id"], "77")
        self.assertEqual(found["leagues"], [{"league_id": LEAGUE, "name": "Work League", "total_rosters": 12}])
        self.assertTrue(seen[-1].endswith("/user/77/leagues/nfl/2026"), seen)

    def test_an_unknown_username_is_none(self):
        with mock.patch.object(sleeper, "_public_get", return_value=None):
            self.assertIsNone(sleeper.user_leagues("nobody"))


class LookupRoute(unittest.TestCase):
    def setUp(self):
        server._RATE_BUCKETS.clear()
        server.app.dependency_overrides[server.current_user] = lambda: {"id": 1, "username": "tester"}
        self.addCleanup(server.app.dependency_overrides.clear)
        self.addCleanup(server._RATE_BUCKETS.clear)
        self.client = TestClient(server.app)

    def lookup(self, raw):
        return self.client.post("/api/teams/lookup", json={"league_id_or_url": raw, "platform": "sleeper"})

    def test_a_username_returns_leagues_to_pick_from(self):
        found = {"user_id": "77", "season": "2026", "leagues": [{"league_id": LEAGUE, "name": "Work", "total_rosters": 10}]}
        with mock.patch.object(server.sleeper_layer, "user_leagues", return_value=found) as user_leagues, \
             mock.patch.object(server.sleeper_layer, "league_snapshot") as snapshot:
            r = self.lookup("guru")
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(r.json(), {"leagues": found["leagues"], "sleeper_user_id": "77"})
        user_leagues.assert_called_once_with("guru")
        snapshot.assert_not_called()

    def test_a_league_id_still_goes_straight_to_the_teams(self):
        snap = {"league_id": LEAGUE, "league_name": "Work", "teams": []}
        with mock.patch.object(server.sleeper_layer, "user_leagues") as user_leagues, \
             mock.patch.object(server.sleeper_layer, "league_snapshot", return_value=snap):
            r = self.lookup(LEAGUE)
        self.assertEqual(r.json()["league_name"], "Work")
        user_leagues.assert_not_called()

    def test_each_dead_end_says_what_to_do_next(self):
        cases = [(None, "no user called", 400), ({"user_id": "7", "leagues": []}, "no Sleeper NFL leagues", 400),
                 # a Sleeper outage is a 502 so the page can offer Try again
                 (RuntimeError("boom: internal detail"), "Couldn't reach Sleeper", 502)]
        for result, said, code in cases:
            kw = {"side_effect": result} if isinstance(result, Exception) else {"return_value": result}
            with mock.patch.object(server.sleeper_layer, "user_leagues", **kw), mock.patch("builtins.print"):
                r = self.lookup("guru")
            self.assertEqual(r.status_code, code)
            self.assertIn(said, r.json()["detail"])
            self.assertNotIn("boom", r.json()["detail"])

    def test_lookups_are_rate_limited(self):
        with mock.patch.object(server.sleeper_layer, "user_leagues", return_value=None):
            codes = [self.lookup("guru").status_code for _ in range(31)]
        self.assertEqual((codes[29], codes[30]), (400, 429))


class FrontEnd(unittest.TestCase):
    def setUp(self):
        self.js, self.css = read("static/app.js"), read("static/style.css")

    def test_every_team_change_goes_through_one_function(self):
        sidebar = block(self.js, "function renderSidebarTeams()", "async function syncTeams(")
        settings = block(self.js, "function renderTeamsList()", "function renderScoringPills()")
        gate = block(self.js, "function renderGateConnectLeague(", "\nasync function main()")
        for part, calls in ((sidebar, 1), (settings, 3), (gate, 1)):
            self.assertEqual(part.count("await syncTeams("), calls)
            self.assertNotIn("state.teams =", part)
        sync = block(self.js, "async function syncTeams(", "function reloadTeamTab()")
        for stale in ("state.shopRoster = []", "state.startsit = []", "state.tradeA = []", "renderSidebarTeams()"):
            self.assertIn(stale, sync)

    def test_removing_a_league_needs_a_second_tap_without_a_dialog(self):
        settings = block(self.js, "function renderTeamsList()", "function renderScoringPills()")
        self.assertIn('classList.contains("arm")', settings)
        self.assertNotIn("!confirm(", settings)

    def test_auth_screens_are_real_forms(self):
        panel = block(self.js, "function wireAuthPanel(", "function openResetPasswordModal(")
        self.assertEqual(panel.count('<form class="form-grid'), 3)
        self.assertIn('autocomplete="username"', panel)
        self.assertIn('"current-password"', panel)
        self.assertIn('href="/legal/terms"', panel)
        self.assertIn('href="/legal/privacy"', panel)
        self.assertIn('input[type="password"], input[type="email"] {', self.css)

    def test_a_tall_connect_step_can_be_scrolled_to_its_top(self):
        panel = block(self.css, ".gate-fullscreen-panel {", ".gate-home-link")
        self.assertNotIn("align-items: center", panel)
        self.assertIn("margin: auto", panel)

    def test_the_connect_step_guides_espn_and_links_out_to_both_apps(self):
        gate = block(self.js, "function renderGateConnectLeague(", "\nasync function main()")
        for part in ("Where's your league?", "Get this week's answers.", "League → Settings → Basic Settings",
                     "Make League Viewable to Public", 'href="https://sleeper.com/"',
                     'href="https://fantasy.espn.com/football/"', "Find my leagues", "Set it up in Settings"):
            self.assertIn(part, gate)
        self.assertIn("<button type=\"button\" class=\"pill\" disabled>Yahoo", gate)      # listed, not selectable
        self.assertNotIn('data-platform="yahoo"', gate)

    def test_the_selling_side_claims_only_what_the_app_does(self):
        selling = block(self.js, "const GATE_FEATURES = [", "function renderGateConnectLeague(")
        self.assertIn('href="/play"', selling)
        self.assertNotIn("playoff", selling.lower())
        self.assertNotIn("odds", selling.lower())
        auth = block(self.js, "function renderGateAuth(mode)", "async function onGateAuthSuccess(")
        self.assertIn('classList.remove("connect-mode")', auth)

    def test_gate_cards_open_the_connect_step_not_settings(self):
        go = block(self.js, "function goToLeagueConnect()", "function goToSettingsConnect()")
        self.assertIn("renderGateConnectLeague({ focus: true, back: state.tab })", go)
        self.assertIn("!state.teams.length", go)               # a league already connected: Settings, as before
        for btn in ("myteam", "startsit", "trade-analyzer", "draft"):
            self.assertIn(f'$("#{btn}-gate-btn")?.addEventListener("click"', self.js)
        self.assertIn("goToLeagueConnect()", read("static/league.js"))      # the My League gate too
        label = block(self.js, "const gateButtonLabel", ";\n")
        self.assertIn("Connect your league", label)
        self.assertIn("Go to Settings", label)

    def test_the_connect_step_can_send_people_back_and_takes_focus(self):
        gate = block(self.js, "function renderGateConnectLeague(", "\nasync function main()")
        self.assertIn("switchTab(opts.back || DEFAULT_TAB)", gate)
        self.assertIn('$("#gate-connect-input").focus({ preventScroll: true })', gate)
        # the ESPN private-league link must go to Settings, or it would reopen this step forever
        self.assertIn("leaveGateFor(goToSettingsConnect)", gate)

    def test_one_league_skips_the_league_picker(self):
        look = block(self.js, "async function lookupLeague(", "const connectPlaceholder")
        self.assertIn("snap.leagues.length === 1", look)
        self.assertIn("raw: snap.leagues[0].league_id", look)

    def test_messages_show_above_the_sign_in_screen(self):
        toast = block(self.css, "#toast-root { position: fixed", "}")
        self.assertIn("z-index: 250", toast)
        redirects = block(self.js, "function handleUrlRedirects()", "async function main()")
        self.assertEqual(redirects.count('params.set("auth", "login")'), 2)

    def test_free_buttons_open_create_account(self):
        landing = read("static/landing.js")
        self.assertIn("const SIGNUP_URL='/?auth=signup'", landing)
        # the two door/hero "free" buttons, plus the hero's phone-visible "Sign up free" and "Connect your league" buttons
        self.assertEqual(landing.count("href=${SIGNUP_URL}"), 4)


if __name__ == "__main__":
    unittest.main()
