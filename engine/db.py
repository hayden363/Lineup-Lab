"""
ACCOUNT DATABASE — Postgres (Supabase)
========================================
Real hosted Postgres, not a local file — this is the piece that actually
makes multi-user scaling possible. A SQLite file is one writer, one
process, one disk; this is a real connection-pooled database that many
app instances can share, which is the whole point of moving off it (see
README's scaling notes).

Reads DATABASE_URL from the environment (via .env — see .env.example for
where to get it from your Supabase project's dashboard). Every public
function below keeps the exact same name/signature/return shape it had
as SQLite — every caller in this app (server.py, engine/oauth.py,
engine/espn.py, etc.) needed zero changes for this migration.

Email verification: a signup gets a one-time token (24h expiry) mailed to
them via engine/mail.py (Gmail SMTP). If mail isn't configured (no
GMAIL_ADDRESS/GMAIL_APP_PASSWORD in .env), signup still succeeds — the
account just stays unverified until mail is set up and they hit "resend."
There's still no password-reset-via-email flow; change-password requires
the current password.
"""

import json
import os
import re
import secrets
import time
import uuid
from contextlib import contextmanager

import bcrypt

from . import security
import psycopg
from psycopg import sql
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from psycopg_pool import ConnectionPool

from . import crypto

try:
    from dotenv import load_dotenv
    load_dotenv()
except ImportError:
    pass  # python-dotenv not installed — env vars can still be set another way

DATABASE_URL = os.environ.get("DATABASE_URL")

SESSION_TTL_SECONDS = 30 * 24 * 60 * 60  # 30 days
VERIFY_TTL_SECONDS = 24 * 60 * 60         # verification links expire in 24h

USERNAME_RE = re.compile(r"^[A-Za-z0-9_]{3,20}$")
EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")

# A real connection pool, not "open a connection per request" — the
# SQLite version could get away with a fresh connection every call
# because a local file connection is nearly free; a real network
# database is not, and a pool is what lets many app instances (or many
# concurrent requests on one instance) share a small number of actual
# TCP connections instead of each request paying a fresh
# connect+authenticate round trip. min_size=0 so the app can still start
# up (and every non-DB route still work) even before DATABASE_URL is set
# or reachable — the pool just fails at first real use, not at import.
_pool = None
if DATABASE_URL:
    _pool = ConnectionPool(DATABASE_URL, min_size=0, max_size=10, open=False)


def _require_pool():
    if _pool is None:
        raise RuntimeError(
            "DATABASE_URL isn't set — accounts/sessions/settings need a real Postgres "
            "database now (see .env.example for how to get a connection string from "
            "your Supabase project)."
        )
    return _pool


@contextmanager
def _conn():
    pool = _require_pool()
    with pool.connection() as conn:
        conn.row_factory = dict_row
        with conn.cursor() as c:
            yield c
        conn.commit()


def _fetch_row(c):
    """fetchone() for a query that always yields a row (INSERT ... RETURNING,
    an aggregate with no GROUP BY, a read-back of a row just written). Fails
    loudly instead of letting a None get subscripted further down."""
    row = c.fetchone()
    if row is None:
        raise RuntimeError("expected a row from the database but the query returned none")
    return row


def init_db():
    """Schema lives in Supabase migrations (see the project's migration
    history), not runtime DDL here — a hosted multi-instance database
    shouldn't have every app process racing to CREATE TABLE IF NOT
    EXISTS against it on startup. This just verifies the pool can
    actually reach the database, so a misconfigured DATABASE_URL fails
    loudly at startup instead of on the first real request."""
    if _pool is None:
        print("[db] DATABASE_URL not set — accounts/sessions won't work until it is "
              "(see .env.example). Everything else in the app still runs.")
        return
    try:
        _pool.open()
        with _conn() as c:
            c.execute("SELECT 1")
        print("[db] connected to Postgres")
    except Exception as e:
        print(f"[db] couldn't reach the database at startup: {e}")


# ---------------------------------------------------------------- users ----
class AuthError(Exception):
    pass


def _hash_password(password):
    return bcrypt.hashpw(password.encode("utf-8"), bcrypt.gensalt()).decode("utf-8")


_DUMMY_HASH = bcrypt.hashpw(b"not-a-real-password", bcrypt.gensalt()).decode("utf-8")


def _check_password(password, hashed):
    try:
        return bcrypt.checkpw(password.encode("utf-8"), hashed.encode("utf-8"))
    except ValueError:
        return False


def _public(user_row):
    return {
        "id": user_row["id"], "username": user_row["username"], "email": user_row["email"],
        "email_verified": bool(user_row["email_verified"]),
        # lets the UI skip the password box for OAuth-only accounts (never the hash itself)
        "has_password": bool(user_row.get("password_hash")),
    }


def create_user(username, email, password):
    username = (username or "").strip()
    email = (email or "").strip().lower()
    if not USERNAME_RE.match(username):
        raise AuthError("Username must be 3-20 characters: letters, numbers, underscore only.")
    if not EMAIL_RE.match(email):
        raise AuthError("That doesn't look like a valid email address.")
    weak = security.check_password(password, username, email)
    if weak:
        raise AuthError(weak)

    with _conn() as c:
        c.execute(
            "SELECT 1 FROM users WHERE lower(username) = lower(%s) OR lower(email) = lower(%s)",
            (username, email),
        )
        if c.fetchone():
            raise AuthError("That username or email is already taken.")
        c.execute(
            "INSERT INTO users (username, email, password_hash, created_at) VALUES (%s, %s, %s, %s) RETURNING id",
            (username, email, _hash_password(password), time.time()),
        )
        user_id = _fetch_row(c)["id"]
        c.execute(
            "INSERT INTO user_settings (user_id, updated_at) VALUES (%s, %s)",
            (user_id, time.time()),
        )
        c.execute("SELECT * FROM users WHERE id = %s", (user_id,))
        return _public(c.fetchone())


def authenticate(identifier, password):
    identifier = (identifier or "").strip()
    with _conn() as c:
        c.execute(
            "SELECT * FROM users WHERE lower(username) = lower(%s) OR lower(email) = lower(%s)",
            (identifier, identifier),
        )
        row = c.fetchone()
    # One message and one amount of work for "no such account", "wrong password" and "signs in with Google", so the
    # response never says which usernames or emails exist (a hash is computed even when there is nothing to check).
    stored = (row or {}).get("password_hash") or _DUMMY_HASH
    ok = _check_password(password, stored) and bool(row and row["password_hash"])
    if not ok:
        raise AuthError("Incorrect username/email or password. If you signed up with Google or Apple, use that button.")
    return _public(row)


def _unique_username_from(base):
    base = re.sub(r"[^A-Za-z0-9_]", "", base or "")[:20]
    if len(base) < 3:
        base = (base + "user")[:20].ljust(3, "0")
    with _conn() as c:
        candidate = base
        n = 0
        while True:
            c.execute("SELECT 1 FROM users WHERE lower(username) = lower(%s)", (candidate,))
            if not c.fetchone():
                return candidate
            n += 1
            suffix = str(n)
            candidate = base[: 20 - len(suffix)] + suffix


def find_or_create_oauth_user(provider, provider_id, email, name_hint=None):
    """provider: 'google' | 'apple'. Finds an existing account by that
    provider's id first; failing that, by email (links the provider to an
    existing password account, so either sign-in method works after that);
    failing that, creates a brand-new account.

    Google/Apple already verified the email themselves — an OAuth-created
    account starts pre-verified, no confirmation email needed. It also has
    no password (empty-string sentinel — an OAuth-only account has no
    password of its own until/unless the person later sets one from
    Settings, not built yet, tracked as a gap) until then."""
    email = (email or "").strip().lower()
    col = "google_id" if provider == "google" else "apple_id"
    # `col` only ever comes from the hardcoded ternary above — never from
    # `provider` directly — so the f-strings below are safe today. This
    # assert is defense-in-depth against that invariant quietly breaking
    # in a future refactor (e.g. a dict lookup keyed by `provider` without
    # noticing this function interpolates the result into raw SQL); a
    # security pass flagged the f-string shape as worth hardening even
    # though it verified safe as written.
    assert col in ("google_id", "apple_id")

    with _conn() as c:
        c.execute(f"SELECT * FROM users WHERE {col} = %s", (provider_id,))
        row = c.fetchone()
        if row:
            return _public(row)
        # a NEW sign-in needs an email (Apple sends it only the first time; a returning user was found above)
        if not email:
            raise AuthError("Your Google/Apple account didn't share an email address — can't sign in without one.")
        if not EMAIL_RE.match(email):
            raise AuthError("Google/Apple returned an email address that doesn't look valid.")

        c.execute("SELECT * FROM users WHERE lower(email) = lower(%s)", (email,))
        row = c.fetchone()
        if row:
            c.execute(f"UPDATE users SET {col} = %s WHERE id = %s", (provider_id, row["id"]))
            c.execute("SELECT * FROM users WHERE id = %s", (row["id"],))
            return _public(c.fetchone())

        username = _unique_username_from(name_hint or email.split("@")[0])
        c.execute(
            f"INSERT INTO users (username, email, password_hash, created_at, email_verified, {col}) "
            f"VALUES (%s, %s, '', %s, TRUE, %s) RETURNING id",
            (username, email, time.time(), provider_id),
        )
        user_id = _fetch_row(c)["id"]
        c.execute("INSERT INTO user_settings (user_id, updated_at) VALUES (%s, %s)", (user_id, time.time()))
        c.execute("SELECT * FROM users WHERE id = %s", (user_id,))
        # just_created lets the caller send a welcome email once, for a brand-new account only
        return {**_public(c.fetchone()), "just_created": True}


def change_password(user_id, current_password, new_password):
    with _conn() as c:
        c.execute("SELECT * FROM users WHERE id = %s", (user_id,))
        row = c.fetchone()
        if not row or not _check_password(current_password, row["password_hash"]):
            raise AuthError("Current password is incorrect.")
        weak = security.check_password(new_password, row["username"], row["email"])
        if weak:
            raise AuthError(weak)
        c.execute("UPDATE users SET password_hash = %s WHERE id = %s", (_hash_password(new_password), user_id))


def delete_account(user_id, password, confirm):
    """Permanently delete an account and everything hanging off it (Apple App
    Store Guideline 5.1.1(v) requires in-app deletion). Every table that
    references users does so ON DELETE CASCADE, so one DELETE removes sessions,
    settings, connected teams, predictions, tokens and activation events too.

    Re-authenticates first: the typed word "DELETE" always, plus the current
    password when the account has one (OAuth-only accounts have none)."""
    if (confirm or "").strip() != "DELETE":
        raise AuthError('Type DELETE to confirm.')
    with _conn() as c:
        c.execute("SELECT * FROM users WHERE id = %s", (user_id,))
        row = c.fetchone()
        if not row:
            raise AuthError("Account not found.")
        if row["password_hash"] and not _check_password(password or "", row["password_hash"]):
            raise AuthError("Password is incorrect.")
        c.execute("DELETE FROM users WHERE id = %s", (user_id,))


# ------------------------------------------------------------- sessions ----
def create_session(user_id):
    token = secrets.token_urlsafe(32)
    now = time.time()
    with _conn() as c:
        c.execute(
            "INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (%s, %s, %s, %s)",
            (security.hash_token(token), user_id, now, now + SESSION_TTL_SECONDS),   # only the hash is stored
        )
    return token


def get_user_by_session(token):
    if not token:
        return None
    with _conn() as c:
        c.execute(
            "SELECT u.* FROM sessions s JOIN users u ON u.id = s.user_id "
            "WHERE s.token IN (%s, %s) AND s.expires_at > %s",     # the plain form: sessions made before hashing
            (security.hash_token(token), token, time.time()),
        )
        row = c.fetchone()
    return _public(row) if row else None


_LAST_SEEN_MEMO = {}            # user_id -> epoch of the last write this process made
LAST_SEEN_EVERY_SECONDS = 24 * 3600


def touch_last_seen(user_id, now=None):
    """Record that this account opened the app, at most once a day per person (the monthly
    owner report counts who came back). Remembered per process so a busy day is one tiny write
    per person, not one per page load. Returns True if it wrote. Callers treat any failure as
    non-fatal: before the migration adds users.last_seen_at this just raises and is ignored."""
    now = now if now is not None else time.time()
    if now - _LAST_SEEN_MEMO.get(user_id, 0) < LAST_SEEN_EVERY_SECONDS:
        return False
    with _conn() as c:
        c.execute("UPDATE users SET last_seen_at = %s WHERE id = %s AND (last_seen_at IS NULL OR last_seen_at < %s)",
                  (now, user_id, now - LAST_SEEN_EVERY_SECONDS))
    _LAST_SEEN_MEMO[user_id] = now          # only after a successful write, so a failure retries next load
    return True


def add_waitlist(email, plan, now=None):
    """Put an email on the waitlist for a paid plan. Safe to repeat: the same email and plan is stored once.
    Returns True only when this call added a new row. Raises if the plan_waitlist migration hasn't been applied;
    the endpoint turns that into a friendly 503."""
    now = now if now is not None else time.time()
    with _conn() as c:
        c.execute("INSERT INTO plan_waitlist (email, plan, created_at) VALUES (%s, %s, %s) "
                  "ON CONFLICT DO NOTHING RETURNING email", (email, plan, now))
        return c.fetchone() is not None


def waitlist_counts():
    """{plan: number of people waiting}, e.g. {"manager": 4, "commissioner": 2}."""
    with _conn() as c:
        c.execute("SELECT plan, count(*) AS n FROM plan_waitlist GROUP BY plan")
        return {r["plan"]: int(r["n"]) for r in c.fetchall()}


# ------------------------------------------------------------- campaign tracking ----
def add_campaign_click(campaign, day, device):
    with _conn() as c:
        c.execute("INSERT INTO campaign_clicks (campaign, day, device, clicks) VALUES (%s, %s, %s, 1) "
                  "ON CONFLICT (campaign, day, device) DO UPDATE SET clicks = campaign_clicks.clicks + 1",
                  (campaign, day, device))


def set_signup_source(user_id, source):
    """First touch only: a source already saved is never overwritten."""
    with _conn() as c:
        c.execute("UPDATE users SET signup_source = %s WHERE id = %s AND signup_source IS NULL", (source, user_id))


def get_signup_source(user_id):
    with _conn() as c:
        c.execute("SELECT signup_source FROM users WHERE id = %s", (user_id,))
        row = c.fetchone()
        return row["signup_source"] if row else None


def campaign_stats(mature_before):
    """{campaign: {ios, other, signups, mature, returned}}. mature = accounts made before `mature_before`;
    returned = of those, seen again 7 or more days after signing up."""
    out = {}
    with _conn() as c:
        c.execute("SELECT campaign, device, sum(clicks) AS n FROM campaign_clicks GROUP BY campaign, device")
        for r in c.fetchall():
            out.setdefault(r["campaign"], {})[r["device"]] = int(r["n"])
        c.execute("SELECT signup_source, count(*) AS signups, count(*) FILTER (WHERE created_at < %s) AS mature, "
                  "count(*) FILTER (WHERE created_at < %s AND last_seen_at >= created_at + %s) AS returned "
                  "FROM users WHERE signup_source IS NOT NULL GROUP BY signup_source",
                  (mature_before, mature_before, 7 * 24 * 3600))
        for r in c.fetchall():
            out.setdefault(r["signup_source"], {}).update(
                signups=int(r["signups"]), mature=int(r["mature"]), returned=int(r["returned"]))
    return out


# --------------------------------------------------------- The Daily Drive scores ----
def save_drive_score(game_date, yards, tiers, user_id=None, device_hash=None, now=None):
    """Store one finished Daily Drive game. One score per (day, account) and per (day, device): a repeat is a no-op
    and the ORIGINAL row comes back. Returns (row, created) with row = {date, yards, tiers}. A signed-in player whose
    device already has an anonymous score for the day gets that row attached to their account instead of a second one.
    Raises if the daily_drive_scores migration hasn't been applied or the database is down; the endpoint turns that
    into a quiet 'stats unavailable'."""
    now = now if now is not None else time.time()
    with _conn() as c:
        c.execute("INSERT INTO daily_drive_scores (game_date, user_id, device_hash, yards, tiers, created_at) "
                  "VALUES (%s, %s, %s, %s, %s, %s) ON CONFLICT DO NOTHING RETURNING game_date, yards, tiers",
                  (game_date, user_id, device_hash, yards, list(tiers), now))
        row = c.fetchone()
        if row is not None:
            return _drive_row(row), True
        if user_id is not None and device_hash is not None:
            c.execute("UPDATE daily_drive_scores SET user_id = %s WHERE game_date = %s AND device_hash = %s "
                      "AND user_id IS NULL AND NOT EXISTS (SELECT 1 FROM daily_drive_scores "
                      "WHERE game_date = %s AND user_id = %s)", (user_id, game_date, device_hash, game_date, user_id))
        row = _find_drive_row(c, game_date, user_id, device_hash)
        return (_drive_row(row) if row else None), False


def _find_drive_row(c, game_date, user_id, device_hash):
    if user_id is not None:
        c.execute("SELECT game_date, yards, tiers FROM daily_drive_scores WHERE game_date = %s AND user_id = %s",
                  (game_date, user_id))
        row = c.fetchone()
        if row:
            return row
    if device_hash is not None:
        c.execute("SELECT game_date, yards, tiers FROM daily_drive_scores WHERE game_date = %s AND device_hash = %s",
                  (game_date, device_hash))
        return c.fetchone()
    return None


def _drive_row(row):
    return {"date": row["game_date"].isoformat(), "yards": int(row["yards"]), "tiers": [int(t) for t in row["tiers"]]}


def drive_day_yards(game_date, limit=200000):
    """Every saved score (yards only) for one day, for the community stats."""
    with _conn() as c:
        c.execute("SELECT yards FROM daily_drive_scores WHERE game_date = %s LIMIT %s", (game_date, limit))
        return [int(r["yards"]) for r in c.fetchall()]


def drive_leaderboard(game_date, limit=10):
    """Today's top signed-in players: [{name, yards, tiers}] best first, earliest finisher first on a tie. Anonymous
    (device-only) scores count toward ranks and averages but never appear by name. `tiers` is the spoiler-free drive
    (which play each answer was), shown as an emoji row on the board."""
    with _conn() as c:
        c.execute("SELECT u.username, s.yards, s.tiers FROM daily_drive_scores s JOIN users u ON u.id = s.user_id "
                  "WHERE s.game_date = %s ORDER BY s.yards DESC, s.created_at ASC LIMIT %s", (game_date, limit))
        return [{"name": r["username"], "yards": int(r["yards"]), "tiers": [int(t) for t in (r["tiers"] or [])]} for r in c.fetchall()]


def drive_my_day(game_date, user_id=None, device_hash=None):
    """This player's saved row for one day ({date, yards, tiers}) or None."""
    with _conn() as c:
        row = _find_drive_row(c, game_date, user_id, device_hash)
        return _drive_row(row) if row else None


def get_drive_puzzle(game_date):
    """The frozen puzzle for one day ({date, prompts}) or None. Raises if the table is missing or the DB is down."""
    with _conn() as c:
        c.execute("SELECT puzzle FROM daily_drive_puzzles WHERE game_date = %s", (game_date,))
        row = c.fetchone()
        return row["puzzle"] if row else None


def save_drive_puzzle(game_date, puzzle, now=None):
    """Freeze a day's puzzle the first time it is built. A second writer (another worker, a racing request) loses
    quietly and gets the stored one back, so every player sees the same seven prompts."""
    now = now if now is not None else time.time()
    with _conn() as c:
        c.execute("INSERT INTO daily_drive_puzzles (game_date, puzzle, created_at) VALUES (%s, %s, %s) "
                  "ON CONFLICT (game_date) DO NOTHING", (game_date, Jsonb(puzzle), now))
        c.execute("SELECT puzzle FROM daily_drive_puzzles WHERE game_date = %s", (game_date,))
        row = c.fetchone()
        return row["puzzle"] if row else puzzle


def drive_puzzle_prompts(since, before):
    """[(date, [{template, scope}])] of the stored days in [since, before): what the question rotation reads."""
    with _conn() as c:
        c.execute("SELECT game_date, (SELECT jsonb_agg(jsonb_build_object('template', x->>'template', 'scope', x->>'scope')) "
                  "FROM jsonb_array_elements(puzzle->'prompts') x) AS prompts "
                  "FROM daily_drive_puzzles WHERE game_date >= %s AND game_date < %s ORDER BY game_date", (since, before))
        return [(str(r["game_date"]), r["prompts"] or []) for r in c.fetchall()]


def add_drive_picks(game_date, picks):
    """Count one saved game's answers: picks = [(prompt_id, answer_id)]."""
    if not picks:
        return
    with _conn() as c:
        for prompt_id, answer_id in picks:
            c.execute("INSERT INTO daily_drive_picks (game_date, prompt_id, answer_id, n) VALUES (%s, %s, %s, 1) "
                      "ON CONFLICT (game_date, prompt_id, answer_id) DO UPDATE SET n = daily_drive_picks.n + 1",
                      (game_date, prompt_id, answer_id))


def drive_pick_counts(game_date):
    """{prompt_id: {answer_id: times named}} for one day."""
    out = {}
    with _conn() as c:
        c.execute("SELECT prompt_id, answer_id, n FROM daily_drive_picks WHERE game_date = %s", (game_date,))
        for r in c.fetchall():
            out.setdefault(r["prompt_id"], {})[r["answer_id"]] = int(r["n"])
    return out


def log_drive_miss(game_date, prompt_id, guess):
    """Count one rejected guess (already normalized by the caller)."""
    with _conn() as c:
        c.execute("INSERT INTO daily_drive_misses (game_date, prompt_id, guess, n) VALUES (%s, %s, %s, 1) "
                  "ON CONFLICT (game_date, prompt_id, guess) DO UPDATE SET n = daily_drive_misses.n + 1",
                  (game_date, prompt_id, guess))


def drive_misses(game_date, limit=300):
    """The most common rejected guesses for one day: [{prompt_id, guess, n}] most frequent first."""
    with _conn() as c:
        c.execute("SELECT prompt_id, guess, n FROM daily_drive_misses WHERE game_date = %s ORDER BY n DESC, guess "
                  "LIMIT %s", (game_date, limit))
        return [{"prompt_id": r["prompt_id"], "guess": r["guess"], "n": int(r["n"])} for r in c.fetchall()]


def drive_league_board(game_date, user_id):
    """Today's scores from Lineup Lab players who share a connected league with `user_id`, grouped by league:
    [{league_id, league_name, platform, players: [{user_id, name, yards, tiers}]}], each list best first. Leagues
    where nobody (including the caller) has played yet still come back, with an empty list."""
    with _conn() as c:
        c.execute("SELECT DISTINCT ON (platform, league_id) platform, league_id, league_name FROM connected_teams "
                  "WHERE user_id = %s ORDER BY platform, league_id, created_at", (user_id,))
        leagues = [dict(r) for r in c.fetchall()]
        if not leagues:
            return []
        c.execute("SELECT DISTINCT ct.platform, ct.league_id, u.id AS user_id, u.username, s.yards, s.tiers, s.created_at "
                  "FROM connected_teams ct JOIN daily_drive_scores s ON s.user_id = ct.user_id AND s.game_date = %s "
                  "JOIN users u ON u.id = ct.user_id "
                  "WHERE (ct.platform, ct.league_id) IN (SELECT platform, league_id FROM connected_teams WHERE user_id = %s)",
                  (game_date, user_id))
        rows = c.fetchall()
    out = []
    for lg in leagues:
        ps = [r for r in rows if r["platform"] == lg["platform"] and r["league_id"] == lg["league_id"]]
        ps.sort(key=lambda r: (-int(r["yards"]), r["created_at"]))
        out.append({"league_id": lg["league_id"], "league_name": lg["league_name"], "platform": lg["platform"],
                    "players": [{"user_id": r["user_id"], "name": r["username"], "yards": int(r["yards"]),
                                 "tiers": [int(t) for t in (r["tiers"] or [])]} for r in ps]})
    return out


def drive_history(user_id, limit=1000):
    """A signed-in player's saved scores, newest first: [{date, yards, tiers}]."""
    with _conn() as c:
        c.execute("SELECT game_date, yards, tiers FROM daily_drive_scores WHERE user_id = %s "
                  "ORDER BY game_date DESC LIMIT %s", (user_id, limit))
        return [_drive_row(r) for r in c.fetchall()]


def delete_session(token):
    with _conn() as c:
        c.execute("DELETE FROM sessions WHERE token IN (%s, %s)", (security.hash_token(token), token))


def delete_other_sessions(user_id, keep_token=None):
    """Signs the account out everywhere except `keep_token` (everywhere, with None). Returns how many ended."""
    with _conn() as c:
        c.execute("DELETE FROM sessions WHERE user_id = %s AND token NOT IN (%s, %s)",
                  (user_id, security.hash_token(keep_token), keep_token or ""))
        return c.rowcount


def purge_expired():
    """Housekeeping: expired sessions and one-time links are dead weight and a larger target."""
    with _conn() as c:
        c.execute("DELETE FROM sessions WHERE expires_at < %s", (time.time(),))
        c.execute("DELETE FROM verification_tokens WHERE expires_at < %s", (time.time(),))


# --------------------------------------------------------- email verification ----
def create_verification_token(user_id):
    token = secrets.token_urlsafe(32)
    now = time.time()
    with _conn() as c:
        # one live token per user per purpose — drop any earlier unused one
        c.execute("DELETE FROM verification_tokens WHERE user_id = %s AND purpose = 'verify'", (user_id,))
        c.execute(
            "INSERT INTO verification_tokens (token, user_id, purpose, created_at, expires_at) "
            "VALUES (%s, %s, 'verify', %s, %s)",
            (security.hash_token(token), user_id, now, now + VERIFY_TTL_SECONDS),
        )
    return token


def consume_verification_token(token):
    """Marks the token's user verified. Returns the public user record, or
    raises AuthError if the token is missing/expired/wrong purpose."""
    with _conn() as c:
        c.execute(
            "SELECT * FROM verification_tokens WHERE token IN (%s, %s) AND purpose = 'verify' AND expires_at > %s",
            (security.hash_token(token), token, time.time()),
        )
        row = c.fetchone()
        if not row:
            raise AuthError("That verification link is invalid or has expired.")
        c.execute("UPDATE users SET email_verified = TRUE WHERE id = %s", (row["user_id"],))
        c.execute("DELETE FROM verification_tokens WHERE token = %s", (row["token"],))
        c.execute("SELECT * FROM users WHERE id = %s", (row["user_id"],))
        return _public(c.fetchone())


# ------------------------------------------------------------ password reset ----
RESET_TTL_SECONDS = 60 * 60  # reset links expire in 1 hour (shorter than verify)


def create_reset_token(user_id):
    token = secrets.token_urlsafe(32)
    now = time.time()
    with _conn() as c:
        c.execute("DELETE FROM verification_tokens WHERE user_id = %s AND purpose = 'reset'", (user_id,))
        c.execute(
            "INSERT INTO verification_tokens (token, user_id, purpose, created_at, expires_at) "
            "VALUES (%s, %s, 'reset', %s, %s)",
            (security.hash_token(token), user_id, now, now + RESET_TTL_SECONDS),
        )
    return token


def reset_password(token, new_password):
    """Consumes a password-reset token and sets the new password. Raises
    AuthError if the token is invalid/expired or the password is too weak."""
    weak = security.check_password(new_password)
    if weak:
        raise AuthError(weak)
    with _conn() as c:
        c.execute(
            "SELECT * FROM verification_tokens WHERE token IN (%s, %s) AND purpose = 'reset' AND expires_at > %s",
            (security.hash_token(token), token, time.time()),
        )
        row = c.fetchone()
        if not row:
            raise AuthError("That reset link is invalid or has expired.")
        c.execute("UPDATE users SET password_hash = %s WHERE id = %s", (_hash_password(new_password), row["user_id"]))
        c.execute("DELETE FROM verification_tokens WHERE token = %s", (row["token"],))
        # a successful reset also invalidates every existing session — if
        # someone else had access to the account, this logs them out too
        c.execute("DELETE FROM sessions WHERE user_id = %s", (row["user_id"],))
        c.execute("SELECT * FROM users WHERE id = %s", (row["user_id"],))
        return _public(c.fetchone())


def get_user_by_email(email):
    with _conn() as c:
        c.execute("SELECT * FROM users WHERE lower(email) = lower(%s)", ((email or "").strip(),))
        row = c.fetchone()
    return _public(row) if row else None


# --------------------------------------------------------------- settings ----
# espn_swid/espn_s2 are ESPN session cookies — as sensitive as a login. They're
# encrypted at rest (engine/crypto.py) and NEVER round-tripped to the client;
# get_settings reports only whether each is set, not its value.
PLAIN_SETTINGS_FIELDS = ["espn_league_id", "scoring_preset", "theme"]
SECRET_SETTINGS_FIELDS = ["espn_swid", "espn_s2"]
SETTINGS_FIELDS = PLAIN_SETTINGS_FIELDS + SECRET_SETTINGS_FIELDS


def get_settings(user_id):
    with _conn() as c:
        c.execute("SELECT * FROM user_settings WHERE user_id = %s", (user_id,))
        row = c.fetchone()
    if not row:
        row = {}
    out = {f: row[f] if row else None for f in PLAIN_SETTINGS_FIELDS}
    out["espn_swid_set"] = bool(row and row["espn_swid"])
    out["espn_s2_set"] = bool(row and row["espn_s2"])
    out["active_team_id"] = row["active_team_id"] if row else None
    return out


def get_espn_secrets(user_id):
    """Decrypted ESPN cookies for actually making a request — internal use
    only, never returned from an API endpoint."""
    with _conn() as c:
        c.execute("SELECT espn_swid, espn_s2 FROM user_settings WHERE user_id = %s", (user_id,))
        row = c.fetchone()
    if not row:
        return None, None
    return crypto.decrypt(row["espn_swid"]), crypto.decrypt(row["espn_s2"])


def update_settings(user_id, updates):
    fields = {k: v for k, v in updates.items() if k in SETTINGS_FIELDS}
    if not fields:
        return get_settings(user_id)
    for k in SECRET_SETTINGS_FIELDS:
        if k in fields:
            fields[k] = crypto.encrypt(fields[k]) if fields[k] else None
    # `fields` keys are already filtered to SETTINGS_FIELDS above; composing
    # them as identifiers (rather than an f-string) keeps the query typed as
    # a real SQL object instead of an arbitrary str.
    set_clause = sql.SQL(", ").join(sql.SQL("{} = %s").format(sql.Identifier(k)) for k in fields)
    with _conn() as c:
        c.execute(
            sql.SQL("UPDATE user_settings SET {}, updated_at = %s WHERE user_id = %s").format(set_clause),
            (*fields.values(), time.time(), user_id),
        )
    return get_settings(user_id)


# ---------------------------------------------------------- connected teams ----
def list_connected_teams(user_id):
    with _conn() as c:
        c.execute("SELECT * FROM connected_teams WHERE user_id = %s ORDER BY created_at", (user_id,))
        rows = c.fetchall()
        c.execute("SELECT active_team_id FROM user_settings WHERE user_id = %s", (user_id,))
        active = c.fetchone()
    active_id = active["active_team_id"] if active else None
    return [dict(r, active=(r["id"] == active_id)) for r in rows]


def add_connected_team(user_id, platform, league_id, roster_id, team_name, league_name=None, avatar_url=None):
    """Upsert: reconnecting the same (user, platform, league, roster) just
    refreshes the name/avatar rather than creating a duplicate row."""
    with _conn() as c:
        c.execute(
            "INSERT INTO connected_teams "
            "(user_id, platform, league_id, league_name, roster_id, team_name, avatar_url, created_at) "
            "VALUES (%s, %s, %s, %s, %s, %s, %s, %s) "
            "ON CONFLICT (user_id, platform, league_id, roster_id) "
            "DO UPDATE SET team_name = EXCLUDED.team_name, league_name = EXCLUDED.league_name, "
            "avatar_url = EXCLUDED.avatar_url",
            (user_id, platform, league_id, league_name, roster_id, team_name, avatar_url, time.time()),
        )
        c.execute(
            "SELECT * FROM connected_teams WHERE user_id=%s AND platform=%s AND league_id=%s AND roster_id=%s",
            (user_id, platform, league_id, roster_id),
        )
        team = _fetch_row(c)
        # first team a user connects becomes active automatically
        c.execute("SELECT active_team_id FROM user_settings WHERE user_id = %s", (user_id,))
        current_active = c.fetchone()
        if current_active and current_active["active_team_id"] is None:
            c.execute("UPDATE user_settings SET active_team_id = %s WHERE user_id = %s", (team["id"], user_id))
    return dict(team)


def remove_connected_team(user_id, team_id):
    with _conn() as c:
        c.execute("SELECT * FROM connected_teams WHERE id = %s AND user_id = %s", (team_id, user_id))
        row = c.fetchone()
        if not row:
            raise AuthError("Team not found.")
        # capture this BEFORE deleting — the FK's ON DELETE SET NULL on
        # user_settings.active_team_id fires as part of the DELETE itself,
        # so checking after would always see NULL already
        c.execute("SELECT active_team_id FROM user_settings WHERE user_id = %s", (user_id,))
        active_before = c.fetchone()
        was_active = bool(active_before and active_before["active_team_id"] == team_id)

        c.execute("DELETE FROM connected_teams WHERE id = %s", (team_id,))

        if was_active:
            c.execute(
                "SELECT id FROM connected_teams WHERE user_id = %s ORDER BY created_at LIMIT 1", (user_id,)
            )
            fallback = c.fetchone()
            c.execute("UPDATE user_settings SET active_team_id = %s WHERE user_id = %s",
                      (fallback["id"] if fallback else None, user_id))


def set_active_team(user_id, team_id):
    with _conn() as c:
        c.execute("SELECT 1 FROM connected_teams WHERE id = %s AND user_id = %s", (team_id, user_id))
        if not c.fetchone():
            raise AuthError("Team not found.")
        c.execute("UPDATE user_settings SET active_team_id = %s WHERE user_id = %s", (team_id, user_id))


def get_active_team(user_id):
    with _conn() as c:
        c.execute(
            "SELECT ct.* FROM user_settings s JOIN connected_teams ct ON ct.id = s.active_team_id "
            "WHERE s.user_id = %s", (user_id,)
        )
        row = c.fetchone()
    return dict(row) if row else None


# ----------------------------------------------------- track record -------
# "How often has this app's own START call actually been right" — logged
# at the moment a real decision is shown to a signed-in user (see
# server.py's /api/startsit), graded later against real published stats
# (see resolve_predictions, called from refresh_scheduler.py), never
# simulated or backfilled. A week with no resolved rows yet just doesn't
# count toward the record — that's the honest state, not an error.
def log_predictions(user_id, players, kind="startsit", scoring=None):
    """`players`: the full comparison group from one Start/Sit run, each a
    dict with player_id/player_display_name/position/tier/confidence/PROJ/
    season/week already resolved by the caller. One comparison_id ties the
    whole group together so resolution can ask "who in this group actually
    scored the most", not just "was this one player's tier right in
    isolation" (a lone SIT call has nothing to be graded against otherwise).
    Silently no-ops on an empty or single-player group — nothing to compare."""
    if len(players) < 2:
        return
    comparison_id = str(uuid.uuid4())
    now = time.time()
    rows = [
        (
            user_id, comparison_id, kind, p["season"], p["week"], p["player_id"],
            p.get("player_display_name"), p.get("position"), p.get("tier") or "BORDERLINE",
            p.get("confidence"), p.get("PROJ"), Jsonb(scoring) if scoring else None, now,
        )
        for p in players
    ]
    with _conn() as c:
        c.executemany(
            "INSERT INTO predictions (user_id, comparison_id, kind, season, week, player_id, "
            "player_display_name, position, tier, confidence, proj_pts, scoring, created_at) "
            "VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)",
            rows,
        )


def comparison_logged(user_id, season, week, player_ids, scoring=None):
    """True when this user's track record already holds this exact player set for the week and scoring format."""
    want = {str(x) for x in player_ids}
    with _conn() as c:
        rows = c.execute(
            "SELECT comparison_id, player_id, scoring FROM predictions "
            "WHERE user_id = %s AND kind = 'startsit' AND season = %s AND week = %s",
            (user_id, season, week),
        ).fetchall()
    groups = {}
    for r in rows:
        got = r["scoring"]
        if isinstance(got, str):
            got = json.loads(got)
        if (got or None) == (scoring or None):
            groups.setdefault(r["comparison_id"], set()).add(str(r["player_id"]))
    return want in groups.values()


# ----------------------------------------------------------- activation ----
# The one event behind LineUp Lab's activation metric (see
# sql/activation_rate.sql): a signed-in user got at least one real Trade
# Finder suggestion for their own connected league. Recorded server-side by
# /api/trade-finder, never from the browser, so it can't be forged and the
# ownership/non-empty checks are the same code that produced the result.
ACTIVATION_EVENTS = {"trade_finder_result_viewed"}


def record_activation_event(user_id, event_name, league_id):
    """First occurrence only per (user, league, event) — the table's UNIQUE
    constraint plus ON CONFLICT DO NOTHING keeps repeat views from inflating
    the metric. Epoch-seconds float for occurred_at, matching created_at on
    every other table here. Raises if the table doesn't exist yet (the
    migration in migrations/ is applied separately); callers must treat a
    failure here as non-fatal."""
    if event_name not in ACTIVATION_EVENTS:
        raise ValueError(f"unknown activation event: {event_name}")
    with _conn() as c:
        c.execute(
            "INSERT INTO activation_events (user_id, event_name, league_id, occurred_at) "
            "VALUES (%s, %s, %s, %s) ON CONFLICT (user_id, league_id, event_name) DO NOTHING",
            (user_id, event_name, str(league_id), time.time()),
        )


def pending_resolution_groups():
    """Distinct (season, week, scoring) combinations with at least one
    still-unresolved prediction — so a caller (see tools.resolve_track_record)
    only has to recompute one real actual-points lookup per distinct group,
    not once per logged row."""
    with _conn() as c:
        c.execute("SELECT DISTINCT season, week, scoring FROM predictions WHERE resolved_at IS NULL")
        return c.fetchall()


def resolve_predictions(season, week, actual_fpts_by_player):
    """Grade every still-unresolved prediction for one real, already-played
    week against `actual_fpts_by_player` (player_id -> real fpts, sourced
    from the same weekly stats the rest of the app scores off of — see
    engine/board.py). Per comparison_id group: the group's real winner is
    whoever actually scored the most of the players that data covers (a
    player with no real stats that week — bye, DNP — is left out of the
    "who won" comparison entirely, not treated as a real 0); every row
    tiered START is correct iff it's tied for that real max. Returns how
    many rows got resolved, so a caller can log/skip silently on 0."""
    with _conn() as c:
        c.execute(
            "SELECT id, comparison_id, player_id, tier FROM predictions "
            "WHERE season = %s AND week = %s AND resolved_at IS NULL",
            (season, week),
        )
        pending = c.fetchall()
        if not pending:
            return 0

        by_group = {}
        for row in pending:
            by_group.setdefault(row["comparison_id"], []).append(row)

        now = time.time()
        resolved = 0
        # Callers only grade a week that's already over (see
        # tools.resolve_track_record). Once that week's stats exist at all, a
        # player with no row in them didn't play — he never will have one, so
        # waiting on him kept his row (and, for a pair, the whole group)
        # "pending" forever and re-queried every scheduler tick. Those rows
        # are closed as void: resolved, with actual_pts and was_correct left
        # NULL so they count as neither right nor wrong. An empty stats dict
        # means the week's stats aren't published yet, so nothing is voided.
        stats_published = bool(actual_fpts_by_player)

        def void(rows):
            for r in rows:
                c.execute(
                    "UPDATE predictions SET resolved_at = %s, actual_pts = NULL, was_correct = NULL WHERE id = %s",
                    (now, r["id"]),
                )
            return len(rows)

        for group_rows in by_group.values():
            scored = [(r, actual_fpts_by_player[r["player_id"]])
                      for r in group_rows if r["player_id"] in actual_fpts_by_player]
            unscored = [r for r in group_rows if r["player_id"] not in actual_fpts_by_player]
            if len(scored) < 2:
                # not enough of this group has real stats to call a winner
                if stats_published:
                    resolved += void(group_rows)
                continue
            group_best = max(pts for _, pts in scored)
            for r, pts in scored:
                was_correct = (r["tier"] == "START") and pts >= group_best - 1e-9
                c.execute(
                    "UPDATE predictions SET resolved_at = %s, actual_pts = %s, was_correct = %s WHERE id = %s",
                    (now, pts, was_correct, r["id"]),
                )
                resolved += 1
            resolved += void(unscored)
        return resolved


def get_track_record(user_id):
    """Real, resolved-only accuracy: of every START call this user's app
    has actually made and that has since been graded against a real
    played week, how many were the group's real top scorer. `pending`
    is how many more calls are logged but still waiting on that week's
    stats — surfaced so the UI can say "N more decisions still pending"
    instead of quietly excluding them, which would read as a smaller
    (and more flattering) sample than what's actually been called."""
    with _conn() as c:
        c.execute(
            # was_correct IS NOT NULL leaves out void calls (the player didn't
            # play that week — see resolve_predictions), which are neither
            # right nor wrong.
            "SELECT COUNT(*) AS n, COUNT(*) FILTER (WHERE was_correct) AS correct "
            "FROM predictions WHERE user_id = %s AND tier = 'START' AND resolved_at IS NOT NULL "
            "AND was_correct IS NOT NULL",
            (user_id,),
        )
        resolved = _fetch_row(c)
        c.execute(
            "SELECT COUNT(*) AS n FROM predictions "
            "WHERE user_id = %s AND tier = 'START' AND resolved_at IS NULL",
            (user_id,),
        )
        pending = _fetch_row(c)["n"]
        c.execute(
            "SELECT season, week, player_display_name, position, actual_pts, proj_pts, was_correct "
            "FROM predictions WHERE user_id = %s AND tier = 'START' AND resolved_at IS NOT NULL "
            "AND was_correct IS NOT NULL ORDER BY resolved_at DESC LIMIT 10",
            (user_id,),
        )
        recent = c.fetchall()
    return {
        "resolved": resolved["n"], "correct": resolved["correct"],
        "accuracy_pct": round(100 * resolved["correct"] / resolved["n"], 1) if resolved["n"] else None,
        "pending": pending, "recent": recent,
    }


init_db()


# ------------------------------------------------- pre-game projections ----
# The durable copy behind engine/pregame.py. Both calls raise until the migration is applied; the caller handles that.
def load_pregame_projections(store_key):
    """{player_id: points} frozen for one week and scoring."""
    with _conn() as c:
        c.execute("SELECT player_id, points FROM pregame_projections WHERE store_key = %s", (store_key,))
        return {r["player_id"]: r["points"] for r in c.fetchall()}


def save_pregame_projections(rows):
    """rows: (store_key, player_id, points, recorded_at, kickoff_at). A value computed at or after kickoff is dropped,
    and a stored one is only replaced by a later value that is still from before kickoff."""
    rows = [r for r in rows if r[3] < r[4]]
    if not rows:
        return
    with _conn() as c:
        c.executemany(
            "INSERT INTO pregame_projections (store_key, player_id, points, recorded_at, kickoff_at) "
            "VALUES (%s, %s, %s, %s, %s) "
            "ON CONFLICT (store_key, player_id) DO UPDATE SET points = EXCLUDED.points, "
            "recorded_at = EXCLUDED.recorded_at, kickoff_at = EXCLUDED.kickoff_at "
            "WHERE EXCLUDED.recorded_at < pregame_projections.kickoff_at "
            "AND EXCLUDED.recorded_at >= pregame_projections.recorded_at",
            rows,
        )


def capture_targets(limit=500):
    """Connected teams for the pre-kickoff capture job (platform, league_id, roster_id, user_id, saved scoring preset),
    each account's active team first, then by when the account last opened the app."""
    query = ("SELECT ct.platform, ct.league_id, ct.roster_id, ct.user_id, s.scoring_preset "
             "FROM connected_teams ct JOIN users u ON u.id = ct.user_id "
             "LEFT JOIN user_settings s ON s.user_id = ct.user_id "
             "ORDER BY CASE WHEN s.active_team_id = ct.id THEN 0 ELSE 1 END, {} DESC LIMIT %s")
    try:
        with _conn() as c:
            c.execute(query.format("COALESCE(u.last_seen_at, u.created_at)"), (limit,))
            return [dict(r) for r in c.fetchall()]
    except psycopg.errors.UndefinedColumn:          # the owner-report migration (users.last_seen_at) is not applied
        with _conn() as c:
            c.execute(query.format("ct.created_at"), (limit,))
            return [dict(r) for r in c.fetchall()]


# ---------------------------------------------------------------- push devices (iOS app) ----
def save_push_device(user_id, token, environment, drive_reminder=True):
    """Store (or move to this account) an iOS device's APNs token. A token belongs to one device, so it is the key."""
    now = time.time()
    with _conn() as c:
        c.execute(
            "INSERT INTO push_devices (token, user_id, platform, environment, drive_reminder, lineup_alerts, created_at, updated_at) "
            "VALUES (%s, %s, 'ios', %s, %s, TRUE, %s, %s) "
            "ON CONFLICT (token) DO UPDATE SET user_id = EXCLUDED.user_id, environment = EXCLUDED.environment, "
            "drive_reminder = EXCLUDED.drive_reminder, updated_at = EXCLUDED.updated_at",
            (token, user_id, environment, bool(drive_reminder), now, now),
        )


def delete_push_device(token, user_id=None):
    with _conn() as c:
        if user_id is None:
            c.execute("DELETE FROM push_devices WHERE token = %s", (token,))
        else:
            c.execute("DELETE FROM push_devices WHERE token = %s AND user_id = %s", (token, user_id))


def push_devices_for_reminder():
    """[{token, environment, user_id}] for every device that wants the daily Daily Drive reminder."""
    with _conn() as c:
        c.execute("SELECT token, environment, user_id FROM push_devices WHERE drive_reminder")
        return [dict(r) for r in c.fetchall()]


def push_devices_for_user(user_id):
    with _conn() as c:
        c.execute("SELECT token, environment, user_id FROM push_devices WHERE user_id = %s AND lineup_alerts", (user_id,))
        return [dict(r) for r in c.fetchall()]


def users_who_played(game_date):
    """Set of user ids with a saved Daily Drive score on `game_date`."""
    with _conn() as c:
        c.execute("SELECT user_id FROM daily_drive_scores WHERE game_date = %s AND user_id IS NOT NULL", (game_date,))
        return {r["user_id"] for r in c.fetchall()}


# ---------------------------------------------------------------- trade alerts ----
# One row per (account, league, trade); the UNIQUE key is what makes "the same trade is never notified twice" true
# even when two requests sync at once. Needs migrations/20261218000000_trade_notifications.sql.
def league_has_trade_alerts(user_id, league_id):
    """True once this account's first sync of the league FINISHED (the 'baseline' row, written last, exists)."""
    with _conn() as c:
        c.execute("SELECT 1 FROM trade_notifications WHERE user_id = %s AND league_id = %s AND kind = 'baseline' LIMIT 1",
                  (user_id, str(league_id)))
        return c.fetchone() is not None


def add_trade_notification(user_id, ev, read=False, now=None):
    """Record one event. Returns True only when it is NEW for this account (a repeat is a silent no-op)."""
    now = now if now is not None else time.time()
    with _conn() as c:
        c.execute(
            "INSERT INTO trade_notifications (user_id, league_id, platform, trade_id, kind, involves_me, title, body, "
            "payload, trade_at, created_at, read_at) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s) "
            "ON CONFLICT (user_id, league_id, trade_id) DO NOTHING",
            (user_id, str(ev["league_id"]), ev.get("platform") or "sleeper", str(ev["trade_id"]), ev["kind"],
             bool(ev.get("involves_me")), ev.get("title") or "", ev.get("body") or "",
             json.dumps(ev.get("payload") or {}), ev.get("trade_at"), now, now if read else None),
        )
        return c.rowcount == 1


def list_trade_notifications(user_id, limit=30):
    with _conn() as c:
        c.execute("SELECT id, league_id, platform, trade_id, kind, involves_me, title, body, payload, trade_at, created_at, read_at "
                  "FROM trade_notifications WHERE user_id = %s AND kind <> 'baseline' "
                  "ORDER BY (read_at IS NULL) DESC, created_at DESC, id DESC LIMIT %s", (user_id, int(limit)))
        rows = [dict(r) for r in c.fetchall()]
    for r in rows:
        try:
            r["payload"] = json.loads(r["payload"] or "{}")
        except ValueError:
            r["payload"] = {}
        r["involves_me"] = bool(r["involves_me"])
    return rows


def count_unread_trade_notifications(user_id):
    """Every unread alert, not just the ones inside the newest-N list."""
    with _conn() as c:
        c.execute("SELECT count(*) AS n FROM trade_notifications WHERE user_id = %s AND kind <> 'baseline' AND read_at IS NULL",
                  (user_id,))
        row = c.fetchone()
        return int((row["n"] if isinstance(row, dict) else row[0]) or 0)


def expire_trade_offers(user_id, league_id, pending_ids, now=None):
    """Mark a league's unread 'offer' rows read once their trade is no longer in the pending feed. Returns how many."""
    now = now if now is not None else time.time()
    ids = [str(i) for i in (pending_ids or [])]
    sql = ("UPDATE trade_notifications SET read_at = %s WHERE user_id = %s AND league_id = %s AND kind = 'offer' "
           "AND read_at IS NULL")
    params = [now, user_id, str(league_id)]
    if ids:
        sql += " AND trade_id NOT IN (" + ",".join(["%s"] * len(ids)) + ")"
        params += ids
    with _conn() as c:
        c.execute(sql, tuple(params))
        return c.rowcount


def mark_trade_notifications_read(user_id, ids=None, now=None):
    """Mark the given notification ids (or every unread one when ids is None) read. Returns how many changed."""
    now = now if now is not None else time.time()
    with _conn() as c:
        if ids is None:
            c.execute("UPDATE trade_notifications SET read_at = %s WHERE user_id = %s AND read_at IS NULL", (now, user_id))
        else:
            ids = [int(i) for i in ids][:200]
            if not ids:
                return 0
            marks = ",".join(["%s"] * len(ids))
            c.execute(f"UPDATE trade_notifications SET read_at = %s WHERE user_id = %s AND read_at IS NULL AND id IN ({marks})",
                      (now, user_id, *ids))
        return c.rowcount
