"""HeyCatch business events from the server, over plain HTTP (its SDK's server build is Node only).

Format: "Backend not on Node" in https://heycatch.ai/agents.md and "Sending over HTTP" in /agents-native.md there. The
browser side, which does page views, clicks and who is signed in, is static/heycatch.js.

There is no de-duplication on their side: call track() once, when the outcome has been saved. It runs after the response
(BackgroundTasks) and never raises, so a failed send can't fail anyone's request. It only sends from the live site
(Render sets RENDER), so local runs and the tests send nothing.
"""
import os
import re
from datetime import datetime, timezone

import requests

PROJECT_KEY = "hck_pk_6igdverpklEpyPEaskyt2SgV1NElEBSg"             # publishable; the same key as static/heycatch.js
INGEST_TOKEN = "phc_oiDt6uXiBiEA2aT43SMzMAFE9D4gMVkRP3BtvYRsmHqe"   # HeyCatch's own write-only token, public in their guide
CAPTURE_URL = "https://in.heycatch.ai/capture/"
SESSION_HEADER = "X-HeyCatch-Session-Id"     # the browser SDK adds it to the page's own /api/ calls
_TIMEOUT = 3
_SESSION_OK = re.compile(r"[0-9a-fA-F-]{36}")


def enabled():
    return bool(os.environ.get("RENDER"))


def now_iso():
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def session_id(headers):
    """The browser session this request belongs to, or None (a redirect, a blocked SDK, a made-up value)."""
    v = headers.get(SESSION_HEADER) or ""
    return v if _SESSION_OK.fullmatch(v) else None


def payload(event, user_id, properties=None, session=None, set_once=None, at=None):
    props = dict(properties or {})
    props.update({"heycatch_project_key": PROJECT_KEY, "$groups": {"project": PROJECT_KEY},
                  "$lib": "heycatch-python", "heycatch_custom_user_event": True})
    if session:
        props["$session_id"] = session
    if set_once:
        props["$set_once"] = set_once
    return {"api_key": INGEST_TOKEN, "event": event, "distinct_id": str(user_id),
            "timestamp": at or now_iso(), "properties": props}


def track(event, user_id, properties=None, session=None, set_once=None):
    if not enabled():
        return False
    try:
        r = requests.post(CAPTURE_URL, json=payload(event, user_id, properties, session, set_once), timeout=_TIMEOUT)
        if r.status_code >= 300:
            print(f"[heycatch] {event} was refused: {r.status_code}")
            return False
        return True
    except Exception as e:
        print(f"[heycatch] couldn't send {event}: {type(e).__name__}")
        return False


def signed_up(user_id, method, session=None):
    """method: "email" or "google"."""
    return track("signup_completed", user_id, {"method": method}, session, {"signup_date": now_iso()})


# ---- short links: /<one letter or digit> on our own domain, sent on with the tags HeyCatch reads ----
_PLATFORMS = {"x": "x", "f": "facebook", "i": "instagram", "r": "reddit", "l": "linkedin", "t": "tiktok",
              "y": "youtube", "h": "threads", "p": "pinterest"}
SHORT_LINKS = {c: "/?" + (f"utm_source={_PLATFORMS[c]}&" if c in _PLATFORMS else "") + f"utm_campaign=heycatch&utm_content={c}"
               for c in "abcdefghijklmnopqrstuvwxyz0123456789"}
