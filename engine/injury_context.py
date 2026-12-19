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

Whether the refined number REPLACES engine/injury_impact's multiplier is switched by engine/proj_context_params.json
("injury_refine", written by the tuner after its walk-forward backtest). When it is off the note is still returned
as information and the old multiplier stays in force. At most one of the two multipliers is ever applied.
"""
import json
import os

from . import injury_impact, proj_context

HERE = os.path.dirname(os.path.abspath(__file__))
FACTORS_PATH = os.path.join(HERE, "injury_context_factors.json")

SHRINK_K = 20.0        # games of evidence the parent cell counts as (fixed before the backtest, not tuned)
MAX_NOTE = 90         # the longest sentence the UI gets
LIVE_CLOSE = 0.05     # a live factor within 5 points of the refined history can share its sentence
STAT = "mean"          # which stored statistic the estimate and the note use ("mean" | "median")
NOTE_MIN_N = 25        # smallest cell the UI quotes
MIN_CELL_N = 8         # cells thinner than this are not stored
POS_WORD = {"QB": "QBs", "RB": "RBs", "WR": "WRs", "TE": "TEs"}
PRACTICE_WORD = {"full": "full in practice", "limited": "limited in practice", "dnp": "did not practice"}
RETURN_WORD = {"back1": "first game back", "back2": "second game back"}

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
    table = cells() if table is None else table
    stat = stat or STAT
    if status not in ("Questionable", "Doubtful") or position not in POS_WORD:
        return 0.0, None
    chain, quoted = [], None
    for key in chain_keys(position, status, injury_impact.normalize_body_part(body_part), practice, return_state):
        c = table.get(key)
        if not c:
            continue
        v = c.get(stat, c.get("median"))
        chain.append((c["n"], v))
        if c["n"] >= NOTE_MIN_N:
            quoted = {"key": key, "n": c["n"], "value": v}
    return shrink_down(chain), quoted


def multiplier(position, status, body_part, practice=None, return_state=None):
    """1 + shrunk percentage; 1.0 with nothing on file."""
    pct, _ = estimate(position, status, body_part, practice, return_state)
    return round(1.0 + pct, 4)


def _article(word):
    return "an" if word[:1].lower() in "aeiou" else "a"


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
        b = body.lower()
        what += f" with {_article(b)} {b}"
    extra = []
    if len(parts) > 3 and parts[3] in PRACTICE_WORD:
        extra.append(PRACTICE_WORD[parts[3]])
    if len(parts) > 4 and parts[4] in RETURN_WORD:
        extra.append(RETURN_WORD[parts[4]])
    if abs(pct) < 1.0:
        move = "scored about their projection"
    else:
        move = f"averaged {abs(round(pct))}% {'below' if pct < 0 else 'above'} projection"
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


def context(position, status, body_part, practice=None, return_state=None, applied=False):
    """The `injury_context` block for a projection row, or None when he is not Questionable/Doubtful or nothing
    on file backs a sentence.
    {"body_part", "practice", "return", "n", "pct", "pct_applied", "pct_live", "applied", "note"}
      pct          the refined history for his spot (information)
      pct_applied  what the projection used from it (None unless `applied`)
      pct_live     the cut the existing factor makes while the refined one is not applied (None otherwise)
    When a live factor is in use and its percentage is not close to `pct`, the note quotes the live one, so the
    sentence beside the number can never contradict the projection."""
    pct, quoted = estimate(position, status, body_part, practice, return_state)
    note = note_for(position, status, body_part, practice, return_state, quoted)
    if not note:
        return None
    live, live_n = (None, None) if applied else _live_pct(position, status, body_part)
    if live is not None and abs(live - quoted["value"]) > LIVE_CLOSE:
        word = POS_WORD.get(position, position)
        b = injury_impact.normalize_body_part(body_part).lower()
        note = (f"Projection cut {int(abs(live) * 100 + 0.5)}% for {word} playing {status} with {_article(b)} {b} "
                f"({live_n} games).") if live < 0 else (f"Projection up {int(live * 100 + 0.5)}% for {word} playing {status} "
                                                         f"with {_article(b)} {b} ({live_n} games).")
    return {"body_part": injury_impact.normalize_body_part(body_part), "practice": practice if practice in PRACTICE_WORD else None,
            "return": return_state if return_state in RETURN_WORD else None, "n": quoted["n"],
            "pct": round(quoted["value"], 3), "pct_applied": round(pct, 3) if applied else None,
            "pct_live": None if live is None else round(live, 3), "applied": bool(applied), "note": note}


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
    mine = set(int(w) for w in wk.loc[wk["player_id"] == player_id, "week"]) if "player_id" in wk.columns else set()
    if wks[-1] not in mine:   # includes a player with no games yet this season: he missed the previous one
        return "back1"
    if len(wks) >= 2 and wks[-2] not in mine:
        return "back2"
    return "through"
