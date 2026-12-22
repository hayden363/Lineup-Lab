"""
THE DAILY DRIVE - a new game every day (owner 2026-11-29: "that Wordle experience, oh this is the new daily drive").
====================================================================================================================
From FRESH_START a day is seven LANES, one question from each kind of football knowledge, so every day has the same
shape and different questions:

    opener   a warm-up almost any fan can answer              stars    the big names' season, career and game marks
    team     one franchise's players (the team rotates)       stage    Super Bowls, playoffs, awards, the Hall of Fame
    school   colleges and the draft                           now x2   this season

Two rules keep it new. A question (template + team/school/year) that ran is gone for QUESTION_REST days, and its
template rests for its lane's `rest` days whatever the number in it ("1,000+" and "1,500+" yards are the same idea).
Two questions with mostly the same answers count as the same idea whatever their wording (owner 2026-12-19: "doesnt feel
like new questions every day"): never in one day, and not within LOOKALIKE_REST days while the lane has another.
What ran is read from the stored puzzles, so a day nobody opened uses nothing up. When a lane runs dry the question
that has rested longest goes first, never yesterday's.

Too specific to be fun is out (owner: "a defensive player from Auburn, that's kind of hard"): only templates listed
here can run. There is no position-within-a-college, late-round, offensive-line, punter, playoff-sack or
tackle question on the list, and every question keeps at least MIN_ANSWERS answers and one in every tier.
"""
import datetime as dt
import random

from engine import daily_drive as dd
from engine import daily_drive_history_pool as hp
from engine import daily_drive_history_snapshot as hs

FRESH_START = "2026-12-01"
QUESTION_REST = 60
MIN_ANSWERS = 15
TEAM_REST = 9          # the same franchise
SCHOOL_REST = 24       # the same college, draft year or pick slot
LOOKBACK = 60
LOOKALIKE = 0.7        # two questions sharing this much of the shorter answer list feel like the same question
LOOKALIKE_REST = 3     # days before a lookalike may run again, when the lane has anything else
DRY_REPEAT_REST = 10   # even a dry lane passes over a question asked this recently when it has another

# lane -> {template: None, or the set of bands that may run}. History lanes read the banded snapshot and the classics.
OPENER = {"c:nfl-franchise": None, "c:nfl-mascot": None, "c:current-stadium": None, "c:sb-starting-qb-2000": None, "c:hof-quarterback": None,
          "c:sb-winning-teams": None, "c:sb-teams-2000": None, "c:nfl-mvp-2000": None, "c:first-overall-pick-2000": None,
          "h_rb_rush_yds": {"easy"}, "h_rb_rush_td": {"easy"}, "h_wr_rec_yds": {"easy"}, "h_wr_rec": {"easy"}, "h_wr_rec_td": {"easy"},
          "h_sacks": {"easy"}, "h_n_wr_1000": {"easy"}, "h_n_rb_1000": {"easy"}, "h_ng_qb_400": {"easy"}, "h_c_rb_yds": {"easy"},
          "h_c_wr_yds": {"easy"}, "h_c_sacks": {"easy"}, "h_d_r1_recent": {"easy"}, "h_sb_qb_played": {"easy"}, "h_qb_pass_td": {"medium"},
          "h_c_qb_td": {"medium"}, "h_n_qb_4000": {"medium"}, "h_p_r1_qb": {"medium"}, "c:team-new-stadium-2000": None}
TEAM = {"h_t_catches": {"easy", "medium"}, "h_dtm_r1": None, "h_t_td": {"medium"}, "h_t_wr": None, "h_t_rb": None, "h_t_qb": None,
        "h_t_c_rec": None, "h_t_c_rush": None, "h_dtm_pb": {"medium"}}
SCHOOL = {"h_dc_pb": {"easy"}, "h_dc_r1": {"medium", "hard"}, "h_d_year_r1": {"medium"}, "h_d_top5_dec": {"medium"},
          "h_d_r1_pos": {"easy"}, "h_d_r1_dec_qb": {"medium"}, "h_d_r1_dec_rb": {"medium"}, "h_d_r1_dec_wr": {"medium"}}
STARS = {k: {"medium"} for k in (
    "h_qb_pass_yds", "h_qb_rush_yds", "h_qb_rush_td", "h_rb_rush_yds", "h_rb_rush_td", "h_rb_rec", "h_wr_rec_yds", "h_te_rec_yds", "h_te_rec",
    "h_te_td", "h_sacks", "h_dec_qb_yds", "h_dec_qb_td", "h_dec_rb_yds", "h_dec_rb_td", "h_dec_wr_yds", "h_dec_wr_rec", "h_dec_wr_td",
    "h_dec_te_yds", "h_c_qb_yds", "h_c_rb_yds", "h_c_rb_td", "h_c_wr_yds", "h_c_wr_rec", "h_c_wr_td", "h_c_te_yds", "h_c_any_td", "h_c_sacks",
    "h_dt_qb_td", "h_dt_rb_yds", "h_dt_wr_yds", "h_n_wr_1000", "h_n_rb_1000", "h_n_qb_30td", "h_n_td10", "h_g_qb_yds", "h_g_rb_yds", "h_g_ppr",
    "h_ng_rb_200", "h_ng_qb_5td", "h_r_rb_yds", "h_r_wr_yds", "h_r_qb_yds", "h_p_r1_wr", "h_p_r1_rb",
    "h_c_qb_rush", "h_c_rb_rec", "h_c_te_td", "h_dt_qb_yds", "h_dt_te_yds", "h_dec_qb_rush", "h_dec_rb_rec", "h_n_te_700", "h_n_rec90",
    "h_g_qb_td", "h_g_rb_td", "h_g_wr_td", "h_ng_wr_150")}
STAGE = {"c:sb-mvp-2000": None, "c:sb-winning-qb-2000": None, "c:sb-coach-2000": None, "c:nfl-oroy-2000": None, "c:nfl-opoy-2000": None,
         "c:career-rushing-10k": None, "c:sb-city-2000": None, "c:team-no1-pick-2000": None, "c:nfl-dpoy-2000": None, "c:career-sacks-100": None,
         "c:career-receiving-13k": None, "c:career-passing-47k": None, "h_d_hof": None, "h_po_qb_yds": {"medium"}, "h_po_qb_td": {"medium"},
         "h_po_wr_yds": {"medium"}, "h_po_qb_sum": {"medium"}, "h_po_wr_sum": {"medium"}, "h_po_td_sum": {"medium"}, "h_po_dec_rb": {"medium"},
         "h_po_dec_wr": {"medium"}, "h_po_dec_qb": {"medium"}, "h_po_dec_td": {"medium"}, "h_sb_qb_won": None, "h_sb_qb_lost": None,
         "h_sb_pass_td": {"medium"}, "h_sb_td_dec": {"medium"}, "h_sb_rec_yds": {"medium"}, "h_sb_wr_champ": {"medium"}, "h_sb_rb_champ": {"medium"},
         "h_po_rb_sum": {"medium"}, "h_po_te_sum": {"medium"}, "h_po_rb_100_n": {"medium"}, "h_po_qb_300_n": {"medium"}, "c:sb-stadium-2000": None,
         "c:sb-winning-qb-pre2000": None, "c:sb-mvp-pre2000": None, "c:nfl-droy-2000": None}
NOW = {"wr_rec_yds", "te_rec_yds", "rb_rush_yds", "qb_pass_yds", "qb_pass_td", "rb_catches", "wte_rec_td", "any_total_td", "any_ppr", "any_targets",
       "any_scrim", "wr_game_yds", "te_game_yds", "rb_game_yds", "qb_game_yds", "any_game_ppr", "qb_game_td", "any_game_rec", "combo_rb_100_td",
       "combo_wr_100_td", "combo_qb_dual", "n_wr_100", "n_rb_100", "n_any_td", "n_boom", "n_qb_300", "n_multi_td", "sc_conf_rush_td",
       "sc_conf_wr_yds", "sc_conf_rb_yds", "sc_conf_qb_td", "w_ppr20", "w_rb_td", "w_wr_100", "w_rb_100", "w_qb_300", "w3_td", "w3_ppr", "r_td",
       "r_wr_yds", "r_scrim", "r_catch", "d_sacks", "qb_starts", "o_qb_rush_td", "o_qb_int", "x_night_td",
       "rb_carries", "qb_game_rush", "combo_wr_8_100", "combo_te_td_5", "s_td", "s_wr_100", "s_rb_100", "e_rb_ypc", "e_qb_cmp", "sc_div_rec_td",
       "sc_div_ppr_game", "sc_conf_te_td", "sc_col_td", "x_div_td", "x_div_wr_100", "x_road_rb", "w3_wr_yds", "w3_rb_yds", "r_game_ppr", "d_picks",
       "k_long", "o_qb_sacked"}
# (lane, template rest in days). Two this-season questions a day, as before.
LANES = (("opener", OPENER, 20), ("team", TEAM, 2), ("school", SCHOOL, 2), ("stars", STARS, 30), ("stage", STAGE, 30), ("now", NOW, 30), ("now", NOW, 30))
NOW_MIN = (30, 18)     # one roomy this-season question, one a notch tougher
# scoped templates come back sooner with a new school / year, but the few-version ones rest longer
TEMPLATE_REST = {"h_d_r1_dec_qb": 13, "h_d_r1_dec_rb": 13, "h_d_r1_dec_wr": 13, "h_d_top5_dec": 18, "h_d_r1_pos": 13, "h_d_year_r1": 5, "h_dc_r1": 5,
                 "h_dtm_r1": 4, "h_dtm_pb": 4, "h_t_qb": 6, "h_t_c_rush": 6, "h_t_c_rec": 5}
MIN_YEAR = 2012        # "a first-round pick in the {year} draft" asks about drafts people remember
MIN_SCHOOL_R1 = 20    # "a first-round pick from {college}" only for schools with plenty of them
MIN_TEAM_ANSWERS = 18  # a team question needs room: fans of 31 other teams play it too
FAMILY = {"h_rb_rush_yds": "rb_yards", "h_dec_rb_yds": "rb_yards", "h_c_rb_yds": "rb_yards", "h_dt_rb_yds": "rb_yards", "c:career-rushing-10k": "rb_yards",
          "h_wr_rec_yds": "wr_yards", "h_dec_wr_yds": "wr_yards", "h_c_wr_yds": "wr_yards", "h_dt_wr_yds": "wr_yards", "c:career-receiving-13k": "wr_yards",
          "h_sacks": "sacks", "h_c_sacks": "sacks", "c:career-sacks-100": "sacks", "d_sacks": "sacks", "h_sb_qb_played": "sb_qb", "c:sb-starting-qb-2000": "sb_qb",
          "c:sb-winning-qb-2000": "sb_qb", "h_sb_qb_won": "sb_qb", "h_sb_qb_lost": "sb_qb", "h_sb_pass_td": "sb_qb", "c:sb-winning-teams": "sb_team",
          "c:sb-teams-2000": "sb_team", "c:first-overall-pick-2000": "pick1", "c:team-no1-pick-2000": "pick1"}


def same_idea(template):
    """Questions that ask nearly the same thing share a family: never two in a day, never on back-to-back days."""
    return FAMILY.get(template, template)


def question_key(p):
    """What makes it the same question to a player: the template and its team / school / year, whatever the number."""
    return f"{p['template']}|{p.get('scope') or ''}"


def _scope_kind(template):
    tpl = _TPL.get(template)
    return tpl.get("scope") if tpl else None


_TPL = {t["key"]: t for t in hp.HISTORY_POOL}


def _allowed(lane_map, template, band):
    if template not in lane_map:
        return False
    bands = lane_map[template] if isinstance(lane_map, dict) else None
    return bands is None or band in bands


def history_index(path=None):
    """Every stored version of every listed history question as a light row (no answers unpacked)."""
    body = hs.load(path or hs.PATH_BANDED)
    listed = set(OPENER) | set(TEAM) | set(SCHOOL) | set(STARS) | set(STAGE)
    out = []
    for key, by_scope in body["prompts"].items():
        if key not in listed:
            continue
        kind = _scope_kind(key)
        for scope_key, variants in by_scope.items():
            for q in variants:
                n = len(q["rows"])
                if n < MIN_ANSWERS or (kind == "year" and int(scope_key) < MIN_YEAR):
                    continue
                if kind == "team" and n < MIN_TEAM_ANSWERS:
                    continue
                if kind == "pos" and scope_key not in ("QB", "RB", "WR", "TE"):   # nobody lists first-round tackles for fun
                    continue
                if key == "h_dc_r1" and n < MIN_SCHOOL_R1:
                    continue
                if not {r[2] for r in q["rows"]} >= set(dd.TIERS):
                    continue
                out.append({"template": key, "scope": q.get("scope"), "band": q["band"], "n": n, "pos_tag": q.get("pos_tag"), "shape": q.get("shape"),
                            "group": q.get("group") or key, "id": q["id"], "_q": q, "_heads": body["heads"]})
    return out


def _full(row):
    """A light row as the full prompt players get."""
    return hs._unpack(row["_q"], row["_heads"]) if "_q" in row else row["_p"]


def _from_prompt(p):
    return {"template": p["template"], "scope": p.get("scope"), "band": p.get("band"), "n": len(p["answers"]), "pos_tag": p.get("pos_tag"),
            "shape": p.get("shape"), "group": p.get("group") or p["template"], "id": p["id"], "_p": p}


def _names(row):
    """The answer names of a row, worked out once: what two questions are compared on."""
    if "_names" not in row:
        row["_names"] = frozenset(a["name"].lower() for a in _full(row)["answers"])
    return row["_names"]


def overlap(a, b):
    return len(a & b) / max(1, min(len(a), len(b)))


def last_used(history, date_str):
    """{"q:..."/"t:..."/"f:..."/"s:...": days ago it last ran} from [(date, [{template, scope}])] before date_str."""
    d0, out = dt.date.fromisoformat(date_str), {}
    for day, prompts in history:
        ago = (d0 - dt.date.fromisoformat(day)).days
        if ago <= 0:
            continue
        for p in prompts:
            keys = ["q:" + question_key(p), "t:" + p["template"], "f:" + same_idea(p["template"])]
            kind = _scope_kind(p["template"])
            if p.get("scope") and kind in ("team", "college"):
                keys.append(f"s:{kind}:{p['scope']}")
            for k in keys:
                out[k] = min(ago, out.get(k, 10 ** 6))
    return out


def pick(date_str, fantasy, history_rows, classics, used):
    """Seven prompts for the day: one per lane, easiest first. `used` is last_used(); deterministic for the same inputs."""
    rng = random.Random(dd._seed("fresh:" + date_str))
    rows = sorted(list(history_rows) + [_from_prompt(p) for p in classics if len(p["answers"]) >= MIN_ANSWERS], key=lambda r: r["id"])
    now_rows = sorted((_from_prompt(p) for p in fantasy if len(p["answers"]) >= MIN_ANSWERS and dd.playable(p["answers"])), key=lambda r: r["id"])
    rng.shuffle(rows)
    rng.shuffle(now_rows)
    day, fams, poses, teams, tmpl = [], set(), {}, set(), set()
    far = 10 ** 6

    # Answers of what ran lately, read from the same question in today's bank (its number may have moved a little).
    ran = {}
    for r in rows + now_rows:
        ago = used.get("q:" + question_key(r), far)
        if ago <= LOOKALIKE_REST:
            ran.setdefault(question_key(r), (ago, _names(r)))
    ran = list(ran.values())

    def look(r):
        """Days since a question with mostly the same answers ran (0 = already in this day, far = not lately)."""
        mine = _names(r)
        if any(overlap(mine, _names(g)) >= LOOKALIKE for _, g in day):
            return 0
        return min([ago for ago, names in ran if overlap(mine, names) >= LOOKALIKE] or [far])

    def rest_of(r, lane_rest):
        """(is it rested, how long since anything like it ran) - the second sorts the last-resort pick."""
        q, t, f = used.get("q:" + question_key(r), far), used.get("t:" + r["template"], far), used.get("f:" + same_idea(r["template"]), far)
        kind = _scope_kind(r["template"])
        s = used.get(f"s:{kind}:{r['scope']}", far) if kind in ("team", "college") else far
        need = TEAM_REST if kind == "team" else SCHOOL_REST
        repeat_rest = QUESTION_REST if kind else lane_rest
        ok = q > repeat_rest and t > TEMPLATE_REST.get(r["template"], lane_rest) and f > 1 and s > need
        return ok, min(q, t, f * 3, s)

    def fits(r, strict):
        if r["template"] in tmpl or same_idea(r["template"]) in fams:
            return False
        if strict and r.get("pos_tag") and poses.get(r["pos_tag"], 0) >= dd.MAX_PER_POS:
            return False
        return True

    order = list(range(len(LANES)))
    rng.shuffle(order)                                          # so no lane always gets first claim on a position
    for i in order:
        lane, allowed, lane_rest = LANES[i]
        src = now_rows if lane == "now" else rows
        floor = NOW_MIN[i - LANES.index(("now", NOW, 30))] if lane == "now" else 0
        opts = [r for r in src if _allowed(allowed, r["template"], r["band"]) and r["n"] >= floor]
        got = None
        for strict in (True, False):
            fresh = [r for r in opts if fits(r, strict) and rest_of(r, lane_rest)[0]]
            if fresh:
                looks = {id(r): look(r) for r in fresh}         # nothing that plays like a recent question, if there is a choice
                best = max(looks.values())
                fresh = [r for r in fresh if looks[id(r)] == best]
                names = sorted({r["template"] for r in fresh})    # a template with 30 teams gets the same odds as one with none
                first = {}
                for r in fresh:
                    first.setdefault(r["template"], r)
                got = first[names[rng.randrange(len(names))]]
                break
        for strict in (True, False):                            # dry lane: the one that has rested longest, never yesterday's
            if got:
                break
            left = [r for r in opts if fits(r, strict) and used.get("q:" + question_key(r), far) > 1]
            if left:                                            # another school or year before the same question so soon
                def dry(r):                                     # a question nobody has seen beats any repeat
                    q = used.get("q:" + question_key(r), far)
                    kind = _scope_kind(r["template"])
                    s = used.get(f"s:{kind}:{r['scope']}", far) if kind in ("team", "college") else far
                    return q > QUESTION_REST, q >= DRY_REPEAT_REST, s > (TEAM_REST if kind == "team" else SCHOOL_REST), min(look(r), LOOKALIKE_REST + 1), rest_of(r, lane_rest)[1]
                got = max(left, key=dry)
        if not got and lane == "now":                           # no this-season data: a question about the stars fills the slot
            for strict in (True, False):
                left = [r for r in rows if _allowed(STARS, r["template"], r["band"]) and fits(r, strict)]
                if left:
                    got = max(left, key=lambda r: rest_of(r, 20)[1])
                    break
        if got:
            day.append((lane, got))
            tmpl.add(got["template"])
            fams.add(same_idea(got["template"]))
            if got.get("pos_tag"):
                poses[got["pos_tag"]] = poses.get(got["pos_tag"], 0) + 1
    ease = {"opener": 0, "team": 1, "school": 1, "now": 1, "stars": 2, "stage": 2}
    band = {"easy": 0, "medium": 1, "hard": 2}
    day.sort(key=lambda lr: (ease[lr[0]], band.get(lr[1]["band"], 1), -lr[1]["n"], lr[1]["id"]))
    out = []
    for lane, r in day:
        p = dict(_full(r))
        p["lane"] = lane
        out.append(p)
    return out
