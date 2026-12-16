"""
AWARD BACKTEST (pure scoring logic; the network side lives in award_backtest.py at the repo root)
=================================================================================================
Replays the Stats tab's award model on past seasons and asks: where did the model rank the player
who actually won, and what share did it give them?

Winners below are the AP awards announced at NFL Honors, checked against NFL.com / footballdb /
news coverage on 2026-10-30 (2023 OPOY and 2024 COTY corrected from memory: McCaffrey and
O'Connell). 2025 entries other than MVP, OPOY and COTY rest on one news source each.
Several names carry an alias because nflverse spells some players differently.
"""
import math
import re

import numpy as np

from engine import awards_engine as AW

WINNERS = {
    2022: {"MVP": ["Patrick Mahomes"], "OPOY": ["Justin Jefferson"], "DPOY": ["Nick Bosa"], "OROY": ["Garrett Wilson"],
           "DROY": ["Sauce Gardner", "Ahmad Gardner"], "CPOY": ["Geno Smith"], "COTY": ["Brian Daboll"]},
    2023: {"MVP": ["Lamar Jackson"], "OPOY": ["Christian McCaffrey"], "DPOY": ["Myles Garrett"], "OROY": ["C.J. Stroud"],
           "DROY": ["Will Anderson Jr."], "CPOY": ["Joe Flacco"], "COTY": ["Kevin Stefanski"]},
    2024: {"MVP": ["Josh Allen"], "OPOY": ["Saquon Barkley"], "DPOY": ["Patrick Surtain II", "Pat Surtain II"], "OROY": ["Jayden Daniels"],
           "DROY": ["Jared Verse"], "CPOY": ["Joe Burrow"], "COTY": ["Kevin O'Connell"]},
    2025: {"MVP": ["Matthew Stafford"], "OPOY": ["Jaxon Smith-Njigba"], "DPOY": ["Myles Garrett"], "OROY": ["Tetairoa McMillan"],
           "DROY": ["Carson Schwesinger"], "CPOY": ["Christian McCaffrey"], "COTY": ["Mike Vrabel"]},
}

LOG_FLOOR = 0.01      # a winner the model gave under 1% is scored as 1%, so one miss cannot dominate the average
_SUFFIX = {"jr", "sr", "ii", "iii", "iv"}


def norm_name(name):
    """'C.J. Stroud' -> 'cj stroud'; 'Patrick Surtain II' -> 'patrick surtain'."""
    s = re.sub(r"[.'’`]", "", str(name).lower())
    parts = [p for p in re.split(r"[^a-z0-9]+", s) if p and p not in _SUFFIX]
    return " ".join(parts)


def locate(pop, names):
    """Index label of the candidate matching any of `names`, or None."""
    wanted = {norm_name(n) for n in names}
    for idx, nm in pop["name"].items():
        if norm_name(nm) in wanted:
            return idx
    return None


def score_award(pop, names, week, base=AW.BASE_TEMPERATURE, pool_size=AW.POOL_SIZE):
    """How the model ranked the real winner. `scores`/`pos` are kept so other temperatures can be tried later."""
    ranked = pop.sort_values("score", ascending=False)
    ids = list(ranked.index)
    idx = locate(ranked, names)
    pool = ranked.head(pool_size)
    scores = [float(x) for x in pool["score"]]
    if idx is None:
        return {"found": False, "n": len(ranked), "week": week, "scores": scores, "pos": None, "rank": None,
                "prob": 0.0, "leader": _leader(pool), "leader_prob": _leader_prob(scores, week, base)}
    rank = ids.index(idx) + 1
    pos = rank - 1 if rank <= len(pool) else None
    probs = AW.win_probabilities(scores, week, base)
    return {"found": True, "n": len(ranked), "week": week, "scores": scores, "pos": pos, "rank": rank,
            "prob": float(probs[pos]) if pos is not None else 0.0, "leader": _leader(pool), "leader_prob": _leader_prob(scores, week, base)}


def _leader(pool):
    return str(pool["name"].iloc[0]) if len(pool) else None


def _leader_prob(scores, week, base):
    p = AW.win_probabilities(scores, week, base)
    return float(p[0]) if len(p) else 0.0


def prob_at(row, base):
    """The winner's probability if the base temperature had been `base`."""
    if row["pos"] is None or not row["scores"]:
        return 0.0
    return float(AW.win_probabilities(row["scores"], row["week"], base)[row["pos"]])


def log_score(prob):
    return math.log(max(prob, LOG_FLOOR))


def summarize(rows, base=AW.BASE_TEMPERATURE):
    """Aggregate a list of score_award rows. Not-found winners count as misses at the worst rank."""
    n = len(rows)
    if n == 0:
        return {"n": 0}
    ranks = [r["rank"] if r["rank"] is not None else r["n"] + 1 for r in rows]
    probs = [prob_at(r, base) for r in rows]
    return {
        "n": n,
        "not_found": sum(1 for r in rows if not r["found"]),
        "top1": sum(1 for k in ranks if k == 1) / n,
        "top3": sum(1 for k in ranks if k <= 3) / n,
        "top5": sum(1 for k in ranks if k <= 5) / n,
        "median_rank": float(np.median(ranks)),
        "mean_prob": float(np.mean(probs)),
        "log_score": float(np.mean([log_score(p) for p in probs])),
    }


def temperature_sweep(rows, grid):
    """Mean log score of the real winners for each base temperature (higher is better)."""
    return {float(b): float(np.mean([log_score(prob_at(r, b)) for r in rows])) for b in grid} if rows else {}
