"""A tagged link to the Daily Drive (/play?src=...) keeps its tag for sign-up, like the front page does."""
import shutil
import unittest

from tests.test_dd_share import PLAY, js_function, node, read


@unittest.skipUnless(shutil.which("node"), "node not installed")
class PlayPageSourceTests(unittest.TestCase):
    def stored(self, search, already=None):
        fn = js_function(PLAY, "rememberSignupSource")
        return node(
            "var store = {}; var already = %s; if (already) store.ll_signup_src = already;\n"
            "var window = {location: {search: %s}, localStorage: {"
            "getItem: function (k) { return store[k] || null; }, setItem: function (k, v) { store[k] = v; }}};\n"
            "%s\nrememberSignupSource(); console.log(JSON.stringify(store.ll_signup_src || null));"
            % ('"%s"' % already if already else "null", '"%s"' % search, fn))

    def test_src_and_utm_source_are_kept(self):
        self.assertEqual(self.stored("?src=dd-share"), "dd-share")
        self.assertEqual(self.stored("?utm_source=Reddit_Ad"), "reddit_ad")

    def test_first_visit_wins_and_junk_is_ignored(self):
        self.assertEqual(self.stored("?src=dd-share", already="yt"), "yt")
        self.assertIsNone(self.stored("?src=<script>"))
        self.assertIsNone(self.stored(""))

    def test_it_runs_on_load_with_the_key_sign_up_reads(self):
        self.assertIn("rememberSignupSource();", PLAY)
        self.assertIn('SIGNUP_SOURCE_KEY = "ll_signup_src"', read("static/app.js"))


if __name__ == "__main__":
    unittest.main()
