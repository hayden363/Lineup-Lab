"""
THE LAB'S CHOICE -- the lineup the lab would start, picked by win chance
=========================================================================
Start/Sit used to ask you to pick a lens (Balanced / Safe floor / High ceiling). This picks it for you.

The three lenses of engine/lineup_advisor.py each give one exact best lineup. The Lab's Choice scores every one of them
(and your current lineup) by the chance of beating THIS week's opponent and starts the winner:

  * the opponent is the shared My Team model (engine/win_prob.py): Normal(mu, var) from his starters' pregame numbers;
  * a lineup's own total is NOT collapsed to a mean: its real simulated outcomes (the trial-aligned samples Start/Sit
    already builds, correlation included) are each scored against that opponent, so a lineup with a fatter upside tail
    is worth more to an underdog and one with a higher floor is worth more to a favourite, because that is what the
    numbers say, not because a rule says so;
  * the highest-projected ("balanced") lineup keeps the job unless another lens beats it by GAIN_TO_DEVIATE.

The win probability SHOWN (before and after) is the plain shared My Team number, so it matches the other screens.

Toughest calls: for each starting slot, the closest bench alternative by expected points, with the chance the starter
outscores him in the simulated weeks. Pure: no network, no clock.
"""
import math

import numpy as np

from . import decision, lineup_advisor, win_prob
from .lineup import eligible

MODES = ("balanced", "safe", "upside")
GAIN_TO_DEVIATE = 0.01      # 1 point of win chance before leaving the highest-projected lineup
TOUGH_MARGIN = 5.0          # a call is "tough" when the best bench option is within this many points of the starter
TOUGH_LIMIT = 3


def _erf_vec(z):
    return np.array([math.erf(x) for x in np.asarray(z, dtype=float).ravel()]).reshape(np.shape(z))


def lineup_mu_var(ids, inputs, players):
    """(mu, var) of a lineup under the shared model: each starter's mean and variance from `inputs`
    ({player_id: {mean, var}}); a player the feed does not price falls back to his projection."""
    rows_mu = rows_var = 0.0
    for pid in ids:
        x = (inputs or {}).get(pid)
        if x is not None:
            rows_mu += float(x.get("mean") or 0.0)
            rows_var += float(x.get("var") or 0.0)
        else:
            p = players.get(pid) or {}
            proj = float(p.get("PROJ") or 0.0)
            mu, var = win_prob.team_mu_var([(proj, p.get("position"), proj)])
            rows_mu += mu
            rows_var += var
    return rows_mu, rows_var


def shared_win_prob(ids, inputs, players, opp):
    """The My Team number for this lineup, 0..1, or None without an opponent. `opp` = (mu, var)."""
    if opp is None:
        return None
    mu, var = lineup_mu_var(ids, inputs, players)
    return win_prob.win_probability(mu, var, opp[0], opp[1])


def sample_win_chance(ids, samples, players, plays, opp):
    """Chance this lineup beats the opponent, scoring each simulated week of the lineup against Normal(opp).
    None when there is no opponent or the samples do not line up."""
    if opp is None:
        return None
    arrays, const = [], 0.0
    for pid in ids:
        if not plays(pid):
            continue
        s = samples.get(pid)
        if s is not None:
            arrays.append(np.asarray(s, dtype=float))
        else:
            const += float((players.get(pid) or {}).get("PROJ") or 0.0)
    if arrays and len({a.shape for a in arrays}) != 1:
        return None
    total = (np.sum(arrays, axis=0) if arrays else np.zeros(1)) + const
    mu, var = opp
    if var <= 1e-12:
        return float(np.mean(total > mu))
    return float(np.mean(0.5 * (1.0 + _erf_vec((total - mu) / math.sqrt(2.0 * var)))))


def choose(candidates, chances, current_shared, shared_of):
    """Pick the lens. `candidates` {mode: advise() result}; `chances` {mode: win chance or None};
    `shared_of(mode)` the shared My Team win probability of that lens' lineup. Returns the mode."""
    if any(chances.get(m) is None for m in MODES):
        return "balanced"
    alt = max(("safe", "upside"), key=lambda m: chances[m])
    if chances[alt] >= chances["balanced"] + GAIN_TO_DEVIATE and (current_shared is None or shared_of(alt) >= current_shared):
        return alt
    return "balanced"


def why_line(mode, chances, favourite, has_opp, changed):
    """One plain sentence on why this lineup, from the numbers used to pick it."""
    if not has_opp:
        return "No opponent is set for this week, so the lab starts the highest-projected lineup."
    tag = "the favorite" if favourite else "the underdog"
    if mode == "safe":
        return f"You're {tag}, and a lineup with fewer dud risks beats this opponent in more of the simulated weeks."
    if mode == "upside":
        return f"You're {tag}, and a lineup with a bigger upside tail beats this opponent in more of the simulated weeks."
    if not changed:
        return f"You're {tag}, and your current lineup is already the one with the best chance."
    return f"You're {tag}, and the highest-projected lineup also gives you the best chance of winning."


def _sd(o):
    p10, p90 = (o or {}).get("p10"), (o or {}).get("p90")
    if p10 is None or p90 is None:
        return None
    return max(0.0, (float(p90) - float(p10)) / 2.563)


def outscore_prob(a, b, samples, players):
    """Chance `a` scores more than `b` this week: from the aligned simulated weeks when both have them, else from
    each one's 10th-90th range as a Normal."""
    sa, sb = samples.get(a), samples.get(b)
    if sa is not None and sb is not None and np.shape(sa) == np.shape(sb):
        sa, sb = np.asarray(sa, dtype=float), np.asarray(sb, dtype=float)
        return float(np.mean(sa > sb) + 0.5 * np.mean(sa == sb))
    pa, pb = players[a], players[b]
    da, db = _sd(pa.get("outcomes")), _sd(pb.get("outcomes"))
    if da is None or db is None:
        return None
    d = float(pa.get("PROJ") or 0.0) - float(pb.get("PROJ") or 0.0)
    v = da * da + db * db
    if v <= 1e-12:
        return 1.0 if d > 0 else (0.0 if d < 0 else 0.5)
    return win_prob.phi(d / math.sqrt(v))


def toughest_calls(slots, chosen, players, samples, plays, locked, limit=TOUGH_LIMIT):
    """The closest start/sit decisions in the chosen lineup: per slot, the starter against the best bench player who
    could take it (by expected points). Slots whose starter has kicked off, or has no game, are not decisions.
    Returns [{slot, starter, alt, margin, p_starter}] closest first."""
    in_lineup = {pid for pid in chosen if pid}
    bench = [pid for pid in players if pid not in in_lineup and plays(pid) and not locked(pid)]
    found = []
    for i, pid in enumerate(chosen):
        if not pid or not plays(pid) or locked(pid):
            continue
        mine = lineup_advisor._mean(players[pid])
        for alt in bench:
            if not eligible(slots[i], players[alt].get("position")) or lineup_advisor._mean(players[alt]) <= 0:
                continue
            margin = round(mine - lineup_advisor._mean(players[alt]), 1)
            if abs(margin) <= TOUGH_MARGIN:
                found.append({"slot": slots[i], "starter": pid, "alt": alt, "margin": margin,
                              "p_starter": outscore_prob(pid, alt, samples, players)})
    found.sort(key=lambda c: abs(c["margin"]))
    out, seen = [], set()
    for c in found:
        if c["starter"] in seen or c["alt"] in seen:
            continue
        seen.update((c["starter"], c["alt"]))
        out.append(c)
        if len(out) >= limit:
            break
    return out


def confidence_label(p_starter):
    """Words for how sure the lab is that the starter is the right side of the call."""
    if p_starter is None:
        return None
    pct = p_starter * 100
    if abs(pct - 50) < 5:
        return "Toss-up"
    return decision.confidence(max(pct, 100 - pct))
