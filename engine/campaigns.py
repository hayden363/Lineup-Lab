"""Campaign links: did an ad or post bring anyone in, and did they come back?

/get/<campaign> (server.py) counts a tap and sends iPhones to the App Store, everyone else to the site. Only names
listed in CAMPAIGNS count, so strangers can't fill the table with made-up ones. Totals only: no IP, device id or user
agent is stored.

What each number can and can't say:
  * taps: our own count, minus obvious bots and link previews. One person tapping twice is two taps.
  * installs: Apple's total for the campaign link, typed in by hand (App Store Connect > Analytics). Apple counts
    downloads within 24 hours of the tap and hides small numbers. Unknown stays unknown.
  * signups / returned: WEB accounts only. The iOS app is a separate cookie jar, so an app signup can't be matched
    to a campaign; its signup_source is APP_SOURCE.
  * signup_source: the /get/ campaign cookie if there is one, else the ?src= or utm_source the browser kept from its
    first visit (clean_source). The report below lists CAMPAIGNS only; any other source is in users.signup_source.
  * returned: last seen 7 or more days after signing up, out of accounts at least 14 days old.

    .venv/bin/python -m engine.campaigns --spend tiktok-test1=50 --installs tiktok-test1=14
"""
import argparse
import os
import re
import time
from datetime import datetime, timezone
from urllib.parse import urlencode

from . import db

APP_STORE_URL = "https://apps.apple.com/app/lineup-lab-fantasy-football/id6836119473"
CAMPAIGNS = ("tiktok-test1", "tiktok-bio", "instagram-bio")      # add one line per new ad or link
SOURCE_COOKIE = "ll_src"
SOURCE_CLAIM_COOKIE = "ll_src_claim"     # carries a ?src= value through Google sign-in (10 minutes)
SOURCE_MAX_AGE = 30 * 24 * 3600
APP_SOURCE = "ios-app"                   # signed up inside the iOS app, which carries no ?src=
APP_AGENT = "LineupLabApp/"              # ios/LineupLab/App/Config.swift userAgentSuffix
DAY = 24 * 3600
_IOS = re.compile(r"iPhone|iPad|iPod", re.I)
_SOURCE_OK = re.compile(r"[a-z0-9_-]{1,40}")
_BOT = re.compile(r"bot|crawl|spider|preview|facebookexternalhit|bytespider|slurp|curl|python|headless", re.I)


def known(campaign):
    return campaign in CAMPAIGNS


def is_ios(user_agent):
    return bool(_IOS.search(user_agent or ""))


def in_app(user_agent):
    """A request from a web view of the iOS app."""
    return APP_AGENT in (user_agent or "")


def is_bot(user_agent):
    return not user_agent or bool(_BOT.search(user_agent))


def app_store_url(campaign=None):
    """The App Store page; with Apple's campaign tokens once APPLE_PROVIDER_TOKEN is set (a number Apple shows in the
    first campaign link made in App Store Connect). Without it the link still works, Apple just can't name the campaign."""
    token = (os.environ.get("APPLE_PROVIDER_TOKEN") or "").strip()
    if not (campaign and known(campaign) and token.isdigit()):
        return APP_STORE_URL
    return APP_STORE_URL + "?" + urlencode({"pt": token, "ct": campaign, "mt": "8"})


def record_click(campaign, device, now=None):
    """Add one to today's total. Never raises: a tap must still reach the store if the database is down or the
    migration isn't applied. Returns True if it counted."""
    if not known(campaign) or device not in ("ios", "other"):
        return False
    day = datetime.fromtimestamp(now if now is not None else time.time(), timezone.utc).date()
    try:
        db.add_campaign_click(campaign, day, device)
        return True
    except Exception as e:
        print(f"[campaigns] couldn't count a tap: {type(e).__name__}")
        return False


def clean_source(value):
    """A source the visitor's own browser sent (?src= or utm_source from its first visit). Lowercased, then kept only
    if it is 1 to 40 of a-z, 0-9, _ and -. Anything else, or no value, is None. It's a label, never trusted further."""
    if not isinstance(value, str):
        return None
    v = value.strip().lower()
    return v if _SOURCE_OK.fullmatch(v) else None


def remember_source(user, cookie_value, claimed=None):
    """Note where a brand-new web account came from: the /get/ campaign cookie wins, else the browser's own
    ?src= / utm_source (cleaned). Never raises: sign-up must not depend on it."""
    source = cookie_value if known(cookie_value) else clean_source(claimed)
    if not source:
        return False
    try:
        db.set_signup_source(user["id"], source)
        return True
    except Exception as e:
        print(f"[campaigns] couldn't save a signup source: {type(e).__name__}")
        return False


def report(spend=None, installs=None, now=None):
    """One dict per campaign. None = unknown, never shown as zero."""
    spend, installs = spend or {}, installs or {}
    now = now if now is not None else time.time()
    stats = db.campaign_stats(now - 14 * DAY)
    out = []
    for name in CAMPAIGNS:
        s = stats.get(name, {})
        row = {"campaign": name, "spend": spend.get(name), "ios_taps": s.get("ios", 0), "other_taps": s.get("other", 0),
               "installs": installs.get(name), "web_signups": s.get("signups", 0),
               "old_enough": s.get("mature", 0), "returned": s.get("returned", 0)}
        taps = row["ios_taps"] + row["other_taps"]
        row["cost_per_tap"] = round(row["spend"] / taps, 2) if row["spend"] is not None and taps else None
        row["cost_per_install"] = round(row["spend"] / row["installs"], 2) if row["spend"] is not None and row["installs"] else None
        row["return_rate"] = round(100 * row["returned"] / row["old_enough"]) if row["old_enough"] else None
        out.append(row)
    return out


def format_report(rows):
    def show(v, pre="", post=""):
        return "unknown" if v is None else f"{pre}{v}{post}"
    lines = []
    for r in rows:
        lines += [r["campaign"],
                  f"  spend {show(r['spend'], '$')} | taps {r['ios_taps']} iPhone, {r['other_taps']} other | per tap {show(r['cost_per_tap'], '$')}",
                  f"  installs (Apple) {show(r['installs'])} | per install {show(r['cost_per_install'], '$')}",
                  f"  web signups {r['web_signups']} | came back after a week {r['returned']} of {r['old_enough']} old enough"
                  f" ({show(r['return_rate'], post='%')})"]
    return "\n".join(lines)


def _pairs(values, cast):
    out = {}
    for v in values or []:
        name, _, num = v.partition("=")
        if not known(name):
            raise SystemExit(f"Unknown campaign: {name}. Known: {', '.join(CAMPAIGNS)}")
        try:
            out[name] = cast(num)
        except ValueError:
            raise SystemExit(f"Not a number: {v}")
        if out[name] < 0:
            raise SystemExit(f"Can't be negative: {v}")
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description="Campaign results")
    ap.add_argument("--spend", nargs="*", metavar="NAME=DOLLARS")
    ap.add_argument("--installs", nargs="*", metavar="NAME=COUNT")
    a = ap.parse_args(argv)
    print(format_report(report(_pairs(a.spend, float), _pairs(a.installs, int))))


if __name__ == "__main__":
    main()
