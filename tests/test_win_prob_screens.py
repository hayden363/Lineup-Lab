"""Start/Sit's win bar and My Team's win probability are one calculation, before and during games."""
import json
import os
import shutil
import subprocess
import unittest

from engine import myteam_live, win_prob

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def screen(mine, opp, inputs, live=None):
    """static/ss-team.js's own number for a lineup, run under node."""
    code = (f'const S = require({json.dumps(os.path.join(ROOT, "static/ss-team.js"))});'
            f'const d = {json.dumps({"mine": mine, "opp": opp, "inputs": inputs, "live": live})};'
            'console.log(JSON.stringify(S.winProb(d.mine, d.opp, S.liveInputs(d.inputs, d.live))));')
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True, check=True)
    return json.loads(r.stdout)


def player(pid, pos, proj, **extra):
    return {"player_id": pid, "position": pos, "PROJ": proj, "is_starter": True, **extra}


@unittest.skipUnless(shutil.which("node"), "node not installed")
class SameCalculationTests(unittest.TestCase):
    MINE = [player("a", "QB", 18.0), player("b", "WR", 24.6, final=True), player("c", "RB", 9.0)]
    OPP = [player("d", "QB", 21.0), player("e", "WR", 14.0), player("f", "RB", 16.0)]

    def inputs(self):
        return win_prob.pregame_inputs({"players": self.MINE}, {"players": self.OPP})

    def test_matches_my_team_with_a_finished_player(self):
        server = win_prob.pregame_win_prob({"players": self.MINE}, {"players": self.OPP})
        self.assertAlmostEqual(screen(self.MINE, self.OPP, self.inputs()), server, places=5)

    def test_matches_my_team_while_games_are_live(self):
        def card(rid, players, teams):
            return {"roster_id": rid, "bench": [], "starters": [
                {"player_id": p["player_id"], "raw_id": p["player_id"], "position": p["position"], "team": t,
                 "proj": p["PROJ"], "settled": bool(p.get("final")), "on_bye": False} for p, t in zip(players, teams)]}

        base = {"week": 15, "live_week": 15, "platform": "sleeper",
                "my_team": card(1, self.MINE, ["DET", "GB", "SF"]), "opponent": card(2, self.OPP, ["DET", "KC", "SF"])}
        games = [{"week": 15, "state": "in", "period": 3, "display_clock": "4:00", "game_id": "1",
                  "home": {"abbr": "DET", "score": 20}, "away": {"abbr": "GB", "score": 3}}]
        live = myteam_live.compose(base, games, {"source": "sleeper", "by_roster": {1: {"a": 6.0}, 2: {"d": 19.0}}}, now=0)
        self.assertLess(live["win_prob"], win_prob.pregame_win_prob({"players": self.MINE}, {"players": self.OPP}))
        self.assertAlmostEqual(screen(self.MINE, self.OPP, self.inputs(), live), live["win_prob"], places=5)


if __name__ == "__main__":
    unittest.main()
