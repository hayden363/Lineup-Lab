"""
THE DAILY DRIVE — a daily football trivia game built on real nflverse data
===========================================================================
Seven prompts a day ("Name a WR with 700+ receiving yards this season"). Every prompt's answer set is COMPUTED from
nflverse tables the app already downloads, never typed in, so each accepted answer is correct by construction.

Pieces, all pure functions except the two `live_*` / `get_puzzle` helpers at the bottom:
  * prompt builders  — turn a DataFrame into {prompt, answer set}
  * rarity tiers     — rank an answer set by popularity, cut by percentile into 6 tiers
  * daily puzzle     — deterministic (seeded by the date) pick of 7 prompts: from MIX_START, 2 this-season + 5 NFL history
  * answer matching  — full name / "F. Last" / last name, typo tolerance that depends on the tier
"""

import datetime as dt
import hashlib
import json
import os
import random
import re
import unicodedata

import numpy as np
import pandas as pd

from engine.daily_drive_nicknames import NICKNAMES

MIN_ANSWERS = 12          # a prompt is used only if at least this many answers exist
N_FANTASY, N_HISTORY = 2, 5     # owner 2026-11-16: 2 this-season/this-week prompts + 5 NFL history prompts a day
MIX_START = "2026-11-17"        # days before this keep the all-season mix they were built with
HISTORY_ENABLED = False         # the OLD history/draft templates below (superseded by the history pool + classics)
MAX_PER_CAT = 1                 # one prompt per pool category per day (14 categories, 7 prompts) so a day is varied
POOL_START = "2026-11-17"       # owner approved the 100-prompt pool 2026-11-16; from the next day on (today's game stays as is)
PUZZLE_VERSION = 2              # bump when the cached puzzle shape changes: older cached days are regenerated
TARGET_MIN, TARGET_MAX = 15, 50  # the answer count a threshold rung should land in (the hard floor stays MIN_ANSWERS)

# ---- VARIETY DAYS (owner 2026-11-17): from VARIETY_START a day runs easy -> hard. Questions 1-3 are warm-ups anyone can
# answer (big answer sets, still with obscure Highlight Reel TD answers at the bottom), 4-5 medium, 6-7 deep cuts.
# Every question has at least FLOOR answers and at least one answer in EVERY tier. Days before VARIETY_START keep the
# original picker (pick_day_legacy) so a deploy never rewrites a day that is already being played.
VARIETY_START = "2026-11-18"
FLOOR = 10
# band -> (fewest answers, most answers, the count a rung should land nearest)
BANDS = {"easy": (60, 500, 120), "medium": (25, 59, 35), "hard": (FLOOR, 24, 15)}
BAND_ORDER = ("easy", "medium", "hard")
WARMUP_EASY_MIN = 30      # a template flagged warmup (QB starters, Super Bowl QBs, ...) is easy from 30 answers up
# the day, slot by slot: (band, kind). 2 this-season + 5 history, as before.
DAY_PLAN = (("easy", "fantasy"), ("easy", "history"), ("easy", "history"),
            ("medium", "fantasy"), ("medium", "history"),
            ("hard", "history"), ("hard", "history"))
# ---- A LITTLE EASIER (owner 2026-11-22): from EASIER_START a day is 4 easy, 2 medium, 1 hard, and no question has fewer
# than EASIER_MIN_ANSWERS answers. Earlier days keep DAY_PLAN, so a deploy never reshapes a day people already played.
EASIER_START = "2026-11-23"
EASIER_MIN_ANSWERS = 15
DAY_PLAN_EASIER = (("easy", "fantasy"), ("easy", "history"), ("easy", "history"), ("easy", "history"),
                   ("medium", "fantasy"), ("medium", "history"),
                   ("hard", "history"))
MAX_PER_POS = 2           # no position more than twice in a day
MAX_PER_SHAPE = 1         # at most one single-game question and one season-total question a day
# history cats that are not a stat line (draft, teams, Super Bowls, awards, records): at least one a day
BREADTH_CATS = {"NFL Draft", "Draft: colleges", "Draft: teams", "Draft careers", "Draft pedigree", "Team history",
                "Super Bowls", "Super Bowl", "NFL awards", "Hall of Fame", "Stadiums & teams", "NFL franchises", "Career records"}


def day_counts(date_str=None):
    """(fantasy, history) prompts in a day: 2 + 5 from MIX_START on, all fantasy before it."""
    if date_str and date_str >= MIX_START:
        return (N_FANTASY, N_HISTORY)
    return (N_FANTASY + N_HISTORY, 0)


def day_size():
    return N_FANTASY + N_HISTORY

# tier -> (play name, yards, share emoji). Rarer = harder to think of = more yards. Tiers are football plays, from the
# smallest gain to the biggest. Owner's tier colors (2026-11-16), lowest to highest: grey, light blue, red, purple,
# yellow, gold. Share emojis (owner 2026-11-17): one football picture per play, so a share row reads like a drive.
# A wrong answer or timeout is a Sack (0 yards, not a tier).
TIERS = {
    6: ("Highlight Reel TD", 100, "\U0001F3C8"),   # football
    5: ("Bomb", 85, "\U0001F4A3"),                 # bomb
    4: ("Chunk Play", 60, "\U0001F680"),           # rocket
    3: ("Chain Mover", 30, "\u26D3\uFE0F"),        # chains
    2: ("Quick Slant", 15, "\u26A1"),              # lightning
    1: ("Checkdown", 10, "\u2705"),                # check mark
}
# percentile of the popularity ranking (0 = most popular answer) at which each tier starts, from the
# easiest tier up: top 20% Checkdown, next 20% Quick Slant, next 20% Chain Mover, next 15% Chunk Play, next 15%
# Bomb, last 10% Highlight Reel TD.
_TIER_STARTS = [(0, 1), (20, 2), (40, 3), (60, 4), (75, 5), (90, 6)]


# ----------------------------------------------------------------------------------------------- names
_SUFFIXES = {"jr", "sr", "ii", "iii", "iv", "v"}


def norm_name(name):
    """'Kenneth Walker III' -> 'kenneth walker'; "Ja'Marr Chase" -> 'jamarr chase'; 'D.J. Moore' -> 'dj moore'."""
    if not isinstance(name, str):
        return ""
    s = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode().lower()
    s = re.sub(r"[.'`’]", "", s.replace("-", " "))
    s = re.sub(r"[^a-z0-9 ]", " ", s)
    return " ".join(t for t in s.split() if t not in _SUFFIXES)


def name_initials(name):
    """'Amon-Ra St. Brown' -> 'arsb'; 'Jaxon Smith-Njigba' -> 'jsn'; 'Odell Beckham Jr.' -> 'obj' (Jr keeps its J,
    other suffixes drop)."""
    if not isinstance(name, str):
        return ""
    s = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode().lower()
    s = re.sub(r"[.'`’]", "", s.replace("-", " "))
    toks = re.sub(r"[^a-z0-9 ]", " ", s).split()
    return "".join("j" if t == "jr" else t[0] for t in toks if t == "jr" or t not in _SUFFIXES)


# ----------------------------------------------------------------------------------------------- tiers
def tier_for_rank(rank, n):
    """Tier of the answer at popularity rank `rank` (0 = most popular) in a set of `n`."""
    pct = rank * 100.0 / n
    tier = 1
    for start, t in _TIER_STARTS:
        if pct >= start:
            tier = t
    return tier


def rank_and_tier(rows):
    """rows: [(answer_id, display_name, sort_key)] where a LOWER sort_key means a more popular answer.
    Returns [{id, name, tier}] most popular first, one answer per distinct normalized name (the more popular
    player keeps the name when two players share it)."""
    seen, ordered = set(), []
    for row in sorted(rows, key=lambda r: (r[2], r[1])):
        aid, name = row[0], row[1]
        n = norm_name(name)
        if not n or n in seen:
            continue
        seen.add(n)
        ordered.append((aid, name, row[3] if len(row) > 3 else {}))
    total = len(ordered)
    return [{"id": aid, "name": name, "tier": tier_for_rank(i, total), **extra} for i, (aid, name, extra) in enumerate(ordered)]


# ----------------------------------------------------------------------------------------------- fantasy prompts
# Every fantasy prompt is about the CURRENT season through the latest fully completed regular-season week.
#   per="season": the player's season total of `stat` is >= the threshold.
#   per="game":   the player's best single game of `stat` is >= the threshold.
# The threshold is NOT fixed: build_season_prompt walks the template's `ladder` (round numbers) from the top and uses
# the highest rung that still leaves at least TARGET_MIN answers, so the prompt keeps its difficulty as the season grows.
# stat "fpts" = nflverse fantasy_points_ppr (the app's default scoring); "tds" = rushing + receiving TDs.
_YDS = (300, 400, 500, 600, 700, 800, 1000, 1200, 1500)
FANTASY_TEMPLATES = [
    # season totals
    dict(key="wr_rec_yds", per="season", pos=("WR",), stat="receiving_yards", ladder=_YDS, label="rec yds",
         text="Name a WR with {t}+ receiving yards this season"),
    dict(key="te_rec_yds", per="season", pos=("TE",), stat="receiving_yards", ladder=(100, 150, 200, 250, 300, 400, 500, 600, 800), label="rec yds",
         text="Name a TE with {t}+ receiving yards this season"),
    dict(key="rb_rec_yds", group="rb_rec", per="season", pos=("RB",), stat="receiving_yards", ladder=(100, 150, 200, 250, 300, 400, 500, 600, 800), label="rec yds",
         text="Name a RB with {t}+ receiving yards this season"),
    dict(key="rb_rush_yds", per="season", pos=("RB",), stat="rushing_yards", ladder=(200, 300, 400, 500, 600, 700, 800, 1000, 1200, 1500), label="rush yds",
         text="Name a RB with {t}+ rushing yards this season"),
    dict(key="qb_pass_yds", per="season", pos=("QB",), stat="passing_yards", ladder=(1000, 1500, 2000, 2500, 3000, 3500, 4000, 4500), label="pass yds",
         text="Name a QB with {t}+ passing yards this season"),
    dict(key="qb_pass_td", per="season", pos=("QB",), stat="passing_tds", ladder=(5, 8, 10, 12, 15, 18, 20, 22, 25, 28, 30, 35), label="pass TD",
         text="Name a QB with {t}+ passing TDs this season"),
    dict(key="wr_rec", per="season", pos=("WR",), stat="receptions", ladder=(20, 30, 40, 50, 60, 70, 80, 90, 100), label="rec",
         text="Name a WR with {t}+ receptions this season"),
    dict(key="any_total_td", per="season", pos=("RB", "WR", "TE"), stat="tds", ladder=(3, 4, 5, 6, 8, 10, 12, 15), label="total TD",
         text="Name a player with {t}+ total TDs (rushing + receiving) this season"),
    dict(key="any_ppr", per="season", pos=("QB", "RB", "WR", "TE"), stat="fpts", ladder=(50, 75, 100, 125, 150, 175, 200, 250, 300), label="PPR pts",
         text="Name a player with {t}+ PPR points this season"),
    dict(key="rb_rush_td", per="season", pos=("RB",), stat="rushing_tds", ladder=(2, 3, 4, 5, 6, 8, 10, 12), label="rush TD",
         text="Name a RB with {t}+ rushing TDs this season"),
    dict(key="rec_td", group="rec_td", per="season", pos=("WR", "TE"), stat="receiving_tds", ladder=(2, 3, 4, 5, 6, 8, 10, 12), label="rec TD",
         text="Name a WR or TE with {t}+ receiving TDs this season"),
    # single-game feats
    dict(key="wr_game_rec", per="game", pos=("WR",), stat="receiving_yards", ladder=(100, 125, 150, 175, 200), label="rec yds in a game",
         text="Name a WR with a {t}+ yard receiving game this season"),
    dict(key="rb_game_rush", per="game", pos=("RB",), stat="rushing_yards", ladder=(80, 100, 125, 150, 175, 200), label="rush yds in a game",
         text="Name a RB with a {t}+ yard rushing game this season"),
    dict(key="qb_game_pass", per="game", pos=("QB",), stat="passing_yards", ladder=(250, 300, 350, 400, 450), label="pass yds in a game",
         text="Name a QB with a {t}+ yard passing game this season"),
    dict(key="any_game_ppr", per="game", pos=("QB", "RB", "WR", "TE"), stat="fpts", ladder=(20, 25, 30, 35, 40, 50), label="PPR pts in a game",
         text="Name a player with a {t}+ PPR point game this season"),
    dict(key="any_game_td", per="game", pos=("QB", "RB", "WR", "TE"), stat="tds", ladder=(2, 3, 4), label="TD in a game",
         text="Name a player with {t}+ rushing/receiving TDs in one game this season"),
    dict(key="te_game_rec", per="game", pos=("TE",), stat="receiving_yards", ladder=(50, 75, 100, 125, 150), label="rec yds in a game",
         text="Name a TE with a {t}+ yard receiving game this season"),
    # mixed
    dict(key="rb_catches", group="rb_rec", per="season", pos=("RB",), stat="receptions", ladder=(10, 15, 20, 30, 40, 50, 60, 70), label="rec",
         text="Name a RB with {t}+ catches this season"),
    dict(key="wr_rec_td", group="rec_td", per="season", pos=("WR",), stat="receiving_tds", ladder=(2, 3, 4, 5, 6, 8, 10), label="rec TD",
         text="Name a WR with {t}+ receiving TDs this season"),
    dict(key="qb_rush_yds", per="season", pos=("QB",), stat="rushing_yards", ladder=(50, 75, 100, 150, 200, 250, 300, 400), label="rush yds",
         text="Name a QB with {t}+ rushing yards this season"),
]


def _prep(wk):
    """Adds the derived columns the templates use: fpts (PPR) and tds (rushing + receiving TDs)."""
    out = wk
    if "fpts" not in out.columns:
        out = out.assign(fpts=out["fantasy_points_ppr"])
    if "tds" not in out.columns:
        out = out.assign(tds=out["rushing_tds"].fillna(0) + out["receiving_tds"].fillna(0))
    return out


def _num(v):
    v = float(v)
    return int(v) if v == int(v) else round(v, 1)


def _season_players(tpl, wk, through):
    """One row per player with the value that counts toward the template (season total, or best single game)."""
    wk = _prep(wk)
    rows = wk[wk["position"].isin(tpl["pos"]) & (wk["week"] <= through)].sort_values("week")
    g = rows.groupby("player_id")
    per = g.agg(name=("player_display_name", "last"), pos=("position", "last"), team=("recent_team", "last"),
                headshot=("headshot_url", "last") if "headshot_url" in rows.columns else ("player_id", lambda s: None),
                val=(tpl["stat"], "max" if tpl["per"] == "game" else "sum"), ppr=("fpts", "sum")).reset_index()
    return per


def _answers_at(per, threshold, ecr_rank, label, fame=None):
    """Tiered answers at `threshold`. With `fame` = (career_points, av_by_id), popularity is the same three-signal
    fame score the history prompts use (career PPR, career Approximate Value, current consensus rank), so a star
    who is hurt or ranked low right now (Lamar Jackson, Jalen Hurts) is still an obvious answer. Without it,
    popularity is the consensus rank alone (unlisted = least popular), tie-broken by season PPR."""
    from engine.consensus import match_key
    ecr_rank = ecr_rank or {}
    q = per[per["val"] >= threshold]
    rows = list(q.itertuples(index=False))
    if fame is not None and rows:
        career, av_by_id = fame
        score = fame_scores([float(career.get(r.player_id, 0.0)) for r in rows],
                            [(av_by_id or {}).get(r.player_id) for r in rows],
                            [ecr_rank.get(match_key(r.name, r.pos)) for r in rows])
        keys = [(-f, -float(r.ppr)) for f, r in zip(score, rows)]
    else:
        keys = [(ecr_rank.get(match_key(r.name, r.pos), 99999.0), -float(r.ppr)) for r in rows]
    keyed = []
    for r, k in zip(rows, keys):
        head = r.headshot if isinstance(r.headshot, str) and r.headshot else None
        extra = {"team": r.team if isinstance(r.team, str) else None, "position": r.pos, "headshot": head,
                 "stat": _num(r.val), "stat_label": label}
        keyed.append((r.player_id, r.name, k, extra))
    return rank_and_tier(keyed)


def has_hall_of_famer(answers):
    """Owner rule: every prompt needs at least one tier-6 (Hall of Famer) answer."""
    return any(a["tier"] == 6 for a in answers)


def pick_threshold(per, ladder, ecr_rank, label, fame=None):
    """Highest ladder rung whose answer set still has at least TARGET_MIN players (so the prompt is as hard as the
    data allows while staying playable). Falls back to the highest rung with at least MIN_ANSWERS. Returns
    (threshold, answers) or (None, [])."""
    fallback = (None, [])
    for t in sorted(ladder, reverse=True):
        ans = _answers_at(per, t, ecr_rank, label, fame)
        if not has_hall_of_famer(ans):                 # too small a set to reach the top tier: step down the ladder
            continue
        if len(ans) >= TARGET_MIN:
            return t, ans
        if fallback[0] is None and len(ans) >= MIN_ANSWERS:
            fallback = (t, ans)
    return fallback


def all_tiers(answers):
    """Owner rule (2026-11-17): every question has at least one answer in every tier, Checkdown to Highlight Reel TD."""
    return {a["tier"] for a in answers} >= set(TIERS)


def playable(answers):
    return len(answers) >= FLOOR and all_tiers(answers)


def band_range(band, warmup=False):
    lo, hi, target = BANDS[band]
    if band == "easy" and warmup:
        lo = WARMUP_EASY_MIN
    return lo, hi, target


def band_of_count(n, warmup=False):
    """The easiest band a set of `n` answers fits (hand-written banks have one fixed answer set)."""
    for b in BAND_ORDER:
        lo, hi, _ = band_range(b, warmup)
        if lo <= n <= hi:
            return b
    return None


def round_line(t):
    """A line a fan would say out loud (owner 2026-11-17, no "55+ yards", "64%"): small counts and halves under 10, then
    multiples of 5 under 30, of 10 under 100, of 50 under 1,000 and of 100 above."""
    a = abs(float(t))
    if a < 10:
        return (a * 2) == int(a * 2)
    if a < 30:
        return a % 5 == 0
    if a < 100:
        return a % 10 == 0
    if a < 1000:
        return a % 50 == 0
    return a % 100 == 0


def band_rungs(per, ladder, easy_lines=(), warmup=False, easy_target=None):
    """{band: [rung, ...]} the rungs whose raw answer count lands in each band, best first (nearest the band's target
    count, on a log scale). The EASY band only ever uses the template's hand-picked `easy_lines` (round, meaningful
    lines: a 1,000-yard season, a 100-yard game): a machine-picked low line ("100+ rushing yards", "a touchdown")
    is a list, not a question (owner, 2026-11-17). Medium and hard walk the template's own ladder."""
    import math
    vals = per["val"]
    out = {}
    for b in BAND_ORDER:
        lo, hi, target = band_range(b, warmup)
        if b == "easy" and easy_target:
            target = easy_target
        rungs = tuple(easy_lines) if b == "easy" else tuple(t for t in ladder if round_line(t))
        counts = {t: int((vals >= t).sum()) for t in rungs}
        ok = [t for t, n in counts.items() if lo <= n <= hi]
        out[b] = sorted(ok, key=lambda t: (abs(math.log(counts[t] / target)), -t))
    return out


def band_thresholds(per, ladder, ecr_rank, label, fame=None, easy_lines=(), warmup=False, easy_target=None):
    """{band: (threshold, answers)} - for each band the best rung whose tiered answer set is playable (FLOOR answers,
    every tier). A rung already used by an easier band is not reused."""
    out, used = {}, set()
    for b, rungs in band_rungs(per, ladder, easy_lines, warmup, easy_target).items():
        for t in rungs:
            if t in used:
                continue
            ans = _answers_at(per, t, ecr_rank, label, fame)
            if playable(ans):
                out[b] = (t, ans)
                used.add(t)
                break
    return out


def pos_tag(pos):
    """One position tag for the no-position-more-than-twice rule; None for mixed sets (any player, flex)."""
    if pos is None:
        return None
    if isinstance(pos, str):
        return pos if pos in ("QB", "RB", "WR", "TE", "K", "P") else ("DEF" if pos in ("DEF", "DB", "PASSRUSH", "BACK7") else None)
    pos = tuple(pos)
    return pos[0] if len(pos) == 1 else None


def build_season_prompt(tpl, wk, season, through, ecr_rank=None, fame=None):
    """One fantasy prompt about `season` through its latest finished regular-season week `through`. `wk` = that
    season's REG weekly rows. `ecr_rank` maps normalized-name|POS -> FantasyPros consensus rank; a player the
    experts don't list counts as the least popular (tie-break: season PPR points). Returns None when no ladder
    rung leaves MIN_ANSWERS answers."""
    per = _season_players(tpl, wk, through)
    t, answers = pick_threshold(per, tpl["ladder"], ecr_rank, tpl["label"], fame)
    if t is None:
        return None
    return {"id": f"f:{tpl['key']}:{season}:w{through}:t{t}", "template": tpl["key"], "kind": "fantasy",
            "text": tpl["text"].format(t=f"{t:,}"), "category": f"This season · through Week {through}", "answers": answers,
            "threshold": t, "group": tpl.get("group", tpl["key"])}


# ----------------------------------------------------------------------------------------------- history prompts
# Season-total templates: players with ANY finished season (1999+) at or above the line.
HISTORY_TEMPLATES = [
    dict(key="h_wr_1500", pos=("WR",), stat="receiving_yards", min=1500, text="Name a WR with 1,500+ receiving yards in a season since 1999"),
    dict(key="h_wr_1300", pos=("WR",), stat="receiving_yards", min=1300, text="Name a WR with 1,300+ receiving yards in a season since 1999"),
    dict(key="h_rb_1800", pos=("RB",), stat="rushing_yards", min=1800, text="Name a RB with 1,800+ rushing yards in a season since 1999"),
    dict(key="h_rb_1500", pos=("RB",), stat="rushing_yards", min=1500, text="Name a RB with 1,500+ rushing yards in a season since 1999"),
    dict(key="h_qb_4500", pos=("QB",), stat="passing_yards", min=4500, text="Name a QB with 4,500+ passing yards in a season since 1999"),
    dict(key="h_qb_35_td", pos=("QB",), stat="passing_tds", min=35, text="Name a QB who threw 35+ TD passes in a season since 1999"),
    dict(key="h_te_1000", pos=("TE",), stat="receiving_yards", min=1000, text="Name a TE with 1,000+ receiving yards in a season since 1999"),
    dict(key="h_rb_15_td", pos=("RB",), stat="rushing_tds", min=15, text="Name a RB with 15+ rushing TDs in a season since 1999"),
    dict(key="h_any_100_rec", pos=("RB", "WR", "TE"), stat="receptions", min=100, text="Name a player with 100+ catches in a season since 1999"),
    dict(key="h_wr_12_td", pos=("WR",), stat="receiving_tds", min=12, text="Name a WR with 12+ receiving TDs in a season since 1999"),
]
# Draft templates: (key, first draft year, round filter, positions or None, text)
DRAFT_TEMPLATES = [
    dict(key="d_first_overall", since=2000, rnd=None, pick=1, pos=None, text="Name a #1 overall NFL draft pick since 2000"),
    dict(key="d_qb_r1", since=2000, rnd=1, pick=None, pos=("QB",), text="Name a QB drafted in the first round since 2000"),
    dict(key="d_wr_r1", since=2005, rnd=1, pick=None, pos=("WR",), text="Name a WR drafted in the first round since 2005"),
    dict(key="d_rb_r1", since=2005, rnd=1, pick=None, pos=("RB",), text="Name a RB drafted in the first round since 2005"),
    dict(key="d_te_r1_2", since=2000, rnd=(1, 2), pick=None, pos=("TE",), text="Name a TE drafted in the first two rounds since 2000"),
]


def career_points(history, current_weekly=None):
    """{player_id: career PPR points} over the finished seasons, plus the in-progress season's weeks."""
    pts = history.groupby("player_id")["fantasy_points_ppr"].sum()
    if current_weekly is not None and len(current_weekly):
        pts = pts.add(current_weekly.groupby("player_id")["fantasy_points_ppr"].sum(), fill_value=0.0)
    return pts


# How famous a history answer is. One signal alone misleads: career PPR points (1999+ data only) make this
# year's star rookies and pre-1999 legends look obscure. So fame is the HIGHEST of three real signals, each on
# a 0-1 scale: career points percentile within the answer set, career Approximate Value percentile within the
# set (Pro Football Reference via nflverse draft data: whole careers, pre-1999 included, drafted players only),
# and today's FantasyPros consensus rank (rank 1 -> 1.0, rank ECR_FAME_SCALE or worse -> 0; current players).
ECR_FAME_SCALE = 300.0


def recognition_by_id(picks):
    """{gsis_id: name-recognition value} from the draft table, the fame signal defenders otherwise lack (they score no
    fantasy points and aren't in the consensus rankings). Career Approximate Value (car_av, else w_av: car_av is empty
    for recent drafts) + 4 per Pro Bowl + 8 per All-Pro + draft pedigree (a top pick is known before he plays:
    12 * e^(-pick/24), so #2 adds ~11, #30 ~3, #100 ~0). Owner 2026-12-16: rarity = how obscure the name is, not how
    big his stat line is (DJ Wonnum, 9 sacks, is a deep cut; T.J. Watt and Aidan Hutchinson are checkdowns)."""
    av = picks["car_av"].where(picks["car_av"].notna(), picks["w_av"]).fillna(0.0).astype(float)
    pb = picks["probowls"].fillna(0).astype(float)
    ap = picks["allpro"].fillna(0).astype(float)
    pedigree = 12.0 * np.exp(-picks["pick"].fillna(260).astype(float) / 24.0)
    val = av + 4.0 * pb + 8.0 * ap + pedigree
    return {g: float(v) for g, v in zip(picks["gsis_id"], val) if isinstance(g, str) and pd.notna(v)}


def _pct_desc(values):
    """Within-set position on a 0-1 scale: 0 = the smallest value, 1.0 = the biggest (ties share). A set of one gets 1.0."""
    s = pd.Series([float(v) for v in values], dtype=float)
    n = len(s)
    if n > 1 and s.max() == s.min():
        return [0.0] * n            # every value the same (e.g. defenders' fantasy points, all 0): no information, no fame
    return [1.0] * n if n <= 1 else list((s.rank(method="average") - 1) / (n - 1))


def fame_scores(career_vals, av_vals, ecr_ranks):
    """[fame 0-1] for parallel lists; av/ecr entries may be None (unknown counts as no fame from that signal)."""
    car = _pct_desc(career_vals)
    av_known = [v for v in av_vals if v is not None]
    av_pct = iter(_pct_desc(av_known)) if av_known else iter(())
    av = [next(av_pct) if v is not None else 0.0 for v in av_vals]
    ecr = [0.0 if r is None else max(0.0, 1.0 - min(float(r), ECR_FAME_SCALE) / ECR_FAME_SCALE) for r in ecr_ranks]
    return [max(c, a, e) for c, a, e in zip(car, av, ecr)]


def _famed_rows(ids, names, positions, career, av_by_id=None, ecr_rank=None):
    """rank_and_tier rows sorted by fame (most famous first), career points as the tie-break."""
    from engine.consensus import match_key
    av_by_id, ecr_rank = av_by_id or {}, ecr_rank or {}
    car = [float(career.get(i, 0.0)) for i in ids]
    fame = fame_scores(car, [av_by_id.get(i) for i in ids],
                       [ecr_rank.get(match_key(n, p)) for n, p in zip(names, positions)])
    return [(i, n, (-f, -c)) for i, n, f, c in zip(ids, names, fame, car)]


def build_history_prompt(tpl, history, career, av_by_id=None, ecr_rank=None):
    """Season-total prompt from the stacked season history; popularity = fame (see fame_scores)."""
    h = history[history["position"].isin(tpl["pos"]) & (history[tpl["stat"]] >= tpl["min"])]
    if h.empty:
        return None
    first = h.groupby("player_id", as_index=False).agg(name=("player_display_name", "first"), pos=("position", "first"))
    if len(first) < MIN_ANSWERS:
        return None
    rows = _famed_rows(list(first["player_id"]), list(first["name"]), list(first["pos"]), career, av_by_id, ecr_rank)
    answers = rank_and_tier(rows)
    if len(answers) < MIN_ANSWERS:
        return None
    return {"id": f"h:{tpl['key']}", "template": tpl["key"], "kind": "history", "text": tpl["text"],
            "category": "History · NFL seasons since 1999", "answers": answers}


def build_draft_prompt(tpl, picks, career, last_year, ecr_rank=None):
    """Draft-pick prompt; popularity = fame (career PPR, career Approximate Value, current consensus rank)."""
    p = picks[(picks["season"] >= tpl["since"]) & (picks["season"] <= last_year)]
    if tpl["rnd"] is not None:
        rounds = tpl["rnd"] if isinstance(tpl["rnd"], tuple) else (tpl["rnd"],)
        p = p[p["round"].isin(rounds)]
    if tpl["pick"] is not None:
        p = p[p["pick"] == tpl["pick"]]
    if tpl["pos"]:
        p = p[p["position"].isin(tpl["pos"])]
    p = p[p["pfr_player_name"].notna()]
    if len(p) < MIN_ANSWERS:
        return None
    ids, names, positions, av_by_id = [], [], [], {}
    for r in p.itertuples(index=False):
        gid = r.gsis_id if isinstance(r.gsis_id, str) else f"pfr:{r.pfr_player_id}"
        ids.append(gid); names.append(r.pfr_player_name); positions.append(r.position)
        av_by_id[gid] = float(r.car_av) if pd.notna(r.car_av) else 0.0
    answers = rank_and_tier(_famed_rows(ids, names, positions, career, av_by_id, ecr_rank))
    if len(answers) < MIN_ANSWERS:
        return None
    return {"id": f"d:{tpl['key']}", "template": tpl["key"], "kind": "history", "text": tpl["text"],
            "category": "History · NFL Draft", "answers": answers}


# ----------------------------------------------------------------------------------------------- daily puzzle
def _seed(date_str):
    return int(hashlib.sha256(f"daily-drive:{date_str}".encode()).hexdigest()[:12], 16)


def pick_day(date_str, candidates, avoid_templates=()):
    """The day's prompts: the easy -> hard plan from VARIETY_START, the original shuffled pick before it."""
    if date_str >= VARIETY_START and any(c.get("band") for c in candidates):
        return pick_day_banded(date_str, candidates, avoid_templates)
    return pick_day_legacy(date_str, candidates, avoid_templates)


def _shape(c):
    return c.get("shape")


def pick_day_banded(date_str, candidates, avoid_templates=()):
    """Seven prompts in DAY_PLAN order, easiest first (owner, 2026-11-17).

    Hard rules: every prompt playable (FLOOR answers, every tier), no template group twice, the same date always gives
    the same day. Variety rules, relaxed one at a time only when the pool cannot meet them: one prompt per category,
    no position more than MAX_PER_POS times, at most MAX_PER_SHAPE single-game and season-total questions, at least one
    breadth (draft / team / Super Bowl / awards) history question, none of yesterday's templates. A slot that still has
    nothing takes the nearest band of its kind, then the other kind. Inside a band the biggest answer set goes first."""
    rng = random.Random(_seed(date_str))
    avoid = set(avoid_templates)
    easier = date_str >= EASIER_START
    min_answers = EASIER_MIN_ANSWERS if easier else FLOOR
    pool = sorted((c for c in candidates if c.get("band") and playable(c["answers"]) and len(c["answers"]) >= min_answers),
                  key=lambda c: c["id"])
    rng.shuffle(pool)
    rested = lambda c: c["template"] in avoid or c.get("group", c["template"]) in avoid
    pool.sort(key=rested)                                    # fresh templates first; stable, so the shuffle still decides
    day, groups, cats, poses, shapes = [], set(), {}, {}, {}

    def fits(c, level):
        if c.get("group", c["template"]) in groups:
            return False
        if level >= 3:
            return True
        if easier and rested(c):             # a repeat from this week is the last rule to bend, after category and position
            return False
        if c.get("cat") and cats.get(c["cat"], 0) >= MAX_PER_CAT:
            return False
        if level >= 2:
            return True
        tag = c.get("pos_tag")
        if tag and poses.get(tag, 0) >= MAX_PER_POS:
            return False
        sh = _shape(c)
        if sh in ("game", "season") and shapes.get(sh, 0) >= MAX_PER_SHAPE:
            return False
        if level >= 1:
            return True
        return not rested(c)

    def take(c, slot_band):
        groups.add(c.get("group", c["template"]))
        if c.get("cat"):
            cats[c["cat"]] = cats.get(c["cat"], 0) + 1
        if c.get("pos_tag"):
            poses[c["pos_tag"]] = poses.get(c["pos_tag"], 0) + 1
        if _shape(c):
            shapes[_shape(c)] = shapes.get(_shape(c), 0) + 1
        day.append((BAND_ORDER.index(slot_band), c))

    def nearest(band):
        i = BAND_ORDER.index(band)
        return sorted(BAND_ORDER, key=lambda b: (abs(BAND_ORDER.index(b) - i), BAND_ORDER.index(b)))

    plan = list(DAY_PLAN_EASIER if easier else DAY_PLAN)
    breadth_slot = next(i for i, (b, k) in enumerate(plan) if b == "medium" and k == "history")
    for i, (band, kind) in enumerate(plan):
        got = None
        for k in (kind, "history" if kind == "fantasy" else "fantasy"):
            for b in nearest(band):
                for level in range(4):
                    opts = [c for c in pool if c["kind"] == k and c["band"] == b and fits(c, level)]
                    if i == breadth_slot and not any(c.get("cat") in BREADTH_CATS for _, c in day):
                        opts = [c for c in opts if c.get("cat") in BREADTH_CATS] or opts
                    if opts:
                        got = opts[0]
                        break
                if got:
                    break
            if got:
                break
        if got:
            take(got, got["band"])
    day.sort(key=lambda bc: (bc[0], -len(bc[1]["answers"])))
    return [c for _, c in day]


def pick_day_legacy(date_str, candidates, avoid_templates=()):
    """The same prompts for the same date, every time: day_counts() prompts per kind from `candidates` (prompt
    dicts), no template (or near-duplicate group) twice in a day, and none of `avoid_templates` (yesterday's) unless the pool runs dry.
    Returned in a seeded shuffled order."""
    rng = random.Random(_seed(date_str))
    avoid = set(avoid_templates)
    out = []
    used = set()                                          # template groups: near-duplicates (WR rec TDs vs WR/TE rec TDs) count as one
    per_cat = {}                                          # pool prompts carry a category: at most MAX_PER_CAT a day
    want = list(day_counts(date_str))
    if want[1]:                                           # history comes up short (no data): fantasy fills the gap
        n_hist = sum(1 for c in candidates if c["kind"] == "history")
        if n_hist < want[1]:
            want = [want[0] + want[1] - n_hist, n_hist]
    for kind, n in zip(("fantasy", "history"), want):
        if n <= 0:
            continue
        pool = sorted((c for c in candidates if c["kind"] == kind and len(c["answers"]) >= MIN_ANSWERS and has_hall_of_famer(c["answers"])), key=lambda c: c["id"])
        rng.shuffle(pool)
        pool.sort(key=lambda c: c["template"] in avoid)   # fresh templates first; stable, so the shuffle still decides
        took = 0
        for c in pool:
            grp = c.get("group", c["template"])
            if grp in used or (c.get("cat") and per_cat.get(c["cat"], 0) >= MAX_PER_CAT):
                continue
            used.add(grp)
            if c.get("cat"):
                per_cat[c["cat"]] = per_cat.get(c["cat"], 0) + 1
            out.append(c)
            took += 1
            if took == n:
                break
    rng.shuffle(out)
    return out


def public_view(prompt):
    """What the browser may see before the game ends: no answers and no answer count (a count would tell a
    cheater how deep the list goes)."""
    return {"id": prompt["id"], "text": prompt["text"], "category": prompt["category"]}


# ----------------------------------------------------------------------------------------------- matching
def levenshtein(a, b):
    if a == b:
        return 0
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def _hint_names(pool, cap=4):
    """Names a "which one?" prompt may offer: only the common answers (tiers 1-4), most common first, so a tap can
    never hand over a Bomb or Highlight Reel. A rare answer has to be typed in full."""
    return [a["name"] for a in sorted(pool, key=lambda a: a["tier"]) if a["tier"] <= 4][:cap]


def _which_one(pool):
    names = _hint_names(pool)
    return {"ok": False, "reason": "more than one answer fits - which one?" if names
            else "more than one answer fits - type the full name", "suggestions": names}


def check_answer(answers, typed, used=()):
    """Judge one typed answer against a prompt's answer set (`[{id, name, tier, aliases?}]`).

    Order: exact full name -> "F. Last" -> last name alone (only if it names exactly one answer; two or more is
    ambiguous and returns suggestions) -> typo within Levenshtein 2 (1 for names under 6 letters). A typo may
    auto-accept only tiers 1-4; All-Pro / Hall of Famer need an exact name or alias, otherwise the correction is
    offered as a suggestion. Each answer counts once (`used` = ids already accepted).

    Returns {"ok": True, "answer": {id, name, tier}} or {"ok": False, "reason": str, "suggestions": [names]}."""
    t = norm_name(typed)
    if not t:
        return {"ok": False, "reason": "type a player's name", "suggestions": []}
    used = set(used)
    by_full, by_last, by_initial, by_alias, by_surname = {}, {}, {}, {}, {}
    for a in answers:
        n = norm_name(a["name"])
        by_full[n] = a
        toks = n.split()
        by_last.setdefault(toks[-1], []).append(a)
        by_initial.setdefault(toks[0][0] + " " + toks[-1], []).append(a)
        for i in range(1, len(toks) - 1):   # multi-word surnames: "Smith-Njigba", "St. Brown" (after "Amon-Ra")
            by_surname.setdefault(" ".join(toks[i:]), []).append(a)
    for a in answers:       # optional "aliases" (a team's old city) + curated nicknames (CMC); an exact alias is an exact answer
        for al in list(a.get("aliases") or ()) + NICKNAMES.get(a["id"], []):
            k = norm_name(al)
            if k and k not in by_full and a not in by_alias.setdefault(k, []):
                by_alias[k].append(a)
    inits = {}              # auto initials (ARSB, JSN, OBJ): 3+ letters and unique within this question
    for a in answers:
        k = name_initials(a["name"])
        if len(k) >= 3:
            inits.setdefault(k, []).append(a)
    for k, pool in inits.items():
        if len(pool) == 1 and k not in by_full and k not in by_last and k not in by_alias:
            by_alias[k] = pool

    def hit(a):
        if a["id"] in used:
            return {"ok": False, "reason": "already used", "suggestions": []}
        return {"ok": True, "answer": a}

    if t in by_full:
        return hit(by_full[t])
    if t in by_alias:
        pool = by_alias[t]
        if len(pool) == 1:
            return hit(pool[0])
        return _which_one(pool)
    toks = t.split()
    for pool in ((by_initial.get(toks[0][0] + " " + toks[-1], []) if len(toks) >= 2 and len(toks[0]) == 1 else []),
                 (by_last.get(t, []) if len(toks) == 1 else by_surname.get(t, []))):
        if len(pool) == 1:
            return hit(pool[0])
        if len(pool) > 1:
            return _which_one(pool)
    # typo tolerance (against names; aliases count too, once per answer)
    limit = 1 if len(t) < 6 else 2
    keyed = dict(by_full)
    for k, pool in by_alias.items():
        if len(k) < 5:      # initials and short nicknames (JSN, CMC, AB) must be typed exactly
            continue
        for a in pool:
            keyed.setdefault(k, a)
    dist = {}
    multi = len(toks) >= 2
    for n, a in keyed.items():
        if multi and " " in n and n[0] != t[0]:   # a full-name typo keeps its first letter: "st brown" is not "aj brown"
            continue
        d = levenshtein(t, n)
        if a["id"] not in dist or d < dist[a["id"]][0]:
            dist[a["id"]] = (d, a)
    best = sorted(dist.values(), key=lambda x: x[0])
    near = [a for d, a in best if d <= limit]
    if len(near) == 1 or (near and best[0][0] < best[1][0]):
        a = near[0]
        if a["tier"] >= 5:
            return {"ok": False, "reason": "close, but check the spelling", "suggestions": [a["name"]]}
        return hit(a)
    if len(near) > 1:
        return _which_one(near)
    if len(toks) == 1 and len(t) >= 6:
        # a one-letter slip in a last name ("willams", "mahomse"): accepted only when it points at exactly one answer
        # AND that answer is common (tiers 1-4). A rare one stays "not in the answer bank" with no hint, so a typo
        # can't be used to fish the rare names out.
        close = {a["id"]: a for k, pool in by_last.items() if abs(len(k) - len(t)) <= 1 and levenshtein(t, k) <= 1
                 for a in pool}
        if len(close) == 1:
            a = next(iter(close.values()))
            if a["tier"] <= 4:
                return hit(a)
    return {"ok": False, "reason": "not in the answer bank", "suggestions": []}


SACKED_EMOJI = "\u274C"   # cross mark (owner 2026-11-17)
TIER_COLORS = {1: "#b3bccd", 2: "#6fd0ff", 3: "#ff4b55", 4: "#b866ff", 5: "#fff04d", 6: "#ffab1a"}  # same as play.css --t1..--t6


def tier_info(tier):
    name, yards, emoji = TIERS[tier]
    return {"tier": tier, "tier_name": name, "yards": yards, "emoji": emoji, "color": TIER_COLORS[tier]}


ANSWER_EXTRAS = ("team", "position", "headshot", "stat", "stat_label")


def answer_details(a):
    """The visual extras for one answer; every key is always present (None when the bank row has none)."""
    return {k: a.get(k) for k in ANSWER_EXTRAS}


def reveal_view(prompt):
    """Full tiered answer list (most popular first inside each tier), highest tier first. Only after the game.
    "answers" stays a list of names; "details" runs parallel to it with {name, team, position, headshot, stat, stat_label}."""
    tiers = []
    for t in sorted(TIERS, reverse=True):
        inside = [a for a in prompt["answers"] if a["tier"] == t]
        tiers.append({**tier_info(t), "answers": [a["name"] for a in inside], "details": [{"id": a["id"], "name": a["name"], **answer_details(a)} for a in inside]})
    return {"id": prompt["id"], "text": prompt["text"], "tiers": tiers}


DRIVE_START = "2026-11-16"   # The Daily Drive went live at /play on this date: Drive #1
SHARE_SRC = "dd-share"       # ?src= tag on every shared link (kept as users.signup_source on sign-up)


def drive_number(date_str):
    """The day's drive number, counting DRIVE_START as #1; None for a date before launch."""
    n = (dt.date.fromisoformat(date_str) - dt.date.fromisoformat(DRIVE_START)).days + 1
    return n if n >= 1 else None


def rarest_line(r):
    """'Rarest pick: 4% of players had it' from a rarity dict {n, players, pct}; small days use the raw count."""
    if not r or r.get("pct") is None or not r.get("players"):
        return ""
    if r["players"] < 10:
        return f"Rarest pick: {r['n']} of {r['players']} players had it"
    return f"Rarest pick: {r['pct']}% of players had it"


def share_text(date_str, tiers, base_url="https://lineup-lab-awdv.onrender.com", rarest=None):
    """Spoiler-free share card (static/play.js shareText builds the same text). `tiers` = per-prompt tier numbers,
    0 for Sacked; `rarest` = the rarity dict of the player's rarest pick, or None to leave that line out."""
    n = drive_number(date_str)
    d = dt.date.fromisoformat(date_str)
    head = f"The Daily Drive #{n}" if n else f"The Daily Drive · {d.strftime('%b')} {d.day}"
    yards = sum(TIERS[t][1] for t in tiers if t)
    squares = "".join(TIERS[t][2] if t else SACKED_EMOJI for t in tiers)
    lines = [f"{head} · {yards} yds", squares, rarest_line(rarest), f"{base_url.rstrip('/')}/play?src={SHARE_SRC}"]
    return "\n".join(x for x in lines if x)


# ----------------------------------------------------------------------------------------------- dates
ARCHIVE_DAYS = 60         # oldest past date the API will generate (stops arbitrary dates filling the disk)


def today_et(now=None):
    """Today's date in US Eastern: the Daily Drive's day rolls over at midnight there."""
    try:
        from zoneinfo import ZoneInfo
        tz = ZoneInfo("America/New_York")
    except Exception:                                    # no tz database: Eastern standard time, off by an hour in summer
        tz = dt.timezone(dt.timedelta(hours=-5))
    return (now or dt.datetime.now(dt.timezone.utc)).astimezone(tz).date()


# ----------------------------------------------------------------------------------------------- live data
def eligible_weeks(schedule, before_date):
    """Regular-season weeks whose every game finished (has a score) and was played before `before_date`."""
    s = schedule[schedule["game_type"] == "REG"] if "game_type" in schedule.columns else schedule
    s = s.assign(day=pd.to_datetime(s["gameday"]).dt.date)
    ok = []
    for week, g in s.groupby("week"):
        if g["home_score"].notna().all() and g["day"].max() < before_date:
            ok.append(int(week))
    return sorted(ok)


def live_candidates(date_str):
    """Every buildable prompt for `date_str`, from the app's real data (network-cached via engine.data)."""
    from engine import consensus, data
    d = dt.date.fromisoformat(date_str)
    season = data.resolve_season()
    wk = sched = weeks = None
    for s in (season, season - 1):                       # fall back to last season if this one has < 3 finished weeks
        try:
            sched = data.load_schedule(s)
            weeks = eligible_weeks(sched, d)
            if len(weeks) >= 3:
                wk, season = data.load_weekly(s), s
                break
        except Exception as e:
            print(f"[daily_drive] season {s} unavailable: {e}")
    cands = []
    ecr_rank = {k: v["ecr"] for k, v in consensus.overall_lookup().items()}
    if wk is not None:
        wk = wk[wk["season_type"] == "REG"] if "season_type" in wk.columns else wk
        through = weeks[-1]                                # latest fully completed regular-season week
        fame = None
        try:                                               # career signals for fame; consensus-only if they can't load
            history = data.load_season_history(season - 1)
            picks = data.load_draft_picks()
            av_by_id = recognition_by_id(picks)
            fame = (career_points(history, wk), av_by_id)
        except Exception as e:
            print(f"[daily_drive] career data unavailable, rarity from consensus only: {e}")
        built = None
        if date_str >= POOL_START:                         # the 100-prompt pool (engine/daily_drive_pool.py)
            try:
                from engine import daily_drive_pool
                try:
                    picks_tbl = data.load_draft_picks()
                except Exception:
                    picks_tbl = None                       # rookie/college prompts drop out; never guessed
                ctx = daily_drive_pool.build_context(wk, sched, season, through, picks_tbl)
                built = daily_drive_pool.pool_candidates(ctx, date_str, ecr_rank, fame, banded=date_str >= VARIETY_START)
            except Exception as e:
                print(f"[daily_drive] prompt pool failed, using the original templates: {type(e).__name__}: {e}")
                built = None
        if not built:
            built = [p for p in (build_season_prompt(tpl, wk, season, through, ecr_rank, fame) for tpl in FANTASY_TEMPLATES) if p]
        cands.extend(built)
    if date_str >= MIX_START:                              # the 5 history prompts: data-driven pool (precomputed) + classics
        try:
            from engine import daily_drive_history_snapshot, daily_drive_classics
            if date_str >= VARIETY_START:
                cands.extend(daily_drive_history_snapshot.banded_candidates(date_str))
            else:
                cands.extend(daily_drive_history_snapshot.snapshot_candidates(date_str))
            cands.extend(daily_drive_classics.classics_candidates(date_str, banded=date_str >= VARIETY_START))
        except Exception as e:                           # fewer history prompts; pick_day lets fantasy fill the day
            print(f"[daily_drive] history pools unavailable: {type(e).__name__}: {e}")
    if not HISTORY_ENABLED:
        return cands
    try:
        current = data.resolve_season()
        history = data.load_season_history(current - 1)    # finished seasons only
        cur = data.load_weekly(current)                    # the in-progress season still counts toward career points
        cur = cur[cur["season_type"] == "REG"] if "season_type" in cur.columns else cur
        career = career_points(history, cur)
        picks = data.load_draft_picks()
        av_by_id = recognition_by_id(picks)
        for tpl in HISTORY_TEMPLATES:
            p = build_history_prompt(tpl, history, career, av_by_id, ecr_rank)
            if p:
                cands.append(p)
        for tpl in DRAFT_TEMPLATES:
            p = build_draft_prompt(tpl, picks, career, d.year, ecr_rank)
            if p:
                cands.append(p)
    except Exception as e:                               # fewer history prompts rather than invented ones
        print(f"[daily_drive] history data unavailable: {e}")
    return cands


def _puzzle_path(cache_dir, date_str):
    return os.path.join(cache_dir, f"puzzle_{date_str}.json")


def _read_puzzle(path):
    try:
        with open(path, encoding="utf-8") as fh:
            puz = json.load(fh)
        return puz if puz.get("v") == PUZZLE_VERSION else None     # an older shape (pre season-prompts) is regenerated
    except Exception:
        return None


def yesterday_templates(cache_dir, date_str, candidates):
    """Templates used the day before `date_str`: from its cached puzzle, else what that day's deterministic pick
    would be from the same candidates. Feeds the no-same-template-on-consecutive-days rule."""
    prev = (dt.date.fromisoformat(date_str) - dt.timedelta(days=1)).isoformat()
    puz = _read_puzzle(_puzzle_path(cache_dir, prev))
    if puz:
        return {p["template"] for p in puz["prompts"]}
    return {p["template"] for p in pick_day(prev, candidates)}


COOLDOWN_DAYS = 6          # easy -> hard days: a template rests this many days (yesterday only, before VARIETY_START)
_puzzle_store = None       # date -> the day's frozen puzzle or None (the server's database); the disk cache resets on deploy


def set_puzzle_store(fn):
    """Where recent_templates looks up what really ran on a past day. fn(date_str) -> puzzle or None; must not raise."""
    global _puzzle_store
    _puzzle_store = fn


def recent_templates(cache_dir, date_str, candidates, days=COOLDOWN_DAYS):
    """Templates used in the `days` days before `date_str` (cached puzzles, else that day's deterministic pick from the
    same candidates). Feeds the rest-a-template-for-a-few-days rule of the easy -> hard days."""
    out = set()
    d = dt.date.fromisoformat(date_str)
    for i in range(1, days + 1):
        prev = (d - dt.timedelta(days=i)).isoformat()
        puz = (_puzzle_store(prev) if _puzzle_store else None) or _read_puzzle(_puzzle_path(cache_dir, prev))
        prompts = puz["prompts"] if puz else (pick_day(prev, candidates) if prev >= VARIETY_START else [])
        for p in prompts:                               # the group too: the same question asked two ways rests as one
            out |= {p["template"], p.get("group") or p["template"]}
    return out


def get_puzzle(date_str, cache_dir, candidates_fn=live_candidates):
    """The day's puzzle {v, date, prompts:[full prompt dicts]}, from the disk cache or generated and cached. The day
    is built from data through the latest completed week, so a new week flows in on its own (new ids)."""
    path = _puzzle_path(cache_dir, date_str)
    if os.path.exists(path):
        puz = _read_puzzle(path)
        if puz:
            return puz
    cands = candidates_fn(date_str)
    if date_str >= "2026-12-01" and candidates_fn is live_candidates:      # dd_fresh.FRESH_START: the seven-lane days
        prompts = fresh_day(date_str, cache_dir, cands)
        if len(prompts) == day_size():
            return _freeze(path, cache_dir, date_str, prompts)
        print(f"[daily_drive] fresh day came up short ({len(prompts)}), using the easy -> hard plan")
    avoid = recent_templates(cache_dir, date_str, cands) if date_str >= VARIETY_START else yesterday_templates(cache_dir, date_str, cands)
    prompts = pick_day(date_str, cands, avoid)
    return _freeze(path, cache_dir, date_str, prompts)


def _freeze(path, cache_dir, date_str, prompts):
    puzzle = {"v": PUZZLE_VERSION, "date": date_str, "prompts": prompts}
    if len(prompts) == day_size():                      # never freeze a short day: it may just be missing data
        os.makedirs(cache_dir, exist_ok=True)
        tmp = path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(puzzle, fh)
        os.replace(tmp, path)
    return puzzle


def fresh_day(date_str, cache_dir, cands):
    """The day's seven prompts from the lanes (engine/dd_fresh.py), avoiding what really ran."""
    from engine import daily_drive_classics, dd_fresh
    try:
        used = dd_fresh.last_used(past_prompts(cache_dir, date_str, dd_fresh.LOOKBACK), date_str)
        fantasy = [c for c in cands if c["kind"] == "fantasy"]
        return dd_fresh.pick(date_str, fantasy, dd_fresh.history_index(), daily_drive_classics.classics_candidates(date_str, banded=True), used)
    except Exception as e:                               # never no game: the caller falls back to the older plan
        print(f"[daily_drive] fresh day failed: {type(e).__name__}: {e}")
        return []


_past_store = None         # (since, before) -> [(date, [{template, scope}])] of the stored days, set by the server


def set_past_store(fn):
    global _past_store
    _past_store = fn


def past_prompts(cache_dir, date_str, days):
    """[(date, [{template, scope}])] of the days before `date_str` that really ran: the server's database when there is
    one (one query), else the disk cache. A day nobody opened was never built, so it uses nothing up."""
    d = dt.date.fromisoformat(date_str)
    since = (d - dt.timedelta(days=days)).isoformat()
    if _past_store:
        got = _past_store(since, date_str)
        if got is not None:
            return got
    out = []
    for i in range(1, days + 1):
        prev = (d - dt.timedelta(days=i)).isoformat()
        puz = _read_puzzle(_puzzle_path(cache_dir, prev))
        if puz:
            out.append((prev, [{"template": p["template"], "scope": p.get("scope")} for p in puz["prompts"]]))
    return out
