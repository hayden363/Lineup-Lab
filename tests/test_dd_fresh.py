"""A new Daily Drive every day (owner 2026-11-29): seven lanes, no repeats, nothing too specific, this year's players count."""
import datetime as dt
import json
import os
import tempfile
import unittest
from collections import Counter
from unittest import mock

from engine import daily_drive as dd
from engine import daily_drive_classics as cl
from engine import daily_drive_history_pool as hp
from engine import daily_drive_history_snapshot as hs
from engine import data, db
from engine import dd_fresh as f


def _answers(n):
    return [{"id": f"a{i}", "name": f"Player {i} Last{i}", "tier": dd.tier_for_rank(i, n)} for i in range(n)]


def _season(n_each=1):
    out = []
    for j, key in enumerate(sorted(f.NOW)):
        out.append({"id": f"p:{key}:2026:w12:t{j}", "template": key, "kind": "fantasy", "text": f"Name a {key} {j} this season", "category": "x", "cat": key,
                    "answers": _answers(32), "group": key, "band": "medium", "pos_tag": ("QB", "RB", "WR", "TE", None)[j % 5], "shape": None})
    return out


def _run(days, start=dt.date(2026, 12, 1)):
    ix, classics, hist, out = f.history_index(), cl.classics_candidates("2026-12-01", banded=True), [], []
    for i in range(days):
        d = (start + dt.timedelta(days=i)).isoformat()
        day = f.pick(d, _season(), ix, classics, f.last_used(hist, d))
        hist.append((d, [{"template": p["template"], "scope": p.get("scope")} for p in day]))
        out.append((d, day))
    return out


class RotationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.days = _run(60)

    def test_every_day_is_one_question_from_each_lane(self):
        for d, day in self.days:
            self.assertEqual(Counter(p["lane"] for p in day), Counter({"now": 2, "opener": 1, "team": 1, "school": 1, "stars": 1, "stage": 1}), d)

    def test_the_first_question_is_the_warm_up(self):
        for d, day in self.days:
            self.assertEqual(day[0]["lane"], "opener", d)

    def test_no_question_comes_back_within_ten_days(self):
        seen = {}
        for i, (d, day) in enumerate(self.days):
            for p in day:
                if p["text"] in seen:
                    self.assertGreaterEqual(i - seen[p["text"]], 10, (d, p["text"]))
                seen[p["text"]] = i

    def test_no_idea_on_back_to_back_days_or_twice_in_one(self):
        before = set()
        for d, day in self.days:
            fams = [f.same_idea(p["template"]) for p in day]
            self.assertEqual(len(fams), len(set(fams)), d)
            self.assertFalse({x for x in fams if x in f.FAMILY.values()} & before, d)
            before = set(fams)

    def test_a_team_and_a_college_rest(self):
        for kind, need in (("team", f.TEAM_REST), ("college", f.SCHOOL_REST)):
            last = {}
            for i, (d, day) in enumerate(self.days):
                for p in day:
                    if f._scope_kind(p["template"]) == kind:
                        if p["scope"] in last:
                            self.assertGreater(i - last[p["scope"]], need - 1, (d, p["text"]))
                        last[p["scope"]] = i

    def test_playable_and_not_too_narrow(self):
        for d, day in self.days:
            for p in day:
                self.assertGreaterEqual(len(p["answers"]), f.MIN_ANSWERS, p["text"])
                self.assertTrue(dd.all_tiers(p["answers"]), p["text"])
            poses = Counter(p["pos_tag"] for p in day if p.get("pos_tag"))
            self.assertLessEqual(max(poses.values() or [0]), dd.MAX_PER_POS, d)

    def test_nothing_too_specific(self):
        for d, day in self.days:
            for p in day:
                for text in ("defender from", "offensive player from", "after round", "offensive lineman", "punter", "playoff sacks", "linebacker"):
                    self.assertNotIn(text, p["text"].lower(), d)

    def test_same_inputs_same_day_for_everyone(self):
        ix, classics = f.history_index(), cl.classics_candidates("2026-12-05", banded=True)
        a = f.pick("2026-12-05", _season(), ix, classics, {})
        b = f.pick("2026-12-05", list(reversed(_season())), list(reversed(ix)), list(reversed(classics)), {})
        self.assertEqual([p["id"] for p in a], [p["id"] for p in b])

    def test_still_seven_questions_without_season_data(self):
        self.assertEqual(len(f.pick("2027-04-01", [], f.history_index(), cl.classics_candidates("2027-04-01", banded=True), {})), 7)

    def test_a_dry_bank_never_repeats_yesterday(self):
        ix, classics = f.history_index(), cl.classics_candidates("2026-12-01", banded=True)
        hist = [(d, [{"template": r["template"], "scope": r["scope"]} for r in ix]) for d in ("2026-11-28",)]
        yesterday = f.pick("2026-11-30", _season(), ix, classics, f.last_used(hist, "2026-11-30"))
        hist.append(("2026-11-30", [{"template": p["template"], "scope": p.get("scope")} for p in yesterday]))
        today = f.pick("2026-12-01", _season(), ix, classics, f.last_used(hist, "2026-12-01"))
        self.assertEqual(len(today), 7)
        self.assertFalse({p["id"] for p in today} & {p["id"] for p in yesterday})


class ThisYearCountsTests(unittest.TestCase):
    def test_the_2026_draft_class_is_in(self):
        """Owner 2026-11-29: Keldric Faulk (Auburn, 2026 first round) was refused."""
        body = hs.load(hs.PATH_BANDED)
        for key, scope in (("h_dc_pb", "Auburn"), ("h_dc_def", "Auburn"), ("h_d_r1_recent", "")):
            p = hs._unpack(body["prompts"][key][scope][0], body["heads"])
            for typed in ("Keldric Faulk", "Faulk"):
                self.assertTrue(dd.check_answer(p["answers"], typed)["ok"], (key, typed))

    def test_bank_is_built_through_the_season_being_played(self):
        self.assertEqual(hs.load(hs.PATH_BANDED)["last"], 2026)
        self.assertIn("h_sb_qb_played", hs.load(hs.PATH_BANDED)["prompts"])          # the Super Bowl questions survived the rebuild

    def test_season_in_progress_is_never_cached(self):
        self.assertTrue(hp._in_progress(2026, dt.date(2026, 11, 29)))
        self.assertTrue(hp._in_progress(2026, dt.date(2027, 2, 14)))
        self.assertFalse(hp._in_progress(2026, dt.date(2027, 3, 1)))
        self.assertFalse(hp._in_progress(2025, dt.date(2026, 11, 29)))


class WiringTests(unittest.TestCase):
    def test_fresh_day_is_built_and_frozen(self):
        cands = _season()
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(dd, "live_candidates", lambda d: cands), \
             mock.patch.object(dd, "_past_store", None):
            got = dd.get_puzzle("2026-12-03", tmp, dd.live_candidates)
            self.assertEqual(len(got["prompts"]), 7)
            self.assertTrue(all(p.get("lane") for p in got["prompts"]))
            self.assertTrue(os.path.exists(dd._puzzle_path(tmp, "2026-12-03")))
            self.assertEqual(dd.get_puzzle("2026-12-03", tmp, dd.live_candidates), json.loads(json.dumps(got)))

    def test_rotation_reads_stored_days_in_one_query(self):
        seen = []
        with mock.patch.object(dd, "_past_store", lambda a, b: seen.append((a, b)) or [("2026-12-01", [{"template": "h_c_sacks", "scope": None}])]):
            got = dd.past_prompts("/nope", "2026-12-04", 60)
        self.assertEqual(seen, [("2026-10-05", "2026-12-04")])
        self.assertEqual(f.last_used(got, "2026-12-04")["t:h_c_sacks"], 3)

    def test_no_database_falls_back_to_the_disk(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(dd, "_past_store", lambda a, b: None):
            self.assertEqual(dd.past_prompts(tmp, "2026-12-04", 5), [])

    def test_a_failure_keeps_the_older_plan(self):
        with mock.patch.object(f, "pick", side_effect=RuntimeError("x")):
            self.assertEqual(dd.fresh_day("2026-12-04", "/nope", []), [])

    def test_days_before_the_start_are_untouched(self):
        self.assertEqual(f.FRESH_START, "2026-12-01")
        with mock.patch.object(dd, "fresh_day", side_effect=AssertionError("too early")), tempfile.TemporaryDirectory() as tmp:
            with mock.patch.object(dd, "live_candidates", lambda d: []):
                dd.get_puzzle("2026-11-30", tmp, dd.live_candidates)

    def test_store_query_exists(self):
        self.assertTrue(callable(db.drive_puzzle_prompts))


class ScheduleHostTests(unittest.TestCase):
    def test_next_host_is_tried(self):
        import pandas as pd
        calls = []

        def read(url, **kw):
            calls.append(url)
            if len(calls) == 1:
                raise OSError("404")
            return pd.DataFrame({"season": [2025, 2026], "week": [1, 1]})
        with mock.patch.object(data.pd, "read_csv", read):
            got = data.read_schedules([2026])
        self.assertEqual(list(got["season"]), [2026])
        self.assertEqual(len(calls), 2)
        self.assertNotIn("habitatring", "".join(data.SCHEDULE_URLS))


if __name__ == "__main__":
    unittest.main()
