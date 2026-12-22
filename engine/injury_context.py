"""
QUESTIONABLE PLAYERS, REFINED BY HOW OTHERS PLAYED IN THE SAME SPOT
===================================================================
engine/injury_impact.py answers "how do WRs listed Questionable with a hamstring score?" with one number per
position + body part + status. This adds what the injury report also says, and whether he is coming back:

  practice   his final practice status of the game week: full / limited / dnp (nflverse; live: ESPN's note wording)
  return     "back1" he missed his team's previous game, "back2" he played it but missed the one before,
             "through" neither (he has been playing)

Historical cells (scripts/proj_context_tuner.py, written to engine/injury_context_factors.json) hold, for every
player who was listed and PLAYED, the average of (actual points / his pre-game projection - 1) (sum of actual over
sum of projected, so one boom game counts as much as it does in a season), where the pre-game projection comes from the
walk-forward baseline (no look-ahead). The median is stored too but is NOT used: the projection is a mean and fantasy
scores are right-skewed (the median game is about 20% below the mean for every player, healthy or not), so a median
makes any group look like it plays "20% below projection". Cells nest:

    position|status
      position|status|body part
        position|status|body part|practice
          position|status|body part|practice|return

A cell is shrunk toward its parent by its own sample size, est = (n x cell + K x parent) / (n + K), starting from a
parent of 0 at the top, so a thin cell borrows from the bigger one above it instead of trusting a handful of games.
The sample size of the deepest cell with NOTE_MIN_N games is what the UI shows.

This is conditional on playing: it never replaces the chance he plays (engine/play_prob.py), which scales the
weekly projection separately. The two never multiply the same effect, because every historical observation here is a
game he actually played.

Whether the refined number REPLACES engine/injury_impact's multiplier is ONE flag, `injury_refine` in
engine/proj_context_params.json. Off: the note is information only and the old (median) multiplier stays in force.
On: the refined factor replaces it in the weekly and rest-of-season paths. At most one of the two is ever applied.

STATUS: ON, BY LEAD OVERRIDE (2026-12-18). The pre-registered gate said OFF: the mean-based cells did not beat "no
injury factor" on squared error (-0.54 [-1.43, +0.39]) and the MAE gain over the live factor was not significant
(-0.058 [-0.124, +0.008]). The lead turned it on anyway because projections are means, so a median cut is the wrong
statistic, and the cells beat the live factor on squared error (-1.47 [-2.45, -0.50], better in 8/10 seasons) with
less bias (+0.06 vs +0.15). Limits to keep in mind: those seasons (2016-2025) were reused to make this call, the MAE
difference is not significant, and it is not proven better than applying no injury factor at all. Switch it back by
setting pieces.injury_refine.on to false.

Applies to QUESTIONABLE only. Doubtful (only 3 test games) keeps today's behaviour: the old table's factor, if the
position + body part has one, and play_prob's x0.25. A factor never raises a projection: capped at 1.0.
Fallback when a player has no cell at all: the existing injury_impact_factors.json `mean_pct_change` (never its
median), else no adjustment. play_prob is separate and unchanged.
"""
import json
import math
import os

from . import injury_impact, proj_context

HERE = os.path.dirname(os.path.abspath(__file__))
FACTORS_PATH = os.path.join(HERE, "injury_context_factors.json")

SHRINK_K = 20.0        # games of evidence the parent cell counts as (fixed before the backtest, not tuned)
MAX_NOTE = 100        # the longest sentence the UI gets
LIVE_CLOSE = 0.05     # a live factor within 5 points of the refined history can share its sentence
STAT = "mean"          # which stored statistic the estimate and the note use ("mean" | "median")
NOTE_MIN_N = 25        # smallest cell the UI quotes
MIN_CELL_N = 8         # cells thinner than this are not stored
POS_WORD = {"QB": "QBs", "RB": "RBs", "WR": "WRs", "TE": "TEs"}
PRACTICE_WORD = {"full": "full in practice", "limited": "limited in practice", "dnp": "did not practice"}
RETURN_WORD = {"back1": "first game back", "back2": "second game back"}

APPLIED_CLOSE = 0.02   # the applied cut is named in the note when it is this far from the quoted average

_CELLS = None


def cells():
    global _CELLS
    if _CELLS is None:
        try:
            with open(FACTORS_PATH) as f:
                _CELLS = json.load(f).get("cells", {})
        except (OSError, ValueError):
            _CELLS = {}
    return _CELLS


def chain_keys(position, status, body_part, practice=None, return_state=None):
    """Cell keys from the top of the hierarchy down for this player."""
    keys = [f"{position}|{status}"]
    if not body_part:
        return keys
    keys.append(f"{keys[-1]}|{body_part}")
    if practice in PRACTICE_WORD:
        keys.append(f"{keys[-1]}|{practice}")
        if return_state in ("through", "back1", "back2"):
            keys.append(f"{keys[-1]}|{return_state}")
    return keys


def shrink_down(chain, k=SHRINK_K):
    """chain: [(n, median)] top to bottom (a missing cell is skipped). Returns the shrunk estimate, 0.0 for none."""
    est = 0.0
    for n, med in chain:
        est = (n * med + k * est) / (n + k)
    return est


def estimate(position, status, body_part, practice=None, return_state=None, table=None, stat=None):
    """(pct, quoted) for a Questionable/Doubtful player.

    pct     shrunk % change vs his pre-game projection used to adjust it (0.0 when nothing is known)
    quoted  {"key", "n", "value"} the deepest cell with NOTE_MIN_N+ games (its raw `value`, not shrunk), or None"""
    pct, quoted, _ = _estimate(position, status, body_part, practice, return_state, table, stat)
    return pct, quoted


def _estimate(position, status, body_part, practice, return_state, table, stat):
    """estimate() plus the sample size of the deepest cell used (None with no cell at all)."""
    table = cells() if table is None else table
    stat = stat or STAT
    if status not in ("Questionable", "Doubtful") or position not in POS_WORD:
        return 0.0, None, None
    chain, quoted = [], None
    for key in chain_keys(position, status, injury_impact.normalize_body_part(body_part), practice, return_state):
        c = table.get(key)
        if not c:
            continue
        v = c.get(stat, c.get("median"))
        chain.append((c["n"], v))
        if c["n"] >= NOTE_MIN_N:
            quoted = {"key": key, "n": c["n"], "value": v}
    return shrink_down(chain), quoted, (chain[-1][0] if chain else None)


def multiplier(position, status, body_part, practice=None, return_state=None):
    """1 + shrunk percentage; 1.0 with nothing on file."""
    pct, _ = estimate(position, status, body_part, practice, return_state)
    return round(1.0 + pct, 4)


def _article(word):
    return "an" if word[:1].lower() in "aeiou" else "a"


def _with_injury(body):
    """"a shoulder injury", "a concussion", "an illness"."""
    b = body.lower()
    return f"{_article(b)} {b}" if b in ("concussion", "illness") else f"{_article(b)} {b} injury"


def _whole(pct):
    """Size of a percentage as a whole number, halves up (Python's round() sends 10.5 to 10 and 11.5 to 12)."""
    return int(math.floor(abs(round(pct, 6)) + 0.5))


def note_for(position, status, body_part, practice, return_state, quoted):
    """Plain-words sentence for the quoted cell, or None."""
    if not quoted:
        return None
    parts = quoted["key"].split("|")
    body = parts[2] if len(parts) > 2 else None
    pct = quoted["value"] * 100.0
    word = POS_WORD.get(position, position)
    what = f"{word} playing {status}"
    if body:
        what += f" with {_with_injury(body)}"
    extra = []
    if len(parts) > 3 and parts[3] in PRACTICE_WORD:
        extra.append(PRACTICE_WORD[parts[3]])
    if len(parts) > 4 and parts[4] in RETURN_WORD:
        extra.append(RETURN_WORD[parts[4]])
    if abs(pct) < 1.0:
        move = "scored about their projection"
    else:
        move = f"averaged {_whole(pct)}% {'below' if pct < 0 else 'above'} projection"
    tail = f"{move} ({quoted['n']} games)."
    full = f"{what} ({', '.join(extra)}) {tail}" if extra else f"{what} {tail}"
    for cand in (full, f"{what} {tail}"):      # drop the practice/return detail before the sentence runs long
        if len(cand) <= MAX_NOTE:
            return cand
    return f"{what} {tail}"[:MAX_NOTE - 1].rstrip() + "."


def _live_pct(position, status, body_part):
    """(pct change, n) the factor already in the projection applies for this player, or (None, None)."""
    d = injury_impact.injury_adjustment_detail(position, status, body_part)
    if not d:
        return None, None
    return d["multiplier"] - 1.0, d["real_sample_size"]


def _file_mean(position, status, body_part):
    """(mean pct change, n) from the existing injury_impact_factors.json, the fallback when no cell covers him."""
    key = f"{position}|{injury_impact.normalize_body_part(body_part)}|{status}"
    e = injury_impact._FACTORS.get(key)
    if not e or e.get("mean_pct_change") is None:
        return None, None
    return e["mean_pct_change"], e["n"]


def applied_factor(position, status, body_part, practice=None, return_state=None):
    """What the projection applies when the `injury_refine` flag is on: (multiplier, n, source), or None.

    Questionable with a reported body part only (Doubtful and the rest keep the old table). source is "cells" (the
    refined hierarchy, shrunk) or "file_mean" (existing file's mean_pct_change when no cell covers him). The
    multiplier is capped at 1.0: a Questionable tag is never a boost."""
    if status != "Questionable" or not body_part or position not in POS_WORD:
        return None
    pct, quoted, deepest = _estimate(position, status, body_part, practice, return_state, None, None)
    if deepest is not None:
        return round(min(1.0, 1.0 + pct), 4), (quoted["n"] if quoted else deepest), "cells"
    m, n = _file_mean(position, status, body_part)
    if m is None:
        return None
    return round(min(1.0, 1.0 + m), 4), n, "file_mean"


def context(position, status, body_part, practice=None, return_state=None, applied=False):
    """The `injury_context` block for a projection row, or None when he is not Questionable/Doubtful or nothing
    on file backs a sentence.
    {"body_part", "practice", "return", "n", "pct", "pct_applied", "pct_live", "applied", "note"}
      applied      True when the refined factor is what the projection uses (flag on and he is Questionable)
      pct_applied  the percentage the projection applies (capped at 0, never a boost); None unless `applied`
      pct        the refined history for his spot; equals pct_applied's source, kept for information
      pct_live     the cut the old table makes while it is the one in use (None while the refined one is applied)
    The note gives the quoted group's real average and games, led by the cut applied when that differs; otherwise, when the old factor is in use and differs from the
    history by more than LIVE_CLOSE, it quotes the old factor, so the sentence can never contradict the projection."""
    applied = bool(applied) and status == "Questionable"
    pct, quoted = estimate(position, status, body_part, practice, return_state)
    got = applied_factor(position, status, body_part, practice, return_state) if applied else None
    if applied and got is None:
        applied = False
    if applied and got[2] == "file_mean":
        pct_app = got[0] - 1.0
        quoted = {"key": f"{position}|{status}|{injury_impact.normalize_body_part(body_part)}", "n": got[1], "value": pct_app}
        info_pct = pct_app
    else:
        pct_app = (got[0] - 1.0) if got else None
        info_pct = quoted["value"] if quoted else None
    if quoted is None:
        return None
    # The sentence always gives the quoted group's own average with its own game count. The cut the projection makes is
    # shrunk across several groups, so when the two differ it is named separately, never mixed into that average.
    note = note_for(position, status, body_part, practice, return_state, quoted)
    if not note:
        return None
    if applied:
        cut = _whole(pct_app * 100.0) if pct_app < 0 else 0
        if cut <= 0:
            note = f"No cut: {note}"
        elif abs(pct_app - quoted["value"]) >= APPLIED_CLOSE:
            note = f"Cut {cut}%: {note}"
    live, live_n = (None, None) if applied else _live_pct(position, status, body_part)
    if live is not None and abs(live - quoted["value"]) > LIVE_CLOSE:
        word = POS_WORD.get(position, position)
        b = _with_injury(injury_impact.normalize_body_part(body_part))
        note = (f"Projection cut {int(abs(live) * 100 + 0.5)}% for {word} playing {status} with {b} "
                f"({live_n} games).") if live < 0 else (f"Projection up {int(live * 100 + 0.5)}% for {word} playing {status} "
                                                         f"with {b} ({live_n} games).")
    return {"body_part": injury_impact.normalize_body_part(body_part), "practice": practice if practice in PRACTICE_WORD else None,
            "return": return_state if return_state in RETURN_WORD else None, "n": quoted["n"],
            "pct": round(info_pct, 3), "pct_applied": round(pct_app, 3) if applied else None,
            "pct_live": None if live is None else round(live, 3), "applied": applied, "note": note}


def refine_on():
    return proj_context.piece_on("injury_refine")


def return_state_for(wk, schedule, player_id, team, week):
    """"through" | "back1" | "back2" from this season's weekly rows and the schedule, or None when unknown
    (week 1-2, no schedule). back1: he has no stat row for his team's previous game; back2: he has one for the
    previous game but not for the one before. Same rule the tuner used to build the cells."""
    if wk is None or schedule is None or not team or week is None or int(week) < 2:
        return None
    s = schedule[schedule["game_type"] == "REG"] if "game_type" in schedule.columns else schedule
    wks = sorted(int(w) for w in s[((s["home_team"] == team) | (s["away_team"] == team)) & (s["week"] < int(week))]["week"])
    if not wks:
        return None
    # The schedule has a score a day or two before the stats are published. Until his team's last game is in the stats,
    # nobody on it has a row for it, and that must not read as "he missed it".
    if "recent_team" in wk.columns and not ((wk["recent_team"] == team) & (wk["week"] == wks[-1])).any():
        return None
    mine = set(int(w) for w in wk.loc[wk["player_id"] == player_id, "week"]) if "player_id" in wk.columns else set()
    if wks[-1] not in mine:   # includes a player with no games yet this season: he missed the previous one
        return "back1"
    if len(wks) >= 2 and wks[-2] not in mine:
        return "back2"
    return "through"
