"""Lab UI v2 (static/lab-ui.css + static/lab-ui.js): the type system and the command bar are wired in, loaded last,
served fresh, and cached for offline; the two faces Hayden turned down on Dec 18 stay out of the app and the landing page."""
import os
import re
import subprocess
import unittest

from fastapi.testclient import TestClient

import server

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


class WiringTests(unittest.TestCase):
    def setUp(self):
        self.index = read("static/index.html")

    def test_stylesheet_loads_after_every_other_stylesheet(self):
        sheets = re.findall(r'<link rel="stylesheet" href="([^"]+)"', self.index)
        self.assertEqual(sheets[-1], "/lab-ui.css")

    def test_script_loads_after_app_js(self):
        scripts = re.findall(r'<script src="([^"]+)"', self.index)
        self.assertIn("/lab-ui.js", scripts)
        self.assertGreater(scripts.index("/lab-ui.js"), scripts.index("/app.js"))

    def test_fonts_requested_are_the_three_new_faces(self):
        fonts = re.search(r'href="(https://fonts\.googleapis\.com/css2\?[^"]+)"', self.index).group(1)
        for fam in ("Archivo", "Geist:", "Geist+Mono"):
            self.assertIn(fam, fonts)

    def test_rejected_faces_stay_out(self):
        for rel in ("static/index.html", "static/lab-ui.css", "static/landing.html", "static/landing.js", "static/landing.css"):
            body = read(rel)
            self.assertNotIn("Chakra", body, rel)
            self.assertNotIn("JetBrains", body, rel)

    def test_service_worker_precaches_both_files(self):
        sw = read("static/sw.js")
        self.assertIn('"/lab-ui.css"', sw)
        self.assertIn('"/lab-ui.js"', sw)

    def test_one_place_to_change_each_face(self):
        css = read("static/lab-ui.css")
        for token in ("--font-display:", "--font-text:", "--font-data:"):
            self.assertEqual(css.count(token), 1, token)


class ServedFreshTests(unittest.TestCase):
    def test_both_files_are_no_cache(self):
        c = TestClient(server.app)
        for path, kind in (("/lab-ui.css", "text/css"), ("/lab-ui.js", "javascript")):
            r = c.get(path)
            self.assertEqual(r.status_code, 200, path)
            self.assertIn(kind, r.headers["content-type"])
            self.assertEqual(r.headers.get("cache-control"), "no-cache", path)


class ScriptTests(unittest.TestCase):
    def test_parses(self):
        r = subprocess.run(["node", "--check", os.path.join(ROOT, "static/lab-ui.js")], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_player_search_uses_the_public_search_endpoint(self):
        js = read("static/lab-ui.js")
        self.assertIn('"/api/search?q="', js)
        self.assertIn("encodeURIComponent", js)

    def test_slash_shortcut_ignores_typing_in_fields(self):
        js = read("static/lab-ui.js")
        self.assertIn("!typing(e.target)", js)

    def test_escapes_every_name_it_prints(self):
        js = read("static/lab-ui.js")
        self.assertIn("escHtml(it.title)", js)
        self.assertIn("escHtml(it.meta)", js)


class PolishTests(unittest.TestCase):
    """Rough spots fixed on Dec 20; each line here guards one of them."""

    def test_headers_drawn_later_still_get_their_label(self):
        # Stats draws its header on first open, after the labels were set
        self.assertIn("MutationObserver", read("static/lab-ui.js"))

    def test_hidden_news_tab_leaves_no_empty_slot(self):
        self.assertIn(".auth-tab-btn[hidden]", read("static/lab-ui.css"))

    def test_empty_waiver_strip_draws_no_second_rule(self):
        self.assertIn(".wv-status:empty { display: none; }", read("static/lab-ui.css"))

    def test_load_errors_offer_try_again(self):
        self.assertIn("retryBox(e.message, () => loadNews())", read("static/app.js"))
        self.assertIn("retryBox(e.message, loadChatTab)", read("static/chat.js"))
        league = read("static/league.js")
        self.assertIn('class="pill err-retry-btn" id="lg-retry"', league)
        self.assertIn('t.id === "lg-retry"', league)

    def test_page_title_survives_high_contrast_mode(self):
        self.assertIn("@media (forced-colors: active)", read("static/lab-ui.css"))

    def test_every_page_header_has_a_subtitle(self):
        import re
        html = read("static/index.html")
        for head in re.findall(r'<div class="page-header">(.*?)</div>', html, re.S):
            self.assertIn("<p", head, head.strip()[:60])


if __name__ == "__main__":
    unittest.main()
