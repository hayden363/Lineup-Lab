# Award model backtest

The Stats tab's award model replayed on 2022-2025 against the AP winners. 4 seasons x 7 awards = at most 28 results per checkpoint, so every figure below is a small sample: read it as a sanity check, not a precise accuracy rate.

Log score = average ln(probability given to the real winner), floored at 1%. A model with no information over 20 candidates scores about -3.0; always giving the winner 100% would score 0.

## Week 8 (midseason leader vs eventual winner)

```
ALL AWARDS  n=28  top1 14%  top3 21%  top5 36%  median rank 8  mean prob to winner 6.2%  log score -3.03

MVP         n= 4  top1 50%  top3 50%  top5 50%  median rank 11  mean prob to winner 5.6%  log score -3.40
OPOY        n= 4  top1 0%  top3 0%  top5 0%  median rank 8  mean prob to winner 5.0%  log score -3.00
DPOY        n= 4  top1 0%  top3 0%  top5 0%  median rank 10  mean prob to winner 3.9%  log score -3.37
OROY        n= 4  top1 25%  top3 25%  top5 50%  median rank 6  mean prob to winner 9.2%  log score -2.56
DROY        n= 4  top1 25%  top3 25%  top5 50%  median rank 6  mean prob to winner 7.6%  log score -2.75
CPOY        n= 4  top1 0%  top3 25%  top5 50%  median rank 6  mean prob to winner 7.0%  log score -2.99
COTY        n= 4  top1 0%  top3 25%  top5 50%  median rank 6  mean prob to winner 5.1%  log score -3.12
```

## Final regular-season week

```
ALL AWARDS  n=28  top1 11%  top3 46%  top5 61%  median rank 4  mean prob to winner 8.5%  log score -2.90

MVP         n= 4  top1 25%  top3 50%  top5 75%  median rank 4  mean prob to winner 10.4%  log score -2.50
OPOY        n= 4  top1 0%  top3 50%  top5 75%  median rank 4  mean prob to winner 8.0%  log score -2.56
DPOY        n= 4  top1 0%  top3 50%  top5 50%  median rank 13  mean prob to winner 4.4%  log score -3.52
OROY        n= 4  top1 0%  top3 25%  top5 50%  median rank 6  mean prob to winner 6.5%  log score -3.07
DROY        n= 4  top1 0%  top3 75%  top5 75%  median rank 3  mean prob to winner 7.7%  log score -2.74
CPOY        n= 4  top1 25%  top3 50%  top5 50%  median rank 6  mean prob to winner 13.8%  log score -2.82
COTY        n= 4  top1 25%  top3 25%  top5 50%  median rank 6  mean prob to winner 8.7%  log score -3.11
```

## Winner's rank, by season (final week)

| Award | 2022 | 2023 | 2024 | 2025 |
|---|---|---|---|---|
| MVP | #1 (22%) | #9 (4%) | #3 (11%) | #4 (5%) |
| OPOY | #7 (5%) | #4 (8%) | #3 (9%) | #3 (10%) |
| DPOY | #3 (10%) | #3 (8%) | #169 (0%) | #23 (0%) |
| OROY | #13 (1%) | #5 (6%) | #3 (15%) | #6 (4%) |
| DROY | #18 (2%) | #3 (13%) | #3 (7%) | #3 (9%) |
| CPOY | #8 (3%) | not found | #3 (12%) | #1 (40%) |
| COTY | #13 (1%) | #8 (2%) | #5 (7%) | #1 (25%) |

(Each cell: where the model ranked the real winner, and the share it gave them.)

## Does the assumed temperature fit? (final week, all awards)

The model's base temperature is currently 0.5 (assumed). Mean log score of the real winners at each setting:

```
base 0.2   -3.218
base 0.3   -3.030
base 0.4   -2.941
base 0.5   -2.903   <- current
base 0.6   -2.893   <- best
base 0.8   -2.899
base 1.0   -2.920
base 1.4   -2.964
```

With 28 results, a gap of a few hundredths between neighbouring settings is noise. Move the live value only if the best setting is clearly different from the current one, and say that the model is then calibrated on 4 seasons.

## What the first run (2026-10-30) showed

- **Good at rankings, weak at picking the single winner.** The real winner was in the model's top 3 in about half the cases and top 5 in about 60%, but was ranked first only about 1 time in 9. Treat the percentages as a ranking of contenders, not a prediction.
- **The assumed temperature (0.5) is fine.** The best setting is a hair away (0.6); the difference is noise at this sample size, so it was left alone.
- **Defense is the weak spot.** Myles Garrett's record 2025 season (23 sacks, far the best raw numbers) ranked #23 for DPOY: the Browns' 29% win rate counts against him (team success carries 25% of the score), his last three weeks were below his own season pace (momentum, 10%), and the +/-3 cap on each input stops the model from separating a historically dominant season from a merely excellent one. Patrick Surtain II (2024, a cornerback) ranked far down because the impact-point weights credit sacks and tackles, not coverage.
- **An eligibility rule excluded a real winner.** Joe Flacco (2023 Comeback) played too small a share of his team's games to qualify under the 60% games rule.
- **Candidate fixes, not applied:** drop or shrink the team-wins weight for DPOY/DROY, widen or remove the +/-3 cap, give cornerbacks credit for passes defended and interceptions, and relax the games rule for comeback candidates. Any change should be re-run through this script, and tuned lightly: 28 results is easy to overfit.

## Winners the model could not find

Excluded by an eligibility rule (games played, snap share, rookie list) or a name spelled differently in the data:

- 2023 CPOY: Joe Flacco
