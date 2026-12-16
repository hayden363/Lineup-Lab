"""Daily Drive flow fixes from the Dec 2026 audit: server hiccups read as plain sentences (a7), progress is never lost
to an old link or a rejected guess (a16), Share carries the challenge link (b8), and the page has link-preview tags (c2).
The challenge script is run in node when it is installed; play.js is checked as source because it needs a whole page."""
import os
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _r(p):
    return open(os.path.join(ROOT, p), encoding="utf-8").read()


HARNESS = r"""
const fs = require("fs");
const mode = process.argv[2];
const realSet = global.setTimeout;
global.setTimeout = (f, ms) => realSet(f, Math.min(ms || 0, 20));      // the 15 s give-up fires at once
const notes = [];
function node() { return { className: "", textContent: "", children: [], style: {}, classList: { add() {}, remove() {} },
  setAttribute() {}, appendChild(c) { this.children.push(c); return c; }, remove() {}, addEventListener() {}, focus() {} }; }
global.window = { location: { search: "?c=abc&n=Sam", origin: "http://x" }, localStorage: { getItem() { return null; }, setItem() {} }, AbortController };
global.document = { getElementById() { return null; }, createElement: node, head: node(), body: { appendChild(c) { notes.push(c.textContent); return c; } } };
global.fetch = (url, o) => {
  if (mode === "html") return Promise.resolve({ ok: false, status: 502, text: () => Promise.resolve("<html>Bad gateway</html>") });
  if (mode === "list") return Promise.resolve({ ok: false, status: 422, text: () => Promise.resolve('{"detail":[{"msg":"x"}]}') });
  return new Promise((_, rej) => { o.signal.addEventListener("abort", () => rej(Object.assign(new Error("aborted"), { name: "AbortError" }))); });
};
eval(fs.readFileSync(process.argv[3], "utf8"));
window.DDChallenge.load().then(() => {
  window.DDChallenge.invite({ date: "2026-12-15", today: "2026-12-15" }, null, () => {});
  console.log(JSON.stringify(notes));
});
"""


@unittest.skipUnless(shutil.which("node"), "node is not installed")
class ChallengeLoadMessages(unittest.TestCase):
    def run_mode(self, mode):
        with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False) as f:
            f.write(HARNESS)
        try:
            out = subprocess.run(["node", f.name, mode, os.path.join(ROOT, "static/play-challenge.js")],
                                 capture_output=True, text=True, timeout=30)
        finally:
            os.unlink(f.name)
        self.assertEqual(out.returncode, 0, out.stderr)
        return out.stdout

    def test_html_error_page_is_a_plain_sentence(self):
        out = self.run_mode("html")
        self.assertIn("link didn't work", out)
        self.assertNotIn("Unexpected token", out)

    def test_validation_list_is_not_object_object(self):
        out = self.run_mode("list")
        self.assertNotIn("object Object", out)
        self.assertIn("link didn't work", out)

    def test_a_hung_server_times_out_instead_of_waiting_forever(self):
        out = self.run_mode("hang")
        self.assertIn("Couldn't reach the server", out)


class PlayJsFlow(unittest.TestCase):
    js = _r("static/play.js")

    def test_every_api_call_has_a_timeout_and_no_raw_parse_errors(self):               # a7
        self.assertIn("AbortController", self.js)
        self.assertNotIn("r.json().then", self.js)                                    # the unguarded JSON read is gone
        self.assertIn("typeof x.j.detail === \"string\"", self.js)

    def test_old_day_link_has_its_own_saved_slot(self):                                # a16
        self.assertIn('function savedKey(puzzle)', self.js)
        lines = [l for l in self.js.splitlines() if 'lsDel("dd.saved")' in l]
        self.assertEqual(len(lines), 1)                                               # only the expired-leftover cleanup
        self.assertIn("SAVE_TTL_MS", lines[0])
        self.assertIn("lsGet(key)", self.js)

    def test_midnight_crossing_is_told_and_not_streaked(self):                         # a16
        self.assertIn("America/New_York", self.js)
        self.assertRegex(self.js, r"late = puzzle\.today === date && !!nowEt && nowEt !== date")
        self.assertIn("if (today) streakBump(date)", self.js)
        self.assertIn("ran past midnight ET", self.js)

    def test_rejected_guess_keeps_the_typed_text(self):                                # a16
        reject = self.js[self.js.index("// the box keeps what was typed") - 200:self.js.index("// the box keeps what was typed")]
        self.assertNotIn('input.value = ""', reject)

    def test_share_carries_the_challenge_link(self):                                   # b8
        ch = _r("static/play-challenge.js")
        self.assertIn("useLink", ch)
        self.assertNotIn('"Challenge a friend", function', ch)                         # one button, not two
        self.assertIn("challengeLink ? challengeLink() : \"\"", self.js)

    def test_pass_button_is_a_real_tap_target_and_errors_have_contrast(self):          # c3
        css = _r("static/play.css")
        pass_rule = re.search(r"\.dd-pass \{[^}]*\}", css).group(0)
        self.assertIn("min-height: 44px", pass_rule)
        msg_rule = re.search(r"\.dd-msg:not\(:empty\) \{[^}]*\}", css).group(0)
        self.assertIn("background: rgba(6, 10, 18, 0.9)", msg_rule)


if __name__ == "__main__":
    unittest.main()
