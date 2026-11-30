-- Campaign tracking: did an ad or post actually bring anyone in?
--
--   * campaign_clicks: one running TOTAL per campaign, day and kind of device. No IP address, user agent,
--     device id or account is stored, so a row can't be tied to a person.
--   * users.signup_source: the campaign name the browser arrived with, set once when a web account is made.
--     NULL = no campaign. Deleted with the account, included in the account export.
--
-- Additive only. Same RLS stance as every other public table: RLS on, no policies, so only the app's own
-- DATABASE_URL connection can use it.

CREATE TABLE IF NOT EXISTS public.campaign_clicks (
    campaign text    NOT NULL,
    day      date    NOT NULL,                  -- UTC
    device   text    NOT NULL CHECK (device IN ('ios', 'other')),
    clicks   integer NOT NULL DEFAULT 0 CHECK (clicks >= 0),
    PRIMARY KEY (campaign, day, device)
);
ALTER TABLE public.campaign_clicks ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.users ADD COLUMN IF NOT EXISTS signup_source text;
