"""Download (once) the raw nflverse tables the projection-context tuner reads, into data_cache/proj_context_raw.

  .venv/bin/python scripts/proj_context_fetch.py [first_season] [last_season]

Four small tables per season: weekly player stats (regular season + playoffs, flagged by season_type), snap counts
(2012+), the weekly injury reports and the schedule. Nothing here is modified after download."""
import os
import sys
import warnings

warnings.filterwarnings("ignore")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
RAW = os.environ.get("PROJ_CONTEXT_RAW") or os.path.join(ROOT, "data_cache", "proj_context_raw")


def fetch(first=2010, last=2025):
    import nfl_data_py as nfl
    from engine.data import _fetch_stats_player_week, read_schedules
    os.makedirs(RAW, exist_ok=True)
    keep = ["player_id", "position", "season", "week", "season_type", "recent_team", "opponent_team", "attempts",
            "carries", "targets", "fantasy_points_ppr"]
    jobs = {
        "stats": lambda s: _fetch_stats_player_week(s)[keep],
        "snaps": lambda s: nfl.import_snap_counts([s]),
        "inj": lambda s: nfl.import_injuries([s]),
        "sched": lambda s: read_schedules([s]),
    }
    for s in range(first, last + 1):
        for name, fn in jobs.items():
            path = os.path.join(RAW, f"{name}_{s}.parquet")
            if os.path.exists(path) or (name == "snaps" and s < 2012):
                continue
            try:
                fn(s).to_parquet(path)
            except Exception as e:
                print(f"[fetch] {name} {s} failed: {e}")
        print(f"[fetch] {s} done")


if __name__ == "__main__":
    a = [int(x) for x in sys.argv[1:3]]
    fetch(*a)
