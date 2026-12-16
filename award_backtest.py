"""
AWARD BACKTEST
==============
Replays the Stats tab's award model on 2022-2025 and checks it against the AP winners
(engine/award_backtest.py has the winners list and sources). Two checkpoints per season:
Week 8 (is the midseason leader the eventual winner?) and the final regular-season week
(what the vote is actually based on).

Run:
    .venv/bin/python award_backtest.py                  # prints the report
    .venv/bin/python award_backtest.py --write          # also writes docs/AWARD_BACKTEST.md

Network + a few hundred MB while a season's play-by-play is loaded (dropped after each season).
Uses the same builders as the live page (engine.awards_engine.population_for).
"""
import argparse
import os
import sys
from collections import defaultdict

from engine import award_backtest as B
from engine import awards_engine as AW
from engine import data as data_layer
from engine import stats_data

MID_WEEK = 8
GRID = [0.2, 0.3, 0.4, 0.5, 0.6, 0.8, 1.0, 1.4]


def season_rows(season):
    """[(checkpoint, award, scored row)] for one season."""
    weekly = data_layer.load_weekly(season)
    sched = data_layer.load_schedule(season)
    reg = weekly[weekly["season_type"] == "REG"] if "season_type" in weekly.columns else weekly
    final = int(reg["week"].max())
    prior_weekly = stats_data._optional(data_layer.load_weekly, season - 1)
    prior_sched = stats_data._optional(data_layer.load_schedule, season - 1)
    prior_res = AW.team_results(prior_sched, 99) if prior_sched is not None else None
    master = stats_data._optional(stats_data.load_players_master)
    rookies = set(master.loc[master["rookie_season"] == season, "gsis_id"]) if master is not None else None
    pbp = stats_data.load_stats_pbp(season)
    try:
        net = stats_data._net_epa_by_week(pbp, [MID_WEEK, final])
    finally:
        stats_data.drop_stats_pbp(season)
    out = []
    for label, wk in (("week8", MID_WEEK), ("final", final)):
        res = AW.team_results(sched, wk)
        for code in AW.AWARDS:
            if code in ("OROY", "DROY") and rookies is None:
                continue
            pop = AW.population_for(code, weekly, wk, res, net[wk], rookies=rookies, prior_weekly=prior_weekly, prior_results=prior_res)
            row = B.score_award(pop, B.WINNERS[season][code], wk)
            row.update(season=season, award=code, checkpoint=label)
            out.append(row)
    return out


def fmt(s):
    return (f"n={s['n']:>2}  top1 {s['top1']:.0%}  top3 {s['top3']:.0%}  top5 {s['top5']:.0%}  median rank {s['median_rank']:.0f}  "
            f"mean prob to winner {s['mean_prob']:.1%}  log score {s['log_score']:+.2f}")


def report(rows):
    lines = ["# Award model backtest", "",
             "The Stats tab's award model replayed on 2022-2025 against the AP winners. 4 seasons x 7 awards = at most 28 results per checkpoint, "
             "so every figure below is a small sample: read it as a sanity check, not a precise accuracy rate.", "",
             "Log score = average ln(probability given to the real winner), floored at 1%. A model with no information over 20 candidates scores about -3.0; "
             "always giving the winner 100% would score 0.", ""]
    for label, title in (("week8", f"Week {MID_WEEK} (midseason leader vs eventual winner)"), ("final", "Final regular-season week")):
        sub = [r for r in rows if r["checkpoint"] == label]
        lines += [f"## {title}", "", "```", "ALL AWARDS  " + fmt(B.summarize(sub)), ""]
        by = defaultdict(list)
        for r in sub:
            by[r["award"]].append(r)
        for code in AW.AWARDS:
            if by[code]:
                lines.append(f"{code:<10}  " + fmt(B.summarize(by[code])))
        lines += ["```", ""]
    fin = [r for r in rows if r["checkpoint"] == "final"]
    lines += ["## Winner's rank, by season (final week)", "", "| Award | " + " | ".join(str(y) for y in sorted(B.WINNERS)) + " |", "|---|" + "---|" * len(B.WINNERS)]
    for code in AW.AWARDS:
        cells = []
        for y in sorted(B.WINNERS):
            r = next((x for x in fin if x["season"] == y and x["award"] == code), None)
            cells.append("n/a" if r is None else ("not found" if not r["found"] else f"#{r['rank']} ({r['prob']:.0%})"))
        lines.append(f"| {code} | " + " | ".join(cells) + " |")
    lines += ["", "(Each cell: where the model ranked the real winner, and the share it gave them.)", "",
              "## Does the assumed temperature fit? (final week, all awards)", "",
              f"The model's base temperature is currently {AW.BASE_TEMPERATURE} (assumed). Mean log score of the real winners at each setting:", "", "```"]
    sweep = B.temperature_sweep(fin, GRID)
    best = max(sweep, key=sweep.get) if sweep else None
    for b, v in sweep.items():
        lines.append(f"base {b:<4}  {v:+.3f}" + ("   <- best" if b == best else "") + ("   <- current" if b == AW.BASE_TEMPERATURE else ""))
    lines += ["```", "", "With 28 results, a gap of a few hundredths between neighbouring settings is noise. Move the live value only if the best setting is clearly different "
              "from the current one, and say that the model is then calibrated on 4 seasons.", ""]
    lines += ["## What the first run (2026-10-30) showed", "",
              "- **Good at rankings, weak at picking the single winner.** The real winner was in the model's top 3 in about half the cases and top 5 in about 60%, "
              "but was ranked first only about 1 time in 9. Treat the percentages as a ranking of contenders, not a prediction.",
              "- **The assumed temperature (0.5) is fine.** The best setting is a hair away (0.6); the difference is noise at this sample size, so it was left alone.",
              "- **Defense is the weak spot.** Myles Garrett's record 2025 season (23 sacks, far the best raw numbers) ranked #23 for DPOY: "
              "the Browns' 29% win rate counts against him (team success carries 25% of the score), his last three weeks were below his own season pace (momentum, 10%), "
              "and the +/-3 cap on each input stops the model from separating a historically dominant season from a merely excellent one. "
              "Patrick Surtain II (2024, a cornerback) ranked far down because the impact-point weights credit sacks and tackles, not coverage.",
              "- **An eligibility rule excluded a real winner.** Joe Flacco (2023 Comeback) played too small a share of his team's games to qualify under the 60% games rule.",
              "- **Candidate fixes, not applied:** drop or shrink the team-wins weight for DPOY/DROY, widen or remove the +/-3 cap, give cornerbacks credit for passes defended and interceptions, "
              "and relax the games rule for comeback candidates. Any change should be re-run through this script, and tuned lightly: 28 results is easy to overfit.", ""]
    miss = [r for r in fin if not r["found"]]
    if miss:
        lines += ["## Winners the model could not find", "", "Excluded by an eligibility rule (games played, snap share, rookie list) or a name spelled differently in the data:", ""]
        lines += [f"- {r['season']} {r['award']}: {B.WINNERS[r['season']][r['award']][0]}" for r in miss]
        lines.append("")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true", help="also write docs/AWARD_BACKTEST.md")
    ap.add_argument("--seasons", type=int, nargs="*", default=sorted(B.WINNERS))
    args = ap.parse_args()
    rows = []
    for season in args.seasons:
        print(f"[backtest] {season} ...", file=sys.stderr)
        rows += season_rows(season)
    text = report(rows)
    print(text)
    if args.write:
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "docs", "AWARD_BACKTEST.md")
        with open(path, "w") as fh:
            fh.write(text)
        print(f"[backtest] wrote {path}", file=sys.stderr)


if __name__ == "__main__":
    main()
