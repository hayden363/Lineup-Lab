"""
Team needs for the Mock Draft (2027 NFL Draft)
==============================================
Needs are COMPUTED from real 2026 data with a plain rule, never typed in by hand. scripts/build_team_needs.py reads
the data once, offline, and writes engine/mock_draft_needs_2027.json; the server only serves that file.

Position labels are the ones the prospects use: QB RB WR TE OT IOL EDGE DL LB CB S (IOL = guards + center,
DL = interior line).

THE RULE (per team, per position group)
1. Starters = the people who really hold the spot, N per group (QB 1, RB 1, WR 3, TE 1, OT 2, IOL 3, EDGE 2, DL 2,
   LB 2, CB 3, S 2). A start is a game where the player was among the group's top N by snap share (offense_pct for
   the offense, defense_pct for the defense; nflverse snap counts) and at 40%+ of the snaps (QB 60%+). Season
   starters = players still on the team (latest team and status from the nflverse players file) with starts in 40%+
   of the team's games, or in most of the 4+ games they played; franchise-deal players (under contract past 2026 at
   10%+ of the cap) first, then most starts. So an injured franchise player still holds his spot and the backup
   filling in does not. Any spot left goes to the best snap share over the team's last 6 games at 40%+ (QB 60%+).
   Released or traded-away players never count.
2. Flags, each with a weight (points), applied to those starters only:
   - "no starter"   a spot nobody held this season and nobody fills now                           +2.5 per empty spot
   - "contract"     a starter's deal ends after 2026 (year_signed + years - 1 <= 2026)            +1.5 each
                    (first-round picks on a 4 year rookie deal are skipped: the fifth-year option exists)
   - "age"          a starter is 31+ at the 2027 draft (RB 29+)                                    +1.0 each
   - "QB play"      the starting QB's OWN EPA per dropback (150+ dropbacks) is in the bottom 10 of
                    the qualified QBs; team EPA and backups are never used                         +3.0
   - "QB change"    a top-5 pick whose dropback leader changed during the season, and the starter
                    is not on a franchise deal (past 2026, 10%+ of the cap)                        +2.0
3. Score = sum of flags x a small draft-value weight for the position (QB 1.25, OT 1.1, EDGE 1.1, CB 1.05, IOL/TE/S 0.9,
   LB 0.8, RB 0.7, others 1.0). The top 5 groups with a score of at least 1.5 are the team's needs, best first; a team
   with fewer than 3 such groups keeps its 3 highest scoring ones.
Every need carries the reasons that produced it. Nothing is estimated beyond these facts.
"""

import re
from datetime import date

import pandas as pd

DRAFT_YEAR = 2027
SEASON = 2026
DRAFT_DATE = date(2027, 4, 29)
GROUPS = ("QB", "RB", "WR", "TE", "OT", "IOL", "EDGE", "DL", "LB", "CB", "S")
OFFENSE = {"QB", "RB", "WR", "TE", "OT", "IOL"}
STARTERS = {"QB": 1, "RB": 1, "WR": 3, "TE": 1, "OT": 2, "IOL": 3, "EDGE": 2, "DL": 2, "LB": 2, "CB": 3, "S": 2}
MIN_SHARE = {g: 0.40 for g in GROUPS}
MIN_SHARE["QB"] = 0.60
WINDOW_GAMES = 6
OLD_AGE = {g: 31 for g in GROUPS}
OLD_AGE["RB"] = 29
W_NO_STARTER, W_CONTRACT, W_AGE, W_QB_PLAY, W_QB_CHANGE = 2.5, 1.5, 1.0, 3.0, 2.0
GROUP_WEIGHT = {"QB": 1.25, "OT": 1.1, "EDGE": 1.1, "CB": 1.05, "IOL": 0.9, "TE": 0.9, "S": 0.9, "LB": 0.8, "RB": 0.7,
                "WR": 1.0, "DL": 1.0}
MIN_SCORE, MAX_NEEDS, MIN_NEEDS = 1.5, 5, 3
QB_BOTTOM = 10          # bottom N of the qualified QBs in EPA per dropback
QB_MIN_DROPBACKS = 150
MIN_PLAYED = 4          # games played before 'started most of his games' counts
SEASON_START_FRAC = 0.4  # started at least this share of the team's games = held the spot
TOP_PICKS = 5

TEAMS = ("ARI", "ATL", "BAL", "BUF", "CAR", "CHI", "CIN", "CLE", "DAL", "DEN", "DET", "GB", "HOU", "IND", "JAX", "KC",
         "LAC", "LAR", "LV", "MIA", "MIN", "NE", "NO", "NYG", "NYJ", "PHI", "PIT", "SEA", "SF", "TB", "TEN", "WSH")
_ALIASES = {"LA": "LAR", "WAS": "WSH", "JAC": "JAX", "OAK": "LV", "SD": "LAC", "STL": "LAR", "ARZ": "ARI", "BLT": "BAL",
            "CLV": "CLE", "HST": "HOU", "SL": "LAR"}
_NICKNAMES = {"cardinals": "ARI", "falcons": "ATL", "ravens": "BAL", "bills": "BUF", "panthers": "CAR", "bears": "CHI",
              "bengals": "CIN", "browns": "CLE", "cowboys": "DAL", "broncos": "DEN", "lions": "DET", "packers": "GB",
              "texans": "HOU", "colts": "IND", "jaguars": "JAX", "chiefs": "KC", "chargers": "LAC", "rams": "LAR",
              "raiders": "LV", "dolphins": "MIA", "vikings": "MIN", "patriots": "NE", "saints": "NO", "giants": "NYG",
              "jets": "NYJ", "eagles": "PHI", "steelers": "PIT", "seahawks": "SEA", "49ers": "SF", "buccaneers": "TB",
              "titans": "TEN", "commanders": "WSH", "washington": "WSH"}


def team_key(raw):
    """Our team abbreviation (the one the pick order uses) from an abbreviation or nickname: LA/LAR/Rams -> LAR,
    WAS/WSH/Commanders -> WSH. Returns None for anything that is not one team (e.g. a traded player's 'ARI/HOU')."""
    s = str(raw or "").strip()
    if not s or "/" in s:
        return None
    up = s.upper()
    up = _ALIASES.get(up, up)
    if up in TEAMS:
        return up
    return _NICKNAMES.get(s.lower())


# ---- positions -------------------------------------------------------------------------------------------
_CONTRACT_POS = {"QB": "QB", "RB": "RB", "FB": "RB", "WR": "WR", "TE": "TE", "LT": "OT", "RT": "OT", "LG": "IOL",
                 "RG": "IOL", "C": "IOL", "ED": "EDGE", "IDL": "DL", "LB": "LB", "CB": "CB", "S": "S"}
_SNAP_POS = {"QB": "QB", "RB": "RB", "HB": "RB", "FB": "RB", "WR": "WR", "TE": "TE", "T": "OT", "OT": "OT", "G": "IOL",
             "C": "IOL", "OL": "IOL", "DE": "EDGE", "DT": "DL", "NT": "DL", "DL": "DL", "LB": "LB", "OLB": "EDGE",
             "ILB": "LB", "CB": "CB", "DB": "CB", "S": "S", "FS": "S", "SS": "S"}


def position_group(contract_pos=None, snap_pos=None):
    """One of GROUPS or None (kickers, punters, long snappers). The contract position is finer (edge vs interior,
    tackle vs guard) so it wins; the snap-count position is the fallback."""
    g = _CONTRACT_POS.get(str(contract_pos or "").upper())
    if g:
        return g
    return _SNAP_POS.get(str(snap_pos or "").upper())


def short_name(name):
    """'Tyron Smith Jr.' -> 'T. Smith'."""
    parts = re.sub(r"\s+(Jr|Sr|II|III|IV|V)\.?$", "", str(name or "").strip()).split()
    return "%s. %s" % (parts[0][0], " ".join(parts[1:])) if len(parts) > 1 else (parts[0] if parts else "?")


def age_at_draft(birth_date):
    """Whole years old on draft day 2027, or None when the birth date is unknown."""
    d = pd.to_datetime(birth_date, errors="coerce")
    if pd.isna(d):
        return None
    d = d.date()
    return DRAFT_DATE.year - d.year - ((DRAFT_DATE.month, DRAFT_DATE.day) < (d.month, d.day))


def ordinal(n):
    n = int(n)
    return "%d%s" % (n, "th" if 10 <= n % 100 <= 20 else {1: "st", 2: "nd", 3: "rd"}.get(n % 10, "th"))


# ---- snap share ------------------------------------------------------------------------------------------
def recent_shares(snaps, window=WINDOW_GAMES):
    """snaps: rows with team, player, week, group (position group), offense_pct, defense_pct (one row per player
    per game). Returns one row per team/player: team, player, group, share, in the team's last `window` weeks.
    A player counts from his first week with the team in the window; weeks he then misses count as 0."""
    rows = []
    for team, g in snaps.groupby("team"):
        weeks = sorted(g["week"].unique())[-window:]
        g = g[g["week"].isin(weeks)]
        for (player, group), pg in g.groupby(["player", "group"]):
            pct = "offense_pct" if group in OFFENSE else "defense_pct"
            by_week = pg.groupby("week")[pct].max()
            mine = [w for w in weeks if w >= by_week.index.min()]
            rows.append({"team": team, "player": player, "group": group,
                         "share": float(sum(by_week.get(w, 0.0) for w in mine) / len(mine))})
    return pd.DataFrame(rows, columns=["team", "player", "group", "share"])


def season_starts(snaps, min_share=MIN_SHARE):
    """snaps: team, player, week, group, offense_pct, defense_pct. A start = in that game the player was among the
    group's top N by snap share and at/above the group's minimum share. Returns team, player, group, starts,
    team_games (the team's games with any snap data)."""
    rows = []
    for team, g in snaps.groupby("team"):
        games = g["week"].nunique()
        for week, wg in g.groupby("week"):
            for group, gg in wg.groupby("group"):
                pct = "offense_pct" if group in OFFENSE else "defense_pct"
                top = gg.sort_values(pct, ascending=False).head(STARTERS[group])
                for r in top.to_dict("records"):
                    if r[pct] >= min_share[group]:
                        rows.append((team, r["player"], group))
    out = pd.DataFrame(rows, columns=["team", "player", "group"])
    out = out.groupby(["team", "player", "group"]).size().rename("starts").reset_index() if len(out) else \
        pd.DataFrame(columns=["team", "player", "group", "starts"])
    games = snaps.groupby("team")["week"].nunique().rename("team_games").reset_index()
    played = snaps.groupby(["team", "player", "group"])["week"].nunique().rename("played").reset_index()
    return out.merge(games, on="team", how="left").merge(played, on=["team", "player", "group"], how="right")


# ---- the rule --------------------------------------------------------------------------------------------
def pick_starters(players, n_slots, min_share):
    """players: one group of one team, dicts with player, share (recent), starts, team_games, current (still on the
    team), age, contract_end, option. Returns (starters, empty_spots).
    Season starters first: current players who started at least SEASON_START_FRAC of the team's games, or started
    most of the (at least MIN_PLAYED) games they played; franchise-deal players first, then most starts, so an injured
    franchise player still holds his spot. Spots left over go to the best recent snap shares at
    min_share or more (a fill-in only where nobody held the spot). Released or traded players never count."""
    here = [p for p in players if p.get("current", True)]

    def holds(p):
        starts, played = p.get("starts", 0), p.get("played", 0)
        return (starts >= SEASON_START_FRAC * max(p.get("team_games") or 1, 1)
                or (played >= MIN_PLAYED and starts >= 0.5 * played))
    held = sorted([p for p in here if holds(p)],
                  key=lambda p: (not p.get("franchise"), -p["starts"], -p["share"]))[:n_slots]
    names = {p["player"] for p in held}
    fill = sorted([p for p in here if p["player"] not in names and p["share"] >= min_share], key=lambda p: -p["share"])
    starters = held + fill[:n_slots - len(held)]
    return starters, n_slots - len(starters)


def team_group_flags(starters, empty, n_slots, min_share, old_age, season=SEASON):
    """starters from pick_starters (each with player/age/contract_end/option). Returns (score before the group
    weight, [reason, ...])."""
    score, reasons = 0.0, []
    if empty > 0:
        score += W_NO_STARTER * empty
        reasons.append("no one held the starter spot this season (%d%%+ of the snaps)" % round(min_share * 100)
                       if n_slots == 1 else
                       "%d of %d starter spots had no one holding them this season" % (empty, n_slots))
    ending = [p for p in starters if p.get("contract_end") is not None and p["contract_end"] <= season and not p.get("option")]
    if ending:
        score += W_CONTRACT * len(ending)
        reasons.append("starter's deal ends after %d (%s)" % (season, ", ".join(short_name(p["player"]) for p in ending)))
    old = [p for p in starters if p.get("age") is not None and p["age"] >= old_age]
    if old:
        score += W_AGE * len(old)
        reasons.append("starter age %d+ at the 2027 draft: %s" % (old_age, ", ".join("%s (%d)" % (short_name(p["player"]), p["age"]) for p in old)))
    return score, reasons


def _num(v):
    return None if v is None or pd.isna(v) else v


def compute_needs(roster, qb_changed, top_pick_teams):
    """roster: rows team, player, group, share, starts, team_games, current, age, contract_end, option and, for QBs,
    epa + dropbacks (his own EPA per dropback this season) and franchise (deal past 2026 at 10%+ of the cap).
    qb_changed: {team: True} when the dropback leader changed. top_pick_teams: teams holding a top-5 pick.
    Returns {team: [{"pos", "score", "reasons"}, ...]} for every team in the roster."""
    q = roster[(roster["group"] == "QB") & (roster["dropbacks"].fillna(0) >= QB_MIN_DROPBACKS)]
    q = q.sort_values("dropbacks", ascending=False).drop_duplicates("player")
    ranked = list(q.sort_values("epa", ascending=False)["player"])           # best first
    out = {}
    for team in sorted(set(roster["team"])):
        tr = roster[roster["team"] == team]
        found = []
        for group in GROUPS:
            players = []
            for r in tr[tr["group"] == group].to_dict("records"):
                players.append({"player": r["player"], "share": r["share"], "starts": r.get("starts") or 0,
                                "team_games": r.get("team_games") or 1, "played": r.get("played") or 0, "current": bool(r.get("current", True)),
                                "age": None if _num(r.get("age")) is None else int(r["age"]),
                                "contract_end": None if _num(r.get("contract_end")) is None else int(r["contract_end"]),
                                "option": bool(r.get("option")), "franchise": bool(r.get("franchise")),
                                "epa": _num(r.get("epa")), "dropbacks": _num(r.get("dropbacks"))})
            starters, empty = pick_starters(players, STARTERS[group], MIN_SHARE[group])
            score, reasons = team_group_flags(starters, empty, STARTERS[group], MIN_SHARE[group], OLD_AGE[group])
            if group == "QB" and starters:
                qb = starters[0]
                if qb["player"] in ranked and ranked.index(qb["player"]) + 1 > len(ranked) - QB_BOTTOM:
                    score += W_QB_PLAY
                    reasons.insert(0, "QB play: %s is %s of %d QBs in EPA per dropback (%+.2f over %d dropbacks)" % (
                        short_name(qb["player"]), ordinal(ranked.index(qb["player"]) + 1), len(ranked), qb["epa"], qb["dropbacks"]))
                if team in top_pick_teams and qb_changed.get(team) and not qb["franchise"]:
                    score += W_QB_CHANGE
                    reasons.insert(0, "QB change: the starter changed this season and the team holds a top-%d pick" % TOP_PICKS)
            if score > 0:
                found.append({"pos": group, "score": round(score * GROUP_WEIGHT[group], 2), "reasons": reasons})
        found.sort(key=lambda n: (-n["score"], GROUPS.index(n["pos"])))
        picked = [n for n in found if n["score"] >= MIN_SCORE][:MAX_NEEDS]
        out[team] = picked if len(picked) >= MIN_NEEDS else found[:MIN_NEEDS]
    return out


def validate_needs(doc, positions=GROUPS):
    """List of problems with a needs file; empty means safe to serve."""
    bad = []
    if doc.get("draft_year") != DRAFT_YEAR or not re.match(r"^\d{4}-\d{2}-\d{2}$", str(doc.get("as_of"))):
        bad.append("draft_year/as_of")
    if not str(doc.get("method", "")).strip():
        bad.append("method")
    teams = doc.get("teams") or {}
    if sorted(teams) != sorted(TEAMS):
        bad.append("teams must be all 32")
    for t, lst in teams.items():
        if not MIN_NEEDS <= len(lst) <= MAX_NEEDS:
            bad.append("%s: %d needs" % (t, len(lst)))
        seen = set()
        for n in lst:
            if n.get("pos") not in positions or n["pos"] in seen:
                bad.append("%s: position %s" % (t, n.get("pos")))
            seen.add(n.get("pos"))
            if not n.get("reasons") or not all(isinstance(r, str) and r for r in n["reasons"]):
                bad.append("%s %s: reasons" % (t, n.get("pos")))
        scores = [n.get("score", 0) for n in lst]
        if scores != sorted(scores, reverse=True):
            bad.append("%s: not ordered by score" % t)
    return bad
