-- Mock Draft: finished round 1 mocks, used only for "Lineup Lab ADP" (engine/mock_draft.py).
--
--   * One counted mock per account per board version (a newer one replaces it), so one person can't stack the ADP.
--   * picks = the 32 player ids in pick order; own_picks = the pick numbers the person actually made. Computer picks
--     never count toward ADP.
--   * Nothing else about the person is stored. Deleted with the account, included in the account export.
--
-- Additive only. Same RLS stance as every other public table: RLS on, no policies, so only the app's own
-- DATABASE_URL connection can use it.

CREATE TABLE IF NOT EXISTS public.mock_draft_results (
    id            bigserial PRIMARY KEY,
    draft_year    integer NOT NULL,
    board_updated date NOT NULL,
    user_id       integer NOT NULL REFERENCES public.users (id) ON DELETE CASCADE,
    mode          text NOT NULL CHECK (mode IN ('all', 'team')),
    picks         jsonb NOT NULL,
    own_picks     smallint[] NOT NULL CHECK (cardinality(own_picks) BETWEEN 1 AND 32),
    created_at    double precision NOT NULL,
    UNIQUE (user_id, draft_year, board_updated)
);

ALTER TABLE public.mock_draft_results ENABLE ROW LEVEL SECURITY;
