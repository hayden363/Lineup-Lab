"""
FANTASY APP — API SERVER
=========================
FastAPI wrapper around the engine/ package. Serves JSON to the frontend
in static/ and hosts that frontend itself (single-process, single-command
local app).

RUN:
    source .venv/bin/activate
    uvicorn server:app --reload --port 8420

Then open http://localhost:8420

SECURITY POSTURE (see README for the full writeup):
  - bcrypt password hashing, cryptographically random session tokens
  - httponly + SameSite=Lax session cookies, auto-`Secure` when served over https
  - ESPN cookies encrypted at rest (engine/crypto.py), never echoed back to the client
  - rate limiting on auth endpoints (login/signup/resend/forgot-password/
    reset-password) and on expensive ones (refresh, which also needs sign-in,
    and per-player news) so a public launch isn't wide open to abuse
  - standard hardening response headers (nosniff, frame-deny, referrer policy)
  - no wildcard CORS — this process serves its own frontend, same-origin only
  - parameterized SQL everywhere (see engine/db.py); no string-built queries
  - this is a LAN-local dev app, not TLS-terminated — see README before
    exposing it beyond your own network
"""

import concurrent.futures
import copy
import datetime
import hashlib
import html
import json
import threading
import math
import os
import re
import secrets
import time
from collections import defaultdict, deque
from contextlib import asynccontextmanager
from typing import Any, Dict, List, Optional
from urllib.parse import urlparse

import requests
from fastapi import BackgroundTasks, Depends, FastAPI, HTTPException, Query, Request, Response
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import FileResponse, HTMLResponse, PlainTextResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field, field_validator

from engine import chat as chat_layer
from engine import correlation
from engine import daily_drive
from engine import daily_drive_history_snapshot as dd_history_snapshot
from engine import daily_drive_pool
from engine import daily_drive_scores as dd_scores
from engine import dd_names
from engine import dd_stadium
from engine import dd_vault
from engine import data as data_layer
from engine import db
from engine import stats_api
from engine import espn as espn_layer
from engine import external_projections as external_projections_layer
from engine import league_trades as league_trades_layer
from engine import trade_alerts as trade_alerts_layer
from engine import my_league as my_league_layer
from engine import boxscore as boxscore_layer
from engine import mock_draft
from engine import campaigns as campaigns_layer
from engine import heycatch
from engine import schemas
from engine import live_scores as live_scores_layer
from engine import myteam_live as myteam_live_layer
from engine import win_prob as win_prob_layer
from engine import waitlist as waitlist_layer
from engine import locks
from engine.flight import FLIGHT
from engine.imgshrink import shrink as shrink_image
from engine import waivers as waivers_layer
from engine import lineup_advisor
from engine import labs_choice
from engine import game_center as game_center_layer
from engine import ros_projection
from engine import sample_league
from engine import startsit_ai
from engine import mail as mail_layer
from engine import security
from engine import news as news_layer
from engine import oauth as oauth_layer
from engine import projection_blend
from engine import push as push_layer
from engine import refresh_scheduler
from engine import sleeper as sleeper_layer
from engine import bracket as bracket_layer
from engine import tools
from engine.advanced import ADVANCED_COLS
from engine.profile import upcoming_week
from engine.board import (POSITIONS, build_board, overall_board, load_bundle, matchup_multiplier,
                           player_detail, project_vs, search_players)
from engine.metrics import WEIGHTS
from engine.scoring import PRESETS


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Weekly-refresh automation (see engine/refresh_scheduler.py) — starts
    # a background task that periodically force-refreshes the board data
    # so it's never more than REFRESH_INTERVAL_HOURS stale, without
    # needing a separate cron job/launchd plist. Cancelled cleanly on
    # shutdown rather than left to die mid-fetch.
    task = refresh_scheduler.start()
    try:
        db.purge_expired()      # expired sessions and one-time links are not kept around
    except Exception as e:
        print(f"[db] housekeeping skipped: {e}")
    threading.Thread(target=dd_names.all_names, daemon=True, name="dd-names-warm").start()   # build the typeahead list once, off the startup path
    news_layer.warm()   # fill the news cache in the background so the first visitor isn't the one waiting
    push_layer.start_reminder_loop(db, daily_drive.today_et)   # iOS app: daily Daily Drive reminder (off unless APNs is set)
    try:
        yield
    finally:
        task.cancel()


app = FastAPI(title="Lineup Lab API", lifespan=lifespan)


@app.exception_handler(Exception)
async def unhandled_error(request: Request, exc: Exception):
    """An unexpected failure answers with a plain message: no stack trace, file path or SQL ever reaches a client."""
    print(f"[error] {request.method} {request.url.path}: {type(exc).__name__}: {exc}")
    return PlainTextResponse("Something went wrong on our side.", status_code=500)
# Nothing here was being compressed before — app.js/style.css (~190KB
# combined) and every JSON board response went over the wire raw. gzip
# shrinks text/JSON/JS/CSS by roughly 70-80%; skips anything already
# under 500 bytes (not worth the CPU) and doesn't touch images (already
# compressed formats, gzipping them again just wastes CPU for ~0 gain).
app.add_middleware(GZipMiddleware, minimum_size=500)

SESSION_COOKIE = "eb_session"


# ------------------------------------------------------------- security ----
# Read-only endpoints whose answer is the same for every signed-out visitor
# (the Big Board, a player card, the app's config). Letting a CDN or the
# browser hold them for a few minutes takes most read traffic off the app.
_PUBLIC_CACHE_PATHS = ("/api/meta", "/api/board", "/api/v1/stats/teams", "/api/v1/stats/players", "/api/v1/stats/awards")
_PUBLIC_CACHE_PLAYER = re.compile(r"^/api/player/[^/]+$")
PUBLIC_CACHE_CONTROL = "public, max-age=60, s-maxage=300, stale-while-revalidate=600"


def _public_cache_headers(request: Request, response: Response) -> None:
    """Cache-Control for the endpoints above, only for a signed-out GET that
    succeeded. Anyone with a session cookie gets no caching header at all: their
    answer depends on their saved scoring and must never be stored or shared.
    Vary: Cookie keeps a shared cache from handing one kind of answer to the other."""
    path = request.url.path
    if request.method != "GET" or response.status_code != 200:
        return
    if path not in _PUBLIC_CACHE_PATHS and not _PUBLIC_CACHE_PLAYER.match(path):
        return
    response.headers.append("Vary", "Cookie")
    if SESSION_COOKIE not in request.cookies and "cache-control" not in response.headers:
        response.headers["Cache-Control"] = PUBLIC_CACHE_CONTROL


MAX_BODY_BYTES = 1_000_000
_UNSAFE = {"POST", "PUT", "PATCH", "DELETE"}


@app.middleware("http")
async def request_guard(request: Request, call_next):
    """Refuses oversized bodies and cross-site state changes before any endpoint runs. SameSite=Lax already keeps the
    session cookie off cross-site POSTs; the Origin check is the second lock."""
    if request.method in _UNSAFE and request.url.path.startswith("/api/"):
        try:
            too_big = int(request.headers.get("content-length") or 0) > MAX_BODY_BYTES
        except ValueError:
            too_big = True
        if too_big:
            return PlainTextResponse("Request too large.", status_code=413)
        if SESSION_COOKIE in request.cookies and not security.same_origin(request.headers, request.headers.get("host")):
            security.audit("cross_site_blocked", path=request.url.path)
            return PlainTextResponse("Cross-site request blocked.", status_code=403)
    return await call_next(request)


@app.middleware("http")
async def security_headers(request: Request, call_next):
    t0 = time.perf_counter()
    try:
        response = await call_next(request)
    except Exception:
        # log the failed /api/ request too, then re-raise — never swallow
        if request.url.path.startswith("/api/"):
            print(f"[req] method={request.method} path={request.url.path} "
                  f"status=500 ms={int((time.perf_counter() - t0) * 1000)}")
        raise
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
    response.headers["Permissions-Policy"] = "geolocation=(), camera=(), microphone=()"
    # a strict CSP blocks injected-script XSS even if a data value somehow
    # slipped past escaping. The one outside script is HeyCatch's analytics SDK
    # (static/heycatch.js): only its own folder on esm.sh, not that whole host,
    # which serves every npm package. It sends its events to in.heycatch.ai.
    response.headers["Content-Security-Policy"] = (
        "default-src 'self'; img-src 'self' https: data:; "
        "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; "
        "font-src 'self' https://fonts.gstatic.com; "
        "script-src 'self' https://esm.sh/@heycatch/; connect-src 'self' https://in.heycatch.ai; frame-ancestors 'none'; "
        "base-uri 'self'; form-action 'self'; object-src 'none'"
    )
    response.headers["Cross-Origin-Opener-Policy"] = "same-origin"
    response.headers["Cross-Origin-Resource-Policy"] = "same-origin"
    response.headers["X-Permitted-Cross-Domain-Policies"] = "none"
    # anything account-shaped must never sit in a browser or CDN cache (the public board paths set their own)
    if request.url.path.startswith(("/api/auth", "/api/account", "/api/settings", "/api/myteam")):
        response.headers["Cache-Control"] = "no-store"
    # Real gap found in a security pass: this was missing entirely. Only
    # meaningful (and only sent) once actually served over https — same
    # scheme check the session/OAuth-state cookies already use to decide
    # `Secure` — so plain local dev over http is unaffected. No `preload`:
    # that's a real, harder-to-reverse commitment (submission to browsers'
    # baked-in preload list) worth a deliberate decision, not a default.
    if request.url.scheme == "https":
        response.headers["Strict-Transport-Security"] = "max-age=31536000; includeSubDomains"
    _public_cache_headers(request, response)
    # request timing: path only (never the query string — league ids must
    # not reach logs); /api/ only so /healthz and static files stay quiet
    if request.url.path.startswith("/api/"):
        print(f"[req] method={request.method} path={request.url.path} "
              f"status={response.status_code} ms={int((time.perf_counter() - t0) * 1000)}")
    return response


# simple in-memory sliding-window rate limiter for the sensitive auth
# endpoints (login/signup/resend/forgot-password) — a single process, local
# app doesn't need a distributed limiter; this is enough to blunt brute
# forcing without adding a dependency
_RATE_BUCKETS: Dict[str, deque] = defaultdict(deque)


def rate_limit(key_prefix: str, limit: int, window_seconds: int):
    def dep(request: Request):
        client_ip = security.client_ip(request)
        key = f"{key_prefix}:{client_ip}"
        now = time.time()
        bucket = _RATE_BUCKETS[key]
        while bucket and now - bucket[0] > window_seconds:
            bucket.popleft()
        if len(bucket) >= limit:
            security.audit("rate_limited", bucket=key_prefix, ip=client_ip)
            raise HTTPException(429, "Too many attempts — wait a bit and try again.")
        bucket.append(now)
        if len(_RATE_BUCKETS) > 5000:                      # a flood of one-off addresses must not grow memory forever
            for k in [k for k, q in _RATE_BUCKETS.items() if not q or now - q[-1] > 3600]:
                _RATE_BUCKETS.pop(k, None)
    return dep


login_rate_limit = rate_limit("login", limit=10, window_seconds=5 * 60)
signup_rate_limit = rate_limit("signup", limit=5, window_seconds=15 * 60)
mail_rate_limit = rate_limit("mail", limit=3, window_seconds=10 * 60)
oauth_rate_limit = rate_limit("oauth", limit=15, window_seconds=5 * 60)
# reset_password's token is a cryptographically random 256-bit
# secrets.token_urlsafe(32) (see engine/db.py) — not brute-forceable
# regardless — this is defense-in-depth, same reasoning as the other
# auth endpoints above.
reset_rate_limit = rate_limit("reset", limit=10, window_seconds=15 * 60)
# /api/refresh force-refetches everything (nflverse weekly stats, full
# play-by-play, NGS, schedule, snap counts — real network I/O, several
# seconds of work). It needs a signed-in account, each address gets a few
# tries, and api_refresh itself does the work at most once per
# REFRESH_MIN_GAP however many people ask. The nightly refresh does not come
# through here (engine/refresh_scheduler.py calls load_bundle directly).
refresh_rate_limit = rate_limit("refresh", limit=3, window_seconds=10 * 60)
REFRESH_MIN_GAP = 10 * 60
_LAST_REFRESH = {"at": 0.0}
# Player news can trigger a real Anthropic API call per distinct player
# (see engine/news.py's ai_summary_for_player — cached per player, but
# the cache doesn't stop someone from cycling through many different
# players). Only matters once ANTHROPIC_API_KEY is actually set; harmless
# either way.
news_rate_limit = rate_limit("news", limit=30, window_seconds=60)
# Same shape as news_rate_limit — one real outbound call to FantasyPros
# per distinct position/week combo (cached an hour, see
# engine/external_projections.py), harmless either way, but only matters
# once FANTASYPROS_API_KEY is actually set.
projcompare_rate_limit = rate_limit("projcompare", limit=30, window_seconds=60)
# My Team polls /api/myteam/live every 30s during games (2/min); 20/min leaves room for retries and a few tabs.
myteam_live_rate_limit = rate_limit("myteam_live", limit=20, window_seconds=60)
myteam_bracket_rate_limit = rate_limit("myteam_bracket", limit=20, window_seconds=60)
# Stats tab reads (engine/stats_api.py): served from a 30-minute in-process cache, so this only
# bounds a client that loops; one hub load makes six calls.
stats_rate_limit = rate_limit("stats", limit=60, window_seconds=60)

OAUTH_STATE_COOKIE = "eb_oauth_state"
_login_throttle = security.AccountThrottle(limit=8, window=15 * 60)


def _clean(obj: Any) -> Any:
    """Recursively replace NaN/inf with None so the JSON encoder doesn't choke.
    Deliberately untyped input/output (Any) — it walks arbitrary JSON-shaped
    data (dict/list/float/anything else) and preserves whatever shape it's
    given; a precise type here would just be self-referential noise."""
    if hasattr(obj, "item") and type(obj).__module__ == "numpy":
        # A numpy scalar (int64/float64/bool_) from a DataFrame cell: the
        # JSON encoder can't serialize numpy.int64, so one injured player's
        # injury_sample_n used to 500 the whole roster response.
        obj = obj.item()
    if isinstance(obj, float):
        return None if (math.isnan(obj) or math.isinf(obj)) else obj
    if isinstance(obj, dict):
        return {k: _clean(v) for k, v in obj.items()}
    if isinstance(obj, (list, tuple)):
        return [_clean(v) for v in obj]
    return obj


# ------------------------------------------------------------------ auth ----
def current_user(request: Request):
    """Optional auth: returns the signed-in user's public record, or None."""
    return db.get_user_by_session(request.cookies.get(SESSION_COOKIE))


def require_user(request: Request):
    user = current_user(request)
    if not user:
        raise HTTPException(401, "sign in required")
    return user


def _set_session_cookie(request: Request, response: Response, token: str):
    response.set_cookie(
        SESSION_COOKIE, token, httponly=True, samesite="lax",
        secure=(request.url.scheme == "https"),  # auto-upgrades if this ever sits behind TLS
        max_age=db.SESSION_TTL_SECONDS,
    )


class SignupRequest(BaseModel):
    username: str
    email: str
    password: str
    source: Optional[Any] = None    # ?src= / utm_source the browser kept; checked by campaigns.clean_source, never required


class LoginRequest(BaseModel):
    identifier: str
    password: str


class DeleteAccountRequest(BaseModel):
    password: str = ""
    confirm: str = ""


class ChangePasswordRequest(BaseModel):
    current_password: str
    new_password: str


class ForgotPasswordRequest(BaseModel):
    email: str


class WaitlistRequest(BaseModel):
    email: str
    plan: str


class ResetPasswordRequest(BaseModel):
    token: str
    new_password: str


def _send_verification(request: Request, user) -> str:
    """Best-effort: signup never fails because mail isn't set up — the account
    just stays unverified until it is. Returns "sent", "failed" or
    "not_configured" so callers can tell the user the truth."""
    if not mail_layer.configured():
        print("[mail] GMAIL_ADDRESS/GMAIL_APP_PASSWORD not set — skipping verification email "
              "(see .env.example)")
        return "not_configured"
    token = db.create_verification_token(user["id"])
    verify_url = f"{security.public_base_url(request.base_url)}/api/auth/verify?token={token}"
    try:
        mail_layer.send_verification_email(user["email"], user["username"], verify_url)
    except (mail_layer.MailNotConfigured, mail_layer.MailSendError) as e:
        print(f"[mail] couldn't send verification email: {e}")
        return "failed"
    return "sent"


def _notify_welcome(base_url: str, user) -> None:
    """Welcome email, best-effort and after the response: a mail problem must never
    break a verify or sign-in."""
    if not mail_layer.configured():
        return
    try:
        mail_layer.send_welcome_email(user["email"], user["username"], base_url)
    except (mail_layer.MailNotConfigured, mail_layer.MailSendError) as e:
        print(f"[mail] couldn't send welcome email: {e}")


def _notify_password_changed(base_url: str, user) -> None:
    if not mail_layer.configured():
        return
    try:
        mail_layer.send_password_changed_email(user["email"], user["username"], base_url)
    except (mail_layer.MailNotConfigured, mail_layer.MailSendError) as e:
        print(f"[mail] couldn't send password-changed email: {e}")


@app.post("/api/auth/signup", dependencies=[Depends(signup_rate_limit)])
def signup(req: SignupRequest, request: Request, response: Response, background: BackgroundTasks):
    try:
        user = db.create_user(req.username, req.email, req.password)
    except db.AuthError as e:
        raise HTTPException(400, str(e))
    if campaigns_layer.in_app(request.headers.get("user-agent")):
        campaigns_layer.remember_source(user, None, campaigns_layer.APP_SOURCE)
    else:
        campaigns_layer.remember_source(user, request.cookies.get(campaigns_layer.SOURCE_COOKIE), req.source)
        background.add_task(heycatch.signed_up, user["id"], "email", heycatch.session_id(request.headers))   # web only
    _set_session_cookie(request, response, db.create_session(user["id"]))
    return {**user, "verification_email": _send_verification(request, user)}


@app.get("/api/auth/verify", include_in_schema=False)
def verify_email(token: str, request: Request, background: BackgroundTasks):
    try:
        user = db.consume_verification_token(token)
        background.add_task(_notify_welcome, security.public_base_url(request.base_url), user)
        return RedirectResponse(url="/?verified=1")
    except db.AuthError:
        return RedirectResponse(url="/?verified=0")


@app.post("/api/auth/resend-verification", dependencies=[Depends(mail_rate_limit)])
def resend_verification(request: Request, user=Depends(require_user)):
    if user["email_verified"]:
        return {"status": "already_verified"}
    if not mail_layer.configured():
        raise HTTPException(400, "Email isn't set up on this server yet — see .env.example.")
    if _send_verification(request, user) != "sent":
        raise HTTPException(503, "We couldn't send the email just now. Please try again in a few minutes.")
    return {"status": "sent"}


@app.post("/api/auth/login", dependencies=[Depends(login_rate_limit)])
def login(req: LoginRequest, request: Request, response: Response):
    key = (req.identifier or "").strip().lower()[:100]
    if _login_throttle.blocked(key):
        security.audit("login_locked", ip=security.client_ip(request))
        raise HTTPException(429, "Too many failed attempts for this account. Wait 15 minutes or reset your password.")
    try:
        user = db.authenticate(req.identifier, req.password)
    except db.AuthError as e:
        _login_throttle.fail(key)
        security.audit("login_failed", ip=security.client_ip(request))
        raise HTTPException(401, str(e))
    _login_throttle.clear(key)
    security.audit("login_ok", user_id=user["id"])
    _set_session_cookie(request, response, db.create_session(user["id"]))
    return user


def _oauth_redirect_uri(request: Request, provider: str) -> str:
    return f"{security.public_base_url(request.base_url)}/api/auth/{provider}/callback"


@app.get("/api/auth/google/start")
def oauth_google_start(request: Request, app: int = 0, src: Optional[str] = None):
    state = secrets.token_urlsafe(24)
    try:
        url = oauth_layer.google_authorize_url(_oauth_redirect_uri(request, "google"), state)
    except oauth_layer.OAuthError as e:
        raise HTTPException(400, str(e))
    resp = RedirectResponse(url=url)
    # short-lived, httponly — just enough to round-trip the CSRF state
    # through the provider and back; not a real session
    resp.set_cookie(OAUTH_STATE_COOKIE, state, httponly=True, samesite="lax",
                     secure=(request.url.scheme == "https"), max_age=600)
    if app:   # the iOS app: Google refuses sign-in inside an embedded web view, so it runs in the system sign-in sheet
        resp.set_cookie(OAUTH_APP_COOKIE, "1", httponly=True, samesite="lax", secure=(request.url.scheme == "https"), max_age=600)
    elif campaigns_layer.clean_source(src):   # the web page's ?src= / utm_source, read back if this makes a new account
        resp.set_cookie(campaigns_layer.SOURCE_CLAIM_COOKIE, campaigns_layer.clean_source(src), httponly=True,
                        samesite="lax", secure=(request.url.scheme == "https"), max_age=600)
    return resp


# ---- iOS app sign-in hand-off -------------------------------------------------------------------------------------
# The system sign-in sheet (ASWebAuthenticationSession) has its own cookies, separate from the app's web views. So
# after Google, the app gets a one-time code on its own URL scheme and trades it for a session it puts in its web views.
# Codes live in memory for APP_CODE_TTL seconds and work once (the server is one process: render.yaml).
OAUTH_APP_COOKIE = "eb_oauth_app"
APP_CODE_TTL = 120
_APP_CODES = {}
_APP_CODES_LOCK = threading.Lock()


def _issue_app_code(session_token):
    code = secrets.token_urlsafe(32)
    now = time.time()
    with _APP_CODES_LOCK:
        for k in [k for k, (_, exp) in _APP_CODES.items() if exp < now]:
            _APP_CODES.pop(k, None)
        _APP_CODES[code] = (session_token, now + APP_CODE_TTL)
    return code


def _redeem_app_code(code):
    with _APP_CODES_LOCK:
        hit = _APP_CODES.pop(code or "", None)
    if not hit or hit[1] < time.time():
        return None
    return hit[0]


class AppleNativeRequest(BaseModel):
    identity_token: str
    nonce: str
    full_name: Optional[str] = None


@app.post("/api/auth/apple", dependencies=[Depends(oauth_rate_limit)])
def auth_apple_native(req: AppleNativeRequest, request: Request, response: Response, background: BackgroundTasks):
    """Sign in with Apple from the iOS app: verify Apple's identity token (engine/oauth.apple_verify_native), find or
    create the account, start a session (cookie). Apple requires this whenever Google sign-in is offered (4.8)."""
    try:
        claims = oauth_layer.apple_verify_native(req.identity_token, req.nonce)
        user = db.find_or_create_oauth_user("apple", claims["provider_id"], claims["email"], req.full_name)
    except (oauth_layer.OAuthError, db.AuthError) as e:
        print(f"[oauth] apple sign-in failed: {e}")
        raise HTTPException(400, "Sign in with Apple didn't work. Please try again.")
    _set_session_cookie(request, response, db.create_session(user["id"]))
    if user.get("just_created"):    # this route is only the iOS app's
        campaigns_layer.remember_source(user, None, campaigns_layer.APP_SOURCE)
        background.add_task(_notify_welcome, security.public_base_url(request.base_url), user)
    return {"status": "ok", "created": bool(user.get("just_created"))}


class AppExchangeRequest(BaseModel):
    code: str


@app.post("/api/auth/app-exchange", dependencies=[Depends(oauth_rate_limit)])
def auth_app_exchange(req: AppExchangeRequest, request: Request, response: Response):
    """The iOS app trades the one-time code from lineuplab://auth for the session the sign-in sheet started."""
    token = _redeem_app_code(req.code)
    if not token:
        raise HTTPException(400, "That sign-in link expired. Please sign in again.")
    _set_session_cookie(request, response, token)
    return {"status": "ok"}


@app.get("/api/auth/google/callback", dependencies=[Depends(oauth_rate_limit)])
def oauth_google_callback(request: Request, response: Response, background: BackgroundTasks,
                           code: Optional[str] = None, state: Optional[str] = None, error: Optional[str] = None):
    expected_state = request.cookies.get(OAUTH_STATE_COOKIE)
    if error or not code or not state or not expected_state or state != expected_state:
        return RedirectResponse(url="/?oauth_error=1")
    try:
        claims = oauth_layer.google_exchange_code(code, _oauth_redirect_uri(request, "google"))
        user = db.find_or_create_oauth_user("google", claims["provider_id"], claims["email"], claims.get("name"))
    except (oauth_layer.OAuthError, db.AuthError) as e:
        print(f"[oauth] google sign-in failed: {e}")
        return RedirectResponse(url="/?oauth_error=1")
    session_token = db.create_session(user["id"])
    if user.get("just_created") and request.cookies.get(OAUTH_APP_COOKIE):
        campaigns_layer.remember_source(user, None, campaigns_layer.APP_SOURCE)
    elif user.get("just_created"):
        campaigns_layer.remember_source(user, request.cookies.get(campaigns_layer.SOURCE_COOKIE),
                                        request.cookies.get(campaigns_layer.SOURCE_CLAIM_COOKIE))
    if request.cookies.get(OAUTH_APP_COOKIE):   # back to the iOS app with a one-time code (see _issue_app_code)
        resp = RedirectResponse(url="lineuplab://auth?code=" + _issue_app_code(session_token))
        resp.delete_cookie(OAUTH_STATE_COOKIE)
        resp.delete_cookie(OAUTH_APP_COOKIE)
        if user.get("just_created"):
            background.add_task(_notify_welcome, security.public_base_url(request.base_url), user)
        return resp
    resp = RedirectResponse(url="/?oauth=1")
    resp.delete_cookie(OAUTH_STATE_COOKIE)
    resp.delete_cookie(campaigns_layer.SOURCE_CLAIM_COOKIE)
    _set_session_cookie(request, resp, session_token)
    if user.get("just_created"):
        background.add_task(heycatch.signed_up, user["id"], "google")     # a redirect: no browser session to join
        background.add_task(_notify_welcome, security.public_base_url(request.base_url), user)
    return resp


# Apple follows the exact same shape as Google above, once engine/oauth.py's
# apple_configured() is true (needs a paid Apple Developer account — see
# that module's docstring). Apple's callback is a POST (response_mode=
# form_post), so it can't reuse the GET pattern verbatim, but find_or_create
# is identical: db.find_or_create_oauth_user("apple", claims["provider_id"], claims["email"]).


@app.post("/api/auth/logout")
def logout(request: Request, response: Response):
    token = request.cookies.get(SESSION_COOKIE)
    if token:
        db.delete_session(token)
    response.delete_cookie(SESSION_COOKIE)
    return {"status": "ok"}


@app.post("/api/auth/logout-all")
def logout_all(request: Request, response: Response, user=Depends(require_user)):
    """Signs this account out on every device, this one included."""
    ended = db.delete_other_sessions(user["id"], None)
    response.delete_cookie(SESSION_COOKIE)
    security.audit("logout_all", user_id=user["id"], sessions_ended=ended)
    return {"status": "ok", "sessions_ended": ended}


@app.get("/api/account/export")
def export_account(user=Depends(require_user)):
    """Everything we hold about the signed-in user, as JSON (the data-access right). Credentials, password hashes and
    session tokens are never included."""
    settings = dict(db.get_settings(user["id"]) or {})
    for secret in ("espn_swid", "espn_s2"):
        if settings.get(secret):
            settings[secret] = "stored (encrypted), not exported"
    try:
        source = db.get_signup_source(user["id"])
    except Exception:                       # column not migrated yet: nothing is stored, so there is nothing to export
        source = None
    return {"account": user, "signup_source": source, "settings": settings, "connected_teams": db.list_connected_teams(user["id"]),
            "track_record": db.get_track_record(user["id"]), "mock_drafts": mock_draft.user_mocks(user["id"])}


@app.get("/.well-known/security.txt", include_in_schema=False)
def security_txt():
    return PlainTextResponse(
        "Contact: mailto:lineuplabfootball@gmail.com\nExpires: 2027-12-31T00:00:00.000Z\nPreferred-Languages: en\n"
        "Policy: please report vulnerabilities privately and give us time to fix them before publishing.\n")


@app.get("/api/auth/me")
def me(user=Depends(require_user)):
    try:
        db.touch_last_seen(user["id"])      # feeds the monthly owner report's "came back" count
    except Exception:                       # never let bookkeeping break sign-in (also: column not migrated yet)
        pass
    return user


@app.post("/api/auth/change-password")
def change_password(req: ChangePasswordRequest, request: Request, background: BackgroundTasks,
                    user=Depends(require_user)):
    try:
        db.change_password(user["id"], req.current_password, req.new_password)
    except db.AuthError as e:
        raise HTTPException(400, str(e))
    ended = db.delete_other_sessions(user["id"], request.cookies.get(SESSION_COOKIE))   # a stolen session ends here
    security.audit("password_changed", user_id=user["id"], other_sessions_ended=ended)
    background.add_task(_notify_password_changed, security.public_base_url(request.base_url), user)
    return {"status": "ok"}


@app.post("/api/auth/delete-account", dependencies=[Depends(login_rate_limit)])
def delete_account(req: DeleteAccountRequest, response: Response, user=Depends(require_user)):
    """Permanent, in-app account deletion (App Store requirement). Re-checks
    the password (if the account has one) and a typed confirmation."""
    try:
        db.delete_account(user["id"], req.password, req.confirm)
    except db.AuthError as e:
        raise HTTPException(400, str(e))
    response.delete_cookie(SESSION_COOKIE)
    return {"status": "ok"}


waitlist_rate_limit = rate_limit("waitlist", limit=10, window_seconds=3600)
_WAITLIST_PLANS = ("manager", "commissioner")    # the page's one "Pro (coming soon)" card sends "manager" (the DB allows only these two)
_WAITLIST_EMAIL = re.compile(r"^[^@\s]{1,64}@[^@\s]{1,255}\.[^@\s]{2,}$")


@app.post("/api/waitlist", dependencies=[Depends(waitlist_rate_limit)])
def api_waitlist(req: WaitlistRequest, background: BackgroundTasks):
    """Public. Joins the waitlist for a paid plan (the plans aren't open yet). The reply is the same whether or
    not the email was already listed, and nothing about the stored emails is ever returned."""
    plan = (req.plan or "").strip().lower()
    email = (req.email or "").strip().lower()
    if plan not in _WAITLIST_PLANS:
        raise HTTPException(400, "Pick a plan to join the waitlist for.")
    if len(email) > 320 or not _WAITLIST_EMAIL.match(email):
        raise HTTPException(400, "Enter a valid email address.")
    try:
        added = db.add_waitlist(email, plan)
    except Exception as e:
        print(f"[waitlist] couldn't save a sign-up: {type(e).__name__}")   # never log the address itself
        raise HTTPException(503, "The waitlist isn't taking sign-ups right now. Please try again later.")
    security.audit("waitlist_join", plan=plan)
    if added:   # a repeat sign-up from the same email changes no count, so it never emails the owner
        background.add_task(waitlist_layer.notify_owner, plan, email)
    return {"status": "ok"}


@app.post("/api/auth/forgot-password", dependencies=[Depends(mail_rate_limit)])
def forgot_password(req: ForgotPasswordRequest, request: Request):
    """Always returns the same generic response whether or not the email
    exists — otherwise this endpoint would let anyone probe which emails
    have accounts (account enumeration)."""
    if not mail_layer.configured():
        # Server-wide condition, so saying so leaks nothing about any one email.
        raise HTTPException(503, "Password reset email isn't available right now. Please try again later.")
    user = db.get_user_by_email(req.email)
    if user:
        token = db.create_reset_token(user["id"])
        reset_url = f"{security.public_base_url(request.base_url)}/?reset_token={token}"
        try:
            mail_layer.send_password_reset_email(user["email"], user["username"], reset_url)
        except (mail_layer.MailNotConfigured, mail_layer.MailSendError) as e:
            print(f"[mail] couldn't send reset email: {e}")
    return {"status": "ok", "message": "If that email has an account, we're sending a reset link. It can take a minute — check your spam or junk folder, and try again if it never shows up."}


@app.post("/api/auth/reset-password", dependencies=[Depends(reset_rate_limit)])
def reset_password(req: ResetPasswordRequest, request: Request, response: Response, background: BackgroundTasks):
    try:
        user = db.reset_password(req.token, req.new_password)
    except db.AuthError as e:
        raise HTTPException(400, str(e))
    _set_session_cookie(request, response, db.create_session(user["id"]))
    background.add_task(_notify_password_changed, security.public_base_url(request.base_url), user)
    return user


# --------------------------------------------------------------- settings ----
class SettingsUpdate(BaseModel):
    espn_league_id: Optional[str] = None
    espn_swid: Optional[str] = None
    espn_s2: Optional[str] = None
    scoring_preset: Optional[str] = None
    theme: Optional[str] = None

    @field_validator("theme", mode="before")
    @classmethod
    def _theme_is_a_team_code(cls, v):
        """The favorite-team theme: one of the 32 team codes, or empty to clear. Nothing else is stored, because the
        value is later used to look up a palette and must never carry free text."""
        if v is None:
            return None
        if not isinstance(v, str):
            raise ValueError("theme must be a team code")
        v = v.strip().upper()
        if not v:
            return None
        if v not in news_layer.TEAM_CODES:
            raise ValueError("unknown team")
        return v


@app.get("/api/settings")
def get_settings(user=Depends(require_user)):
    return db.get_settings(user["id"])


@app.post("/api/settings")
def update_settings(req: SettingsUpdate, user=Depends(require_user)):
    updates = req.dict(exclude_unset=True)
    return db.update_settings(user["id"], updates)


def _effective_scoring(scoring, user):
    """Explicit query-param scoring wins; otherwise fall back to the
    signed-in user's saved preference; otherwise default full PPR."""
    if scoring is not None:
        return scoring
    if user:
        preset = db.get_settings(user["id"]).get("scoring_preset")
        if preset:
            return PRESETS.get(preset)
    return None


# ---------------------------------------------------------------- scoring ----
SCORING_FIELDS = ["reception", "pass_yard", "pass_td", "interception", "rush_yard",
                   "rush_td", "rec_yard", "rec_td", "fumble_lost", "two_pt"]


def scoring_from_query(
    scoring: Optional[str] = Query(None, description="preset: ppr | half_ppr | standard"),
    reception: Optional[float] = None, pass_yard: Optional[float] = None,
    pass_td: Optional[float] = None, interception: Optional[float] = None,
    rush_yard: Optional[float] = None, rush_td: Optional[float] = None,
    rec_yard: Optional[float] = None, rec_td: Optional[float] = None,
    fumble_lost: Optional[float] = None, two_pt: Optional[float] = None,
    return_td: Optional[float] = None, te_reception: Optional[float] = None,
    pass_fd: Optional[float] = None, rush_fd: Optional[float] = None, rec_fd: Optional[float] = None,
    bonus_pass_300: Optional[float] = None, bonus_pass_400: Optional[float] = None,
    bonus_rush_100: Optional[float] = None, bonus_rush_200: Optional[float] = None,
    bonus_rec_100: Optional[float] = None, bonus_rec_200: Optional[float] = None,
):
    overrides = {k: v for k, v in dict(
        reception=reception, pass_yard=pass_yard, pass_td=pass_td, interception=interception,
        rush_yard=rush_yard, rush_td=rush_td, rec_yard=rec_yard, rec_td=rec_td,
        fumble_lost=fumble_lost, two_pt=two_pt, return_td=return_td, te_reception=te_reception,
        pass_fd=pass_fd, rush_fd=rush_fd, rec_fd=rec_fd,
        bonus_pass_300=bonus_pass_300, bonus_pass_400=bonus_pass_400,
        bonus_rush_100=bonus_rush_100, bonus_rush_200=bonus_rush_200,
        bonus_rec_100=bonus_rec_100, bonus_rec_200=bonus_rec_200,
    ).items() if v is not None}
    if scoring is None and not overrides:
        return None  # fast path: nflverse's precomputed full-PPR column
    base = dict(PRESETS.get(scoring or "ppr", PRESETS["ppr"]))
    base.update(overrides)
    return base


@app.get("/favicon.ico", include_in_schema=False)
def favicon():
    return FileResponse("static/icons/favicon-32.png")


@app.get("/healthz", response_class=PlainTextResponse)
async def healthz():
    """Liveness only: is this process up and serving? Deliberately touches no
    network, disk cache or database, so it answers instantly and can only fail
    if the app itself is down. That's what Render's health check and an uptime
    monitor need. `async` so it is answered on the event loop: a plain def waits
    for a free worker thread, and with every thread waiting on a slow league site
    the check timed out, which restarts the instance.

    /api/health below is NOT safe for that job — on a cold process
    resolve_season() downloads nflverse data and raises if nflverse is
    unreachable, so an upstream outage would read as this app being down and
    could fail a deploy."""
    return "ok"


@app.get("/api/health")
def health():
    season = data_layer.resolve_season()
    return {"status": "ok", "season": season}


# nflverse's team codes (note LA, not LAR) — the same 32 this app's data has
# always produced; see meta() for why this isn't derived from the data anymore.
NFL_TEAMS = ["ARI", "ATL", "BAL", "BUF", "CAR", "CHI", "CIN", "CLE", "DAL", "DEN", "DET", "GB", "HOU", "IND",
             "JAX", "KC", "LA", "LAC", "LV", "MIA", "MIN", "NE", "NO", "NYG", "NYJ", "PHI", "PIT", "SEA", "SF",
             "TB", "TEN", "WAS"]


@app.get("/api/meta")
def meta(user=Depends(current_user)):
    """Season, positions, teams, weight config, scoring presets — everything
    the frontend needs to build its filters.

    Deliberately does NOT call load_bundle(): the frontend awaits this before
    it draws even the sign-in screen, and load_bundle is the ~25s nflverse
    fetch, so on a cold start the whole UI sat behind it just to learn the
    season and 32 team abbreviations. resolve_season() is cached after its
    first (cheap) probe, and the team list is a constant — nflverse's own
    codes, e.g. LA not LAR, same 32 this endpoint used to derive from the data."""
    return {
        "season": data_layer.resolve_season(),
        "positions": list(POSITIONS),
        "teams": NFL_TEAMS,
        "weights": WEIGHTS,
        "advanced_columns": ADVANCED_COLS,
        "scoring_presets": PRESETS,
        "scoring_fields": SCORING_FIELDS,
        "signed_in": user is not None,
        "mail_configured": mail_layer.configured(),
        "oauth_google": oauth_layer.google_configured(),
        "oauth_apple": oauth_layer.apple_configured(),
        "ai_writeups": startsit_ai.configured(),
    }


@app.get("/api/slate")
def api_slate():
    """This week's slate and every team's bye week, so any screen can tag a player "BYE" (static/app.js
    statusFlagsHtml). Reads only the schedule, so it is quick even on a cold start. Public."""
    from engine import profile as profile_layer
    sched = data_layer.load_schedule()
    return {"week": waivers_layer.target_week(sched), "byes": profile_layer.bye_weeks(sched)}


_OVERALL_COLUMNS = [
    "player_display_name", "position", "recent_team", "headshot_url", "overall_rank", "tier", "pos_rank",
    "PROJ", "VOR", "VALUE", "replacement_proj", "ecr", "ecr_sd", "ecr_gap", "SCORE", "FORM", "games",
    "fpts_per_game", "floor", "ceiling", "cv", "boom_rate", "bust_rate", "bye_week", "stat_line",
    "injury_status", "injury_body_part", "weeks_since_played",
    "PVS", "PVS_tier", "pvs_vorp", "pvs_vol", "pvs_ceil", "pvs_perf", "pvs_match", "age", "age_factor",
]


def _overall_board_response(limit, teams, superflex, scoring):
    """One list for all four positions, ranked by value over replacement."""
    league = {"teams": teams, "slots": {"SUPERFLEX": 1 if superflex else 0}}
    board = overall_board(scoring=scoring, league=league)
    cols = [c for c in _OVERALL_COLUMNS if c in board.columns]
    out = board.head(limit)[cols].reset_index()
    records = schemas.with_value_fields(_clean(out.to_dict(orient="records")))
    bundle = load_bundle()
    return {"season": bundle["season"], "week": upcoming_week(bundle["schedule"]),
            "position": "ALL", "count": len(records),
            "league": league, "replacement_ranks": board.attrs.get("replacement_ranks"),
            "players": records}


@app.get("/api/board")
def api_board(
    pos: str = Query(..., description="QB, RB, WR, TE, or ALL for one cross-position list"),
    opp: Optional[str] = Query(None, description="opponent defense abbr, e.g. WAS"),
    min_games: int = Query(2, ge=0),
    limit: int = Query(60, ge=1, le=300),
    teams: int = Query(12, ge=4, le=32, description="league size, for pos=ALL replacement level"),
    superflex: bool = Query(False, description="pos=ALL: a second QB slot, which raises QB value"),
    scoring: Optional[dict] = Depends(scoring_from_query),
    user=Depends(current_user),
):
    pos = pos.upper()
    if pos == "ALL":
        return _overall_board_response(limit, teams, superflex, _effective_scoring(scoring, user))
    if pos not in POSITIONS:
        raise HTTPException(400, f"pos must be one of {POSITIONS} or ALL")
    scoring = _effective_scoring(scoring, user)

    bundle = load_bundle()
    board = build_board(pos, min_games=min_games, scoring=scoring)
    if "PVS" in board.columns:   # the list is ordered by the number it displays
        board = board.sort_values("PVS", ascending=False, na_position="last", kind="stable")
    breakdown = []
    if opp:
        opp = opp.upper()
        board = project_vs(board, pos, opp, bundle=bundle, scoring=scoring)
        breakdown = board.attrs.get("matchup_breakdown", [])

    board = board.head(limit).reset_index()
    board.insert(0, "rank", range(1, len(board) + 1))
    records = schemas.with_value_fields(_clean(board.to_dict(orient="records")))
    return {"season": bundle["season"], "week": upcoming_week(bundle["schedule"]),
            "position": pos, "opponent": opp, "count": len(records),
            "matchup_breakdown": breakdown, "players": records}


@app.get("/api/player/{player_id}")
def api_player(player_id: str, opp: Optional[str] = Query(None),
               scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(current_user)):
    scoring = _effective_scoring(scoring, user)
    detail = player_detail(player_id, scoring=scoring)
    if detail is None:
        raise HTTPException(404, "player not found or not enough data")
    if opp:
        bundle = load_bundle()
        factor = matchup_multiplier(detail["position"], opp.upper(), bundle)
        detail["matchup_opponent"] = opp.upper()
        detail["matchup_factor"] = factor
    return _clean(detail)


@app.get("/api/player/{player_id}/news", dependencies=[Depends(news_rate_limit)])
def api_player_news(player_id: str, scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(current_user)):
    """Real news for one player (ESPN/CBS RSS, full-name matched — see
    engine/news.py), plus a short AI-written summary of those same real
    items when ANTHROPIC_API_KEY is configured (see .env.example) —
    'not every player has an active story' is expected and fine: an
    empty `items` list just means no real story matched this player
    right now, not an error."""
    scoring = _effective_scoring(scoring, user)
    detail = player_detail(player_id, scoring=scoring)
    if detail is None:
        raise HTTPException(404, "player not found or not enough data")
    items = news_layer.player_news(detail["player_display_name"], player_id=player_id, team=detail.get("recent_team"))
    summary = news_layer.ai_summary_for_player(
        detail["player_display_name"], items,
        position=detail.get("position"), injury_status=detail.get("injury_status"),
        player_id=player_id,
    )
    return _clean({
        "player_id": player_id, "player_display_name": detail["player_display_name"],
        "items": items[:8], "ai_summary": summary,
    })


@app.get("/api/player/{player_id}/projection-compare", dependencies=[Depends(projcompare_rate_limit)])
def api_player_projection_compare(player_id: str, opp: Optional[str] = Query(None),
                                   scoring: Optional[dict] = Depends(scoring_from_query),
                                   user=Depends(current_user)):
    """Our PROJ next to real published FantasyPros consensus for the same
    player — see engine/external_projections.py for sourcing. Always
    returns our own number; `consensus.proj` is None (not a guess) when
    FANTASYPROS_API_KEY isn't set, the fetch failed, or this player wasn't
    matched — the frontend renders a real 'not connected' state for that,
    same pattern as player news without ANTHROPIC_API_KEY set."""
    scoring = _effective_scoring(scoring, user)
    detail = player_detail(player_id, scoring=scoring)
    if detail is None:
        raise HTTPException(404, "player not found or not enough data")

    bundle = load_bundle()
    if opp and opp.upper() == data_layer.next_opponent(bundle["schedule"], detail.get("recent_team"))[0]:
        opp = None      # his real game: use the same number as everywhere else (injury, game environment, history)
    if opp:
        # A specific requested opponent (e.g. viewing this player's card
        # from a Start/Sit matchup) — same math as the no-opp case below,
        # just against that exact defense instead of their real schedule.
        # min_games=0 for the same reason player_detail uses it: one player
        # asked for by id, not a ranked list.
        board = build_board(detail["position"], min_games=0, scoring=scoring)
        our_proj = None
        if player_id in board.index:
            projected = project_vs(board.loc[[player_id]], detail["position"], opp.upper(),
                                    bundle=bundle, scoring=scoring)
            our_proj = round(float(projected["PROJ"].iloc[0]), 1)
    else:
        # Same real, opponent-adjusted PROJ My Team already shows for this
        # player (engine.tools.real_proj_for_player — a thin wrapper
        # around the exact _opponent_adjusted_proj helper My Team uses,
        # resolved against their real upcoming opponent) — never a
        # second, differently-computed number for the same player.
        our_proj = tools.real_proj_for_player(player_id, detail["position"], bundle=bundle, scoring=scoring)

    # FantasyPros' `scoring` query param is one of STD/HALF/PPR — map our
    # settings dict to the closest match by reception value rather than a
    # preset name (custom league scoring has no exact FantasyPros
    # equivalent; PPR is the closest default for anything in between).
    reception = (scoring or {}).get("reception", 1.0)
    fp_scoring = "STD" if reception <= 0.01 else ("HALF" if reception < 0.99 else "PPR")
    consensus = external_projections_layer.projection_for_player(
        detail["player_display_name"], detail["position"], bundle["season"],
        week=detail.get("next_week"), scoring=fp_scoring,
    )
    # Blend only when there is a real expert number AND a kickoff to measure
    # from; otherwise `blend.blended` is None and the UI keeps our own number.
    kickoff = locks.kickoff(bundle["schedule"], detail.get("recent_team"), detail.get("next_week"))
    blend = projection_blend.blend(our_proj, consensus.get("proj"), projection_blend.hours_until(kickoff))
    return _clean({
        "player_id": player_id, "player_display_name": detail["player_display_name"],
        "our_proj": our_proj, "consensus": consensus, "blend": blend,
    })


@app.get("/api/player/{player_id}/ros", dependencies=[Depends(projcompare_rate_limit)])
def api_player_ros(player_id: str, games: Optional[int] = Query(None, ge=1, le=20),
                   scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(current_user)):
    """Game-by-game projection for the rest of the season (engine/ros_projection.py)."""
    scoring = _effective_scoring(scoring, user)
    out = ros_projection.player_ros(player_id, scoring=scoring, max_games=games)
    if out is None:
        raise HTTPException(404, "player not found or not enough data")
    return _clean(out)


@app.get("/api/player/{player_id}/explain", dependencies=[Depends(projcompare_rate_limit)])
def api_player_explain(player_id: str, scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(current_user)):
    """This week's projection for one player, with what moved it (engine/tools.projection_explain)."""
    scoring = _effective_scoring(scoring, user)
    out = tools.projection_explain(player_id, scoring=scoring)
    if out is None:
        raise HTTPException(404, "player not found or not enough data")
    return _clean(out)


@app.get("/api/search")
def api_search(q: str = Query(..., min_length=1), limit: int = Query(20, ge=1, le=50)):
    return {"query": q, "results": _clean(search_players(q, limit=limit))}


@app.get("/api/team/{team}/next")
def api_team_next(team: str):
    bundle = load_bundle()
    opp, wk_no = data_layer.next_opponent(bundle["schedule"], team.upper())
    return {"team": team.upper(), "opponent": opp, "week": wk_no}


@app.post("/api/refresh", dependencies=[Depends(refresh_rate_limit)])
def api_refresh(user=Depends(require_user)):
    """Force-refetch all data (bypasses the disk cache). Signed-in accounts only; a second ask within
    REFRESH_MIN_GAP gets the data that was just fetched."""
    with FLIGHT.hold("refresh"):
        recent = time.time() - _LAST_REFRESH["at"] < REFRESH_MIN_GAP
        bundle = load_bundle(force=not recent)
        if not recent:
            _LAST_REFRESH["at"] = time.time()
    return {"status": "refreshed", "season": bundle["season"]}


# ------------------------------------------------------------ decision tools ----
class StartSitRequest(BaseModel):
    player_ids: List[str]
    opponents: Optional[Dict[str, str]] = None   # {player_id: opp_abbr}
    scoring: Optional[dict] = None
    mode: str = "balanced"   # balanced | safe | upside
    week: Optional[int] = Field(None, ge=1, le=25)
    # False for comparisons the page runs by itself (picking two players): those never reach the track record.
    track: bool = True

    @field_validator("scoring")
    @classmethod
    def _check_scoring(cls, v):
        """A scoring format is a short list of numbers. It is stored with every logged pick, so nothing else gets in."""
        if v is None:
            return v
        if len(v) > 60 or any(len(str(k)) > 40 for k in v):
            raise ValueError("unknown scoring format")
        for x in v.values():
            if x is not None and not (isinstance(x, (int, float)) and math.isfinite(x) and abs(x) <= 100):
                raise ValueError("scoring values must be numbers")
        return v


# The compare UI holds at most 4 players. Each one costs a full decision-layer
# pass (outcome sampling, script split, usage over pbp), and this endpoint is
# open to signed-out users, so an unbounded list was a cheap way to pin the
# single small instance.
MAX_STARTSIT_PLAYERS = 6


def _check_startsit_size(req: StartSitRequest):
    if len(set(req.player_ids)) != len(req.player_ids):
        raise HTTPException(400, "select each player only once")
    if len(req.player_ids) < 2:
        raise HTTPException(400, "need at least 2 players to compare")
    if len(req.player_ids) > MAX_STARTSIT_PLAYERS:
        raise HTTPException(400, f"compare at most {MAX_STARTSIT_PLAYERS} players at a time")


def _startsit_comparison(req, user, scoring):
    if any(opp and opp not in NFL_TEAMS for opp in (req.opponents or {}).values()):
        raise HTTPException(400, "Choose a valid NFL opponent.")
    bundle = load_bundle()
    positions = {tools._position_of(pid, bundle) for pid in req.player_ids}
    positions.discard(None)
    if len(positions) > 1:
        active = _active_team(user) if user else None
        slots = []
        if active:
            try:
                if active.get("platform") == "espn":
                    espn_s2, swid = db.get_espn_secrets(user["id"])
                    league = espn_layer.get_league(active["league_id"], espn_layer.resolve_year(), espn_s2, swid)
                    slots = espn_layer.roster_positions(league)
                else:
                    slots = sleeper_layer.get_league(active["league_id"]).get("roster_positions") or []
            except Exception as e:
                print(f"[startsit] league slots unavailable: {type(e).__name__}")
        if not any(positions.issubset(slot) for slot in tools.start_sit_comparison_slots(slots)):
            raise HTTPException(400, "Compare players at the same position or eligible for the same flex slot in your active league.")
    return tools.start_sit(req.player_ids, opponents=req.opponents, scoring=scoring, mode=req.mode,
                           season=bundle["season"], week=req.week)


_LOGGED_COMPARISONS = set()
_LOG_LOCK = threading.Lock()


def _log_startsit(user, result, scoring, roster=None):
    """Record one comparison in the user's track record, at most once per player set, week and scoring format.

    db.log_predictions has no de-duplication of its own, so this checks this process's own set first, then the
    database (db.comparison_logged), which survives deploys.
    `roster` ({player_id: My Team row}): the comparison is stored the way the page showed it, so the stored
    projection is My Team's and the one START is the pick the card named (decision.pick, else the recommended player)."""
    if not user or any(p.get("hypothetical") for p in result["players"]):
        return False
    schedule = load_bundle()["schedule"]
    active_week = waivers_layer.target_week(schedule)
    loggable = [
        {**p, "season": result["season"]}
        for p in result["players"]
        if "error" not in p and p.get("tier") and p.get("actual_opponent")
        and active_week is not None and p.get("week") == active_week
        and not locks.is_locked(schedule, p.get("recent_team"), active_week)
    ]
    if roster is not None:
        pick = (result.get("decision") or {}).get("pick") or next((p["player_id"] for p in loggable if p.get("recommended")), None)
        for p in loggable:
            row = roster.get(p.get("player_id")) or {}
            if row.get("PROJ") is not None:
                p["PROJ"] = row["PROJ"]
            if pick is not None:
                p["tier"] = "START" if p.get("player_id") == pick else ("FLEX" if p.get("tier") == "START" else p["tier"])
    key = (user["id"], result["season"], active_week, json.dumps(scoring, sort_keys=True, default=str),
           tuple(sorted(str(p.get("player_id")) for p in loggable)))
    if len(loggable) < 2:                    # one player left unlocked is nothing to grade
        return False
    # One at a time, so two requests for the same comparison cannot both find it missing. The key is kept only once the
    # database has it: after a failed write the next request tries again.
    with _LOG_LOCK:
        if key in _LOGGED_COMPARISONS:
            return False
        already = db.comparison_logged(user["id"], result["season"], active_week, [p.get("player_id") for p in loggable], scoring)
        if not already:
            db.log_predictions(user["id"], loggable, scoring=scoring)
        if len(_LOGGED_COMPARISONS) > 5000:
            _LOGGED_COMPARISONS.clear()
        _LOGGED_COMPARISONS.add(key)
    return not already


@app.post("/api/startsit")
def api_startsit(req: StartSitRequest, user=Depends(current_user)):
    _check_startsit_size(req)
    scoring = _effective_scoring(req.scoring, user)
    result = _startsit_comparison(req, user, scoring)

    # Track record: only for a signed-in user (nothing to attach an anonymous comparison to), and only players this
    # has a real tier + a real upcoming week for. Graded later, not right now (see engine/db.py log_predictions).
    # The page sends track:false for the comparisons it runs by itself and logs the one the user settles on through
    # /api/startsit/track instead.
    if user and req.track:
        try:
            _log_startsit(user, result, scoring)
        except Exception as e:
            print(f"[track-record] failed to log start/sit predictions: {e}")

    return _clean(result)


startsit_track_rate_limit = rate_limit("startsit_track", limit=30, window_seconds=60)


@app.post("/api/startsit/track", dependencies=[Depends(startsit_track_rate_limit)])
def api_startsit_track(req: StartSitRequest, user=Depends(require_user)):
    """The user settled on this comparison (the result stayed on screen, or they opened its details): put it in the
    track record. The numbers are recomputed here, never taken from the page, and match what the card showed."""
    _check_startsit_size(req)
    scoring = _effective_scoring(req.scoring, user)
    result = _startsit_comparison(req, user, scoring)
    roster = None
    try:
        _, mine = _load_my_team(user, req.week, scoring)
        roster = {p["player_id"]: p for p in mine["my_team"]["players"] if not p.get("empty")}
    except Exception as e:
        print(f"[track-record] My Team numbers unavailable, using the model's: {type(e).__name__}")
    try:
        return {"logged": _log_startsit(user, result, scoring, roster)}
    except Exception as e:
        print(f"[track-record] failed to log start/sit predictions: {e}")
        return {"logged": False}


@app.post("/api/startsit/analysis")
def api_startsit_analysis(req: StartSitRequest, user=Depends(require_user)):
    """Claude's written breakdown of the same comparison /api/startsit makes
    (engine/startsit_ai.py). Signed-in only, since it costs an API call."""
    if not startsit_ai.configured():
        raise HTTPException(503, "AI write-ups aren't turned on for this server")
    _check_startsit_size(req)
    scoring = _effective_scoring(req.scoring, user)
    result = _startsit_comparison(req, user, scoring)
    if not any(p.get("recommended") for p in result["players"]):
        raise HTTPException(400, "A write-up needs two players with projections and someone available to start.")
    out = startsit_ai.write_up(result)
    if out is None:
        raise HTTPException(502, "couldn't get a write-up right now; try again in a minute")
    return _clean(out)


lineupadv_rate_limit = rate_limit("lineupadv", limit=10, window_seconds=60)
ADVISOR_MAX_PLAYERS = 30


@app.get("/api/startsit/lineup", dependencies=[Depends(lineupadv_rate_limit)])
def api_startsit_lineup(week: Optional[int] = Query(None, ge=1, le=25),
                        mode: str = Query("balanced", pattern="^(balanced|safe|upside)$"),
                        scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(require_user)):
    """Best whole lineup under a risk lens (engine/lineup_advisor.py): every
    slot, flex included, solved exactly, with the changes from your current one."""
    scoring = _effective_scoring(scoring, user)
    _, result = _load_my_team(user, week, scoring)
    slots, starter_ids, players = _lineup_inputs(result)
    roster = {p["player_id"]: p for p in result["my_team"]["players"]}
    skill = [pid for pid, p in players.items() if p.get("position") in ("QB", "RB", "WR", "TE")][:ADVISOR_MAX_PLAYERS]
    samples = {}
    if skill:
        for r in tools.start_sit(skill, scoring=scoring, mode=mode, keep_samples=True, week=result["nfl_week"])["players"]:
            if "error" not in r and r.get("outcomes") and r["player_id"] in players:
                o = r["outcomes"]
                if o.get("_samples") is not None:
                    samples[r["player_id"]] = o.pop("_samples")
                players[r["player_id"]]["outcomes"] = o
    wk = result["nfl_week"]
    out = lineup_advisor.advise(slots, starter_ids, players, load_bundle()["schedule"], wk, mode)

    def row(pid):
        p, r = players.get(pid), roster.get(pid, {})
        o = (p or {}).get("outcomes") or {}
        return {"player_id": pid, "name": p.get("name") if p else None, "position": p.get("position") if p else None,
                "team": p.get("team") if p else None, "headshot_url": r.get("headshot_url"),
                "PROJ": p.get("PROJ") if p else None, "p10": o.get("p10"), "p90": o.get("p90"), "out": bool(o.get("out"))}

    out["lineup"] = [{"slot": slots[i], **row(pid)} if pid else {"slot": slots[i], "player_id": None}
                     for i, pid in enumerate(out["chosen"])]
    def total_range(ids):
        ids = [pid for pid in ids if pid in players]
        const = sum(float(players[pid].get("PROJ") or 0.0) for pid in ids if pid not in samples)
        return correlation.lineup_range([samples[pid] for pid in ids if pid in samples], const)

    cur_ids = [pid for pid in starter_ids if pid]
    out["range"] = {"current": total_range(cur_ids), "best": total_range([pid for pid in out["chosen"] if pid])} if samples else None
    out["adds"] = [row(pid) for pid in out["adds"]]
    out["drops"] = [row(pid) for pid in out["drops"]]
    out.pop("chosen")
    out["week"], out["league_name"] = wk, result.get("league_name")
    return _clean(out)


def _lab_detail(r):
    """The latest facts behind one player's call, straight from his Start/Sit row (no number made up here)."""
    env = (r.get("environment") or {}).get("game") or {}
    wx = env.get("weather") or {}
    weather = None
    if env.get("roof") in ("dome", "closed"):
        weather = {"label": "Indoors"}
    elif wx and (wx.get("temp") is not None or wx.get("wind") is not None):
        weather = {"label": wx.get("label"), "temp": wx.get("temp"), "wind": wx.get("wind")}
    rec = r.get("injury_report") if isinstance(r.get("injury_report"), dict) else {}
    injury = {"status": r.get("injury_status"), "note": rec.get("note") or rec.get("detail"),
              "updated": rec.get("updated")} if r.get("injury_status") else None
    cons = r.get("consensus") or {}
    return {"opponent": r.get("opponent"), "home": r.get("home"), "matchup_tag": r.get("matchup_tag"),
            "on_bye": bool(r.get("on_bye")), "weather": weather, "injury": injury,
            "fpts_per_game": r.get("fpts_per_game"), "expert_rank": cons.get("rank")}


def _lab_change(c, row, samples, players):
    """One swap the lab makes, with both players' facts and the simulated chance the arrival outscores the leaver
    (None when either has no simulation, e.g. a kicker or defense)."""
    pin, pout = c.get("in"), c.get("out")
    p = labs_choice.outscore_prob(pin, pout, samples, players) if pin in players and pout in players else None
    return {**c, "p_in": None if p is None else round(p, 3),
            "in_row": row(pin) if pin in players else None, "out_row": row(pout) if pout in players else None}


# The Lab's answer depends only on the two rosters, their projections and which games have kicked off, so it is reused while
# none of those change: My Team's Game Plan asks for it, and Start/Sit then opens on the same answer at once.
LAB_TTL = 600
_LAB_CACHE = {}            # (user, inputs) -> (computed_at, payload)


def _lab_key(user_id, result, scoring, now=None):
    now = now or datetime.datetime.now(datetime.timezone.utc)

    def kicked(p):
        try:
            return datetime.datetime.fromisoformat(p["kickoff"]) <= now
        except (KeyError, TypeError, ValueError):
            return False

    def side(t):
        return [[p.get("player_id"), p.get("slot"), bool(p.get("is_starter")), p.get("PROJ"), p.get("injury_status"),
                 bool(p.get("final")), kicked(p)] for p in (t or {}).get("players") or []]

    return user_id, json.dumps([result.get("league_id"), result.get("nfl_week"), side(result.get("my_team")), side(result.get("opponent")), scoring],
                               sort_keys=True, default=str)


@app.get("/api/startsit/labs-choice", dependencies=[Depends(lineupadv_rate_limit)])
def api_startsit_labs_choice(week: Optional[int] = Query(None, ge=1, le=25),
                             scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(require_user)):
    """The Lab's Choice (engine/labs_choice.py): the lineup with the best chance of beating this week's opponent, the
    win probability before and after, and the closest start/sit calls in it with the data behind each."""
    scoring = _effective_scoring(scoring, user)
    _, result = _load_my_team(user, week, scoring)
    key = _lab_key(user["id"], result, scoring)
    with FLIGHT.hold(("lab", key)):
        hit = _LAB_CACHE.get(key)
        if hit and time.time() - hit[0] < LAB_TTL:
            return hit[1]
        payload = _labs_choice(result, scoring)
        if len(_LAB_CACHE) > 200:
            _LAB_CACHE.clear()
        _LAB_CACHE[key] = (time.time(), payload)
    return payload


def _labs_choice(result, scoring):
    slots, starter_ids, players = _lineup_inputs(result)
    roster = {p["player_id"]: p for p in result["my_team"]["players"]}
    skill = [pid for pid, p in players.items() if p.get("position") in ("QB", "RB", "WR", "TE")][:ADVISOR_MAX_PLAYERS]
    samples, details = {}, {}
    if skill:
        for r in tools.start_sit(skill, scoring=scoring, keep_samples=True, week=result["nfl_week"])["players"]:
            if "error" in r or not r.get("outcomes") or r["player_id"] not in players:
                continue
            o = r["outcomes"]
            if o.get("_samples") is not None:
                samples[r["player_id"]] = o.pop("_samples")
            players[r["player_id"]]["outcomes"] = o
            details[r["player_id"]] = _lab_detail(r)
    wk = result["nfl_week"]
    schedule = load_bundle()["schedule"]
    advise = {m: lineup_advisor.advise(slots, starter_ids, players, schedule, wk, m) for m in labs_choice.MODES}

    def plays(pid):
        p = players[pid]
        return (lineup_advisor.locks.kickoff(schedule, p.get("team"), wk) is not None
                and p.get("injury_status") not in lineup_advisor.decision.WONT_PLAY
                and not (p.get("outcomes") or {}).get("out"))

    def locked(pid):
        return lineup_advisor.locks.is_locked(schedule, players[pid].get("team"), wk)

    inputs = win_prob_layer.pregame_inputs(result.get("my_team"), result.get("opponent"))
    opp_team = result.get("opponent")
    opp = None
    if opp_team:
        opp_ids = [str(p.get("player_id")) for p in opp_team.get("players") or [] if p.get("is_starter")]
        opp = labs_choice.lineup_mu_var(opp_ids, inputs, {})
    ids = lambda lineup: [pid for pid in lineup if pid]  # noqa: E731
    cur_ids = ids(starter_ids)
    cur_wp = labs_choice.shared_win_prob(cur_ids, inputs, players, opp)
    chances = {m: labs_choice.sample_win_chance(ids(advise[m]["chosen"]), samples, players, plays, opp) for m in advise}
    shared_of = lambda m: labs_choice.shared_win_prob(ids(advise[m]["chosen"]), inputs, players, opp)  # noqa: E731
    mode = labs_choice.choose(advise, chances, cur_wp, shared_of)
    adv = advise[mode]
    chosen = adv["chosen"]
    lab_ids = ids(chosen)
    lab_wp = labs_choice.shared_win_prob(lab_ids, inputs, players, opp)
    fav = (cur_wp if cur_wp is not None else (lab_wp or 0.5)) >= 0.5

    def row(pid):
        p, r = players.get(pid), roster.get(pid, {})
        o = (p or {}).get("outcomes") or {}
        return {"player_id": pid, "name": p.get("name") if p else None, "position": p.get("position") if p else None,
                "team": p.get("team") if p else None, "headshot_url": r.get("headshot_url"),
                "PROJ": p.get("PROJ") if p else None, "p10": o.get("p10"), "p90": o.get("p90"), "out": bool(o.get("out")),
                **details.get(pid, {})}

    def total_range(seq):
        seq = [pid for pid in seq if pid in players]
        const = sum(float(players[pid].get("PROJ") or 0.0) for pid in seq if pid not in samples)
        return correlation.lineup_range([samples[pid] for pid in seq if pid in samples], const)

    calls = []
    for c in labs_choice.toughest_calls(slots, chosen, players, samples, plays, locked):
        calls.append({"slot": c["slot"], "margin": c["margin"], "starter": row(c["starter"]), "alt": row(c["alt"]),
                      "p_starter": None if c["p_starter"] is None else round(c["p_starter"], 3),
                      "confidence": labs_choice.confidence_label(c["p_starter"])})
    changed = sorted(lab_ids) != sorted(cur_ids)
    inj = [d for c in calls for d in (c["starter"].get("injury"), c["alt"].get("injury")) if d and d.get("updated")]
    mu = lambda seq: round(labs_choice.lineup_mu_var(seq, inputs, players)[0], 1)  # noqa: E731
    return _clean({
        "week": wk, "league_name": result.get("league_name"), "opponent": (opp_team or {}).get("team_name"),
        "mode_used": mode, "changed": changed,
        "why": labs_choice.why_line(mode, chances, fav, opp is not None, changed),
        "lineup": [{"slot": slots[i], **row(pid)} if pid else {"slot": slots[i], "player_id": None}
                   for i, pid in enumerate(chosen)],
        "before": {"projected": mu(cur_ids), "win_prob": cur_wp, "range": total_range(cur_ids) if samples else None},
        "after": {"projected": mu(lab_ids), "win_prob": lab_wp, "range": total_range(lab_ids) if samples else None},
        "changes": [_lab_change(c, row, samples, players) for c in adv["changes"]], "locked_slots": adv["locked_slots"],
        "calls": calls, "generated_at": time.time(),
        "injury_report_updated": max((d["updated"] for d in inj), default=None),
    })


@app.get("/api/startsit/suggestions")
def api_startsit_suggestions(week: Optional[int] = Query(None, ge=1, le=25),
                              scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(require_user)):
    """The real top 3 (or fewer, if there genuinely aren't 3 — never
    padded) start/sit calls worth checking on your own current roster,
    for the Start/Sit tab's own top section. Same active-team resolution
    as /api/myteam (Sleeper or ESPN), reused rather than duplicated."""
    scoring = _effective_scoring(scoring, user)
    _, result = _load_my_team(user, week, scoring)
    suggestions = tools.start_sit_suggestions_from_roster(
        result["my_team"]["players"], scoring=scoring, limit=3, week=result["nfl_week"], season=result["season"])
    slots = tools.start_sit_comparison_slots(result.get("roster_positions", []))
    return _clean({"suggestions": suggestions, "comparison_slots": slots, "week": result["nfl_week"]})


@app.get("/api/track-record")
def api_track_record(user=Depends(require_user)):
    """How often this app's own START calls have actually been right,
    graded only against real, already-played weeks (see engine/db.py's
    get_track_record) — `pending` counts logged-but-not-yet-graded calls
    so a 0-decision season reads as 'nothing resolved yet', not silently
    excluded from a smaller, falsely-clean sample."""
    return _clean(db.get_track_record(user["id"]))


class TradeRequest(BaseModel):
    side_a: List[str]
    side_b: List[str]
    scoring: Optional[dict] = None
    opponent_roster_id: Optional[int] = None   # side B's real roster_id — needed to build a
                                                # needs-aware recommendation, not just player IDs


def _trade_league_ctx(user, opponent_roster_id, scoring):
    """Best-effort context for a needs-aware trade recommendation: both
    sides' full CURRENT rosters + the league's real starting-lineup
    slots. None (not an error) when there's no signed-in active team, no
    opponent picked yet, or the active league is on a platform this
    doesn't support yet (ESPN — see engine/tools.py's _team_needs) —
    /api/trade still returns a full value comparison either way, just
    without the extra recommendation."""
    if not user or opponent_roster_id is None:
        return None
    active = db.get_active_team(user["id"])
    if not active or active.get("platform") == "espn":
        # ESPN's league object doesn't expose starting-lineup slot counts
        # the same shape sleeper's roster_positions does yet — rather
        # than guess, this stays a disclosed gap (see README Roadmap)
        # and the endpoint falls back to value-only for an ESPN team.
        return None
    try:
        roster_a = tools.roster_player_list(active["league_id"], int(active["roster_id"]), scoring=scoring)
        roster_b = tools.roster_player_list(active["league_id"], opponent_roster_id, scoring=scoring)
        roster_positions = sleeper_layer.get_league(active["league_id"]).get("roster_positions")
        return {"roster_a": roster_a, "roster_b": roster_b, "roster_positions": roster_positions}
    except Exception as e:
        print(f"[trade] couldn't build needs context (falling back to value-only): {e}")
        return None


@app.post("/api/trade")
def api_trade(req: TradeRequest, user=Depends(current_user)):
    if not req.side_a or not req.side_b:
        raise HTTPException(400, "both sides need at least 1 player")
    scoring = _effective_scoring(req.scoring, user)
    league_ctx = _trade_league_ctx(user, req.opponent_roster_id, scoring)
    result = tools.trade_analyzer(req.side_a, req.side_b, scoring=scoring, league_ctx=league_ctx)
    # The full trade-engine verdict (gates, fairness index, acceptance odds,
    # negotiation scripts) when both teams are real rosters in your league.
    active = db.get_active_team(user["id"]) if user and req.opponent_roster_id is not None else None
    if league_ctx or (active and active.get("platform") == "espn"):
        try:
            sides = (active["league_id"], int(active["roster_id"]), req.opponent_roster_id, req.side_a, req.side_b)
            if active.get("platform") == "espn":
                espn_s2, swid = db.get_espn_secrets(user["id"])
                result["evaluation"] = tools.evaluate_trade_espn(*sides, scoring=scoring, espn_s2=espn_s2, swid=swid)
            else:
                result["evaluation"] = tools.evaluate_trade(*sides, scoring=scoring)
        except Exception as e:
            print(f"[trade] engine verdict skipped: {e}")
    return _clean(result)


@app.get("/api/waivers")
def api_waivers(
    pos: Optional[str] = Query(None, description="comma-separated positions, default all"),
    rostered: Optional[str] = Query(None, description="comma-separated player_ids to exclude"),
    limit: int = Query(15, ge=1, le=100),
    scoring: Optional[dict] = Depends(scoring_from_query),
    user=Depends(current_user),
):
    positions = [p.upper() for p in pos.split(",")] if pos else None
    if positions and any(p not in POSITIONS for p in positions):
        raise HTTPException(400, f"pos must be a comma-separated subset of {POSITIONS}")

    rostered_ids = set(rostered.split(",")) if rostered else None
    league_info = None
    scoring = _effective_scoring(scoring, user)

    # sync to your active connected team automatically when signed in and
    # no explicit rostered-players list was given
    if rostered_ids is None and user:
        active = db.get_active_team(user["id"])
        if active:
            try:
                if active.get("platform") == "espn":
                    espn_s2, swid = db.get_espn_secrets(user["id"])
                    snap = espn_layer.league_snapshot(active["league_id"], espn_layer.resolve_year(),
                                                        espn_s2=espn_s2, swid=swid)
                    rostered_ids = {p["gsis_id"] for t in snap["teams"] for p in t["roster"] if p["gsis_id"]}
                else:
                    snap = sleeper_layer.league_snapshot(active["league_id"])
                    rostered_ids = set(snap["rostered_player_ids"])
                if scoring is None:
                    scoring = snap["scoring"]
                league_info = {"league_id": active["league_id"], "league_name": snap["league_name"],
                                "team_name": active["team_name"]}
            except Exception as e:
                print(f"[waivers] couldn't sync league: {e}")

    result = tools.waiver_wire(positions=positions, rostered_ids=rostered_ids or set(), scoring=scoring, limit=limit)
    result["league"] = league_info
    return _clean(result)


@app.get("/api/waivers/engine")
def api_waiver_engine(scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(current_user)):
    """Smart Match (needs your connected Sleeper team) plus the discovery
    feeds (market movers, deep dive, handcuffs) for everyone."""
    scoring = _effective_scoring(scoring, user)
    league_id = roster_id = None
    espn_ctx = None
    note = None
    if user:
        active = db.get_active_team(user["id"])
        if active and active.get("platform") != "espn":
            league_id, roster_id = active["league_id"], int(active["roster_id"])
            if scoring is None:
                try:
                    scoring = sleeper_layer.league_snapshot(league_id)["scoring"]
                except Exception as e:
                    print(f"[waivers] couldn't load league scoring: {e}")
        elif active:
            try:
                espn_s2, swid = db.get_espn_secrets(user["id"])
                eleague = espn_layer.get_league(active["league_id"], espn_layer.resolve_year(), espn_s2, swid)
                espn_ctx = {"league": eleague, "team_id": int(active["roster_id"])}
                if scoring is None:
                    scoring = espn_layer.scoring_from_espn(eleague)
            except Exception as e:
                print(f"[waivers] couldn't load ESPN league: {e}")
                note = "Couldn't read your ESPN league just now, so these lists don't hide players already rostered. " + _espn_error_message(e)
    try:
        result = waivers_layer.build(league_id, roster_id, scoring=scoring, espn=espn_ctx)
    except Exception as e:
        raise _league_http_error(e, "build your waiver list")
    result["note"] = note
    return _clean(result)


# ------------------------------------------------------------- league sync ----
@app.get("/api/sleeper/{league_id}")
def api_sleeper_league(league_id: str, refresh: bool = False):
    try:
        snap = sleeper_layer.league_snapshot(league_id, force=refresh)
    except Exception as e:
        raise _league_http_error(e, "load that Sleeper league")
    return _clean(snap)


@app.get("/api/espn/{league_id}")
def api_espn_league(league_id: str, year: Optional[int] = None, user=Depends(current_user)):
    """Real ESPN league sync (see engine/espn.py) — raw league snapshot,
    same shape /api/sleeper/{league_id} returns. My Team, Waivers, Trade
    (team list + roster browsing), and League News all sync a connected
    ESPN team the same as a Sleeper one now; Trade Finder's auto-suggest
    is the one decision tool still Sleeper-only (see README Roadmap).
    Public leagues work signed out; a private league needs the signed-in
    user's own espn_s2/SWID from Settings (never sent back to the client
    — see engine/db.py get_espn_secrets)."""
    espn_s2, swid = db.get_espn_secrets(user["id"]) if user else (None, None)
    year = year or espn_layer.resolve_year()
    try:
        snap = espn_layer.league_snapshot(league_id, year, espn_s2=espn_s2, swid=swid)
    except Exception as e:
        raise _league_http_error(e, "load that ESPN league")
    return _clean(snap)


class ConnectTeamRequest(BaseModel):
    league_id_or_url: str
    platform: str = "sleeper"


def _espn_teams_for_lookup(league_id, user):
    """Same shape api_teams_lookup already returns for Sleeper
    (league_id/league_name/scoring/teams[roster_id,team_name,owner,
    avatar_url,player_ids]) built from engine/espn.py's own richer
    per-team shape, so the frontend's existing pick-your-team flow (see
    static/app.js renderGateConnectLeague) works unmodified for either
    platform."""
    espn_s2, swid = db.get_espn_secrets(user["id"]) if user else (None, None)
    year = espn_layer.resolve_year()
    snap = espn_layer.league_snapshot(league_id, year, espn_s2=espn_s2, swid=swid)
    return {
        "league_id": snap["league_id"], "league_name": snap["league_name"], "scoring": snap["scoring"],
        "teams": [{
            "roster_id": t["team_id"], "team_name": t["team_name"], "owner": t["owner"],
            "avatar_url": t["logo_url"], "player_ids": [p["espn_id"] for p in t["roster"]],
        } for t in snap["teams"]],
    }


def _plain_error(e, what="load that"):
    """Words a user can act on for a failed league/Sleeper/ESPN call. Never the
    raw exception (library names, URLs, ids). ValueErrors from engine/tools.py
    are written for the user and pass through, except the id-lookup ones."""
    if isinstance(e, HTTPException):
        return str(e.detail)
    print(f"[plain-error] {what}: {type(e).__name__}: {e}")
    if type(e).__name__.startswith("ESPN"):
        return _espn_error_message(e)
    if isinstance(e, ValueError):
        msg = str(e)
        if "not found" in msg and ("roster_id" in msg or "team_id" in msg):
            return ("Your team wasn't found in that league any more. Open Settings and "
                    "reconnect your league, then try again.")
        return msg
    return (f"Couldn't {what} right now. Sleeper or ESPN may be slow or down. "
            "Try again in a minute.")


def _league_http_error(e, what="load that"):
    """HTTPException for a failed league call. Our own ValueErrors (bad input,
    team not in league) stay a 400; anything else is a Sleeper/ESPN/network
    failure, a 502, so the page offers Try again instead of 'go to Settings'."""
    if isinstance(e, HTTPException):
        return e
    status = getattr(getattr(e, "response", None), "status_code", None)
    if status in (400, 404):
        # Sleeper/ESPN answered, and said there is nothing at that id: the person typed something wrong
        print(f"[plain-error] {what}: not found ({status})")
        return HTTPException(400, "Couldn't find that league. Check the ID or URL and try again.")
    msg = _plain_error(e, what)
    user_fixable = isinstance(e, ValueError) or type(e).__name__ in ("ESPNAccessDenied", "ESPNInvalidLeague")
    return HTTPException(400 if user_fixable else 502, msg)


def _espn_error_message(e):
    """Plain-English reason an ESPN league couldn't be loaded. ESPN gives
    the same refusal for a private league as for bad cookies, and the
    library's own wording means nothing to a user."""
    name = type(e).__name__
    if name == "ESPNAccessDenied":
        return ("That ESPN league isn't public, so Lineup Lab can't read it. "
                "In ESPN go to League → Settings → Basic Settings and tick "
                "\"Make League Viewable to Public\" (commissioner only), then try again.")
    if name == "ESPNInvalidLeague":
        return ("ESPN says that league doesn't exist for this season. Check the league ID "
                "(the number after leagueId= in the ESPN URL).")
    return "Couldn't load that ESPN league right now. Try again in a minute; if it keeps happening, check the league is public."


lookup_rate_limit = rate_limit("lookup", limit=30, window_seconds=60)


def _sleeper_leagues_for_username(username):
    try:
        found = sleeper_layer.user_leagues(username)
    except Exception as e:
        print(f"[sleeper] username lookup failed: {type(e).__name__}")
        raise HTTPException(502, "Couldn't reach Sleeper just now. Try again in a minute, or paste your league's URL.")
    if found is None:
        raise HTTPException(400, f'Sleeper has no user called "{username}". Check the spelling, or paste your '
                                 "league's URL instead.")
    if not found["leagues"]:
        raise HTTPException(400, f'"{username}" has no Sleeper NFL leagues this season. Paste the league URL or ID instead.')
    return {"leagues": found["leagues"], "sleeper_user_id": found["user_id"]}


@app.post("/api/teams/lookup", dependencies=[Depends(lookup_rate_limit)])
def api_teams_lookup(req: ConnectTeamRequest, user=Depends(current_user)):
    """Step 1 of connecting a team: accepts a bare league ID OR a pasted
    league URL for either platform, and returns that league's teams to
    pick from. For Sleeper a username works too: it returns {"leagues": [...]}
    to pick one, which is then looked up by its ID. A private ESPN league needs the signed-in user's own
    espn_s2/SWID already saved in Settings (see engine/db.py
    get_espn_secrets) — a public one works signed out, same as Sleeper."""
    if req.platform == "espn":
        league_id = espn_layer.parse_league_id(req.league_id_or_url)
        if not league_id:
            raise HTTPException(400, "Couldn't find a league ID in that — paste the league URL or its numeric ID.")
        try:
            return _clean(_espn_teams_for_lookup(league_id, user))
        except Exception as e:
            raise HTTPException(400, _espn_error_message(e))

    username = sleeper_layer.parse_username(req.league_id_or_url)
    if username:
        return _sleeper_leagues_for_username(username)
    league_id = sleeper_layer.parse_league_id(req.league_id_or_url)
    if not league_id:
        raise HTTPException(400, "Couldn't find a league in that — type your Sleeper username, or paste the league "
                                 "URL or its numeric ID.")
    try:
        snap = sleeper_layer.league_snapshot(league_id)
    except (TypeError, AttributeError, KeyError):
        # Sleeper answers an unknown league id with an empty body, which the snapshot can't unpack
        raise HTTPException(400, "Couldn't find that league. Check the ID or URL and try again.")
    except Exception as e:
        raise _league_http_error(e, "load that Sleeper league")
    return _clean(snap)


class AddTeamRequest(BaseModel):
    league_id: str
    league_name: Optional[str] = None
    roster_id: int
    team_name: str
    avatar_url: Optional[str] = None
    platform: str = "sleeper"


@app.get("/api/teams")
def api_teams_list(user=Depends(require_user)):
    return {"teams": db.list_connected_teams(user["id"])}


def _track_first_league(user_id, platform, session):
    """HeyCatch's "league_connected": the first league on the account, so a second or re-added one doesn't count again."""
    try:
        if heycatch.enabled() and len(db.list_connected_teams(user_id)) == 1:
            heycatch.track("league_connected", user_id, {"platform": platform}, session)
    except Exception as e:
        print(f"[heycatch] couldn't check for a first league: {type(e).__name__}")


@app.post("/api/teams")
def api_teams_add(req: AddTeamRequest, request: Request, background: BackgroundTasks, user=Depends(require_user)):
    if sample_league.is_sample(req.league_id):
        raise HTTPException(400, "The sample league is only for looking around. Connect your own league.")
    team = db.add_connected_team(
        user["id"], req.platform, req.league_id, req.roster_id, req.team_name, req.league_name, req.avatar_url,
    )
    if not campaigns_layer.in_app(request.headers.get("user-agent")):
        background.add_task(_track_first_league, user["id"], req.platform, heycatch.session_id(request.headers))
    return team


@app.post("/api/teams/{team_id}/activate")
def api_teams_activate(team_id: int, user=Depends(require_user)):
    try:
        db.set_active_team(user["id"], team_id)
    except db.AuthError as e:
        raise HTTPException(404, str(e))
    return {"teams": db.list_connected_teams(user["id"])}


@app.delete("/api/teams/{team_id}")
def api_teams_remove(team_id: int, user=Depends(require_user)):
    try:
        db.remove_connected_team(user["id"], team_id)
    except db.AuthError as e:
        raise HTTPException(404, str(e))
    return {"teams": db.list_connected_teams(user["id"])}


# ------------------------------------------------------------- league chat ----
def user_rate_limit(key_prefix: str, limit: int, window_seconds: int):
    """Same sliding window as rate_limit, keyed by signed-in user so a league
    sharing one network address (a dorm, a bar) doesn't share one budget."""
    def dep(user=Depends(require_user)):
        bucket = _RATE_BUCKETS[f"{key_prefix}:u{user['id']}"]
        now = time.time()
        while bucket and now - bucket[0] > window_seconds:
            bucket.popleft()
        if len(bucket) >= limit:
            raise HTTPException(429, "Slow down a little and try again.")
        bucket.append(now)
    return dep


chat_challenge_limit = user_rate_limit("chat_challenge", limit=5, window_seconds=10 * 60)
chat_join_limit = user_rate_limit("chat_join", limit=10, window_seconds=10 * 60)
chat_poll_limit = user_rate_limit("chat_poll", limit=30, window_seconds=60)
chat_post_limit = user_rate_limit("chat_post", limit=10, window_seconds=60)
chat_report_limit = user_rate_limit("chat_report", limit=10, window_seconds=60)


class ChatLeague(BaseModel):
    platform: str = "sleeper"
    league_id: str


class ChatJoin(ChatLeague):
    token: str


class ChatPost(ChatLeague):
    body: str


class ChatReport(BaseModel):
    message_id: int


class ChatMute(ChatLeague):
    user_id: int
    minutes: int


def _chat(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except chat_layer.ChatError as e:
        raise HTTPException(e.status, str(e))


def _valid_league_id(league_id: str):
    """Sleeper league IDs are plain digits. This id goes into a Sleeper URL and a
    cache filename, so anything else is refused before it gets there."""
    if not re.fullmatch(r"\d{1,32}", league_id or ""):
        raise HTTPException(400, "That doesn't look like a Sleeper league ID.")


def _sleeper_only(platform: str):
    if platform != "sleeper":
        raise HTTPException(400, "League chat is Sleeper-only for now.")


@app.post("/api/chat/challenge", dependencies=[Depends(chat_challenge_limit)])
def api_chat_challenge(req: ChatLeague, user=Depends(require_user)):
    """Step 1 of joining: a one-time code to paste into the user's Sleeper team name."""
    _sleeper_only(req.platform)
    _valid_league_id(req.league_id)
    token = _chat(chat_layer.create_challenge, user["id"], req.platform, req.league_id)
    return {"token": token, "expires_in": chat_layer.CHALLENGE_TTL}


@app.post("/api/chat/join", dependencies=[Depends(chat_join_limit)])
def api_chat_join(req: ChatJoin, user=Depends(require_user)):
    """Step 2: re-read the league from Sleeper, find the code in a team name, add the member."""
    _sleeper_only(req.platform)
    _valid_league_id(req.league_id)
    proof = _chat(chat_layer.verify_sleeper_owner, user["id"], req.league_id, req.token)
    role = "moderator" if proof["is_commissioner"] else "member"
    member = _chat(chat_layer.add_member, user["id"], req.platform, req.league_id, proof["external_id"], role)
    return {"member": member}


@app.get("/api/chat/messages", dependencies=[Depends(chat_poll_limit)])
def api_chat_messages(platform: str = "sleeper", league_id: str = Query(...), after: str = "0",
                      user=Depends(require_user)):
    member = _chat(chat_layer.require_member, user["id"], platform, league_id)
    try:
        after_id = max(0, int(after))
    except ValueError:
        raise HTTPException(400, "after must be a message id.")
    messages = _chat(chat_layer.list_messages, platform, league_id, after=after_id)
    return _clean({"messages": messages, "role": member["role"]})


@app.post("/api/chat/messages", dependencies=[Depends(chat_post_limit)])
def api_chat_post(req: ChatPost, user=Depends(require_user)):
    return _clean({"message": _chat(chat_layer.post_message, user["id"], req.platform, req.league_id, req.body)})


@app.delete("/api/chat/messages/{message_id}")
def api_chat_delete(message_id: int, user=Depends(require_user)):
    _chat(chat_layer.delete_message, user["id"], message_id)
    return {"ok": True}


@app.post("/api/chat/report", dependencies=[Depends(chat_report_limit)])
def api_chat_report(req: ChatReport, user=Depends(require_user)):
    _chat(chat_layer.report_message, user["id"], req.message_id)
    return {"ok": True}


@app.post("/api/chat/mute")
def api_chat_mute(req: ChatMute, user=Depends(require_user)):
    _chat(chat_layer.mute_member, user["id"], req.user_id, req.platform, req.league_id, req.minutes)
    return {"ok": True}


MYTEAM_TTL = 20            # seconds a computed My Team is reused: several panels ask for it as a page opens
_MYTEAM_CACHE = {}         # key -> (computed_at, active_team, result)


def _active_team(user):
    """The user's active connected league. The sample league's stand-in user (see /api/sample below) has a fixed one and
    is recognized by identity, so nothing a request sends can ever select it here."""
    return SAMPLE_TEAM if user is SAMPLE_USER else db.get_active_team(user["id"])


def _compute_my_team(user, active, week, scoring):
    try:
        if active.get("platform") == "espn":
            espn_s2, swid = db.get_espn_secrets(user["id"])
            return tools.my_team_espn(active["league_id"], int(active["roster_id"]), scoring=scoring, week=week,
                                       espn_s2=espn_s2, swid=swid)
        return tools.my_team(active["league_id"], int(active["roster_id"]), scoring=scoring, week=week)
    except Exception as e:
        raise _league_http_error(e, "load your team")


def _load_my_team(user, week, scoring, refresh=False):
    """my_team()/my_team_espn() for the user's active connected league. `refresh` drops the cached rosters and
    lineups first, so a player just added or dropped on the league site shows up now. The result is reused for
    MYTEAM_TTL seconds, and requests that arrive together wait for one computation instead of each doing it."""
    active = _active_team(user)
    if not active:
        raise HTTPException(400, "connect a league in Settings first")
    if refresh:
        tools._NEWS_ROSTER_CACHE.clear()
        for k in [k for k in _LIVE_BASE_CACHE if k[0] == user["id"]]:     # live points must follow the roster just fetched
            _LIVE_BASE_CACHE.pop(k, None)
        if active.get("platform") == "espn":
            espn_layer.clear_league_cache()
        else:
            sleeper_layer.clear_league_caches(active["league_id"])
    scoring = _effective_scoring(scoring, user)
    key = (user["id"], active.get("platform"), str(active["league_id"]), str(active["roster_id"]), week,
           json.dumps(scoring, sort_keys=True, default=str))
    with FLIGHT.hold(("myteam", key)):
        hit = _MYTEAM_CACHE.get(key)
        if hit and not refresh and time.time() - hit[0] < MYTEAM_TTL:
            return hit[1], copy.deepcopy(hit[2])
        result = _compute_my_team(user, active, week, scoring)          # an exception is not cached
        if len(_MYTEAM_CACHE) > 200:
            _MYTEAM_CACHE.clear()
        _MYTEAM_CACHE[key] = (time.time(), active, result)
    return active, copy.deepcopy(result)


@app.get("/api/myteam")
def api_my_team(week: Optional[int] = Query(None, ge=1, le=25), refresh: bool = Query(False),
                 scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(require_user)):
    _, result = _load_my_team(user, week, scoring, refresh=refresh)
    # matchup win probability from pregame projections (engine/win_prob.py); the live endpoint refreshes it during games
    result["win_prob"] = win_prob_layer.pregame_win_prob(result.get("my_team"), result.get("opponent"))
    result["win_prob_inputs"] = win_prob_layer.pregame_inputs(result.get("my_team"), result.get("opponent"))
    return _clean(result)


# ---- live scoring + live projections on My Team (polled ~every 30 s while games are on) ----
LIVE_BASE_TTL = 300        # the slim starter list (ids, pregame PROJ) is rebuilt at most this often; polls never rebuild boards
_LIVE_BASE_CACHE = {}      # key -> (computed_at, base)


def _live_base(user, week, scoring):
    active = db.get_active_team(user["id"])
    if not active:
        raise HTTPException(400, "connect a league in Settings first")
    eff = _effective_scoring(scoring, user)
    key = (user["id"], active.get("platform"), str(active["league_id"]), str(active["roster_id"]), week,
           json.dumps(eff, sort_keys=True, default=str))
    hit = _LIVE_BASE_CACHE.get(key)
    if hit and time.time() - hit[0] < LIVE_BASE_TTL:
        return active, hit[1]
    _, result = _load_my_team(user, week, scoring)
    espn = active.get("platform") == "espn"
    crosswalk = espn_layer.id_crosswalk() if espn else sleeper_layer.id_crosswalk()
    base = myteam_live_layer.make_base(result, crosswalk, "espn" if espn else "sleeper")
    if len(_LIVE_BASE_CACHE) > 200:
        _LIVE_BASE_CACHE.clear()
    _LIVE_BASE_CACHE[key] = (time.time(), base)
    return active, base


def _live_points(user, active, base):
    """{"source", "by_roster", "note"}: the league site's own points so far; source None (and a note) if unavailable."""
    rosters = [t["roster_id"] for t in (base["my_team"], base["opponent"]) if t]
    week = base["week"]
    try:
        if active.get("platform") == "espn":
            espn_s2, swid = db.get_espn_secrets(user["id"])
            by = espn_layer.live_points(active["league_id"], espn_layer.resolve_year(), week, espn_s2, swid)
            return {"source": "espn", "by_roster": {r: by.get(r) or {} for r in rosters}}
        rows = sleeper_layer.live_matchups(active["league_id"], week)
        by = {m.get("roster_id"): {str(k): v for k, v in (m.get("players_points") or {}).items()} for m in rows}
        return {"source": "sleeper", "by_roster": {r: by.get(r) or {} for r in rosters}}
    except Exception as e:
        print(f"[myteam/live] points unavailable: {type(e).__name__}")
        return {"source": None, "by_roster": {}, "note": "live points are not available from the league site right now"}


# My Team's game lines read one box score per started game. A finished game's stats don't change, so it is read once
# instead of every 20 s, and only the small parsed form is kept (the raw ESPN feed is what's large).
_GAME_LINE_POOL = concurrent.futures.ThreadPoolExecutor(max_workers=4, thread_name_prefix="game-line")
_FINAL_BOX = {}            # game_id -> (read_at, parsed)
FINAL_BOX_TTL = 1800
FINAL_BOX_MAX = 32
GAME_LINE_WAIT = 6         # seconds a poll waits; a slower game simply has no stat line until the next one


def _read_game_box(game_id, final):
    hit = _FINAL_BOX.get(game_id)
    if final and hit and time.time() - hit[0] < FINAL_BOX_TTL:
        return hit[1]
    parsed = boxscore_layer.game_boxscore(game_id, keep_raw=False)
    if final and parsed.get("teams"):
        if len(_FINAL_BOX) >= FINAL_BOX_MAX:
            _FINAL_BOX.clear()
        _FINAL_BOX[game_id] = (time.time(), parsed)
    return parsed


def _game_stat_lines(base, games):
    """{player_id: short stat line} for both rosters. Never raises: a feed that fails just means no stat line."""
    try:
        wanted = {g: final for g, final in myteam_live_layer.box_games(base, games).items() if boxscore_layer.valid_game_id(g)}
        roster = myteam_live_layer.roster_of(base)
        jobs = [_GAME_LINE_POOL.submit(_read_game_box, g, final) for g, final in wanted.items()]
        done, _ = concurrent.futures.wait(jobs, timeout=GAME_LINE_WAIT) if jobs else (set(), set())
        out = {}
        for job in done:
            if job.exception() is None:
                out.update(boxscore_layer.stat_lines(job.result(), roster))
        return out
    except Exception as e:
        print(f"[myteam/live] game lines unavailable: {type(e).__name__}")
        return {}


@app.get("/api/myteam/live", dependencies=[Depends(myteam_live_rate_limit)])
def api_my_team_live(week: Optional[int] = Query(None, ge=1, le=25),
                     scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(require_user)):
    """Per-starter real points so far and live projection for my team and my opponent. Same auth and scoring params as
    /api/myteam; the heavy part (pregame PROJ for every player) is reused from that result, not rebuilt per poll."""
    active, base = _live_base(user, week, scoring)
    if base.get("live_week") is None or base.get("live_week") != base.get("week"):
        return _clean(myteam_live_layer.compose(base, [], None))
    games = live_scores_layer.live_scoreboard()
    return _clean(myteam_live_layer.compose(base, games, _live_points(user, active, base), stats=_game_stat_lines(base, games)))


# ---- the sample league: the real screens on a made-up league, with no account (engine/sample_league.py) ----
# Read-only and separate from every real endpoint: these routes take no user, no league id and no scoring, never read a
# session and never reach the database. The three big answers are computed at most once per SAMPLE_TTL for everybody and
# kept as ready-to-send bytes, so a crowd costs one computation. An answer is never served past the next kickoff in its
# week: advice on a game that has started would be wrong.
SAMPLE_USER = {"id": "sample", "username": "Sample"}       # compared by identity; current_user() can never return it
SAMPLE_TEAM = {"platform": "sleeper", "league_id": sample_league.LEAGUE_ID, "roster_id": 1}
SAMPLE_TTL = 60 * 60
SAMPLE_COMPARE_MAX = 64                                     # comparisons kept
SAMPLE_COMPARE_PER_MINUTE = 40                              # new comparisons computed a minute, for all visitors together
_SAMPLE_CACHE = {}                                          # what -> (fresh_until, never_after, week, bytes)
_SAMPLE_WEEK = {"at": 0.0, "week": None, "over": False}
_SAMPLE_COMPUTED = deque()
sample_rate_limit = rate_limit("sample", limit=60, window_seconds=60)
sample_compare_rate_limit = rate_limit("sample_compare", limit=20, window_seconds=60)


def _sample_week():
    """(week, season_over), checked at most once a minute."""
    if _SAMPLE_WEEK["week"] is None or time.time() - _SAMPLE_WEEK["at"] > 60:
        week, over = sample_league.pick_week(load_bundle()["schedule"])
        _SAMPLE_WEEK.update(at=time.time(), week=week, over=over)
    return _SAMPLE_WEEK["week"], _SAMPLE_WEEK["over"]


def _sample_scoring():
    return sleeper_layer.scoring_from_sleeper(sample_league.SCORING).as_dict()


def _sample_answer(what, compute):
    """The shared answer for `what`. While someone is refreshing an aging copy everyone else still gets that copy."""
    week, over = _sample_week()

    def usable(hit, until):
        return hit and hit[2] == week and time.time() < hit[until]

    hit = _SAMPLE_CACHE.get(what)
    key = ("sample", what)
    if not usable(hit, 0) and not (usable(hit, 1) and FLIGHT.busy(key)):
        with FLIGHT.hold(key):
            hit = _SAMPLE_CACHE.get(what)
            if not usable(hit, 0):
                try:
                    sample_league.league()                  # drafted before the work below asks for it
                    data = compute(week, over)
                except HTTPException:
                    raise
                except Exception as e:
                    raise _league_http_error(e, "load the sample league")
                now = time.time()
                kickoff = sample_league.next_kickoff(load_bundle()["schedule"], week)
                never_after = kickoff.timestamp() if kickoff else now + 24 * 3600
                hit = (min(now + SAMPLE_TTL, never_after), never_after, week, json.dumps(_clean(data)).encode())
                for old in [k for k, v in list(_SAMPLE_CACHE.items()) if v[2] != week]:
                    _SAMPLE_CACHE.pop(old, None)
                while len(_SAMPLE_CACHE) > SAMPLE_COMPARE_MAX + 4:
                    _SAMPLE_CACHE.pop(next((k for k in _SAMPLE_CACHE if isinstance(k, tuple)), None), None)
                _SAMPLE_CACHE[what] = hit
    return Response(content=hit[3], media_type="application/json", headers={
        "Cache-Control": f"public, max-age={max(0, min(60, int(hit[1] - time.time())))}"})


def _sample_team_answer(week, over):
    out = api_my_team(week=week, refresh=False, scoring=_sample_scoring(), user=SAMPLE_USER)
    # no live week: a sample is not polled, and its games are not "in progress" for anybody
    return {**out, "live_week": None, "sample": {"season_over": over}}


def _sample_lab_answer(week, over):
    return api_startsit_labs_choice(week=week, scoring=_sample_scoring(), user=SAMPLE_USER)


@app.get("/api/sample/myteam", dependencies=[Depends(sample_rate_limit)])
def api_sample_my_team():
    return _sample_answer("myteam", _sample_team_answer)


@app.get("/api/sample/preview", dependencies=[Depends(sample_rate_limit)])
def api_sample_preview():
    """The sample lineup and this week's one call, small enough for the landing page and the Daily Drive end screen."""
    def compute(week, over):
        team = json.loads(_sample_answer("myteam", _sample_team_answer).body)
        lab = {} if over else json.loads(_sample_answer("labs-choice", _sample_lab_answer).body)
        return sample_league.preview(team, lab, over)
    return _sample_answer("preview", compute)


@app.get("/api/sample/startsit/suggestions", dependencies=[Depends(sample_rate_limit)])
def api_sample_suggestions():
    return _sample_answer("suggestions", lambda week, over: api_startsit_suggestions(
        week=week, scoring=_sample_scoring(), user=SAMPLE_USER))


@app.get("/api/sample/startsit/labs-choice", dependencies=[Depends(sample_rate_limit)])
def api_sample_labs_choice():
    return _sample_answer("labs-choice", _sample_lab_answer)


@app.get("/api/sample/waivers/engine", dependencies=[Depends(sample_rate_limit)])
def api_sample_waivers():
    def compute(week, over):
        clock = sample_league.waiver_clock(load_bundle()["schedule"], week)
        out = waivers_layer.build(sample_league.LEAGUE_ID, SAMPLE_TEAM["roster_id"], scoring=_sample_scoring(), now=clock)
        return {**out, "note": None}
    return _sample_answer("waivers", compute)


class SampleCompare(BaseModel):
    player_ids: List[str]


@app.post("/api/sample/startsit", dependencies=[Depends(sample_compare_rate_limit)])
def api_sample_compare(req: SampleCompare):
    """Compare players on the sample roster, as Start/Sit does. Nothing is logged: there is no track record here."""
    _check_startsit_size(req)
    crosswalk = sleeper_layer.id_crosswalk()
    if not set(req.player_ids) <= {crosswalk.get(p) for p in sample_league.league()["rosters"][0]["players"]}:
        raise HTTPException(400, "The sample compares players on the sample roster. Connect your league to compare your own.")
    ids = sorted(req.player_ids)

    def compute(week, over):
        now = time.time()
        while _SAMPLE_COMPUTED and now - _SAMPLE_COMPUTED[0] > 60:
            _SAMPLE_COMPUTED.popleft()
        if len(_SAMPLE_COMPUTED) >= SAMPLE_COMPARE_PER_MINUTE:
            raise HTTPException(429, "The sample is busy right now. Try again in a minute.")
        _SAMPLE_COMPUTED.append(now)
        return _startsit_comparison(StartSitRequest(player_ids=ids, week=week), SAMPLE_USER, _sample_scoring())
    return _sample_answer(("compare", *ids), compute)


@app.get("/api/myteam/bracket", dependencies=[Depends(myteam_bracket_rate_limit)])
def api_my_team_bracket(which: str = Query("winners", pattern="^(winners|losers)$"), user=Depends(require_user)):
    """The league's real playoff bracket (Sleeper winners/losers bracket) with the signed-in user's path marked.
    {available: false, reason} when there is nothing true to draw: not in playoffs yet, or a league site (ESPN) whose
    bracket we don't read. Never a half-built bracket."""
    active = db.get_active_team(user["id"])
    if not active:
        raise HTTPException(400, "connect a league in Settings first")
    if active.get("platform") == "espn":
        return {"available": False, "reason": "Bracket unavailable for this league."}
    try:
        return _clean(bracket_layer.build_sleeper(active["league_id"], active.get("roster_id"), which=which))
    except Exception as e:
        raise _league_http_error(e, "load your playoff bracket")


# --------------------------------------------------- lineup inputs (Start/Sit lineup advisor) ----
def _lineup_inputs(result):
    """(slots, starter_ids, players_by_id) from a my_team() result."""
    roster = result["my_team"]["players"]
    starters = [p for p in roster if p.get("is_starter")]
    slots = [p.get("slot") or p.get("position") for p in starters]
    players = {p["player_id"]: {"name": p.get("player_display_name"), "position": p.get("position"),
                                "team": p.get("recent_team"), "PROJ": p.get("PROJ") or 0.0,
                                "injury_status": p.get("injury_status")} for p in roster
               if not p.get("empty") and (p.get("is_starter") or not p.get("inactive_roster"))}
    # an empty starting slot keeps its place (None), so every other starter stays paired with his own slot
    return slots, [None if p.get("empty") else p["player_id"] for p in starters], players


@app.get("/api/league/trades")
def api_league_trades(seen: str = Query("", description="comma-separated trade ids already seen"),
                      user=Depends(require_user)):
    """Completed trades in the user's Sleeper league, newest first, with the
    ones not in `seen` flagged new."""
    active = db.get_active_team(user["id"])
    if not active:
        raise HTTPException(400, "connect a league in Settings first")
    if active.get("platform") == "espn":
        try:
            espn_s2, swid = db.get_espn_secrets(user["id"])
            league = espn_layer.get_league(active["league_id"], espn_layer.resolve_year(), espn_s2, swid)
            try:
                activity = league.recent_activity(size=100, msg_type="TRADED") if (espn_s2 and swid) else []
            except Exception:
                activity = []  # the completed-trade feed needs a login; pending trades are public
            trades = league_trades_layer.espn_trade_log(league, activity)
        except Exception as e:
            raise _league_http_error(e, "load the league's trades")
        new_ids = {t["id"] for t in league_trades_layer.new_trades(trades, [x for x in seen.split(",") if x])}
        for t in trades:
            t["is_new"] = t["id"] in new_ids
        return _clean({"trades": trades})
    try:
        live = sleeper_layer.get_nfl_state().get("week") or 1
        trades = league_trades_layer.league_trades(active["league_id"], range(1, max(1, int(live)) + 1))
    except Exception as e:
        raise _league_http_error(e, "load the league's trades")
    new_ids = {t["id"] for t in league_trades_layer.new_trades(trades, [x for x in seen.split(",") if x])}
    for t in trades:
        t["is_new"] = t["id"] in new_ids
    return _clean({"trades": trades})


@app.get("/api/league/overview")
def api_league_overview(refresh: bool = Query(False, description="skip the 5-minute cache"), user=Depends(require_user)):
    """Everything the My League tab shows for the user's active league (standings, playoff picture, power
    rankings, teams, activity, weekly recap, trade look-back), built by engine/my_league.py. Sections the league's
    platform can't supply come back as {available: false, reason}."""
    active = db.get_active_team(user["id"])
    if not active:
        raise HTTPException(400, "connect a league in Settings first")
    try:
        if active.get("platform") == "espn":
            espn_s2, swid = db.get_espn_secrets(user["id"])
            league = espn_layer.get_league(active["league_id"], espn_layer.resolve_year(), espn_s2, swid)
            data = my_league_layer.build_espn(active["league_id"], active.get("roster_id"), league, espn_s2, swid, force=refresh)
        else:
            data = my_league_layer.build_sleeper(active["league_id"], active.get("roster_id"), force=refresh)
    except Exception as e:
        raise _league_http_error(e, "load your league")
    return _clean(data)


# --------------------------------------------------------------------- draft ----
@app.get("/api/myteam/drafts")
def api_my_drafts(user=Depends(require_user)):
    """List the active team's league's drafts (usually one), so the frontend
    can find the draft_id without the user hunting for it."""
    active = db.get_active_team(user["id"])
    if not active:
        raise HTTPException(400, "connect a league in Settings first")
    if active.get("platform") == "espn":
        # Live draft support is Sleeper-only by design (see README
        # Roadmap) — an empty list here just hides the draft-board entry
        # point in the UI, same as "no active draft" for a Sleeper
        # league, rather than surfacing an error for a totally normal
        # "your league is ESPN" case.
        return {"roster_id": active["roster_id"], "drafts": []}
    try:
        drafts = sleeper_layer.get_league_drafts(active["league_id"])
    except Exception as e:
        raise _league_http_error(e, "load drafts")
    return {"roster_id": active["roster_id"], "drafts": _clean(drafts)}


@app.get("/api/draft/{draft_id}")
def api_draft_board(draft_id: str, roster_id: Optional[int] = Query(None),
                     scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(current_user)):
    scoring = _effective_scoring(scoring, user)
    if roster_id is None and user:
        # convenience: if signed in, default to the active team's roster_id
        # (the frontend gets draft_id from /api/myteam/drafts, which is
        # already scoped to that same league, so this is a safe default —
        # an explicit ?roster_id= always overrides it)
        active = db.get_active_team(user["id"])
        if active:
            roster_id = int(active["roster_id"])
    try:
        result = tools.draft_board(draft_id, my_roster_id=roster_id, scoring=scoring)
    except Exception as e:
        raise _league_http_error(e, "load the draft board")
    return _clean(result)


@app.get("/api/trade-finder")
def api_trade_finder(target_roster_id: Optional[int] = Query(None),
                      cursor: Optional[str] = Query(None, max_length=72),
                      give: Optional[List[str]] = Query(None, description="player_id(s) you want to shop — omit for need-driven auto suggestions"),
                      want: Optional[List[str]] = Query(None, max_length=2, description="player_id(s) you want to acquire: every suggestion lands them"),
                      scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(require_user)):
    active = db.get_active_team(user["id"])
    if not active:
        raise HTTPException(400, "connect a league in Settings first")
    scoring = _effective_scoring(scoring, user)
    try:
        if active.get("platform") == "espn":
            espn_s2, swid = db.get_espn_secrets(user["id"])
            result = tools.trade_finder_espn(active["league_id"], int(active["roster_id"]),
                                             target_roster_id=target_roster_id, give_player_ids=give,
                                             scoring=scoring, espn_s2=espn_s2, swid=swid, want_player_ids=want, cursor=cursor)
        else:
            result = tools.trade_finder(active["league_id"], int(active["roster_id"]),
                                         target_roster_id=target_roster_id, give_player_ids=give, scoring=scoring,
                                         want_player_ids=want, cursor=cursor)
    except Exception as e:
        raise _league_http_error(e, "find trades")
    if not cursor and result.get("suggestions"):
        # Activation: this user just got a real, non-empty result for their own
        # league. Best-effort only — analytics must never break the feature, and
        # the table won't exist until its migration is applied.
        try:
            db.record_activation_event(user["id"], "trade_finder_result_viewed", active["league_id"])
        except Exception as e:
            print(f"[activation] couldn't record trade_finder_result_viewed: {e}")
    return _clean(result)


@app.get("/api/trade/teams")
def api_trade_teams(user=Depends(require_user)):
    """Every team in your active league — populates the Trade tab's
    opponent switcher."""
    active = db.get_active_team(user["id"])
    if not active:
        raise HTTPException(400, "connect a league in Settings first")
    try:
        if active.get("platform") == "espn":
            espn_s2, swid = db.get_espn_secrets(user["id"])
            teams = tools.league_team_list_espn(active["league_id"], espn_s2=espn_s2, swid=swid)
            deadline = tools.trade_deadline(active["league_id"], "espn", espn_s2=espn_s2, swid=swid)
        else:
            teams = tools.league_team_list(active["league_id"])
            deadline = tools.trade_deadline(active["league_id"])
    except Exception as e:
        raise _league_http_error(e, "load the league's teams")
    return _clean({"my_roster_id": int(active["roster_id"]), "teams": teams, "deadline": deadline})


@app.get("/api/trade/roster")
def api_trade_roster(roster_id: int = Query(...), scoring: Optional[dict] = Depends(scoring_from_query),
                      user=Depends(require_user)):
    """One team's full roster with real values — either side of the Trade
    tab's split-screen builder."""
    active = db.get_active_team(user["id"])
    if not active:
        raise HTTPException(400, "connect a league in Settings first")
    scoring = _effective_scoring(scoring, user)
    try:
        if active.get("platform") == "espn":
            espn_s2, swid = db.get_espn_secrets(user["id"])
            result = tools.roster_player_list_espn(active["league_id"], roster_id, scoring=scoring,
                                                     espn_s2=espn_s2, swid=swid)
        else:
            result = tools.roster_player_list(active["league_id"], roster_id, scoring=scoring)
    except Exception as e:
        raise _league_http_error(e, "load that roster")
    return _clean(result)


# ------------------------------------------------------------ trade hub alerts ----
trade_alerts_rate_limit = rate_limit("trade_alerts", limit=60, window_seconds=60)
_TRADE_ALERT_NOTE = {
    "sleeper": "Sleeper only shares trades once they are complete (proposed offers stay behind your Sleeper login, which "
               "Lineup Lab never asks for). Alerts cover trades that went through in your league.",
    "espn": "ESPN lists pending trades publicly, so offers that involve your team show up here as soon as they are proposed.",
}


def _is_missing_table(e):
    """True only for 'the table does not exist' (Postgres 42P01; SQLite's wording in the in-memory test stand-in)."""
    if getattr(e, "sqlstate", None) == "42P01":
        return True
    try:
        from psycopg import errors as _pg_errors
        if isinstance(e, _pg_errors.UndefinedTable):
            return True
    except ImportError:
        pass
    return type(e).__module__.startswith("sqlite3") and "no such table" in str(e)


@app.get("/api/trade/alerts", dependencies=[Depends(trade_alerts_rate_limit)])
def api_trade_alerts(user=Depends(require_user)):
    """New trade events in the account's leagues, as Lineup Lab notifications. Polls the league feeds at most once
    every SYNC_MIN_GAP seconds per account (the feeds are cached too); everything else reads the stored rows."""
    try:
        teams = db.list_connected_teams(user["id"])
        if not teams:
            return {"available": True, "unread": 0, "items": [], "note": None}
        active = db.get_active_team(user["id"]) or teams[0]
        ordered = [active] + [t for t in teams if t["id"] != active["id"]]
        sync = trade_alerts_layer.sync_user(user["id"], ordered)
        items = [trade_alerts_layer.public_item(r) for r in db.list_trade_notifications(user["id"])]
        unread = db.count_unread_trade_notifications(user["id"])
    except Exception as e:
        if _is_missing_table(e):
            # the trade_notifications migration is not applied yet: the app keeps working without alerts
            print("[trade-alerts] unavailable: table missing")
            return {"available": False, "unread": 0, "items": [], "note": None}
        # anything else is a real failure: say so, and the client keeps what it last showed
        print(f"[trade-alerts] failed: {type(e).__name__}: {e}")
        raise HTTPException(503, "Couldn't load trade alerts right now.")
    return _clean({"available": True, "unread": unread, "items": items,
                   "active_league_id": str(active["league_id"]), "synced": sync["synced"], "new": sync["new"],
                   "note": _TRADE_ALERT_NOTE.get(active.get("platform") or "sleeper")})


class TradeAlertsReadRequest(BaseModel):
    ids: Optional[List[int]] = None
    all: bool = False


@app.post("/api/trade/alerts/read", dependencies=[Depends(trade_alerts_rate_limit)])
def api_trade_alerts_read(req: TradeAlertsReadRequest, user=Depends(require_user)):
    if not req.all and not req.ids:
        raise HTTPException(400, "say which alerts to mark read")
    try:
        changed = db.mark_trade_notifications_read(user["id"], None if req.all else req.ids)
    except Exception as e:
        print(f"[trade-alerts] couldn't mark read: {type(e).__name__}")
        raise HTTPException(503, "Couldn't update alerts right now.")
    return {"status": "ok", "changed": changed}


# --------------------------------------------------------------------- news ----
@app.get("/api/news")
def api_news(scope: str = Query("team", pattern="^(team|opponent|league|favorite)$"),
             team: Optional[str] = Query(None, max_length=3), user=Depends(current_user)):
    """Four tabs, one feed underneath:
      - favorite: every headline naming the favorite NFL team in `team` (public, no roster needed)
      - team: headlines matched to your own roster
      - opponent: headlines matched to this week's real head-to-head opponent
      - league: every headline, with ones matching anyone rostered in your
        league surfaced first (an item's own `matched_players` — attached
        whether or not the whole feed is filtered to it — tells the client
        which player a given headline is about)."""
    items = news_layer.all_headlines()

    if scope == "favorite":
        code = (team or "").upper()
        if code not in news_layer.TEAM_CODES:
            raise HTTPException(422, "team must be an NFL team code")
        try:
            players = tools.team_player_roster(code)
        except Exception as e:
            print(f"[news] couldn't load {code} players: {e}")
            players = []
        return {"scope": "favorite", "team": code, "items": _clean(news_layer.team_headlines(items, code, players=players)),
                "sources": list(news_layer.FEEDS)}

    if scope == "league":
        league_players = []
        if user:
            active = db.get_active_team(user["id"])
            if active:
                try:
                    if active.get("platform") == "espn":
                        espn_s2, swid = db.get_espn_secrets(user["id"])
                        league_players = tools.league_all_player_names_espn(active["league_id"],
                                                                              espn_s2=espn_s2, swid=swid)
                    else:
                        league_players = tools.league_all_player_names(active["league_id"])
                except Exception as e:
                    print(f"[news] couldn't build league name list: {e}")
        matched = news_layer.filter_for_players(items, league_players)          # strongest match first
        seen = {it["link"] for it in matched}
        rest = sorted((it for it in items if it["link"] not in seen), key=lambda it: -(it.get("ts") or 0))
        return {"scope": "league", "items": _clean((matched + rest)[:40]), "sources": list(news_layer.FEEDS)}

    if not user:
        return {"scope": scope, "items": [], "requires_team": True}
    active = db.get_active_team(user["id"])
    if not active:
        return {"scope": scope, "items": [], "requires_team": True}
    try:
        # Same platform split as _load_my_team: an ESPN team's league id
        # means nothing to Sleeper, so the Sleeper-only my_team() 400'd the
        # Team and Opponent news tabs for every ESPN-connected user.
        if active.get("platform") == "espn":
            espn_s2, swid = db.get_espn_secrets(user["id"])
            team = tools.my_team_espn(active["league_id"], int(active["roster_id"]), espn_s2=espn_s2, swid=swid)
        else:
            # names and teams only; my_team() would project every player just to get these
            team = tools.news_rosters(active["league_id"], int(active["roster_id"]))
    except Exception as e:
        raise _league_http_error(e, "load league news")

    if scope == "opponent":
        if not team["opponent"]:
            return {"scope": "opponent", "team_name": None, "items": [],
                     "message": f"No head-to-head opponent set for week {team['nfl_week']} yet."}
        filtered = news_layer.filter_for_players(items, team["opponent"]["players"], include_team_news=True)
        return {"scope": "opponent", "team_name": team["opponent"]["team_name"], "items": _clean(filtered),
                "sources": list(news_layer.FEEDS)}

    filtered = news_layer.filter_for_players(items, team["my_team"]["players"], include_team_news=True)
    return {"scope": "team", "team_name": team["my_team"]["team_name"], "items": _clean(filtered),
            "sources": list(news_layer.FEEDS)}


team_rate_limit = rate_limit("team", limit=60, window_seconds=60)
TEAM_TTL = 300             # seconds a team page is reused
_TEAM_CACHE = {}
_MATCHUP_CACHE = {}


@app.get("/api/team/{code}", dependencies=[Depends(team_rate_limit)])
def api_team(code: str, lite: bool = Query(False), scoring: Optional[dict] = Depends(scoring_from_query)):
    """One NFL team's page (engine/team_page.py): record, week-by-week results, next game outlook,
    team stats, and the roster with next-game projections. `lite` is the record and games only (the header strip
    on every page asks for it). Public, and cached for a few minutes."""
    code = code.upper()
    if code not in news_layer.TEAM_CODES:
        raise HTTPException(404, "unknown team")
    key = (code, bool(lite), json.dumps(scoring, sort_keys=True, default=str))
    hit = _TEAM_CACHE.get(key)
    if hit and time.time() - hit[0] < TEAM_TTL:
        return hit[1]
    page = tools.team_profile(code, scoring=scoring, lite=lite)
    if page is None:
        raise HTTPException(404, "unknown team")
    page["logo"] = news_layer.team_logo(code)
    out = _clean(page)
    if len(_TEAM_CACHE) > 200:
        _TEAM_CACHE.clear()
    _TEAM_CACHE[key] = (time.time(), out)
    return out


@app.get("/api/live-scores")
def api_live_scores():
    """Real in-game NFL scores for the current week (see engine/live_scores.py)
    — public data, no sign-in required, cached for 20s server-side so a
    room full of open tabs doesn't turn into a request per tab."""
    return {"games": live_scores_layer.live_scoreboard()}


boxscore_rate_limit = rate_limit("boxscore", limit=60, window_seconds=60)


@app.get("/api/live-scores/{game_id}", dependencies=[Depends(boxscore_rate_limit)])
def api_game_boxscore(game_id: str, scoring: Optional[dict] = Depends(scoring_from_query),
                      user=Depends(current_user)):
    """Both teams' player stat lines for one game (engine/boxscore.py). Public;
    when the caller is signed in with a connected league, their players are
    flagged `mine` and every skill player carries fantasy points under that
    league's scoring. A roster that can't be loaded just means no highlights."""
    if not boxscore_layer.valid_game_id(game_id):
        raise HTTPException(400, "bad game id")
    parsed = boxscore_layer.game_boxscore(game_id)
    roster = None
    if user:
        try:
            _, team = _load_my_team(user, None, scoring)
            roster = team["my_team"]["players"]
        except Exception as e:
            print(f"[boxscore] no roster to highlight: {e}")
    try:
        pts_scoring = _effective_scoring(scoring, user)
    except Exception as e:   # settings store down: show default-PPR points rather than failing public data
        print(f"[boxscore] scoring settings unavailable, using default: {e}")
        pts_scoring = scoring
    return _clean(boxscore_layer.annotate(parsed, roster, pts_scoring))


def key_team(abbr):
    """ESPN's team abbreviation as nflverse spells it (WSH is WAS, JAC is JAX...)."""
    return boxscore_layer._team(abbr)


@app.get("/api/live-scores/{game_id}/center", dependencies=[Depends(boxscore_rate_limit)])
def api_game_center(game_id: str, scoring: Optional[dict] = Depends(scoring_from_query), user=Depends(current_user)):
    """Everything the Live tab's deep dive shows for one game: the box score (see api_game_boxscore) plus the live
    field situation, betting line, weather, injuries and a play-by-play with fantasy points, and the viewer's
    roster players in the game with their projections. Public; roster-specific parts need a signed-in league."""
    if not boxscore_layer.valid_game_id(game_id):
        raise HTTPException(400, "bad game id")
    parsed = boxscore_layer.game_boxscore(game_id)
    roster, projections = None, []
    if user:
        try:
            _, team = _load_my_team(user, None, scoring)
            roster = team["my_team"]["players"]
        except Exception as e:
            print(f"[game center] no roster to highlight: {e}")
    try:
        pts_scoring = _effective_scoring(scoring, user)
    except Exception as e:
        print(f"[game center] scoring settings unavailable, using default: {e}")
        pts_scoring = scoring
    box = boxscore_layer.annotate(parsed, roster, pts_scoring)
    names, mine = boxscore_layer.athlete_index(parsed, roster)
    game = next((g for g in live_scores_layer.live_scoreboard() if str(g.get("game_id")) == str(game_id)), None) or {}
    abbrs = {(game.get("home") or {}).get("abbr"), (game.get("away") or {}).get("abbr")} - {None}
    for r in roster or []:
        if r.get("recent_team") in abbrs:
            projections.append({"player_id": r.get("player_id"), "name": r.get("player_display_name"), "position": r.get("position"),
                                "team": r.get("recent_team"), "headshot_url": r.get("headshot_url"), "proj": r.get("PROJ"),
                                "floor": r.get("floor"), "ceiling": r.get("ceiling"), "status": r.get("injury_status"),
                                "is_starter": bool(r.get("is_starter"))})
    center = game_center_layer.center(boxscore_layer.game_summary_raw(game_id), game, names, pts_scoring, mine)
    try:
        market = center.get("odds") or game.get("odds")
        matchup = None
        if game.get("home"):
            mkey = (key_team(game["home"]["abbr"]), key_team(game["away"]["abbr"]), json.dumps(market, sort_keys=True, default=str))
            hit = _MATCHUP_CACHE.get(mkey)
            if hit and time.time() - hit[0] < TEAM_TTL:       # the two teams' stats change weekly, so a live game's 15 s polls reuse it
                matchup = hit[1]
            else:
                matchup = tools.matchup_profile(mkey[0], mkey[1], market)
                if len(_MATCHUP_CACHE) > 100:
                    _MATCHUP_CACHE.clear()
                _MATCHUP_CACHE[mkey] = (time.time(), matchup)
    except Exception as e:
        print(f"[game center] matchup profile unavailable: {e}")
        matchup = None
    center["matchup"] = matchup
    if center["situation"] is None:
        center["situation"] = game.get("situation")
    if center["odds"] is None:
        center["odds"] = game.get("odds")
    if center["weather"] is None:
        center["weather"] = game.get("weather")
    return _clean({"game": game, "box": box, "projections": projections, **center})


# ---- image proxy ----
# Player headshots and news photos hotlink straight to their real publisher
# CDNs (nfl.com, sleepercdn.com, espncdn.com, cbsistatic.com) — real images,
# not something we host. Some browsers' ad/privacy blockers flag those CDN
# hostnames anyway (they're known ad-network-adjacent domains on several
# filter lists) and silently drop the request, which looks identical to a
# broken image with no error to debug. Proxying through this same-origin
# endpoint sidesteps that: the browser only ever talks to this server.
# Restricted to a real allowlist, not an open proxy — SSRF risk otherwise.
_IMG_PROXY_ALLOWED_HOSTS = {
    "static.www.nfl.com", "sleepercdn.com", "a.espncdn.com",
    "sportshub.cbsistatic.com", "static.nfl.com",
    # News photo hosts (Pro Football Rumors, ProFootballTalk). Their photos used to load straight from the
    # publisher at full size, uncached; through the proxy they are shrunk once and kept.
    "www.profootballrumors.com", "nbcsports.brightspotcdn.com",
}
# The fetch cap is for the ORIGINAL; the copy sent to the browser is shrunk (engine/imgshrink.py).
_IMG_PROXY_MAX_BYTES = 8_000_000
_IMG_PROXY_HEADERS = {"Cache-Control": "public, max-age=86400"}
_IMG_PROXY_FAILED = {}          # cache_key -> time of last failed fetch; a broken photo is not retried for 30 s
_IMG_PROXY_RETRY_SECONDS = 30
_IMG_PROXY_CACHE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "data_cache", "img_proxy")
os.makedirs(_IMG_PROXY_CACHE_DIR, exist_ok=True)


@app.get("/api/img")
def api_img_proxy(url: str = Query(...)):
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https") or parsed.hostname not in _IMG_PROXY_ALLOWED_HOSTS:
        raise HTTPException(400, "That image host isn't on the allowlist.")

    cache_key = hashlib.sha256(("v2|" + url).encode("utf-8")).hexdigest()
    cache_path = os.path.join(_IMG_PROXY_CACHE_DIR, cache_key)
    meta_path = cache_path + ".type"

    def cached():
        if os.path.exists(cache_path) and (time.time() - os.path.getmtime(cache_path)) < 24 * 60 * 60:
            content_type = open(meta_path).read().strip() if os.path.exists(meta_path) else "image/jpeg"
            return FileResponse(cache_path, media_type=content_type, headers=_IMG_PROXY_HEADERS)
        return None

    hit = cached()
    if hit is not None:
        return hit

    # One fetch per photo: a page of 30 cards opened by 40 people at once is 30 fetches, not 1,200.
    with FLIGHT.hold(("img", cache_key)):
        hit = cached()
        if hit is not None:
            return hit
        if time.time() - _IMG_PROXY_FAILED.get(cache_key, 0) < _IMG_PROXY_RETRY_SECONDS:
            raise HTTPException(502, "Couldn't fetch that image.")
        try:
            # No redirects: an allowed host that redirects elsewhere must not turn this into a fetch of any URL.
            resp = requests.get(url, timeout=8, headers={"User-Agent": "Mozilla/5.0"}, allow_redirects=False)
            resp.raise_for_status()
            if len(resp.content) > _IMG_PROXY_MAX_BYTES:
                raise HTTPException(502, "That image is too large.")
            content_type = resp.headers.get("Content-Type", "image/jpeg").split(";")[0]
            if not content_type.startswith("image/"):
                raise HTTPException(502, "That URL didn't return an image.")
        except HTTPException:
            _IMG_PROXY_FAILED[cache_key] = time.time()
            raise
        except Exception as e:
            _IMG_PROXY_FAILED[cache_key] = time.time()
            raise HTTPException(502, "Couldn't fetch that image.")

        body, content_type = shrink_image(resp.content, content_type)
        # Type first, picture last and by rename, so a request that sees the picture also sees its type
        # and never reads a half-written file.
        with open(meta_path, "w") as f:
            f.write(content_type)
        tmp_path = f"{cache_path}.{threading.get_ident()}.tmp"
        with open(tmp_path, "wb") as f:
            f.write(body)
        os.replace(tmp_path, cache_path)
        _IMG_PROXY_FAILED.pop(cache_key, None)
    return Response(content=body, media_type=content_type, headers=_IMG_PROXY_HEADERS)


# The two files that change on every deploy and are correctness-critical
# if stale (a returning user silently running yesterday's JS against
# today's API shape) get an explicit `Cache-Control: no-cache` — NOT
# "don't cache," but "always revalidate with the server first" (a cheap
# conditional GET against the Last-Modified/ETag the StaticFiles mount
# below already sets; a 304 costs basically nothing). Found this the hard
# way while testing the Projection Breakdown/GONE DARK work above: with
# no Cache-Control at all (StaticFiles' default), a browser can serve a
# stale app.js indefinitely with no revalidation, which — combined with
# this app's deploy-and-forget workflow (commit + push, Render
# auto-deploys, no version-hashed filenames) — means a real returning
# user could silently keep running old frontend code after a deploy until
# something forces a hard refresh. Registered before the catch-all mount
# so these two take priority for their exact paths; everything else
# (icons, images, manifest, sw.js) keeps the mount's default behavior,
# which is fine for assets that don't change every deploy.
@app.get("/stats.js", include_in_schema=False)
def _stats_js():
    return FileResponse("static/stats.js", media_type="text/javascript", headers={"Cache-Control": "no-cache"})


@app.get("/app.js", include_in_schema=False)
def _app_js():
    return FileResponse("static/app.js", media_type="text/javascript", headers={"Cache-Control": "no-cache"})


def _script_route(name: str):
    """A route function takes no arguments of its own: FastAPI reads any it has from the visitor's request."""
    def script():
        return FileResponse(f"static/{name}", media_type="text/javascript", headers={"Cache-Control": "no-cache"})
    return script


# The theme files are correctness-critical on every load for the same reason: theme-boot.js runs before first paint.
for _theme_js in ("team-themes.js", "theme-boot.js", "theme.js", "ss-team.js", "ss-compare.js", "live.js", "team-page.js", "skin.js", "league.js", "bracket.js", "labs-choice.js", "game-plan.js", "moves.js", "mockdraft.js", "chat.js", "live-fx.js", "sample.js"):
    app.add_api_route(f"/{_theme_js}", _script_route(_theme_js), methods=["GET"], include_in_schema=False)


@app.get("/heycatch.js", include_in_schema=False)
def _heycatch_js():
    return FileResponse("static/heycatch.js", media_type="text/javascript", headers={"Cache-Control": "no-cache"})


@app.get("/style.css", include_in_schema=False)
def _style_css():
    return FileResponse("static/style.css", media_type="text/css", headers={"Cache-Control": "no-cache"})


@app.get("/league.css", include_in_schema=False)
def _league_css():
    return FileResponse("static/league.css", media_type="text/css", headers={"Cache-Control": "no-cache"})


@app.get("/game-center.css", include_in_schema=False)
def _game_center_css():
    return FileResponse("static/game-center.css", media_type="text/css", headers={"Cache-Control": "no-cache"})


# The page shell itself has the exact same staleness risk as app.js/
# style.css above, and it's the one that actually bit real testing
# tonight: a browser served a cached index.html with none of a brand-new
# section's markup (the Start/Sit toolbar) even on a fresh navigation,
# because the catch-all mount below sets no Cache-Control on "/" either.
# Same fix, same reasoning.
@app.get("/", include_in_schema=False)
def _index():
    return FileResponse("static/index.html", media_type="text/html", headers={"Cache-Control": "no-cache"})


# The signed-out front door: app.js sends a bare "/" visit with no session here. Its script and stylesheet get the
# same no-cache treatment as the app's own, so a deploy never leaves visitors on stale marketing code.
@app.get("/welcome", include_in_schema=False)
def _welcome():
    return FileResponse("static/landing.html", media_type="text/html", headers={"Cache-Control": "no-cache"})


@app.get("/landing.js", include_in_schema=False)
def _landing_js():
    return FileResponse("static/landing.js", media_type="text/javascript", headers={"Cache-Control": "no-cache"})


@app.get("/landing.css", include_in_schema=False)
def _landing_css():
    return FileResponse("static/landing.css", media_type="text/css", headers={"Cache-Control": "no-cache"})



# ---- The Daily Drive (/play): a daily football trivia game. Public: no account, no session needed. ----
play_rate_limit = rate_limit("play", limit=120, window_seconds=60)
_PLAY_LOCK = threading.Lock()
_PLAY_MEM: Dict[str, Any] = {}


def _play_puzzle(date: Optional[str]):
    """(date, puzzle) for an ISO date, default today US Eastern. Future and too-old dates are refused."""
    today = daily_drive.today_et()
    try:
        d = datetime.date.fromisoformat(date) if date else today
    except ValueError:
        raise HTTPException(400, "date must look like 2026-11-16")
    if d > today:
        raise HTTPException(400, "that day hasn't happened yet")
    if (today - d).days > daily_drive.ARCHIVE_DAYS:
        raise HTTPException(400, "that day is too far back")
    key = d.isoformat()
    with _PLAY_LOCK:
        puzzle = _PLAY_MEM.get(key)
        if puzzle is None:
            puzzle = _stored_puzzle(key)
            if puzzle is None:
                puzzle = daily_drive.get_puzzle(key, data_layer.HISTORY_DIR)
                if len(puzzle["prompts"]) == daily_drive.day_size():
                    puzzle = _store_puzzle(key, puzzle)
            daily_drive_pool.say_when(puzzle)
            if len(puzzle["prompts"]) == daily_drive.day_size():
                if len(_PLAY_MEM) > 100:
                    _PLAY_MEM.clear()
                _PLAY_MEM[key] = puzzle
    if not puzzle["prompts"]:
        raise HTTPException(503, "today's game isn't ready yet - try again soon")
    return key, puzzle


def _stored_puzzle(key):
    """The day's frozen puzzle from the database, or None (no DATABASE_URL, table missing, DB down, not built yet).
    Freezing stops a redeploy from rebuilding the day from newer data and swapping prompts mid-day."""
    if not db.DATABASE_URL:
        return None
    try:
        got = db.get_drive_puzzle(key)
    except Exception as e:
        print(f"[play] stored puzzle unavailable: {type(e).__name__}")
        return None
    return got if got and len(got.get("prompts") or []) == daily_drive.day_size() else None


daily_drive.set_puzzle_store(_stored_puzzle)   # the question cooldown reads what really ran, even after a redeploy


def _past_puzzles(since, before):
    """What ran on the stored days, for the no-repeats rotation; None when there is no database to ask."""
    if not db.DATABASE_URL:
        return None
    try:
        return db.drive_puzzle_prompts(since, before)
    except Exception as e:
        print(f"[play] past puzzles unavailable: {type(e).__name__}")
        return None


daily_drive.set_past_store(_past_puzzles)


def _store_puzzle(key, puzzle):
    """Freeze a full puzzle; returns the stored one (another worker may have won the race). Never raises."""
    if not db.DATABASE_URL:
        return puzzle
    try:
        return db.save_drive_puzzle(key, puzzle) or puzzle
    except Exception as e:
        print(f"[play] couldn't store the puzzle: {type(e).__name__}")
        return puzzle


def _play_prompt(puzzle, prompt_id):
    for p in puzzle["prompts"]:
        if p["id"] == prompt_id:
            return p
    raise HTTPException(404, "no such prompt")


class PlayCheck(BaseModel):
    date: Optional[str] = None
    prompt_id: str = Field(max_length=80)
    answer: str = Field(max_length=80)
    used: List[str] = Field(default_factory=list, max_length=60)


@app.get("/api/play/daily", dependencies=[Depends(play_rate_limit)])
def play_daily(request: Request, date: Optional[str] = None):
    key, puzzle = _play_puzzle(date)
    return _clean({"date": key, "today": daily_drive.today_et().isoformat(), "number": daily_drive.drive_number(key),
                   "share_url": f"{security.public_base_url(request.base_url)}/play?src={daily_drive.SHARE_SRC}",
                   "prompts": [daily_drive.public_view(p) for p in puzzle["prompts"]]})


@app.get("/api/play/names", dependencies=[Depends(play_rate_limit)])
def play_names(response: Response):
    """Every player name the game can accept (not this prompt's answers), for the typing helper. Names only, most
    known first. It is the same for everyone and changes only on a deploy, so browsers hold it for a day."""
    response.headers["Cache-Control"] = "public, max-age=86400"
    return {"names": dd_names.all_names()}


@app.post("/api/play/check", dependencies=[Depends(play_rate_limit)])
def play_check(body: PlayCheck):
    key, puzzle = _play_puzzle(body.date)
    prompt = _play_prompt(puzzle, body.prompt_id)
    res = daily_drive.check_answer(prompt["answers"], body.answer, body.used)
    if not res["ok"]:
        reason = res["reason"]
        if reason == "not in the answer bank":
            _log_miss(key, prompt["id"], body.answer)
            reason = dd_history_snapshot.explain_miss(prompt, body.answer) or reason
        return {"ok": False, "reason": reason, "suggestions": res["suggestions"]}
    a = res["answer"]
    out = {"ok": True, "canonical": a["name"], "answer_id": a["id"], **daily_drive.tier_info(a["tier"]),
           **daily_drive.answer_details(a)}      # team, position, headshot, stat, stat_label for the answer card
    token = dd_scores.sign_token(key, prompt["id"], a["id"], a["tier"])   # proof for /api/play/score; None = no secret
    if token:
        out["token"] = token
    return out


_MISS_POOL = concurrent.futures.ThreadPoolExecutor(max_workers=2, thread_name_prefix="dd-miss")


def _miss_key(typed):
    """A rejected guess as stored: normalized like answer names, max 40 chars; '' means don't store."""
    g = daily_drive.norm_name(typed)[:40].strip()
    return g if len(g) >= 2 else ""


def _log_miss(date_key, prompt_id, typed):
    """Count a rejected guess for tools/dd_misses.py (missing answers, nicknames). Off the request path; never raises."""
    g = _miss_key(typed)
    if not g or not db.DATABASE_URL:
        return

    def run():
        try:
            db.log_drive_miss(date_key, prompt_id, g)
        except Exception as e:
            print(f"[play] miss log failed: {type(e).__name__}")
    try:
        _MISS_POOL.submit(run)
    except RuntimeError:
        pass


PLAY_REVEAL_LOCKED = "Today's answer sheets unlock at midnight ET. Signed-in players see them right after their drive."
PLAY_REVEAL_CHALLENGE = ("These answer sheets unlock at midnight ET, when challenge links for this drive expire. "
                         "Players who saved a score that day can see them now.")


def _lock_reveal(request: Request, key: str, prompt_id: str, device_id: Optional[str]):
    """403 while this sheet would give away a drive that can still be played for a score: today's, or an earlier one a
    challenge link still opens (dd_scores.CHALLENGE_DAYS). A repeat of the same question on such a day counts too.

    Today's sheets need the signed-in player's saved score. A device id is not enough: anyone could save a junk
    score, read the answers and replay under a new one. An earlier open day can't be scored any more, so there the
    saved score of this account or this device is proof enough. No database means locked."""
    today = daily_drive.today_et()
    for back in range(dd_scores.CHALLENGE_DAYS + 1):
        day = (today - datetime.timedelta(days=back)).isoformat()
        if day != key:
            try:
                if all(p["id"] != prompt_id for p in _play_puzzle(day)[1]["prompts"]):
                    continue
            except HTTPException:
                continue                                          # that day has no puzzle, so nothing to give away
        user = _play_user(request)
        dev_hash = dd_scores.device_hash(device_id) if back else None
        try:
            mine = db.drive_my_day(day, user["id"] if user else None, dev_hash) if (user or dev_hash) else None
        except Exception as e:
            print(f"[play] reveal lock check failed: {type(e).__name__}")
            mine = None                                           # fail closed: no DB, no early answers
        if not mine:
            raise HTTPException(403, PLAY_REVEAL_LOCKED if not back else PLAY_REVEAL_CHALLENGE)


@app.get("/api/play/reveal", dependencies=[Depends(play_rate_limit)])
def play_reveal(request: Request, prompt_id: str, date: Optional[str] = None, device_id: Optional[str] = None):
    """Every answer for one prompt, by tier. TODAY's sheets are only for a signed-in player who has already saved
    today's score: otherwise anyone could read the rarest answers before playing and post a perfect 700 (each answer
    would verify, because it IS valid). Yesterday's stay shut to anyone without a saved score for it, because a
    challenge link can still send someone into that drive. Older days are open to anyone."""
    key, puzzle = _play_puzzle(date)
    prompt = _play_prompt(puzzle, prompt_id)
    _lock_reveal(request, key, prompt["id"], device_id)
    view = daily_drive.reveal_view(prompt)
    try:                                                   # how rare each answer was, among the day's saved games
        counts = db.drive_pick_counts(key).get(prompt["id"], {})
        players = len(_play_day_yards(key))
        for tr in view["tiers"]:
            for det in tr["details"]:
                det.update(dd_scores.rarity(counts.get(det["id"], 0), players))
    except Exception as e:
        print(f"[play] rarity unavailable: {type(e).__name__}")
    return _clean(view)


@app.get("/api/play/practice", dependencies=[Depends(play_rate_limit)])
def play_practice():
    """One random prompt from a past day's puzzle (never today's), for unlimited practice."""
    today = daily_drive.today_et()
    days = list(range(1, 15))
    secrets.SystemRandom().shuffle(days)
    for back in days:
        d = (today - datetime.timedelta(days=back)).isoformat()
        try:
            key, puzzle = _play_puzzle(d)
        except HTTPException:
            continue
        return _clean({"date": key, "prompt": daily_drive.public_view(secrets.choice(puzzle["prompts"]))})
    raise HTTPException(503, "practice isn't ready yet")


# ---- Daily Drive saved scores + community stats. The game itself never depends on any of this: every DB failure
# ---- below becomes a quiet {"available": false}, and the page shows "stats unavailable".
play_score_rate_limit = rate_limit("playscore", limit=10, window_seconds=60)
_PLAY_STATS_TTL = 20.0
_PLAY_STATS_CACHE: Dict[str, Any] = {}          # date -> (fetched_at, [yards])


class PlayScore(BaseModel):
    date: str = Field(max_length=10)
    device_id: Optional[str] = Field(default=None, max_length=80)
    tokens: List[str] = Field(default_factory=list, max_length=20)


def _play_user(request: Request):
    """The signed-in account, or None. Never raises: a sign-in lookup failing must not break the game."""
    try:
        return current_user(request)
    except Exception:
        return None


def _play_day_yards(date_key: str, fresh: bool = False):
    now = time.time()
    hit = _PLAY_STATS_CACHE.get(date_key)
    if hit and not fresh and now - hit[0] < _PLAY_STATS_TTL:
        return hit[1]
    yards = db.drive_day_yards(date_key)
    if len(_PLAY_STATS_CACHE) > 200:
        _PLAY_STATS_CACHE.clear()
    _PLAY_STATS_CACHE[date_key] = (now, yards)
    return yards


def _play_stats_body(date_key: str, user, dev_hash, fresh: bool = False):
    yards = _play_day_yards(date_key, fresh)
    mine = db.drive_my_day(date_key, user["id"] if user else None, dev_hash) if (user or dev_hash) else None
    body = dd_scores.day_stats(yards, mine["yards"] if mine else None)
    body.update({"available": True, "date": date_key})
    return body


@app.post("/api/play/score", dependencies=[Depends(play_score_rate_limit)])
def play_score(body: PlayScore, request: Request):
    """Save today's finished game. The browser sends only the signed tokens from /api/play/check; the yards are
    recomputed here from the puzzle, so a made-up score can't be posted. Only today's (US Eastern) game is accepted."""
    key, puzzle = _play_puzzle(body.date)
    if key != daily_drive.today_et().isoformat():
        raise HTTPException(400, "only today's game can be scored")
    if not dd_scores.enabled():
        return {"available": False, "saved": False}
    dev_hash = dd_scores.device_hash(body.device_id)
    user = _play_user(request)
    if not user and not dev_hash:
        raise HTTPException(400, "device_id is required when signed out")
    try:
        yards, tiers = dd_scores.score_from_tokens(key, body.tokens, puzzle["prompts"])
    except ValueError:
        raise HTTPException(400, "those answers couldn't be verified")
    picks = dd_scores.picks_from_tokens(key, body.tokens, puzzle["prompts"])
    try:
        row, created = db.save_drive_score(key, yards, tiers, user["id"] if user else None, dev_hash)
        if created:
            try:
                db.add_drive_picks(key, picks)
            except Exception as e:
                print(f"[play] couldn't count picks: {type(e).__name__}")
        _PLAY_STATS_CACHE.pop(key, None)
        stats = _play_stats_body(key, user, dev_hash, fresh=True)
    except Exception as e:
        print(f"[play] couldn't save a score: {type(e).__name__}")
        return {"available": False, "saved": False}
    return _clean({"available": True, "saved": created, "yards": row["yards"] if row else yards,
                   "tiers": row["tiers"] if row else tiers, "stats": stats,
                   "rarity": _rarity_for(key, puzzle["prompts"], picks, stats.get("players"))})


def _rarity_for(key, prompts, picks, players):
    """One entry per prompt for the end screen, after the game: {n, players, pct} for the answer this player named,
    None for a sack. Empty list if the counts can't be read."""
    try:
        counts = db.drive_pick_counts(key)
    except Exception as e:
        print(f"[play] rarity unavailable: {type(e).__name__}")
        return []
    mine = dict(picks)
    return [dd_scores.rarity(counts.get(p["id"], {}).get(mine[p["id"]], 0), players) if p["id"] in mine else None
            for p in prompts]


# ---- Challenge a Friend: the link carries the sender's drive (date + tiers), signed. No new table, no account needed. ----
CHALLENGE_CLOSED = "That challenge has expired. Play today's drive instead."


@app.post("/api/play/challenge", dependencies=[Depends(play_rate_limit)])
def play_challenge_create(body: PlayScore, request: Request):
    """A challenge code for the caller's drive on `date`. The score comes from the saved row (the first one, which
    can't be replaced); without one (a challenge played the day after, or the stats database down) it is recomputed
    from the signed answer tokens, as /api/play/score does. {available, code, yards, tiers, name}."""
    key, puzzle = _play_puzzle(body.date)
    if not dd_scores.challengeable(key):
        raise HTTPException(400, "that drive is too old to challenge")
    user = _play_user(request)
    dev_hash = dd_scores.device_hash(body.device_id)
    try:
        saved = db.drive_my_day(key, user["id"] if user else None, dev_hash) if (user or dev_hash) else None
    except Exception as e:
        print(f"[play] challenge: saved score unavailable: {type(e).__name__}")
        saved = None
    if saved and len(saved["tiers"]) == len(puzzle["prompts"]):
        tiers = saved["tiers"]
    else:
        try:
            _yards, tiers = dd_scores.score_from_tokens(key, body.tokens, puzzle["prompts"])
        except ValueError:
            raise HTTPException(400, "those answers couldn't be verified")
    code = dd_scores.sign_challenge(key, tiers)
    if not code:
        return {"available": False}
    return {"available": True, "code": code, "tiers": tiers, "yards": dd_scores.yards_of(tiers),
            "name": (user or {}).get("username")}


@app.get("/api/play/challenge", dependencies=[Depends(play_rate_limit)])
def play_challenge_read(c: str):
    got = dd_scores.verify_challenge(c)
    if not got:
        raise HTTPException(400, "That challenge link isn't valid.")
    date, tiers = got
    if not dd_scores.challengeable(date):
        raise HTTPException(410, CHALLENGE_CLOSED)
    return {"date": date, "tiers": tiers, "yards": dd_scores.yards_of(tiers)}


@app.get("/api/play/stats", dependencies=[Depends(play_rate_limit)])
def play_stats(request: Request, date: Optional[str] = None, device_id: Optional[str] = None):
    """Community numbers for one day: players, average, median, a 7-bucket histogram, and (if the caller sent their
    device_id or is signed in and has a saved score) their yards and the percent of other players they beat."""
    key, _ = _play_puzzle(date)
    dev_hash = dd_scores.device_hash(device_id)
    user = _play_user(request)
    try:
        return _clean(_play_stats_body(key, user, dev_hash))
    except Exception as e:
        print(f"[play] stats unavailable: {type(e).__name__}")
        return {"available": False}


@app.get("/api/play/leaderboard", dependencies=[Depends(play_rate_limit)])
def play_leaderboard(request: Request, date: Optional[str] = None, device_id: Optional[str] = None):
    """Today's top 10 signed-in players by yards, plus the caller's own rank among ALL players (anonymous included)
    if they have a saved score. {available, players, top:[{rank, name, yards, emoji}], you:{rank, yards, emoji}|null}.
    `emoji` is the spoiler-free drive row (which play each answer was)."""
    key, _ = _play_puzzle(date)
    dev_hash = dd_scores.device_hash(device_id)
    user = _play_user(request)
    try:
        top = db.drive_leaderboard(key)
        yards = _play_day_yards(key, False)
        mine = db.drive_my_day(key, user["id"] if user else None, dev_hash) if (user or dev_hash) else None
    except Exception as e:
        print(f"[play] leaderboard unavailable: {type(e).__name__}")
        return {"available": False}
    return _clean(dd_scores.leaderboard_body(top, yards, mine["yards"] if mine else None, mine.get("tiers") if mine else None))


@app.get("/api/play/league-board", dependencies=[Depends(play_rate_limit)])
def play_league_board(request: Request, date: Optional[str] = None):
    """Today's drives from Lineup Lab players in the caller's connected leagues, grouped by league, plus whether the
    caller can post to that league's chat. Signed out or no leagues: {signed_in, leagues: []}."""
    key, _ = _play_puzzle(date)
    user = _play_user(request)
    if not user:
        return {"signed_in": False, "leagues": []}
    try:
        leagues = db.drive_league_board(key, user["id"])
    except Exception as e:
        print(f"[play] league board unavailable: {type(e).__name__}")
        return {"signed_in": True, "available": False, "leagues": []}
    for lg in leagues:
        try:
            lg["chat"] = bool(chat_layer.get_member(user["id"], lg["platform"], lg["league_id"]))
        except Exception:
            lg["chat"] = False
        for i, p in enumerate(lg["players"]):
            p["rank"] = i + 1
            p["me"] = p.pop("user_id") == user["id"]
            p["emoji"] = dd_scores.emoji_row(p.pop("tiers"))
    return _clean({"signed_in": True, "available": True, "date": key, "leagues": leagues})


@app.get("/api/play/me", dependencies=[Depends(play_rate_limit)])
def play_me(request: Request):
    """The signed-in player's saved drives: list, average, best, games, current and longest streak. Signed out gets
    {"signed_in": false} (200, so the page doesn't log a 401 on every visit)."""
    user = _play_user(request)
    if not user:
        return {"signed_in": False}
    try:
        rows = db.drive_history(user["id"])
    except Exception as e:
        print(f"[play] history unavailable: {type(e).__name__}")
        return {"signed_in": True, "available": False}
    return _clean({"signed_in": True, "available": True,
                   **dd_scores.my_history(rows, daily_drive.today_et().isoformat())})


@app.get("/api/play/stadium", dependencies=[Depends(play_rate_limit)])
def play_stadium(request: Request, team: Optional[str] = None, preview: bool = False):
    """The favorite-team field skin: team colors, real starters' jersey numbers, this week's real opponent on defense.
    Only for a signed-in player (owner, 2026-11-16). `team` is this browser's saved pick (it wins, as in Settings);
    without one the account's saved team is used. preview=1 is the dev demo page (/play?demo=1&team=SEA): the skin
    is public roster data, so it is returned without an account there."""
    today = daily_drive.today_et()
    if preview:
        return _clean({"signed_in": None, "stadium": dd_stadium.stadium(team, today)})
    user = _play_user(request)
    if not user:
        return {"signed_in": False, "stadium": None}
    return _clean({"signed_in": True, "stadium": dd_stadium.stadium(_favorite_team(user, team), today)})


def _favorite_team(user, team):
    """This browser's saved pick if it is a real team, else the account's saved team, else ""."""
    code = (team or "").upper()
    if code in dd_stadium.UNIFORMS:
        return code
    try:
        return (db.get_settings(user["id"]).get("theme") or "").upper()
    except Exception as e:
        print(f"[play] stadium team lookup failed: {type(e).__name__}")
        return ""


@app.get("/api/play/vault", dependencies=[Depends(play_rate_limit)])
def play_vault(request: Request, team: Optional[str] = None, preview: bool = False):
    """The Team Vault: real iconic plays for the player's favorite team, shown on rare answers. Signed-in only, like the
    team field; preview=1 is the dev demo page (/play?demo=1&team=SF), and the plays are public history."""
    if preview:
        return _clean({"signed_in": None, **dd_vault.for_team(team)})
    user = _play_user(request)
    if not user:
        return {"signed_in": False, "moments": []}
    return _clean({"signed_in": True, **dd_vault.for_team(_favorite_team(user, team))})


# ---- Mock Draft (2027, round 1): facts from engine/mock_draft_2027.json plus our own ADP ----
mockdraft_read_limit = rate_limit("mockdraft", limit=60, window_seconds=60)
mockdraft_submit_limit = rate_limit("mockdraft_submit", limit=10, window_seconds=10 * 60)


class MockDraftSubmit(BaseModel):
    updated: str = Field(max_length=10)
    mode: str = Field(max_length=4)
    team: Optional[str] = Field(default=None, max_length=4)
    picks: List[str] = Field(max_length=32)


@app.get("/api/mockdraft", dependencies=[Depends(mockdraft_read_limit)])
def mockdraft_board():
    available, adp = mock_draft.lineup_lab_adp()
    return {**mock_draft.load(), "needs": mock_draft.load_needs(),
            "lineup_lab": {"available": available, "min_drafts": mock_draft.MIN_DRAFTS, "adp": adp}}


@app.post("/api/mockdraft/submit", dependencies=[Depends(mockdraft_submit_limit)])
def mockdraft_submit(body: MockDraftSubmit, user=Depends(require_user)):
    data = mock_draft.load()
    try:
        own = mock_draft.validate_mock(data, body.mode, body.team, body.picks, body.updated)
    except ValueError as e:
        raise HTTPException(400, str(e))
    try:
        mock_draft.save_mock(user["id"], data["updated"], body.mode, body.picks, own)
    except Exception as e:          # no database, or the migration isn't applied yet: the mock still works, uncounted
        print(f"[mockdraft] not saved: {type(e).__name__}")
        return {"saved": False}
    return {"saved": True}


def _challenge_name(raw: Optional[str]) -> str:
    """The sender's name as shown on a challenge: printable, one line, 20 characters; "Your friend" when blank."""
    return " ".join("".join(ch for ch in (raw or "") if ch.isprintable()).split())[:20] or "Your friend"


@app.get("/play", include_in_schema=False)
def _play_page(request: Request, c: Optional[str] = None, n: Optional[str] = None):
    """The page carries link-preview tags (a headline, a line and an image) so a group chat shows a card, not a bare
    URL. A challenge link gets its own headline, so the message it is sent in says who challenged you."""
    got = dd_scores.verify_challenge(c) if c else None
    if got:
        title = f"The Daily Drive: {_challenge_name(n)} challenged you"
        desc = "Same 7 questions. Most yards wins."
    else:
        title = "The Daily Drive: 7 football questions a day"
        desc = "Name one player per play. The rarer your answer, the bigger the gain. Free daily football trivia from Lineup Lab."
    base = security.public_base_url(request.base_url)
    esc = lambda v: html.escape(v, quote=True)
    tags = (f'<meta property="og:type" content="website">\n<meta property="og:site_name" content="Lineup Lab">\n'
            f'<meta property="og:title" content="{esc(title)}">\n<meta property="og:description" content="{esc(desc)}">\n'
            f'<meta property="og:image" content="{esc(base + "/icons/icon-512.png")}">\n'
            f'<meta name="twitter:card" content="summary">\n<meta name="twitter:title" content="{esc(title)}">\n'
            f'<meta name="twitter:description" content="{esc(desc)}">\n</head>')
    with open("static/play.html", encoding="utf-8") as f:
        page = f.read().replace("</head>", tags, 1)
    return HTMLResponse(page, headers={"Cache-Control": "no-cache"})


@app.get("/play-challenge.js", include_in_schema=False)
def _play_challenge_js():
    return FileResponse("static/play-challenge.js", media_type="text/javascript", headers={"Cache-Control": "no-cache"})


@app.get("/play.js", include_in_schema=False)
def _play_js():
    return FileResponse("static/play.js", media_type="text/javascript", headers={"Cache-Control": "no-cache"})


@app.get("/play-field.js", include_in_schema=False)
def _play_field_js():
    return FileResponse("static/play-field.js", media_type="text/javascript", headers={"Cache-Control": "no-cache"})


@app.get("/play-typeahead.js", include_in_schema=False)
def _play_typeahead_js():
    return FileResponse("static/play-typeahead.js", media_type="text/javascript", headers={"Cache-Control": "no-cache"})


@app.get("/play-title.js", include_in_schema=False)
def play_title_js():
    return FileResponse("static/play-title.js", media_type="text/javascript", headers={"Cache-Control": "no-cache"})


@app.get("/play-vault.js", include_in_schema=False)
def _play_vault_js():
    return FileResponse("static/play-vault.js", media_type="text/javascript", headers={"Cache-Control": "no-cache"})


@app.get("/play.css", include_in_schema=False)
def _play_css():
    return FileResponse("static/play.css", media_type="text/css", headers={"Cache-Control": "no-cache"})


class PushRegisterRequest(BaseModel):
    token: str
    environment: str = "production"
    drive_reminder: bool = True


_PUSH_TOKEN = re.compile(r"^[0-9a-fA-F]{32,200}$")


@app.post("/api/push/register")
def push_register(req: PushRegisterRequest, user=Depends(require_user)):
    """The iOS app's APNs device token for this account (engine/push.py sends to it)."""
    if not _PUSH_TOKEN.match(req.token or "") or req.environment not in ("production", "sandbox"):
        raise HTTPException(400, "Invalid device token.")
    try:
        db.save_push_device(user["id"], req.token.lower(), req.environment, req.drive_reminder)
    except Exception as e:
        print(f"[push] couldn't save a device: {type(e).__name__}")
        raise HTTPException(503, "Couldn't turn on notifications right now.")
    return {"status": "ok"}


class PushUnregisterRequest(BaseModel):
    token: str


@app.post("/api/push/unregister")
def push_unregister(req: PushUnregisterRequest, user=Depends(require_user)):
    """Sign-out from the iOS app: this device stops getting this account's notifications."""
    try:
        db.delete_push_device((req.token or "").lower(), user["id"])
    except Exception as e:
        print(f"[push] couldn't remove a device: {type(e).__name__}")
    return {"status": "ok"}


campaign_rate_limit = rate_limit("campaign", limit=60, window_seconds=60)


@app.get("/get/{campaign}", include_in_schema=False, dependencies=[Depends(campaign_rate_limit)])
def campaign_link(campaign: str, request: Request, background: BackgroundTasks):
    """The link used in ads and bios: count the tap (after answering, so it never slows anyone down), then iPhones go
    to the App Store and everyone else to the site. A name we don't know still works, it just isn't counted."""
    ua = request.headers.get("user-agent", "")
    ios, known = campaigns_layer.is_ios(ua), campaigns_layer.known(campaign)
    resp = RedirectResponse(url=campaigns_layer.app_store_url(campaign) if ios else "/", status_code=302)
    resp.headers["Cache-Control"] = "no-store"
    if known and not ios and not request.cookies.get(campaigns_layer.SOURCE_COOKIE):      # first campaign wins
        resp.set_cookie(campaigns_layer.SOURCE_COOKIE, campaign, httponly=True, samesite="lax",
                        secure=(request.url.scheme == "https"), max_age=campaigns_layer.SOURCE_MAX_AGE)
    if known and not campaigns_layer.is_bot(ua):
        background.add_task(campaigns_layer.record_click, campaign, "ios" if ios else "other")
        resp.background = background
    return resp


# HeyCatch short links: /t, /y, /1 and so on. No page of ours has a one-character path.
def _short_link(request: Request):
    return RedirectResponse(url=heycatch.SHORT_LINKS[request.url.path.strip("/")], status_code=302)


for _code in heycatch.SHORT_LINKS:
    app.add_api_route(f"/{_code}", _short_link, methods=["GET", "HEAD"], include_in_schema=False)


@app.get("/support", include_in_schema=False)
def _support():
    """The App Store's Support URL."""
    return RedirectResponse(url="/legal/support")


_LEGAL_PAGES = {"terms": "legal/TERMS_OF_SERVICE.md", "privacy": "legal/PRIVACY_POLICY.md", "support": "legal/SUPPORT.md"}


@app.get("/legal/{page}", include_in_schema=False)
def _legal(page: str):
    """Serve the Terms / Privacy markdown (repo files we author, not user input) as a readable page."""
    import markdown
    path = _LEGAL_PAGES.get(page)
    if not path:
        raise HTTPException(status_code=404, detail="Not found")
    with open(path, encoding="utf-8") as fh:
        body = markdown.markdown(fh.read(), extensions=["tables", "sane_lists"])
    page_html = ("<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">"
                 "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
                 "<title>Lineup Lab \u2014 " + page.capitalize() + "</title>"
                 "<script type=\"module\" src=\"/heycatch.js\"></script>"
                 "<style>body{margin:0;background:#0b1020;color:#e6e9f2;font:16px/1.65 system-ui,-apple-system,sans-serif}"
                 "main{max-width:760px;margin:0 auto;padding:24px 18px 64px}a{color:#7aa2ff}"
                 "h1{font-size:28px;margin:8px 0 4px}h2{font-size:20px;margin:32px 0 8px}"
                 "code{background:#1a2238;padding:1px 5px;border-radius:4px;font-size:.9em}"
                 "table{border-collapse:collapse;width:100%;font-size:14px;display:block;overflow-x:auto}"
                 "th,td{border:1px solid #2a3350;padding:8px 10px;text-align:left;vertical-align:top}"
                 "th{background:#141b30}li{margin:4px 0}</style></head><body><main>"
                 "<p><a href=\"/\">&larr; Back to Lineup Lab</a></p>" + body + "</main></body></html>")
    from fastapi.responses import HTMLResponse
    return HTMLResponse(page_html, headers={"Cache-Control": "no-cache"})


app.include_router(stats_api.router, dependencies=[Depends(stats_rate_limit)])

# ---- static frontend (must be mounted last so /api/* above takes priority) ----
app.mount("/", StaticFiles(directory="static", html=True), name="static")
