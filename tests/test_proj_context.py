"""Roster-aware past matchups (engine/proj_context.py) and refined Questionable factors (engine/injury_context.py)."""
import unittest
from unittest import mock

import pandas as pd

from engine import board, history, injury_context as IC, proj_context as PC

OPP, ME = "BUF", "MIA"


def tables(defense, qb=None, out=None):
    return PC.Tables(defense, qb or {}, out or {})


def shares(ids, each=0.9):
    return {i: each for i in ids}


def meet(season, week, pts, team=ME):
    return {"season": season, "week": week, "opponent": OPP, "points": pts, "team": team}


def other(season, week, pts):
    return {"season": season, "week": week, "opponent": "NYJ", "points": pts, "team": ME}


# this season (2026): BUF played weeks 1-3 with defenders d1..d11; past meeting 2025 wk 5 had d1..d11 too, 2024 wk 5 had x1..x11
D_NOW = [f"d{i}" for i in range(1, 12)]
D_OLD = [f"x{i}" for i in range(1, 12)]


def base_defense():
    d = {(2026, w, OPP): shares(D_NOW) for w in (1, 2, 3)}
    d[(2025, 5, OPP)] = shares(D_NOW)
    d[(2024, 5, OPP)] = shares(D_OLD)
    for w in (1, 2, 3):
        d[(2026, w, ME)] = shares(["m1"])
    return d


GAMES = [meet(2024, 5, 30.0), meet(2025, 5, 10.0), other(2024, 1, 15.0), other(2024, 2, 15.0), other(2025, 1, 15.0), other(2025, 2, 15.0)]


class SimilarityWeightTests(unittest.TestCase):
    def test_weight_math(self):
        self.assertEqual(PC.meeting_weight(1.0, True, True), 1.0)
        self.assertAlmostEqual(PC.meeting_weight(0.0, True, True), PC.SIM_FLOOR)
        self.assertAlmostEqual(PC.meeting_weight(1.0, False, None), PC.TEAM_CHANGED_W)
        self.assertAlmostEqual(PC.meeting_weight(1.0, True, False), PC.QB_CHANGED_W)
        self.assertEqual(PC.meeting_weight(None, None, None), 1.0)      # nothing known leaves today's weight
        self.assertGreater(PC.meeting_weight(0.9, True, True), PC.meeting_weight(0.3, True, True))

    def test_turned_over_defense_counts_for_little(self):
        ctx = PC.meetings_context(GAMES, OPP, ME, 2026, 4, tables(base_defense()))
        w = ctx["weights"]
        self.assertAlmostEqual(w[(2025, 5)], 1.0)                 # same eleven defenders still there
        self.assertAlmostEqual(w[(2024, 5)], PC.SIM_FLOOR)        # none of them are
        self.assertTrue(ctx["have_def"])

    def test_defenders_out_this_week_are_not_back(self):
        out = {(4, OPP): {"d1", "d2", "d3", "d4", "d5", "d6"}}
        ctx = PC.meetings_context(GAMES, OPP, ME, 2026, 4, tables(base_defense(), out=out))
        row = [r for r in ctx["rows"] if r["season"] == 2025][0]
        self.assertEqual((row["defenders_back"], row["defenders_total"]), (5, 11))
        self.assertLess(ctx["weights"][(2025, 5)], 0.7)
        self.assertAlmostEqual(ctx["out_share"], 6 / 11, places=3)

    def test_team_and_qb_change(self):
        games = [meet(2024, 5, 30.0, team="NE"), meet(2025, 5, 10.0)]
        qb = {(2025, 5, ME): "qA", (2026, 3, ME): "qB"}
        ctx = PC.meetings_context(games + [other(2024, 1, 15.0), other(2025, 1, 15.0)], OPP, ME, 2026, 4, tables(base_defense(), qb=qb))
        self.assertAlmostEqual(ctx["weights"][(2024, 5)], PC.SIM_FLOOR * PC.TEAM_CHANGED_W)
        self.assertAlmostEqual(ctx["weights"][(2025, 5)], PC.QB_CHANGED_W)
        payload = PC.context_payload(ctx, False, 1.0, 1.0)
        self.assertTrue(payload["qb_changed"])

    def test_weighted_factor_leans_on_similar_meeting(self):
        weights = {(2024, 5): 0.2, (2025, 5): 1.0}
        plain = history.h2h_factor(GAMES, OPP, 15.0, current=2026)
        roster, n_eff = PC.weighted_h2h(GAMES, OPP, 15.0, weights, current=2026)
        self.assertAlmostEqual(n_eff, 1.2)
        # the 30-point game is the old defense; the 10-point one is the same defense, so the weighted factor is lower
        self.assertLess(roster, plain)


class FallbackTests(unittest.TestCase):
    def test_all_weights_one_is_the_plain_factor(self):
        for pts in ((30.0, 10.0), (12.0, 13.0), (5.0, 6.0)):
            games = [meet(2024, 5, pts[0]), meet(2025, 5, pts[1]), other(2025, 1, 15.0)]
            self.assertEqual(PC.weighted_h2h(games, OPP, 15.0, {}, current=2026)[0],
                             history.h2h_factor(games, OPP, 15.0, current=2026))

    def test_no_roster_data_keeps_every_weight_at_one(self):
        ctx = PC.meetings_context(GAMES, OPP, ME, 2026, 4, tables({}))
        self.assertFalse(ctx["have_def"])
        self.assertEqual(set(ctx["weights"].values()), {1.0})
        plain = history.h2h_factor(GAMES, OPP, 15.0, current=2026)
        self.assertEqual(PC.weighted_h2h(GAMES, OPP, 15.0, ctx["weights"], current=2026)[0], plain)

    def test_one_current_game_is_not_a_read_on_the_defense(self):
        d = {(2026, 1, OPP): shares(D_NOW), (2025, 5, OPP): shares(D_NOW), (2024, 5, OPP): shares(D_OLD)}
        ctx = PC.meetings_context(GAMES, OPP, ME, 2026, 2, tables(d))
        self.assertFalse(ctx["have_def"])

    def test_switch_off_returns_plain_factor_and_still_explains(self):
        with mock.patch.object(PC, "runtime_tables", return_value=tables(base_defense())), \
                mock.patch.object(PC, "piece_on", return_value=False):
            factor, ctx = PC.h2h(GAMES, OPP, 15.0, ME, 2026, 4, {})
        self.assertEqual(factor, history.h2h_factor(GAMES, OPP, 15.0, current=2026))
        self.assertFalse(ctx["applied"])
        self.assertNotIn("not applied", ctx["note"])     # `applied` is the flag; the sentence stays short
        self.assertLessEqual(len(ctx["note"]), 90)
        self.assertTrue(ctx["note"].startswith(f"Faced {OPP} 2 times since"))
        for k in ("games", "weight", "defenders_back", "defenders_total", "qb_changed", "note"):
            self.assertIn(k, ctx)

    def test_switch_on_uses_roster_factor(self):
        with mock.patch.object(PC, "runtime_tables", return_value=tables(base_defense())), \
                mock.patch.object(PC, "piece_on", return_value=True):
            factor, ctx = PC.h2h(GAMES, OPP, 15.0, ME, 2026, 4, {})
        self.assertTrue(ctx["applied"])
        self.assertLess(factor, history.h2h_factor(GAMES, OPP, 15.0, current=2026))

    def test_broken_tables_fall_back_without_raising(self):
        with mock.patch.object(PC, "runtime_tables", side_effect=RuntimeError("no data")):
            factor, ctx = PC.h2h(GAMES, OPP, 15.0, ME, 2026, 4, {})
        self.assertEqual(factor, history.h2h_factor(GAMES, OPP, 15.0, current=2026))
        self.assertIsNone(ctx)

    def test_no_meetings_no_context(self):
        self.assertIsNone(PC.meetings_context([other(2025, 1, 9.0)], OPP, ME, 2026, 4, tables(base_defense())))


class NoLookAheadTests(unittest.TestCase):
    def test_games_at_or_after_the_week_are_ignored(self):
        base = PC.meetings_context(GAMES, OPP, ME, 2026, 4, tables(base_defense()))
        later = base_defense()
        later[(2026, 4, OPP)] = shares(D_OLD)        # the game being projected
        later[(2026, 5, OPP)] = shares(D_OLD)        # a game after it
        later[(2026, 6, OPP)] = shares(D_OLD)
        changed = PC.meetings_context(GAMES, OPP, ME, 2026, 4, tables(later))
        self.assertEqual(base["weights"], changed["weights"])

    def test_future_meetings_are_not_counted(self):
        games = GAMES + [meet(2026, 6, 40.0), meet(2026, 4, 40.0)]     # the game itself and one after it
        ctx = PC.meetings_context(games, OPP, ME, 2026, 4, tables(base_defense()))
        self.assertNotIn((2026, 6), ctx["weights"])
        self.assertNotIn((2026, 4), ctx["weights"])
        self.assertEqual(set(ctx["weights"]), {(2024, 5), (2025, 5)})

    def test_out_list_is_only_this_weeks(self):
        out = {(3, OPP): set(D_NOW), (5, OPP): set(D_NOW)}          # other weeks' reports must not leak in
        ctx = PC.meetings_context(GAMES, OPP, ME, 2026, 4, tables(base_defense(), out=out))
        self.assertAlmostEqual(ctx["weights"][(2025, 5)], 1.0)


class InjuryHierarchyTests(unittest.TestCase):
    TABLE = {
        "WR|Questionable": {"n": 600, "median": -0.05},
        "WR|Questionable|Hamstring": {"n": 200, "median": -0.20},
        "WR|Questionable|Hamstring|limited": {"n": 100, "median": -0.15},
        "WR|Questionable|Hamstring|limited|back1": {"n": 5, "median": -0.60},
    }

    def test_thin_cell_borrows_from_parent(self):
        pct, quoted = IC.estimate("WR", "Questionable", "Hamstring", "limited", "back1", table=self.TABLE)
        deep_only = -0.60
        parent, _ = IC.estimate("WR", "Questionable", "Hamstring", "limited", None, table=self.TABLE)
        self.assertGreater(pct, deep_only)                 # nowhere near the raw -60%
        self.assertLess(pct, parent)                       # but pulled down a little by the five games
        self.assertAlmostEqual(pct, (5 * -0.60 + IC.SHRINK_K * parent) / (5 + IC.SHRINK_K))
        self.assertEqual(quoted["key"], "WR|Questionable|Hamstring|limited")   # the deepest cell with enough games
        self.assertEqual(quoted["n"], 100)

    def test_big_cell_is_mostly_itself(self):
        pct, _ = IC.estimate("WR", "Questionable", "Hamstring", None, None, table=self.TABLE)
        self.assertAlmostEqual(pct, shrink(200, -0.20, shrink(600, -0.05, 0.0)))
        self.assertLess(abs(pct - -0.20), 0.05)

    def test_missing_levels_fall_back(self):
        pct, quoted = IC.estimate("WR", "Questionable", "Knee", "full", "through", table=self.TABLE)
        self.assertAlmostEqual(pct, shrink(600, -0.05, 0.0))
        self.assertEqual(quoted["key"], "WR|Questionable")
        self.assertEqual(IC.estimate("TE", "Questionable", "Knee", table=self.TABLE), (0.0, None))
        self.assertEqual(IC.estimate("WR", "Probable", "Knee", table=self.TABLE), (0.0, None))

    def test_no_body_part_stays_neutral_below_the_top(self):
        keys = IC.chain_keys("WR", "Questionable", None, "limited", "back1")
        self.assertEqual(keys, ["WR|Questionable"])

    def test_mean_is_used_not_the_median(self):
        table = {"WR|Questionable": {"n": 100, "median": -0.30, "mean": -0.04}}
        pct, quoted = IC.estimate("WR", "Questionable", None, table=table)
        self.assertAlmostEqual(pct, shrink(100, -0.04, 0.0))
        self.assertEqual(quoted["value"], -0.04)
        self.assertAlmostEqual(IC.estimate("WR", "Questionable", None, table=table, stat="median")[0], shrink(100, -0.30, 0.0))

    def test_note_is_plain_words_with_real_numbers(self):
        with mock.patch.object(IC, "_CELLS", self.TABLE), mock.patch.object(IC.injury_impact, "injury_adjustment_detail", return_value=None):
            ctx = IC.context("WR", "Questionable", "Hamstring", None, None, applied=False)
        self.assertEqual(ctx["n"], 200)
        self.assertEqual(ctx["pct"], -0.2)
        self.assertIn("WRs playing Questionable with a hamstring injury averaged 20% below projection (200 games).", ctx["note"])
        self.assertIsNone(ctx["pct_live"])
        self.assertFalse(ctx["applied"])
        self.assertIsNone(ctx["pct_applied"])
        with mock.patch.object(IC, "_CELLS", self.TABLE):
            self.assertIsNone(IC.context("WR", "Out", "Hamstring"))
            self.assertIsNone(IC.context("TE", "Questionable", "Knee"))      # no cell for it: nothing honest to say

    def test_note_never_pairs_the_applied_cut_with_another_groups_games(self):
        table = {"TE|Questionable": {"mean": -0.05, "median": -0.2, "n": 400},
                 "TE|Questionable|Illness": {"mean": -0.25, "median": -0.5, "n": 15},
                 "TE|Questionable|Knee": {"mean": 0.2, "median": 0.0, "n": 90}}
        with mock.patch.object(IC, "_CELLS", table):
            thin = IC.context("TE", "Questionable", "Illness", applied=True)
            up = IC.context("TE", "Questionable", "Knee", applied=True)
        cut = round(-thin["pct_applied"] * 100)
        self.assertNotEqual(cut, 5)
        self.assertEqual(thin["note"], f"Cut {cut}%: TEs playing Questionable averaged 5% below projection (400 games).")
        self.assertEqual(up["pct_applied"], 0.0)
        self.assertEqual(up["note"], "No cut: TEs playing Questionable with a knee injury averaged 20% above projection (90 games).")

    def test_note_never_contradicts_the_live_factor(self):
        live = {"multiplier": 0.7345, "real_sample_size": 150}
        with mock.patch.object(IC, "_CELLS", self.TABLE), mock.patch.object(IC.injury_impact, "injury_adjustment_detail", return_value=live):
            off = IC.context("WR", "Questionable", "Hamstring", None, None, applied=False)
            on = IC.context("WR", "Questionable", "Hamstring", None, None, applied=True)
        self.assertEqual(off["pct_live"], -0.265)
        self.assertIn("cut 27%", off["note"])
        self.assertNotIn("20%", off["note"])
        self.assertFalse(off["applied"])
        self.assertIsNone(on["pct_live"])                    # refined replaces it: nothing else is in use
        self.assertIn("averaged 20% below projection (200 games).", on["note"])   # the group's own average and games
        live_close = {"multiplier": 0.81, "real_sample_size": 150}
        with mock.patch.object(IC, "_CELLS", self.TABLE), mock.patch.object(IC.injury_impact, "injury_adjustment_detail", return_value=live_close):
            near = IC.context("WR", "Questionable", "Hamstring", None, None, applied=False)
        self.assertEqual(near["pct_live"], -0.19)
        self.assertIn("20% below projection", near["note"])  # within 5 points: same story

    def test_notes_stay_one_short_sentence(self):
        table = {"TE|Questionable|Hamstring|limited|back1": {"n": 250, "median": -0.2, "mean": -0.2}}
        with mock.patch.object(IC, "_CELLS", table), mock.patch.object(IC.injury_impact, "injury_adjustment_detail", return_value=None):
            ctx = IC.context("TE", "Questionable", "Hamstring", "limited", "back1")
        self.assertLessEqual(len(ctx["note"]), IC.MAX_NOTE)

    def test_return_state_waits_for_the_last_games_stats(self):
        sched = pd.DataFrame({"game_type": ["REG"] * 3, "week": [1, 2, 3], "home_team": [ME] * 3, "away_team": ["X"] * 3})
        wk = pd.DataFrame({"player_id": ["p", "other"], "week": [1, 2], "recent_team": [ME, "ZZZ"]})
        self.assertIsNone(IC.return_state_for(wk, sched, "p", ME, 3))        # his team's week 2 is not published yet
        wk.loc[2] = ["mate", 2, ME]
        self.assertEqual(IC.return_state_for(wk, sched, "p", ME, 3), "back1")

    def test_note_rounds_halves_up(self):
        for value, text in ((-0.105, "11% below"), (-0.125, "13% below"), (-0.104, "10% below")):
            q = {"key": "TE|Questionable", "n": 100, "value": value}
            self.assertIn(text, IC.note_for("TE", "Questionable", None, None, None, q))

    def test_out_list_is_reread_and_a_failed_build_is_retried(self):
        from engine import data
        wk = pd.DataFrame({"player_id": ["p"], "week": [3]})
        cw = pd.DataFrame({"gsis_id": ["g"], "pfr_id": ["f"]})
        none = pd.DataFrame({"week": [], "team": [], "gsis_id": [], "report_status": []})
        out = pd.DataFrame({"week": [4], "team": ["X"], "gsis_id": ["g"], "report_status": ["Out"]})
        clock = [1000.0]
        with mock.patch.object(PC, "_LIVE", {}), mock.patch.object(PC.time, "time", lambda: clock[0]), \
             mock.patch.object(PC, "build_game_tables", side_effect=[RuntimeError("no snaps"), ({}, {})]) as build, \
             mock.patch.object(data, "load_snap_counts"), mock.patch.object(data, "load_pfr_crosswalk", return_value=cw), \
             mock.patch.object(PC, "_in_background", lambda fn, *a: fn(*a)), \
             mock.patch.object(data, "load_injuries", side_effect=lambda s, force=False: out if force else none):
            PC.runtime_tables(2026, {"wk": wk})
            PC.runtime_tables(2026, {"wk": wk})
            self.assertEqual(build.call_count, 1)                # not hammered
            clock[0] += PC.RETRY_TTL + 1
            self.assertEqual(PC.runtime_tables(2026, {"wk": wk}).out_pfr, {})
            clock[0] += PC.OUT_TTL + 1
            self.assertEqual(PC.runtime_tables(2026, {"wk": wk}).out_pfr, {(4, "X"): {"f"}})
            self.assertEqual(build.call_count, 2)                # the game tables are not rebuilt for it

    def test_return_state(self):
        sched = pd.DataFrame({"game_type": ["REG"] * 4, "week": [1, 2, 3, 5], "home_team": [ME] * 4, "away_team": ["X"] * 4})
        wk = lambda weeks: pd.DataFrame({"player_id": ["p"] * len(weeks), "week": weeks})
        self.assertEqual(IC.return_state_for(wk([1, 2, 3]), sched, "p", ME, 5), "through")
        self.assertEqual(IC.return_state_for(wk([1, 2]), sched, "p", ME, 5), "back1")        # missed week 3, his last game
        self.assertEqual(IC.return_state_for(wk([1, 3]), sched, "p", ME, 5), "back2")        # played 3, missed 2
        self.assertEqual(IC.return_state_for(wk([1, 3]), sched, "p", ME, 6), "back1")        # missed week 5
        self.assertEqual(IC.return_state_for(wk([1, 2]), sched, "p", ME, 3), "through")
        self.assertEqual(IC.return_state_for(wk([3]), sched, "p", ME, 5), "back2")
        self.assertEqual(IC.return_state_for(wk([]), sched, "p", ME, 5), "back1")           # no games yet this season
        self.assertIsNone(IC.return_state_for(wk([1]), sched, "p", ME, 1))


def shrink(n, med, parent, k=IC.SHRINK_K):
    return (n * med + k * parent) / (n + k)


class NoDoubleCountTests(unittest.TestCase):
    """The refined number replaces the plain injury multiplier, and never stacks with the chance he plays."""

    def _board(self):
        return pd.DataFrame({"injury_status": ["Questionable", None], "injury_body_part": ["Hamstring", None],
                             "injury_report": [None, None], "recent_team": [ME, ME]}, index=["a", "b"])

    def test_refined_replaces_plain(self):
        b = self._board()
        plain = board._injury_multiplier_col(b, "WR")
        self.assertNotEqual(plain["a"], 1.0)           # the shipped table has a WR Hamstring cell
        sched = pd.DataFrame({"game_type": ["REG"], "week": [5], "home_team": [ME], "away_team": ["X"], "home_score": [None]})
        bundle = {"schedule": sched, "wk": pd.DataFrame({"player_id": ["a"], "week": [4]})}
        with mock.patch.object(PC, "piece_on", return_value=True), \
                mock.patch.object(IC, "_CELLS", InjuryHierarchyTests.TABLE):
            refined = board._injury_multiplier_col(b, "WR", bundle)
        expected = round(1.0 + IC.estimate("WR", "Questionable", "Hamstring", None, "back1", table=InjuryHierarchyTests.TABLE)[0], 4)
        self.assertEqual(refined["a"], expected)       # one factor: not plain x refined
        self.assertNotAlmostEqual(refined["a"], plain["a"] * expected)
        self.assertEqual(refined["b"], 1.0)

    def test_off_leaves_the_plain_multiplier_alone(self):
        b = self._board()
        with mock.patch.object(PC, "piece_on", return_value=False):
            self.assertTrue(board._injury_multiplier_col(b, "WR", {"schedule": None, "wk": None}).equals(board._injury_multiplier_col(b, "WR")))

    def test_context_is_conditional_on_playing(self):
        # the explanation block carries no play-probability fields; the chance he plays is scaled elsewhere (play_prob)
        with mock.patch.object(IC, "_CELLS", InjuryHierarchyTests.TABLE):
            ctx = IC.context("WR", "Questionable", "Hamstring")
        self.assertFalse({"p_play", "play_prob"} & set(ctx))


if __name__ == "__main__":
    unittest.main()
