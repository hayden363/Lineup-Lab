-- Pre-game projections, frozen at kickoff (engine/pregame.py): what My Team showed for a player before his game, kept so
-- it survives a redeploy.
--
--   * store_key = season, week and a fingerprint of the scoring rules (and league, for its DEF/K rules). No user data.
--   * kickoff_at is the player's game time. A row only takes a value computed before it (the CHECK, and the WHERE on the
--     upsert in engine/db.py save_pregame_projections), so nothing can be overwritten or backfilled after kickoff.
--
-- Additive only. Same RLS stance as every other public table: RLS on, no policies, so only the app's own DATABASE_URL
-- connection can use it. The app runs without this table (it then keeps the values in memory and on local disk).

CREATE TABLE IF NOT EXISTS public.pregame_projections (
    store_key   text NOT NULL,
    player_id   text NOT NULL,
    points      double precision NOT NULL,
    recorded_at double precision NOT NULL,
    kickoff_at  double precision NOT NULL,
    PRIMARY KEY (store_key, player_id),
    CHECK (recorded_at < kickoff_at)
);

ALTER TABLE public.pregame_projections ENABLE ROW LEVEL SECURITY;
