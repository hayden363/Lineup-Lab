"""Growth (2026-12-14): a visit with no ?src= tag keeps the linking site as signup source "ref-<host>", so untagged
sign-ups are no longer all unknown. Same rule in static/app.js and static/landing.js; the server's clean_source
still checks the value."""
import json
import shutil
import unittest

from engine import campaigns as cp
from tests.test_dd_share import js_function, node, read

APP = read("static/app.js")
LANDING = read("static/landing.js")
PLAY = read("static/play.js")

CASES = [
    ("https://www.youtube.com/watch?v=x", "lineup-lab-awdv.onrender.com", "ref-youtube-com"),
    ("https://m.youtube.com/shorts/x", "lineup-lab-awdv.onrender.com", "ref-youtube-com"),
    ("https://t.co/abc", "lineup-lab-awdv.onrender.com", "ref-t-co"),
    ("https://www.google.com/", "lineup-lab-awdv.onrender.com", "ref-google-com"),
    ("https://lineup-lab-awdv.onrender.com/play", "lineup-lab-awdv.onrender.com", ""),
    ("https://accounts.google.com/o/oauth2", "lineup-lab-awdv.onrender.com", ""),
    ("", "lineup-lab-awdv.onrender.com", ""),
    ("not a url", "x.com", ""),
    ("https://" + "a" * 60 + ".com/", "x.com", ("ref-" + "a" * 60)[:40]),
]


@unittest.skipUnless(shutil.which("node"), "node not installed")
class ReferrerSourceTests(unittest.TestCase):
    def run_rule(self, src):
        fn = js_function(src, "referrerSource")
        return node(fn + "\nconsole.log(JSON.stringify(%s.map(c => referrerSource(c[0], c[1]))));" % json.dumps(CASES))

    def test_app_rule(self):
        self.assertEqual(self.run_rule(APP), [c[2] for c in CASES])

    def test_landing_rule_matches_app(self):
        self.assertEqual(self.run_rule(LANDING), [c[2] for c in CASES])

    def test_play_rule_matches_app(self):
        self.assertEqual(self.run_rule(PLAY), [c[2] for c in CASES])
        self.assertIn("referrerSource(document.referrer, window.location.hostname)", PLAY)

    def test_every_value_passes_the_server_check(self):
        for _, _, want in CASES:
            if want:
                self.assertEqual(cp.clean_source(want), want)

    def test_tag_still_wins_and_is_wired_in(self):
        self.assertIn("referrerSource(document.referrer, window.location.hostname)", APP)
        self.assertIn("referrerSource(document.referrer,window.location.hostname)", LANDING)
        self.assertLess(APP.index('q.get("src")'), APP.index("referrerSource(document.referrer"))


if __name__ == "__main__":
    unittest.main()
