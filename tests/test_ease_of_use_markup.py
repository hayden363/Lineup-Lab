"""Batch B ease-of-use changes: bottom nav, friendly api() errors, dialog semantics, no inline handlers."""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel)) as f:
        return f.read()


def block(src, start, end):
    i = src.index(start)
    return src[i:src.index(end, i)]


class EaseOfUseMarkup(unittest.TestCase):
    def setUp(self):
        self.html = read("static/index.html")
        self.js = read("static/app.js")

    def test_bottom_nav_has_live_and_waivers(self):
        nav = block(self.html, 'id="bottom-nav"', "</nav>")
        self.assertIn('data-go="waivers"', nav)
        self.assertIn("<span>Waivers</span>", nav)
        # LIVE (the old "NFL Games") is a main tab on phones, carrying the red live dot
        self.assertIn('data-go="live"', nav)
        self.assertIn("<span>LIVE</span>", nav)
        self.assertIn('id="bn-live-dot"', nav)
        self.assertNotIn("NFL Games", nav)
        # and at the top of the sidebar on desktop (right under the Daily Drive link)
        side = block(self.html, 'class="sidebar-nav"', '<div class="sidebar-middle">')
        self.assertIn('data-tab="live"', side)
        self.assertIn('<span class="nav-label">LIVE</span>', side)
        self.assertLess(side.index('data-tab="live"'), side.index('data-tab="myteam"'))

    def test_big_board_sits_below_the_decision_tabs(self):
        side = block(self.html, 'class="sidebar-nav"', '<div class="sidebar-middle">')
        for tab in ("myteam", "startsit", "trade", "waivers"):
            self.assertLess(side.index(f'data-tab="{tab}"'), side.index('data-tab="board"'))

    def test_api_errors_never_show_the_url(self):
        api = block(self.js, "async function api(path, opts)", "\n}\n")
        self.assertNotIn("-> ${", api)
        self.assertIn("Can't reach Lineup Lab", api)
        self.assertIn("err.status = res.status", api)

    def test_modals_get_dialog_semantics_in_one_place(self):
        helper = block(self.js, "function decorateModalRoot(root)", "\n}\n")
        self.assertIn('setAttribute("role", "dialog")', helper)
        self.assertIn('setAttribute("aria-modal", "true")', helper)
        self.assertIn("aria-label", helper)

    def test_no_inline_event_handlers(self):
        for rel in ("static/index.html", "static/app.js"):
            self.assertIsNone(re.search(r"\sonclick\s*=", read(rel)), rel)

    def test_gate_sends_the_platform(self):
        gate = block(self.js, "function renderGateConnectLeague(", "\nasync function main()")
        self.assertIn('data-platform="espn"', gate)
        self.assertIn("platform: connectPlatform", gate)


class LeagueSwitchingFromTheSidebar(unittest.TestCase):
    """Clicking a league in the sidebar must move EVERY league-dependent screen, not just some."""

    def setUp(self):
        self.js = read("static/app.js")
        click = block(self.js, 'row.addEventListener("click", async () => {', "showToast(`Switched to")
        self.assertIn("await syncTeams(res.teams)", click)
        self.assertIn("reloadTeamTab()", click)
        # the click hands on to the two functions every other league change uses too
        self.handler = click + block(self.js, "async function syncTeams(", "const connectPlaceholder")

    def test_sidebar_lists_every_league_as_a_clickable_keyboard_row(self):
        fn = block(self.js, "function renderSidebarTeams()", "function initPosPills()")
        self.assertIn('class="sidebar-team-row kbd-click', fn)
        self.assertIn('role="button" tabindex="0"', fn)
        self.assertIn("state.teams.map(", fn)                      # one row per connected league, not just the active one

    def test_the_phone_menu_closes_after_picking_a_league(self):
        self.assertGreaterEqual(self.handler.count("closeMobileDrawer()"), 2)   # on a switch and on tapping the current one

    def test_the_big_board_reloads_when_it_was_scored_by_league_rules(self):
        self.assertIn("boardUsedLeagueScoring", self.handler)
        self.assertIn("state.boardLoaded = false", self.handler)
        self.assertIn('if (state.tab === "board") loadBoard()', self.handler)

    def test_the_live_tab_forgets_the_previous_leagues_roster(self):
        self.assertIn("LiveTab.resetRoster()", self.handler)
        live = read("static/live.js")
        self.assertIn("LiveTab.resetRoster = function", live)
        self.assertIn("rosterAt = 0", block(live, "LiveTab.resetRoster = function", "\n"))

    def test_league_chat_follows_the_active_league(self):
        self.assertIn("chatFollowActiveLeague()", self.handler)
        self.assertIn('if (state.tab === "chat") loadChatTab()', self.handler)
        chat = read("static/chat.js")
        fn = block(chat, "function chatFollowActiveLeague()", "function stopChatPolling()")
        self.assertIn("chatState.leagueId = active.league_id", fn)
        self.assertIn("chatLeagues().some(", fn)                   # ESPN leagues have no chat: nothing to follow

    def test_the_screens_that_were_already_refreshed_still_are(self):
        for call in ("loadMyTeam()", "loadWaivers()", "loadNews()", "loadDraftTab()", "openTradeTools()", "loadStartSitTab()"):
            self.assertIn(call, self.handler)
        trade = block(self.js, "function openTradeTools()", "async function loadTradeAnalyzer(")
        self.assertIn("tradeTeams = null", trade)
        self.assertIn("loadTradeFinder()", trade)


class Audit3Fixes(unittest.TestCase):
    def setUp(self):
        self.js = read("static/app.js")
        self.css = read("static/style.css")

    def test_signup_form_is_clear_from_the_start(self):
        form = block(self.js, 'class="form-grid signup-form"', "const uField")
        self.assertIn('placeholder="Username"', form)
        self.assertNotIn("3-20 chars", form)
        self.assertIn("3-20 letters, numbers or _", form)
        self.assertIn('class="terms-row" for="auth-terms"', form)
        self.assertIn("tick the box", form)                      # the reason is on screen before anything is typed
        self.assertIn("Next: connect your Sleeper or ESPN league. Takes 30 seconds.", self.js)
        self.assertIn('nextLine.hidden = m !== "signup"', self.js)
        self.assertIn("width: 22px", block(self.css, ".terms-row input", "}"))

    def test_chat_failure_has_a_retry(self):
        self.assertIn("retryBox(e.message, loadChatTab)", read("static/chat.js"))

    def test_news_collapses_broken_photos(self):
        news = block(self.js, "function renderNews(", "// Last answer per tab")
        self.assertIn("newsImgGiveUp(img)", news)

    def test_draft_empty_state_points_somewhere(self):
        self.assertIn("Your league's draft shows up here once it's set up in Sleeper.", self.js)
        self.assertIn('data-go-tab="board"', self.js)
        self.assertIn('data-go-tab="mockdraft"', self.js)

    def test_phone_bar_shows_five_whole_tabs(self):
        self.assertIn("calc((100% - 8px) / 5)", self.css)

    def test_landing_uses_only_the_brand_font(self):
        land = read("static/landing.html")
        self.assertNotIn("JetBrains", land)
        self.assertIn("tabular-nums", land)

    def test_daily_drive_nav(self):
        play = read("static/play.js")
        self.assertIn('"Sign up free"', play)
        self.assertNotIn('"Start free"', play)
        self.assertNotIn('topBar(h("span", { "class": "dd-chip" }, "Streak "', play)   # no Streak 0 chip


if __name__ == "__main__":
    unittest.main()
