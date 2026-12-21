"""Campaign links (engine/campaigns.py, /get/<campaign>): counting, redirects, first-touch source and the report.
No database or network.

    .venv/bin/python -m unittest tests.test_campaigns -v
"""
import io
import os
import unittest
from contextlib import redirect_stdout
from unittest import mock

from fastapi.testclient import TestClient

import server
from engine import campaigns as cp, db

IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 19_0 like Mac OS X) AppleWebKit/605.1.15 musical_ly"
ANDROID = "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/131 Mobile"
NAME = "tiktok-test1"


class Base(unittest.TestCase):
    def setUp(self):
        server._RATE_BUCKETS.clear()
        self.c = TestClient(server.app, follow_redirects=False)
        p = mock.patch.object(db, "add_campaign_click")
        self.add = p.start()
        self.addCleanup(p.stop)
        env = mock.patch.dict(os.environ, {"APPLE_PROVIDER_TOKEN": ""})
        env.start()
        self.addCleanup(env.stop)

    def get(self, name=NAME, ua=IPHONE, **kw):
        return self.c.get(f"/get/{name}", headers={"user-agent": ua}, **kw)


class LinkTests(Base):
    def test_iphone_goes_to_the_store_and_counts_once(self):
        r = self.get()
        self.assertEqual(r.status_code, 302)
        self.assertEqual(r.headers["location"], cp.APP_STORE_URL)
        self.assertEqual(r.headers["cache-control"], "no-store")
        self.assertNotIn("set-cookie", r.headers)
        self.add.assert_called_once()
        self.assertEqual((self.add.call_args[0][0], self.add.call_args[0][2]), (NAME, "ios"))

    def test_others_go_to_the_site_with_a_first_touch_cookie(self):
        r = self.get(ua=ANDROID)
        self.assertEqual(r.headers["location"], "/")
        self.assertIn(f"{cp.SOURCE_COOKIE}={NAME}", r.headers["set-cookie"])
        self.assertIn("HttpOnly", r.headers["set-cookie"])
        self.assertEqual(self.add.call_args[0][2], "other")
        self.c.cookies.set(cp.SOURCE_COOKIE, NAME)
        self.assertNotIn("set-cookie", self.get("instagram-bio", ANDROID).headers)      # the first one stays

    def test_unknown_names_work_but_never_count_or_set_a_cookie(self):
        for name in ("made-up", "TIKTOK-TEST1", "x" * 300, "%3Cscript%3E"):
            r = self.get(name, ANDROID)
            self.assertEqual((r.status_code, r.headers["location"]), (302, "/"))
            self.assertNotIn("set-cookie", r.headers)
        self.add.assert_not_called()

    def test_bots_and_blank_agents_are_not_counted(self):
        for ua in ("facebookexternalhit/1.1", "Bytespider", "Twitterbot/1.0", "curl/8", ""):
            self.assertEqual(self.get(ua=ua).status_code, 302)
        self.add.assert_not_called()

    def test_a_dead_database_never_blocks_the_tap(self):
        self.add.side_effect = RuntimeError("no such table")
        with redirect_stdout(io.StringIO()):
            self.assertEqual(self.get().headers["location"], cp.APP_STORE_URL)

    def test_apple_tokens_only_with_a_numeric_provider_token(self):
        with mock.patch.dict(os.environ, {"APPLE_PROVIDER_TOKEN": "123456"}):
            self.assertEqual(self.get().headers["location"], cp.APP_STORE_URL + f"?pt=123456&ct={NAME}&mt=8")
            self.assertEqual(cp.app_store_url("made-up"), cp.APP_STORE_URL)
        with mock.patch.dict(os.environ, {"APPLE_PROVIDER_TOKEN": "x&evil=1"}):
            self.assertEqual(cp.app_store_url(NAME), cp.APP_STORE_URL)

    def test_the_link_is_rate_limited(self):
        codes = [self.get().status_code for _ in range(61)]
        self.assertEqual((codes[59], codes[60]), (302, 429))


class SignupSourceTests(Base):
    def signup(self):
        with mock.patch.object(db, "create_user", return_value={"id": 7, "username": "a", "email": "a@b.co"}), \
             mock.patch.object(db, "create_session", return_value="t"), \
             mock.patch.object(server, "_send_verification", return_value="sent"):
            return self.c.post("/api/auth/signup", json={"username": "abc", "email": "a@b.co", "password": "long-Passw0rd!"})

    def test_web_signup_saves_a_known_source_only(self):
        with mock.patch.object(db, "set_signup_source") as s:
            self.assertEqual(self.signup().status_code, 200)
            s.assert_not_called()
            server._RATE_BUCKETS.clear()
            self.c.cookies.set(cp.SOURCE_COOKIE, "forged")
            self.signup()
            s.assert_not_called()
            self.c.cookies.set(cp.SOURCE_COOKIE, NAME)
            self.signup()
            s.assert_called_once_with(7, NAME)

    def test_signup_survives_a_failed_save(self):
        self.c.cookies.set(cp.SOURCE_COOKIE, NAME)
        with mock.patch.object(db, "set_signup_source", side_effect=RuntimeError("no column")), redirect_stdout(io.StringIO()):
            self.assertEqual(self.signup().status_code, 200)

    def google(self, created, app=False):
        self.c.cookies.set(server.OAUTH_STATE_COOKIE, "st")
        self.c.cookies.set(cp.SOURCE_COOKIE, NAME)
        if app:
            self.c.cookies.set(server.OAUTH_APP_COOKIE, "1")
        with mock.patch.object(server.oauth_layer, "google_exchange_code", return_value={"provider_id": "g", "email": "a@b.co"}), \
             mock.patch.object(db, "find_or_create_oauth_user", return_value={"id": 9, "username": "a", "email": "a@b.co", "just_created": created}), \
             mock.patch.object(db, "create_session", return_value="t"), mock.patch.object(server, "_notify_welcome"), \
             mock.patch.object(db, "set_signup_source") as s:
            self.c.get("/api/auth/google/callback?code=c&state=st")
        return s

    def test_google_counts_new_web_accounts_only(self):
        self.google(True).assert_called_once_with(9, NAME)
        self.google(False).assert_not_called()
        self.google(True, app=True).assert_called_once_with(9, cp.APP_SOURCE)
        self.google(False, app=True).assert_not_called()


class AppSignupSourceTests(Base):
    """Signups made inside the iOS app have no ?src= to carry, so they are labelled as the app."""

    def apple(self, created):
        server._RATE_BUCKETS.clear()
        with mock.patch.object(server.oauth_layer, "apple_verify_native", return_value={"provider_id": "a", "email": "a@b.co"}), \
             mock.patch.object(db, "find_or_create_oauth_user", return_value={"id": 5, "username": "a", "email": "a@b.co", "just_created": created}), \
             mock.patch.object(db, "create_session", return_value="t"), mock.patch.object(server, "_notify_welcome"), \
             mock.patch.object(db, "set_signup_source") as s:
            self.assertEqual(self.c.post("/api/auth/apple", json={"identity_token": "x", "nonce": "n"}).status_code, 200)
        return s

    def test_apple_new_account_is_labelled_as_the_app(self):
        self.apple(True).assert_called_once_with(5, cp.APP_SOURCE)
        self.apple(False).assert_not_called()

    def test_password_signup_in_the_app_web_view(self):
        server._RATE_BUCKETS.clear()
        body = {"username": "abc", "email": "a@b.co", "password": "long-Passw0rd!"}
        with mock.patch.object(db, "create_user", return_value={"id": 7, "username": "a", "email": "a@b.co"}), \
             mock.patch.object(db, "create_session", return_value="t"), \
             mock.patch.object(server, "_send_verification", return_value="sent"), \
             mock.patch.object(db, "set_signup_source") as s:
            r = self.c.post("/api/auth/signup", json=body, headers={"user-agent": "Mozilla/5.0 (iPhone) LineupLabApp/1.0"})
        self.assertEqual(r.status_code, 200)
        s.assert_called_once_with(7, cp.APP_SOURCE)

    def test_a_tagged_link_cannot_claim_to_be_the_app_on_the_web(self):
        self.assertFalse(cp.in_app("Mozilla/5.0 (iPhone) Safari"))
        self.assertFalse(cp.in_app(None))


class CleanSourceTests(unittest.TestCase):
    def test_keeps_short_lowercase_labels(self):
        for raw, want in (("tiktok", "tiktok"), ("  YouTube_Shorts-12 ", "youtube_shorts-12"), ("x" * 40, "x" * 40)):
            self.assertEqual(cp.clean_source(raw), want)

    def test_drops_anything_else(self):
        for raw in (None, "", "   ", "x" * 41, "tik tok", "a.b", "<script>", "café", "a/b", "a%20b", 5, ["tiktok"], {"a": 1}):
            self.assertIsNone(cp.clean_source(raw), repr(raw))


class SignupBodySourceTests(Base):
    """?src= / utm_source kept by the browser and sent with sign-up (static/app.js signupSource)."""

    def signup(self, **extra):
        server._RATE_BUCKETS.clear()
        body = {"username": "abc", "email": "a@b.co", "password": "long-Passw0rd!", **extra}
        with mock.patch.object(db, "create_user", return_value={"id": 7, "username": "a", "email": "a@b.co"}), \
             mock.patch.object(db, "create_session", return_value="t"), \
             mock.patch.object(server, "_send_verification", return_value="sent"), \
             mock.patch.object(db, "set_signup_source") as s:
            r = self.c.post("/api/auth/signup", json=body)
        self.assertEqual(r.status_code, 200)
        return s

    def test_a_clean_source_is_stored_lowercased(self):
        self.signup(source=" TikTok-Bio ").assert_called_once_with(7, "tiktok-bio")

    def test_a_bad_or_missing_source_is_dropped_and_signup_still_works(self):
        for extra in ({}, {"source": None}, {"source": ""}, {"source": "x" * 41}, {"source": "a b"}, {"source": 12},
                      {"source": ["tiktok"]}):
            self.signup(**extra).assert_not_called()

    def test_the_campaign_cookie_wins_over_the_body(self):
        self.c.cookies.set(cp.SOURCE_COOKIE, NAME)
        self.signup(source="youtube").assert_called_once_with(7, NAME)

    def test_a_forged_cookie_falls_back_to_the_body(self):
        self.c.cookies.set(cp.SOURCE_COOKIE, "forged")
        self.signup(source="youtube").assert_called_once_with(7, "youtube")

    def test_stored_by_the_real_db_call(self):
        conn = mock.MagicMock()
        with mock.patch.object(db, "_conn") as c:
            c.return_value.__enter__.return_value = conn
            self.assertTrue(cp.remember_source({"id": 3}, None, "Reddit"))
        sql, args = conn.execute.call_args[0]
        self.assertIn("SET signup_source = %s", sql)
        self.assertIn("signup_source IS NULL", sql)          # first source wins, never overwritten
        self.assertEqual(args, ("reddit", 3))


class GoogleSourceTests(Base):
    def start(self, query):
        with mock.patch.object(server.oauth_layer, "google_authorize_url", return_value="https://accounts.example/x"):
            return self.c.get("/api/auth/google/start" + query)

    def test_start_keeps_a_clean_src_for_web_only(self):
        self.assertIn(f"{cp.SOURCE_CLAIM_COOKIE}=youtube", self.start("?src=YouTube").headers["set-cookie"])
        self.c.cookies.clear()
        for q in ("", "?src=a%20b", "?src=" + "x" * 41, "?app=1&src=youtube"):
            self.assertNotIn(cp.SOURCE_CLAIM_COOKIE, self.start(q).headers.get("set-cookie", ""), q)
            self.c.cookies.clear()

    def callback(self, created=True):
        self.c.cookies.set(server.OAUTH_STATE_COOKIE, "st")
        self.c.cookies.set(cp.SOURCE_CLAIM_COOKIE, "youtube")
        with mock.patch.object(server.oauth_layer, "google_exchange_code", return_value={"provider_id": "g", "email": "a@b.co"}), \
             mock.patch.object(db, "find_or_create_oauth_user", return_value={"id": 9, "username": "a", "email": "a@b.co", "just_created": created}), \
             mock.patch.object(db, "create_session", return_value="t"), mock.patch.object(server, "_notify_welcome"), \
             mock.patch.object(db, "set_signup_source") as s:
            r = self.c.get("/api/auth/google/callback?code=c&state=st")
        return r, s

    def test_callback_stores_the_kept_src_for_a_new_account_and_clears_it(self):
        r, s = self.callback()
        s.assert_called_once_with(9, "youtube")
        self.assertIn(f'{cp.SOURCE_CLAIM_COOKIE}=""', r.headers.get("set-cookie", ""))
        self.callback(created=False)[1].assert_not_called()


class ReportTests(unittest.TestCase):
    def test_numbers_and_unknowns(self):
        stats = {NAME: {"ios": 40, "other": 10, "signups": 6, "mature": 4, "returned": 1}}
        with mock.patch.object(db, "campaign_stats", return_value=stats) as q:
            rows = {r["campaign"]: r for r in cp.report({NAME: 50.0}, {NAME: 10}, now=100 * cp.DAY)}
        q.assert_called_once_with(86 * cp.DAY)
        r = rows[NAME]
        self.assertEqual((r["cost_per_tap"], r["cost_per_install"], r["return_rate"]), (1.0, 5.0, 25))
        empty = rows["instagram-bio"]
        self.assertEqual((empty["spend"], empty["installs"], empty["cost_per_install"], empty["return_rate"]), (None,) * 4)
        self.assertIn("installs (Apple) unknown", cp.format_report([empty]))

    def test_zero_installs_is_zero_not_unknown_and_never_divides(self):
        with mock.patch.object(db, "campaign_stats", return_value={}):
            r = cp.report({NAME: 25.0}, {NAME: 0})[0]
        self.assertEqual((r["installs"], r["cost_per_install"], r["cost_per_tap"]), (0, None, None))

    def test_bad_input_is_refused(self):
        for bad in (["nope=5"], [f"{NAME}=abc"], [f"{NAME}=-1"]):
            with self.assertRaises(SystemExit):
                cp._pairs(bad, float)

    def test_apple_campaign_names_fit(self):
        for name in cp.CAMPAIGNS:
            self.assertRegex(name, r"^[a-z0-9-]{1,30}$")


if __name__ == "__main__":
    unittest.main()
