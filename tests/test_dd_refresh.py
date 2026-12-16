"""The weekly rebuild script never swaps in a smaller or older set of facts."""
import unittest

from scripts import refresh_daily_drive as r


def body(last=2026, rows=100):
    return {"last": last, "prompts": {"q": {"": [{"rows": [[i] for i in range(rows)]}]}}}


class Guard(unittest.TestCase):
    def test_a_little_churn_and_growth_pass(self):
        self.assertEqual(r.problems(body(), body(rows=97)), [])
        self.assertEqual(r.problems(body(), body(rows=130)), [])

    def test_a_broken_source_is_refused(self):
        self.assertTrue(r.problems(body(), body(rows=40)))
        self.assertTrue(r.problems(body(), body(last=2025)))


if __name__ == "__main__":
    unittest.main()
