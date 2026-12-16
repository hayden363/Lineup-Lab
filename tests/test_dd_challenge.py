"""Challenge a Friend (2026-11-22): the signed link, its two endpoints, the preview text, and the answer-sheet lock that
keeps a day's answers shut while a link can still send someone into that drive."""
import datetime as dt
import os
import unittest
from unittest import mock

from fastapi.testclient import TestClient

import server
from engine import daily_drive as dd
from engine import daily_drive_scores as ds
from tests.test_daily_drive import _pool

DEVICE = "d" * 24


def _day(back):
    return (dd.today_et() - dt.timedelta(days=back)).isoformat()


class CodeTests(unittest.TestCase):
    def test_round_trip_and_tampering(self):
        code = ds.sign_challenge("2026-11-22", [6, 0, 3], key=b"k" * 32)
        self.assertEqual(ds.verify_challenge(code, key=b"k" * 32), ("2026-11-22", [6, 0, 3]))
        forged = ds.sign_challenge("2026-11-22", [6, 6, 6], key=b"other" * 8)
        self.assertIsNone(ds.verify_challenge(forged, key=b"k" * 32))
        self.assertIsNone(ds.verify_challenge(forged.split(".")[0] + "." + code.split(".")[1], key=b"k" * 32))
        for junk in (None, "", "abc", "a.b.c", "x" * 500 + ".y"):
            self.assertIsNone(ds.verify_challenge(junk, key=b"k" * 32))

    def test_window_is_today_and_yesterday(self):
        today = dt.date(2026, 11, 23)
        self.assertEqual([ds.challengeable(d, today) for d in ("2026-11-23", "2026-11-22", "2026-11-21", "2026-11-24", "junk")],
                         [True, True, False, False, False])


class EndpointTests(unittest.TestCase):
    def setUp(self):
        self.c = TestClient(server.app)
        self.base = dd.pick_day(_day(0), _pool())
        self.user = None
        self.rows = {}                                   # (date, user id or device hash) -> saved row
        server._PLAY_MEM.clear()
        server._RATE_BUCKETS.clear()
        self.addCleanup(server._PLAY_MEM.clear)
        patches = [mock.patch.dict(os.environ, {"APP_SECRET_KEY": "challenge-test"}),
                   mock.patch.object(server.daily_drive, "get_puzzle", self._puzzle),
                   mock.patch.object(server.db, "get_drive_puzzle", return_value=None),
                   mock.patch.object(server.db, "save_drive_puzzle", side_effect=lambda d, p: p),
                   mock.patch.object(server.db, "drive_my_day",
                                     side_effect=lambda d, u=None, h=None: self.rows.get((d, u)) or self.rows.get((d, h))),
                   mock.patch.object(server, "current_user", side_effect=lambda req: self.user)]
        for p in patches:
            p.start()
            self.addCleanup(p.stop)

    def _puzzle(self, date, cache):                      # every day has its own question ids
        return {"date": date, "prompts": [dict(p, id=f"{p['id']}@{date}") for p in self.base]}

    def _sheet(self, date, **extra):
        pid = f"{self.base[0]['id']}@{date}"
        return self.c.get("/api/play/reveal", params=dict({"date": date, "prompt_id": pid}, **extra))

    def _token(self, date, i, a):
        p = self._puzzle(date, None)["prompts"][i]
        r = self.c.post("/api/play/check", json={"date": date, "prompt_id": p["id"], "answer": p["answers"][a]["name"], "used": []})
        return r.json()["token"], p["answers"][a]["tier"]

    def test_yesterdays_answers_stay_shut_while_a_challenge_can_still_be_played(self):
        r = self._sheet(_day(1))
        self.assertEqual(r.status_code, 403)
        self.assertIn("unlock", r.json()["detail"])      # play.js shows the message when it says this
        for a in self.base[0]["answers"]:
            self.assertNotIn(a["name"], r.text)
        self.assertEqual(self._sheet(_day(1), device_id=DEVICE).status_code, 403)
        self.rows[(_day(1), ds.device_hash(DEVICE))] = {"date": _day(1), "yards": 100, "tiers": [6]}
        self.assertEqual(self._sheet(_day(1), device_id=DEVICE).status_code, 200)
        self.assertEqual(self._sheet(_day(2)).status_code, 200)

    def test_today_still_needs_the_account_not_just_a_device(self):
        self.rows[(_day(0), ds.device_hash(DEVICE))] = {"date": _day(0), "yards": 100, "tiers": [6]}
        self.assertEqual(self._sheet(_day(0), device_id=DEVICE).status_code, 403)

    def test_an_old_sheet_with_todays_question_is_shut_too(self):
        same = lambda date, cache: {"date": date, "prompts": self.base}
        with mock.patch.object(server.daily_drive, "get_puzzle", same):
            r = self.c.get("/api/play/reveal", params={"date": _day(5), "prompt_id": self.base[0]["id"]})
        self.assertEqual(r.status_code, 403)

    def test_link_carries_the_drive_and_no_answers(self):
        first, t1 = self._token(_day(0), 0, 0)
        second, t2 = self._token(_day(0), 1, 2)
        made = self.c.post("/api/play/challenge", json={"date": _day(0), "device_id": DEVICE, "tokens": [first, second]}).json()
        self.assertEqual(made["tiers"][:3], [t1, t2, 0])
        self.assertEqual(made["yards"], dd.TIERS[t1][1] + dd.TIERS[t2][1])
        got = self.c.get("/api/play/challenge", params={"c": made["code"]})
        self.assertEqual(got.json(), {"date": _day(0), "tiers": made["tiers"], "yards": made["yards"]})
        for text in (got.text, made["code"]):
            self.assertNotIn(self.base[0]["answers"][0]["name"], text)

    def test_a_saved_score_beats_whatever_the_page_sends(self):
        tiers = [1] * len(self.base)
        self.rows[(_day(0), ds.device_hash(DEVICE))] = {"date": _day(0), "yards": ds.yards_of(tiers), "tiers": tiers}
        token, _ = self._token(_day(0), 0, 0)
        made = self.c.post("/api/play/challenge", json={"date": _day(0), "device_id": DEVICE, "tokens": [token]}).json()
        self.assertEqual(made["tiers"], tiers)

    def test_bad_stale_and_forged_links(self):
        self.assertEqual(self.c.get("/api/play/challenge", params={"c": "nope"}).status_code, 400)
        old = ds.sign_challenge(_day(2), [6] * len(self.base))
        self.assertEqual(self.c.get("/api/play/challenge", params={"c": old}).status_code, 410)
        self.assertEqual(self.c.post("/api/play/challenge", json={"date": _day(2), "tokens": []}).status_code, 400)
        self.assertEqual(self.c.post("/api/play/challenge", json={"date": _day(0), "tokens": ["junk.tok"]}).status_code, 400)

    def test_link_preview_names_the_sender_safely(self):
        code = ds.sign_challenge(_day(0), [6] * len(self.base))
        page = self.c.get("/play", params={"c": code, "n": '"><script>x</script>'}).text
        self.assertIn('property="og:title"', page)
        self.assertNotIn("<script>x", page)
        self.assertIn("Alex challenged you", self.c.get("/play", params={"c": code, "n": "Alex"}).text)
        junk = self.c.get("/play", params={"c": "junk", "n": "Alex"}).text
        self.assertNotIn("challenged you", junk)                       # a bad code is the plain page...
        self.assertEqual(junk.count('property="og:title"'), 1)         # ...which still has one link-preview card (c2)
        self.assertIn('property="og:image"', junk)
        self.assertIn('name="twitter:card"', junk)
        self.assertEqual(self.c.get("/play", params={"c": code, "n": "Alex"}).text.count('property="og:title"'), 1)

    def test_page_loads_the_challenge_script_before_the_game(self):
        page = self.c.get("/play").text
        self.assertLess(page.index("/play-challenge.js"), page.index('"/play.js"'))
        js = self.c.get("/play-challenge.js")
        self.assertEqual(js.status_code, 200)
        self.assertNotIn("innerHTML", js.text)           # a sender's name is only ever set as text


if __name__ == "__main__":
    unittest.main()
