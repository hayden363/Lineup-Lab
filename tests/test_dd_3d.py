"""The 3D plays (static/play-3d.js): every play must finish exactly at the yards earned, in bounds, from any spot, and the page must still work without WebGL2."""
import json
import os
import shutil
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(p):
    with open(os.path.join(ROOT, p), encoding="utf-8") as f:
        return f.read()


class Wiring(unittest.TestCase):
    def test_page_loads_it_between_the_field_and_the_game(self):
        html = read("static/play.html")
        a, b, c = (html.index('src="/%s"' % n) for n in ("play-field.js", "play-3d.js", "play.js"))
        self.assertTrue(a < b < c)

    def test_served_fresh(self):
        from fastapi.testclient import TestClient
        import server
        r = TestClient(server.app).get("/play-3d.js")
        self.assertEqual((r.status_code, r.headers["cache-control"]), (200, "no-cache"))

    def test_falls_back_to_the_2d_field(self):
        js = read("static/play-3d.js")
        self.assertIn("if (!gl) return base;", js)
        self.assertIn("webglcontextlost", js)
        self.assertLess(len(js), 90_000)

    def test_same_interface_as_the_2d_field(self):
        js = read("static/play-3d.js")
        for m in ("resize", "setNumber", "setView", "setScene", "kick", "reset", "play", "sack", "skip", "playing", "caught", "seek", "ballPoint", "setTeam", "state"):
            self.assertIn("api.%s = function" % m, js)


@unittest.skipUnless(shutil.which("node"), "node not installed")
class Choreography(unittest.TestCase):
    def test_every_play_ends_at_the_yards_earned(self):
        code = """
        global.window = {DDField: {create(){}, colors: {}, hash(){return 1}}}; require(process.argv[1]);
        const {book, path} = window.DDPlays3D, Y = {1:10,2:15,3:30,4:60,5:85,6:100}, out = [];
        for (let t = 1; t <= 6; t++) for (let p0 = 1; p0 < 100; p0++) for (let v = 0; v < (t === 6 ? 3 : 1); v++) {
          const s = book({tier: t, gain: Y[t], p0, score: p0 + Y[t] >= 100, variant: v}), e = path(s.path, s.te); let maxX = 0, ok = true, last = -1;
          for (const q of s.path) { if (q[0] <= last) ok = false; last = q[0]; }
          for (let k = 0; k < s.te; k += 1 / 60) { const q = path(s.path, k); if (!q.every(Number.isFinite)) ok = false; maxX = Math.max(maxX, Math.abs(q[0])); }
          out.push([t, p0, v, s.td, s.g, e[1], maxX, ok, s.thr < s.tc && s.tc < s.te && s.te < s.end, s.end, p0 + e[1]]);
        }
        console.log(JSON.stringify(out));"""
        rows = json.loads(subprocess.check_output(["node", "-e", code, os.path.join(ROOT, "static/play-3d.js")]))
        self.assertEqual(len(rows), 99 * 8)
        gain = {1: 10, 2: 15, 3: 30, 4: 60, 5: 85, 6: 100}
        for t, p0, v, td, g, end, max_x, ok, order, length, spot in rows:
            at = (t, p0, v)
            self.assertTrue(ok and order, at)
            self.assertLess(max_x, 26.7, at)              # never out of bounds
            self.assertLess(length, 8.0, at)              # never a long wait
            self.assertEqual(td, p0 + gain[t] >= 100, at)
            if td:
                self.assertTrue(100 <= spot < 110, at)    # in the end zone, not in the stands
            else:
                self.assertAlmostEqual(end, gain[t], 6, at)


if __name__ == "__main__":
    unittest.main()
