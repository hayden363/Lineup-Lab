"""HeyCatch analytics: the page module, the calls app.js leaves for it, server events, short links and the CSP.
No database or network.

    .venv/bin/python -m unittest tests.test_heycatch -v
"""
import json
import os
import re
import shutil
import unittest
from unittest import mock

import requests

from engine import heycatch
from tests.test_dd_share import js_function, node, read

try:
    from fastapi.testclient import TestClient
except ImportError:                     # the engine and page tests below still run without the web stack
    TestClient = None

APP, LANDING, MODULE = read("static/app.js"), read("static/landing.js"), read("static/heycatch.js")
TAG = '<script type="module" src="/heycatch.js"></script>'
SESSION = "019414a0-7c3e-7abc-8def-0123456789ab"
LIVE = mock.patch.dict(os.environ, {"RENDER": "true"})


class PageTests(unittest.TestCase):
    def test_every_page_loads_the_module_from_its_head(self):
        for page in ("static/index.html", "static/landing.html", "static/play.html"):
            self.assertIn(TAG, read(page).split("</head>")[0], page)
        self.assertIn(TAG.replace('"', '\\"'), read("server.py"))      # /legal/ pages
        self.assertIn('"/heycatch.js"', read("static/sw.js"))

    def test_the_sdk_is_pinned_to_a_stable_version(self):
        self.assertRegex(MODULE, r'from "https://esm\.sh/@heycatch/sdk@\d+\.\d+\.\d+";')

    def test_the_browser_and_the_server_use_the_same_key(self):
        self.assertRegex(heycatch.PROJECT_KEY, r"^hck_pk_[\w-]{32}$")
        self.assertIn(f'projectKey: "{heycatch.PROJECT_KEY}"', MODULE)

    def test_sign_in_and_sign_out_are_wired(self):
        self.assertEqual(APP.count("heycatchSignedIn("), 4)            # the helper, two sign-in paths, coming back
        self.assertIn('heycatch("resetIdentity")', js_function(APP, "clearSignedInState"))
        self.assertIn("['trackEvent','waitlist_joined',{plan}]", LANDING)

    def test_a_reset_link_is_cleaned_before_the_sdk_reads_the_address(self):
        # the SDK hides ?token= but not ?reset_token=. Modules run after app.js, whose main() starts with this call.
        main = js_function(APP, "main")
        self.assertLess(main.index("handleUrlRedirects();"), main.index("await "))
        self.assertIn('params.delete("reset_token")', js_function(APP, "handleUrlRedirects"))
        self.assertIn('<script src="/app.js"></script>', read("static/index.html"))


@unittest.skipUnless(shutil.which("node"), "node not installed")
class ModuleTests(unittest.TestCase):
    def run_module(self, search="", agent="Mozilla/5.0", before="", after=""):
        src = re.sub(r"^import .*$", "", MODULE, flags=re.M)
        return json.loads(json.dumps(node("""
const calls = [], replaced = [], timers = [];
const analytics = new Proxy({}, { get: (_, m) => (...a) => calls.push([m, ...a]) });
globalThis.window = globalThis;
Object.defineProperty(globalThis, "navigator", { value: { userAgent: %s }, configurable: true });
globalThis.location = { search: %s, pathname: "/", hash: "" };
globalThis.history = { state: null, replaceState: (s, t, url) => replaced.push(url) };
globalThis.setTimeout = (fn) => timers.push(fn);
%s
%s
%s
timers.forEach((fn) => fn());
console.log(JSON.stringify({ calls, replaced }));
""" % (json.dumps(agent), json.dumps(search), before, src, after))))

    helpers = js_function(APP, "heycatch") + "\n" + js_function(APP, "heycatchSignedIn")
    user = '{ id: 7, email: "a@b.co", username: "ann" }'

    def test_init_comes_first_then_waiting_calls_then_new_ones(self):
        r = self.run_module(before=self.helpers + f"\nheycatchSignedIn({self.user});", after='heycatch("resetIdentity");')
        self.assertEqual([c[0] for c in r["calls"]], ["init", "setIdentity", "resetIdentity"])
        self.assertEqual(r["calls"][1][1:], ["7", {"email": "a@b.co", "name": "ann"}])
        config = r["calls"][0][1]
        self.assertEqual(config["projectKey"], heycatch.PROJECT_KEY)
        self.assertNotIn("apiHost", config)
        self.assertIs(config["requestBatching"], False)

    def test_it_never_starts_inside_the_iphone_app(self):
        r = self.run_module(agent="Mozilla/5.0 (iPhone) LineupLabApp/1.2")
        self.assertNotIn("init", [c[0] for c in r["calls"]])

    def test_only_tracking_tags_are_tidied_away(self):
        self.assertEqual(self.run_module("?utm_source=tiktok&utm_campaign=heycatch&utm_content=t")["replaced"], ["/"])
        self.assertEqual(self.run_module("?src=dd-share")["replaced"], ["/"])
        for keep in ("", "?tab=news", "?auth=login&utm_source=x", "?sample=1"):
            self.assertEqual(self.run_module(keep)["replaced"], [], keep)

    def test_a_tracking_link_still_reaches_the_front_door_with_its_tags(self):
        rule = js_function(APP, "onlyTrackingParams")
        got = node(rule + "\nconsole.log(JSON.stringify(%s.map(onlyTrackingParams)));" % json.dumps(
            ["", "?utm_source=x", "?src=a&utm_campaign=b", "?auth=login", "?utm_source=x&auth=signup"]))
        self.assertEqual(got, [False, True, True, False, False])
        self.assertIn('if (onlyTrackingParams(window.location.search)) '
                      '{ window.location.replace("/welcome" + window.location.search); return; }', APP)


class ServerEventTests(unittest.TestCase):
    def test_the_payload_is_what_their_guide_asks_for(self):
        p = heycatch.payload("signup_completed", 7, {"method": "email"}, SESSION, {"signup_date": "d"}, at="now")
        self.assertEqual((p["event"], p["distinct_id"], p["timestamp"]), ("signup_completed", "7", "now"))
        self.assertEqual(p["properties"], {
            "method": "email", "heycatch_project_key": heycatch.PROJECT_KEY, "$groups": {"project": heycatch.PROJECT_KEY},
            "$lib": "heycatch-python", "heycatch_custom_user_event": True, "$session_id": SESSION,
            "$set_once": {"signup_date": "d"}})
        self.assertNotIn("$session_id", heycatch.payload("e", 7)["properties"])

    def test_only_a_real_session_id_is_copied(self):
        self.assertEqual(heycatch.session_id({heycatch.SESSION_HEADER: SESSION}), SESSION)
        for bad in ({}, {heycatch.SESSION_HEADER: ""}, {heycatch.SESSION_HEADER: "x" * 36}, {heycatch.SESSION_HEADER: SESSION + "0"}):
            self.assertIsNone(heycatch.session_id(bad))

    def test_nothing_is_sent_away_from_the_live_site(self):
        with mock.patch.dict(os.environ), mock.patch.object(heycatch.requests, "post") as post:
            os.environ.pop("RENDER", None)
            self.assertFalse(heycatch.signed_up(7, "email"))
        post.assert_not_called()

    def test_a_failed_send_never_raises(self):
        with LIVE, mock.patch("builtins.print"):
            for effect in ({"side_effect": requests.Timeout()}, {"return_value": mock.Mock(status_code=500)}):
                with mock.patch.object(heycatch.requests, "post", **effect):
                    self.assertFalse(heycatch.signed_up(7, "email"))
            with mock.patch.object(heycatch.requests, "post", return_value=mock.Mock(status_code=200)) as post:
                self.assertTrue(heycatch.signed_up(7, "google"))
        self.assertEqual(post.call_args[0][0], "https://in.heycatch.ai/capture/")
        self.assertLessEqual(post.call_args[1]["timeout"], 5)

    def test_short_link_targets(self):
        self.assertEqual(len(heycatch.SHORT_LINKS), 36)
        self.assertEqual(heycatch.SHORT_LINKS["t"], "/?utm_source=tiktok&utm_campaign=heycatch&utm_content=t")
        self.assertEqual(heycatch.SHORT_LINKS["h"], "/?utm_source=threads&utm_campaign=heycatch&utm_content=h")
        self.assertEqual(heycatch.SHORT_LINKS["7"], "/?utm_campaign=heycatch&utm_content=7")


@unittest.skipUnless(TestClient, "fastapi not installed")
class HttpTests(unittest.TestCase):
    def setUp(self):
        import server
        from engine import db
        self.server, self.db = server, db
        server._RATE_BUCKETS.clear()
        self.c = TestClient(server.app, follow_redirects=False)

    def test_short_links_redirect_and_longer_paths_do_not(self):
        for code, target in heycatch.SHORT_LINKS.items():
            r = self.c.get("/" + code)
            self.assertEqual((r.status_code, r.headers["location"]), (302, target))
        r = self.c.get("/x?_to=https://evil.example&url=https://evil.example")      # the target is never the visitor's to choose
        self.assertEqual(r.headers["location"], heycatch.SHORT_LINKS["x"])
        for path in ("/xx", "/X", "/_"):
            self.assertEqual(self.c.get(path).status_code, 404, path)

    def test_the_policy_allows_the_sdk_and_nothing_more(self):
        csp = self.c.get("/healthz").headers["content-security-policy"]
        self.assertIn("script-src 'self' https://esm.sh/@heycatch/; ", csp)
        self.assertIn("connect-src 'self' https://in.heycatch.ai; ", csp)

    def test_the_module_is_served_fresh_and_legal_pages_load_it(self):
        r = self.c.get("/heycatch.js")
        self.assertEqual((r.status_code, r.headers["cache-control"]), (200, "no-cache"))
        self.assertIn("text/javascript", r.headers["content-type"])
        self.assertIn(TAG, self.c.get("/legal/privacy").text.split("</head>")[0])

    def signup(self, agent):
        with mock.patch.object(self.db, "create_user", return_value={"id": 7, "username": "a", "email": "a@b.co"}), \
             mock.patch.object(self.db, "create_session", return_value="t"), \
             mock.patch.object(self.db, "set_signup_source"), \
             mock.patch.object(self.server, "_send_verification", return_value="sent"), \
             mock.patch.object(heycatch, "track") as track:
            r = self.c.post("/api/auth/signup", json={"username": "abc", "email": "a@b.co", "password": "long-Passw0rd!"},
                            headers={"user-agent": agent, heycatch.SESSION_HEADER: SESSION})
        self.assertEqual(r.status_code, 200)
        return track

    def test_a_web_sign_up_is_sent_once_with_its_session(self):
        track = self.signup("Mozilla/5.0")
        track.assert_called_once()
        self.assertEqual(track.call_args[0][:4], ("signup_completed", 7, {"method": "email"}, SESSION))

    def test_a_sign_up_in_the_iphone_app_is_not_sent(self):
        self.signup("Mozilla/5.0 (iPhone) LineupLabApp/1.2").assert_not_called()

    def test_only_the_first_league_counts(self):
        with LIVE, mock.patch.object(heycatch, "track") as track:
            for teams, sent in (([1], 1), ([1, 2], 0)):
                track.reset_mock()
                with mock.patch.object(self.db, "list_connected_teams", return_value=teams):
                    self.server._track_first_league(7, "sleeper", SESSION)
                self.assertEqual(track.call_count, sent)
            with mock.patch.object(self.db, "list_connected_teams", side_effect=RuntimeError), mock.patch("builtins.print"):
                self.server._track_first_league(7, "sleeper", SESSION)


if __name__ == "__main__":
    unittest.main()
