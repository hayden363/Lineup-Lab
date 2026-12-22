// Lineup Lab — vanilla JS frontend, no build step. Talks to /api/* on the
// same origin (server.py serves both).

const POSITIONS = ["QB", "RB", "WR", "TE"];

// Where a visitor came from: ?src= or utm_source on the first visit (landing.js keeps it too). Sent once with
// sign-up; the server re-checks it (engine/campaigns.clean_source). A link that only carries tracking params is
// tidied to a bare "/", so a signed-out visitor still lands on the front door.
const SIGNUP_SOURCE_KEY = "ll_signup_src";
(function rememberSignupSource() {
  try {
    const q = new URLSearchParams(window.location.search);
    const v = (q.get("src") || q.get("utm_source") || "").trim().toLowerCase() ||
      referrerSource(document.referrer, window.location.hostname);
    if (/^[a-z0-9_-]{1,40}$/.test(v) && !localStorage.getItem(SIGNUP_SOURCE_KEY)) localStorage.setItem(SIGNUP_SOURCE_KEY, v);
    const keys = [...q.keys()];
    if (keys.length && keys.every((k) => k === "src" || k.startsWith("utm_"))) {
      history.replaceState(null, "", window.location.pathname + window.location.hash);
    }
  } catch (e) { /* storage off */ }
})();
// No ?src= tag: fall back to the site that linked here, as "ref-<host>" (e.g. ref-youtube-com). Empty for a direct
// visit, our own pages and the Google sign-in return. landing.js repeats this rule; tests/test_referrer_source.py checks both.
function referrerSource(ref, ownHost) {
  try {
    const bare = (h) => String(h || "").toLowerCase().replace(/^(www|m)\./, "");
    const host = bare(new URL(ref).hostname);
    if (!host || host === bare(ownHost) || host === "accounts.google.com") return "";
    const v = ("ref-" + host.replace(/[^a-z0-9]+/g, "-")).slice(0, 40).replace(/-+$/, "");
    return /^[a-z0-9_-]{1,40}$/.test(v) ? v : "";
  } catch (e) { return ""; }
}
function signupSource() {
  try { return localStorage.getItem(SIGNUP_SOURCE_KEY) || ""; } catch (e) { return ""; }
}

const FMT = {
  int: (v) => (v == null ? "—" : Math.round(v).toString()),
  d1: (v) => (v == null ? "—" : Number(v).toFixed(1)),
  d2: (v) => (v == null ? "—" : Number(v).toFixed(2)),
  pct: (v) => (v == null ? "—" : Number(v).toFixed(1) + "%"),
};

// ---- security: every dynamic string that lands in innerHTML goes through
// esc() first (player/team/owner/league names, news text, usernames — all
// of it originates from a third party at some point: Sleeper display names,
// RSS content, etc.) and every clickable URL goes through safeUrl() so a
// "javascript:" href can't sneak in as a team avatar or news link. ----
function esc(s) {
  if (s == null) return "";
  return String(s).replace(/[&<>"']/g, (c) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  }[c]));
}

// "2h ago" from a unix-seconds timestamp (news items carry one); falls back to the feed's own
// text only when there is no usable timestamp, so a story never shows mixed-timezone raw dates.
function timeAgo(ts, fallback, now) {
  const t = Number(ts);
  if (!t) return fallback || "";
  const sec = Math.max(0, Math.floor(((now == null ? Date.now() : now) / 1000) - t));
  if (sec < 90) return "just now";
  const min = Math.floor(sec / 60);
  if (min < 60) return `${min}m ago`;
  const hr = Math.floor(min / 60);
  if (hr < 24) return `${hr}h ago`;
  const day = Math.floor(hr / 24);
  if (day < 7) return `${day}d ago`;
  return new Date(t * 1000).toLocaleDateString(undefined, { month: "short", day: "numeric" });
}

// A same-tag fallback for a player headshot that fails to load (blocked by
// an ad/privacy blocker, a dead CDN link, whatever) — swaps the <img>'s own
// src to a generated initials avatar instead of leaving a blank/broken
// image. Same element, same tag, so every existing sizing/border-radius
// rule for that context keeps applying with zero new CSS.
function initialsAvatarUri(name) {
  const initials = (name || "").trim().split(/\s+/).map((w) => w[0]).filter(Boolean).slice(0, 2).join("").toUpperCase() || "?";
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="80" height="80">`
    + `<rect width="80" height="80" rx="40" fill="#1f6f52"/>`
    + `<text x="50%" y="53%" font-family="ui-monospace,monospace" font-size="30" font-weight="700" `
    + `fill="#eafff4" text-anchor="middle" dominant-baseline="middle">${esc(initials)}</text></svg>`;
  return "data:image/svg+xml," + encodeURIComponent(svg);
}

// data-fb carries the fallback so onerror doesn't need to re-run any JS
// call inline (keeps the CSP-sensitive inline-handler surface trivial: a
// plain attribute swap, no function invocation).
function headshotAttrs(p) {
  // lazy + async: a 60-row board only fetches the faces on screen, then the rest as you scroll.
  return `src="${proxyImg(p.headshot_url)}" data-fb="${initialsAvatarUri(p.player_display_name)}" loading="lazy" decoding="async"`;
}

// Every image fallback in this app used to be an inline onerror="..."
// attribute — this app's own CSP header (server.py: script-src 'self',
// no unsafe-inline / unsafe-hashes) silently blocks ALL of those in any
// browser that actually enforces CSP, so a broken image just showed a
// broken-image icon instead of ever falling back. One delegated listener
// in the capture phase (the "error" event doesn't bubble, so capture is
// the only way to catch it from a single top-level listener) replaces
// every one of them, CSP-compliant, driven by data-fb-* attributes set
// where the <img> is built instead of an inline handler.
document.addEventListener("error", (e) => {
  const img = e.target;
  if (img?.tagName !== "IMG") return;
  const d = img.dataset;
  if (d.fb && img.src !== d.fb) { img.src = d.fb; return; }
  if (d.fbEmoji) { img.outerHTML = `<span class="team-emoji">${d.fbEmoji}</span>`; return; }
  if (d.fbHide != null) { img.style.display = "none"; return; }
  if (d.fbInvisible != null) { img.style.visibility = "hidden"; return; }   // keeps the image's space (Stats logos)
  if (d.fbRemove != null) { img.remove(); return; }
  if (d.fbNoimageWrap != null) { newsImgGiveUp(img); return; }
}, true);

// News photos: only a GOOD picture is shown. A story image must be at least 600px wide, landscape (width/height between
// 1.3 and 2.2) and not a known placeholder/logo; anything else is swapped for the player headshot / team logo
// (data-news-fallback) or, with none, the card drops to text-only. An image fades in only once fully loaded, so nothing half-paints.
const NEWS_IMG_MIN_W = 600, NEWS_IMG_MIN_RATIO = 1.3, NEWS_IMG_MAX_RATIO = 2.2;
// Only the FILENAME is judged (the last path segment, no query/hash): a real photo can sit under /default/, /brand/, /icon/
// or /generic/ folders (Brightspot's dims4/default/...), so folders never count against it.
const NEWS_IMG_JUNK = /logo|placeholder|favicon|sprite|avatar|blank|spacer|noimage/i;
function newsImgFilename(u) {
  let path = String(u || "");
  try { path = new URL(path, "https://x.invalid").pathname; } catch (e) { path = path.split(/[?#]/)[0]; }
  return path.split("/").filter(Boolean).pop() || "";
}
function newsImageOk(w, h, url) {
  if (!(w >= NEWS_IMG_MIN_W) || !(h > 0)) return false;
  const r = w / h;
  if (!(r >= NEWS_IMG_MIN_RATIO && r <= NEWS_IMG_MAX_RATIO)) return false;
  let u = String(url || "");
  try { const q = new URL(u, window.location.origin).searchParams.get("url"); if (q) u = q; } catch (e) { /* keep raw */ }
  return !NEWS_IMG_JUNK.test(newsImgFilename(u));
}
function newsImgGiveUp(img) {
  const wrap = img.closest(".news-img-wrap");
  if (!wrap) return;
  const fb = img.dataset.newsFallback;
  if (fb && img.dataset.newsIsFallback !== "1") {   // swap the rejected story photo for the headshot / logo
    img.dataset.newsIsFallback = "1";
    wrap.classList.add("is-fallback");
    img.classList.remove("loaded");
    img.src = fb;
    return;
  }
  wrap.classList.add("no-image");
}
document.addEventListener("load", (e) => {
  const img = e.target;
  // the player card's news thumbnails: same quality bar, and a photo that misses it leaves a text-only card
  if (img?.tagName === "IMG" && img.dataset.newsThumb != null && !newsImageOk(img.naturalWidth, img.naturalHeight, img.currentSrc || img.src)) { img.remove(); return; }
  if (img?.tagName !== "IMG" || img.dataset.newsImg == null) return;
  if (img.dataset.newsIsFallback !== "1" && !newsImageOk(img.naturalWidth, img.naturalHeight, img.currentSrc || img.src)) { newsImgGiveUp(img); return; }
  img.classList.add("loaded");
}, true);

// One delegated listener, real tactile feedback everywhere a button gets
// clicked instead of wiring a ripple onto every button individually —
// same "single top-level listener" shape as the image-fallback one
// above. Skipped under prefers-reduced-motion (the CSS hides the
// element anyway; not spawning it at all avoids even the DOM churn).
const RIPPLE_TARGETS = ".primary-btn, .pill, .nav-item, .week-arrow";
const prefersReducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
if (!prefersReducedMotion) {
  document.addEventListener("click", (e) => {
    const btn = e.target.closest(RIPPLE_TARGETS);
    if (!btn || btn.disabled) return;
    const rect = btn.getBoundingClientRect();
    const size = Math.max(rect.width, rect.height) * 1.4;
    const ripple = document.createElement("span");
    ripple.className = "btn-ripple";
    ripple.style.width = ripple.style.height = `${size}px`;
    ripple.style.left = `${e.clientX - rect.left - size / 2}px`;
    ripple.style.top = `${e.clientY - rect.top - size / 2}px`;
    btn.appendChild(ripple);
    // animationend alone isn't reliable enough to hang cleanup on — a
    // backgrounded tab or a throttled compositor can delay or skip it
    // entirely, which would otherwise leave orphaned .btn-ripple spans
    // piling up in the DOM for the life of the page. Whichever fires
    // first wins; the leftover is a no-op (remove() on an already-gone
    // node throws nothing).
    ripple.addEventListener("animationend", () => ripple.remove());
    setTimeout(() => ripple.remove(), 650);

    // Primary buttons additionally get the real press-pulse designed in
    // Figma (see style.css's PRIMARY BUTTON PRESS PULSE block — scale
    // spring + glow breathe, real get_motion_context output, not
    // hand-tuned). A toggled class, not :active, since :active only
    // lasts as long as the mouse stays down — too brief for an 800ms
    // release animation on a normal click.
    if (btn.classList.contains("primary-btn")) {
      btn.classList.remove("pulse");
      void btn.offsetWidth; // restart the animation if clicked again mid-animation
      btn.classList.add("pulse");
      setTimeout(() => btn.classList.remove("pulse"), 850);
    }
  });
}

// Keyboard support in one place: Enter/Space activates any clickable
// non-<button> (.kbd-click rows/cards, which also get tabindex="0" where
// they're built), and Escape closes whatever floats on top — a dropdown
// first, then the player/compare/swap modal, then the auth modal.
document.addEventListener("keydown", (e) => {
  if ((e.key === "Enter" || e.key === " ") && e.target instanceof Element && e.target.matches(".kbd-click, [data-team-page][role='link']")) {
    e.preventDefault();
    e.target.click();
    return;
  }
  if (e.key !== "Escape") return;
  const dd = document.querySelector(".notif-dropdown, .account-dropdown");
  if (dd) { dd.remove(); return; }
  if ($("#modal-root").innerHTML.trim()) { closeModal(); return; }
  if ($("#auth-modal-root").innerHTML.trim()) closeAuthModal();
});

// Which generated Picsart accent art (see static/img/accent-*.png) sits
// behind the player detail modal's header, per position group.
function posAccentClass(pos) {
  if (pos === "QB") return "acc-qb";
  if (pos === "DEF" || pos === "DST") return "acc-def";
  if (pos === "K") return "acc-k";
  return "acc-skill"; // RB / WR / TE
}

function safeUrl(u) {
  if (!u) return "";
  try {
    const parsed = new URL(u, window.location.origin);
    if (parsed.protocol === "http:" || parsed.protocol === "https:") return esc(parsed.href);
  } catch (e) {}
  return "";
}

// Real photos (player headshots, team avatars, news images) hotlink to
// their real publisher CDNs. Some browsers' ad/privacy blockers flag those
// exact CDN hostnames anyway and silently drop the request — identical to
// a broken image, nothing to debug from here. Route the known ones through
// our own same-origin proxy (see /api/img in server.py) instead; anything
// not on that allowlist just loads directly, unchanged.
const IMG_PROXY_HOSTS = new Set([
  "static.www.nfl.com", "sleepercdn.com", "a.espncdn.com",
  "sportshub.cbsistatic.com", "static.nfl.com",
  "www.profootballrumors.com", "nbcsports.brightspotcdn.com",
]);
function proxyImg(u) {
  // Builds from the RAW url, not safeUrl()'s output — safeUrl() HTML-escapes
  // (turns "&" into "&amp;"), and chaining that into encodeURIComponent would
  // bake the literal escaped text into the query value instead of a real
  // "&", corrupting the URL the backend then tries to fetch. esc() is
  // applied once, at the very end, to the finished proxy URL instead.
  if (!u) return "";
  let parsed;
  try { parsed = new URL(u, window.location.origin); } catch (e) { return ""; }
  if (parsed.protocol !== "http:" && parsed.protocol !== "https:") return "";
  // NFL headshot URLs resolve to the full-size original — measured at 3.5MB
  // for one PNG, shown here at 24-84px, so a 60-row board pulled ~200MB
  // through a throttled free-tier server. The CDN resizes on request via the
  // transformation segment of the path; c_limit never upscales. 200px covers
  // the largest display size (84px) at 2x.
  if (parsed.hostname === "static.www.nfl.com" || parsed.hostname === "static.nfl.com") {
    parsed.pathname = parsed.pathname.replace("/image/upload/f_auto,q_auto/", "/image/upload/f_auto,q_auto,w_200,c_limit/");
  }
  // The Giants' and Rams' standard logos are navy and disappear on this background; ESPN has a light version of each.
  if (parsed.hostname === "a.espncdn.com") parsed.pathname = parsed.pathname.replace(/\/nfl\/500\/(nyg|lar)\.png$/, "/nfl/500-dark/$1.png");
  if (IMG_PROXY_HOSTS.has(parsed.hostname)) return esc(`/api/img?url=${encodeURIComponent(parsed.href)}`);
  return esc(parsed.href);
}

// ---- signup form helpers: catches the two most common typing mistakes
// (mistyped free-mail domain, weak password) before the request round-trip ----
const COMMON_EMAIL_DOMAINS = [
  "gmail.com", "yahoo.com", "hotmail.com", "outlook.com", "icloud.com",
  "aol.com", "live.com", "msn.com", "protonmail.com", "comcast.net",
];

function levenshtein(a, b) {
  const m = a.length, n = b.length;
  const d = Array.from({ length: m + 1 }, (_, i) => [i, ...Array(n).fill(0)]);
  for (let j = 0; j <= n; j++) d[0][j] = j;
  for (let i = 1; i <= m; i++) {
    for (let j = 1; j <= n; j++) {
      d[i][j] = a[i - 1] === b[j - 1]
        ? d[i - 1][j - 1]
        : 1 + Math.min(d[i - 1][j], d[i][j - 1], d[i - 1][j - 1]);
    }
  }
  return d[m][n];
}

// Returns a corrected "user@domain" suggestion if the email's domain looks
// like a near-miss typo of a common provider, else null.
function suggestEmailDomain(email) {
  const at = email.lastIndexOf("@");
  if (at === -1) return null;
  const local = email.slice(0, at);
  const domain = email.slice(at + 1).toLowerCase();
  if (!domain || COMMON_EMAIL_DOMAINS.includes(domain)) return null;
  let best = null, bestDist = Infinity;
  for (const candidate of COMMON_EMAIL_DOMAINS) {
    const dist = levenshtein(domain, candidate);
    if (dist < bestDist) { bestDist = dist; best = candidate; }
  }
  // 1-2 edits on a short domain string is almost always a typo, not intent
  if (best && bestDist > 0 && bestDist <= 2) return `${local}@${best}`;
  return null;
}

// Mirror of engine/security.py COMMON_PASSWORDS (a test keeps the two in step), so the meter never calls a
// password "Fair" that the server will reject after submit.
const COMMON_PASSWORDS = new Set(["00000000", "11111111", "12345678", "123456789", "1234567890", "abc12345", "admin123", "dragon123", "fantasy1", "football", "football1", "iloveyou", "letmein1", "monkey123", "passw0rd", "password", "password1", "password123", "princess1", "qwerty123", "qwertyui", "sunshine1", "trustno1", "welcome1"]);

// The server's own rule (engine/security.check_password) for passwords it will refuse; null when fine.
function passwordRejection(pw, username, email) {
  const low = String(pw || "").toLowerCase();
  if (COMMON_PASSWORDS.has(low) || new Set(low).size < 3) return "That password is too easy to guess. Pick something less common.";
  const ident = new Set([String(username || "").trim().toLowerCase(), String(email || "").trim().toLowerCase().split("@")[0]]);
  ident.delete("");
  if (ident.has(low)) return "Your password can't be the same as your username or email.";
  if (typeof TextEncoder === "function" && new TextEncoder().encode(pw).length > 72) return "Password must be at most 72 bytes (about 72 characters).";
  return null;
}

// 0-4 strength score from length + character-class variety.
function passwordStrength(pw) {
  if (!pw) return 0;
  let score = 0;
  if (pw.length >= 8) score++;
  if (pw.length >= 12) score++;
  if (/[a-z]/.test(pw) && /[A-Z]/.test(pw)) score++;
  if (/\d/.test(pw)) score++;
  if (/[^a-zA-Z0-9]/.test(pw)) score++;
  return Math.min(score, 4);
}

// columns shown in the compact board table, per position
const TABLE_COLS = {
  QB: [
    { key: "completion_pct", label: "CMP%", fmt: FMT.pct },
    { key: "td_rate", label: "TD%", fmt: FMT.pct },
    { key: "cpoe", label: "CPOE", fmt: FMT.d1, mobileHide: true },
  ],
  RB: [
    { key: "yards_per_carry", label: "YPC", fmt: FMT.d1 },
    { key: "touches_per_game", label: "TCH/G", fmt: FMT.d1 },
    { key: "target_share", label: "TGT%", fmt: FMT.pct, mobileHide: true },
  ],
  WR: [
    { key: "target_share", label: "TGT%", fmt: FMT.pct },
    { key: "catch_rate", label: "CATCH%", fmt: FMT.pct },
    { key: "avg_separation", label: "SEP", fmt: FMT.d1, mobileHide: true },
  ],
  TE: [
    { key: "target_share", label: "TGT%", fmt: FMT.pct },
    { key: "catch_rate", label: "CATCH%", fmt: FMT.pct },
    { key: "avg_separation", label: "SEP", fmt: FMT.d1, mobileHide: true },
  ],
};

// full metric breakdown shown in the player modal, per position
const DETAIL_METRICS = {
  QB: [
    ["Volume & Efficiency", [
      ["games", "Games", FMT.int], ["volume", "Attempts", FMT.int],
      ["yards_per_attempt", "Yds/Att", FMT.d1], ["completion_pct", "Comp %", FMT.pct],
      ["td_rate", "TD %", FMT.pct], ["int_rate", "INT %", FMT.pct],
      ["sack_rate", "Sack %", FMT.pct], ["rush_yards_per_game", "Rush Yds/G", FMT.d1],
      ["dakota", "DAKOTA", FMT.d1],
    ]],
    ["Advanced (Next Gen Stats + PBP)", [
      ["pressure_rate", "Pressure %", FMT.pct], ["comp_pct_pressure", "Comp % Pressured", FMT.pct],
      ["cpoe", "CPOE", FMT.d1], ["avg_time_to_throw", "Time to Throw", FMT.d2],
      ["aggressiveness", "Aggressiveness", FMT.d1], ["epa_per_play", "EPA/Play", FMT.d2],
      ["explosive_pass_rate", "Explosive %", FMT.pct],
    ]],
  ],
  RB: [
    ["Volume & Efficiency", [
      ["games", "Games", FMT.int], ["volume", "Touches", FMT.int],
      ["yards_per_carry", "Yds/Carry", FMT.d1], ["td_rate", "TD % of Touches", FMT.pct],
      ["touches_per_game", "Touches/G", FMT.d1], ["yards_per_target", "Yds/Target", FMT.d1],
      ["target_share", "Target Share", FMT.pct],
    ]],
    ["Advanced (Next Gen Stats + PBP)", [
      ["rushing_epa_per_carry", "Rush EPA/Carry", FMT.d2], ["explosive_run_rate", "Explosive Run %", FMT.pct],
      ["epa_per_touch", "EPA/Touch", FMT.d2], ["rush_yards_over_expected_per_att", "RYOE/Att", FMT.d1],
      ["rush_efficiency", "Rush Efficiency", FMT.d1], ["pct_stacked_box", "Stacked Box %", FMT.pct],
    ]],
  ],
  WR: [
    ["Volume & Efficiency", [
      ["games", "Games", FMT.int], ["volume", "Targets", FMT.int],
      ["catch_rate", "Catch %", FMT.pct], ["yards_per_target", "Yds/Target", FMT.d1],
      ["td_rate_targets", "TD % of Targets", FMT.pct], ["target_share", "Target Share", FMT.pct],
      ["air_yards_share", "Air Yards Share", FMT.pct], ["wopr", "WOPR", FMT.d1],
      ["yac_per_reception", "YAC/Rec", FMT.d1],
    ]],
    ["Advanced (Next Gen Stats + PBP)", [
      ["avg_separation", "Avg Separation", FMT.d1], ["avg_cushion", "Avg Cushion", FMT.d1],
      ["yac_above_expectation", "YAC Above Exp.", FMT.d1], ["epa_per_target", "EPA/Target", FMT.d2],
      ["explosive_rec_rate", "Explosive %", FMT.pct],
    ]],
  ],
};
DETAIL_METRICS.TE = DETAIL_METRICS.WR;

// -------------------------------------------------------------- state -----
const state = {
  tab: "board",
  pos: "ALL",
  opp: "",
  search: "",
  meta: null,
  user: null,
  settings: null,
  teams: [],                 // connected Sleeper teams (multi-team support)
  leagueScoringDict: null,   // cached scoring dict of the active team's league
  scoring: localStorage.getItem("eb_scoring") || "",   // "" | "half_ppr" | "standard" | "league"
  startsit: [],
  tradeA: [],
  tradeB: [],
  tradeTeamA: null,          // {team_name, avatar_url} — for the trade analysis header
  tradeTeamB: null,
  tradeOpponentRosterId: null,
  shopRoster: [],             // my own roster, for the "pick a player to shop" trade finder picker
  shopSelected: new Set(),    // player_ids currently selected to shop
  newsScope: "team",          // "team" | "league" | "opponent"
  notifications: [],          // real, actionable alerts — currently: starters marked OUT/Doubtful
  compareSelected: new Map(), // player_id -> full player row, for the Big Board "Compare" tray (max 4)
};

function saveScoring() { localStorage.setItem("eb_scoring", state.scoring); }
function activeTeam() { return state.teams.find((t) => t.active) || null; }

const $ = (sel) => document.querySelector(sel);
const el = (tag, cls, html) => {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (html != null) e.innerHTML = html;
  return e;
};

// Error messages here are shown to users, so they never carry the request
// URL. A JSON `detail` from the server wins; plain-text 500s and Render's
// HTML 502/503 pages fall back to a friendly line.
// 10s after a loading line appears, if it is still on screen, it says so.
function stillWorking(node) {
  if (!node) return;
  setTimeout(() => { if (node.isConnected) node.append(" Still working — big leagues can take a bit."); }, 10000);
}

// A failure card with a Try again button. `message` already comes from api()
// in plain language, never a raw exception.
function retryBox(message, retry, cls = "empty") {
  const box = el("div", cls);
  box.setAttribute("role", "alert");
  const text = el("div"); text.textContent = message;
  box.append(text);
  if (retry) {
    const b = el("button", "pill err-retry-btn");
    b.type = "button"; b.textContent = "Try again";
    b.addEventListener("click", () => { b.disabled = true; retry(); });
    box.append(b);
  }
  return box;
}

// A request that never comes back would leave its screen spinning for good, so give up and offer the retry instead.
const API_TIMEOUT_MS = 90000;

// The sample league (sample.js), only when this page is showing it.
const sampleMode = () => (typeof SampleLeague !== "undefined" && SampleLeague.on ? SampleLeague : null);

async function api(path, opts) {
  let res, timer, timedOut = false;
  const swap = sampleMode()?.route(path, opts);
  if (swap?.error) throw new Error(swap.error);
  if (swap?.answer) return swap.answer;
  if (swap) ({ path, opts } = swap);
  if (typeof AbortController === "function" && typeof setTimeout === "function" && !opts?.signal) {
    const abort = new AbortController();
    opts = { ...opts, signal: abort.signal };
    timer = setTimeout(() => { timedOut = true; abort.abort(); }, API_TIMEOUT_MS);      // covers reading the body too
  }
  try {
    res = await fetch(path, opts);
  } catch (e) {
    if (timer) clearTimeout(timer);
    throw new Error(timedOut ? "Lineup Lab is taking too long to answer. Try again in a minute."
      : "Can't reach Lineup Lab. Check your connection and try again.");
  }
  if (!res.ok) {
    let msg = res.status >= 500
      ? "Lineup Lab hit a problem on our side. Try again in a minute."
      : `Something went wrong (code ${res.status}). Try again.`;
    try {
      const j = await res.json();
      const m = j && (j.detail || j.message);
      if (typeof m === "string" && m) msg = m;
    } catch (e) {}
    if (timer) clearTimeout(timer);
    const err = new Error(msg);
    err.status = res.status;
    // One place for "your login ended": every tab, chat and live go through api(), so they all land on the same
    // clean sign-in screen instead of each showing its own "connect a league" or raw "sign in required" text.
    if (res.status === 401 && state.user && !String(path).startsWith("/api/auth/")) {
      err.sessionExpired = true;
      handleSessionExpired();
    }
    throw err;
  }
  try {
    return adoptPvs(await res.json());
  } catch (e) {
    throw new Error("The answer from Lineup Lab was cut off. Try again.");
  } finally {
    if (timer) clearTimeout(timer);
  }
}

// The score every screen shows is the Player Value Score (PVS): edge over a
// replacement player, comparable across positions (engine/pvs.py). The
// server still sends the old position-relative grade as SCORE; walk the
// response once, keep that as SCORE_POS and let SCORE carry the PVS wherever
// the server attached one (K and D/ST have none and keep their own grade).
function adoptPvs(x) {
  if (Array.isArray(x)) { x.forEach(adoptPvs); return x; }
  if (x && typeof x === "object") {
    if (typeof x.PVS === "number" && !("SCORE_POS" in x)) { x.SCORE_POS = x.SCORE; x.SCORE = x.PVS; }
    for (const k in x) { const v = x[k]; if (v && typeof v === "object") adoptPvs(v); }
  }
  return x;
}

// current scoring as a dict of point values, or null for default (server
// falls back to the signed-in account's saved preference, then full PPR)
function scoringDict() {
  if (state.scoring === "league") return state.leagueScoringDict || null;
  if (state.scoring && state.meta) return state.meta.scoring_presets[state.scoring] || null;
  return null;
}

function scoringQS() {
  const d = scoringDict();
  if (!d) return "";
  return Object.entries(d).map(([k, v]) => `&${k}=${encodeURIComponent(v)}`).join("");
}

// ---------------------------------------------------------------- tabs ----
const TAB_IDS = ["board", "myteam", "league", "live", "draft", "mockdraft", "startsit", "trade", "waivers", "news", "chat", "stats", "settings"];
// The home/landing tab once the gate clears — My Team, not Big Board.
const DEFAULT_TAB = "myteam";
// The iOS app opens each native tab at /?tab=<name>; anything else (or no ?tab) lands on DEFAULT_TAB.
// A bare visit reopens the last tool the person used (Settings and Chat don't count as a home).
const LAST_TAB_KEY = "ll_last_tab";
const RESUMABLE_TABS = ["board", "myteam", "league", "live", "draft", "mockdraft", "startsit", "trade", "waivers", "news", "stats"];
function requestedTab() {
  if (sampleMode()) return SampleLeague.tabFrom(window.location.search);
  const t = new URLSearchParams(window.location.search).get("tab");
  if (t && document.getElementById(`tab-${t}`)) return t;
  try {
    const last = localStorage.getItem(LAST_TAB_KEY);
    if (last && RESUMABLE_TABS.includes(last) && document.getElementById(`tab-${last}`)) return last;
  } catch (e) { /* storage off */ }
  return DEFAULT_TAB;
}

// One shared indicator bar that slides to whichever sidebar tab is
// active (Settings lives outside .sidebar-nav in its own section, so it
// just gets its own background highlight like before — no bar to slide
// to there). Re-run on anything that can change row positions: a tab
// switch, the sidebar collapsing/expanding, the mobile drawer opening,
// or the window resizing across the mobile breakpoint.
function positionNavIndicator(tab) {
  const indicator = document.getElementById("nav-active-indicator");
  if (!indicator) return;
  const btn = document.querySelector(`.sidebar-nav .nav-item[data-tab="${tab}"]`);
  if (!btn) { indicator.style.opacity = "0"; return; }
  indicator.style.opacity = "1";
  indicator.style.transform = `translateY(${btn.offsetTop + btn.offsetHeight * 0.2}px)`;
  indicator.style.height = `${btn.offsetHeight * 0.6}px`;
}

function reducedMotion() { return !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches); }

function switchTab(tab) {
  if (sampleMode() && !SampleLeague.allows(tab)) return SampleLeague.locked();
  document.querySelectorAll(".nav-item[data-tab]").forEach((b) => b.classList.toggle("active", b.dataset.tab === tab));
  positionNavIndicator(tab);
  state.tab = tab;
  document.documentElement.classList.toggle("tab-myteam", tab === "myteam");   // in the iOS app the team chip shows on My Team only
  if (sampleMode()) SampleLeague.shown(tab);
  else try { if (RESUMABLE_TABS.includes(tab)) localStorage.setItem(LAST_TAB_KEY, tab); } catch (e) { /* storage off */ }
  renderCompareTray();
  TAB_IDS.forEach((t) => { $(`#tab-${t}`).style.display = t === tab ? "" : "none"; });
  const activeSection = $(`#tab-${tab}`);
  activeSection.classList.remove("tab-fade-in");
  void activeSection.offsetWidth; // force reflow so the animation replays every switch
  activeSection.classList.add("tab-fade-in");
  if (typeof ThemeFX !== "undefined") ThemeFX.tabWipe();
  window.scrollTo({ top: 0, behavior: reducedMotion() ? "auto" : "smooth" });
  document.querySelectorAll(".gate-card .primary-btn").forEach((b) => { b.textContent = gateButtonLabel(); });
  // Signed in, "Sign in, then connect Sleeper…" is half wrong; keep the
  // markup's copy for signed-out visitors.
  const draftGateTitle = $("#draft-gate .gate-title");
  if (draftGateTitle) {
    if (draftGateTitle.dataset.def == null) draftGateTitle.dataset.def = draftGateTitle.textContent;
    draftGateTitle.textContent = state.user ? "Connect a league to use the draft board" : draftGateTitle.dataset.def;
  }
  document.querySelectorAll("#myteam-gate .gate-sub, #startsit-gate .gate-sub, #trade-analyzer-gate .gate-sub").forEach((sub) => {
    if (sub.dataset.def == null) sub.dataset.def = sub.textContent;
    sub.textContent = !state.user ? sub.dataset.def : state.teams.length ? "Connect your Sleeper or ESPN league in Settings." : "Type your Sleeper username and pick your team. We only read your league.";
  });
  document.querySelectorAll(".gate-sample").forEach((a) => { a.hidden = state.teams.length > 0; });
  if (tab !== "draft") stopDraftPolling();
  if (tab !== "myteam") stopMyTeamLive();
  // chat.js is a separate script: if it failed to load, navigation must still work
  if (tab !== "chat" && typeof stopChatPolling === "function") stopChatPolling();
  // The board used to load only after a pill/scoring/search change, so the
  // first visit to Big Board sat on "Loading real NFL data…" forever.
  if (tab === "board" && !state.boardLoaded) loadBoard();
  if (tab === "waivers") loadWaivers();
  if (tab === "myteam") loadMyTeam();
  if (tab === "live" && window.LiveTab) LiveTab.load();
  if (tab === "draft") loadDraftTab();
  if (tab === "mockdraft" && window.MockDraft) MockDraft.load();
  if (tab === "startsit") loadStartSitTab();
  if (tab === "news") loadNews();
  if (tab === "chat" && typeof loadChatTab === "function") loadChatTab();
  if (tab === "stats" && typeof loadStatsTab === "function") loadStatsTab();
  if (tab === "league" && typeof loadLeagueTab === "function") loadLeagueTab();
  if (tab === "trade") { openTradeTools(); }
  else if (state.user && !sampleMode() && typeof loadTradeAlerts === "function") loadTradeAlerts();     // throttled to once a minute
  if (tab === "settings") renderSettingsTab();
  closeMobileDrawer();
  window.scrollTo({ top: 0 });
}

function initTabs() {
  document.querySelectorAll(".nav-item[data-tab]").forEach((btn) => {
    btn.addEventListener("click", () => switchTab(btn.dataset.tab));
  });
}

// ------------------------------------------------------------- sidebar ----
function closeMobileDrawer() {
  document.body.classList.remove("mobile-drawer-open");
  document.documentElement.classList.remove("mobile-drawer-open");
}

function initSidebar() {
  const collapsed = localStorage.getItem("eb_sidebar_collapsed") === "1";
  document.body.classList.toggle("sidebar-collapsed", collapsed);

  $("#sidebar-toggle").addEventListener("click", () => {
    const isCollapsed = document.body.classList.toggle("sidebar-collapsed");
    localStorage.setItem("eb_sidebar_collapsed", isCollapsed ? "1" : "0");
    document.querySelector(".account-dropdown")?.remove();
    positionNavIndicator(state.tab);
  });

  $("#mobile-menu-btn").addEventListener("click", () => {
    document.body.classList.add("mobile-drawer-open");
    document.documentElement.classList.add("mobile-drawer-open");
    positionNavIndicator(state.tab);
  });
  $("#sidebar-backdrop").addEventListener("click", closeMobileDrawer);
  window.addEventListener("resize", () => positionNavIndicator(state.tab));

  $("#notif-bell").addEventListener("click", toggleNotifDropdown);

  $("#sidebar-add-league").addEventListener("click", goToLeagueConnect);
}

// Where every "connect a league" button goes. With no league yet that is the same one-field connect step people see
// right after sign-up (username box focused), not the Settings page; with a league already, adding another one
// lives in Settings, with the form in view: it sits below other blocks, so the button lands on its input.
function goToLeagueConnect() {
  if (state.user && !state.teams.length) renderGateConnectLeague({ focus: true, back: state.tab });
  else goToSettingsConnect();
}
function goToSettingsConnect() {
  switchTab("settings");
  if (!state.user) return; // signed out, Settings shows the sign-in card
  setTimeout(() => {
    const input = $("#set-connect-input");
    input?.scrollIntoView({ behavior: "smooth", block: "center" });
    input?.focus();
  }, 150); // after switchTab's own scroll-to-top + tab render
}

// Label for the button on a gate card (My Team, Start/Sit, Trade, Draft).
const gateButtonLabel = () => (!state.user ? "Sign in" : state.teams.length ? "Go to Settings" : "Connect your league");

// A connected team's league scoring, from whichever platform it lives on.
// ESPN teams used to be fetched from the Sleeper endpoint, which always failed.
async function fetchLeagueScoring(team) {
  if (!team) return null;
  const path = team.platform === "espn" ? "espn" : "sleeper";
  try { return (await api(`/api/${path}/${encodeURIComponent(team.league_id)}`)).scoring || null; } catch (e) { return null; }
}

const platformLabel = (t) => (t.platform === "espn" ? "ESPN" : "Sleeper");

function renderSidebarTeams() {
  const draftNav = $("#nav-draft");      // the fantasy Draft Board has a menu item only when there is a league to read
  if (draftNav) draftNav.style.display = state.user && state.teams.length ? "" : "none";
  const list = $("#sidebar-teams-list");
  if (!state.user) {
    list.innerHTML = `<div class="hint" style="padding:0 4px;">Sign in to connect a league.</div>`;
    return;
  }
  if (!state.teams.length) {
    list.innerHTML = `<div class="hint" style="padding:0 4px;">No leagues connected yet.</div>`;
    return;
  }
  list.innerHTML = state.teams.map((t) => `
    <div class="sidebar-team-row kbd-click${t.active ? " active" : ""}" data-team-id="${esc(t.id)}" title="${esc(t.team_name)} · ${esc(t.league_name || t.league_id)} (${platformLabel(t)}). Click to switch." role="button" tabindex="0" aria-pressed="${t.active ? "true" : "false"}">
      ${t.avatar_url ? `<img src="${proxyImg(t.avatar_url)}" data-fb-emoji="🏈" alt="">` : `<span class="team-emoji">🏈</span>`}
      <span class="st-name">${esc(t.team_name)}</span>
      <span class="st-plat ${t.platform === "espn" ? "espn" : "sleeper"}">${platformLabel(t)}</span>
    </div>`).join("");
  list.querySelectorAll(".sidebar-team-row").forEach((row) => {
    row.addEventListener("click", async () => {
      if (row.classList.contains("active")) { closeMobileDrawer(); return; }
      row.classList.add("switching");
      closeMobileDrawer();             // phones: get the slide-out menu out of the way so the new league is visible
      let res;
      try {
        res = await api(`/api/teams/${row.dataset.teamId}/activate`, { method: "POST" });
      } catch (e) {
        row.classList.remove("switching");
        showToast(e.message || "Couldn't switch leagues.", "error");
        return;
      }
      await syncTeams(res.teams);
      reloadTeamTab();
      const active = activeTeam();
      showToast(`Switched to "${active ? active.team_name : ""}".`, "success");
    });
  });
}

// Every change to the connected teams (sidebar switch, Settings switch / remove / connect, the connect step after
// sign-up) goes through here, so the sidebar, the scoring and anything built for the old active team stay in step.
async function syncTeams(teams) {
  const before = activeTeam();
  state.teams = teams;
  const active = activeTeam();
  if ((before && before.id) === (active && active.id)) { renderSidebarTeams(); return; }
  state.shopRoster = [];           // stale roster for the old team — refetch on next Trade/Start-Sit tab visit
  state.shopSelected = new Set();
  state.startsit = [];
  if (window.SSTeam) SSTeam.reset();
  compareVersion++; suggestionVersion++; tradeVersion++; tradeAnalysisVersion++; finderVersion++; waiverVersion++; myTeamVersion++;
  state.tradeA = []; state.tradeB = []; state.tradeOpponentRosterId = null; state.tradeWant = null;
  const boardUsedLeagueScoring = state.scoring === "league";
  state.leagueScoringDict = null;
  state.leagueScoringDict = await fetchLeagueScoring(active);
  if (state.scoring === "league" && !state.leagueScoringDict) { state.scoring = ""; saveScoring(); }
  refreshScoringLeagueOption();
  renderSidebarTeams();
  // Screens that also depend on the active league but are not redrawn by reloadTeamTab: the Big Board when it is
  // scored by league rules, the live games tab's "your players", and league chat.
  if (boardUsedLeagueScoring || state.scoring === "league") {
    state.boardLoaded = false;
    if (state.tab === "board") loadBoard();
  }
  if (window.LiveFx) LiveFx.reset();            // another team's points are not a "change" for this one
  if (window.LiveTab && LiveTab.resetRoster) { LiveTab.resetRoster(); if (state.tab === "live") LiveTab.load(); }
  if (typeof chatFollowActiveLeague === "function") { chatFollowActiveLeague(); if (state.tab === "chat") loadChatTab(); }
}

// Redraw whichever team screen is open after syncTeams.
function reloadTeamTab() {
  if (state.tab === "settings") { renderTeamsList(); renderScoringPills(); }
  if (state.tab === "myteam") loadMyTeam();
  if (state.tab === "waivers") loadWaivers();
  if (state.tab === "news") loadNews();
  if (state.tab === "draft") loadDraftTab();
  if (state.tab === "trade") { openTradeTools(); }
  if (state.tab === "startsit") loadStartSitTab();
}

// ---- connecting a league ----------------------------------------------------------------------------------------
// Shared by the connect step after sign-up and by Settings. `raw` is a league URL or ID, or (Sleeper only) a username:
// then the user picks a league first. Then they pick their team, and `onConnected` gets the saved team.
async function lookupLeague({ raw, platform, results, onConnected, sleeperUserId }) {
  results.innerHTML = `<div class="hint">Looking up your league…</div>`;
  stillWorking(results.firstElementChild);
  let snap;
  try {
    snap = await api("/api/teams/lookup", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ league_id_or_url: raw, platform }),
    });
  } catch (e) {
    // a Sleeper/network failure can be retried as is; a wrong id needs editing, so no button there
    const again = isServerFailure(e) ? () => lookupLeague({ raw, platform, results, onConnected, sleeperUserId }) : null;
    results.replaceChildren(retryBox(e.message, again, "form-msg error"));
    return;
  }
  if (snap.leagues && snap.leagues.length === 1) {
    // a username with a single league: no list to pick from, go straight to its teams
    return lookupLeague({ raw: snap.leagues[0].league_id, platform, results, onConnected, sleeperUserId: snap.sleeper_user_id });
  }
  if (snap.leagues) {
    results.innerHTML = `<div class="hint">Pick a league:</div>` + snap.leagues.map((l) => `<div class="league-team-row">
        <span>${esc(l.name)}${l.total_rosters ? ` — ${esc(l.total_rosters)} teams` : ""}</span>
        <button type="button" class="pill" data-league="${esc(l.league_id)}">Choose</button>
      </div>`).join("");
    results.querySelectorAll("button[data-league]").forEach((b) => b.addEventListener("click", () =>
      lookupLeague({ raw: b.dataset.league, platform, results, onConnected, sleeperUserId: snap.sleeper_user_id })));
    return;
  }
  const isMine = (t) => !!sleeperUserId && (t.owner_id === sleeperUserId || (t.co_owner_ids || []).includes(sleeperUserId));
  const teams = [...snap.teams].sort((a, b) => isMine(b) - isMine(a));
  results.innerHTML = `<div class="hint">Which team is yours in "${esc(snap.league_name)}"?</div>` +
    teams.map((t) => `<div class="league-team-row${isMine(t) ? " mine" : ""}">
        <span>${t.avatar_url ? `<img class="inline-avatar" src="${proxyImg(t.avatar_url)}" data-fb-hide="1" alt="">` : ""}
          ${esc(t.team_name)}${t.owner ? " (" + esc(t.owner) + ")" : ""} — ${esc(t.player_ids.length)} rostered</span>
        <button type="button" class="pill${isMine(t) ? " active" : ""}" data-roster="${esc(t.roster_id)}" data-name="${esc(t.team_name)}" data-avatar="${safeUrl(t.avatar_url)}">This is me</button>
      </div>`).join("") + `<div class="form-msg" role="alert"></div>`;
  const msg = results.querySelector(".form-msg");
  const buttons = results.querySelectorAll("button[data-roster]");
  buttons.forEach((b) => b.addEventListener("click", async () => {
    buttons.forEach((x) => { x.disabled = true; });
    msg.className = "form-msg"; msg.textContent = "";
    try {
      const team = await api("/api/teams", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          league_id: snap.league_id, league_name: snap.league_name,
          roster_id: parseInt(b.dataset.roster, 10), team_name: b.dataset.name, avatar_url: b.dataset.avatar || null,
          platform,
        }),
      });
      const teamsRes = await api("/api/teams");
      await onConnected(team, teamsRes.teams);
    } catch (e) {
      buttons.forEach((x) => { x.disabled = false; });
      msg.className = "form-msg error"; msg.textContent = e.message;
      msg.scrollIntoView({ block: "nearest" });
    }
  }));
}

const connectPlaceholder = (platform) =>
  platform === "espn" ? "Paste ESPN league URL or ID" : "Sleeper username or league URL";

function initPosPills() {
  const boardPills = $("#pos-pills");
  const waiverPills = $("#waivers-pos-pills");

  const allBtn = el("button", "pill active", "All");
  allBtn.addEventListener("click", () => {
    waiverPills.querySelectorAll(".pill").forEach((p) => p.classList.remove("active"));
    allBtn.classList.add("active");
    loadWaivers("ALL");
  });
  waiverPills.appendChild(allBtn);

  const boardAll = el("button", "pill" + (state.pos === "ALL" ? " active" : ""), "All");
  boardAll.addEventListener("click", () => {
    state.pos = "ALL";
    boardPills.querySelectorAll(".pill").forEach((p) => p.classList.remove("active"));
    boardAll.classList.add("active");
    loadBoard();
  });
  boardPills.appendChild(boardAll);

  POSITIONS.forEach((pos) => {
    const b1 = el("button", "pill" + (pos === state.pos ? " active" : ""), pos);
    b1.addEventListener("click", () => {
      state.pos = pos;
      boardPills.querySelectorAll(".pill").forEach((p) => p.classList.remove("active"));
      b1.classList.add("active");
      loadBoard();
    });
    boardPills.appendChild(b1);

    const b2 = el("button", "pill", pos);
    b2.addEventListener("click", () => {
      waiverPills.querySelectorAll(".pill").forEach((p) => p.classList.remove("active"));
      b2.classList.add("active");
      loadWaivers(pos);
    });
    waiverPills.appendChild(b2);
  });
}

function initScoringSelect() {
  const sel = $("#scoring-select");
  sel.value = state.scoring;
  refreshScoringLeagueOption();
  // proceedPastGate() calls this after every sign-in; without the guard a
  // sign-out/sign-in cycle stacked a second listener (two board loads per change).
  if (sel.dataset.wired) return;
  sel.dataset.wired = "1";
  sel.addEventListener("change", () => {
    state.scoring = sel.value;
    saveScoring();
    loadBoard();
    if (state.tab === "waivers") loadWaivers();
  });
}

function refreshScoringLeagueOption() {
  const opt = $("#scoring-league-opt");
  opt.style.display = activeTeam() ? "" : "none";
}

// --------------------------------------------------------------- board ----
function scoreCell(score) {
  const pct = Math.max(0, Math.min(100, score));
  // starts at 0 and animates to its real width via animateScoreBars() —
  // a small deliberate-motion touch rather than popping in at full size
  return `<span class="score-bar"><span style="width:0%" data-pct="${pct}"></span></span><span class="score-cell">${FMT.d1(score)}</span>`;
}

function animateScoreBars() {
  const apply = () => {
    document.querySelectorAll(".score-bar > span[data-pct]").forEach((el) => {
      el.style.width = el.dataset.pct + "%";
    });
  };
  // double rAF for a clean paint-then-transition in the normal (visible tab)
  // case, PLUS a setTimeout fallback — rAF is fully paused on a backgrounded
  // tab (confirmed: fires 0 times while document.hidden), so without this a
  // board loaded in a background tab would leave every bar stuck at 0%
  requestAnimationFrame(() => requestAnimationFrame(apply));
  setTimeout(apply, 60);
}

function skeletonRows(n, cols) {
  const extra = `<div class="skel skel-line short" style="margin-left:16px"></div>`.repeat(cols || 2);
  return Array.from({ length: n }).map(() => `
    <div class="skel-row">
      <div class="skel skel-avatar"></div>
      <div class="skel skel-line"></div>
      ${extra}
    </div>`).join("");
}

function formCell(form) {
  if (form == null) return "—";
  const cls = form > 0 ? "form-pos" : form < 0 ? "form-neg" : "";
  const sign = form > 0 ? "+" : "";
  return `<span class="${cls}">${sign}${FMT.d1(form)}%</span>`;
}

// "BYE" when the player's team is off in the week this board is about.
function byeTagHtml(p) {
  if (p.bye_week == null || state.boardWeek == null) return "";
  if (Number(p.bye_week) === Number(state.boardWeek)) return ' <span class="bye-tag" title="Team is on a bye this week">BYE</span>';
  return "";
}

function tierPillHtml(tier) {
  return tier == null ? "—" : `<span class="tier-pill tier-${Math.min(tier, 8)}">T${esc(tier)}</span>`;
}

// How far the experts disagree with us: positive = they rank him higher.
function ecrGapHtml(p) {
  if (p.ecr == null) return '<span class="muted">—</span>';
  const gap = p.ecr_gap;
  const cls = gap > 8 ? "form-pos" : gap < -8 ? "form-neg" : "";
  const arrow = gap > 8 ? "▲" : gap < -8 ? "▼" : "";
  return `${Math.round(p.ecr)} <span class="${cls}" title="Expert consensus rank vs. our rank">${arrow}</span>`;
}

function playerCellHtml(p) {
  // The Big Board table is the app's highest-traffic scanning surface —
  // real injury/gone-dark signals belong here too, not just once you've
  // already clicked into one specific player's modal (statusFlagsHtml
  // was previously wired into 6 other surfaces but missed this one,
  // the actual Big Board row template).
  //
  // rank 1 is a real, already-computed signal (top SCORE for this exact
  // position/scoring/opponent view) — not a fabricated "star" flag — so
  // it's a fair thing to celebrate with a crown. Whichever list handed
  // this player object a `rank` of 1 (Big Board or Waivers, the two
  // callers of this shared template) means the same thing: best of the
  // list you're currently looking at.
  const isTop = p.rank === 1;
  return `<div class="player-cell${isTop ? " player-cell-top" : ""}">
      <img ${headshotAttrs(p)} alt="">
      <div><div class="player-name">${isTop ? '<span class="top-crown" title="Top of this board">👑</span>' : ""}${playerNameHtml(p)}</div>${p.position && state.pos === "ALL" ? `<div class="player-team"><span class="pos-chip pos-${esc(p.position)}">${esc(p.position)}</span></div>` : ""}${p.stat_line ? `<div class="stat-line">${esc(p.stat_line)}</div>` : ""}</div>
    </div>`;
}

function renderBoardHead(cols, showProj) {
  $("#board-table")?.classList.remove("board-overall");
  const head = $("#board-head");
  let html = `<th></th><th>Player</th><th title="Player Value Score: edge over a replacement player, comparable across positions">PVS</th><th title="Recent games vs. his season average.">FORM</th><th title="Fantasy points per game this season.">FPTS/G</th>`;
  cols.forEach((c) => {
    html += `<th${c.mobileHide ? ' class="hide-mobile"' : ""}>${esc(c.label)}</th>`;
  });
  if (showProj) html += `<th title="Projected points per game.">PROJ</th>`;
  head.innerHTML = html;
}

function renderBoardRows(players, cols, showProj) {
  const body = $("#board-body");
  body.innerHTML = "";
  const q = state.search.trim().toLowerCase();
  players
    .filter((p) => !q || (p.player_display_name || "").toLowerCase().includes(q) || (p.recent_team || "").toLowerCase().includes(q))
    .forEach((p) => {
      const tr = el("tr", "kbd-click");
      tr.tabIndex = 0;
      if (p.rank === 1) tr.classList.add("board-row-top");
      const selected = state.compareSelected.has(p.player_id);
      let html = `<td class="rank-cell">${esc(p.rank)}</td>`;
      html += `<td><div class="board-player-row">
          <button type="button" class="cmp-check${selected ? " selected" : ""}" data-pid="${esc(p.player_id)}" aria-pressed="${selected}" aria-label="Compare ${esc(p.player_display_name)}" title="${selected ? "Remove from compare" : "Add to compare"}"><span class="check">${selected ? "✓" : ""}</span></button>
          ${playerCellHtml(p)}
        </div></td>`;
      html += `<td>${scoreCell(p.SCORE)}</td>`;
      html += `<td>${formCell(p.FORM)}</td>`;
      html += `<td>${FMT.d1(p.fpts_per_game)}</td>`;
      cols.forEach((c) => {
        html += `<td${c.mobileHide ? ' class="hide-mobile"' : ""}>${c.fmt(p[c.key])}</td>`;
      });
      if (showProj) html += `<td>${FMT.d1(p.PROJ)}</td>`;
      tr.innerHTML = html;
      // The checkbox is its own click target (stopPropagation) so picking a
      // player to compare doesn't also pop open the player-detail modal —
      // the row itself still does that for every other click, unchanged.
      tr.querySelector(".cmp-check").addEventListener("click", (e) => {
        e.stopPropagation();
        toggleCompare(p, e.currentTarget);
      });
      tr.addEventListener("click", () => openPlayerModal(p.player_id, state.opp));
      body.appendChild(tr);
    });
}

// ------------------------------------------------------- compare tray -----
// Cross-position, whole-universe player comparison — pick any 2-4 players
// off the Big Board (not just your own roster, unlike Start/Sit) and see
// them side by side with the best real number in each category called out.
const CMP_MAX = 4;

function toggleCompare(p, btn) {
  const already = state.compareSelected.has(p.player_id);
  if (!already && state.compareSelected.size >= CMP_MAX) {
    const tray = $("#compare-tray");
    tray.classList.remove("shake"); void tray.offsetWidth; tray.classList.add("shake");
    return;
  }
  if (already) state.compareSelected.delete(p.player_id);
  else state.compareSelected.set(p.player_id, p);
  if (btn) {
    const isSel = state.compareSelected.has(p.player_id);
    btn.classList.toggle("selected", isSel);
    btn.querySelector(".check").textContent = isSel ? "✓" : "";
    btn.setAttribute("aria-pressed", String(isSel));
    btn.title = isSel ? "Remove from compare" : "Add to compare";
  }
  renderCompareTray();
}

function renderCompareTray() {
  const tray = $("#compare-tray");
  const chips = $("#compare-tray-chips");
  const openBtn = $("#compare-open-btn");
  const n = state.compareSelected.size;
  // The tray belongs to the Big Board; it used to float over every other tab.
  if (!n || state.tab !== "board") { tray.style.display = "none"; return; }
  tray.style.display = "";
  chips.innerHTML = [...state.compareSelected.values()].map((p) => `
    <div class="cmp-chip">
      <img ${headshotAttrs(p)} alt="">
      <span>${playerNameHtml(p)}</span>
      <button type="button" class="chip-x" data-pid="${esc(p.player_id)}" aria-label="Remove ${esc(p.player_display_name)}">✕</button>
    </div>`).join("");
  chips.querySelectorAll(".chip-x").forEach((b) => {
    b.addEventListener("click", () => {
      const pid = b.dataset.pid;
      state.compareSelected.delete(pid);
      // keep the board's own checkbox in sync if that row is on screen
      const boardBtn = document.querySelector(`.cmp-check[data-pid="${CSS.escape(pid)}"]`);
      if (boardBtn) {
        boardBtn.classList.remove("selected");
        boardBtn.querySelector(".check").textContent = "";
        boardBtn.setAttribute("aria-pressed", "false");
      }
      renderCompareTray();
    });
  });
  openBtn.disabled = n < 2;
  openBtn.textContent = n < 2 ? "Compare" : `Compare (${n})`;
}

// One metric row across every selected player — real values only (a
// missing stat renders "—" and is excluded from that row's "who's best"
// call, never treated as a zero). `higherIsBetter` covers every metric
// this app has (SCORE/FORM/FPTS/PROJ/floor/ceiling are all "more is
// better" reads) but is a real parameter, not a hardcoded assumption,
// in case that's ever not true for something added later.
function cmpBestIds(players, key, higherIsBetter = true) {
  const vals = players.map((p) => p[key]).filter((v) => v != null);
  if (vals.length < 2) return new Set(); // nothing to call a "winner" against
  const best = higherIsBetter ? Math.max(...vals) : Math.min(...vals);
  return new Set(players.filter((p) => p[key] === best).map((p) => p.player_id));
}

function cmpRowHtml(label, p, key, opts = {}) {
  const { decimals = 1, suffix = "", signed = false, maxVal = null, isBest = false } = opts;
  const value = p[key];
  if (value == null) {
    return `<div class="cmp-row"><span class="cmp-row-label">${esc(label)}</span><span class="cmp-row-val muted">—</span></div>`;
  }
  const bar = maxVal != null
    ? `<div class="cmp-row-track"><div class="cmp-row-fill${isBest ? " best" : ""}" style="width:${Math.max(4, Math.round((Math.max(0, value) / Math.max(maxVal, 0.1)) * 100))}%"></div></div>`
    : "";
  return `<div class="cmp-row${isBest ? " best" : ""}">
    <span class="cmp-row-label">${esc(label)}${isBest ? ' <span class="cmp-crown">👑</span>' : ""}</span>
    <span class="cmp-row-val" data-target="${value}" data-decimals="${decimals}" data-suffix="${esc(suffix)}" data-signed="${signed ? "1" : "0"}"></span>
    ${bar}
  </div>`;
}

function cmpCardHtml(p, players, isTopOverall, delayMs) {
  const scoreBest = cmpBestIds(players, "SCORE");
  const formBest = cmpBestIds(players, "FORM");
  const fptsBest = cmpBestIds(players, "fpts_per_game");
  const hasProj = players.some((x) => x.PROJ != null);
  const projBest = hasProj ? cmpBestIds(players, "PROJ") : new Set();
  const floorBest = cmpBestIds(players, "floor");
  const ceilBest = cmpBestIds(players, "ceiling");

  const maxOf = (key) => Math.max(0.1, ...players.map((x) => x[key]).filter((v) => v != null));

  let rows = cmpRowHtml("PVS", p, "SCORE", { decimals: 1, maxVal: maxOf("SCORE"), isBest: scoreBest.has(p.player_id) });
  rows += cmpRowHtml("FORM", p, "FORM", { decimals: 1, suffix: "%", signed: true, isBest: formBest.has(p.player_id) });
  rows += cmpRowHtml("FPTS/G", p, "fpts_per_game", { decimals: 1, maxVal: maxOf("fpts_per_game"), isBest: fptsBest.has(p.player_id) });
  if (hasProj) rows += cmpRowHtml("PROJ", p, "PROJ", { decimals: 1, maxVal: maxOf("PROJ"), isBest: projBest.has(p.player_id) });
  rows += cmpRowHtml("Floor", p, "floor", { decimals: 1, maxVal: maxOf("ceiling"), isBest: floorBest.has(p.player_id) });
  rows += cmpRowHtml("Ceiling", p, "ceiling", { decimals: 1, maxVal: maxOf("ceiling"), isBest: ceilBest.has(p.player_id) });

  return `<div class="cmp-card kbd-click ${posAccentClass(p.position)}${isTopOverall ? " cmp-top" : ""}" data-pid="${esc(p.player_id)}" role="button" tabindex="0" style="animation-delay:${delayMs}ms">
    ${isTopOverall ? `<span class="badge-recommended cmp-top-badge">TOP OVERALL</span>` : ""}
    <img ${headshotAttrs(p)} alt="">
    <div class="cmp-name">${playerNameHtml(p)}</div>
    <div class="cmp-meta">${esc(p.position)}</div>
    <div class="cmp-rows">${rows}</div>
  </div>`;
}

function openCompareModal() {
  const players = [...state.compareSelected.values()];
  if (players.length < 2) return;

  // Real tally, not a fabricated overall score: count how many of the
  // categories above each player actually won outright, same "best in
  // this row" sets cmpCardHtml computes per-metric. Ties (a shared max)
  // count for every player who hit it, same as the per-row crown.
  const winCounts = new Map(players.map((p) => [p.player_id, 0]));
  [["SCORE", true], ["FORM", true], ["fpts_per_game", true], ["PROJ", true], ["floor", true], ["ceiling", true]].forEach(([key]) => {
    cmpBestIds(players, key).forEach((pid) => winCounts.set(pid, (winCounts.get(pid) || 0) + 1));
  });
  const maxWins = Math.max(...winCounts.values());
  const topId = maxWins > 0 ? [...winCounts.entries()].find(([, n]) => n === maxWins)?.[0] : null;

  const root = $("#modal-root");
  root.innerHTML = `<div class="modal-backdrop"><div class="modal cmp-modal">
    <div class="modal-header">
      <div><h2>Compare Players</h2><div class="muted">Best real number in each category is highlighted.</div></div>
      <button class="modal-close" aria-label="Close">✕</button>
    </div>
    <div class="cmp-grid">${players.map((p, i) => cmpCardHtml(p, players, p.player_id === topId, i * 80)).join("")}</div>
  </div></div>`;
  syncModalScrollLock();
  root.querySelector(".modal-backdrop").addEventListener("click", (e) => {
    if (e.target.classList.contains("modal-backdrop")) closeModal();
  });
  root.querySelector(".modal-close").addEventListener("click", closeModal);
  // Reuse the existing player-detail modal for "tell me more" — clicking a
  // compare card swaps modals rather than cramming the full breakdown in here too.
  root.querySelectorAll(".cmp-card[data-pid]").forEach((card) => {
    card.addEventListener("click", () => openPlayerModal(card.dataset.pid, state.opp));
  });

  const countEls = root.querySelectorAll(".cmp-row-val[data-target]");
  countEls.forEach((node) => {
    countUp(node, Number(node.dataset.target), {
      decimals: Number(node.dataset.decimals || 1),
      signed: node.dataset.signed === "1",
      duration: 650,
    });
  });
  setTimeout(() => {
    countEls.forEach((node) => { node.textContent += node.dataset.suffix || ""; });
  }, 680);
}

function initCompareTray() {
  $("#compare-open-btn").addEventListener("click", openCompareModal);
  $("#compare-clear-btn").addEventListener("click", () => {
    document.querySelectorAll(".cmp-check.selected").forEach((btn) => {
      btn.classList.remove("selected");
      btn.querySelector(".check").textContent = "";
      btn.setAttribute("aria-pressed", "false");
    });
    state.compareSelected.clear();
    renderCompareTray();
  });
}

// One list for every position, ranked by value over replacement (VOR) —
// see engine/value.py. PROJ is points per game; VOR is how many of those
// points beat the free replacement at his position.
$("#board-hint")?.addEventListener("click", (e) => e.currentTarget.classList.toggle("open"));

function renderOverallBoard(data) {
  $("#board-table")?.classList.add("board-overall");     // the phone layout below is for these columns only
  const hasEcr = data.players.some((p) => p.ecr != null);   // no expert column when the consensus feed is down
  $("#board-head").innerHTML = `<th></th><th>Player</th><th title="Players in the same tier are close in value.">Tier</th><th title="Player Value Score: edge over a replacement player, comparable across positions">PVS</th><th title="Projected points per game.">PROJ</th><th title="Points per game above a free replacement player.">VOR</th>${hasEcr ? '<th class="hide-mobile" title="Expert consensus rank vs. our rank.">Experts</th>' : ""}`;
  const body = $("#board-body");
  body.innerHTML = "";
  const q = state.search.trim().toLowerCase();
  const rr = data.replacement_ranks || {};
  data.players
    .filter((p) => !q || (p.player_display_name || "").toLowerCase().includes(q) || (p.recent_team || "").toLowerCase().includes(q))
    .forEach((p, i) => {
      p.rank = p.overall_rank;
      const tr = el("tr", "kbd-click");
      tr.tabIndex = 0;
      tr.style.setProperty("--i", Math.min(i, 24));
      if (p.rank === 1) tr.classList.add("board-row-top");
      const selected = state.compareSelected.has(p.player_id);
      tr.innerHTML = `<td class="rank-cell">${esc(p.rank)}</td>
        <td><div class="board-player-row">
          <button type="button" class="cmp-check${selected ? " selected" : ""}" data-pid="${esc(p.player_id)}" aria-pressed="${selected}" aria-label="Compare ${esc(p.player_display_name)}" title="${selected ? "Remove from compare" : "Add to compare"}"><span class="check">${selected ? "✓" : ""}</span></button>
          ${playerCellHtml(p)}
        </div></td>
        <td>${tierPillHtml(p.tier)}</td>
        <td>${p.PVS == null ? "—" : scoreCell(p.PVS)}</td>
        <td>${FMT.d1(p.PROJ)}</td>
        <td><span class="vor-cell" title="Points per game above a free replacement ${esc(p.position)}">${p.VOR == null ? "—" : (p.VOR < 0 ? "−" : "+") + FMT.d1(Math.abs(p.VOR))}</span></td>
        ${hasEcr ? `<td class="hide-mobile">${ecrGapHtml(p)}</td>` : ""}`;
      tr.querySelector(".cmp-check").addEventListener("click", (e) => {
        e.stopPropagation();
        toggleCompare(p, e.currentTarget);
      });
      tr.addEventListener("click", (e) => { rippleAt(tr, e); openPlayerModal(p.player_id, state.opp); });
      body.appendChild(tr);
    });
  $("#board-hint").textContent =
    `Ranked by PVS (Player Value Score, 0–100): how many points per game he gives a lineup over a free replacement at his position (replacement ≈ QB${rr.QB}, RB${rr.RB}, WR${rr.WR}, TE${rr.TE} in a ${data.league?.teams || 12}-team league), plus his usage, ceiling and stability. The expert consensus rank is shown for comparison and no longer moves anyone. That's why an elite tight end can outrank a good quarterback.`;
  $("#board-hint").classList.add("clamp");
}

// A short expanding circle where you clicked — pure CSS animation, removed when done.
function rippleAt(node, e) {
  const r = node.getBoundingClientRect();
  const dot = document.createElement("span");
  dot.className = "click-ripple";
  dot.style.left = `${(e.clientX || r.left + r.width / 2) - r.left}px`;
  dot.style.top = `${(e.clientY || r.top + r.height / 2) - r.top}px`;
  node.classList.add("has-ripple");
  node.appendChild(dot);
  setTimeout(() => dot.remove(), 650);
}

async function loadBoard() {
  const loading = $("#board-loading");
  loading.style.display = "";
  loading.innerHTML = skeletonRows(10, 3);
  $("#board-table").style.display = "none";
  try {
    const url = `/api/board?pos=${state.pos}${state.opp ? `&opp=${state.opp}` : ""}${scoringQS()}`;
    const data = await api(url);
    state.boardWeek = data.week;
    state.boardLoaded = true;
    if (state.pos === "ALL") {
      renderOverallBoard(data);
      loading.style.display = "none";
      $("#board-table").style.display = "";
      animateScoreBars();
      return;
    }
    const cols = TABLE_COLS[state.pos] || [];
    renderBoardHead(cols, !!state.opp);
    renderBoardRows(data.players, cols, !!state.opp);
    $("#board-hint").classList.remove("clamp", "open");
    $("#board-hint").textContent = state.opp
      ? `PROJ = projected points vs ${state.opp} this week — a real, multi-stat matchup read (run D, pass D, pressure), adjusted for recent form and your scoring.`
      : `PVS = 0–100 value over a replacement player: projected edge, usage, ceiling and stability. Pick an opponent above to see matchup-adjusted projections.`;
    loading.style.display = "none";
    $("#board-table").style.display = "";
    animateScoreBars();
  } catch (e) {
    loading.innerHTML = `Couldn't load the board. Check your connection and try again.
      <div><button type="button" class="pill" data-board-retry="1">Try again</button></div>`;
    console.error(e);
  }
}
// Header notes on phones: a `title` only shows on hover, so tapping a table
// header that has one (or its "ⓘ") opens the same one-line note in a small
// popover; any other tap closes it. Tapping "ⓘ" shows the note without
// also sorting the column; tapping the header itself still sorts. Capture
// phase so it runs before the per-table sort listeners.
document.addEventListener("click", (e) => {
  const t = e.target instanceof Element ? e.target : null;
  const info = t && t.closest(".th-info");
  const th = t && t.closest("th[title]");
  const pop = $("#tip-pop");
  if (!th || !th.title) { pop?.remove(); return; }
  if (info) e.stopPropagation();
  const r = th.getBoundingClientRect();
  const box = pop || el("div", "tip-pop");
  box.id = "tip-pop";
  box.setAttribute("role", "note");
  box.textContent = th.title;
  if (!pop) document.body.appendChild(box);
  const w = Math.min(280, window.innerWidth - 32);
  box.style.maxWidth = `${w}px`;
  box.style.left = `${Math.max(16, Math.min(r.left, window.innerWidth - 16 - box.offsetWidth))}px`;
  box.style.top = `${r.bottom + 6}px`;
}, true);
window.addEventListener("scroll", () => $("#tip-pop")?.remove(), { passive: true, capture: true });

// Delegated so the retry button needs no inline handler (CSP: no unsafe-inline).
$("#board-loading")?.addEventListener("click", (e) => { if (e.target.closest("[data-board-retry]")) loadBoard(); });

// -------------------------------------------------------------- modal -----
// Two independent modal roots (player detail, auth/reset-password) can't
// both be meaningfully open at once in normal use, but this stays correct
// either way: background scroll only unlocks once neither has content.
function syncModalScrollLock() {
  const anyOpen = $("#modal-root").innerHTML.trim() !== "" || $("#auth-modal-root").innerHTML.trim() !== "";
  // <html>, not <body>, is the actual scrolling element in standards mode —
  // locking only body leaves the page free to scroll behind the backdrop.
  document.documentElement.classList.toggle("modal-open", anyOpen);
  document.body.classList.toggle("modal-open", anyOpen);
}

// Dialog semantics for every modal, in one place: each call site just sets
// a root's innerHTML, so an observer on the two roots marks each new .modal
// as a dialog named by its heading, moves focus to its close button, and
// hands focus back to whatever opened it once the root empties. Tab and
// Shift+Tab cycle inside the open modal (keydown handler below).
const MODAL_ROOTS = ["#modal-root", "#auth-modal-root"];
const modalOpeners = new Map();
function decorateModalRoot(root) {
  if (!root.firstElementChild) {
    const opener = modalOpeners.get(root);
    modalOpeners.delete(root);
    if (opener && opener.isConnected && typeof opener.focus === "function") opener.focus();
    return;
  }
  if (!modalOpeners.has(root)) {
    const a = document.activeElement;
    modalOpeners.set(root, a && a !== document.body && !root.contains(a) ? a : null);
  }
  root.querySelectorAll(".modal:not([role])").forEach((m) => {
    m.setAttribute("role", "dialog");
    m.setAttribute("aria-modal", "true");
    const h = m.querySelector("h1, h2, h3");
    const name = h && h.textContent.trim();
    m.setAttribute("aria-label", name ? name.slice(0, 80) : (m.classList.contains("tp-modal") ? "Team details" : "Player details"));
    if (m.contains(document.activeElement)) return;
    const target = m.querySelector(".modal-close") || m;
    if (target === m) m.tabIndex = -1;
    target.focus({ preventScroll: true });
  });
}
MODAL_ROOTS.forEach((sel) => {
  const root = $(sel);
  // childList only: every modal is set as the root's direct children, and
  // skipping subtree keeps live box-score repaints from waking this.
  if (root) new MutationObserver(() => decorateModalRoot(root)).observe(root, { childList: true });
});
function topOpenModal() {
  for (const sel of [...MODAL_ROOTS].reverse()) {
    const m = document.querySelector(`${sel} .modal`);
    if (m) return m;
  }
  return null;
}
document.addEventListener("keydown", (e) => {
  if (e.key !== "Tab") return;
  const m = topOpenModal();
  if (!m) return;
  const items = [...m.querySelectorAll('a[href], button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])')]
    .filter((x) => x.getClientRects().length);
  if (!items.length) { e.preventDefault(); m.focus(); return; }
  const first = items[0], last = items[items.length - 1];
  if (!m.contains(document.activeElement)) { e.preventDefault(); first.focus(); }
  else if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
  else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
});

function closeModal() {
  clearInterval(gameModalTimer);      // a closed box score must stop polling
  teamModalSeq++;                     // and a team page still loading must not paint into the next modal
  $("#modal-root").innerHTML = "";
  document.body.classList.remove("tp-open");
  syncModalScrollLock();
}

// Friendly labels for the raw per-week counting-stat columns board.py's
// player_detail() now includes in weekly_log (position-dependent — a QB's
// weekly_log has different keys than a WR's, hence the fallback to the
// raw key itself for anything not in this map).
const WEEKLY_STAT_LABELS = {
  fpts: "Fantasy Points",
  completions: "Completions", attempts: "Attempts", passing_yards: "Passing Yards",
  passing_tds: "Passing TDs", passing_epa: "Passing EPA",
  carries: "Carries", rushing_yards: "Rushing Yards", rushing_tds: "Rushing TDs", rushing_epa: "Rushing EPA",
  targets: "Targets", receptions: "Receptions", receiving_yards: "Receiving Yards",
  receiving_tds: "Receiving TDs", receiving_epa: "Receiving EPA", receiving_air_yards: "Air Yards",
  receiving_yards_after_catch: "YAC", target_share: "Target Share",
};

// Each played week is judged against what he was projected for that week
// (Sleeper's pre-game projection, rescored under this league's settings):
// green = beat it, red = fell short, and a white tick marks the projection.
// Stats Sleeper doesn't project (EPA, air yards, target share...) have no
// projection to judge against, so they show plain bars with his average.
function weeklyChartHtml(weeks, statKey) {
  const vals = weeks.map((w) => w[statKey]).filter((v) => v != null);
  if (!vals.length) return '<span class="muted">No data logged for this stat yet.</span>';
  const projOf = (w) => (w.proj && !w.proj.out && w.proj[statKey] != null ? w.proj[statKey] : null);
  const projs = weeks.map(projOf).filter((v) => v != null);
  const hasProj = projs.length > 0;
  const avg = vals.reduce((a, b) => a + b, 0) / vals.length;
  const maxV = Math.max(1, avg, ...vals.map((v) => Math.max(0, v)), ...projs);
  const decimals = Number.isInteger(avg) && vals.every((v) => Number.isInteger(v)) ? 0 : 1;
  let beat = 0, judged = 0, diffSum = 0;
  const bars = weeks.map((w) => {
    const v = w[statKey];
    if (w.status === "bye") return `<div class="bar bar-bye" title="Week ${esc(w.week)}: BYE"><div class="bar-tag">BYE</div><div class="wk-label">${esc(w.week)}</div></div>`;
    if (w.status === "dnp") return `<div class="bar bar-dnp" title="Week ${esc(w.week)}: did not play (team played ${esc(w.opponent)})"><div class="bar-tag">OUT</div><div class="wk-label">${esc(w.week)}</div></div>`;
    if (v == null) return `<div class="bar" style="height:2%;opacity:.3" title="Week ${esc(w.week)}: no data"><div class="wk-label">${esc(w.week)}</div></div>`;
    const h = Math.max(2, (Math.max(0, v) / maxV) * 100);
    const pr = projOf(w);
    const opp = w.opponent ? ` vs ${w.opponent}` : "";
    let cls = "bar-none", tick = "", title;
    if (pr != null) {
      judged++; diffSum += v - pr;
      cls = v >= pr ? "bar-beat" : "bar-miss";
      if (v >= pr) beat++;
      const tickPct = ((pr / maxV) * 100 / h) * 100;
      tick = `<i class="proj-tick" style="bottom:${tickPct.toFixed(1)}%"></i>`;
      const d = v - pr;
      title = `Week ${w.week}${opp}: ${v.toFixed(decimals)} vs ${pr.toFixed(decimals)} projected (${d >= 0 ? "+" : ""}${d.toFixed(1)})`;
    } else {
      title = `Week ${w.week}${opp}: ${v.toFixed(decimals)}${w.proj && w.proj.out ? " (projected not to play)" : hasProj ? " (no projection)" : ""}`;
    }
    return `<div class="bar ${cls}" style="height:${h.toFixed(1)}%" title="${esc(title)}">${tick}
      <div class="bar-value">${v.toFixed(decimals)}</div>
      <div class="wk-label">${esc(w.week)}</div>
    </div>`;
  }).join("");
  if (!hasProj) {
    const avgPct = Math.max(0, Math.min(100, (avg / maxV) * 100));
    const avgLine = avg > 0 ? `<div class="weeklog-avg-line" style="bottom:${avgPct}%" data-label="Avg ${avg.toFixed(decimals)}"></div>` : "";
    return `<div class="weeklog-note muted small">No weekly projection exists for this stat. The dashed line is his average.</div><div class="weeklog weeklog-plain">${avgLine}${bars}</div>`;
  }
  const avgDiff = judged ? diffSum / judged : 0;
  const verdict = judged
    ? `<div class="weeklog-verdict"><b>Beat his projection in ${beat} of ${judged} games</b><span class="${avgDiff >= 0 ? "pos" : "neg"}">${avgDiff >= 0 ? "+" : ""}${avgDiff.toFixed(1)} per game vs projected</span></div>`
    : "";
  const legend = `<div class="weeklog-legend"><span><i class="lg-beat"></i>Beat projection</span><span><i class="lg-miss"></i>Fell short</span><span><i class="lg-tick"></i>What he was projected</span><span><i class="lg-none"></i>No projection</span><span>Week number under each bar</span></div>`;
  return `${verdict}<div class="weeklog">${bars}</div>${legend}`;
}

async function openPlayerModal(playerId, opp) {
  const root = $("#modal-root");
  root.innerHTML = `<div class="modal-backdrop"><div class="modal"><div class="loading">Loading…</div></div></div>`;
  syncModalScrollLock();
  root.querySelector(".modal-backdrop").addEventListener("click", (e) => {
    if (e.target.classList.contains("modal-backdrop")) closeModal();
  });

  // If the loading modal is closed (Escape/backdrop) or replaced by another
  // player before the fetch lands, don't pop it back open.
  const req = String(Date.now() + Math.random());
  root.dataset.req = req;
  const stillWanted = () => root.dataset.req === req && root.innerHTML.trim() !== "";
  let p;
  try {
    const oppQS = opp ? `&opp=${opp}` : "";
    p = await api(`/api/player/${playerId}?${scoringQS().replace(/^&/, "")}${oppQS}`);
  } catch (e) {
    if (stillWanted()) root.querySelector(".modal").innerHTML = `<div class="empty">Couldn't load player.</div>`;
    return;
  }
  if (!stillWanted()) return;

  root.innerHTML = `<div class="modal-backdrop"><div class="modal pcard" style="${teamThemeStyle(p.recent_team)}">${playerCardHtml(p)}</div></div>`;

  root.querySelector(".modal-backdrop").addEventListener("click", (e) => {
    if (e.target.classList.contains("modal-backdrop")) closeModal();
  });
  root.querySelector(".modal-close").addEventListener("click", closeModal);
  wirePlayerCard(root, p);

  // Fetched separately from the rest of the modal (real RSS + an optional
  // AI summary can take a moment, especially the AI call) so opening the
  // modal never waits on it.
  loadPlayerNews(playerId, root);
}

// The week-by-week rows for the chart: every week up to the last one that
// has happened, with BYE and missed (did-not-play) weeks kept in so a gap is
// obvious instead of silently skipped. Falls back to the plain played list.
function weeklyRows(p) {
  const all = p.weekly_status;
  if (!all || !all.length) return p.weekly_log || [];
  const lastReal = Math.max(0, ...all.filter((w) => w.status === "played" || w.status === "dnp").map((w) => w.week));
  const through = Math.max(lastReal, Number(state.boardWeek) || 0, 1);
  return all.filter((w) => w.week <= through && (w.status !== "upcoming" || w.week < through));
}

function fmtTotal(v, dec) { return v == null ? "—" : Number(v).toLocaleString(undefined, { maximumFractionDigits: dec || 0 }); }

const TOTAL_LABELS = {
  attempts: "Pass Att", completions: "Comp", passing_yards: "Pass Yds", passing_tds: "Pass TD", interceptions: "INT",
  sacks: "Sacked", carries: "Carries", rushing_yards: "Rush Yds", rushing_tds: "Rush TD", targets: "Targets",
  receptions: "Rec", receiving_yards: "Rec Yds", receiving_tds: "Rec TD", fumbles_lost: "Fumbles Lost",
};

function valueStripHtml(p) {
  if (p.bye_week == null) return "";
  return `<div class="value-strip"><span class="bye-chip">BYE week ${esc(p.bye_week)}</span></div>`;
}

function totalsHtml(p, bare = false) {
  const t = p.totals;
  if (!t) return "";
  const keys = Object.keys(TOTAL_LABELS).filter((k) => t[k] != null && (t[k] !== 0 || ["interceptions", "fumbles_lost"].includes(k)));
  const tiles = keys.map((k) => `<div class="metric-tile"><div class="label">${TOTAL_LABELS[k]}</div><div class="value">${fmtTotal(t[k])}</div></div>`).join("");
  const grid = `<div class="metric-grid stagger-in">${tiles}</div>`;
  return bare ? grid : `<div class="section-label">Season Stats</div>${grid}`;
}

// Next Gen Stats as a scouting report. Skill stats get a letter grade from
// his percentile among same-position peers (A = top 20%, F = bottom 20%),
// colored green to red. Style stats (how he plays, not how well) get no
// grade and no good/bad color: just the word for his style.
const NGS_GRADES = [[80, "A", "g-a"], [60, "B", "g-b"], [40, "C", "g-c"], [20, "D", "g-d"], [0, "F", "g-f"]];
function ngsGrade(pct) { return NGS_GRADES.find(([min]) => pct >= min); }

function ngsHtml(p) {
  const rows = p.ngs || [];
  if (!rows.length) return "";
  const pos = esc(p.position);
  const graded = rows.filter((n) => n.higher_is_better != null && n.percentile != null).sort((a, b) => b.percentile - a.percentile);
  const style = rows.filter((n) => n.higher_is_better == null && n.percentile != null && n.style);
  const val = (n) => fmtTotal(n.value, n.value != null && Math.abs(n.value) >= 100 ? 0 : 1);
  const cards = graded.map((n) => {
    const [, letter, cls] = ngsGrade(n.percentile);
    return `<div class="sr-card ${cls}">
      <div class="sr-grade">${letter}</div>
      <div class="sr-body">
        <div class="sr-name">${esc(n.label)}</div>
        <div class="sr-line"><b>${val(n)}</b> · better than ${n.percentile}% of ${pos}s</div>
        ${n.tip ? `<div class="sr-tip">${esc(n.tip)}</div>` : ""}
      </div>
    </div>`;
  }).join("");
  const styles = style.map((n) => {
    const [lowWord, highWord] = n.style;
    const pct = n.percentile;
    const word = pct >= 67 ? highWord : pct <= 33 ? lowWord : "Typical";
    const where = pct >= 67 ? `higher than ${pct}% of ${pos}s` : pct <= 33 ? `lower than ${100 - pct}% of ${pos}s` : `middle of the pack`;
    return `<div class="sr-style" title="${esc(n.tip || "")}">
      <div class="sr-style-word">${esc(word)}</div>
      <div class="sr-style-stat">${esc(n.label)}: <b>${val(n)}</b></div>
      <div class="sr-style-where">${esc(where)}</div>
    </div>`;
  }).join("");
  const strengths = graded.filter((n) => n.percentile >= 80).slice(0, 2).map((n) => esc(n.label));
  const weak = graded.filter((n) => n.percentile < 40).slice(-2).map((n) => esc(n.label));
  const summary = graded.length
    ? `<div class="sr-summary">${strengths.length ? `<span><em class="pos">Strengths</em> ${strengths.join(", ")}</span>` : ""}${weak.length ? `<span><em class="neg">Weak spots</em> ${weak.join(", ")}</span>` : ""}${!strengths.length && !weak.length ? "<span>No clear strengths or weak spots. Solid across the board.</span>" : ""}</div>`
    : "";
  return `<div class="section-label">Next Gen Stats <span class="muted small">scouting report, graded against other ${pos}s</span></div>
    ${summary}
    ${cards ? `<div class="sr-grid">${cards}</div>` : ""}
    ${styles ? `<div class="sr-sub">Play style <span class="muted small">how he plays, not how well</span></div><div class="sr-styles">${styles}</div>` : ""}`;
}

// ---- Team theme -------------------------------------------------------
// The player card tints itself with the team's accent. The colors come from the one palette table
// (static/team-themes.js), the same one the favorite-team theme uses, so the two can never disagree.
const TEAM_ALIAS = { LAR: "LA", JAC: "JAX", WSH: "WAS", OAK: "LV", SD: "LAC", STL: "LA", ARZ: "ARI", BLT: "BAL", CLV: "CLE", HST: "HOU", SL: "LA" };
function teamThemeStyle(team) {
  const palette = TeamTheme.get(TEAM_ALIAS[team] || team);
  if (!palette) return "";
  const n = parseInt(palette.primary.slice(1), 16);
  return `--tm:${palette.primary};--tm-rgb:${(n >> 16) & 255},${(n >> 8) & 255},${n & 255}`;
}

// The Settings picker (static/theme.js) saves the choice to the account through the same settings endpoint as everything else.
ThemePicker.configure({
  isSignedIn: () => !!state.user,
  saveToAccount: (code) => api("/api/settings", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ theme: code }) }),
});

// ---- Scouting ---------------------------------------------------------
// The same real Next Gen percentiles as ngsHtml, but as a read, a shape and
// sliders instead of letter grades. All of it is computed from p.ngs.
function scoutTier(pct) {
  return pct >= 90 ? "Elite" : pct >= 70 ? "Strong" : pct >= 40 ? "Average" : pct >= 20 ? "Below avg" : "Weak";
}
// Madden-style letter grade for a percentile vs same-position players.
function scoutGrade(pct) {
  return pct >= 90 ? "A" : pct >= 70 ? "B" : pct >= 40 ? "C" : pct >= 20 ? "D" : "F";
}
// "Beat projection in N of M games (+x / G)" from the weeks that have both a
// real score and a pre-game projection; empty when fewer than 2 qualify.
// The same beat-the-projection record as the header box; shown in the meta line only on phones, where that box is hidden.
function beatProjChipHtml(p) {
  const rows = (p.weekly_status || []).filter((w) => w.status === "played" && w.fpts != null
    && w.proj && !w.proj.out && w.proj.fpts != null);
  if (rows.length < 2) return "";
  const beat = rows.filter((w) => w.fpts >= w.proj.fpts).length;
  const per = rows.reduce((a, w) => a + (w.fpts - w.proj.fpts), 0) / rows.length;
  const good = beat * 2 >= rows.length;
  return `<span class="pcd-beat ${good ? "up" : "down"}" title="Actual points vs. Sleeper's pre-game projection, rescored for your league">`
    + `${good ? "Beat" : "Missed"} projection ${beat} of ${rows.length} (${per >= 0 ? "+" : ""}${per.toFixed(1)}/G)</span>`;
}
function scoutHue(pct) { return Math.round(pct * 1.3); } // 0 red -> 130 green
const ordinal = (n) => { const v = n % 100; return n + (["th", "st", "nd", "rd"][(v - 20) % 10] || ["th", "st", "nd", "rd"][v] || "th"); };

// Six traits per position, each a real NGS percentile. `inv` flips a stat
// where a LOW number is the trait (quick release = low time to throw).
const RADAR_WR = [["Separation", "avg_separation"], ["After catch", "avg_yac_above_expectation"], ["YAC", "avg_yac"],
  ["Deep role", "avg_intended_air_yards"], ["Target share", "percent_share_of_intended_air_yards"], ["Hands", "catch_percentage"]];
const RADAR_AXES = {
  QB: [["Accuracy", "completion_percentage_above_expectation"], ["Quick release", "avg_time_to_throw", true], ["Deep game", "avg_intended_air_yards"],
    ["Risk taking", "aggressiveness"], ["Big plays", "max_completed_air_distance"], ["Efficiency", "passer_rating"]],
  RB: [["Creation", "rush_yards_over_expected_per_att"], ["Beats expected", "rush_pct_over_expected"], ["Decisive", "avg_time_to_los", true],
    ["Downhill", "efficiency"], ["Loaded boxes", "percent_attempts_gte_eight_defenders"], ["Yds / carry", "avg_rush_yards"]],
  WR: RADAR_WR, TE: RADAR_WR,
};

function scoutAxes(p) {
  const by = Object.fromEntries((p.ngs || []).filter((n) => n.percentile != null).map((n) => [n.key, n.percentile]));
  return (RADAR_AXES[p.position] || []).filter(([, k]) => by[k] != null).map(([label, k, inv]) => ({ label, pct: inv ? 100 - by[k] : by[k] }));
}

function scoutRadarHtml(axes, team) {
  if (axes.length < 3) return "";
  const c = 160, cy = 118, R = 80, n = axes.length;
  const pt = (i, r) => [c + Math.sin(i * 2 * Math.PI / n) * r, cy - Math.cos(i * 2 * Math.PI / n) * r];
  const ring = (f) => axes.map((_, i) => pt(i, R * f).join(",")).join(" ");
  const poly = axes.map((a, i) => pt(i, R * Math.max(a.pct, 4) / 100).join(",")).join(" ");
  const labels = axes.map((a, i) => {
    const [x, y] = pt(i, R + 20);
    const anchor = x < c - 8 ? "end" : x > c + 8 ? "start" : "middle";
    return `<text class="rd-l" x="${x.toFixed(1)}" y="${(y - 1).toFixed(1)}" text-anchor="${anchor}">${esc(a.label)}</text><text class="rd-n" x="${x.toFixed(1)}" y="${(y + 11).toFixed(1)}" text-anchor="${anchor}">${a.pct}</text>`;
  }).join("");
  return `<svg class="scs-radar" viewBox="0 0 320 236" role="img" aria-label="Player shape: ${axes.map((a) => `${esc(a.label)} ${a.pct}`).join(", ")}">
    ${[.25, .5, .75, 1].map((f) => `<polygon points="${ring(f)}" class="rd-ring${f === .5 ? " avg" : ""}"/>`).join("")}
    ${axes.map((_, i) => `<line x1="${c}" y1="${cy}" x2="${pt(i, R)[0].toFixed(1)}" y2="${pt(i, R)[1].toFixed(1)}" class="rd-ax"/>`).join("")}
    <polygon points="${poly}" class="rd-shape"/>
    ${axes.map((a, i) => { const [x, y] = pt(i, R * Math.max(a.pct, 4) / 100); return `<circle cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" r="3.6" class="rd-dot"/>`; }).join("")}
    ${labels}
  </svg>`;
}

// Archetype headline + one honest sentence, picked by rules on his own
// percentiles (never invented text). Falls back to "Balanced".
function scoutArchetype(p, g) {
  const pos = p.position;
  if (pos === "QB") {
    const ttt = g("avg_time_to_throw"), iay = g("avg_intended_air_yards"), agg = g("aggressiveness"), cpoe = g("completion_percentage_above_expectation");
    if (ttt != null && iay != null && ttt <= 33 && iay <= 33) return ["Quick-game distributor", "Gets the ball out fast and short, and rarely forces it."];
    if (iay != null && agg != null && iay >= 66 && agg >= 66) return ["Gunslinger", "Pushes the ball downfield and throws into tight windows."];
    if (iay != null && iay >= 66) return ["Vertical passer", "Aims deeper than most QBs."];
    if (ttt != null && ttt >= 66) return ["Pocket holder", "Takes his time and lets plays develop."];
    if (cpoe != null && cpoe >= 66) return ["Precision passer", "Completes throws the difficulty says he shouldn't."];
    return ["Balanced passer", "No extreme style: sits near the QB average."];
  }
  if (pos === "RB") {
    const cr = g("rush_yards_over_expected_per_att"), ns = g("efficiency"), tl = g("avg_time_to_los"), box = g("percent_attempts_gte_eight_defenders");
    if (cr != null && cr >= 66) return ["Chunk-play creator", "Gains more than the blocking gives him."];
    if (ns != null && ns >= 66 && (tl == null || tl <= 50)) return ["Downhill runner", "Hits the hole and runs straight ahead."];
    if (tl != null && tl >= 66) return ["Patient zone runner", "Lets blocks develop before he commits."];
    if (box != null && box >= 66) return ["Defense's main focus", "Sees loaded boxes more than most backs."];
    return ["Balanced back", "No extreme style: sits near the RB average."];
  }
  const sep = g("avg_separation"), yx = g("avg_yac_above_expectation"), yac = g("avg_yac"), iay = g("avg_intended_air_yards"), sh = g("percent_share_of_intended_air_yards"), ct = g("catch_percentage");
  if (sh != null && sh >= 66 && (sep == null || sep >= 50)) return ["Alpha target", "The offense runs through him: a big share of the targeted air yards, and he gets open."];
  if (iay != null && iay >= 66) return ["Deep threat", "His targets come downfield."];
  if ((yx != null && yx >= 66) || (yac != null && yac >= 66)) return ["After-catch weapon", "Turns short catches into big gains."];
  if (sep != null && sep >= 66) return ["Separator", "Gets open more cleanly than most."];
  if (ct != null && ct >= 66 && (iay == null || iay <= 40)) return ["Chain mover", "Reliable hands on shorter targets."];
  return [`Balanced ${pos}`, `No extreme style: sits near the ${pos} average.`];
}

function scoutReadHtml(p, axes) {
  const by = Object.fromEntries((p.ngs || []).filter((n) => n.percentile != null).map((n) => [n.key, n.percentile]));
  const g = (k) => (by[k] != null ? by[k] : null);
  const [title, line] = scoutArchetype(p, g);
  const bits = [];
  if (axes.length >= 3) {
    const hi = axes.reduce((a, b) => (b.pct > a.pct ? b : a)), lo = axes.reduce((a, b) => (b.pct < a.pct ? b : a));
    if (hi.pct - lo.pct >= 15) bits.push(`Best trait: <b>${esc(hi.label)}</b> (${ordinal(hi.pct)} percentile). Softest: <b>${esc(lo.label)}</b> (${ordinal(lo.pct)}).`);
  }
  if (p.position === "QB" && g("expected_completion_percentage") >= 66 && g("completion_percentage_above_expectation") != null && g("completion_percentage_above_expectation") < 50) {
    bits.push(`His throws are among the easiest in the league, so a high completion rate is partly the scheme. Adjusted for that, accuracy is ${g("completion_percentage_above_expectation") < 40 ? "below" : "about"} average.`);
  }
  return `<div class="scs-read"><div class="scs-arch">${esc(title)}</div><p class="scs-line">${esc(line)}</p>${bits.map((b) => `<p class="scs-bit">${b}</p>`).join("")}</div>`;
}

// Weekly NGS values as a tiny line plus whether the latest game is up or
// down against his earlier ones.
function scoutTrend(n) {
  const v = (n.weekly || []).map((w) => w.value).filter((x) => x != null);
  if (v.length < 3) return { spark: "", tag: "" };
  const last = v[v.length - 1], prev = v.slice(0, -1), avg = prev.reduce((a, b) => a + b, 0) / prev.length;
  const range = Math.max(...v) - Math.min(...v), d = last - avg;
  const flat = !range || Math.abs(d) < range * 0.15;
  const good = n.higher_is_better === false ? d < 0 : d > 0;
  const cls = flat ? "flat" : n.higher_is_better == null ? "neu" : good ? "up" : "dn";
  const w = 54, h = 18, mn = Math.min(...v);
  const pts = v.map((x, i) => `${(2 + i * (w - 4) / (v.length - 1)).toFixed(1)},${(h - 2 - ((x - mn) / (range || 1)) * (h - 4)).toFixed(1)}`).join(" ");
  return {
    spark: `<svg class="scs-spark ${cls}" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}" aria-hidden="true"><polyline points="${pts}"/></svg>`,
    tag: `<span class="scs-trend ${cls}">${flat ? "steady" : d > 0 ? "▲ up lately" : "▼ down lately"}</span>`,
  };
}

// Fantasy floor / average / ceiling from the consistency numbers the app
// already computes.
function fantasyRangeHtml(p) {
  const c = p.consistency;
  if (!c || c.games == null || c.games < 1 || c.best == null || c.worst == null) return "";
  const hi = c.best * 1.12 || 1, pos = (v) => Math.max(0, Math.min(100, (v / hi) * 100));
  const small = c.games < 4 ? `<span class="muted small">only ${c.games} game${c.games === 1 ? "" : "s"} so far</span>` : "";
  return `<div class="pcd-lbl" style="margin-top:20px"><span>Fantasy Range</span>${small}</div>
    <div class="pcd-range">
      <div class="rg-bar" style="left:${pos(c.worst)}%;width:${Math.max(pos(c.best) - pos(c.worst), 2)}%"></div>
      <div class="rg-avg" style="left:${pos(c.mean)}%"><span>Avg ${FMT.d1(c.mean)}</span></div>
      <div class="rg-end lo" style="left:${pos(c.worst)}%"><b>Floor</b> ${FMT.d1(c.worst)}</div>
      <div class="rg-end hi" style="left:${pos(c.best)}%"><b>Ceiling</b> ${FMT.d1(c.best)}</div>
    </div>
    <div class="pcd-rgchips"><span class="scs-chip pos">Boom weeks ${Math.round(c.boom_rate)}%</span><span class="scs-chip ${c.bust_rate ? "neg" : ""}">Bust weeks ${Math.round(c.bust_rate)}%</span><span class="scs-chip">Swing ±${FMT.d1(c.std)}</span></div>`;
}

function careerHtml(p) {
  const h = p.history;
  const name = esc(p.player_display_name || "This player");
  if (!h) return "";
  if (!h.seasons || !h.seasons.length) {
    return `<div class="pcd-lbl" style="margin-top:20px"><span>Career</span></div>
      <div class="muted small">No earlier seasons on file for ${name}. Rookies and new players project from this season and the position average.</div>`;
  }
  const cons = p.consistency || {};
  const rows = [{ label: String(h.seasons[0].season + 1), team: p.recent_team, games: p.games, ppg: p.fpts_per_game, best: cons.best, worst: cons.worst, now: true },
    ...h.seasons.map((x) => ({ label: String(x.season), team: x.team, games: x.games, ppg: x.ppg, best: x.best, worst: x.worst }))];
  const top = Math.max(1, ...rows.map((r) => r.ppg || 0));
  const range = (r) => (r.best != null && r.worst != null ? ` · ${FMT.d1(r.worst)}&ndash;${FMT.d1(r.best)}` : "");
  const lines = rows.map((r) => `<div class="cr-row${r.now ? " now" : ""}">
      <span class="cr-y">${esc(r.label)}${r.now ? "<em>so far</em>" : ""}</span><span class="cr-t">${esc(r.team || "")}</span>
      <div class="cr-bar"><i style="width:${Math.max(3, ((r.ppg || 0) / top) * 100)}%"></i></div>
      <b>${r.ppg == null ? "—" : FMT.d1(r.ppg)}</b><small>${esc(r.games)} g${range(r)}</small></div>`).join("");
  const lean = h.weight != null && h.weight > 0 ? `<span class="scs-chip">Projection leans ~${Math.round(h.weight * 100)}% on history</span>` : "";
  return `<div class="pcd-lbl" style="margin-top:20px"><span>Career · points per game</span><span class="muted small">last ${esc(h.seasons.length)} season${h.seasons.length === 1 ? "" : "s"}</span></div>
    <div class="cr">${lines}</div>
    <div class="pcd-rgchips"><span class="scs-chip pos">Career ${FMT.d1(h.career_ppg)} PPG</span><span class="scs-chip">${esc(h.career_games)} games</span>${lean}</div>
    <div class="muted small" style="margin-top:6px">Newest seasons count most. Rate shown under your league scoring.</div>`;
}

function scoutingSlidersHtml(p) {
  const rows = (p.ngs || []).filter((n) => n.percentile != null);
  if (!rows.length) return "";
  const pos = esc(p.position);
  const val = (n) => fmtTotal(n.value, n.value != null && Math.abs(n.value) >= 100 ? 0 : 1);
  const skill = rows.filter((n) => n.higher_is_better != null).sort((a, b) => b.percentile - a.percentile);
  const style = rows.filter((n) => n.higher_is_better == null && n.style);
  const skillRow = (n, i) => {
    const h = scoutHue(n.percentile), t = scoutTrend(n);
    return `<div class="scs-row" style="--p:${n.percentile};--h:${h};--d:${i * 70}ms" title="${esc(n.tip || "")}">
      <div class="scs-top"><span class="scs-name">${esc(n.label)}</span><span class="scs-val">${t.spark}${val(n)}</span></div>
      <div class="scs-track skill"><i class="scs-fill"></i><b class="scs-orb">${n.percentile}</b></div>
      <div class="scs-sub"><span><b class="scs-grade" style="--h:${h}">${scoutGrade(n.percentile)}</b> <span class="scs-tier">${scoutTier(n.percentile)}</span> ${t.tag}</span><span>better than ${n.percentile}% of ${pos}s</span></div>
    </div>`;
  };
  const styleRow = (n, i) => {
    const [lo, hi] = n.style, t = scoutTrend(n);
    const side = n.percentile >= 60 ? "hi" : n.percentile <= 40 ? "lo" : "mid";
    return `<div class="scs-row sty" style="--p:${n.percentile};--d:${i * 70}ms" title="${esc(n.tip || "")}">
      <div class="scs-top"><span class="scs-name">${esc(n.label)}</span><span class="scs-val">${t.spark}${val(n)}</span></div>
      <div class="scs-track style"><b class="scs-orb">${n.percentile}</b></div>
      <div class="scs-ends"><span class="${side === "lo" ? "on" : ""}">${esc(lo)}</span><span class="${side === "hi" ? "on" : ""}">${esc(hi)}</span></div>
    </div>`;
  };
  const strong = skill.filter((n) => n.percentile >= 70).slice(0, 2);
  const weak = skill.filter((n) => n.percentile < 40).slice(-2);
  const chips = [...strong.map((n) => `<span class="scs-chip pos">${esc(n.label)}</span>`), ...weak.map((n) => `<span class="scs-chip neg">${esc(n.label)}</span>`)].join("");
  const axes = scoutAxes(p), radar = scoutRadarHtml(axes, p.recent_team);
  return `<div class="pcd-lbl"><span>Scouting Report</span><span class="scs-legend">vs other ${pos}s</span></div>
    <div class="scs-hero${radar ? "" : " solo"}">${scoutReadHtml(p, axes)}${radar ? `<div class="scs-shape"><div class="scs-cap">Shape · percentile vs ${pos}s</div>${radar}</div>` : ""}</div>
    ${chips ? `<div class="scs-chips">${chips}</div>` : ""}
    ${skill.length ? `<div class="pcd-sub">How good he is <span class="scs-legend">line = league average</span></div><div class="scs-list">${skill.map(skillRow).join("")}</div>` : ""}
    ${style.length ? `<div class="pcd-sub">How he plays</div><div class="scs-list">${style.map(styleRow).join("")}</div>` : ""}`;
}

// The SCORE/FORM/matchup grid + per-stat gauges + weekly chart — shared
// between the full player modal and the inline expand-in-place panel on
// a Start/Sit card (see startSitCardHtml/toggleSSExpand below), so both
// surfaces show the exact same real breakdown instead of two versions
// drifting apart. Scoped by `.closest(container)` in wirePlayerStatsBody
// rather than a hardcoded id, since more than one of these can be open
// at once (several expanded Start/Sit cards) — an id would collide.
function detailSectionsHtml(p, labelCls = "section-label") {
  // Every percentage-based stat gets a little breakdown bar under its
  // number — a real visual, not just a number, for every stat that has
  // a natural 0–100 scale to plot against.
  return (DETAIL_METRICS[p.position] || []).map(([label, metrics]) => {
    const tiles = metrics.map(([key, mlabel, fmt]) => {
      const raw = p[key];
      const gauge = fmt === FMT.pct && raw != null
        ? `<div class="gauge"><span style="width:${Math.max(0, Math.min(100, raw))}%"></span></div>` : "";
      // "Games" alone reads as "this many games so far" — tag it with the
      // actual season it's counting, since the underlying data source
      // (nflverse) currently tops out at a completed prior season rather
      // than the season that's actually live right now.
      const gLabel = key === "games" && state.meta?.season ? `${mlabel} (${state.meta.season})` : mlabel;
      return `<div class="metric-tile"><div class="label">${esc(gLabel)}</div><div class="value">${fmt(raw)}</div>${gauge}</div>`;
    }).join("");
    return `<div class="${labelCls}">${esc(label)}</div><div class="metric-grid">${tiles}</div>`;
  }).join("");
}

// The "Fantasy Points / Passing Yards / ..." picker above the weekly chart,
// or "" when he only has the one stat to show.
function weeklyStatSelectHtml(p) {
  const statKeys = ["fpts", ...Object.keys((p.weekly_log || [])[0] || {}).filter((k) => !["week", "opponent_team", "fpts"].includes(k))];
  if (statKeys.length < 2) return "";
  const statOptions = statKeys.map((k) => `<option value="${esc(k)}">${esc(WEEKLY_STAT_LABELS[k] || k)}</option>`).join("");
  return `<select class="weeklog-stat-select" aria-label="Stat to chart">${statOptions}</select>`;
}

function playerStatsBodyHtml(p) {
  const sections = detailSectionsHtml(p);
  const weeks = weeklyRows(p);
  const matchupLine = p.matchup_factor != null
    ? `<div class="metric-tile"><div class="label">Matchup vs ${esc(p.matchup_opponent)}</div><div class="value">${p.matchup_factor.toFixed(2)}x</div></div>` : "";

  return `
    <div class="metric-grid">
      <div class="metric-tile"><div class="label">PVS</div><div class="value" style="color:var(--accent)">${FMT.d1(p.SCORE)}</div></div>
      <div class="metric-tile"><div class="label">FORM</div><div class="value">${formCell(p.FORM)}</div></div>
      <div class="metric-tile"><div class="label">FPTS/G</div><div class="value">${FMT.d1(p.fpts_per_game)}</div></div>
      ${matchupLine}
    </div>
    ${valueStripHtml(p)}
    <div class="section-label weeklog-header">
      <span>Weekly Breakdown</span>
      ${weeklyStatSelectHtml(p)}
    </div>
    <div class="weeklog-wrap">${weeks.length ? weeklyChartHtml(weeks, "fpts") : '<span class="muted">No games logged yet.</span>'}</div>
    ${totalsHtml(p)}
    ${projectionCompareSlotHtml()}
    ${sections}
    ${ngsHtml(p)}`;
}

// --------------------------------------------------- player card (modal) ----
// The full-size player card: banner + identity, an action bar, a sticky
// section bar, then Overview / Projection / Weekly / Stats / Scouting / News.
// Every section reuses the same builders the inline Start/Sit panel uses
// (weeklyChartHtml, totalsHtml, detailSectionsHtml, ngsHtml, the projection
// and news slots) so a number never differs between the two surfaces.
const SCORING_LABELS = { "": "PPR", half_ppr: "Half PPR", standard: "Standard", te_premium: "TE Premium", league: "My League" };
const CARD_SECTIONS = [["ov", "Overview"], ["pj", "Projection"], ["st", "Stats"], ["sc", "Scouting"], ["nw", "News"]];

// matchup_factor multiplies his projection against this defense, so 1.00 is
// an average defense. Within 5% either way reads as neutral: a judgment-call
// band, not a fitted threshold.
function matchupTagHtml(f) {
  if (f >= 1.05) return '<span class="pcd-tag soft">Soft</span>';
  if (f <= 0.95) return '<span class="pcd-tag tough">Tough</span>';
  return '<span class="pcd-tag">Neutral</span>';
}

function scoreRingHtml(score) {
  const r = 19, len = 2 * Math.PI * r;
  const pct = Math.max(0, Math.min(100, score ?? 0)) / 100;
  return `<svg class="pcd-ring" viewBox="0 0 46 46" aria-hidden="true">
    <circle cx="23" cy="23" r="${r}" class="pcd-ring-bg"/>
    <circle cx="23" cy="23" r="${r}" class="pcd-ring-fg" transform="rotate(-90 23 23)"
      style="--len:${len.toFixed(1)};stroke-dasharray:${len.toFixed(1)};stroke-dashoffset:${(len * (1 - pct)).toFixed(1)}"/>
  </svg>`;
}

// Form is a percent change; the meter fills left (red) or right (green)
// from the middle, full half at 10%.
function formMeterHtml(form) {
  if (form == null) return "";
  const w = Math.min(50, (Math.abs(form) / 10) * 50);
  return `<div class="pcd-meter" aria-hidden="true"><i class="${form < 0 ? "neg" : "pos"}" style="width:${w.toFixed(1)}%"></i></div>`;
}

function agoText(iso) {
  const t = Date.parse(iso || "");
  if (!t) return "";
  const m = Math.max(0, Math.round((Date.now() - t) / 60000));
  if (m < 60) return `${m || 1} min ago`;
  if (m < 60 * 24) return `${Math.round(m / 60)} h ago`;
  return `${Math.round(m / 1440)} d ago`;
}

// Live injury report (engine/injuries.py): status, what, when he is expected
// back, ESPN's latest note, and what that designation has meant for scoring.
function injuryReportHtml(p) {
  const i = p.injury;
  if (!i) return "";
  const severe = ["Out", "IR", "PUP", "Sus"].includes(i.status);
  const what = [i.body_part, i.detail, i.side].filter(Boolean).map(esc).join(" · ");
  let back = "";
  if (i.return_date) {
    const d = new Date(`${i.return_date}T12:00:00`);
    const when = d.toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric" });
    const wk = i.return_week ? ` (Week ${esc(i.return_week)})` : "";
    const out = i.games_out > 0 ? ` · misses about ${esc(i.games_out)} more game${i.games_out === 1 ? "" : "s"}` : i.games_out === 0 ? " · no games missed" : "";
    back = `<div class="inj-row"><span>Expected back</span><b>${esc(when)}${wk}</b><small>${out.replace(/^ · /, "")} · ESPN's estimate</small></div>`;
  } else {
    back = `<div class="inj-row"><span>Expected back</span><b>No date reported</b></div>`;
  }
  const im = i.impact;
  const impact = im && im.multiplier != null ? `<div class="inj-line">${esc(injuryCutText(im.status, im.body_part, im.multiplier))}</div>` : "";
  const pc = i.play_chance;
  const chance = pc ? `<div class="inj-row"><span>Chance he plays</span><b>${Math.round(pc.p_play * 100)}%</b><small>${esc(pc.basis)}</small></div>` : "";
  const when = agoText(i.updated);
  return `<div class="inj-card${severe ? " severe" : ""}">
    <div class="inj-top"><span class="injury-flag${severe ? "" : " questionable"}">${esc(String(i.status).toUpperCase())}</span><b>Injury report</b>
      <span class="muted small">${esc(i.source)}${when ? ` · updated ${esc(when)}` : ""}</span></div>
    ${what ? `<div class="inj-row"><span>Injury</span><b>${what}</b></div>` : ""}
    ${back}
    ${chance}
    ${i.note ? `<div class="inj-note">${esc(i.note)}</div>` : ""}
    <div class="inj-line muted">${esc(i.meaning || "")}</div>${impact}
  </div>`;
}

function cardKeyTilesHtml(p) {
  const mf = p.matchup_factor;
  const matchup = mf != null
    ? `<div class="pcd-tile"><div class="l">Matchup vs ${esc(p.matchup_opponent)}</div><div class="v">${mf.toFixed(2)}x${matchupTagHtml(mf)}</div><div class="n">vs an average defense</div></div>` : "";
  return `<div class="pcd-keys">
    <div class="pcd-tile"><div class="l">PVS</div><div class="pcd-score"><div class="v" style="color:var(--accent)">${FMT.d1(p.SCORE)}</div>${scoreRingHtml(p.SCORE)}</div><div class="n">out of 100</div></div>
    <div class="pcd-tile"><div class="l">Form</div><div class="v">${formCell(p.FORM)}</div>${formMeterHtml(p.FORM)}</div>
    <div class="pcd-tile"><div class="l">FPTS/G</div><div class="v">${FMT.d1(p.fpts_per_game)}</div><div class="n">Fantasy pts per game</div></div>
    ${matchup}
  </div>`;
}

const CARD_ICONS = {
  compare: '<path d="M5 3v14M15 3v14M2 7h6M12 13h6"/>',
  startsit: '<path d="M6 5l-3 3 3 3M3 8h9M14 12l3 3-3 3M17 15H8"/>',
  trade: '<path d="M13 3l3 3-3 3M16 6H4M7 17l-3-3 3-3M4 14h12"/>',
};
const cardIcon = (k) => `<svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${CARD_ICONS[k]}</svg>`;

// Overview teaser for the scouting tab: the archetype in one line and a
// jump to the full report.
function scoutGlanceHtml(p) {
  if (!(p.ngs || []).some((n) => n.percentile != null)) return "";
  const by = Object.fromEntries(p.ngs.filter((n) => n.percentile != null).map((n) => [n.key, n.percentile]));
  const [title, line] = scoutArchetype(p, (k) => (by[k] != null ? by[k] : null));
  return `<button type="button" class="pcd-glance" data-go="sc">
    <span class="pg-l">Scouting read</span><span class="pg-t">${esc(title)}</span><span class="pg-s">${esc(line)}</span>
    <span class="pg-go">Full scouting report</span></button>`;
}

// ---- Projection tab: next game in detail, then the weeks after ----------
// Everything comes from /api/player/{id}/ros (engine/ros_projection.py):
// his role baseline, the betting-line and defense multipliers, the 10th /
// 50th / 90th percentile range, and how he has scored so far against easy
// and hard defenses. Past matchups are one season of games, so they are
// small samples and the card says so.
const PJ_TIER = { soft: "Soft", neutral: "Neutral", tough: "Tough" };

// ------------------------------------------------ this week's projection ----
// One number, its honest range, and what moved it (engine/tools.projection_explain).
function explainSlotHtml() {
  return `<div class="wp-slot"><div class="loading small">Working out this week…</div></div>`;
}

function explainRangeHtml(d) {
  const top = Math.max(d.ceiling * 1.1, d.expected * 1.5, 5);
  const at = (v) => Math.max(0, Math.min(100, (v / top) * 100));
  return `<div class="wp-range" role="img" aria-label="Floor ${FMT.d1(d.floor)}, typical ${FMT.d1(d.typical)}, expected ${FMT.d1(d.expected)}, ceiling ${FMT.d1(d.ceiling)} points">
    <i style="left:${at(d.floor)}%;width:${Math.max(at(d.ceiling) - at(d.floor), 2)}%"></i>
    <u class="typ" style="left:${at(d.typical)}%"></u><b class="exp" style="left:${at(d.expected)}%"></b>
    <span class="wp-end lo" style="left:${at(d.floor)}%">${FMT.d1(d.floor)}</span>
    <span class="wp-end hi" style="left:${at(d.ceiling)}%">${FMT.d1(d.ceiling)}</span>
  </div>`;
}

function explainHtml(d) {
  const head = `<div class="wp-head"><span class="wp-title">This week</span><span class="wp-meta">${d.week ? `WK ${esc(d.week)}` : ""}${d.opponent ? ` · ${d.position === "DEF" ? "" : "vs "}${esc(d.opponent)}` : ""}</span></div>`;
  if (d.out) {
    const why = d.out_reason === "bye" ? "is on a bye this week" : `is ${esc(d.injury_status || "out")} and will not play`;
    return `<div class="wp-card">${head}<div class="wp-out">${esc(d.name)} ${why}. He projects to 0 points.</div></div>`;
  }
  const mark = (dir) => (dir === "up" ? "▲" : dir === "down" ? "▼" : "•");
  const drivers = d.drivers.map((x) => `<li class="wp-d ${x.direction}">
      <span class="wp-mark" aria-hidden="true">${mark(x.direction)}</span>
      <div><div class="wp-dl"><b>${esc(x.label)}</b>${x.effect_pct != null && Math.abs(x.effect_pct) >= 1 ? `<span class="wp-eff">${x.effect_pct > 0 ? "+" : ""}${esc(x.effect_pct)}%</span>` : ""}</div>
      <div class="wp-dt">${esc(x.text)}</div>${x.detail ? `<div class="wp-dd">${esc(x.detail)}</div>` : ""}</div></li>`).join("");
  return `<div class="wp-card">${head}
    <div class="wp-top">
      <div class="wp-big"><span class="wp-num">${FMT.d1(d.expected)}</span><span class="wp-unit">expected points</span></div>
      <div class="wp-stats"><div><b>${FMT.d1(d.typical)}</b><small>typical week</small></div><div><b>${d.p_10plus}%</b><small>10+ pts</small></div><div><b>${d.p_20plus}%</b><small>20+ pts</small></div></div>
    </div>
    ${explainRangeHtml(d)}
    <div class="wp-legend"><span><i class="k-band"></i>Floor to ceiling (9 in 10 weeks)</span><span><i class="k-typ"></i>Typical</span><span><i class="k-exp"></i>Expected</span></div>
    <div class="wp-why">What moved it</div>
    <ul class="wp-drivers">${drivers}</ul>
    <div class="wp-trust">Weekly scoring is noisy. The range above is the honest picture; the big number is its average. Built from real NFL data and your league's scoring, nothing simulated or guessed.</div>
  </div>`;
}

async function loadExplain(p, root) {
  const slot = root.querySelector(".wp-slot");
  if (!slot) return;
  try {
    const d = await api(`/api/player/${encodeURIComponent(p.player_id)}/explain?${scoringQS().replace(/^&/, "")}`);
    if (document.body.contains(slot)) slot.outerHTML = explainHtml(d);
  } catch (e) {
    if (document.body.contains(slot)) slot.innerHTML = `<div class="muted small">Couldn't work out this week right now.</div>`;
  }
}

function projSlotHtml() {
  return `<div class="proj-slot"><div class="loading small">Building his next games…</div></div>`;
}

function pjKickoff(g) {
  const k = g.kickoff || {};
  if (!k.day) return "";
  const d = new Date(`${k.day}T12:00:00Z`);
  const day = d.toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric", timeZone: "UTC" });
  let time = "";
  if (k.time) {
    const [h, m] = k.time.split(":").map(Number);
    time = ` · ${((h + 11) % 12) + 1}:${String(m).padStart(2, "0")} ${h >= 12 ? "PM" : "AM"} ET`;
  }
  return day + time;
}

function pjTierLine(g, pos) {
  if (!g.defense_rank) return "no defense data yet";
  const n = g.defense_count || 32, r = g.defense_rank;
  if (g.tier === "soft") return `${ordinal(r)}-softest defense vs ${pos}s`;
  if (g.tier === "tough") return `${ordinal(n - r + 1)}-toughest defense vs ${pos}s`;
  return `mid-pack defense vs ${pos}s`;
}

function pjMult(v) {
  const cls = v > 1.004 ? "up" : v < 0.996 ? "dn" : "flat";
  return `<span class="pj-x ${cls}">&times;${v.toFixed(2)}</span>`;
}

function pjRange(g, top, baseline) {
  const pct = (v) => Math.max(0, Math.min(100, (v / top) * 100));
  return `<div class="pj-range"><i style="left:${pct(g.floor)}%;width:${Math.max(pct(g.ceiling) - pct(g.floor), 2)}%"></i>
    <u style="left:${pct(baseline)}%" title="His usual baseline"></u><b style="left:${pct(g.median)}%"></b></div>
    <div class="pj-nums"><span>Floor <b>${FMT.d1(g.floor)}</b></span><span>Median <b>${FMT.d1(g.median)}</b></span><span>Ceiling <b>${FMT.d1(g.ceiling)}</b></span></div>`;
}

function pjSimilar(g, pos) {
  if (!g.tier) return "";
  const word = PJ_TIER[g.tier].toLowerCase();
  if (g.similar) {
    const n = g.similar.games;
    const cur = g.similar.current ? g.similar.current.games : 0;
    return `Against ${word} defenses he has averaged <b>${FMT.d1(g.similar.avg)}</b> in ${n} game${n === 1 ? "" : "s"} (${cur} this season).`;
  }
  return `He hasn't faced a ${word} defense in the seasons on file.`;
}

function pjWaterfall(g) {
  const st = g.steps;
  const node = (label, v, cls = "") => `<div class="pj-wf-n ${cls}"><span>${label}</span><b>${FMT.d1(v)}</b></div>`;
  const arrow = (label, m) => `<div class="pj-wf-a"><span>${label}</span>${pjMult(m)}</div>`;
  const mates = st.teammates_out > 0
    ? `<div class="pj-wf-a"><span>Teammates out</span><b>+${FMT.d1(st.teammates_out)}</b></div>${node("", st.baseline + st.teammates_out, "mid")}` : "";
  return `<div class="pj-wf">${node("Baseline", st.baseline)}${mates}${arrow("Game", g.m_vegas)}${node("", st.after_environment, "mid")}${arrow("Defense", g.m_defense)}${node("", st.after_defense, "mid")}${arrow("History", g.m_h2h)}${node("Expected", st.final, "end")}</div>`;
}

function pjContingency(g) {
  const c = g.contingency;
  if (!c || (!c.self && !(c.teammates_out || []).length)) return "";
  const pct = (v) => Math.round(v * 100);
  const rows = [];
  if (c.self) {
    rows.push(`<div class="pj-ct-row"><span>If he plays <em>${pct(c.self.p_play)}%</em></span><b>${FMT.d1(c.self.proj_if_plays)}</b><small>${esc(c.self.basis)}</small></div>`);
    rows.push(`<div class="pj-ct-row"><span>If he sits <em>${100 - pct(c.self.p_play)}%</em></span><b>0.0</b><small>his work goes to teammates</small></div>`);
  }
  (c.teammates_out || []).forEach((t) => {
    const more = [t.targets > 0.1 ? `${t.targets.toFixed(1)} more targets` : "", t.carries > 0.1 ? `${t.carries.toFixed(1)} more carries` : ""].filter(Boolean).join(" and ");
    rows.push(`<div class="pj-ct-row"><span>If ${esc(t.name)} sits <em>${esc(t.status)}, ${pct(t.p_out)}% out</em></span><b>${FMT.d1(t.proj_if_out)}</b><small>vs ${FMT.d1(t.proj_if_plays)} if he plays: about ${esc(more)} from the volume teammates have absorbed in past absences</small></div>`);
  });
  return `<div class="pj-ct"><div class="pj-tk">Two ways this game goes</div>${rows.join("")}<div class="muted small">The expected number above already weights each outcome by its chance.</div></div>`;
}

function pjUsageTile(d, pos) {
  const u = d.usage;
  if (!u) return `<div class="pj-tile"><div class="pj-tk">Role lately</div><div class="muted small">Usage data isn't available yet.</div></div>`;
  const rows = [["Snap share", u.snap_pct, "%"], ["Target share", u.target_share, "%"], ["Red-zone + targets / g", u.hvt_pg, ""], ["Expected pts / g", u.xfp_pg, ""]]
    .filter(([, v]) => v && v.recent != null);
  const items = rows.map(([label, v, unit]) => {
    const diff = v.season ? (v.recent - v.season) / v.season : 0;
    const trend = Math.abs(diff) < 0.05 ? "" : diff > 0 ? `<em class="up">&#9650; up</em>` : `<em class="dn">&#9660; down</em>`;
    return `<div class="pj-use"><span>${label}</span><b>${FMT.d1(v.recent)}${unit}</b><small>season ${FMT.d1(v.season)}${unit}</small>${trend}</div>`;
  }).join("");
  return `<div class="pj-tile"><div class="pj-tk">Role · last ${esc(u.games)} games</div>${items || '<div class="muted small">No usage numbers yet.</div>'}</div>`;
}

function pjEnvTile(g) {
  if (!g.has_lines) {
    return `<div class="pj-tile"><div class="pj-tk">Game environment</div><div class="muted small">No betting line is posted for this game yet, so the game environment is neutral (&times;1.00).</div></div>`;
  }
  const spread = g.margin == null ? "—" : g.margin === 0 ? "PK" : `${g.margin > 0 ? "-" : "+"}${Math.abs(g.margin)}`;
  const notes = g.notes || [];
  const indoors = notes.some((n) => /indoors/i.test(n)) || g.roof === "dome" || g.roof === "closed";
  const wx = g.weather ? `<div class="pj-line">${esc(g.weather.label || "Weather")}${g.weather.temp != null ? ` · ${Math.round(g.weather.temp)}°F` : ""}${g.weather.wind != null ? ` · wind ${Math.round(g.weather.wind)} mph` : ""}</div>` : "";
  return `<div class="pj-tile"><div class="pj-tk">Game environment</div>
    <div class="pj-trio"><div><b>${FMT.d1(g.implied_total)}</b><span>team total</span></div><div><b>${esc(spread)}</b><span>${g.margin > 0 ? "favored" : g.margin < 0 ? "underdog" : "spread"}</span></div><div><b>${FMT.d1(g.game_total)}</b><span>game total</span></div></div>
    ${notes.filter((n) => !/^indoors$/i.test(n)).map((n) => `<div class="pj-line">${esc(n)}</div>`).join("")}${wx}${indoors && !g.weather ? `<div class="pj-line muted">Indoors, no weather impact.</div>` : ""}</div>`;
}

function pjMatchupTile(g, pos) {
  const good = (g.flags_good || []).map((t) => `<li class="up">${esc(t)}</li>`).join("");
  const bad = (g.flags_bad || []).map((t) => `<li class="dn">${esc(t)}</li>`).join("");
  return `<div class="pj-tile"><div class="pj-tk">Matchup · ${esc(g.opponent)} defense</div>
    <div class="pj-line"><b class="pj-tag ${g.tier || "neutral"}">${PJ_TIER[g.tier] || "Unknown"}</b> ${esc(pjTierLine(g, pos))} · defense &times;${g.m_defense.toFixed(2)}</div>
    ${good || bad ? `<ul class="pj-flags">${good}${bad}</ul>` : `<div class="muted small">No standout strength or weakness against ${esc(pos)}s.</div>`}</div>`;
}

function pjPastTile(d, g) {
  const by = d.past_by_tier || {}, total = Object.values(by).reduce((a, v) => a + v.games, 0);
  const earlierN = (d.earlier_games || []).length;
  const bars = ["soft", "neutral", "tough"].map((t) => {
    const x = by[t];
    const max = Math.max(1, ...Object.values(by).map((v) => v.avg));
    return `<div class="pj-pt ${t}${g.tier === t ? " now" : ""}"><span>${PJ_TIER[t]}</span><div class="pj-pt-bar"><i style="width:${x ? Math.max(4, (x.avg / max) * 100) : 0}%"></i></div><b>${x ? FMT.d1(x.avg) : "—"}</b><small>${x ? `${x.games} game${x.games === 1 ? "" : "s"}` : "no games"}</small></div>`;
  }).join("");
  const chip = (x, lbl) => `<span class="pj-gc ${x.tier || ""}" title="${esc(lbl)} vs ${esc(x.opponent)}">${esc(lbl)} ${esc(x.opponent)} <b>${FMT.d1(x.points)}</b></span>`;
  const chips = (d.past_games || []).map((x) => chip(x, `W${x.week}`)).join("");
  const older = (d.earlier_games || []).slice().reverse().map((x) => chip(x, `'${String(x.season).slice(2)} W${x.week}`)).join("");
  const prior = g.prior_meeting ? `<div class="pj-line">He already played ${esc(g.opponent)} this season: <b>${FMT.d1(g.prior_meeting.points)}</b> in Week ${esc(g.prior_meeting.week)}.</div>` : "";
  return `<div class="pj-tile wide"><div class="pj-tk">Past matchups · points by defense difficulty</div>
    <div class="pj-pts">${bars}</div>
    <div class="pj-line">${pjSimilar(g, d.position)}${total < 8 ? ` <span class="muted">Small sample: ${total} game${total === 1 ? "" : "s"}.</span>` : ` <span class="muted">${total} games, ${earlierN} from earlier seasons.</span>`}</div>
    ${prior}<div class="pj-gcs">${chips}</div>
    ${older ? `<details class="pj-more"><summary>Earlier seasons (${earlierN} games)</summary><div class="pj-gcs">${older}</div></details>` : ""}</div>`;
}

function pjHistoryTile(d, g) {
  const v = g.vs_opponent, m = g.m_h2h == null ? 1 : g.m_h2h, opp = esc(g.opponent);
  if (!v) {
    return `<div class="pj-tile"><div class="pj-tk">History vs ${opp}</div><div class="pj-line">${pjMult(1)} no earlier games against them</div><div class="muted small">${esc(d.h2h_note || "")}</div></div>`;
  }
  const verdict = v.games < 2 ? "one meeting is too little to adjust"
    : m > 1.004 ? "he has beaten his usual numbers against them" : m < 0.996 ? "he has fallen short of his usual numbers against them" : "about his usual numbers";
  return `<div class="pj-tile"><div class="pj-tk">History vs ${opp}</div>
    <div class="pj-line">${pjMult(m)} ${verdict}</div>
    <div class="pj-line"><b>${esc(v.games)}</b> game${v.games === 1 ? "" : "s"}: avg <b>${FMT.d1(v.avg)}</b> (best ${FMT.d1(v.best)}, worst ${FMT.d1(v.worst)}). Last: <b>${FMT.d1(v.last.points)}</b>, ${esc(v.last.season)} Week ${esc(v.last.week)}.</div>
    <div class="muted small">${esc(d.h2h_note || "")}</div></div>`;
}

function pjHistoryNote(d) {
  const h = d.history;
  if (!h) return "";
  if (!h.seasons || !h.seasons.length) return `<div class="pj-hnote">No earlier seasons on file, so this projection comes from this season and the position average.</div>`;
  const pct = h.weight != null ? Math.round(h.weight * 100) : null;
  return `<div class="pj-hnote">${pct != null ? `About <b>${pct}%</b> of this baseline comes from` : "Built with"} his last ${esc(h.seasons.length)} season${h.seasons.length === 1 ? "" : "s"} (${FMT.d1(h.career_ppg)} PPG over ${esc(h.career_games)} games); the rest is this season. Newest seasons count most.</div>`;
}

function pjHeroHtml(d, p, top) {
  const g = d.games[0];
  const home = g.home === false ? "AWAY" : "HOME";
  const when = [pjKickoff(g), g.roof === "dome" || g.roof === "closed" ? "Indoors" : ""].filter(Boolean).join(" · ");
  return `<div class="pj-hero">
    <div class="pj-hero-top">
      <div><div class="pj-k">Next game · Week ${esc(g.week)}</div>
        <div class="pj-opp">${g.home === false ? "@" : "vs"} ${esc(g.opponent)}<span class="pj-loc">${home}</span></div>
        <div class="pj-when">${esc(when)}</div></div>
      <div class="pj-tier ${g.tier || "neutral"}"><b>${PJ_TIER[g.tier] || "Unknown"} matchup</b><span>${esc(pjTierLine(g, p.position))}</span></div>
    </div>
    <div class="pj-med"><span class="pj-medk">Median outcome</span><b>${FMT.d1(g.median)}</b><span class="pj-medk">pts</span></div>
    ${pjRange(g, top, d.baseline)}
    <div class="pj-legend"><span><i class="g"></i>10th to 90th percentile</span><span><i class="b"></i>median</span><span><i class="u"></i>usual baseline ${FMT.d1(d.baseline)}</span></div>
    ${pjHistoryNote(d)}
    ${pjWaterfall(g)}
  </div>
  <div class="pj-grid">${pjUsageTile(d, p.position)}${pjEnvTile(g)}${pjMatchupTile(g, p.position)}${pjHistoryTile(d, g)}${pjPastTile(d, g)}</div>`;
}

function pjTimelineHtml(d) {
  const cells = d.games.map((g, i) => `<div class="pj-tl-c ${g.tier || "neutral"}${i === 0 ? " now" : ""}" title="Week ${esc(g.week)} ${g.home === false ? "@" : "vs"} ${esc(g.opponent)}: ${esc(PJ_TIER[g.tier] || "Unknown")} matchup, median ${FMT.d1(g.median)}">
    <span class="w">W${esc(g.week)}</span><span class="o">${g.home === false ? "@" : ""}${esc(g.opponent)}</span><span class="m">${FMT.d1(g.median)}</span></div>`).join("");
  return `<div class="pj-tl-wrap"><div class="pj-tl">${cells}</div></div>
    <div class="pj-tl-key"><span class="soft">Soft</span><span class="neutral">Neutral</span><span class="tough">Tough</span><span class="muted">Number = median points</span></div>`;
}

function pjFollowCardHtml(g, d, p, top) {
  const env = g.has_lines
    ? `<span class="pj-chip">${g.margin > 0 ? "Favored by " + g.margin : g.margin < 0 ? "Underdog by " + Math.abs(g.margin) : "Pick'em"}</span><span class="pj-chip">Team total ${FMT.d1(g.implied_total)}</span>`
    : `<span class="pj-chip dim">No betting line yet</span>`;
  const flag = (g.flags_bad && g.flags_bad[0]) ? `<div class="pj-line dn">${esc(g.flags_bad[0])}</div>` : (g.flags_good && g.flags_good[0]) ? `<div class="pj-line up">${esc(g.flags_good[0])}</div>` : "";
  return `<div class="pj-card">
    <div class="pj-card-h"><span class="pj-wk">Wk ${esc(g.week)}</span><span class="pj-copp">${g.home === false ? "@" : "vs"} ${esc(g.opponent)}</span><b class="pj-tag ${g.tier || "neutral"}">${PJ_TIER[g.tier] || "Unknown"}</b><span class="pj-cmed">${FMT.d1(g.median)}<small>median</small></span></div>
    ${pjRange(g, top, d.baseline)}
    <div class="pj-chips">${env}<span class="pj-chip">${esc(pjTierLine(g, p.position))}</span></div>
    <div class="pj-line">${pjSimilar(g, p.position)}</div>${flag}
    <div class="pj-mults">Game ${pjMult(g.m_vegas)} Defense ${pjMult(g.m_defense)} History ${pjMult(g.m_h2h)}</div></div>`;
}

// What this game says about him against his own usual, not against your other players.
function pjAdvice(first, ratio) {
  if (first.out) return `Listed ${esc(first.out)}: he will not play this game, so do not start him.`;
  if (ratio >= 1.05) return "Good spot: this game projects above his usual.";
  if (ratio <= 0.85) return "Tough spot: this game projects below his usual.";
  return "A normal week: nothing here says move him up or down.";
}

function projPageHtml(d, p) {
  if (!d.games || !d.games.length) {
    return `<div class="ros-empty">${p.bye_week != null ? "No games left on his schedule." : "No upcoming games found."}</div>`;
  }
  const top = Math.max(...d.games.map((g) => g.ceiling)) * 1.06 || 1;
  const first = d.games[0], follow = d.games.slice(1, 4);
  const ratio = d.baseline ? first.proj / d.baseline : 1;
  const advice = pjAdvice(first, ratio);
  const smash = d.games.find((g) => g.week === d.smash_week), trap = d.games.find((g) => g.week === d.trap_week);
  const spot = (g) => `Wk ${esc(g.week)} ${g.home === false ? "@" : "vs"} ${esc(g.opponent)}`;
  const take = d.games.length > 1 && smash && trap && smash.week !== trap.week
    ? `<div class="pj-take"><div><span class="k pos">Smash spot</span> ${spot(smash)} · ${FMT.d1(smash.proj)} expected, ${FMT.d1(smash.ceiling)} ceiling</div>
       <div><span class="k neg">Trap spot</span> ${spot(trap)} · ${FMT.d1(trap.proj)} expected, ${FMT.d1(trap.floor)} floor</div></div>` : "";
  const baseNote = d.baseline_xfp != null
    ? `Baseline ${FMT.d1(d.baseline)} pts/game: a model fitted on past seasons that weighs his season average, last 4 games, opportunity (targets and carries) and last year's average, so a fluky touchdown game can't set the number.`
    : `Baseline ${FMT.d1(d.baseline)} pts/game: a model fitted on past seasons that weighs his season average, last 4 games and last year's average. ${p.position === "QB" ? "Passers have no expected-points volume data here." : "He has no expected-points history yet."}`;
  return `<div class="pj-lead"><div><div class="pj-k">Next ${Math.min(4, d.games.length)} game${d.games.length === 1 ? "" : "s"}</div><div class="pj-big">${FMT.d1(d.games.slice(0, 4).reduce((a, g) => a + g.proj, 0))}<small>expected pts</small></div></div><div class="pj-adv">${advice}</div></div>
    <div class="pj-base">${baseNote}</div>
    ${pjContingency(first)}
    ${pjHeroHtml(d, p, top)}
    ${d.games.length > 1 ? `<div class="pcd-sub">The weeks after: matchup difficulty</div>${pjTimelineHtml(d)}
      <div class="pj-follow">${follow.map((g) => pjFollowCardHtml(g, d, p, top)).join("")}</div>${take}` : ""}
    <details class="pj-all"><summary>All ${d.games.length} remaining games</summary>${rosHtml(d)}</details>
    <div class="pj-foot">Built as role baseline &times; betting line (capped &plusmn;10%) &times; opponent defense (capped &plusmn;20%). The weights are judgment calls, not fitted to data. Past matchups are one season, so treat them as context, not a forecast.</div>`;
}

async function loadProjPage(p, root) {
  const slot = root.querySelector(".proj-slot");
  if (!slot) return;
  try {
    const d = await api(`/api/player/${encodeURIComponent(p.player_id)}/ros?${scoringQS().replace(/^&/, "")}`);
    if (!document.body.contains(slot)) return;
    slot.outerHTML = projPageHtml(d, p);
  } catch (e) {
    if (document.body.contains(slot)) slot.innerHTML = `<div class="muted small">Couldn't build his next games right now.</div>`;
  }
}

let lastCardTab = "ov"; // stays on the same tab when you open the next player

// Game-by-game list for the Weekly tab, newest first, from the same rows
// the bar chart uses.
function gameLogHtml(p) {
  const n = (v) => (v == null ? 0 : Math.round(v));
  const line = (w) => {
    if (p.position === "QB") return `${n(w.completions)}/${n(w.attempts)}, ${n(w.passing_yards)} yds, ${n(w.passing_tds)} TD`;
    if (p.position === "RB") return `${n(w.carries)} car, ${n(w.rushing_yards)} yds, ${n(w.rushing_tds)} TD · ${n(w.receptions)} rec, ${n(w.receiving_yards)} yds`;
    return `${n(w.receptions)}/${n(w.targets)} rec, ${n(w.receiving_yards)} yds, ${n(w.receiving_tds)} TD`;
  };
  const rows = weeklyRows(p).filter((w) => w.status === "played" || w.status === "dnp" || w.status === "bye" || (!w.status && w.fpts != null)).slice().reverse();
  if (!rows.length) return "";
  const items = rows.map((w) => {
    const opp = w.opponent || w.opponent_team;
    if (w.status === "bye") return `<div class="gl-row off"><span class="gl-wk">W${esc(w.week)}</span><span class="gl-opp">Bye week</span><span class="gl-line"></span><span class="gl-pts">&mdash;</span></div>`;
    if (w.status === "dnp") return `<div class="gl-row off"><span class="gl-wk">W${esc(w.week)}</span><span class="gl-opp">${w.home === false ? "@" : "vs"} ${esc(opp)}</span><span class="gl-line">Did not play</span><span class="gl-pts">&mdash;</span></div>`;
    return `<div class="gl-row"><span class="gl-wk">W${esc(w.week)}</span><span class="gl-opp">${w.home === false ? "@" : "vs"} ${esc(opp)}</span><span class="gl-line">${line(w)}</span><span class="gl-pts">${FMT.d1(w.fpts)}</span></div>`;
  }).join("");
  return `<div class="pcd-sub">Game log</div><div class="gl-list">${items}</div>`;
}

// The signature delta: average points per game against his pre-game
// projection, big, next to the streak chip.
function deltaCalloutHtml(p) {
  const rows = (p.weekly_status || []).filter((w) => w.status === "played" && w.fpts != null && w.proj && !w.proj.out && w.proj.fpts != null);
  if (rows.length < 2) return "";
  const per = rows.reduce((a, w) => a + (w.fpts - w.proj.fpts), 0) / rows.length;
  const beat = rows.filter((w) => w.fpts >= w.proj.fpts).length;
  return `<div class="pcd-delta ${per >= 0 ? "up" : "dn"}" title="Average points per game vs. the pre-game projection, rescored for your league"><b>${per >= 0 ? "+" : ""}${per.toFixed(1)}</b><span>PPG vs projected</span><small>Beat it ${beat} of ${rows.length}</small></div>`;
}

function playerCardHtml(p) {
  const next = p.next_opponent ? `<span>Next ${p.next_is_away ? "@" : "vs"} ${esc(p.next_opponent)}, Wk ${esc(p.next_week)}</span>` : "";
  const bye = p.bye_week != null ? `<span class="pcd-bye">Bye Wk ${esc(p.bye_week)}</span>` : "";
  const ngs = scoutingSlidersHtml(p);
  return `
    <div class="pcd-hd"><button class="modal-close" aria-label="Close">✕</button></div>
    <div class="pcd-id">
      <div class="pcd-av"><img ${headshotAttrs(p)} alt=""></div>
      <div class="pcd-who">
        <h2>${playerNameHtml(p)}</h2>
        <div class="pcd-meta"><span class="pcd-pos" data-pos="${esc(p.position)}">${esc(p.position)}</span>${next}${bye}${beatProjChipHtml(p)}</div>
      </div>
      ${deltaCalloutHtml(p)}
    </div>
    ${window.SSCompare ? SSCompare.notesHtml(p) : ""}
    <div class="pcd-acts">
      <button type="button" class="pcd-btn pri" data-act="compare">${cardIcon("compare")}Compare</button>
      <button type="button" class="pcd-btn" data-act="startsit">${cardIcon("startsit")}Start / Sit</button>
      <button type="button" class="pcd-btn" data-act="trade" hidden>${cardIcon("trade")}Shop in trades</button>
      <button type="button" class="pcd-btn" data-act="findtrade" hidden>${cardIcon("trade")}Find a trade</button>
      <div class="pcd-scoring">Scoring <span>${esc(SCORING_LABELS[state.scoring] || "PPR")}</span></div>
    </div>
    <nav class="pcd-nav" role="tablist" aria-label="Player sections">${CARD_SECTIONS.map(([k, l]) => `<button type="button" role="tab" id="pcd-tab-${k}" data-go="${k}" aria-controls="pcd-pane-${k}" aria-selected="false" tabindex="-1">${l}</button>`).join("")}</nav>
    <div class="pcd-body">
      <section data-sec="ov" id="pcd-pane-ov" role="tabpanel" aria-labelledby="pcd-tab-ov" hidden>
        ${injuryReportHtml(p)}
        ${cardKeyTilesHtml(p)}
        <div class="pcd-lbl pcd-wkhd"><span>Weekly Breakdown</span>${weeklyStatSelectHtml(p)}</div>
        <div class="weeklog-wrap">${weeklyRows(p).length ? weeklyChartHtml(weeklyRows(p), "fpts") : '<span class="muted">No games logged yet.</span>'}</div>
        ${gameLogHtml(p)}
        ${fantasyRangeHtml(p)}
        ${careerHtml(p)}
        ${scoutGlanceHtml(p)}
      </section>
      <section data-sec="pj" id="pcd-pane-pj" role="tabpanel" aria-labelledby="pcd-tab-pj" hidden>${explainSlotHtml()}${projSlotHtml()}<div class="pcd-sub">What the experts say for next game</div>${projectionCompareSlotHtml()}</section>
      <section data-sec="st" id="pcd-pane-st" role="tabpanel" aria-labelledby="pcd-tab-st" hidden>
        <div class="pcd-lbl"><span>Season Stats</span></div>
        ${totalsHtml(p, true)}
        ${detailSectionsHtml(p, "pcd-sub")}
      </section>
      <section data-sec="sc" id="pcd-pane-sc" role="tabpanel" aria-labelledby="pcd-tab-sc" hidden>${ngs || '<div class="pcd-lbl"><span>Scouting Report</span></div><div class="muted small">No Next Gen Stats for this player yet.</div>'}</section>
      <section data-sec="nw" id="pcd-pane-nw" role="tabpanel" aria-labelledby="pcd-tab-nw" hidden>
        <div class="pcd-lbl"><span>Latest News</span></div>
        <div id="player-news-slot" class="player-news-slot"><div class="loading small">Checking for news…</div></div>
      </section>
    </div>`;
}

// Everything the card does after it is on screen: the action bar, the
// section bar (click to jump, scroll to highlight), and the shared stat
// picker + projection loader.
function wirePlayerCard(root, p) {
  const card = root.querySelector(".modal");
  const pid = p.player_id;

  card.querySelector('[data-act="compare"]').addEventListener("click", () => {
    if (!state.compareSelected.has(pid)) {
      if (state.compareSelected.size >= CMP_MAX) { showToast(`Compare holds up to ${CMP_MAX} players. Remove one on the Big Board first.`); return; }
      toggleCompare(p);
    }
    if (state.compareSelected.size >= 2) { openCompareModal(); return; }
    closeModal();
    switchTab("board");
    showToast(`${p.player_display_name} added. Pick one more player to compare.`);
  });

  card.querySelector('[data-act="startsit"]').addEventListener("click", () => {
    if (!state.user || !activeTeam()) { showToast("Connect your team in Settings to use Start / Sit."); return; }
    if (!state.startsit.some((x) => x.player_id === pid)) {
      if (state.startsit.length >= 4) { showToast("Start / Sit holds up to 4 players. Remove one first."); return; }
      state.startsit.push({ player_id: pid, player_display_name: p.player_display_name, position: p.position,
        recent_team: p.recent_team, headshot_url: p.headshot_url, injury_status: p.injury_status, opp: "" });
    }
    state.requestedPosition = p.position;
    closeModal();
    switchTab("startsit");
  });

  // Trade shopping works from the user's own roster, so the button only
  // appears for a player they actually have.
  const tradeBtn = card.querySelector('[data-act="trade"]');
  if (state.user && activeTeam()) {
    ensureMyRoster().then((roster) => {
      if (roster.some((x) => x.player_id === pid)) tradeBtn.hidden = false;
    }).catch(() => {});
  }
  // "Find a trade" is for a player you do not have: the trade finder builds realistic offers to land him.
  const findBtn = card.querySelector('[data-act="findtrade"]');
  if (state.user && activeTeam() && POSITIONS.includes(p.position)) {
    ensureMyRoster().then((roster) => { findBtn.hidden = roster.some((x) => x.player_id === pid); }).catch(() => {});
  }
  findBtn.addEventListener("click", () => {
    state.shopSelected.clear();
    state.tradeWant = { player_id: pid, name: p.player_display_name };
    closeModal();
    switchTab("trade");
  });
  tradeBtn.addEventListener("click", () => {
    state.tradeWant = null;
    state.shopSelected = new Set([pid]);
    closeModal();
    switchTab("trade");
    showToast(`${p.player_display_name} selected. Hit "Find trades for selected".`);
  });

  // Real tabs: one pane at a time, header stays put, the pane scrolls.
  const nav = card.querySelector(".pcd-nav");
  const body = card.querySelector(".pcd-body");
  const btns = [...nav.querySelectorAll("[data-go]")];
  const panes = [...card.querySelectorAll("[data-sec]")];
  const showTab = (key, focus) => {
    if (!panes.some((s) => s.dataset.sec === key)) key = "ov";
    lastCardTab = key;
    btns.forEach((b) => {
      const on = b.dataset.go === key;
      b.classList.toggle("on", on);
      b.setAttribute("aria-selected", on ? "true" : "false");
      b.tabIndex = on ? 0 : -1;
      if (on) { nav.scrollTo({ left: Math.max(0, b.offsetLeft - 18), behavior: "smooth" }); if (focus) b.focus(); }
    });
    panes.forEach((s) => { s.hidden = s.dataset.sec !== key; });
    body.scrollTop = 0;
    if (key === "ov") showNewestWeeks(card);
  };
  // Any element with data-go (the nav and the Overview teaser) switches tabs.
  card.addEventListener("click", (e) => {
    const go = e.target.closest("[data-go]");
    if (go && card.contains(go)) showTab(go.dataset.go);
  });
  nav.addEventListener("keydown", (e) => {
    const i = btns.findIndex((b) => b.classList.contains("on"));
    const step = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
    if (step) { e.preventDefault(); showTab(btns[(i + step + btns.length) % btns.length].dataset.go, true); }
    else if (e.key === "Home") { e.preventDefault(); showTab(btns[0].dataset.go, true); }
    else if (e.key === "End") { e.preventDefault(); showTab(btns[btns.length - 1].dataset.go, true); }
  });
  showTab(lastCardTab);

  loadExplain(p, card);
  loadProjPage(p, card);
  wirePlayerStatsBody(root, p);
}

// A full season is wider than a phone and the chart scrolls sideways: start at the newest weeks, not at week 1.
function showNewestWeeks(container) {
  requestAnimationFrame(() => { const c = container.querySelector(".weeklog"); if (c) c.scrollLeft = c.scrollWidth; });
}

// Wires the stat-picker inside whatever container just received
// playerStatsBodyHtml() — `container` is the modal root for the full
// modal, or one card's own expand panel for the inline case.
function wirePlayerStatsBody(container, p) {
  const weeks = weeklyRows(p);
  showNewestWeeks(container);
  container.querySelector(".weeklog-stat-select")?.addEventListener("change", (e) => {
    container.querySelector(".weeklog-wrap").innerHTML = weeklyChartHtml(weeks, e.target.value);
    showNewestWeeks(container);
  });
  loadProjectionCompare(p.player_id, p.matchup_opponent, container);
  loadRosProjection(p.player_id, container);
}

// ------------------------------------------- projection breakdown ----
// Real published FantasyPros consensus next to our own PROJ (see
// engine/external_projections.py for sourcing/matching). Fetched
// separately from the rest of playerStatsBodyHtml — same reasoning as
// loadPlayerNews below: an external call never blocks opening the modal
// — and shared by both the full player modal and a Start/Sit card's
// inline expand, since both render through playerStatsBodyHtml.
//
// The reveal — bars growing in width, staggered, then the delta badge
// popping in on the same spring curve already used for the app's button
// press (CUSTOM_SPRING bounce 0.45, pulled via Figma's get_motion_context
// from the same design file as everything else's motion, not hand-tuned)
// — was designed and keyframed in that Figma file before being ported
// to CSS below (see .pc-fill/.pc-badge.pc-in in style.css).
// ------------------------------------------- rest of season ----
// Game-by-game projection from engine/ros_projection.py: role baseline
// (trailing xFP) x Vegas x defense. Fetched separately, like the compare.
function rosSlotHtml() {
  return `<div class="ros-slot"><div class="loading small">Projecting the rest of the season…</div></div>`;
}

function rosHtml(d) {
  if (!d.games.length) return `<div class="pc-card pc-empty"><div class="muted small">No games left to project.</div></div>`;
  const mult = (v) => (Math.abs(v - 1) < 0.005 ? `<span class="muted">1.00</span>` : `<span class="${v > 1 ? "ros-up" : "ros-dn"}">${v.toFixed(2)}</span>`);
  const rows = d.games.map((g) => {
    const tag = g.week === d.smash_week && d.n_games > 1 ? '<span class="ros-tag up">Smash</span>' : g.week === d.trap_week && d.n_games > 1 ? '<span class="ros-tag dn">Trap</span>' : "";
    const line = g.has_lines ? `${g.margin > 0 ? "-" : "+"}${Math.abs(g.margin)} / ${g.implied_total} ITT` : "no line yet";
    return `<tr title="${esc((g.notes || []).join(" · "))}">
      <td>Wk ${esc(g.week)}</td><td>${g.home === false ? "@" : "vs"} ${esc(g.opponent)} ${tag}</td>
      <td class="ros-line">${esc(line)}</td><td>${g.grade ? `<b class="scs-grade" style="--h:${scoutHue(g.grade === "A" ? 95 : g.grade === "B" ? 75 : g.grade === "C" ? 50 : g.grade === "D" ? 30 : 10)}">${g.grade}</b>` : "—"}</td>
      <td>${mult(g.m_vegas)}</td><td>${mult(g.m_defense)}</td>
      <td>${FMT.d1(g.floor)}</td><td><b>${FMT.d1(g.proj)}</b></td><td>${FMT.d1(g.ceiling)}</td></tr>`;
  }).join("");
  return `<div class="pc-card ros-card">
    <div class="section-label pc-header"><span>Rest of Season</span><span class="pc-wk">${esc(d.n_games)} GAMES · ${FMT.d1(d.total)} PTS</span></div>
    <div class="muted small">Role baseline ${FMT.d1(d.baseline)} per game${d.baseline_xfp != null ? ` (his last 4 games' touches are worth ${FMT.d1(d.baseline_xfp)} expected)` : ""}, then scaled by the game environment and the opponent. Floor and ceiling are the 10th and 90th percentile.</div>
    <div class="ros-scroll"><table class="ros-table"><thead><tr><th>Wk</th><th>Opp</th><th>Spread / ITT</th><th>Matchup</th><th>Vegas ×</th><th>Defense ×</th><th>Floor</th><th>Proj</th><th>Ceiling</th></tr></thead><tbody>${rows}</tbody></table></div>
    <div class="muted small pc-source-note">Head-to-head history isn't used: it only counts if the same coordinator and coverage scheme are back, and no data here says so. Games a few weeks out often have no betting line yet, so they get no Vegas adjustment. The weights are judgment calls, not fitted to data.</div>
  </div>`;
}

async function loadRosProjection(playerId, container) {
  const slot = container.querySelector(".ros-slot");
  if (!slot || !playerId) return;
  try {
    const d = await api(`/api/player/${encodeURIComponent(playerId)}/ros?${scoringQS().replace(/^&/, "")}`);
    if (document.body.contains(slot)) slot.outerHTML = rosHtml(d);
  } catch (e) {
    if (document.body.contains(slot)) slot.outerHTML = `<div class="pc-card pc-empty"><div class="muted small">Couldn't project the rest of the season right now.</div></div>`;
  }
}

function projectionCompareSlotHtml() {
  return `<div class="pc-slot"><div class="loading small">Checking real consensus…</div></div>`;
}

function projectionCompareHtml(ourProj, consensus, week, blend) {
  const wkTag = week ? `<span class="pc-wk">WK ${esc(week)}</span>` : "";
  if (!consensus.configured) {
    return `<div class="pc-card pc-empty">
      <div class="section-label pc-header"><span>Projection Breakdown</span></div>
      <div class="muted small">Consensus comparison isn't connected yet.</div>
    </div>`;
  }
  if (ourProj == null || consensus.proj == null) {
    return `<div class="pc-card pc-empty">
      <div class="section-label pc-header"><span>Projection Breakdown</span>${wkTag}</div>
      <div class="muted small">No real ${esc(consensus.source)} number for this player${week ? " this week" : ""} yet.</div>
    </div>`;
  }

  const max = Math.max(ourProj, consensus.proj, 0.1);
  const ourPct = Math.max(2, Math.round((ourProj / max) * 100));
  const theirPct = Math.max(2, Math.round((consensus.proj / max) * 100));
  const delta = ourProj - consensus.proj;
  const even = Math.abs(delta) < 0.05;
  const ahead = delta > 0;

  return `<div class="pc-card">
    <div class="section-label pc-header"><span>Projection Breakdown</span>${wkTag}</div>
    <div class="pc-row">
      <div class="pc-row-label"><span>Lineup Lab</span><span class="pc-val pc-val-ours">${FMT.d1(ourProj)}</span></div>
      <div class="pc-track"><span class="pc-fill pc-fill-ours" data-pct="${ourPct}"></span></div>
    </div>
    <div class="pc-row">
      <div class="pc-row-label"><span>${esc(consensus.source)}</span><span class="pc-val pc-val-theirs">${FMT.d1(consensus.proj)}</span></div>
      <div class="pc-track"><span class="pc-fill pc-fill-theirs" data-pct="${theirPct}"></span></div>
    </div>
    <div class="pc-badge ${even ? "pc-even" : ahead ? "pc-up" : "pc-down"}">${even ? "EVEN WITH CONSENSUS" : `${ahead ? "▲" : "▼"} ${Math.abs(delta).toFixed(1)} PTS ${ahead ? "AHEAD OF" : "BEHIND"} CONSENSUS`}</div>
    ${blend && blend.blended != null ? `<div class="pc-blend small" title="Judgment-call weights, not fitted to data: our model keeps more weight early in the week, the experts more as kickoff nears">Blended ${FMT.d1(blend.blended)} pts · ${Math.round(blend.alpha * 100)}% Lineup Lab / ${Math.round((1 - blend.alpha) * 100)}% experts</div>` : ""}
    <div class="muted small pc-source-note">${esc(consensus.detail)}</div>
  </div>`;
}

async function loadProjectionCompare(playerId, opp, container) {
  const slot = container.querySelector(".pc-slot");
  if (!slot || !playerId) return;
  try {
    const oppQS = opp ? `&opp=${opp}` : "";
    const data = await api(`/api/player/${playerId}/projection-compare?${(scoringQS() + oppQS).replace(/^&/, "")}`);
    if (!document.body.contains(slot)) return; // modal closed/replaced before this resolved
    slot.outerHTML = projectionCompareHtml(data.our_proj, data.consensus, data.consensus?.week, data.blend);
    // Trigger the entrance transitions one frame after insert (same
    // technique as the Trade Analyzer's need-bar-fill: render at the
    // 0-state first so the browser registers it, then flip to the real
    // state so the width/opacity/scale transitions actually animate
    // instead of snapping straight to their end value).
    requestAnimationFrame(() => {
      container.querySelectorAll(".pc-fill[data-pct]").forEach((el) => { el.style.width = el.dataset.pct + "%"; });
      container.querySelector(".pc-badge")?.classList.add("pc-in");
    });
  } catch (e) {
    if (document.body.contains(slot)) {
      slot.outerHTML = `<div class="pc-card pc-empty"><div class="muted small">Couldn't load the projection comparison right now.</div></div>`;
    }
  }
}

function playerNewsCardHtml(it) {
  const img = it.image
    ? `<img class="pn-thumb" src="${proxyImg(it.image)}" alt="" loading="lazy" decoding="async" data-fb-remove="1" data-news-thumb="1">`
    : "";
  return `<a class="pn-card" href="${safeUrl(it.link)}" target="_blank" rel="noopener noreferrer">
    ${img}
    <div class="pn-body">
      <div class="pn-title">${esc(it.title)}</div>
      <div class="pn-meta">${esc(it.source)}${(it.ts || it.published) ? " · " + esc(timeAgo(it.ts, it.published)) : ""}</div>
    </div>
  </a>`;
}

async function loadPlayerNews(playerId, root) {
  const slot = root.querySelector("#player-news-slot");
  if (!slot) return;  // modal was closed/replaced before this resolved
  try {
    const data = await api(`/api/player/${playerId}/news`);
    // root may have been re-rendered (modal closed, another player opened)
    // by the time this async call resolves — re-check before touching the DOM.
    const liveSlot = document.getElementById("player-news-slot");
    if (!liveSlot || !document.body.contains(liveSlot)) return;

    const summaryHtml = data.ai_summary
      ? `<div class="pn-ai-summary"><div class="pn-ai-label">AI SUMMARY</div><p>${esc(data.ai_summary)}</p></div>`
      : "";
    if (!data.items || !data.items.length) {
      liveSlot.innerHTML = summaryHtml || `<div class="muted small">No current news found for this player.</div>`;
      return;
    }
    liveSlot.innerHTML = summaryHtml + `<div class="pn-cards">${data.items.map(playerNewsCardHtml).join("")}</div>`;
  } catch (e) {
    const liveSlot = document.getElementById("player-news-slot");
    if (liveSlot) liveSlot.innerHTML = `<div class="muted small">Couldn't load news right now.</div>`;
  }
}

// ------------------------------------------------------- player picker ----
function initPicker(containerId, onAdd) {
  const container = $(containerId);
  container.innerHTML = `<input type="text" aria-label="Search players to add" placeholder="Search players to add…" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false"><div class="picker-results" style="display:none"></div>`;
  const input = container.querySelector("input");
  const results = container.querySelector(".picker-results");
  let debounce;

  input.addEventListener("input", () => {
    clearTimeout(debounce);
    const q = input.value.trim();
    if (q.length < 2) { results.style.display = "none"; return; }
    debounce = setTimeout(async () => {
      const data = await api(`/api/search?q=${encodeURIComponent(q)}`);
      results.innerHTML = "";
      if (!data.results.length) {
        results.innerHTML = `<div class="picker-result muted">No players found</div>`;
      }
      data.results.forEach((p) => {
        const row = el("div", "picker-result");
        row.innerHTML = `<img ${headshotAttrs(p)} alt="">
          <span>${playerNameHtml(p)}<span class="muted">${esc(p.position)}</span></span>`;
        row.addEventListener("click", () => {
          onAdd(p);
          input.value = "";
          results.style.display = "none";
        });
        results.appendChild(row);
      });
      results.style.display = "";
    }, 200);
  });

  document.addEventListener("click", (e) => {
    if (!container.contains(e.target)) results.style.display = "none";
  });
}

// ------------------------------------------------------------ start/sit ----
// The first player picked lands in the left slot, the second in the right
// one (a real vs-style layout, not just a row of small pills) — later
// picks (3rd/4th, still supported) simply continue filling slots left to
// right in the order they were clicked.
// The players picked for a comparison, as removable pills, plus the one line that says what to do next.
const COMPARE_LOCKED_MSG = "Every game on your roster is final or locked this week. Compare opens again when next week's games are set.";
function renderStartSitChips(run) {
  compareVersion++;
  const results = $("#startsit-results");
  const row = $("#ss-picked");
  const help = $("#ss-pick-help");
  const sel = state.startsit;
  row.innerHTML = sel.map((p) => `<span class="ss-pk" data-pid="${esc(p.player_id)}"><span>${esc(p.player_display_name)}${teamTagHtml(p.recent_team)}</span><button type="button" aria-label="Remove ${esc(p.player_display_name)}">✕</button></span>`).join("") +
    (sel.length ? `<button type="button" class="sst-btn" id="ss-clear">Clear</button>` : "");
  row.querySelectorAll(".ss-pk button").forEach((b) => b.addEventListener("click", () => {
    const pid = b.closest(".ss-pk").dataset.pid;
    state.startsit = state.startsit.filter((x) => x.player_id !== pid);
    renderStartSitChips(true);
  }));
  const clear = $("#ss-clear");
  if (clear) clear.addEventListener("click", () => { state.startsit = []; renderStartSitChips(); });
  help.classList.remove("warn");
  const {options} = comparisonChoices(state.shopRoster || [], state.comparisonSlots || []);
  help.textContent = !options.length ? ((state.shopRoster || []).length ? COMPARE_LOCKED_MSG : "")      // no pair to pick: no "Step 1"
    : !sel.length ? "Step 1: tap the first player."
    : sel.length === 1 ? `Step 2: tap who ${sel[0].player_display_name} is up against. Players who can't fill the same spot are dimmed.`
    : `Comparing ${sel.length} players. Tap another to add (up to 4), or tap a name to remove it.`;
  $("#startsit-roster-picker").querySelectorAll(".shop-chip").forEach((b) => {
    const p = (state.shopRoster || []).find((x) => x.player_id === b.dataset.pid);
    const picked = sel.some((x) => x.player_id === b.dataset.pid);
    const fits = picked || !sel.length || options.some((g) => g.includes(p.position) && sel.every((x) => g.includes(x.position)));
    b.classList.toggle("selected", picked);
    b.classList.toggle("cant", !fits || (!picked && sel.length >= 4));
    b.setAttribute("aria-pressed", String(picked));
    b.setAttribute("aria-disabled", String(!fits || (!picked && sel.length >= 4)));
  });
  if (sel.length < 2) results.innerHTML = "";
  else if (run) runStartSit(true);
}

// Real numbers turned into a sentence — no external AI call, just the same
// SCORE/FORM/matchup data the cards already show, read out as a rationale.
function formTrendPhrase(form) {
  if (form == null) return null;
  if (form >= 15) return "a sharp upward trend over its last several games";
  if (form >= 5) return "an upward trend over its last several games";
  if (form <= -15) return null; // cooling off sharply isn't a reason to START this player
  if (form <= -5) return null;  // trending down isn't a reason to start it either
  return null; // "steady" isn't a reason to prefer one player, so it isn't worth a sentence
}

// The "Start X over Y" sentence, comparing any two players — pulled out
// of what used to be one shared paragraph loop so each player's own card
// can carry its own slice of the analysis, instead of every explanation
// living in one block up top disconnected from the players it's about.
function startSitCompareSentence(top, p) {
  const a = esc(top.player_display_name), b = esc(p.player_display_name);
  const pts = Number.isFinite(top.PROJ) && Number.isFinite(p.PROJ)
    ? ` Projected points: ${FMT.d1(top.PROJ)} vs ${FMT.d1(p.PROJ)}.` : "";
  return `Start <strong>${a}</strong> over <strong>${b}</strong>.${pts}`;
}

// ---- availability tags: how a player is listed this week --------------------------------------------------------
// BYE, QUESTIONABLE, DOUBTFUL, OUT, IR, PUP or SUS next to his name, everywhere a player appears. statusFlagsHtml is
// the one call site every player-name render uses, so this is the only place that decides it.
const SLATE_UNAVAILABLE = ["Out", "IR", "PUP", "Sus", "NA", "DNR"];

// True when his team has its bye in this week's slate. A server-set `on_bye` wins (My Team looking at another week
// says so explicitly); otherwise a row's own `bye_week`, otherwise the team's bye from /api/slate.
function isOnBye(p) {
  if (!p) return false;
  if (p.on_bye != null) return !!p.on_bye;
  if (p.bye_week != null && state.slateWeek != null) return Number(p.bye_week) === Number(state.slateWeek);
  const t = teamKey(p.recent_team || p.team);
  return !!(t && state.byeTeams && state.slateWeek != null && state.byeTeams[t] === state.slateWeek);
}

// Cannot play this week: on a bye, or listed OUT, IR, PUP or SUS.
function isUnavailable(p) {
  return isOnBye(p) || SLATE_UNAVAILABLE.indexOf(p && p.injury_status) !== -1;
}

// What the injury does to his projection, in words: only the cut that is really applied, never another group's average.
function injuryCutText(status, bodyPart, multiplier) {
  const pct = Math.round((multiplier - 1) * 100);
  const who = `Listed ${status}${bodyPart ? ` (${String(bodyPart).toLowerCase()})` : ""}`;
  if (pct === 0) return `${who}. His projection is not cut for it.`;
  return `${who}. His projection is ${pct < 0 ? "cut" : "raised"} ${Math.abs(pct)}%, based on how players in his spot did in past seasons.`;
}

function injuryFlagHtml(status, factorDetail) {
  if (!status) return "";
  const out = SLATE_UNAVAILABLE.indexOf(status) !== -1;
  const title = factorDetail
    ? ` title="${esc(injuryCutText(status, factorDetail.body_part, factorDetail.multiplier))}"`
    : ` title="Listed ${esc(status)}"`;
  // data-s is the short form ("Q", "OUT") the phone Big Board shows so a row stays on one line
  const short = { Questionable: "Q", Doubtful: "D", Out: "OUT", "Injured Reserve": "IR", Suspended: "SUS" }[status] || status.toUpperCase().slice(0, 4);
  return ` <span class="injury-flag${status === "Questionable" ? " questionable" : ""}${out ? " unavailable" : ""}" data-s="${esc(short)}"${title}>${esc(status.toUpperCase())}</span>`;
}

function statusFlagsHtml(p) {
  const factorDetail = (p.injury_factor != null && p.injury_factor !== 1 && p.injury_sample_n != null)
    ? { multiplier: p.injury_factor, body_part: p.injury_body_part }
    : null;
  const bye = isOnBye(p) ? ' <span class="injury-flag bye-flag unavailable" title="Team is on a bye this week">BYE</span>' : "";
  return bye + injuryFlagHtml(p.injury_status, factorDetail);
}

// One name line for every player row: name, then his team, then any injury / bye tag, always in that order on one line.
// The name truncates with an ellipsis before the team or the tag is pushed off; the team opens his team page.
function playerNameHtml(p, extra) {
  const name = p.player_display_name || p.name || "";
  const team = p.recent_team || p.team || "";
  const t = team ? `<span class="pn-team" data-team-page="${esc(team)}" role="link" tabindex="0" title="Open the ${esc(team)} team page">${esc(team)}</span>` : "";
  return `<span class="pn-line"><span class="pn-name">${esc(name)}</span>${t}${statusFlagsHtml(p)}${extra || ""}</span>`;
}

// The team on its own, for rows that are already a button or keep their own name markup.
function teamTagHtml(team) { return team ? `&nbsp;<i class="pn-team plain">${esc(team)}</i>` : ""; }

function statChipsHtml(p) {
  const chips = [];
  if (p.snap_pct != null) chips.push(`Snap ${Math.round(p.snap_pct * 100)}%`);
  if (p.redzone_touches != null) chips.push(`RZ touches ${p.redzone_touches}`);
  if (p.SCORE != null) chips.push(`PVS ${FMT.d1(p.SCORE)}`);
  return chips.map((c) => `<span class="ss-stat-chip">${esc(c)}</span>`).join("");
}

// Every card's floor/ceiling bar shares one scale across the whole
// comparison so the bars are actually comparable at a glance, not just
// individually accurate.
// Small conic-gradient confidence ring, real value from the backend's
// own _tier_confidence math (engine/tools.py) — animated in via
// animateSSRings() below, same double-rAF-then-settle technique the
// rest of this app already uses for width-based bars (see
// animateScoreBars/need-bar-fill), just driving a conic-gradient angle
// instead of a width.
function confidenceRingHtml(p, tierClass) {
  if (p.confidence == null || p.on_bye) return "";      // a bye is not a probability: the BYE tag says it
  const colorVar = tierClass === "tier-start" ? "--accent" : tierClass === "tier-sit" ? "--neg" : tierClass === "tier-borderline" ? "--avg" : "--info";
  return `<div class="ss-ring" data-ring data-value="${p.confidence}" data-color-var="${colorVar}">
    <div class="ss-ring-bg" style="background:conic-gradient(var(${colorVar}) 0deg, var(--border) 0deg)"></div>
    <div class="ss-ring-label"><span class="ss-ring-pct">${p.confidence}%</span><span class="ss-ring-tag">CONF</span></div>
  </div>`;
}

function animateSSRings() {
  const apply = () => {
    document.querySelectorAll(".ss-ring[data-ring]").forEach((el) => {
      const value = parseFloat(el.dataset.value);
      const colorVar = el.dataset.colorVar;
      const bg = el.querySelector(".ss-ring-bg");
      bg.style.background = `conic-gradient(var(${colorVar}) ${value * 3.6}deg, var(--border) 0deg)`;
    });
  };
  requestAnimationFrame(() => requestAnimationFrame(apply));
  setTimeout(apply, 60);
}

// One range everywhere on Start/Sit: the 10th to 90th percentile of his week, the same numbers the outcome chart
// (and the Floor / Ceiling in the verdict) show. The old 25th-75th "Low/High week" read 17.4 where the chart said 31.0.
// Falls back to the stat-line floor/ceiling only when the decision layer sent no outcomes.
function ssRange(p) {
  const o = p.outcomes;
  if (o && !o.out && o.p10 != null && o.p90 != null) return { lo: o.p10, hi: o.p90 };
  return { lo: p.floor != null ? p.floor : p.PROJ, hi: p.ceiling != null ? p.ceiling : p.PROJ };
}
const SS_FLOOR_TIP = "Floor: 1 bad week in 10 is lower than this. Ceiling: 1 big week in 10 is higher.";

function rangeBarHtml(p, scaleMin, scaleMax) {
  const span = Math.max(scaleMax - scaleMin, 0.1);
  const { lo: floor, hi: ceiling } = ssRange(p);
  const left = ((floor - scaleMin) / span) * 100;
  const width = Math.max(((ceiling - floor) / span) * 100, 2);
  const markerLeft = Math.min(Math.max(((p.PROJ - scaleMin) / span) * 100, 0), 100);
  return `
    <div class="ss-range-track">
      <div class="ss-range-fill" style="left:${left}%;width:${width}%"></div>
      <div class="ss-range-marker" style="left:${markerLeft}%" title="Projected: ${FMT.d1(p.PROJ)}"></div>
    </div>
    <div class="ss-range-labels" title="${SS_FLOOR_TIP} The dot is his projection."><span>Floor ${FMT.d1(floor)}</span><span>Ceiling ${FMT.d1(ceiling)}</span></div>`;
}

// The hero card — one per compared player. The per-card "WHY" text this
// used to carry moved into one shared ssNarrativeHtml() card instead
// (see runStartSit): a real 2-bullet summary about the top pick, not N
// separate paragraphs repeating the same comparison from each angle.
// `recommended` (the actual single best pick, not just "tier === START"
// — a comparison can have more than one real START-tier player) gets
// the pulsing glow: a real, ongoing animation, not a one-shot pop, so
// it keeps reading as "this one" while you're looking at the group.
function reasonsHtml(p) {
  if (!p.reasons || !p.reasons.length) return "";
  return `<ul class="ss-reasons">${ssReasonLines(p.reasons).slice(0, 4).map((r) => `<li>${esc(r)}</li>`).join("")}</ul>`;
}

// "vs" for a home game, "@" for an away game (home is unknown for a what-if opponent, which stays "vs").
const vsAt = (p) => (p && p.home === false ? "@" : "vs");

function startSitCardHtml(p, scaleMin, scaleMax, i, recommended, hideRing) {
  const tierClass = "tier-" + (p.tier || "borderline").toLowerCase();
  return `<div class="ss-card ss-hero ${tierClass}${recommended ? " recommended" : ""} ${posAccentClass(p.position)}" data-pid="${esc(p.player_id)}" style="animation-delay:${i * 60}ms">
    ${recommended ? `<div class="ss-rec-badge">Start Recommendation</div>` : ""}
    <div class="ss-card-top">
      <img ${headshotAttrs(p)} alt="">
      <div>
        <div class="ss-name">${playerNameHtml(p)}</div>
        <div class="ss-meta">${esc(p.position)}${p.opponent ? " · " + vsAt(p) + " " + esc(p.opponent) + " (" + esc(p.matchup_tag) + ")" : p.on_bye ? " · BYE week, no game" : " · rest-of-season blend"}</div>
      </div>
      ${hideRing ? "" : confidenceRingHtml(p, tierClass)}
    </div>
    <div class="ss-proj-row">
      <div class="ss-proj-num">${FMT.d1(p.PROJ)}<span class="ss-proj-lbl">proj pts</span></div>
      <div class="ss-tier-badge ${tierClass}">${esc(p.tier || "—")}</div>
    </div>
    ${p.outcomes && !p.outcomes.out && p.outcomes.p_play < 1 ? `<div class="ss-expected">${FMT.d1(p.outcomes.mean)} expected with a ${Math.round(p.outcomes.p_play * 100)}% chance to play</div>` : ""}
    ${rangeBarHtml(p, scaleMin, scaleMax)}
    ${reasonsHtml(p)}
    <div class="ss-stat-chips">${statChipsHtml(p)}</div>
    <button class="ss-expand-toggle" type="button" aria-expanded="false">
      <span>Full player breakdown</span>
      <svg viewBox="0 0 12 8" width="12" height="8"><path d="M1 1.5 6 6.5 11 1.5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>
    </button>
    <div class="ss-expand-panel"></div>
  </div>`;
}

// ---------------------------------------------- shared breakdown panel ----
// One tabbed panel comparing every player in the group side by side per
// real metric, instead of each player's own card repeating its own
// numbers in isolation. Works for 2-4 players (Start/Sit's real range) —
// each row is a small multi-bar chart, one segment per player on a
// shared scale, not a fixed two-sided "vs" layout that would break past
// 2 players.
// Same per-player identity colors as the decision layer above it (SS_COLORS),
// so player 2 is the same color in every Start/Sit chart. This used to be
// accent/neg — painting the second player red, i.e. "bad", for no reason.
const SS_TAB_COLORS = ["#22d3ee", "#a78bfa", "#f472b6", "#e4e4e7"];

function ssMultiBarRowHtml(label, sub, players, valueFn, displayFn, maxOverride) {
  const values = players.map(valueFn);
  const max = maxOverride || Math.max(...values.map((v) => Math.abs(v || 0)), 1);
  const rows = players.map((p, i) => {
    const v = values[i];
    const pct = Math.max(2, Math.min(100, (Math.abs(v || 0) / max) * 100));
    const color = SS_TAB_COLORS[i % SS_TAB_COLORS.length];
    return `<div class="ss-mb-row">
      <span class="ss-mb-name">${esc((p.player_display_name || "").split(" ").slice(-1)[0])}</span>
      <div class="ss-mb-track"><span class="ss-mb-fill" data-pct="${pct}" style="background:${color};box-shadow:0 0 8px -1px ${color};"></span></div>
      <span class="ss-mb-val tabular" style="color:${color}">${esc(displayFn(v, p))}</span>
    </div>`;
  }).join("");
  return `<div class="ss-metric-block">
    <div class="ss-metric-head"><span class="ss-metric-label">${esc(label)}</span>${sub ? `<span class="ss-metric-sub">${esc(sub)}</span>` : ""}</div>
    ${rows}
  </div>`;
}

function ssDivergeRowHtml(p, color, scaleMax) {
  scaleMax = scaleMax || 15;
  const value = p.FORM || 0;
  const clamped = Math.max(-scaleMax, Math.min(scaleMax, value));
  const pct = (Math.abs(clamped) / scaleMax) * 50;
  const positive = clamped >= 0;
  const left = positive ? 50 : 50 - pct;
  return `<div class="ss-mb-row">
    <span class="ss-mb-name">${esc((p.player_display_name || "").split(" ").slice(-1)[0])}</span>
    <div class="ss-diverge-track"><span class="ss-diverge-mid"></span>
      <span class="ss-diverge-fill" data-pct="${pct}" data-left="${left}" style="background:${positive ? "var(--accent)" : "var(--neg)"};box-shadow:0 0 8px -1px ${positive ? "var(--accent-glow)" : "var(--neg-glow)"};"></span>
    </div>
    <span class="ss-mb-val tabular" style="color:${positive ? "var(--accent)" : "var(--neg)"}">${value >= 0 ? "+" : ""}${FMT.d1(value)}%</span>
  </div>`;
}

function ssMatchupRowHtml(p) {
  // Real spectrum, not a fabricated radar: tough .. average .. soft, from
  // the real matchup_tag /api/startsit already computes per opponent
  // (engine/matchup.matchup_tag) — that endpoint only returns the
  // discrete tag, not Big Board's continuous matchup_factor, so the dot
  // position is discrete too (three real stops, not an invented
  // in-between value). No opponent set (the common rest-of-season case)
  // is shown as a real, honest neutral state, not guessed.
  const hasOpp = p.opponent && p.matchup_tag != null;
  const pos = !hasOpp ? 0 : p.matchup_tag === "soft" ? 1 : p.matchup_tag === "tough" ? -1 : 0;
  const pctFromLeft = 50 + pos * 50;
  const tag = hasOpp ? p.matchup_tag : "no matchup set";
  const color = !hasOpp ? "var(--muted)" : p.matchup_tag === "soft" ? "var(--accent)" : p.matchup_tag === "tough" ? "var(--neg)" : "var(--info)";
  return `<div class="ss-mb-row">
    <span class="ss-mb-name">${esc((p.player_display_name || "").split(" ").slice(-1)[0])}</span>
    <div class="ss-spectrum-track">
      <span class="ss-spectrum-mid"></span>
      <span class="ss-spectrum-dot" data-left="${pctFromLeft}" style="background:${color};box-shadow:0 0 8px -1px ${color};"></span>
    </div>
    <span class="ss-mb-val" style="color:${color}">${esc((tag || "").toUpperCase())}</span>
  </div>`;
}

// "Safe floor" and "Boom-or-bust" can't both describe one player, and the (x.x) the server prints there is the
// narrower 25th/75th number: drop the clash and the number, the range above already shows the real floor/ceiling.
function ssReasonLines(reasons) {
  const list = reasons || [];
  const swingy = list.some((r) => /^Boom-or-bust/.test(r));
  return list.filter((r) => !(swingy && /^Safe floor/.test(r))).map((r) => r.replace(/^(Safe floor|High ceiling) \([\d.]+\)$/, "$1"));
}

function ssBreakdownPanelHtml(players) {
  const maxProj = Math.max(...players.map((p) => ssRange(p).hi), 1);
  const maxRz = Math.max(...players.map((p) => p.redzone_touches || 0), 1);
  const tabs = [
    { key: "overview", label: "Overview", icon: "⚡" },
    { key: "volume", label: "Volume & Usage", icon: "◇" },
    { key: "matchup", label: "Matchup", icon: "◎" },
    { key: "trends", label: "Trends & Availability", icon: "◷" },
  ];
  const tabBtns = tabs.map((t, i) => `<button type="button" class="ss-tab-btn${i === 0 ? " active" : ""}" data-ss-tab="${t.key}"><span>${t.icon}</span>${esc(t.label)}</button>`).join("");

  const overview =
    ssMultiBarRowHtml("Projected Points", "", players, (p) => p.PROJ, (v) => FMT.d1(v), maxProj) +
    ssMultiBarRowHtml("Floor", "1 bad week in 10 is lower", players, (p) => ssRange(p).lo, (v) => FMT.d1(v), maxProj) +
    ssMultiBarRowHtml("Ceiling", "1 big week in 10 is higher", players, (p) => ssRange(p).hi, (v) => FMT.d1(v), maxProj);

  const volume =
    ssMultiBarRowHtml("Snap Share", "", players, (p) => (p.snap_pct || 0) * 100, (v) => Math.round(v) + "%", 100) +
    ssMultiBarRowHtml("Red-Zone Touches", "", players, (p) => p.redzone_touches || 0, (v) => Math.round(v), maxRz) +
    ssMultiBarRowHtml("PVS", "value over replacement, 0–100", players, (p) => p.SCORE || 0, (v) => FMT.d1(v), 100);

  const matchup = `<div class="ss-metric-block">
    <div class="ss-metric-head"><span class="ss-metric-label">Matchup Difficulty</span><span class="ss-metric-sub">tough ← average → soft, real per-stat defense factor</span></div>
    ${players.map(ssMatchupRowHtml).join("")}
  </div>`;

  const trends = `<div class="ss-metric-block">
      <div class="ss-metric-head"><span class="ss-metric-label">Recent Form</span><span class="ss-metric-sub">recent points and per-play efficiency vs. his own season</span></div>
      ${players.map((p) => ssDivergeRowHtml(p)).join("")}
    </div>
    <div class="ss-metric-block">
      <div class="ss-metric-head"><span class="ss-metric-label">Availability</span><span class="ss-metric-sub">weeks since his last logged game (weather is in the head-to-head table above)</span></div>
      ${players.map((p) => {
        const dark = p.weeks_since_played != null && p.weeks_since_played >= 3;
        return `<div class="ss-mb-row">
          <span class="ss-mb-name">${esc((p.player_display_name || "").split(" ").slice(-1)[0])}</span>
          <span class="ss-avail ${dark ? "dark" : "ok"}">${dark ? `Last game Wk ${esc(p.last_active_week)} (${esc(p.weeks_since_played)} wks ago)` : "Active"}</span>
        </div>`;
      }).join("")}
    </div>`;

  return `<div class="ss-breakdown">
    <div class="ss-breakdown-head"><span class="ss-breakdown-title">Side-by-side stats</span> <span class="muted small">each bar is one player, on a shared scale</span></div>
    <div class="ss-tabbar">${tabBtns}</div>
    <div class="ss-tab-body" data-ss-tab-body="overview">${overview}</div>
    <div class="ss-tab-body" data-ss-tab-body="volume" hidden>${volume}</div>
    <div class="ss-tab-body" data-ss-tab-body="matchup" hidden>${matchup}</div>
    <div class="ss-tab-body" data-ss-tab-body="trends" hidden>${trends}</div>
  </div>`;
}

function wireSSBreakdownTabs(container) {
  const btns = container.querySelectorAll(".ss-tab-btn");
  btns.forEach((btn) => btn.addEventListener("click", () => {
    btns.forEach((b) => b.classList.toggle("active", b === btn));
    container.querySelectorAll("[data-ss-tab-body]").forEach((body) => {
      body.hidden = body.dataset.ssTabBody !== btn.dataset.ssTab;
    });
    animateSSBars(container);
  }));
}

function animateSSBars(container) {
  const apply = () => {
    container.querySelectorAll(".ss-mb-fill[data-pct]").forEach((el) => {
      if (el.closest("[hidden]")) return;
      el.style.width = el.dataset.pct + "%";
    });
    container.querySelectorAll(".ss-diverge-fill[data-pct]").forEach((el) => {
      if (el.closest("[hidden]")) return;
      el.style.width = el.dataset.pct + "%";
      el.style.left = el.dataset.left + "%";
    });
    container.querySelectorAll(".ss-spectrum-dot[data-left]").forEach((el) => {
      if (el.closest("[hidden]")) return;
      el.style.left = el.dataset.left + "%";
    });
  };
  requestAnimationFrame(() => requestAnimationFrame(apply));
  setTimeout(apply, 60);
}

// ------------------------------------------------------- narrative card ----
// One real "AI Recommendation Summary" — a crisp couple of bullets about
// the actual top pick, built from the same real comparison sentence
// engine already computes (startSitCompareSentence), not a separate
// invented narrative. Second bullet adds the volume/usage angle that
// sentence doesn't already cover, so it's a genuine second point, not a
// rephrasing of the first.
function ssNarrativeHtml(top, rival, players, why) {
  if (!rival) return "";
  const bullets = [startSitCompareSentence(top, rival)];
  if (why) bullets.push(esc(why));
  for (const [key, label] of [["snap_pct", "snap share"], ["redzone_touches", "red-zone touches"]]) {
    if (!Number.isFinite(top[key]) || !Number.isFinite(rival[key]) || top[key] === rival[key]) continue;
    const [lead, other] = top[key] > rival[key] ? [top, rival] : [rival, top];
    const format = (v) => key === "snap_pct" ? Math.round(v * (Math.max(top[key], rival[key]) <= 1 ? 100 : 1)) + "%" : String(v);
    if (format(lead[key]) !== format(other[key])) bullets.push(`${esc(lead.player_display_name)} leads in ${label}, ${format(lead[key])} vs ${format(other[key])}.`);
  }
  return `<div class="ss-narrative">
    <div class="ss-narrative-head"><span class="ss-narrative-title">Why this call</span><span class="muted small">written from the numbers above, no AI</span></div>
    <ul>${bullets.map((b) => `<li><span class="ss-dot"></span><span>${b}</span></li>`).join("")}</ul>
  </div>`;
}

// Expand-in-place, not a separate modal: click a Start/Sit card and the
// same real breakdown the player modal shows (gauges, weekly graph) opens
// right there, so comparing two players' full stats doesn't mean losing
// the side-by-side view. Fetched once per card and cached on the DOM
// node itself — collapsing and re-expanding doesn't re-fetch.
async function toggleSSExpand(card, playerId, opp) {
  const panel = card.querySelector(".ss-expand-panel");
  const toggle = card.querySelector(".ss-expand-toggle");
  const isOpen = card.classList.toggle("expanded");
  toggle.setAttribute("aria-expanded", String(isOpen));
  if (!isOpen || panel.dataset.loaded) return;

  panel.innerHTML = `<div class="loading small">Loading full breakdown…</div>`;
  try {
    const oppQS = opp ? `&opp=${opp}` : "";
    const p = await api(`/api/player/${playerId}?${scoringQS().replace(/^&/, "")}${oppQS}`);
    panel.innerHTML = `<button type="button" class="ss-fullcard">Open full player card <span aria-hidden="true">&rarr;</span></button>${playerStatsBodyHtml(p)}`;
    panel.querySelector(".ss-fullcard").addEventListener("click", (e) => { e.stopPropagation(); openPlayerModal(playerId, opp); });
    wirePlayerStatsBody(panel, p);
    panel.dataset.loaded = "1";
  } catch (e) {
    panel.innerHTML = `<div class="empty">${esc(e.message)}</div>`;
  }
}

// ------------------------------------------------- start/sit decision ----
// The decision layer from /api/startsit (engine/decision.py): verdict by win
// condition, range-of-outcomes chart, head-to-head table and flags.
// Identity colors for the players being compared. Deliberately no green,
// red or amber: those mean beat/missed/caution everywhere else in the app,
// so a player's own color never reads as a judgment of him.
const SS_COLORS = SS_TAB_COLORS;
const SS_MODE_TEXT = { floor: "protecting a lead", balanced: "a normal week", ceiling: "chasing points" };

function ssDecisionHtml(data, players) {
  const d = data.decision;
  if (!d || players.length < 2 || !players.every((p) => p.outcomes)) {
    return data.summary ? `<div class="ss-summary">${esc(data.summary)}</div>` : "";
  }
  const color = (pid) => SS_COLORS[players.findIndex((p) => p.player_id === pid) % SS_COLORS.length];
  const odds = players.map((p) => `<div class="ssd-odds-row">
      <span class="ssd-dot" style="background:${color(p.player_id)}"></span>
      <span class="ssd-odds-name">${esc(p.player_display_name)}</span>
      <span class="ssd-odds-v"><b>${p.outcomes.p_10plus}%</b> 10+</span>
      <span class="ssd-odds-v"><b>${p.outcomes.p_20plus}%</b> 20+</span>
    </div>`).join("");
  const pickP = players.find((p) => p.player_id === d.pick);
  const overP = players.find((p) => p.player_display_name === d.over_name && p.player_id !== d.pick) || players.find((p) => p.player_id !== d.pick);
  const face = (p, cls) => p ? `<span class="ssd-face ${cls}" style="--c:${color(p.player_id)}"><img ${headshotAttrs(p)} alt=""></span>` : "";
  return `<div class="ssd-card">
    <div class="ssd-top">
      <div class="ssd-faces">${face(pickP, "pick")}${face(overP, "over")}</div>
      <div class="ssd-callbody">
        <div class="ssd-k">The call · ${esc(SS_MODE_TEXT[d.mode] || d.mode)}</div>
        <div class="ssd-pick">Start <span style="color:${color(d.pick)}">${esc(d.pick_name)}</span> <span class="ssd-over">over ${esc(d.over_name)}</span></div>
        <div class="ssd-line">${esc(d.line)}</div>
        ${d.why ? `<div class="ssd-line ssd-why">${esc(d.why)}</div>` : ""}
      </div>
      <div class="ssd-conf ssd-conf-${esc(String(d.confidence || "").toLowerCase().replace(/\s+/g, "-"))}">
        <b>${esc(d.confidence || "")}</b>
        <span>${esc(d.edge || `${d.win_pct}% to outscore ${d.over_name}`)}</span>
      </div>
    </div>
    <div class="ssd-tags"><span class="ssd-tag">${esc(d.archetype)}</span>${d.correlated ? `<span class="ssd-tag" title="Players on the same offence, or facing each other, score together: a quarterback's big game is usually his receivers' too. Measured from 2023-26 games.">Linked scores: shared offence</span>` : ""}</div>
    <div class="ssd-odds"><div class="ssd-k">Win condition odds</div>${odds}</div>
  </div>
  <div class="ssd-grid">
    ${ssRangeChartHtml(data.chart, players, color)}
    ${ssHeadToHeadHtml(players, color)}
  </div>
  ${ssFlagsHtml(players, color)}
  ${state.meta?.ai_writeups ? `<div class="ssd-ai"><button type="button" class="wv-compare" id="ssd-ai-btn">Write me the full breakdown →</button><div id="ssd-ai-out"></div></div>` : ""}`;
}

function ssRangeChartHtml(chart, players, color) {
  if (!chart) return "";
  const W = 640, H = 170, padL = 8, padR = 8, top = 12, base = 132;
  const x = (v) => padL + ((v - chart.lo) / (chart.hi - chart.lo)) * (W - padL - padR);
  const bw = (W - padL - padR) / chart.bins;
  const live = players.filter((p) => !p.outcomes.out);
  const paths = live.map((p) => {
    const c = color(p.player_id);
    const pts = p.outcomes.curve.map((h, i) => `${(padL + bw * (i + 0.5)).toFixed(1)},${(base - h * (base - top)).toFixed(1)}`);
    const d = `M${padL},${base} L${pts.join(" L")} L${W - padR},${base} Z`;
    const mk = [["p10", 0.55], ["p50", 1], ["p90", 0.55]].map(([k, op]) =>
      `<line x1="${x(p.outcomes[k]).toFixed(1)}" x2="${x(p.outcomes[k]).toFixed(1)}" y1="${base}" y2="${base + 8}" stroke="${c}" stroke-width="${k === "p50" ? 3 : 2}" opacity="${op}"/>`).join("");
    return `<path d="${d}" fill="${c}" fill-opacity="0.16" stroke="${c}" stroke-width="2" stroke-linejoin="round"/>${mk}`;
  }).join("");
  const step = chart.hi > 40 ? 10 : 5;
  const ticks = [];
  for (let v = 0; v <= chart.hi; v += step) {
    ticks.push(`<line x1="${x(v)}" x2="${x(v)}" y1="${top}" y2="${base}" stroke="rgba(255,255,255,.05)"/><text x="${x(v)}" y="${base + 24}" text-anchor="middle">${v}</text>`);
  }
  const rows = players.map((p) => `<div class="ssr-row">
      <span class="ssd-dot" style="background:${color(p.player_id)}"></span>
      <span class="ssr-name">${esc(p.player_display_name)}</span>
      ${p.outcomes.out ? `<span class="muted">${p.outcomes.reason === "bye" ? "On a bye: 0 points" : "Ruled out: 0 points"}</span>` : `
      <span class="ssr-v"><em>Floor</em><b>${FMT.d1(p.outcomes.p10)}</b></span>
      <span class="ssr-v"><em>Median</em><b>${FMT.d1(p.outcomes.p50)}</b></span>
      <span class="ssr-v"><em>Ceiling</em><b>${FMT.d1(p.outcomes.p90)}</b></span>`}
    </div>`).join("");
  return `<div class="ssd-panel">
    <div class="ssd-h">Range of outcomes <span class="muted small">fantasy points this week</span></div>
    <div class="ssd-explain">Each shape is every way his week could go: the taller it is at a score, the more likely that score. The ticks under each shape mark his <b>floor</b> (1 bad week in 10 is lower), <b>median</b> (half his weeks beat it) and <b>ceiling</b> (1 big week in 10 is higher).</div>
    <svg class="ssr-svg" viewBox="0 0 ${W} ${H}" role="img" aria-label="Range of outcomes chart, fantasy points on the horizontal axis">${ticks.join("")}${paths}<line x1="${padL}" x2="${W - padR}" y1="${base}" y2="${base}" stroke="rgba(255,255,255,.18)"/></svg>
    <div class="ssr-legend">${rows}</div>
    <div class="ssd-foot">Built from each player's projection and how much his scoring swings week to week. In a one-time past check of 662 player-games (not recalculated live), 13% landed above the ceiling and 15% below the floor; 10% each would be perfect.</div>
  </div>`;
}

function ssHeadToHeadHtml(players, color) {
  const dd = (p) => p.decision || {};
  const game = (p) => (p.environment || {}).game || {};
  const sgn = (v) => (v == null ? "—" : `${v > 0 ? "+" : ""}${v}`);
  // Last-4-games value, with the season average shown underneath.
  const rec = (p, k) => (dd(p).recent || {})[k]?.recent ?? null;
  const sea = (p, k, suf) => {
    const x = (dd(p).recent || {})[k];
    return x && x.season != null ? `season ${k === "snap_pct" ? Math.round(x.season) : FMT.d1(x.season)}${suf}` : "";
  };
  const rows = [
    ["Role & matchup grade", (p) => dd(p).rating, (v) => (v == null ? "—" : `${Math.round(v)}/100`), 1],
    ["Opponent", (p) => p.opponent, (v) => v || "Pending", 0],
    ["Projection", (p) => p.PROJ, (v) => FMT.d1(v), 1],
    ["Snap share", (p) => rec(p, "snap_pct"), (v) => (v == null ? "—" : `${Math.round(v)}%`), 1, (p) => sea(p, "snap_pct", "%")],
    ["Target share", (p) => rec(p, "target_share"), (v) => (v == null ? "—" : `${FMT.d1(v)}%`), 1, (p) => sea(p, "target_share", "%")],
    ["High-value touches / game", (p) => rec(p, "hvt_pg"), (v) => (v == null ? "—" : FMT.d1(v)), 1, (p) => sea(p, "hvt_pg", "")],
    ["Expected pts / game (xFP)", (p) => rec(p, "xfp_pg"), (v) => (v == null ? "—" : FMT.d1(v)), 1, (p) => sea(p, "xfp_pg", "")],
    ["Goal-line share (inside the 5)", (p) => dd(p).goal_line_share, (v) => (v == null ? "—" : `${v}%`), 1],
    ["Points vs xFP", (p) => dd(p).xfp_diff, (v) => (v == null ? "—" : sgn(Math.round(v * 10) / 10)), 0],
    ["Team implied total", (p) => game(p).implied_total, (v) => (v == null ? "—" : String(v)), 1],
    ["Spread", (p) => game(p).margin, (v) => (v == null ? "—" : v > 0 ? `Fav by ${v}` : v < 0 ? `Dog by ${-v}` : "Pick'em"), 0],
    ["Defense vs his position", (p) => dd(p).defense_rank, (v) => (v == null ? "—" : `#${v} easiest`), -1],
    ["Work share leading / trailing", (p) => dd(p).script_split, (v) => (v ? `${v.leading}% / ${v.trailing}%` : "—"), 0],
    ["Weather at kickoff", (p) => game(p).weather, (v) => (v ? (v.maybe_closed ? "Roof may be closed" : v.index ? `${v.label}: ${v.reasons.join(", ")}` : `${v.temp}°F, ${v.wind} mph`) : "Indoors / n/a"), 0],
  ];
  const head = players.map((p) => `<th style="color:${color(p.player_id)}">${esc(p.player_display_name)}</th>`).join("");
  const body = rows.map(([label, get, fmt, dir, sub]) => {
    const vals = players.map(get);
    let best = -1;
    if (dir !== 0) {
      const nums = vals.map((v) => (typeof v === "number" ? v : null));
      const ok = nums.filter((v) => v != null);
      if (ok.length >= 2 && new Set(ok).size > 1) {
        const target = dir > 0 ? Math.max(...ok) : Math.min(...ok);
        if (nums.indexOf(target) === nums.lastIndexOf(target)) best = nums.indexOf(target);
      }
    }
    // two numbers that print the same (88% and 88%) are a tie, however far apart the decimals behind them are
    if (best >= 0 && vals.some((v, i) => i !== best && typeof v === "number" && fmt(v) === fmt(vals[best]))) best = -1;
    const tag = sub ? ` <small class="ssh-tag">last 4</small>` : "";
    return `<tr><td>${label}${tag}</td>${vals.map((v, i) => {
      const s2 = sub ? sub(players[i]) : "";
      return `<td class="${i === best ? "ssh-win" : ""}">${esc(fmt(v))}${s2 ? `<span class="ssh-sub">${esc(s2)}</span>` : ""}</td>`;
    }).join("")}</tr>`;
  }).join("");
  return `<div class="ssd-panel">
    <div class="ssd-h">Head to head <span class="muted small">green = the edge on that line, not the call · usage rows are his last 4 games, season average underneath</span></div>
    <div class="ssh-wrap"><table class="ssh-table"><thead><tr><th></th>${head}</tr></thead><tbody>${body}</tbody></table></div>
    <div class="ssd-foot">Route participation, DVOA and man/zone coverage splits aren't available from any free source, so they aren't shown.</div>
  </div>`;
}

function ssFlagsHtml(players, color) {
  const cols = players.map((p) => {
    const d = p.decision || {};
    const c = d.components || {};
    const parts = [["role", "Role & xFP", 40], ["matchup", "Matchup", 30], ["script", "Script & total", 20], ["recent", "Form & health", 10]]
      .map(([k, label, w]) => `<div class="ssf-part"><em>${label} <small>${w}%</small></em><s><i style="width:${Math.round(c[k] || 0)}%;background:${color(p.player_id)}"></i></s><b>${Math.round(c[k] || 0)}</b></div>`).join("");
    const good = (d.flags_good || []).map((f) => `<li class="ok">${esc(f)}</li>`).join("");
    const bad = (d.flags_bad || []).map((f) => `<li class="warn">${esc(f)}</li>`).join("");
    return `<div class="ssf-col">
      <div class="ssf-name"><span class="ssd-dot" style="background:${color(p.player_id)}"></span>${esc(p.player_display_name)}<span class="ssf-rating">${Math.round(d.rating || 0)}</span></div>
      <div class="ssf-parts">${parts}</div>
      <ul class="ssf-list">${good}${bad}${!good && !bad ? `<li class="muted">Nothing unusual about this matchup.</li>` : ""}</ul>
    </div>`;
  }).join("");
  return `<div class="ssd-panel">
    <div class="ssd-h">Advantages and warnings <span class="muted small">rating = 40% role + 30% matchup + 20% script + 10% form</span></div>
    <div class="ssf-grid" style="--n:${Math.min(players.length, 4)}">${cols}</div>
  </div>`;
}

async function ssLoadWriteUp(body) {
  const out = $("#ssd-ai-out");
  const btn = $("#ssd-ai-btn");
  btn.disabled = true;
  out.innerHTML = `<div class="loading small">Writing the breakdown…</div>`;
  try {
    const r = await api("/api/startsit/analysis", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
    out.innerHTML = `<div class="ssd-panel ssd-writeup">
      ${(r.diagnostics || []).map((x) => `<div class="ssw-block"><div class="ssd-k">${esc(x.player)}</div><p>${esc(x.case)}</p></div>`).join("")}
      <div class="ssw-block"><div class="ssd-k">Floor case</div><p>${esc(r.floor_case || "")}</p></div>
      <div class="ssw-block"><div class="ssd-k">Ceiling case</div><p>${esc(r.ceiling_case || "")}</p></div>
      <div class="ssw-block ssw-final"><div class="ssd-k">Final call</div><p>${esc(r.final_call || "")}</p></div>
      <div class="ssd-foot">Written by Claude from the numbers above only.</div>
    </div>`;
    btn.style.display = "none";
  } catch (e) {
    out.innerHTML = `<div class="empty">${esc(e.message)}</div>`;
    btn.disabled = false;
  }
}

let compareVersion = 0;
// A comparison counts toward the track record only once the user has settled on it: the result stays on screen for
// 5 seconds, or they open its details. The server recomputes it and logs each distinct pair once per week.
let trackTimer = null;
function watchComparison(request, body) {
  clearTimeout(trackTimer);
  let sent = false;
  const send = () => {
    if (sent || request !== compareVersion) return;
    sent = true;
    clearTimeout(trackTimer);
    const {track: _t, ...rest} = body;
    api("/api/startsit/track", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(rest) })
      .then((r) => { if (r && r.logged) loadTrackRecord(); }).catch(() => {});
  };
  trackTimer = setTimeout(send, 5000);
  $("#startsit-results").querySelectorAll("details.sc-more").forEach((d) => d.addEventListener("toggle", () => { if (d.open) send(); }));
}
async function runStartSit(scroll) {
  if (state.startsit.length < 2) return;
  const request = ++compareVersion;
  const opponents = {};
  state.startsit.forEach((p) => { if (p.opp) opponents[p.player_id] = p.opp; });
  const body = { week: state.comparisonWeek, player_ids: state.startsit.map((p) => p.player_id), opponents, scoring: scoringDict(), track: false };

  const results = $("#startsit-results");
  results.innerHTML = `<div class="loading">Comparing…</div>`;
  if (scroll) results.scrollIntoView({behavior: reducedMotion() ? "auto" : "smooth", block: window.innerWidth < 900 ? "start" : "nearest"});
  try {
    const data = await api("/api/startsit", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
    if (request !== compareVersion) return;
    // One projection and one 10th-90th range per player on the whole page: the My Team row's numbers replace the
    // model's own copies here, so the answer card and everything under "See the details" agree with the lineup above.
    const mineRows = window.LabsChoice && LabsChoice.rosterMap ? LabsChoice.rosterMap() : {};
    data.players.forEach((p) => {
      const r = mineRows[p.player_id];
      if (p.error || !r) return;
      if (r.PROJ != null) p.PROJ = r.PROJ;
      if (r.floor != null && r.ceiling != null) {
        p.floor = r.floor; p.ceiling = r.ceiling;
        if (p.outcomes && !p.outcomes.out) { p.outcomes.p10 = r.floor; p.outcomes.p90 = r.ceiling; }
      }
    });
    const sorted = data.players.slice().sort((a, b) => (b.rank_value ?? b.PROJ ?? -999) - (a.rank_value ?? a.PROJ ?? -999));
    const valid = sorted.filter((p) => !p.error);
    const scaleMin = Math.min(0, ...valid.map((p) => ssRange(p).lo));
    const scaleMax = Math.max(1, ...valid.map((p) => ssRange(p).hi));

    // When the decision layer is present its pick is THE recommendation:
    // the hero badge, the "why" bullets and the verdict card must agree (they
    // could disagree before — the hero used the lens-ranked first player).
    const decided = data.decision && valid.find((p) => p.player_id === data.decision.pick);
    // Without a decision, the server's own `recommended` flag picks the hero; when nobody in the comparison plays
    // (byes, Out) none is set, so no one gets a "Start Recommendation" badge or a "Why this call" write-up.
    const top = decided || valid.find((p) => p.recommended);
    const errors = sorted.filter((p) => p.error)
      .map((p) => `<div class="result-card"><span>${esc(p.player_id)}: ${esc(p.error)}</span></div>`).join("");

    const isHeadToHead = valid.length === 2;
    const heroOrder = top ? [top, ...valid.filter((p) => p !== top)] : valid;
    const heroCards = heroOrder.map((p, i) => startSitCardHtml(p, scaleMin, scaleMax, i, p === top, !!decided)).join("");
    const extra = `${valid.length >= 2 ? ssBreakdownPanelHtml(heroOrder) : ""}
      ${top ? ssNarrativeHtml(top, (decided && valid.find((x) => x.player_id === data.decision.over)) || valid.find((x) => x.player_id !== top.player_id), valid, decided ? data.decision.why : null) : ""}`;
    // Everything deeper than the answer lives behind one closed "See the details".
    const deeper = `${ssDecisionHtml(data, heroOrder)}
      <div class="ss-hero-row${isHeadToHead ? " head-to-head" : ""}">${heroCards}</div>
      ${decided ? `<details class="ss-legacy"><summary>More side-by-side stats</summary>${extra}</details>` : extra}`;
    const runnerUp = decided && heroOrder[1] && heroOrder[1].player_id === data.decision.over;
    const pct = decided && runnerUp && data.decision.win_pct != null ? Number(data.decision.win_pct) : null;
    // One source for the numbers: the same My Team rows the recommended changes and toughest calls use, so a pair shows
    // the same projection and range whichever way it was opened. The detail cards below use the full Start/Sit model.
    const roster = window.LabsChoice && LabsChoice.rosterMap ? LabsChoice.rosterMap() : {};
    const sides = heroOrder.map((p) => LabsChoice.sideFor(roster, p.player_id, p));
    const answer = heroOrder.length >= 2 ? SSCompare.html({
      kind: "manual", kicker: "Your comparison · week " + (state.comparisonWeek || ""),
      headline: top ? undefined : "No clear start between these players",
      sure: top ? undefined : (data.summary || "Nobody in this group has a game they can play in this week."),
      sides, pct, detailsHtml: deeper,
    }) : "";
    results.innerHTML = `${errors}${answer || deeper}`;
    if (scroll) results.scrollIntoView({behavior: reducedMotion() ? "auto" : "smooth", block: window.innerWidth < 900 ? "start" : "nearest"});

    results.querySelectorAll(".ss-card").forEach((card) => {
      const p = valid.find((x) => x.player_id === card.dataset.pid);
      // Scoped to the toggle button itself, not the whole card — the
      // expanded panel holds its own interactive bits (the weekly stat
      // picker), and a card-wide click handler would fight clicks
      // inside those instead of just the intended expand/collapse.
      card.querySelector(".ss-expand-toggle").addEventListener("click", () => toggleSSExpand(card, card.dataset.pid, p?.opponent));
    });
    $("#ssd-ai-btn")?.addEventListener("click", () => ssLoadWriteUp(body));
    const breakdown = results.querySelector(".ss-breakdown");
    if (breakdown) wireSSBreakdownTabs(breakdown);
    animateSSRings();
    if (breakdown) animateSSBars(breakdown);
    // This comparison just logged fresh predictions server-side (see
    // /api/startsit) — refresh so "N pending" reflects them right away,
    // rather than waiting for the next tab visit.
    watchComparison(request, body);
  } catch (e) {
    if (request !== compareVersion) return;
    results.replaceChildren(retryBox(e.message, runStartSit));
  }
}

// --------------------------------------------------------- track record ----
// "How often has our own START call actually been right" — real accuracy,
// graded only against real, already-played weeks (see engine/db.py's
// get_track_record). A season with nothing resolved yet just hides the
// strip rather than showing a hollow 0% or a fabricated placeholder.
async function loadTrackRecord() {
  const strip = $("#track-record-strip");
  if (!state.user) { strip.style.display = "none"; return; }
  try {
    const data = await api("/api/track-record");
    if (!data.resolved && !data.pending) { strip.style.display = "none"; return; }
    strip.style.display = "";
    const pctBlock = data.accuracy_pct != null
      ? `<span class="tr-pct" data-target="${data.accuracy_pct}"></span>
         <span class="tr-pct-lbl">of our START calls hit<br>(${data.correct}/${data.resolved} graded)</span>`
      : `<span class="tr-pct muted">—</span><span class="tr-pct-lbl">no graded calls yet this season</span>`;
    const pendingBlock = data.pending
      ? `<span class="tr-pending">${data.pending} more logged, waiting on this week's games</span>` : "";
    strip.innerHTML = `<div class="tr-stat">${pctBlock}</div>${pendingBlock}`;
    const pctNode = strip.querySelector(".tr-pct[data-target]");
    if (pctNode) countUp(pctNode, Number(pctNode.dataset.target), { decimals: 1, duration: 700 });
    setTimeout(() => { if (pctNode) pctNode.textContent += "%"; }, 720);
  } catch (e) {
    strip.style.display = "none";
  }
}

// A mixed-position comparison is opt-in and must fit one real league slot.
function comparisonChoices(roster, slots) {
  const playable = roster.filter((p) => POSITIONS.includes(p.position) && !isUnavailable(p) && !p.final && !(p.kickoff && Date.parse(p.kickoff) <= Date.now()) && !p.inactive_roster && !p.unresolved && !["IR","IL","TAXI"].includes(p.slot) && Number.isFinite(p.PROJ));
  const options = [...POSITIONS.map((pos) => [pos]), ...slots].filter((group) =>
    playable.filter((p) => group.includes(p.position)).length >= 2);
  return {playable, options};
}

function renderStartSitPicker() {
  const picker = $("#startsit-roster-picker");
  const {playable, options} = comparisonChoices(state.shopRoster, state.comparisonSlots || []);
  const players = playable.filter((p) => options.some((g) => g.includes(p.position)))
    .sort((x, y) => POSITIONS.indexOf(x.position) - POSITIONS.indexOf(y.position) || (y.PROJ || 0) - (x.PROJ || 0));
  state.startsit = state.startsit.map((p) => players.find((x) => x.player_id === p.player_id)).filter(Boolean).map((p) => ({...p, opp: ""}));
  picker.innerHTML = players.map((p) => `<button type="button" class="shop-chip" data-pid="${esc(p.player_id)}">
    <img ${headshotAttrs(p)} alt=""><span class="pos-badge">${esc(slotLabel(p))}</span>
    <span>${playerNameHtml(p)}<small>${p.is_starter ? "Starter" : "Bench"}${p.opponent ? " · " + vsAt(p) + " " + esc(p.opponent) : ""} · ${FMT.d1(p.PROJ)} pts</small></span>
  </button>`).join("") || ((state.shopRoster || []).length ? "" : '<div class="empty">No eligible pair on this roster this week.</div>');   // a roster with nobody open says why above the picker instead
  picker.querySelectorAll(".shop-chip").forEach((chip) => chip.addEventListener("click", () => {
    const p = players.find((x) => x.player_id === chip.dataset.pid);
    if (state.startsit.some((x) => x.player_id === p.player_id)) { state.startsit = state.startsit.filter((x) => x.player_id !== p.player_id); return renderStartSitChips(true); }
    const help = $("#ss-pick-help");
    if (state.startsit.length >= 4) { help.textContent = "You can compare up to 4 players. Remove one first."; help.classList.add("warn"); return; }
    const next = [...state.startsit, p];
    if (!options.some((g) => next.every((x) => g.includes(x.position)))) {
      const first = state.startsit[0];
      help.textContent = `${p.player_display_name} (${p.position}) and ${first.player_display_name} (${first.position}) can't fill the same lineup spot, so they can't be compared.`;
      help.classList.add("warn");
      return;
    }
    state.startsit = [...state.startsit, {...p, opp: ""}];
    renderStartSitChips(true);
  }));
  renderStartSitChips(false);
  if (state.startsit.length >= 2) runStartSit(false);
}

async function loadStartSitTab() {
  const gate = $("#startsit-gate");
  const body = $("#startsit-body");
  if (!state.user || !activeTeam()) {
    gate.style.display = "";
    body.style.display = "none";
    return;
  }
  gate.style.display = "none";
  body.style.display = "";
  const leagueOption = $("#ss-scoring-league");
  leagueOption.disabled = leagueOption.hidden = !state.leagueScoringDict;
  $("#ss-scoring-toggle").value = state.scoring || "";
  if (window.SSTeam) loadStartSitSuggestions(SSTeam.load());
  loadTrackRecord();
}

// ---------------------------------------------- comparison slots ----
// The league's real flex-style slots (which positions can swap) come from /api/startsit/suggestions; the picker needs them to
// say which players can fill the same spot. The suggestion cards themselves are now the recommended changes above.
let suggestionVersion = 0;
async function loadStartSitSuggestions(rosterRequest) {
  const version = ++suggestionVersion;
  state.comparisonSlots = [];
  compareVersion++;
  $("#startsit-results").innerHTML = "";
  $("#startsit-roster-picker").textContent = "Checking eligible players…";
  const [roster, response] = await Promise.allSettled([rosterRequest, api("/api/startsit/suggestions?" + scoringQS().replace(/^&/, ""))]);
  if (version !== suggestionVersion) return;
  const data = response.value?.week === roster.value?.nfl_week ? response.value || {} : {};
  state.comparisonWeek = roster.value?.nfl_week;
  state.shopRoster = roster.value?.my_team.players || [];
  state.comparisonSlots = data.comparison_slots || [];
  renderStartSitPicker();
  state.requestedPosition = null;
  if (!roster.value) {
    const why = roster.reason && roster.reason.message ? roster.reason.message : "Couldn’t load your players.";
    $("#startsit-roster-picker").replaceChildren(retryBox(why, loadStartSitTab));
  }
}

function loadSuggestionIntoCompare(starterId, benchId) {
  const pair = [starterId, benchId].map((id) => state.shopRoster.find((p) => p.player_id === id));
  const {playable, options} = comparisonChoices(state.shopRoster, state.comparisonSlots || []);
  const slot = pair.every(Boolean) && options.find((group) => pair.every((p) => playable.includes(p) && group.includes(p.position)));
  if (!slot) return showToast("This pair is no longer eligible. Refresh your roster.");
  state.startsit = pair.map((p) => ({...p, opp: ""}));
  renderStartSitPicker();
  runStartSit(true);
}

function initStartSit() {
  initSSScoringToggle();
}

function initSSScoringToggle() {
  $("#ss-scoring-toggle").addEventListener("change", (event) => {
    state.scoring = event.target.value;
    saveScoring();
    $("#scoring-select").value = state.scoring;
    loadStartSitSuggestions(SSTeam.load());
  });
}

// --------------------------------------------------------------- trade ----
function renderTradeChips(side) {
  const listKey = side === "a" ? "tradeA" : "tradeB";
  const row = $(`#trade-${side}-chips`);
  row.innerHTML = "";
  state[listKey].forEach((p) => {
    const chip = el("div", "chip");
    chip.innerHTML = `<img ${headshotAttrs(p)} alt="">
      <span>${playerNameHtml(p)}</span><button class="chip-x" aria-label="Remove ${esc(p.player_display_name)}">✕</button>`;
    chip.querySelector(".chip-x").addEventListener("click", () => {
      state[listKey] = state[listKey].filter((x) => x.player_id !== p.player_id);
      renderTradeChips(side);
    });
    row.appendChild(chip);
  });
  if (!state[listKey].length) row.textContent = side === "a" ? "Choose from your roster" : "Choose from their roster";
  $(`#trade-${side}-roster`).querySelectorAll(".trade-roster-row").forEach((item) => {
    const picked = state[listKey].some((p) => p.player_id === item.dataset.pid);
    item.classList.toggle("selected", picked);
    item.setAttribute("aria-pressed", String(picked));
    item.querySelector(".check").textContent = picked ? "✓" : "";
  });
  tradeAnalysisVersion++;
  $("#trade-results").replaceChildren();
  $("#trade-analyze").disabled = !(state.tradeA.length && state.tradeB.length && state.tradeOpponentRosterId != null);
  updateFindMatch();
}

// ---- Trade analysis: value + real roster-needs recommendation, animated. ----
const TRADE_TIER_META = {
  great: { label: "Great Trade", css: "tier-great", icon: "🔥" },
  smart: { label: "Smart Move", css: "tier-great", icon: "🎯" },
  good_value: { label: "Good Value", css: "tier-good", icon: "📈" },
  worth_it: { label: "Worth It", css: "tier-good", icon: "✅" },
  fair: { label: "Fair", css: "tier-fair", icon: "⚖️" },
  questionable: { label: "Questionable", css: "tier-questionable", icon: "🤔" },
  good_value_bad_fit: { label: "Mixed Bag", css: "tier-questionable", icon: "🔀" },
  bad_value: { label: "Bad Value", css: "tier-bad", icon: "📉" },
  bad: { label: "Avoid", css: "tier-bad", icon: "⛔" },
};

// Animates a number counting up (or down, for a negative target) from 0 to
// its final value with an ease-out curve — the "cool" reveal for the value
// numbers, not just a static digit appearing.
function countUp(node, target, { decimals = 1, signed = false, duration = 800 } = {}) {
  const start = performance.now();
  const sign = signed && target > 0 ? "+" : "";
  if (prefersReducedMotion) { node.textContent = (target < 0 ? "" : sign) + target.toFixed(decimals); return; }
  function frame(now) {
    const t = Math.min(1, (now - start) / duration);
    const eased = 1 - Math.pow(1 - t, 3);
    const val = target * eased;
    node.textContent = (target < 0 ? "" : sign) + val.toFixed(decimals);
    if (t < 1) requestAnimationFrame(frame);
    else node.textContent = (target < 0 ? "" : sign) + target.toFixed(decimals);
  }
  requestAnimationFrame(frame);
}

// Need multiplier (0.82 deep .. 1.0 set .. 1.25 real need) -> a 20-100%
// bar fill and a red/amber/green urgency class, same idea as the Start/Sit
// tier badges elsewhere in this app.
function needBarPct(mult) {
  const clamped = Math.max(0.82, Math.min(1.25, mult));
  return Math.round(((clamped - 0.82) / (1.25 - 0.82)) * 80 + 20);
}
function needBarClass(mult) {
  if (mult >= 1.25) return "need-high";
  if (mult >= 1.0) return "need-mid";
  return "need-low";
}

function needBarsHtml(needs, touchedPositions) {
  return POSITIONS.map((pos) => {
    const mult = needs?.[pos];
    if (mult == null) return "";
    const touched = touchedPositions.has(pos) ? " touched" : "";
    return `<div class="need-bar${touched}" title="${pos}: ${mult >= 1.25 ? "real need" : mult >= 1.0 ? "adequately filled" : "already deep"}">
      <span class="need-bar-label">${pos}</span>
      <span class="need-bar-track"><span class="need-bar-fill ${needBarClass(mult)}" data-pct="${needBarPct(mult)}"></span></span>
    </div>`;
  }).join("");
}

// A side's give-package can span positions, so there's no one "correct"
// accent — pick a priority order (QB/DEF/K read as the headline decision
// on a side; a pure skill-position side falls back to acc-skill) rather
// than tagging nothing at all. Delegates the actual position->class
// mapping to the same posAccentClass() the player-modal header already uses.
function sideAccentClass(touchedPositions) {
  if (!touchedPositions.size) return "";
  if (touchedPositions.has("QB")) return posAccentClass("QB");
  if (touchedPositions.has("DEF")) return posAccentClass("DEF");
  if (touchedPositions.has("K")) return posAccentClass("K");
  return posAccentClass([...touchedPositions][0]); // any remaining position is RB/WR/TE -> acc-skill anyway
}

function tradeSideCardHtml(sideKey, rec, teamName, touchedPositions, delayMs) {
  const meta = TRADE_TIER_META[rec.tier] || TRADE_TIER_META.fair;
  const label = sideKey === "side_a" ? "Side A" : "Side B";
  const accent = sideAccentClass(touchedPositions);
  return `<div class="tvc ${meta.css}${accent ? ` ${accent}` : ""}" style="animation-delay:${delayMs}ms">
    <div class="tvc-header">
      <span class="tvc-side-label">${esc(label)}${teamName ? ` · ${esc(teamName)}` : ""}</span>
      <span class="trade-tier-badge ${meta.css}"><span class="tvc-icon">${meta.icon}</span>${esc(meta.label)}</span>
    </div>
    <div class="tvc-net">
      <span class="tvc-net-num ${rec.net_value < 0 ? "neg" : "pos"}" data-target="${rec.net_value}"></span>
      <span class="tvc-net-lbl">net value</span>
    </div>
    <div class="tvc-reason">${esc(rec.reason)}</div>
    <div class="tvc-needs-label">Roster needs right now</div>
    <div class="tvc-needs">${needBarsHtml(rec.needs, touchedPositions)}</div>
    <div class="need-legend"><span><i class="need-high"></i>Real need</span><span><i class="need-mid"></i>Filled</span><span><i class="need-low"></i>Already deep</span><span class="muted">outlined = in this trade</span></div>
  </div>`;
}

function tradePlayerCardHtml(p) {
  if (p.error) return `<div class="tp-row"><span class="tp-name">${esc(p.player_id)}: ${esc(p.error)}</span></div>`;
  return `<div class="tp-row">
    <div class="tp-name">${playerNameHtml(p)}<small>${esc(p.position)} · PVS ${FMT.d1(p.SCORE)}</small></div>
    <div class="tp-val"><b>${FMT.d1(p.value)}</b><small>value</small></div>
  </div>`;
}

// ------------------------------------------------------ trade verdicts ----
// The trade engine's verdict (engine/trade_engine.py), shared by the Trade
// Analyzer and every Trade Finder card.
const TV_STATUS = {
  APPROVED: ["tv-ok", "Realistic"],
  MODIFICATION_REQUIRED: ["tv-warn", "Needs a tweak"],
  VETOED: ["tv-bad", "Dead on arrival"],
};
const TV_GATES = [
  ["tier_break_passed", "Tier break", "A tier-1 player can't be bought with lesser pieces."],
  ["lineup_delta_passed", "Both lineups improve", "They gain 1.5+ starting PPG and you gain 0.5+."],
  ["fairness_passed", "Fairness index", "Within 95-105 is even; 85-94 only with a big need on their side; 106-115 only to land a tier-1 player."],
  ["roster_fit_passed", "Roster fit", "Extra players are covered by cutting bench players, never starters."],
  ["incentive_passed", "Their incentives", "Contenders don't sell studs for depth; only struggling teams sell a tier-1 player for two pieces."],
  ["insult_passed", "Not an insult", "Asking for their best player means sending back at least 85% of his value."],
  ["bye_passed", "Bye-week safe", "The trade can't leave them with an empty starting slot in an upcoming bye week."],
];
const TV_SCRIPTS = [
  ["casual_manager", "Casual manager"], ["quantitative_analyst", "Numbers person"],
  ["skeptical_manager", "Skeptic"], ["desperate_manager", "Desperate team"],
];

function tvFairnessScale(fi) {
  const lo = 70, hi = 130;
  const pos = Math.max(0, Math.min(100, ((fi - lo) / (hi - lo)) * 100));
  const zone = (a, b, cls) => `<i class="${cls}" style="left:${((a - lo) / (hi - lo)) * 100}%;width:${((b - a) / (hi - lo)) * 100}%"></i>`;
  return `<div class="tv-fi">
    <div class="tv-fi-bar">${zone(85, 95, "z-near")}${zone(95, 105, "z-fair")}${zone(105, 115, "z-near")}<b style="left:${pos}%"></b></div>
    <div class="tv-fi-labels"><span>you underpay</span><span>even</span><span>you overpay</span></div>
  </div>`;
}

// Compact (Trade Finder cards): grade, odds and the three numbers, plus anything that failed. Full (builder and the
// breakdown modal): the same on top, with the working, the passed checks and the messages one tap further down.
function tradeVerdictHtml(ev, compact) {
  if (!ev) return "";
  const v = ev.verdict, q = ev.quantitative_breakdown, d = ev.team_impact_diagnostics;
  const [cls, label] = TV_STATUS[v.status] || ["", v.status];
  const failed = [], passed = [];
  TV_GATES.forEach(([k, name, tip]) => {
    if (ev.gate_audit[k] === null) passed.push(`<span class="tv-gate skip" title="Not required for a dead-even trade: it can be fair without moving either lineup.">– ${name} (not required)</span>`);
    else if (ev.gate_audit[k] === false) failed.push(`<span class="tv-gate fail" title="${esc(tip)}">✕ ${name}</span>`);
    else passed.push(`<span class="tv-gate pass" title="${esc(tip)}">✓ ${name}</span>`);
  });
  const stat = (name, value, down, unit) => `<div><span class="tv-k">${name}</span><b class="${down === null ? "" : down ? "neg" : "pos"}">${value}</b>${unit ? `<small>${unit}</small>` : ""}</div>`;
  const head = `<div class="tv-head">
      <div class="tv-grade ${cls}">${esc(v.fairness_grade)}</div>
      <div class="tv-head-main">
        <span class="tv-status ${cls}">${label}</span><span class="tv-prob"><b>${v.acceptance_probability_pct}%</b> estimated acceptance</span>
      </div>
    </div>`;
  const nums = `<div class="tv-nums">
      ${stat("Your lineup", esc(q.user_starting_delta_ppg), q.user_starting_delta_ppg.startsWith("-"), "PPG")}
      ${stat("Their lineup", esc(q.opponent_starting_delta_ppg), q.opponent_starting_delta_ppg.startsWith("-"), "PPG")}
      ${stat("Fairness", Math.round(q.fairness_index), null, "")}
    </div>`;
  const problems = failed.length ? `<div class="tv-gates">${failed.join("")}</div>` : "";
  if (compact) {
    return `<div class="tv tv-compact">${head}${nums}${v.status === "APPROVED" ? "" : `<div class="tv-summary">${esc(v.summary_reason)}</div>`}${problems}</div>`;
  }
  const model = (q.acceptance_model || []).map((m) => `<li><span>${esc(m.factor)}</span><b class="${m.points >= 0 ? "pos" : "neg"}">${m.points > 0 && m !== q.acceptance_model[0] ? "+" : ""}${m.points}</b></li>`).join("");
  const scripts = TV_SCRIPTS.map(([k, name]) => ev.negotiation_scripts?.[k] ? `<div class="tv-script">
      <div class="tv-script-h"><span>${name}</span><button type="button" class="tv-copy" data-copy="${esc(ev.negotiation_scripts[k])}">Copy</button></div>
      <p>${esc(ev.negotiation_scripts[k])}</p></div>` : "").join("");
  const drops = [q.opponent_drop_candidate && `They'd drop ${esc(q.opponent_drop_candidate.name)} (value ${FMT.d1(q.opponent_drop_candidate.value_lost)})`,
    q.user_drop_candidate && `You'd drop ${esc(q.user_drop_candidate.name)} (value ${FMT.d1(q.user_drop_candidate.value_lost)})`].filter(Boolean);
  const fold = (title, inner) => `<details class="tv-more"><summary>${title}</summary>${inner}</details>`;
  return `<div class="tv">${head}<div class="tv-summary">${esc(v.summary_reason)}</div>${nums}${tvFairnessScale(q.fairness_index)}${problems}
    <div class="tv-cols">
      <div><div class="tv-k">For you</div><p>${esc(d.user_roster_pros)}</p><p class="muted">${esc(d.user_roster_cons)}</p></div>
      <div><div class="tv-k">${v.status === "APPROVED" ? "Why they'd accept" : "Their side"}</div><p>${esc(d.opponent_rationale)}</p></div>
    </div>
    ${scripts ? fold("Messages you can send", `<div class="tv-scripts">${scripts}</div>`) : ""}
    ${passed.length ? fold(`Other checks (${passed.length})`, `<div class="tv-gates">${passed.join("")}</div>`) : ""}
    ${fold("How this was worked out", `<div class="tv-cols">
      <div><div class="tv-k">Package math</div><p class="tv-mono">You give ${FMT.d1(q.you_give_effective_value)} · you get ${FMT.d1(q.you_get_effective_value)} (effective chart value)<br>Raw gap ${esc(q.raw_value_gap)} · package-adjusted ${esc(q.package_adjusted_gap)}${drops.length ? `<br>${drops.join("<br>")}` : ""}</p></div>
      <div><div class="tv-k">Acceptance estimate</div><ul class="tv-model">${model}</ul><div class="tv-foot">A transparent estimate from these factors, not a measured rate.</div></div>
    </div>`)}
    ${ev.note ? `<div class="tv-foot">${esc(ev.note)}</div>` : ""}</div>`;
}

function wireTradeVerdict(root) {
  root.querySelectorAll(".tv-copy").forEach((b) => b.addEventListener("click", async () => {
    try { await navigator.clipboard.writeText(b.dataset.copy); b.textContent = "Copied"; }
    catch (e) { b.textContent = "Copy failed"; }
    setTimeout(() => { b.textContent = "Copy"; }, 1500);
  }));
}

function renderTradeAnalysis(data) {
  const results = $("#trade-results");
  const rec = data.recommendation;
  const aTouched = new Set(data.side_a.players.filter((p) => p.position).map((p) => p.position));
  const bTouched = new Set(data.side_b.players.filter((p) => p.position).map((p) => p.position));

  let html = `<div class="trade-analysis">
    ${data.evaluation ? tradeVerdictHtml(data.evaluation, false) : ""}
    <div class="trade-hero"${data.evaluation ? ' style="display:none"' : ""}>
      <div class="trade-hero-value-row">
        <div class="thv-side">
          <div class="thv-label">You send</div>
          <div class="thv-num" data-target="${data.side_a.total_value}"></div>
        </div>
        <div class="thv-vs">⇄</div>
        <div class="thv-side">
          <div class="thv-label">You receive</div>
          <div class="thv-num" data-target="${data.side_b.total_value}"></div>
        </div>
      </div>
      ${rec ? `<div class="trade-hero-headline">${esc(rec.headline)}</div>` : `<div class="trade-hero-headline muted">Sign in with a connected league to see a needs-aware recommendation, not just point totals.</div>`}
    </div>`;

  const needs = rec ? `<div class="trade-verdict-cards">
      ${tradeSideCardHtml("side_a", rec.side_a, state.tradeTeamA?.team_name, aTouched, 80)}
      ${tradeSideCardHtml("side_b", rec.side_b, state.tradeTeamB?.team_name, bTouched, 200)}
    </div>` : "";

  const column = (title, side) => `<div><div class="tv-k">${title}</div>${side.players.map(tradePlayerCardHtml).join("")}</div>`;
  html += `<div class="trade-players-compare">
    ${column("You send", data.side_a)}${column("You receive", data.side_b)}
  </div>`;
  if (needs) html += `<details class="tv-more trade-needs"${data.evaluation ? "" : " open"}><summary>Roster needs for both teams</summary>${needs}</details>`;
  html += `</div>`;

  results.innerHTML = html;
  wireTradeVerdict(results);

  // Kick off the count-up + bar-fill animations now that the nodes exist.
  results.querySelectorAll(".thv-num[data-target]").forEach((node) => countUp(node, Number(node.dataset.target)));
  results.querySelectorAll(".tvc-net-num[data-target]").forEach((node) => countUp(node, Number(node.dataset.target), { signed: true }));
  requestAnimationFrame(() => {
    results.querySelectorAll(".need-bar-fill[data-pct]").forEach((node) => { node.style.width = node.dataset.pct + "%"; });
  });
}

let tradeAnalysisVersion = 0;
// "Analyze trade" lands on the shared verdict screen, the same one the finder and the alerts use.
function runTrade() {
  openTradeVerdict({ give: state.tradeA, get: state.tradeB, opponentRosterId: state.tradeOpponentRosterId, partner: state.tradeTeamB?.team_name,
    source: "builder", labels: ["You send", "You receive"], canEdit: true, canCounter: true });
}

// Split-screen roster builder: your own roster (fixed) on one side, any
// other team in the league (switchable) on the other — click a player on
// either side to add them to that side's trade package.
function tradeRosterRowHtml(p, selected) {
  return `<div class="trade-roster-row kbd-click${selected ? " selected" : ""}" data-pid="${esc(p.player_id)}" role="button" tabindex="0" aria-pressed="${selected}">
    <img ${headshotAttrs(p)} alt="">
    <div>
      <div class="name">${playerNameHtml(p)}</div>
      <div class="meta">${esc(p.position)}</div>
    </div>
    <span class="proj-num">${FMT.d1(p.PROJ)}</span>
    <span class="check">${selected ? "✓" : ""}</span>
  </div>`;
}

function renderTradeRosterList(containerSel, players, side) {
  const listKey = side === "a" ? "tradeA" : "tradeB";
  const container = $(containerSel);
  if (!players.length) { container.innerHTML = `<div class="empty">No players found on this roster.</div>`; return; }
  container.innerHTML = players.map((p) => tradeRosterRowHtml(p, state[listKey].some((x) => x.player_id === p.player_id))).join("");
  container.querySelectorAll(".trade-roster-row").forEach((row) => {
    row.addEventListener("click", () => {
      const pid = row.dataset.pid;
      const p = players.find((x) => x.player_id === pid);
      const already = state[listKey].some((x) => x.player_id === pid);
      if (already) {
        state[listKey] = state[listKey].filter((x) => x.player_id !== pid);
      } else {
        state[listKey].push(p);
      }
      row.classList.toggle("selected");
      row.setAttribute("aria-pressed", String(row.classList.contains("selected")));
      row.querySelector(".check").textContent = row.classList.contains("selected") ? "✓" : "";
      renderTradeChips(side);
    });
  });
}

let tradeVersion = 0;
let tradeTeams = null;
function selectTradeTool(tool) {
  $("#tab-trade").dataset.tool = tool;
  $("#trade-tabs").querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.tool === tool)));
}

function openTradeTools() {
  const connected = !!(state.user && activeTeam());
  $("#trade-tabs").hidden = !connected;
  $("#trade-analyzer-gate").style.display = connected ? "none" : "";
  $("#trade-analyzer-body").style.display = connected ? "" : "none";
  $("#trade-finder-block").style.display = connected ? "" : "none";
  $("#trade-activity-block").style.display = connected ? "" : "none";
  tradeVersion++;
  tradeAnalysisVersion++;
  tradeTeams = null;
  closeTradeVerdict();
  selectTradeTool("finder");
  if (!connected) return;
  loadTradeFinder();
  $(".tf-choose").open = !!state.shopSelected.size && !state.tradeWant;
  loadTradeAlerts();
  if (tradeHub.pendingAlert != null) consumePendingTradeAlert();
}

async function loadTradeAnalyzer(offer) {
  const version = ++tradeVersion;
  const select = $("#trade-opponent-select");
  tradeAnalysisVersion++;
  $("#trade-results").replaceChildren();
  $("#trade-analyze").disabled = true;
  select.disabled = true;
  for (const side of ["a","b"]) {
    $(`#trade-${side}-roster`).innerHTML = '<div class="loading">Loading roster…</div>';
    $(`#trade-${side}-chips`).textContent = "Loading…";
  }
  try {
    const data = tradeTeams || await api("/api/trade/teams");
    if (version !== tradeVersion) return;
    tradeTeams = data;
    const partners = data.teams.filter((t) => String(t.roster_id) !== String(data.my_roster_id));
    const id = offer?.opponent_roster_id ?? state.tradeOpponentRosterId ?? partners[0]?.roster_id;
    select.innerHTML = partners.map((t) => `<option value="${esc(t.roster_id)}">${esc(t.team_name)}</option>`).join("");
    select.value = String(id);
    select.disabled = !partners.length;
    if (!select.value) throw new Error("Choose an available trade partner.");
    const roster = (rid) => api(`/api/trade/roster?roster_id=${encodeURIComponent(rid)}${scoringQS()}`);
    const [mine, theirs] = await Promise.all([roster(data.my_roster_id), roster(id)]);
    if (version !== tradeVersion) return;
    const match = (list, selected) => list.filter((p) => selected.some((x) => x.player_id === p.player_id));
    const give = match(mine.players, offer?.you_give || state.tradeA);
    const get = match(theirs.players, offer?.you_get || state.tradeB);
    if (offer && (give.length !== offer.you_give.length || get.length !== offer.you_get.length)) {
      throw new Error("The rosters changed. Run Trade Finder again.");
    }
    state.tradeA = give;
    state.tradeB = get;
    state.tradeTeamA = mine;
    state.tradeTeamB = theirs;
    state.tradeOpponentRosterId = id;
    renderTradeRosterList("#trade-a-roster", mine.players, "a");
    renderTradeRosterList("#trade-b-roster", theirs.players, "b");
    renderTradeChips("a");
    renderTradeChips("b");
    fillQuickEntry();
  } catch (err) {
    if (version !== tradeVersion) return;
    $("#trade-a-roster").textContent = err.message;
    $("#trade-b-roster").replaceChildren();
    $("#trade-a-chips").textContent = "Roster unavailable";
    $("#trade-b-chips").textContent = "Roster unavailable";
    $("#trade-results").innerHTML = '<button type="button" class="pill">Retry</button>';
    $("#trade-results button").onclick = () => loadTradeAnalyzer(offer);
  }
}

function selectTradeSide(side) {
  $(".trade-columns").dataset.side = side;
  $("#trade-sides").querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.side === side)));
}

function initTrade() {
  $("#trade-tabs").querySelectorAll("button").forEach((b) => b.onclick = () => {
    if (b.getAttribute("aria-pressed") === "true") return;
    closeTradeVerdict();
    selectTradeTool(b.dataset.tool);
    if (b.dataset.tool === "builder") loadTradeAnalyzer();
    if (b.dataset.tool === "activity") loadTradeActivity();
  });
  $("#trade-find-match").addEventListener("click", () => {
    const partner = state.tradeTeamB?.team_name || "your partner";
    runConstrainedFinder({ give: tradePids(state.tradeA), want: tradePids(state.tradeB), target: state.tradeOpponentRosterId,
      title: `Completing your deal with ${partner}` });
  });
  ["a", "b"].forEach((side) => {
    const input = $(`#trade-quick-${side}`);
    input.addEventListener("change", () => quickAdd(side));
    input.addEventListener("keydown", (e) => { if (e.key === "Enter") { e.preventDefault(); quickAdd(side); } });
  });
  $("#trade-enter-sent").addEventListener("click", () => {
    closeTradeVerdict(); selectTradeTool("builder"); loadTradeAnalyzer();
    $("#trade-quick").scrollIntoView({ behavior: reducedMotion() ? "auto" : "smooth", block: "center" });
    setTimeout(() => $("#trade-quick-b")?.focus(), 350);
  });
  $("#trade-mark-read").addEventListener("click", () => markTradeAlertsRead("all"));
  $("#trade-sides").querySelectorAll("button").forEach((b) => b.onclick = () => selectTradeSide(b.dataset.side));
  $("#trade-opponent-select").onchange = (e) => {
    state.tradeOpponentRosterId = e.target.value;
    state.tradeB = [];
    selectTradeSide("b");
    loadTradeAnalyzer();
  };
  $("#trade-analyze").addEventListener("click", runTrade);
  $("#trade-analyzer-gate-btn")?.addEventListener("click", goToLeagueConnect);
  $("#startsit-gate-btn")?.addEventListener("click", goToLeagueConnect);   // this button had no handler at all
}

// ============================================================ TRADE HUB ====
// One destination for every trade: "Analyze a trade" (the builder, or a trade a friend sent you), "Find a trade" (the
// finder) and "Trade activity" (the league's trades and any offers that involve you). All three end on ONE verdict
// screen (#trade-verdict), which can send the trade back to the builder or ask the finder for a counter, so the
// builder and the finder work as one tool. Alerts come from /api/trade/alerts (engine/trade_alerts.py).
const tradeHub = { alerts: [], unread: 0, available: true, note: "", loadedAt: 0, verdictVersion: 0, last: null, pendingAlert: null, poll: null };
const TRADE_BANNER_KEY = "tradeBannerDismissed";

function tradePids(list) { return (list || []).map((p) => p.player_id).filter(Boolean); }
function tradeDismissed() { try { return JSON.parse(localStorage.getItem(TRADE_BANNER_KEY) || "[]"); } catch (e) { return []; } }

function closeTradeVerdict() {
  tradeHub.verdictVersion++;
  const host = $("#trade-verdict");
  if (host) { host.hidden = true; host.replaceChildren(); }
  const tab = $("#tab-trade");
  if (tab) delete tab.dataset.view;
}

function tvsPlayersHtml(list) {
  return list.length ? list.map(tradePlayerCardHtml).join("") : `<div class="muted small">No valued players</div>`;
}

function suggestionToCtx(s) {
  return { give: s.you_give, get: s.you_get, opponentRosterId: s.opponent_roster_id, partner: s.opponent_team_name, source: "finder",
    labels: ["You send", "You receive"], canEdit: true, canCounter: true };
}

// The shared verdict screen. `ctx`: {give, get} (players or alert items), opponentRosterId, partner, labels, source
// ("builder" | "finder" | "alert"), canEdit, canCounter, valueOnly, unvalued, alertId, title, leagueName.
async function openTradeVerdict(ctx) {
  const version = ++tradeHub.verdictVersion;
  tradeHub.last = ctx;
  const host = $("#trade-verdict");
  $("#tab-trade").dataset.view = "verdict";
  host.hidden = false;
  const labels = ctx.labels || ["You send", "You receive"];
  host.innerHTML = `<div class="tvs"><div class="tvs-bar"><button type="button" class="pill" data-tvs="back">← Back</button>
    <span class="tvs-kicker">TRADE VERDICT${ctx.partner ? ` // ${esc(ctx.partner)}` : ""}</span></div>
    <div class="trade-analyzing"><div class="trade-scan-bar"></div><span>Running the numbers…</span></div></div>`;
  host.querySelector('[data-tvs="back"]').addEventListener("click", closeTradeVerdict);
  window.scrollTo({ top: 0, behavior: reducedMotion() ? "auto" : "smooth" });
  const body = { side_a: tradePids(ctx.give), side_b: tradePids(ctx.get), scoring: scoringDict() };
  if (ctx.opponentRosterId != null && !ctx.valueOnly) body.opponent_roster_id = Number(ctx.opponentRosterId);
  try {
    if (!body.side_a.length || !body.side_b.length) throw new Error("This trade only moves picks or players we can't value yet, so there is no verdict to show.");
    const data = await api("/api/trade", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
    if (version !== tradeHub.verdictVersion) return;
    renderTradeVerdict(host, ctx, data, labels);
  } catch (e) {
    if (version !== tradeHub.verdictVersion) return;
    host.querySelector(".trade-analyzing").replaceWith(retryBox(e.message, () => openTradeVerdict(ctx)));
  }
}

// Who is who on the verdict screen, always from the labels the screen shows: "You send / You receive" for the user's own
// trade, "<Team> sends / <Team> receives" for someone else's.
function tvReceiver(ctx, labels) { return /^You /.test(labels[1]) ? "You come" : `${labels[1].replace(/ receives$/, "")} comes`; }
function tvSender(ctx, labels) { return /^You /.test(labels[0]) ? "You give" : `${labels[0].replace(/ sends$/, "")} gives`; }
function tvNetNote(labels) { return /^You /.test(labels[1]) ? "net rest-of-season value to you" : `net rest-of-season value to ${labels[1].replace(/ receives$/, "")}`; }

function renderTradeVerdict(host, ctx, data, labels) {
  const ev = data.evaluation, q = ev?.quantitative_breakdown;
  const a = data.side_a, b = data.side_b;
  // Rest-of-season value (the engine's own value, real numbers): what goes out vs what comes in.
  const net = Math.round((b.total_value - a.total_value) * 10) / 10;
  const mx = Math.max(a.total_value, b.total_value, 1);
  let cls, label, grade, sub;
  if (ev) {
    [cls, label] = TV_STATUS[ev.verdict.status] || ["", ev.verdict.status];
    grade = ev.verdict.fairness_grade;
    sub = `<b>${ev.verdict.acceptance_probability_pct}%</b> estimated acceptance`;
  } else if (Math.abs(net) < 1.5) {
    [cls, label, grade, sub] = ["tv-ok", "Even on value", "≈", "Within 1.5 value of dead even"];
  } else if (net > 0) {
    [cls, label, grade, sub] = ["tv-ok", `${esc(tvReceiver(ctx, labels))} out ahead`, "+", `Rest-of-season value ${net > 0 ? "+" : ""}${FMT.d1(net)}`];
  } else {
    [cls, label, grade, sub] = ["tv-warn", `${esc(tvSender(ctx, labels))} up value`, "−", `Rest-of-season value ${FMT.d1(net)}`];
  }
  const winNow = q
    ? `<div class="tvs-stat"><span class="tv-k">Your lineup</span><b class="${q.user_starting_delta_ppg.startsWith("-") ? "neg" : "pos"}">${esc(q.user_starting_delta_ppg)}</b><small>PPG</small></div>
       <div class="tvs-stat"><span class="tv-k">Their lineup</span><b class="${q.opponent_starting_delta_ppg.startsWith("-") ? "neg" : "pos"}">${esc(q.opponent_starting_delta_ppg)}</b><small>PPG</small></div>`
    : `<div class="tvs-na">${ctx.source === "alert" ? "Win-now needs your starting lineup, so it is shown for trades built with your team." : "Win-now needs a connected Sleeper league and a partner team. Build or find a trade with one of your leaguemates to see the lineup change."}</div>`;
  const unvalued = (ctx.unvalued || []).length ? `<div class="tvs-foot">Not valued: ${ctx.unvalued.map(esc).join(", ")}.</div>` : "";
  // Part of this trade has no value on file, so the numbers cover only the rest of it: say that instead of a confident call.
  if ((ctx.unvalued || []).length) {
    const n = ctx.unvalued.length;
    [cls, label, grade, sub] = ["tv-warn", `Partial read: ${n} ${n === 1 ? "asset isn't" : "assets aren't"} valued`, "?", "The numbers below cover only the players we can value"];
  }
  // The engine's fairness index is on the trade chart; the bars are rest-of-season value. When they point opposite ways, say so.
  const fiNow = q?.fairness_index;
  const chartSays = fiNow == null ? 0 : fiNow > 105 ? -1 : fiNow < 95 ? 1 : 0;
  const rosSays = net > 1.5 ? 1 : net < -1.5 ? -1 : 0;
  const disagree = ev && chartSays && rosSays && chartSays !== rosSays && labels[0] === "You send"
    ? `<div class="tvs-why">The trade chart and the rest-of-season numbers point opposite ways here: the chart prices market value, the bars below are this season's production.</div>` : "";
  const hasEngine = ctx.opponentRosterId != null && !ctx.valueOnly;
  const actions = [];
  if (ctx.canEdit && ctx.opponentRosterId != null) actions.push(`<button type="button" class="secondary-btn" data-tvs="edit">Edit in builder</button>`);
  if (ctx.canEdit && ctx.opponentRosterId != null) actions.push(`<button type="button" class="secondary-btn" data-tvs="more">More options from the finder</button>`);
  host.innerHTML = `<div class="tvs">
    <div class="tvs-bar"><button type="button" class="pill" data-tvs="back">← Back</button>
      <span class="tvs-kicker">TRADE VERDICT${ctx.partner ? ` // ${esc(ctx.partner)}` : ""}${ctx.leagueName ? ` // ${esc(ctx.leagueName)}` : ""}</span></div>
    ${ctx.title ? `<div class="tvs-title">${esc(ctx.title)}</div>` : ""}
    <div class="tvs-hero ${cls}">
      <div class="tvs-grade">${esc(grade)}</div>
      <div class="tvs-hero-main"><div class="tvs-label">${label}</div><div class="tvs-sub">${sub}</div>
        ${ev ? `<div class="tvs-why">${esc(ev.verdict.summary_reason)}</div>${disagree}` : (data.recommendation ? `<div class="tvs-why">${esc(data.recommendation.headline)}</div>` : "")}</div>
    </div>
    <div class="tvs-grid">
      <section class="tvs-panel"><h3>Win now</h3><div class="tvs-stats">${winNow}</div></section>
      <section class="tvs-panel"><h3>Rest of season</h3>
        <div class="tvs-ros">
          <div class="tvs-bar-row"><span>${esc(labels[0])}</span><div class="tvs-track"><i style="width:0" data-w="${(a.total_value / mx * 100).toFixed(1)}"></i></div><b class="thv-num" data-target="${a.total_value}"></b></div>
          <div class="tvs-bar-row"><span>${esc(labels[1])}</span><div class="tvs-track get"><i style="width:0" data-w="${(b.total_value / mx * 100).toFixed(1)}"></i></div><b class="thv-num" data-target="${b.total_value}"></b></div>
          <div class="tvs-net ${net > 0 ? "pos" : net < 0 ? "neg" : ""}">${net > 0 ? "+" : ""}${FMT.d1(net)} <small>${esc(tvNetNote(labels))}</small></div>
        </div></section>
    </div>
    <div class="trade-players-compare"><div><div class="tv-k">${esc(labels[0])}</div>${tvsPlayersHtml(a.players)}</div><div><div class="tv-k">${esc(labels[1])}</div>${tvsPlayersHtml(b.players)}</div></div>
    ${unvalued}
    ${ctx.canCounter && hasEngine ? `<section class="tvs-panel tvs-counter" id="tvs-counter"><h3>Counter</h3><div class="trade-analyzing"><div class="trade-scan-bar"></div><span>Asking the finder for a counter…</span></div></section>` : ""}
    ${ev ? `<details class="tv-more"><summary>Full engine breakdown</summary>${tradeVerdictHtml(ev, false)}</details>` : ""}
    ${actions.length ? `<div class="tvs-actions">${actions.join("")}</div>` : ""}
    <div class="tvs-foot">Values are the engine's rest-of-season numbers; the acceptance chance is an estimate from the listed factors, not a measured rate.</div>
  </div>`;
  host.querySelector('[data-tvs="back"]').addEventListener("click", closeTradeVerdict);
  host.querySelector('[data-tvs="edit"]')?.addEventListener("click", () => {
    closeTradeVerdict();
    loadTradeIntoBuilder({ opponent_roster_id: ctx.opponentRosterId, you_give: ctx.give, you_get: ctx.get });
  });
  host.querySelector('[data-tvs="more"]')?.addEventListener("click", () => {
    runConstrainedFinder({ give: tradePids(ctx.give).slice(0, 2), want: [], target: ctx.opponentRosterId,
      title: `More ways to deal with ${ctx.partner || "this team"}` });
  });
  wireTradeVerdict(host);
  host.querySelectorAll(".thv-num[data-target]").forEach((n) => countUp(n, Number(n.dataset.target)));
  requestAnimationFrame(() => host.querySelectorAll(".tvs-track i[data-w]").forEach((i) => { i.style.width = i.dataset.w + "%"; }));
  if (ctx.canCounter && hasEngine) loadTradeCounter(host, ctx, ev);
}

// A counter is whatever the finder would send for the players in this trade: your side (up to two) and what you want
// (up to two) as constraints, partner fixed. Only suggestions that differ from the trade being judged are shown.
async function loadTradeCounter(host, ctx, ev) {
  const box = host.querySelector("#tvs-counter");
  if (!box) return;
  const give = tradePids(ctx.give), get = tradePids(ctx.get);
  const same = (s) => s.you_give.length === give.length && s.you_get.length === get.length &&
    s.you_give.every((p) => give.includes(p.player_id)) && s.you_get.every((p) => get.includes(p.player_id));
  const version = tradeHub.verdictVersion;
  try {
    if (give.length > 2 || get.length > 2) throw Object.assign(new Error("skip"), { skip: "The finder works with up to two players per side, so there is no counter for a bigger package." });
    const qs = [scoringQS().replace(/^&/, ""), ...give.map((g) => `give=${encodeURIComponent(g)}`), ...get.map((g) => `want=${encodeURIComponent(g)}`),
      `target_roster_id=${encodeURIComponent(ctx.opponentRosterId)}`].filter(Boolean).join("&");
    const data = await api(`/api/trade-finder?${qs}`);
    if (version !== tradeHub.verdictVersion) return;
    const alt = (data.suggestions || []).filter((s) => !same(s));
    const ok = ev?.verdict?.status === "APPROVED";
    if (!alt.length) {
      box.querySelector(".trade-analyzing").outerHTML = `<div class="muted">${ok ? "This already passes every check, and the finder has no better version for both sides." : "The finder has no version of this deal that passes every check for both sides. Try changing a player in the builder."}</div>`;
      return;
    }
    const s = alt[0];
    box.querySelector(".trade-analyzing").outerHTML = `<div class="tvs-counter-body">
      <div class="tvs-counter-k">${ok ? "Another version that works" : "The finder would counter with"}</div>
      <div class="ts-swap"><div class="ts-side"><b class="ll-kicker">You send</b>${playerChipsHtml(s.you_give)}</div><div class="ts-side"><b class="ll-kicker">You receive</b>${playerChipsHtml(s.you_get)}</div></div>
      ${tradeVerdictHtml(s.analysis, true)}
      <div class="tvs-actions"><button type="button" class="secondary-btn" data-counter="open">See this verdict</button><button type="button" class="secondary-btn" data-counter="edit">Edit in builder</button></div></div>`;
    box.querySelector('[data-counter="open"]').addEventListener("click", () => openTradeVerdict(suggestionToCtx(s)));
    box.querySelector('[data-counter="edit"]').addEventListener("click", () => { closeTradeVerdict(); loadTradeIntoBuilder(s); });
  } catch (e) {
    if (version !== tradeHub.verdictVersion) return;
    const holder = box.querySelector(".trade-analyzing");
    if (holder) holder.outerHTML = `<div class="muted">${esc(e.skip || "Couldn't reach the finder for a counter.")}</div>`;
  }
}

// The finder, told which players to keep (give) and which to land (want), with the partner fixed. Used by the builder's
// "Find a match" and the verdict's "More options".
async function runConstrainedFinder({ give, want, target, title }) {
  closeTradeVerdict();
  selectTradeTool("finder");
  state.tradeWant = null;
  const version = ++finderVersion;
  const results = $("#trade-finder-results");
  const head = `<div class="tf-acquire"><div><span class="tf-acquire-k">${esc(title)}</span></div>
    <button type="button" class="link-btn" id="tf-constraint-back">Back to builder</button></div>`;
  results.innerHTML = head + `<div class="trade-analyzing"><div class="trade-scan-bar"></div><span>Finding versions of this deal that pass every check…</span></div>`;
  $("#tf-constraint-back").addEventListener("click", () => { selectTradeTool("builder"); loadTradeAnalyzer(); });
  stillWorking(results.querySelector(".trade-analyzing span"));
  results.scrollIntoView({ behavior: reducedMotion() ? "auto" : "smooth", block: "start" });
  try {
    const qs = [scoringQS().replace(/^&/, ""), ...(give || []).map((g) => `give=${encodeURIComponent(g)}`), ...(want || []).map((g) => `want=${encodeURIComponent(g)}`),
      target != null ? `target_roster_id=${encodeURIComponent(target)}` : ""].filter(Boolean).join("&");
    const url = `/api/trade-finder?${qs}`;
    const data = await api(url);
    if (version !== finderVersion) return;
    const holder = results.querySelector(".trade-analyzing");
    if (!data.suggestions.length) {
      holder.outerHTML = `<div class="empty tf-empty">No version of this deal passes every check right now. Try one player fewer on a side, or change a player in the builder.</div>`;
      return;
    }
    holder.outerHTML = `<div id="tf-constraint-results"></div>`;
    renderTradeFinderResults($("#tf-constraint-results"), data, url, version);
  } catch (e) {
    if (version !== finderVersion) return;
    results.querySelector(".trade-analyzing").replaceWith(retryBox(e.message, () => runConstrainedFinder({ give, want, target, title })));
  }
}

function updateFindMatch() {
  const b = $("#trade-find-match");
  if (!b) return;
  const a = state.tradeA.length, g = state.tradeB.length;
  b.disabled = !(state.tradeOpponentRosterId != null && (a || g) && a <= 2 && g <= 2);
  b.title = a > 2 || g > 2 ? "The finder works with up to two players per side" : "Lock the players you want to give or get (up to two each) and the finder completes the deal";
}

// Quick entry for "a friend sent me this": type a name, it joins that side of the trade.
function fillQuickEntry() {
  const fill = (id, players) => { const dl = $(id); if (dl) dl.innerHTML = (players || []).map((p) => `<option value="${esc(p.player_display_name)}"></option>`).join(""); };
  fill("#trade-quick-a-list", state.tradeTeamA?.players);
  fill("#trade-quick-b-list", state.tradeTeamB?.players);
}
function quickAdd(side) {
  const input = $(`#trade-quick-${side}`);
  const name = input.value.trim().toLowerCase();
  if (!name) return;
  const pool = (side === "a" ? state.tradeTeamA : state.tradeTeamB)?.players || [];
  const hit = pool.find((p) => (p.player_display_name || "").toLowerCase() === name);
  if (!hit) return;
  const key = side === "a" ? "tradeA" : "tradeB";
  if (!state[key].some((p) => p.player_id === hit.player_id)) state[key].push(hit);
  input.value = "";
  renderTradeChips(side);
}

// ---- alerts: badge, banners, activity list ----
function tradeAlertIcon(kind) { return kind === "offer" ? "Offer" : kind === "my_trade" ? "Yours" : "League"; }

function renderTradeAlertUi() {
  const n = tradeHub.unread;
  const txt = n > 9 ? "9+" : String(n);
  const nav = $("#nav-trade-badge"), bn = $("#bn-trade-badge"), entry = $("#trade-activity-badge");
  if (nav) { nav.hidden = !n; nav.textContent = txt; nav.setAttribute("aria-label", `${n} new trade alert${n === 1 ? "" : "s"}`); }
  if (bn) { bn.hidden = !n; bn.textContent = txt; }
  if (entry) { entry.hidden = !n; entry.textContent = `${txt} new`; }
  const dismissed = new Set(tradeDismissed());
  const pick = tradeHub.alerts.filter((i) => i.unread && !dismissed.has(i.id)).sort((x, y) => (y.involves_me - x.involves_me) || (y.created_at - x.created_at))[0];
  document.querySelectorAll("[data-trade-banner]").forEach((b) => {
    if (!pick) { b.hidden = true; b.replaceChildren(); return; }
    b.hidden = false;
    b.className = `trade-banner${pick.involves_me ? " mine" : ""}`;
    b.innerHTML = `<span class="tb-dot" aria-hidden="true"></span><button type="button" class="tb-main" data-open="${pick.id}"><b>${esc(pick.title)}</b><span class="tb-text">${esc(pick.body)}</span><span class="tb-cta">View verdict</span></button>
      <button type="button" class="tb-x" aria-label="Dismiss trade alert" data-dismiss="${pick.id}">✕</button>`;
    b.querySelector(".tb-main").addEventListener("click", () => openTradeFromAlert(pick.id));
    b.querySelector(".tb-x").addEventListener("click", () => {
      try { localStorage.setItem(TRADE_BANNER_KEY, JSON.stringify([...tradeDismissed(), pick.id].slice(-50))); } catch (e) { /* storage off */ }
      renderTradeAlertUi();
    });
  });
  if ($("#tab-trade") && $("#tab-trade").dataset.tool === "activity") renderTradeActivity();
}

async function loadTradeAlerts(force) {
  if (!state.user || !activeTeam()) { Object.assign(tradeHub, { alerts: [], unread: 0 }); renderTradeAlertUi(); return; }
  if (!force && Date.now() - tradeHub.loadedAt < 60000) return;
  tradeHub.loadedAt = Date.now();
  try {
    const d = await api("/api/trade/alerts");
    if (!state.user) return;                  // signed out while this was in flight
    tradeHub.alerts = d.items || [];
    tradeHub.unread = d.unread || 0;
    tradeHub.available = d.available !== false;
    tradeHub.note = d.note || "";
    renderTradeAlertUi();
  } catch (e) { /* alerts are a bonus: stay quiet and try again next poll */ }
}

function startTradeAlerts() {
  loadTradeAlerts(true);
  if (!tradeHub.poll) {
    tradeHub.poll = setInterval(() => { if (!document.hidden) loadTradeAlerts(true); }, 5 * 60 * 1000);
    document.addEventListener("visibilitychange", () => { if (!document.hidden) loadTradeAlerts(); });
  }
}

async function markTradeAlertsRead(ids) {
  const all = ids === "all";
  // The badge counts every unread alert on the server, which can be more than the list holds: subtract, don't recount.
  let cleared = 0;
  tradeHub.alerts.forEach((i) => { if ((all || ids.includes(i.id)) && i.unread) { i.unread = false; cleared++; } });
  tradeHub.unread = all ? 0 : Math.max(0, tradeHub.unread - cleared);
  renderTradeAlertUi();
  try { await api("/api/trade/alerts/read", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(all ? { all: true } : { ids }) }); }
  catch (e) { /* the badge catches up on the next poll */ }
}

function alertToCtx(item) {
  const t = item.trade || {}, sides = t.sides || [];
  const mine = sides.find((s) => s.roster_id === t.my_roster_id);
  const other = sides.find((s) => s !== mine);
  const first = mine || sides[0], second = mine ? other : sides[1];
  const getItems = first ? first.receives : [], giveItems = second ? second.receives : (first ? first.gives : []);
  const valued = (xs) => xs.filter((x) => x.kind === "player" && x.gsis_id).map((x) => ({ player_id: x.gsis_id, player_display_name: x.name }));
  const skipped = (xs) => xs.filter((x) => !(x.kind === "player" && x.gsis_id)).map((x) => x.name);
  const team = activeTeam();
  const live = item.kind === "offer" && mine && other && team && String(team.league_id) === String(item.league_id);
  return { give: valued(giveItems), get: valued(getItems), unvalued: [...skipped(giveItems), ...skipped(getItems)],
    opponentRosterId: live ? other.roster_id : null, valueOnly: !live, canEdit: !!live, canCounter: !!live, source: "alert", alertId: item.id,
    partner: mine ? other?.team : first?.team, leagueName: t.league_name, title: item.title,
    labels: mine ? ["You send", "You receive"] : [`${first?.team || "Side A"} sends`, `${first?.team || "Side A"} receives`] };
}

function openAlertVerdict(item) {
  if (item.unread) markTradeAlertsRead([item.id]);
  openTradeVerdict(alertToCtx(item));
}

function openTradeFromAlert(id) {
  tradeHub.pendingAlert = id;
  if (state.tab === "trade") consumePendingTradeAlert(); else switchTab("trade");
}

function consumePendingTradeAlert() {
  const id = tradeHub.pendingAlert;
  if (id == null) return;
  tradeHub.pendingAlert = null;
  selectTradeTool("activity");
  loadTradeActivity();
  const item = tradeHub.alerts.find((i) => i.id === id);
  if (item) openAlertVerdict(item);
}

function renderTradeActivity() {
  const list = $("#trade-activity-list");
  if (!list) return;
  const note = $("#trade-activity-note");
  if (note) note.textContent = tradeHub.note || "Trades in your leagues show up here as they happen.";
  $("#trade-mark-read").hidden = !tradeHub.unread;
  if (!tradeHub.available) { list.innerHTML = `<div class="empty">Trade alerts aren't switched on for this server yet. The finder and analyzer work as usual.</div>`; return; }
  if (!tradeHub.alerts.length) { list.innerHTML = `<div class="empty">No trades in your leagues since you joined. When one happens it lands here and a badge appears on Trade.</div>`; return; }
  const card = (i) => {
    const t = i.trade || {};
    const when = i.trade_at ? new Date(i.trade_at).toLocaleDateString(undefined, { month: "short", day: "numeric" }) : "";
    return `<button type="button" class="th-alert${i.unread ? " unread" : ""}${i.involves_me ? " mine" : ""}" data-alert="${i.id}">
      <span class="th-alert-kind">${tradeAlertIcon(i.kind)}</span>
      <span class="th-alert-main"><b>${esc(i.title)}${i.unread ? ` <i class="lk lk-open">NEW</i>` : ""}</b><span>${esc(i.body)}</span>
      <small>${[t.league_name, when, t.status && t.status !== "Completed" ? t.status : ""].filter(Boolean).map(esc).join(" · ")}</small></span>
      <span class="th-alert-cta">Verdict →</span></button>`;
  };
  const mine = tradeHub.alerts.filter((i) => i.involves_me), rest = tradeHub.alerts.filter((i) => !i.involves_me);
  list.innerHTML = (mine.length ? `<h3 class="th-sec">Involving you</h3>${mine.map(card).join("")}` : "") +
    (rest.length ? `<h3 class="th-sec">Around the league</h3>${rest.map(card).join("")}` : "");
  list.querySelectorAll("[data-alert]").forEach((b) => b.addEventListener("click", () => {
    const item = tradeHub.alerts.find((i) => String(i.id) === b.dataset.alert);
    if (item) openAlertVerdict(item);
  }));
}

async function loadTradeActivity() {
  const list = $("#trade-activity-list");
  if (list && !tradeHub.alerts.length) list.innerHTML = `<div class="hint">Checking your leagues for trades…</div>`;
  await loadTradeAlerts(true);
  renderTradeActivity();
}

// ------------------------------------------------------------- waivers ----
// Two tracks from /api/waivers/engine: Smart Match (free agents scored
// against your roster, each paired with the drop it implies) and discovery
// (Sleeper add/drop velocity, handcuffs, a usage deep dive).
let wvTimer = null;

const WV_PARTS = [["urgency", "Need"], ["vorp", "VORP"], ["usage", "Usage"], ["schedule", "Schedule"]];
const WV_BADGE = {
  trap: ["wv-trap", "Waiver trap"],
  breakout: ["wv-breakout", "Breakout signal"],
};

function wvBadgeHtml(p) {
  if (!p.badge) return "";
  const [cls, label] = WV_BADGE[p.badge];
  return `<span class="wv-badge ${cls}" title="${esc(p.badge_reason || "")}">${label}</span>`;
}

function wvPlayer(p) {
  return { ...p, player_display_name: p.name, recent_team: p.team };
}

function wvSigned(v, dec = 1) {
  if (v == null) return "—";
  return `${v > 0 ? "+" : ""}${Number(v).toFixed(dec)}`;
}

function wvCount(n) {
  const short = (v) => { const r = Math.round(v * 10) / 10; return String(r >= 10 ? Math.round(v) : r); };
  if (n >= 1e6) return `${short(n / 1e6)}M`;
  return n >= 1000 ? `${short(n / 1e3)}k` : String(n);
}

function wvStatusHtml(st, week) {
  if (!st) {
    return `<div class="wv-stat"><span class="wv-k">Waivers for</span><span class="wv-v">Week ${esc(week)}</span></div>
      <div class="wv-stat wv-stat-wide"><span class="wv-k">Your league</span><span class="wv-v small">${state.user ? "Connect your Sleeper or ESPN league in Settings to see your FAAB, waiver order and picks matched to your roster." : "Sign in and connect a Sleeper or ESPN league to see your FAAB, waiver order and picks matched to your roster."}</span></div>`;
  }
  const faab = st.is_faab
    ? `<div class="wv-stat"><span class="wv-k">FAAB budget left</span><span class="wv-v">$${fmtTotal(st.faab_remaining)}<span class="wv-sub">${fmtTotal(st.faab_remaining_pct, 0)}% of $${fmtTotal(st.faab_budget)}</span></span></div>`
    : `<div class="wv-stat"><span class="wv-k">Format</span><span class="wv-v">${esc(st.waiver_type)}<span class="wv-sub">No FAAB budget</span></span></div>`;
  const prio = st.priority != null
    ? `<div class="wv-stat"><span class="wv-k">Waiver priority</span><span class="wv-v">#${esc(st.priority)}<span class="wv-sub">of ${esc(st.teams)} teams</span></span></div>` : "";
  const run = st.next_run
    ? `<div class="wv-stat"><span class="wv-k">Next run</span><span class="wv-v"><span class="wv-live" id="wv-countdown" data-at="${esc(st.next_run)}" data-every="${esc(st.next_run_every_days || 7)}"></span><span class="wv-sub">${esc(st.next_run_label)}</span></span></div>` : "";
  return `${faab}${prio}${run}<div class="wv-stat"><span class="wv-k">Waivers for</span><span class="wv-v">Week ${esc(week)}<span class="wv-sub">Byes and injuries checked 3 weeks out</span></span></div>`;
}

function wvTick() {
  const elc = document.getElementById("wv-countdown");
  if (!elc) { clearInterval(wvTimer); wvTimer = null; return; }
  let at = new Date(elc.dataset.at);
  let ms = at - new Date();
  if (ms <= 0 && ms > -30 * 6e4) { elc.textContent = "Processing"; return; }
  if (ms <= 0) {
    // the run has come and gone: roll to the next one (daily leagues every day, weekly leagues every 7 days)
    const step = Number(elc.dataset.every || 7) * 864e5;
    while (at - new Date() <= 0) at = new Date(at.getTime() + step);
    elc.dataset.at = at.toISOString();
    const lbl = elc.parentElement.querySelector(".wv-sub");
    if (lbl) lbl.textContent = at.toLocaleString("en-US", { timeZone: "America/New_York", weekday: "short", month: "short", day: "numeric", hour: "numeric" }).replace(",", "").replace(/ (\d+ ?[AP]M)$/, ", $1") + " ET";
    ms = at - new Date();
  }
  const d = Math.floor(ms / 864e5), h = Math.floor(ms / 36e5) % 24, m = Math.floor(ms / 6e4) % 60;
  elc.textContent = d ? `${d}d ${h}h ${m}m` : `${h}h ${m}m`;
}

function wvNeedsHtml(needs) {
  if (!needs) return "";
  const hot = Object.entries(needs).filter(([, n]) => n.multiplier > 1).sort((a, b) => b[1].multiplier - a[1].multiplier);
  if (!hot.length) return `<div class="wv-need-none">No urgent holes for the next 3 weeks, so these are pure upgrades.</div>`;
  return hot.map(([pos, n]) => `<div class="wv-need ${n.multiplier >= 1.4 ? "hot" : ""}" title="${esc(n.multiplier.toFixed(2))}x need">
      <b>${esc(pos)} need</b><span>${n.reasons.map(esc).join(" · ")}</span>
    </div>`).join("");
}

function wvBidsHtml(bids) {
  if (!bids) return "";
  return `<div class="wv-bids">${bids.map((b) => `<div class="wv-bid${b.recommended ? " rec" : ""}" title="${esc(b.why)}">
      <span class="wv-bid-l">${esc(b.label)}${b.recommended ? " ✓" : ""}</span>
      <span class="wv-bid-v">$${b.dollars[0]}–$${b.dollars[1]}</span>
      <span>${b.pct[0]}–${b.pct[1]}% of budget</span>
      ${b.rivals ? `<span class="muted">${esc(b.rivals_can_cover)} of ${esc(b.rivals)} rivals can cover the top bid</span>` : ""}
    </div>`).join("")}</div>`;
}

function wvSmartCardHtml(s, i) {
  const parts = WV_PARTS.map(([k, label]) => {
    const v = Math.round(s.wps_parts[k]);
    return `<span class="wv-part"><em>${label}<b>${v}</b></em><s><i style="width:${v}%"></i></s></span>`;
  }).join("");
  const drop = s.drop
    ? `<span class="wv-chip-drop"><i>−</i>${esc(s.drop.name)} <span class="muted">${esc(s.drop.position)} · ${FMT.d1(s.drop.ros)}/wk</span></span>`
    : `<span class="wv-chip-drop"><i>○</i><span class="muted">Open roster spot</span></span>`;
  const why = s.need_reasons && s.need_reasons.length ? `<div class="wv-why">${esc(s.need_reasons[0])}</div>` : "";
  const g = s.gain_ros;
  return `<div class="wv-card" data-i="${i}">
    <span class="wv-rank">#${i + 1}</span>
    <div class="wv-card-top">
      <img ${headshotAttrs(wvPlayer(s))} alt="">
      <div class="wv-card-id">
        <div class="wv-name kbd-click" data-pid="${esc(s.player_id)}" role="button" tabindex="0">${playerNameHtml(s)}</div>
        <div class="wv-meta"><span class="pos-chip pos-${esc(s.position)}">${esc(s.position)}</span>next 4 <span class="wv-grade g-${esc(s.schedule.grade.toLowerCase())}">${esc(s.schedule.grade)}</span>${wvBadgeHtml(s)}</div>
      </div>
      <div class="wv-ring" style="--p:${Math.round(s.wps)}" title="Waiver Priority Score: 35% need + 30% value over replacement (VORP) + 25% usage + 10% schedule"><b>${Math.round(s.wps)}</b><span>WPS</span></div>
    </div>
    <div class="wv-gain">
      <span class="wv-gain-n ${g >= 0 ? "pos" : "neg"}">${wvSigned(g)}<small>/wk</small></span>
      <span class="wv-gain-t">to your starting lineup<br><b>${wvSigned(s.gain_next3)}</b> pts/wk over the next 3 weeks</span>
    </div>
    <div class="wv-swaprow"><span class="wv-k">${s.drop ? "Drop" : "Use"}</span>${drop}</div>
    ${why}
    <details class="wv-evidence"><summary>Why this pickup?</summary><div class="wv-parts">${parts}</div>${wvBidsHtml(s.bids)}</details>
    <div class="wv-card-foot"><button class="wv-compare" data-i="${i}">Compare the swap →</button></div>
  </div>`;
}

function wvPlayerCellHtml(p, extras) {
  const isTop = p.rank === 1;
  const q = wvPlayer(p);
  return `<div class="player-cell wv-pcell${isTop ? " player-cell-top" : ""}">
      <img ${headshotAttrs(q)} alt="">
      <div><div class="player-name">${isTop ? '<span class="top-crown" title="Top of this list">👑</span>' : ""}${playerNameHtml(p)}${extras || ""}</div>
      <div class="player-team"><span class="pos-chip pos-${esc(p.position)}">${esc(p.position)}</span></div></div>
    </div>`;
}

function wvMoversHtml(movers, hasLeague) {
  if (!movers.length) return `<div class="empty">Sleeper's trending feed is unavailable right now.</div>`;
  const rows = movers.map((m) => {
    const vel = m.velocity == null ? `<span class="wv-velo hot">new today</span>`
      : m.velocity >= 1.5 ? `<span class="wv-velo hot">${m.velocity}x yesterday</span>`
      : m.velocity < 0.8 ? `<span class="wv-velo cool">${m.velocity}x yesterday</span>` : `<span class="wv-velo">${m.velocity}x yesterday</span>`;
    const avail = m.available == null ? "" : m.available ? `<span class="wv-chip ok">Available</span>` : `<span class="wv-chip">Rostered</span>`;
    return `<tr data-pid="${esc(m.player_id)}" tabindex="0" class="kbd-click">
      <td>${wvPlayerCellHtml(m, wvBadgeHtml(m))}</td>
      <td class="tabular"><span class="wv-net">${m.net_24h >= 0 ? "+" : "−"}${wvCount(Math.abs(m.net_24h))}</span></td>
      <td class="tabular muted">+${wvCount(m.adds_24h)} / ${m.drops_24h == null ? "—" : "−" + wvCount(m.drops_24h)}</td>
      <td>${vel}</td><td>${avail}</td></tr>`;
  }).join("");
  return `<div class="hint">Sleeper-wide adds minus drops in the last 24 hours, and today's adds vs the day before. "—" = too few drops to make Sleeper's top-200 list.${hasLeague ? "" : " Connect a league to see who's available in yours."}</div>
    <div class="board-wrap"><table class="wv-table"><thead><tr><th>Player</th><th>Net 24h</th><th>Adds / drops</th><th>Pace</th><th></th></tr></thead><tbody>${rows}</tbody></table></div>`;
}

function wvCuffsHtml(cuffs, hasLeague) {
  if (!cuffs.length) return `<div class="empty">No depth chart data right now.</div>`;
  const rows = cuffs.map((c) => `<tr data-pid="${esc(c.backup_id)}" tabindex="0" class="kbd-click">
      <td><span class="player-name">${esc(c.backup)}</span> <span class="muted small">${esc(c.team)} RB2</span></td>
      <td>${esc(c.starter)}${c.starter_status ? ` <span class="wv-chip warn">${esc(c.starter_status)}</span>` : ""}</td>
      <td class="tabular"><b>${FMT.d1(c.index)}</b> <span class="muted small">pts/wk</span></td>
      <td class="tabular">${c.backup_snap_pct == null ? "—" : fmtTotal(c.backup_snap_pct, 0) + "%"}</td>
      <td>${hasLeague ? (c.available ? `<span class="wv-chip ok">Available</span>` : `<span class="wv-chip">Rostered</span>`) : ""}</td></tr>`).join("");
  return `<div class="hint">Each team's RB2 from the current depth chart, ranked by what the starter's job is worth. Backups whose starter is hurt right now come first.</div>
    <div class="board-wrap"><table class="wv-table"><thead><tr><th>Backup</th><th>Behind</th><th>Job is worth</th><th>Backup snap %</th><th></th></tr></thead><tbody>${rows}</tbody></table></div>`;
}

// The original waiver list (rank, SCORE, FORM, FPTS/G, trending) with the
// usage columns behind a toggle, so the default view stays a quick scan.
const WV_SIMPLE = [["rank", "#"], ["name", "Player"], ["SCORE", "PVS"], ["FORM", "FORM"], ["fpts_pg", "FPTS/G"], ["ros", "ROS pts/wk"]];
const WV_ADV = [["rank", "#"], ["name", "Player"], ["SCORE", "PVS"], ["ros", "ROS pts/wk"], ["snap_pct", "Snap %"],
  ["target_share", "Target %"], ["xfp_pg", "xFP/G"], ["xfp_diff", "Pts vs xFP"], ["hvt_pg", "HVT/G"], ["wopr", "WOPR"], ["sched", "Next 4"]];
const WV_TIPS = {
  SCORE: "Player Value Score, 0-100: how much more he gives a lineup than a freely available replacement at his position. Same number as the Big Board.",
  FORM: "Recent points and per-play efficiency vs. his season.",
  fpts_pg: "Fantasy points per game this season.",
  ros: "Rest-of-season points per week: projected fantasy points per week for the rest of the season.",
  snap_pct: "Share of his team's offensive snaps in his most recent game.",
  xfp_pg: "Expected fantasy points per game: what an average player would score on his targets and carries, given their depth and field position (our model, this season's play-by-play).",
  xfp_diff: "Actual points per game minus xFP. Very negative = getting the work but not the points yet (buy low). Very positive = scoring beyond his volume (may cool off).",
  hvt_pg: "High-value touches per game (RBs): red-zone carries plus targets.",
  wopr: "Weighted opportunity rating: 1.5 × target share + 0.7 × air-yards share.",
  sched: "Grade of his next 4 matchups for his position (A = easiest).",
};

function wvTrendHtml(p) {
  return p.trending_adds > 0
    ? `<span class="trend-badge" title="${esc(p.trending_adds)} adds on Sleeper, last 48h">🔥 ${wvCount(p.trending_adds)}</span>` : "";
}

function wvDeepRender() {
  const d = state.wvData;
  if (!d) return;
  const pos = document.querySelector("#waivers-pos-pills .pill.active")?.textContent || "All";
  const adv = $("#wv-advanced")?.checked;
  const cols = adv ? WV_ADV : WV_SIMPLE;
  $("#waivers-table").classList.toggle("wv-adv", !!adv);
  const sort = state.wvSort || { key: "SCORE", dir: -1 };
  let rows = d.deep_dive.filter((p) => pos === "All" || p.position === pos)
    .slice().sort((a, b) => (b.SCORE ?? -1) - (a.SCORE ?? -1))
    .map((p, i) => ({ ...p, rank: i + 1 }));
  const val = (p, k) => (k === "sched" ? p.schedule.score : k === "name" ? p.name : p[k]);
  if (sort.key !== "SCORE" && sort.key !== "rank") {
    rows = rows.sort((a, b) => {
      const x = val(a, sort.key), y = val(b, sort.key);
      if (x == null) return 1;
      if (y == null) return -1;
      return (x > y ? 1 : x < y ? -1 : 0) * sort.dir;
    });
  } else if (sort.dir === 1) rows.reverse();
  $("#wv-head").innerHTML = cols.map(([k, label]) => `<th data-k="${k}" class="${k === sort.key ? `sorted${sort.dir === 1 ? " asc" : ""}` : ""}" ${WV_TIPS[k] ? `title="${esc(WV_TIPS[k])}"` : ""}>${label}${WV_TIPS[k] && adv ? ` <span class="th-info" aria-hidden="true">ⓘ</span>` : ""}</th>`).join("");
  const n = (v, dec = 1, suf = "") => (v == null ? `<span class="muted">—</span>` : `${Number(v).toFixed(dec)}${suf}`);
  const cell = (p, k) => {
    switch (k) {
      case "rank": return `<td class="rank-cell">${p.rank}</td>`;
      case "name": return `<td>${wvPlayerCellHtml(p, wvTrendHtml(p) + wvBadgeHtml(p))}</td>`;
      case "SCORE": return `<td>${p.SCORE == null ? "—" : scoreCell(p.SCORE)}</td>`;
      case "FORM": return `<td>${formCell(p.FORM)}</td>`;
      case "fpts_pg": return `<td class="tabular">${n(p.fpts_pg)}</td>`;
      case "ros": return `<td class="tabular"><b>${n(p.ros)}</b></td>`;
      case "snap_pct": return `<td class="tabular">${n(p.snap_pct, 0, "%")}</td>`;
      case "target_share": return `<td class="tabular">${n(p.target_share, 1, "%")}</td>`;
      case "xfp_pg": return `<td class="tabular">${n(p.xfp_pg)}</td>`;
      case "xfp_diff": return `<td class="tabular ${p.xfp_diff == null ? "" : p.xfp_diff <= -3 ? "pos" : p.xfp_diff >= 3 ? "neg" : ""}">${p.xfp_diff == null ? n(null) : wvSigned(p.xfp_diff)}</td>`;
      case "hvt_pg": return `<td class="tabular">${n(p.hvt_pg)}</td>`;
      case "wopr": return `<td class="tabular">${n(p.wopr, 2)}</td>`;
      case "sched": return `<td><span class="wv-grade g-${esc(p.schedule.grade.toLowerCase())}">${esc(p.schedule.grade)}</span></td>`;
      default: return "<td></td>";
    }
  };
  const total = rows.length;
  if (!state.wvListAll) rows = rows.slice(0, 25);
  const more = $("#wv-list-more");
  more.style.display = total > 25 ? "" : "none";
  more.textContent = state.wvListAll ? "Show top 25" : `Show all ${total} players`;
  $("#waivers-body").innerHTML = rows.map((p) => `<tr data-pid="${esc(p.player_id)}" tabindex="0" class="kbd-click${p.rank === 1 ? " board-row-top" : ""}">${cols.map(([k]) => cell(p, k)).join("")}</tr>`).join("")
    || `<tr><td colspan="${cols.length}" class="empty">No available players at this position.</td></tr>`;
  wvWireRows($("#waivers-body"));
  animateScoreBars();
}

function wvSwapModal(s) {
  const sw = s.swap;
  const a = sw.add, d = sw.drop;
  const rows = [
    ["Rest-of-season pts/wk", "ros", 1, ""], ["Snap share", "snap_pct", 0, "%"], ["Target share", "target_share", 1, "%"],
    ["Goal-line share", "goal_line_share", 0, "%"], ["xFP per game", "xfp_pg", 1, ""],
    ["Next 4 schedule", "schedule_score", 0, ""], ["Floor (bad week)", "floor", 1, ""], ["Ceiling (big week)", "ceiling", 1, ""],
  ].map(([label, k, dec, suf]) => {
    const x = a?.[k], y = d?.[k];
    const max = Math.max(1, Math.abs(x || 0), Math.abs(y || 0));
    const win = x != null && y != null ? (x > y ? "a" : y > x ? "b" : "") : "";
    const fmt = (v, side) => (v == null ? "—" : k === "schedule_score" ? `${side.schedule_grade} grade` : `${Number(v).toFixed(dec)}${suf}`);
    return `<div class="sw-row">
      <div class="sw-side a ${win === "a" ? "win" : ""}"><span>${fmt(x, a)}</span><i style="width:${x == null ? 0 : (Math.abs(x) / max) * 100}%"></i></div>
      <div class="sw-label">${label}</div>
      <div class="sw-side b ${win === "b" ? "win" : ""}"><i style="width:${y == null ? 0 : (Math.abs(y) / max) * 100}%"></i><span>${fmt(y, d)}</span></div>
    </div>`;
  }).join("");
  const band = (k, label) => `<div class="sw-band"><span class="wv-k">${label}</span><b>${FMT.d1(sw.before[k])} → ${FMT.d1(sw.after[k])}</b><span class="${sw.after[k] - sw.before[k] >= 0 ? "pos" : "neg"}">${wvSigned(sw.after[k] - sw.before[k])}</span></div>`;
  const root = $("#modal-root");
  root.innerHTML = `<div class="modal-backdrop"><div class="modal wv-swap">
    <div class="modal-header"><div><h2>Swap check</h2><div class="muted">Add ${esc(s.name)}${d ? `, drop ${esc(d.name)}` : " into your open spot"}</div></div><button class="modal-close" aria-label="Close">✕</button></div>
    <div class="sw-head"><span class="a">Add: ${esc(a?.name || s.name)}</span><span></span><span class="b">${d ? `Drop: ${esc(d.name)}` : "Open spot"}</span></div>
    ${d ? rows : `<div class="muted">You have an open roster spot, so nobody leaves.</div>`}
    <div class="section-label">Your starting lineup, per week</div>
    <div class="sw-bands">${band("proj", "Projected")}${band("floor", "Floor")}${band("ceiling", "Ceiling")}</div>
    <div class="hint">Starters are picked by rest-of-season projection. Floor and ceiling add up each starter's bad-week and big-week numbers. Playoff odds aren't shown; that needs a full season simulation we don't run yet.</div>
  </div></div>`;
  syncModalScrollLock();
  root.querySelector(".modal-backdrop").addEventListener("click", (e) => { if (e.target.classList.contains("modal-backdrop")) closeModal(); });
  root.querySelector(".modal-close").addEventListener("click", closeModal);
}

function wvWireRows(container) {
  container.querySelectorAll("tr[data-pid], .wv-name[data-pid]").forEach((r) =>
    r.addEventListener("click", () => openPlayerModal(r.dataset.pid)));
}

function wvSmartRender() {
  const d = state.wvData;
  const track = $("#wv-smart");
  $("#wv-pages").hidden = true;
  track.scrollLeft = 0;
  if (!d.has_league) {
    $("#wv-smart").innerHTML = `<div class="empty">Connect your Sleeper or ESPN league to get free agents scored against your roster, with the player to drop. <button type="button" class="pill" id="wv-connect">Connect your league</button></div>`;
    $("#wv-connect")?.addEventListener("click", () => (state.user ? goToLeagueConnect() : switchTab("settings")));
    return;
  }
  if (!d.smart_match.length) {
    $("#wv-smart").innerHTML = `<div class="empty">No free agent improves your starting lineup right now.</div>`;
    return;
  }
  const shown = d.smart_match;
  $("#wv-smart").innerHTML = shown.map(wvSmartCardHtml).join("");
  $("#wv-smart").querySelectorAll(".wv-compare").forEach((b) =>
    b.addEventListener("click", () => wvSwapModal(d.smart_match[Number(b.dataset.i)])));
  wvWireRows($("#wv-smart"));
  updateWaiverPages();
}

function updateWaiverPages() {
  const track = $("#wv-smart");
  const cards = track.querySelectorAll(".wv-card");
  const max = track.scrollWidth - track.clientWidth;
  $("#wv-pages").hidden = !cards.length || max < 2 || !track.clientWidth;
  if ($("#wv-pages").hidden) return;
  const left = track.getBoundingClientRect().left;
  const shown = [...cards].map((c, i) => {
    const box = c.getBoundingClientRect();
    const mid = box.left + box.width / 2;
    return mid >= left && mid <= left + track.clientWidth ? i + 1 : null;
  }).filter(Boolean);
  const range = shown.length > 1 ? shown[0] + "–" + shown[shown.length - 1] : shown[0];
  if (range) $("#wv-count").textContent = range + " of " + cards.length;
  $("#wv-prev").disabled = track.scrollLeft <= 1;
  $("#wv-next").disabled = track.scrollLeft >= max - 1;
}

let waiverVersion = 0;
const WAIVER_CACHE_MS = 3 * 60 * 1000;
// One waiver-engine result per team + scoring, shared by the Waivers tab and the Waiver Add! cards (so My Team never
// recomputes what the Waivers tab just fetched, and the Waivers tab opens instantly after My Team prefetched it).
function waiverKey() { const t = activeTeam(); return (t ? t.id + "|" + t.roster_id : "") + "|" + scoringQS(); }
function waiverCached() {
  const c = state.wvCache;
  return c && c.key === waiverKey() && Date.now() - c.at < WAIVER_CACHE_MS ? c.data : null;
}
function waiverFetch() {
  const hit = waiverCached();
  if (hit) return Promise.resolve(hit);
  const key = waiverKey();
  if (state.wvInflight && state.wvInflight.key === key) return state.wvInflight.promise;
  const promise = api(`/api/waivers/engine?${scoringQS().replace(/^&/, "")}`).then((d) => {
    state.wvCache = {key, at: Date.now(), data: d};
    return d;
  }).finally(() => { if (state.wvInflight && state.wvInflight.promise === promise) state.wvInflight = null; });
  state.wvInflight = {key, promise};
  return promise;
}

function wvApply(d) {
  state.wvData = d;
  $("#wv-status").innerHTML = wvStatusHtml(d.league, d.week);
  if (!wvTimer && d.league?.next_run) wvTimer = setInterval(wvTick, 30000);
  wvTick();
  $("#wv-note").textContent = d.note || "";
  $("#wv-needs").innerHTML = wvNeedsHtml(d.needs);
  wvSmartRender();
  $("#wv-movers").innerHTML = wvMoversHtml(d.market_movers, d.has_league);
  $("#wv-cuffs").innerHTML = wvCuffsHtml(d.handcuffs, d.has_league);
  $("#wv-gaps").textContent = `Not shown: ${d.not_available.join("; ")}. xFP = expected points from his touches (our model). FAAB bids are our suggestion, not a market consensus.`;
  $("#waivers-hint").textContent = d.has_league
    ? "Ranked by PVS, excluding everyone rostered in your league. 🔥 = adds on Sleeper in the last 48h."
    : "Ranked by PVS. Connect your Sleeper or ESPN league in Settings to hide players who are already rostered.";
  wvDeepRender();
  ["#wv-movers", "#wv-cuffs"].forEach((sel) => wvWireRows($(sel)));
  if (state.wvFocus) wvSpotlight();
}

// Tapped Waiver Add!: bring the team's recommended pickups into view and light them up once.
function wvSpotlight() {
  state.wvFocus = false;
  const fits = $("#wv-fits"), track = $("#wv-smart");
  if (!fits || !track.querySelector(".wv-card")) return;
  fits.scrollIntoView({behavior: reducedMotion() ? "auto" : "smooth", block: "start"});
  track.classList.remove("wv-spotlight");
  void track.offsetWidth;
  track.classList.add("wv-spotlight");
  setTimeout(() => track.classList.remove("wv-spotlight"), 2200);
}

async function loadWaivers(pos) {
  // A position pill only re-filters the table already on screen.
  if (pos && state.wvData) {
    wvDeepRender();
    return;
  }
  const version = ++waiverVersion;
  $("#wv-pages").hidden = true;
  const cached = waiverCached();
  if (cached) {
    wvApply(cached);
    return;
  }
  state.wvData = null;
  const body = $("#waivers-body");
  body.innerHTML = `<tr><td colspan="6">${skeletonRows(8, 2)}</td></tr>`;
  $("#wv-smart").innerHTML = `<div class="loading">Scoring free agents against your roster…</div>`;
  stillWorking($("#wv-smart .loading"));
  try {
    const d = await waiverFetch();
    if (version !== waiverVersion) return;
    wvApply(d);
  } catch (e) {
    if (version !== waiverVersion) return;
    state.wvFocus = false;
    body.innerHTML = "";
    $("#wv-smart").replaceChildren(retryBox(e.message, () => loadWaivers()));
  }
}

// ---- Waiver Add!: the waiver engine's top real pickup for THIS roster, at the end of the bench ----
function waiverTopPick(d) {
  if (!d || !d.has_league) return null;
  return (d.smart_match || []).find((s) => s.gain_ros > 0) || null;
}
function waiverAddHtml(s, seen) {
  const why = (s.need_reasons && s.need_reasons[0]) || "";
  return `<button type="button" class="wa-card${seen ? " seen" : ""}" data-waiver-add="1" aria-label="Waiver add: ${esc(s.name)}. Open the waiver page.">
    <img ${headshotAttrs(wvPlayer(s))} alt="">
    <span><b><span class="wa-pos">${esc(s.position)}</span>${esc(s.name)}${teamTagHtml(wvPlayer(s).recent_team || s.team)}</b><small>${wvSigned(s.gain_ros)} pts/wk to your lineup${s.drop ? " · drop " + esc(s.drop.name) : ""}</small>${why ? `<small class="wa-why">${esc(why)}</small>` : ""}</span>
    <span class="wa-tag">Waiver Add!</span></button>`;
}
function mountWaiverAdd() {
  const slots = document.querySelectorAll("[data-wa]");
  if (!slots.length || !state.user || !activeTeam()) return;
  const key = waiverKey();
  waiverFetch().then((d) => {
    if (key !== waiverKey()) return;
    const pick = waiverTopPick(d);
    state.waSeen = state.waSeen || new Set();
    document.querySelectorAll("[data-wa]").forEach((slot) => {
      const surface = slot.closest(".sst-bench") ? "ss" : "mt";
      const seen = pick && state.waSeen.has(surface + pick.player_id);
      slot.innerHTML = pick ? waiverAddHtml(pick, seen) : "";
      if (pick) state.waSeen.add(surface + pick.player_id);      // the swipe-in and pulse play once per screen, not on every redraw
    });
  }).catch(() => { /* no card is better than a fake one */ });
}
document.addEventListener("click", (e) => {
  if (!e.target.closest || !e.target.closest("[data-waiver-add]")) return;
  state.wvFocus = true;
  switchTab("waivers");
});

function initWaiverControls() {
  document.querySelectorAll(".wv-tab").forEach((t) => t.addEventListener("click", () => {
    document.querySelectorAll(".wv-tab").forEach((x) => x.classList.toggle("active", x === t));
    $("#wv-movers").style.display = t.dataset.wv === "movers" ? "" : "none";
    $("#wv-cuffs").style.display = t.dataset.wv === "cuffs" ? "" : "none";
  }));
  $("#wv-advanced").addEventListener("change", () => {
    try { localStorage.setItem("wvAdvanced", $("#wv-advanced").checked ? "1" : ""); } catch (e) { /* storage off */ }
    wvDeepRender();
  });
  try { $("#wv-advanced").checked = localStorage.getItem("wvAdvanced") === "1"; } catch (e) { /* storage off */ }
  $("#wv-list-more").addEventListener("click", () => {
    state.wvListAll = !state.wvListAll;
    wvDeepRender();
  });
  const track = $("#wv-smart");
  track.addEventListener("scroll", updateWaiverPages, {passive: true});
  new ResizeObserver(updateWaiverPages).observe(track);
  for (const [id, direction] of [["#wv-prev", -1], ["#wv-next", 1]]) {
    $(id).onclick = () => {
      const cards = track.querySelectorAll(".wv-card");
      if (cards.length < 2) return;
      track.scrollBy({left: direction * (cards[1].offsetLeft - cards[0].offsetLeft), behavior: reducedMotion() ? "auto" : "smooth"});
    };
  }
  $("#wv-head").addEventListener("click", (e) => {
    const th = e.target.closest("th[data-k]");
    if (!th) return;
    const cur = state.wvSort || { key: "SCORE", dir: -1 };
    state.wvSort = { key: th.dataset.k, dir: cur.key === th.dataset.k ? -cur.dir : th.dataset.k === "name" ? 1 : -1 };
    wvDeepRender();
  });
}

// ------------------------------------------------------ section header ----
// The one section-header pattern every tab uses (icon tile + h2 + a line of
// description), first designed for Waivers. Static headers live in
// index.html with the same markup; this builds the ones rendered from JS.
const SEC_ICONS = {
  matchups: '<path d="M4 6h16M4 12h16M4 18h16"/><circle cx="8" cy="6" r="1.4" fill="currentColor"/><circle cx="16" cy="12" r="1.4" fill="currentColor"/><circle cx="10" cy="18" r="1.4" fill="currentColor"/>',
  lineup: '<rect x="4" y="3.5" width="16" height="17" rx="2"/><path d="M8 8h8M8 12h8M8 16h5"/>',
  trades: '<path d="M13 3l3 3-3 3M16 6H4M11 21l-3-3 3-3M8 18h12"/>',
};
function secHeadHtml(icon, title, sub, right) {
  return `<div class="sec-head">
    <span class="sec-head-icon" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${SEC_ICONS[icon] || ""}</svg></span>
    <div><h2>${title}</h2>${sub ? `<p>${sub}</p>` : ""}</div>${right ? `<div class="sec-head-right">${right}</div>` : ""}
  </div>`;
}

// ------------------------------------------------------------- my team ----
// Real starting lineup (real slot labels — QB/RB/RB/WR/WR/TE/FLEX/FLEX/
// DEF/K, whatever this league actually runs) first, bench after — a bench
// player isn't scoring this week, so its projection is muted and excluded
// from the team total (see engine/tools.py _roster_players).
// Every flex-type slot (FLEX, W/R/T, WRRB_FLEX, REC_FLEX...) reads just "FLEX" so the label column lines up with QB/RB/WR/TE/K/DEF.
const FLEX_SLOT_RE = /^(FLEX|WRRB_FLEX|REC_FLEX|RB\/WR\/TE|RB\/WR|WR\/TE|W\/R\/T|W\/R)$/i;
function slotLabel(p) {
  const s = String(p.slot || p.position || "");
  if (/^(SUPER_FLEX|OP|QB\/RB\/WR\/TE)$/i.test(s)) return "SFLEX";       // also takes a QB, so it keeps its own short name
  return FLEX_SLOT_RE.test(s) ? "FLEX" : s;
}

function rosterRowHtml(p, isBench, idx) {
  // DEF/K have no SCORE — this app's stat engine only covers QB/RB/WR/TE (see README) — so there's no player-detail
  // view to open for them.
  const unscored = p.SCORE == null;
  const rangeTxt = p.floor != null && p.ceiling != null ? `Typical range ${FMT.int(p.floor)}–${FMT.int(p.ceiling)} (10th to 90th percentile)${p.p_play != null ? `; ${Math.round(p.p_play * 100)}% chance to play` : ""}` : "";
  const range = p.floor != null && p.ceiling != null ? `<small class="proj-range" title="${esc(rangeTxt)}">${FMT.int(p.floor)}–${FMT.int(p.ceiling)}${p.p_play != null ? ` · ${Math.round(p.p_play * 100)}% to play` : ""}</small>` : "";
  // the bench keeps its projected range under the number until his game starts
  const num = liveNumHtml(liveRowView(p, null), rangeTxt, isBench && !p.final ? range : "");
  return `<div class="myteam-roster-row${isBench ? " bench" : ""}${p.final ? " played" : ""}${unscored ? " unscored" : " kbd-click"}" style="--i:${idx || 0}" data-pid="${esc(p.player_id)}"${p.matchup_tag ? ` data-tag="${esc(p.matchup_tag)}"` : ""}${p.game_wx ? ` data-wx="${esc(JSON.stringify(p.game_wx))}"` : ""} ${unscored ? 'data-unscored="1"' : 'role="button" tabindex="0"'}>
    <img ${headshotAttrs(p)} alt="">
    <span class="pos-badge">${esc(slotLabel(p))}</span>
    <span class="mt-who">${playerNameHtml(p)}<span class="mt-game"></span></span>
    ${num}
  </div>`;
}

// ---- live scoring on My Team ----------------------------------------------------------------------------------------
// Before a game starts the number is neutral (nothing to judge yet) and alone: one big projection. From
// kickoff on: his real points, colored red to green against what we projected before kickoff, with a small second
// number under them: the live projected finish while he plays, the original pre-game projection ("Proj") once it is
// over. `original` is frozen server-side at kickoff (engine/pregame.py); unknown means no color and no "Proj".
// `lv` is that player's record from GET /api/myteam/live (null before it answers).
function liveRowView(p, lv) {
  const settled = !!p.final;
  const st = lv && (lv.game_state === "in" || lv.game_state === "post") && lv.points != null ? lv.game_state : (settled ? "post" : "pre");
  if (st === "pre") return { state: "pre", main: p.PROJ, sub: null, hue: null, title: "" };
  const pts = lv && lv.points != null ? lv.points : p.PROJ;
  const original = lv && lv.original_proj != null ? lv.original_proj : p.pregame_proj != null ? p.pregame_proj : null;
  const before = original != null ? `Projected ${FMT.d1(original)} before the game` : "";
  if (st === "post") {
    return { state: "post", main: pts, sub: original, hue: perfHue(pts, original),
             title: before && `${FMT.d1(pts)} scored. ${before}` };
  }
  const sub = lv.live_proj != null ? lv.live_proj : null;
  const clk = lv.quarter ? `${lv.quarter > 4 ? "OT" : "Q" + lv.quarter}${lv.clock ? " " + lv.clock : ""}` : "";
  // mid-game, points so far are not comparable with a full-game number: the color follows the projected finish
  return { state: "in", main: pts, sub, hue: perfHue(sub, original), title: [clk, before].filter(Boolean).join(" · ") };
}

// The starter and bench number cell once it has a game state (the live poll repaints it in place).
function liveNumHtml(v, rangeTxt, range = "") {
  const perf = v.hue == null ? "" : ` data-perf="1" style="--perf-h:${v.hue}"`;
  return `<span class="proj-num tabular lv" data-state="${v.state}"${perf} title="${esc(v.title || rangeTxt)}"><i class="lv-dot" aria-hidden="true"></i><b class="lv-main" data-val="${v.main == null ? "" : v.main}">${FMT.d1(v.main)}</b><small class="lv-sub${v.sub == null ? " is-empty" : ""}" data-val="${v.sub == null ? "" : v.sub}">${v.sub == null ? "" : FMT.d1(v.sub)}</small>${range}</span>`;
}

// A team's big number (+ the smaller green projected final under it once real points exist).
function liveTeamView(team, lt) {
  const starters = (team.players || []).filter((p) => p.is_starter);
  // every starter who had a game is settled (a bye or empty slot holds nothing open): the week is final for this side, so
  // it reads as final with no projection line, even if the live scoreboard has already dropped one of the finished games
  const played = starters.filter((p) => !p.empty && !p.on_bye);
  if (played.length && played.every((p) => p.final)) return { state: "post", main: lt && lt.points_total != null ? lt.points_total : team.total_proj, sub: null };
  if (!lt || lt.points_total == null) {
    if (starters.length && starters.filter((p) => !p.empty).every((p) => p.final)) return { state: "post", main: team.total_proj, sub: null };
    return { state: "pre", main: lt && lt.live_proj_total != null ? lt.live_proj_total : team.total_proj, sub: null };
  }
  const started = (lt.players || []).some((x) => x.game_state === "in" || x.game_state === "post");
  if (!started) return { state: "pre", main: lt.live_proj_total != null ? lt.live_proj_total : team.total_proj, sub: null };
  if (lt.final) return { state: "post", main: lt.points_total, sub: null };
  return { state: "in", main: lt.points_total, sub: lt.live_proj_total != null ? lt.live_proj_total : lt.points_total };
}

// The small line under each player: his real NFL game, then his stats once it has started (GET /api/myteam/live game_lines).
function gameClockLabel(g) {
  if (/half/i.test(g.detail || "")) return "Half";
  const q = g.period > 4 ? "OT" : `Q${g.period}`;
  return g.clock ? `${q} ${g.clock}` : q;
}

function gameKickoffLabel(iso) {
  const d = new Date(iso);
  if (isNaN(d)) return "";
  return `${d.toLocaleDateString("en-US", { weekday: "short" })} ${d.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" })}`;
}

// One emoji for the weather of his game, only from real data: the scoreboard's weather once ESPN has it, else the
// forecast the engine attached to his row (p.game_wx). No data, no emoji. Returns { emoji, title } or null.
function weatherEmoji(w) {
  if (!w || typeof w !== "object") return null;
  const num = (v) => (v == null || v === "" || !isFinite(Number(v)) ? null : Number(v));
  // precip_mm (the forecast) is millimetres; the scoreboard's `precip` is a PERCENT chance, so it only means rain at 60%+
  const temp = num(w.temp), wind = num(w.wind), snow = num(w.snow_cm);
  const mm = num(w.precip_mm), pct = mm == null ? num(w.precip) : null;
  const precip = mm != null ? mm : (pct != null ? (pct >= 60 ? 1 : null) : null);
  const sum = String(w.summary || "").toLowerCase();
  const facts = [temp != null ? `${Math.round(temp)}°F` : "", wind != null ? `wind ${Math.round(wind)} mph` : "", w.summary || ""].filter(Boolean).join(", ");
  if (w.indoor === true) return { emoji: "🏟️", title: "Indoors: dome or closed roof" };
  if (snow > 0 || /snow|flurr|blizzard|sleet/.test(sum)) return { emoji: "❄️", title: `Snow${facts ? " · " + facts : ""}` };
  if (precip >= 1 || /rain|shower|storm|drizzle/.test(sum)) return { emoji: "🌧️", title: `Rain${facts ? " · " + facts : ""}` };
  if (wind != null && wind >= 15) return { emoji: "💨", title: `Windy · ${facts}` };
  if (temp != null && temp <= 25) return { emoji: "🥶", title: `Cold · ${facts}` };
  if (/clear|sunny|fair/.test(sum)) return { emoji: "☀️", title: `Clear${facts ? " · " + facts : ""}` };
  // a forecast with no rain or snow but no sky data: dry, not necessarily sunny, so don't claim sun
  if (precip === 0 && snow === 0 && (temp != null || wind != null)) return { emoji: "🌤️", title: `Dry${facts ? " · " + facts : ""}` };
  return null;
}

// `ctx` (optional, from the row): { tag: "soft" | "average" | "tough" } colors the opponent abbreviation, and { wx } is the
// engine's forecast for his game, used when the scoreboard has no weather yet.
function gameLineHtml(g, ctx) {
  if (!g || !g.opp) return "";
  const tag = ctx && ctx.tag;
  const opp = tag === "soft" ? `<span class="mg-opp is-easy" title="Easy matchup" aria-label="${esc(g.opp)}, easy matchup">${esc(g.opp)}</span>`
    : tag === "tough" ? `<span class="mg-opp is-hard" title="Tough matchup" aria-label="${esc(g.opp)}, tough matchup">${esc(g.opp)}</span>`
    : esc(g.opp);
  const where = `${g.home ? "vs" : "@"} ${opp}`;
  const has = g.score != null && g.opp_score != null;
  const score = has ? `${esc(g.score)}–${esc(g.opp_score)}` : "";
  let top;
  if (g.state === "post") {
    const r = !has ? "" : g.score > g.opp_score ? "W" : g.score < g.opp_score ? "L" : "T";
    top = has ? `<b class="mg-${r.toLowerCase()}">${r} ${score}</b> ${where}` : `Final ${where}`;
  } else if (g.state === "in") {
    const lead = !has ? "" : g.score > g.opp_score ? "Up " : g.score < g.opp_score ? "Down " : "Tied ";
    top = `<i class="mg-dot" aria-hidden="true"></i><b class="mg-live">${esc(gameClockLabel(g))}</b> ${lead}${score} ${where}`;
  } else {
    top = `${esc(gameKickoffLabel(g.kickoff))} ${where}`;
  }
  const w = weatherEmoji(g.weather) || weatherEmoji(ctx && ctx.wx);
  const wx = w ? ` <span class="mg-wx" role="img" aria-label="${esc(w.title)}" title="${esc(w.title)}">${w.emoji}</span>` : "";
  const stat = g.state !== "pre" && g.stat ? `<span class="mg-stat">${esc(g.stat)}</span>` : "";
  return `<span class="mg-top">${top}${wx}</span>${stat}`;
}

// Fills only each row's own small game line, and only when that game changed; nothing else on the page is rebuilt.
function paintGameLines(content, lines) {
  content.querySelectorAll(".myteam-roster-row[data-pid] .mt-game").forEach((el) => {
    const row = el.closest(".myteam-roster-row");
    let wx = null;
    try { wx = row.dataset.wx ? JSON.parse(row.dataset.wx) : null; } catch (e) { /* bad attribute: no forecast */ }
    const html = gameLineHtml(lines[row.dataset.pid], { tag: row.dataset.tag, wx });
    if (el._mg !== html) { el.innerHTML = html; el._mg = html; }
  });
  delete content.dataset.lw;      // the space held for the first paint is no longer needed
}
// ---- end game line

// Counts el's number from `from` to `to` (tabular). A newer call cancels an older one; reduced motion jumps.
function animateNumber(el, to, from, ms, dec) {
  const d = dec == null ? 1 : dec;
  const tok = (el._lvTok = (el._lvTok || 0) + 1);
  const done = () => { el.textContent = to == null ? "—" : Number(to).toFixed(d); };
  el.dataset.val = to == null ? "" : String(to);
  if (to == null || prefersReducedMotion || from == null || !isFinite(from) || from === to) return done();
  const t0 = performance.now(), dur = ms || 700;
  const tick = (now) => {
    if (el._lvTok !== tok) return;
    const k = Math.min(1, (now - t0) / dur);
    el.textContent = (from + (to - from) * (1 - Math.pow(1 - k, 3))).toFixed(d);
    if (k < 1) requestAnimationFrame(tick); else done();
  };
  requestAnimationFrame(tick);
}

// A brief glow on a number that just went up (real points only). Restarts if it fires again; off under reduced motion.
function bumpNumber(el) {
  if (prefersReducedMotion) return;
  el.classList.remove("bump");
  void el.offsetWidth;
  el.classList.add("bump");
  clearTimeout(el._bumpT);
  el._bumpT = setTimeout(() => el.classList.remove("bump"), 1100);
}

// Puts a view into a `.lv` row number, or a `.mt-total` (+ its sub line) in place, animating whatever changed.
function paintLiveNum(box, view, mainEl, subEl) {
  const prevState = box.dataset.state, prevVal = parseFloat(mainEl.dataset.val);
  const from = prevState === "pre" && view.state !== "pre" ? 0 : (isFinite(prevVal) ? prevVal : null);
  box.dataset.state = view.state;
  if (mainEl.dataset.val !== String(view.main)) {
    animateNumber(mainEl, view.main, from);
    if (view.state !== "pre" && prevState !== "pre" && isFinite(prevVal) && view.main > prevVal) bumpNumber(mainEl);
  }
  if (subEl) {
    const prevSub = parseFloat(subEl.dataset.val);
    const subFrom = isFinite(prevSub) ? prevSub : (prevState === "pre" && isFinite(prevVal) ? prevVal : null);
    subEl.classList.toggle("is-empty", view.sub == null);
    if (view.sub == null) { subEl.textContent = ""; subEl.dataset.val = ""; }
    else if (subEl.dataset.val !== String(view.sub)) animateNumber(subEl, view.sub, subFrom);
  }
  if (mainEl !== box) {
    box.title = view.title || "";
    if (view.hue == null) delete box.dataset.perf;
    else { box.dataset.perf = "1"; box.style.setProperty("--perf-h", view.hue); }
  }
}

// A starter who can't play (bye, OUT, IR, PUP) holds a slot for nothing: name who on your bench can take it. The app
// reads your real lineup from the league site and can't change it there, so this points at the swap.
function replacementBannerHtml(team) {
  if (!window.SSTeam) return "";
  const gaps = SSTeam.replacements(team.players || [], 2);
  if (!gaps.length) return "";
  const rows = gaps.map(({ starter, options }) => {
    if (starter.empty) {
      const fill = options.length ? ` Start ${options.map((o) => `<b>${esc(o.player.player_display_name)}</b>${statusFlagsHtml(o.player)} (${FMT.d1(o.player.PROJ)} proj)`).join(" or ")}.` : " Nobody on your bench can fill that slot.";
      return `<div class="rb-row"><b>Your ${esc(slotLabel(starter))} slot is empty</b> and scores 0 points this week.${fill}</div>`;
    }
    const head = `<b>${esc(starter.player_display_name)}</b>${statusFlagsHtml(starter)} is starting at ${esc(slotLabel(starter))}`;
    if (!options.length) return `<div class="rb-row">${head} and can't play this week. Nobody on your bench can fill that slot.</div>`;
    const best = options.map((o) => `<b>${esc(o.player.player_display_name)}</b>${statusFlagsHtml(o.player)} (${FMT.d1(o.player.PROJ)} proj, +${FMT.d1(o.delta)})`).join(" or ");
    return `<div class="rb-row">${head} and can't play this week. Start ${best}.</div>`;
  }).join("");
  return `<div class="rb-banner" role="alert">${rows}<button type="button" class="pill" id="rb-go">Fix it in Start / Sit</button></div>`;
}

function initRosterPicker(content) {
  const summary = content.querySelector(".myteam-summary");
  summary.classList.add("mt-duel");
  summary.dataset.side = "mine";
  const picker = el("div", "mt-roster-picker", `
    <button type="button" data-side="mine" aria-controls="mt-roster-mine" aria-pressed="true">My roster</button>
    <button type="button" data-side="opponent" aria-controls="mt-roster-opponent" aria-pressed="false">Opponent</button>`);
  picker.setAttribute("role", "group");
  picker.setAttribute("aria-label", "Show roster");
  picker.addEventListener("click", (event) => {
    const button = event.target.closest("button[data-side]");
    if (!button) return;
    summary.dataset.side = button.dataset.side;
    picker.querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(b === button)));
  });
  summary.prepend(picker);
}

function teamCardHtml(team, kind) {
  const starters = team.players.filter((p) => p.is_starter);
  const bench = team.players.filter((p) => !p.is_starter);
  const rows = `
    ${starters.map((p, i) => rosterRowHtml(p, false, i)).join("")}
    ${bench.length ? `<div class="section-label">Bench <span class="hint-inline">— doesn't count this week</span></div>` : ""}
    ${bench.map((p, i) => rosterRowHtml(p, true, starters.length + i)).join("")}
    ${kind === "mine" ? '<div class="wa-slot" data-wa="1"></div>' : ""}
  `;
  const avatar = team.avatar_url
    ? `<img class="mt-avatar" src="${proxyImg(team.avatar_url)}" data-fb-emoji="🏈" alt="">`
    : `<span class="team-emoji">🏈</span>`;
  const tv = liveTeamView(team, null);
  return `<div class="myteam-card enter${kind === "opponent" ? " opponent" : ""}">
      <div class="mt-score-block">
      <div class="mt-label">${kind === "mine" ? "MY TEAM" : "OPPONENT"}</div>
      <div class="mt-name-row">${avatar}<div class="mt-name">${esc(team.team_name)}</div></div>
      <div class="mt-total tabular" data-state="${tv.state}" data-val="${tv.main == null ? "" : tv.main}">${FMT.d1(tv.main)}</div>
      <div class="mt-total-sub tabular${tv.sub == null ? " is-empty" : ""}" data-val="${tv.sub == null ? "" : tv.sub}">${tv.sub == null ? "" : FMT.d1(tv.sub)}</div>
      </div>
      <div class="mt-roster-body" id="mt-roster-${kind}">${rows}</div>
    </div>`;
}

// While games are on, the head-to-head uses the live numbers from /api/myteam/live. Returns my margin (mine - opp).
function liveEdge(mine, opp, live) {
  const lm = live && live.live && live.scoreboard_ok ? live.my_team : null, lo = live && live.live && live.scoreboard_ok ? live.opponent : null;
  if (!lm || !lo) return null;
  const final = !!(lm.final && lo.final && lm.points_total != null && lo.points_total != null);
  return { mine: final ? lm.points_total : lm.live_proj_total, opp: final ? lo.points_total : lo.live_proj_total, final };
}

function matchupMargin(mine, opp, live) {
  const le = liveEdge(mine, opp, live);
  return le ? (le.mine || 0) - (le.opp || 0) : (mine.total_proj || 0) - (opp.total_proj || 0);
}

// Win probability (server-computed: engine/win_prob.py) as a ring in the center column: my chance big inside it, theirs
// small under it, my projected margin last. Painted in place by paintWinProb so the arc and numbers glide to new values.
const WP_C = 2 * Math.PI * 34;
// One red-to-green scale (hue 0 = red, 130 = green) for the win chance and for how a player did; CSS turns the hue into
// a color. The number or label beside it always carries the meaning, so the color is never the only cue.
const scaleHue = (t) => Math.round(Math.max(0, Math.min(1, t)) * 130);
// Half his pre-game projection or less is full red, right on it is the middle, 1.5 times it or more is full green.
const perfHue = (points, projected) => (points == null || !(projected > 0) ? null : scaleHue(points / projected - 0.5));
function wpShown(p) { return p >= 1 ? 100 : p <= 0 ? 0 : Math.min(99, Math.max(1, Math.round(p * 100))); }
function matchupCenterHtml(mine, opp, wp, margin) {
  if (!opp || wp == null) return `<div class="matchup-vs-center"><div class="matchup-vs-badge">VS</div></div>`;
  return `<div class="matchup-vs-center" style="--wp-h:${scaleHue(wpShown(wp) / 100)}">
    <div class="wp-label" aria-hidden="true">Win probability</div>
    <div class="wp" data-p="${wp}" data-full="${wpShown(wp) >= 100 ? 1 : 0}" role="img" aria-label="Win probability: you ${wpShown(wp)} percent, opponent ${100 - wpShown(wp)} percent">
      <svg class="wp-ring" viewBox="0 0 80 80" aria-hidden="true"><circle class="wp-track" cx="40" cy="40" r="34"/><circle class="wp-arc" cx="40" cy="40" r="34" stroke-dasharray="${WP_C.toFixed(2)}" stroke-dashoffset="${(WP_C * (1 - wp)).toFixed(2)}"/></svg>
      <div class="wp-mid"><b class="wp-me tabular" data-val="${wpShown(wp)}">${wpShown(wp)}</b><i>%</i></div>
    </div>
    <div class="wp-opp tabular"><span class="wp-opp-n" data-val="${100 - wpShown(wp)}">${100 - wpShown(wp)}</span>%</div>
    <div class="wp-edge tabular${margin < 0 ? " is-opp" : ""}" title="Projected margin, you minus opponent">${Math.abs(margin) < 0.05 ? "even" : (margin > 0 ? "+" : "−") + FMT.d1(Math.abs(margin))}</div>
  </div>`;
}

function paintWinProb(content, wp, margin) {
  const c = content.querySelector(".matchup-vs-center .wp");
  if (!c || wp == null) return;
  const me = c.querySelector(".wp-me"), op = c.parentElement.querySelector(".wp-opp-n"), arc = c.querySelector(".wp-arc");
  const shown = wpShown(wp);
  c.parentElement.style.setProperty("--wp-h", scaleHue(shown / 100));
  c.dataset.p = String(wp);
  c.dataset.full = shown >= 100 ? "1" : "0";
  c.setAttribute("aria-label", `Win probability: you ${shown} percent, opponent ${100 - shown} percent`);
  arc.setAttribute("stroke-dashoffset", (WP_C * (1 - wp)).toFixed(2));
  animateNumber(me, shown, parseFloat(me.dataset.val), 900, 0);
  animateNumber(op, 100 - shown, parseFloat(op.dataset.val), 900, 0);
  const edge = c.parentElement.querySelector(".wp-edge");
  if (edge) {
    edge.classList.toggle("is-opp", margin < 0);
    edge.textContent = Math.abs(margin) < 0.05 ? "even" : (margin > 0 ? "+" : "−") + FMT.d1(Math.abs(margin));
  }
}

function leagueMatchupsHtml(matchups, myRosterId) {
  if (!matchups || !matchups.length) return "";
  const rows = matchups.map((m) => {
    const sides = m.teams.map((t) => `
      <div class="lm-side${t.roster_id === myRosterId ? " me" : ""}">
        ${t.avatar_url ? `<img src="${proxyImg(t.avatar_url)}" data-fb-hide="1" alt="">` : ""}
        <span class="lm-name">${esc(t.team_name)}</span>
        <span class="lm-proj">${FMT.d1(t.total_proj)}</span>
      </div>`).join(`<span class="lm-vs">vs</span>`);
    return `<div class="lm-row">${sides}</div>`;
  }).join("");
  return `${secHeadHtml("matchups", "League matchups this week", "Every head-to-head in your league, projected from each team's starters.")}<div class="league-matchups">${rows}</div>`;
}

function renderMyTeamWeekSelector(data) {
  const regular = data.regular_season_weeks || 14;
  // playoff weeks (15+ in most leagues) are real weeks too: without them the picker showed "Week 1" and
  // locked the next-week button while the page itself said "Week 15"
  const total = Math.min(18, Math.max(regular, data.nfl_week || 0, data.live_week || 0));
  const select = $("#myteam-week-select");
  select.innerHTML = Array.from({ length: total }, (_, i) => i + 1)
    .map((w) => `<option value="${w}" ${w === data.nfl_week ? "selected" : ""}>Week ${w}${w > regular ? " (playoffs)" : ""}</option>`).join("");
  select.onchange = () => loadMyTeam(parseInt(select.value, 10));

  const prev = $("#myteam-week-prev"), next = $("#myteam-week-next");
  prev.disabled = data.nfl_week <= 1;
  prev.onclick = () => loadMyTeam(data.nfl_week - 1);
  next.disabled = data.nfl_week >= total;
  next.onclick = () => loadMyTeam(data.nfl_week + 1);

  const liveBtn = $("#myteam-week-live");
  const onLiveWeek = data.live_week && data.live_week === data.nfl_week;
  if (data.live_week && !onLiveWeek && data.live_week <= total) {
    liveBtn.style.display = "";
    liveBtn.onclick = () => loadMyTeam(data.live_week);
  } else {
    liveBtn.style.display = "none";
  }
  $("#myteam-week-controls").style.display = "flex";
}

// A gate card doubles as an error card when the server (or the network)
// fails: no status or a 5xx means the league is still connected, so the
// button retries instead of sending the user to Settings. A 4xx keeps the
// normal "connect your league" gate. resetGate puts the defaults back.
const isServerFailure = (e) => !e || !e.status || e.status >= 500;
function resetGate(gate) {
  const t = gate.querySelector(".gate-title"), b = gate.querySelector(".primary-btn");
  if (gate.dataset.defTitle == null) gate.dataset.defTitle = t.textContent;
  t.textContent = gate.dataset.defTitle;
  b.textContent = gateButtonLabel();
  delete b.dataset.retry;
}
function showGateRetry(gate, title) {
  resetGate(gate);
  gate.querySelector(".gate-title").textContent = title;
  gate.querySelector(".gate-sub").textContent = sampleMode() ? "The sample didn't load. Try again in a minute." : "Try again in a minute. Your league is still connected.";
  const b = gate.querySelector(".primary-btn");
  b.textContent = "Try again";
  b.dataset.retry = "1";
  gate.style.display = "";
}

let myTeamVersion = 0;      // latest request wins: a slow earlier week/league must not paint over the one you picked
// The week is only final once both teams are done: my players finishing first is not the end of the matchup.
function myTeamWeekLabel(data) {
  const done = (t) => ((t && t.players) || []).filter((p) => p.is_starter && !p.empty && !p.on_bye).every((p) => p.final);
  if (!done(data.my_team)) return " · in progress";
  return done(data.opponent) ? " · final, next week opens Wednesday" : " · your players are done, opponent still has some left";
}

async function loadMyTeam(week, refresh) {
  const request = ++myTeamVersion;
  const gate = $("#myteam-gate");
  const content = $("#myteam-content");
  resetGate(gate);
  gate.style.display = "none";
  content.style.display = "none";
  $("#myteam-week-controls").style.display = "none";

  if (!state.user) {
    gate.style.display = "";
    gate.querySelector(".gate-sub").textContent = "Sign in, then connect your Sleeper or ESPN league.";
    return;
  }

  stopMyTeamLive();
  content.innerHTML = `<div class="loading">Loading your team…</div>`;
  stillWorking(content.querySelector(".loading"));
  content.style.display = "";
  try {
    const weekQS = (week ? `&week=${week}` : "") + (refresh ? "&refresh=1" : "");
    const data = await api(`/api/myteam?${(scoringQS() + weekQS).replace(/^&/, "")}`);
    if (request !== myTeamVersion) return;
    if (sampleMode()) SampleLeague.loaded(data);
    else renderMyTeamWeekSelector(data);
    state.notifications = computeInjuryNotifications(data.my_team);
    state.myTeamAbbrs = rosterTeamCounts(data.my_team);
    if (window.ThemeFX) ThemeFX.setRoster(data.my_team.players || []);
    renderNotifBell();
    const onLiveWeek = data.live_week && data.live_week === data.nfl_week;
    const unknown = [...data.my_team.players].filter((p) => p.unresolved).length;
    let html = `<div class="hint mt-hint">Week ${esc(data.nfl_week)}${onLiveWeek ? myTeamWeekLabel(data) : ""} · ${esc(data.league_name)}
      <button type="button" class="mt-refresh" id="mt-refresh" title="Fetch your roster from ${esc(activeTeam() && activeTeam().platform === "espn" ? "ESPN" : "Sleeper")} again">↻ Refresh</button></div>
      ${unknown ? `<div class="form-msg error">${unknown} player${unknown === 1 ? "" : "s"} on your roster couldn't be identified yet. Tap Refresh; if it stays, the league site hasn't published them.</div>` : ""}`;
    html += `<div class="myteam-summary">
      ${teamCardHtml(data.my_team, "mine")}
      ${matchupCenterHtml(data.my_team, data.opponent, data.win_prob, data.opponent ? matchupMargin(data.my_team, data.opponent, null) : 0)}
      ${data.opponent ? teamCardHtml(data.opponent, "opponent")
        : `<div class="myteam-card opponent"><div class="mt-label">OPPONENT</div><div class="mt-name muted">No head-to-head matchup set for week ${esc(data.nfl_week)} yet.</div></div>`}
    </div>`;
    html = html.replace('<div class="myteam-summary">', replacementBannerHtml(data.my_team) + '<div class="myteam-summary">');
    html += leagueMatchupsHtml(data.league_matchups, data.my_team.roster_id);
    if (!sampleMode()) html += `<div id="trades-panel"></div>`;
    if (onLiveWeek) content.dataset.lw = "1"; else delete content.dataset.lw;   // holds a line per row so the list doesn't jump when games arrive
    content.innerHTML = html;
    loadTradesPanel();     // first, before any other post-render work: nothing after this line may stop the trades section from loading
    if (window.PlayoffBracket) window.PlayoffBracket.mount(content, data, activeTeam());   // card appears only if the league has a real bracket
    if (refresh) state.wvCache = null;
    mountWaiverAdd();      // after the roster is on screen: fetched in the background, shown only when the engine has a real pickup
    if (data.opponent) initRosterPicker(content);
    $("#mt-refresh").addEventListener("click", async (e) => {
      e.currentTarget.disabled = true; e.currentTarget.textContent = "Refreshing…";
      await loadMyTeam(data.nfl_week, true);
      showToast("Roster refreshed from the league site.");
    });
    $("#rb-go")?.addEventListener("click", () => switchTab("startsit"));
    countUpTotals(content, `${data.nfl_week}|${data.my_team.roster_id}`);
    startMyTeamLive((scoringQS() + weekQS).replace(/^&/, ""), data);
    content.querySelectorAll(".myteam-roster-row:not(.unscored)").forEach((row) => {
      row.addEventListener("click", (e) => { if (!e.target.closest("[data-team-page]")) openPlayerModal(row.dataset.pid); });
    });
  } catch (e) {
    if (request !== myTeamVersion) return;
    content.style.display = "none";
    if (isServerFailure(e)) { showGateRetry(gate, "Couldn't load your team"); return; }
    gate.style.display = "";
    // no league yet: the card's own "connect" copy, not the server's "connect a league in Settings first"
    if (state.teams.length) gate.querySelector(".gate-sub").textContent = e.message || "Connect a league in Settings first.";
  }
}

// ---- live polling (My Team tab only) ------------------------------------------------------------------------------
// One call when My Team opens on the live week, then every 30 s while a starter (mine or the opponent's) is in a game or
// kicks off within 10 minutes. Nothing is polled otherwise: the server says when to wake up (wake_in_seconds, minus 10 min).
const LIVE_POLL_MS = 30000;
const myLive = { timer: null, epoch: 0, qs: "", team: null, data: null, fails: 0 };

function stopMyTeamLive() {
  myLive.epoch++;
  clearTimeout(myLive.timer);
  myLive.timer = null;
}

function startMyTeamLive(qs, data) {
  stopMyTeamLive();
  Object.assign(myLive, { qs, team: data, data: null, fails: 0 });
  if (window.LiveFx) LiveFx.setNames(data);
  if (!(data.live_week && data.live_week === data.nfl_week)) return;     // a past or future week has no live games
  pollMyTeamLive(myLive.epoch);
}

function scheduleMyTeamLive(epoch, ms) {
  clearTimeout(myLive.timer);
  myLive.timer = ms == null ? null : setTimeout(() => pollMyTeamLive(epoch), Math.min(ms, 2147000000));
}

async function pollMyTeamLive(epoch) {
  if (epoch !== myLive.epoch || state.tab !== "myteam" || !state.user) return;
  if (document.hidden) return scheduleMyTeamLive(epoch, LIVE_POLL_MS);     // no requests from a background tab
  let live;
  try {
    live = await api(`/api/myteam/live?${myLive.qs}`);
  } catch (e) {
    if (++myLive.fails < 5) scheduleMyTeamLive(epoch, LIVE_POLL_MS * 2);
    return;
  }
  if (epoch !== myLive.epoch) return;
  myLive.fails = 0;
  if (live && live.live && live.scoreboard_ok) {
    applyMyTeamLive(live);
    if (live.active) return scheduleMyTeamLive(epoch, LIVE_POLL_MS);
    if (live.wake_in_seconds != null) return scheduleMyTeamLive(epoch, live.wake_in_seconds * 1000);
    return scheduleMyTeamLive(epoch, null);
  }
  // scoreboard unavailable: keep what is on screen and keep trying only if games were on a moment ago
  scheduleMyTeamLive(epoch, myLive.data && myLive.data.active ? LIVE_POLL_MS : null);
}

document.addEventListener("visibilitychange", () => {
  if (!document.hidden && myLive.timer && state.tab === "myteam") { clearTimeout(myLive.timer); pollMyTeamLive(myLive.epoch); }
});

function applyMyTeamLive(live) {
  const content = $("#myteam-content"), data = myLive.team;
  if (!content || !data) return;
  myLive.data = live;
  [["mine", data.my_team, live.my_team], ["opp", data.opponent, live.opponent]].forEach(([kind, team, lt]) => {
    const card = content.querySelector(kind === "mine" ? ".myteam-card:not(.opponent)" : ".myteam-card.opponent");
    if (!team || !lt || !card) return;
    const byPid = new Map((lt.players || []).concat(lt.bench || []).map((x) => [String(x.player_id), x]));
    (team.players || []).forEach((p) => {
      const row = card.querySelector(`.myteam-roster-row[data-pid="${CSS.escape(String(p.player_id))}"] .lv`);
      if (!row) return;
      paintLiveNum(row, liveRowView(p, byPid.get(String(p.player_id))), row.querySelector(".lv-main"), row.querySelector(".lv-sub"));
    });
    const tot = card.querySelector(".mt-total");
    paintLiveNum(tot, liveTeamView(team, lt), tot, card.querySelector(".mt-total-sub"));
  });
  paintGameLines(content, live.game_lines || {});
  if (data.opponent) {
    const wp = live.win_prob != null ? live.win_prob : data.win_prob;
    paintWinProb(content, wp, matchupMargin(data.my_team, data.opponent, live));
  }
  if (window.LiveFx) LiveFx.ingest(live);     // scoring FX for real rises since the last poll (live-fx.js); nothing on the first poll
}

// The two team totals count up from zero the first time a week is shown; background refreshes and week-arrow
// returns to a week already seen stay still. Skipped under reduced motion.
const countedWeeks = new Set();
function countUpTotals(root, key) {
  if (prefersReducedMotion || countedWeeks.has(key)) return;
  countedWeeks.add(key);
  root.querySelectorAll(".mt-total").forEach((el) => {
    const to = parseFloat(el.textContent);
    if (!isFinite(to) || to <= 0) return;
    const t0 = performance.now(), ms = 700;
    const tick = (now) => {
      if (el._lvTok) return;                       // the live updater owns this number now
      const k = Math.min(1, (now - t0) / ms);
      el.textContent = (to * (1 - Math.pow(1 - k, 3))).toFixed(1);
      if (k < 1) requestAnimationFrame(tick); else el.textContent = to.toFixed(1);
    };
    requestAnimationFrame(tick);
  });
}

// ------------------------------------------------------------ league trades ----
const TRADES_TIMEOUT_MS = 30000;
// Which trades you have already seen is remembered per league, so switching leagues does not mark everything NEW again.
function seenTradesKey() {
  const t = activeTeam();
  return t ? `seenTrades:${t.platform || "sleeper"}:${t.league_id}` : "seenTrades";
}
async function loadTradesPanel(attempt) {
  const host = $("#trades-panel");
  if (!host) return;
  const head = secHeadHtml("trades", "League trades", "Every completed trade in your league, newest first.");
  host.innerHTML = `${head}<div class="hint tr-loading">Loading trades…</div>`;     // the section is on screen from the first paint
  let seen = [];
  const seenKey = seenTradesKey();
  try { seen = JSON.parse(localStorage.getItem(seenKey) || "[]"); } catch (e) { /* storage unavailable */ }
  const ctl = typeof AbortController === "function" ? new AbortController() : null;
  let timedOut = false;
  const timer = ctl ? setTimeout(() => { timedOut = true; ctl.abort(); }, TRADES_TIMEOUT_MS) : null;     // api() has no timeout of its own
  try {
    const { trades } = await api(`/api/league/trades?seen=${encodeURIComponent(seen.join(","))}`, ctl ? { signal: ctl.signal } : undefined);
    if (!host.isConnected) return;                    // My Team re-rendered meanwhile; that render started its own load
    if (!trades.length) { host.innerHTML = `${head}<div class="hint">No trades in your league yet.</div>`; return; }
    const side = (s) => `<div class="tr-side"><div class="tr-team">${esc(s.team)} <span class="muted small">gets</span></div>${s.receives.map((x) => `<div class="tr-item ${x.kind}">${esc(x.name)}</div>`).join("") || `<div class="muted small">nothing</div>`}</div>`;
    host.innerHTML = head +
      trades.slice(0, 10).map((t) => `<div class="tr-card${t.is_new ? " is-new" : ""}"><div class="tr-head">${t.week != null ? `Week ${esc(t.week)}` : esc(t.at ? new Date(t.at).toLocaleDateString(undefined, { month: "short", day: "numeric" }) : "—")}${t.is_new ? ` <span class="lk lk-open">NEW</span>` : ""}${t.status ? ` <span class="lk">${esc(t.status)}</span>` : ""}${t.votes ? ` <span class="muted small">${esc(t.votes.approved)} approve · ${esc(t.votes.vetoed)} veto</span>` : ""}</div><div class="tr-sides">${t.sides.map(side).join("")}</div></div>`).join("");
    try { localStorage.setItem(seenKey, JSON.stringify(trades.map((t) => t.id))); } catch (e) { /* storage unavailable */ }
  } catch (e) {
    if (!host.isConnected) return;
    if (!attempt) { setTimeout(() => { if (host.isConnected) loadTradesPanel(1); }, 3000); return; }   // one quiet retry
    const msg = timedOut ? "Loading trades took too long." : (e && e.message) || "Couldn't load trades.";
    host.innerHTML = `${head}<div class="hint">${esc(msg)} <button type="button" class="pill" id="tr-retry">Try again</button></div>`;
    $("#tr-retry")?.addEventListener("click", () => loadTradesPanel());
  } finally {
    if (timer) clearTimeout(timer);
  }
}

$("#myteam-gate-btn")?.addEventListener("click", (e) => (e.currentTarget.dataset.retry ? loadMyTeam() : goToLeagueConnect()));

// ---------------------------------------------------------------- draft ----
let draftPollHandle = null;
let draftTeamNames = {};   // roster_id -> team_name, for the active league

let draftEpoch = 0;       // bumped on every stop, so a request still in flight can tell it was abandoned
function stopDraftPolling() {
  draftEpoch++;
  if (draftPollHandle) { clearInterval(draftPollHandle); draftPollHandle = null; }
}

function needBadge(mult) {
  if (mult >= 1.2) return `<span class="need-badge need">NEED</span>`;
  if (mult <= 0.9) return `<span class="need-badge deep">DEEP</span>`;
  return "";
}

function runBadge(mult) {
  return mult > 1 ? `<span class="need-badge run" title="This position is going off the board fast (4+ of the last 8 picks)">RUN</span>` : "";
}

function renderDraftBoard(d) {
  const content = $("#draft-content");
  const onClockName = d.on_the_clock_roster_id != null ? (draftTeamNames[d.on_the_clock_roster_id] || `Roster #${d.on_the_clock_roster_id}`) : "—";
  const isMe = d.on_the_clock_roster_id === d.my_roster_id;

  let html = "";

  // A finished draft has nothing live to track — say so plainly instead of
  // showing a "COMPLETE" status bar next to best-available "advice" for
  // picks that already happened, possibly seasons ago.
  if (d.is_complete) {
    html += `<div class="draft-complete-banner">
      <span class="draft-complete-icon">🏁</span>
      <div>
        <div class="draft-complete-title">${esc(d.season || "This")} Draft — Complete</div>
        <div class="draft-complete-sub">${esc(d.total_picks)} picks across ${esc(d.rounds)} rounds, ${esc(d.teams)} teams. Nothing live to track — here's the recap.</div>
      </div>
    </div>`;
  } else {
    html += `<div class="draft-status-bar${isMe ? " on-the-clock" : ""}">
      <div class="draft-status-item"><div class="lbl">STATUS</div><div class="val">${esc(d.status).toUpperCase()}</div></div>
      <div class="draft-status-item"><div class="lbl">PICK</div><div class="val">${d.current_pick_no} / ${d.total_picks}</div></div>
      <div class="draft-status-item"><div class="lbl">ON THE CLOCK</div><div class="val${isMe ? " you" : ""}">${isMe ? "YOU" : esc(onClockName)}</div></div>
      ${d.picks_until_mine != null ? `<div class="draft-status-item"><div class="lbl">PICKS UNTIL YOURS</div><div class="val">${esc(d.picks_until_mine)}</div></div>` : ""}
    </div>`;
    if (!d.supported_format) {
      html += `<div class="hint">This draft type (${esc(d.draft_type)}) isn't fully supported yet — showing what we can, but recommendations assume a standard snake draft.</div>`;
    }
  }

  const picksFeed = [...d.picks_made].reverse().slice(0, 40).map((p) => `
    <div class="picks-feed-row">
      <span class="pick-no">#${esc(p.pick_no)}</span>
      <span class="pos-badge">${esc(p.position || "?")}</span>
      <span>${esc(p.player_display_name) || "—"}${teamTagHtml(p.team)}</span>
    </div>`).join("") || `<div class="empty">No picks yet.</div>`;

  if (d.is_complete) {
    const recap = (d.my_picks_recap || []).map((p) => `
      <div class="picks-feed-row">
        <span class="pick-no">R${esc(p.round)}</span>
        <span class="pos-badge">${esc(p.position || "?")}</span>
        <span>${esc(p.player_display_name) || "—"}</span>
        <span class="muted" style="margin-left:auto">Pick #${esc(p.pick_no)}</span>
      </div>`).join("") || `<div class="empty">No picks found for your team in this draft.</div>`;
    html += `<div class="draft-columns">
      <div><div class="section-label">All Picks</div><div class="picks-feed">${picksFeed}</div></div>
      <div><div class="section-label">Your Draft Recap</div><div class="picks-feed">${recap}</div></div>
    </div>`;
  } else {
    const available = d.best_available.map((p, i) => `
      <div class="myteam-roster-row" data-pid="${esc(p.player_id)}">
        <span class="rank-cell">${i + 1}</span>
        <img ${headshotAttrs(p)} alt="">
        <span class="pos-badge">${esc(p.position)}</span>
        <span>${playerNameHtml(p)}${needBadge(p.need_multiplier)}${runBadge(p.run_multiplier)}</span>
        <span class="proj-num">${FMT.d1(p.ADJ_SCORE)}</span>
      </div>`).join("");
    html += `<div class="draft-columns">
      <div><div class="section-label">Recent Picks</div><div class="picks-feed">${picksFeed}</div></div>
      <div><div class="section-label">Best Available (need-adjusted)</div><div class="board-wrap" style="padding:4px 12px;max-height:480px;overflow-y:auto;">${available}</div></div>
    </div>`;
  }

  const listScroll = content.querySelector(".board-wrap")?.scrollTop || 0;     // the 6 s refresh must not snap the list back to the top
  content.innerHTML = html;
  const list = content.querySelector(".board-wrap");
  if (list && listScroll) list.scrollTop = listScroll;
  content.querySelectorAll(".myteam-roster-row").forEach((row) => {
    row.addEventListener("click", () => openPlayerModal(row.dataset.pid));
  });
}

async function loadDraftBoard(draftId) {
  const content = $("#draft-content");
  content.style.display = "";
  content.innerHTML = `<div class="loading">Loading draft…</div>`;
  stopDraftPolling();
  const epoch = draftEpoch;
  try {
    const d = await api(`/api/draft/${draftId}?${scoringQS().replace(/^&/, "")}`);
    if (epoch !== draftEpoch || state.tab !== "draft") return;      // left the tab or picked another draft while it loaded
    renderDraftBoard(d);
    if (!d.is_complete) {
      let fails = 0;
      draftPollHandle = setInterval(async () => {
        if (document.hidden) return;                 // no point polling a background tab
        if (state.tab !== "draft" || epoch !== draftEpoch) { stopDraftPolling(); return; }
        try {
          const fresh = await api(`/api/draft/${draftId}?${scoringQS().replace(/^&/, "")}`);
          if (epoch !== draftEpoch || state.tab !== "draft") return;
          fails = 0;
          renderDraftBoard(fresh);
        } catch (e) {
          // One failed refresh (a deploy, a dropped signal) must not freeze a live draft: keep trying, give up after 5 in a row.
          if (epoch === draftEpoch && (e.sessionExpired || ++fails >= 5)) stopDraftPolling();
        }
      }, 6000);
    }
  } catch (e) {
    if (epoch !== draftEpoch || e.sessionExpired) return;
    content.innerHTML = `<div class="empty">${esc(e.message)}</div>`;
  }
}

async function loadDraftTab() {
  const gate = $("#draft-gate");
  const picker = $("#draft-picker");
  const content = $("#draft-content");
  resetGate(gate);
  gate.style.display = "none"; picker.style.display = "none"; content.style.display = "none";

  if (!state.user || !activeTeam()) {
    gate.style.display = "";
    return;
  }

  if (activeTeam().platform === "espn") {
    gate.style.display = "";
    gate.querySelector(".gate-sub").textContent = "Live draft tracking reads Sleeper's draft feed, and ESPN has no public one. Switch to a Sleeper league in the sidebar to use the Draft Board.";
    return;
  }

  try {
    const snap = await api(`/api/sleeper/${activeTeam().league_id}`);
    draftTeamNames = {};
    snap.teams.forEach((t) => { draftTeamNames[t.roster_id] = t.team_name; });

    const data = await api("/api/myteam/drafts");
    if (!data.drafts.length) {
      picker.style.display = "";
      picker.innerHTML = `<div class="empty draft-empty">
        <div>Your league's draft shows up here once it's set up in Sleeper.</div>
        <div class="draft-empty-actions">
          <button type="button" class="pill" data-go-tab="board">Open Big Board</button>
          <button type="button" class="pill" data-go-tab="mockdraft">Try a mock draft</button>
        </div></div>`;
      picker.querySelectorAll("[data-go-tab]").forEach((b) => b.addEventListener("click", () => switchTab(b.dataset.goTab)));
      return;
    }
    if (data.drafts.length === 1) {
      loadDraftBoard(data.drafts[0].draft_id);
      return;
    }
    picker.style.display = "";
    picker.innerHTML = `<div class="hint">This league has multiple drafts — pick one:</div>
      <div class="draft-picker-list">${data.drafts.map((d) => `
        <button class="pill" data-draft="${esc(d.draft_id)}">${esc(d.season)} · ${esc(d.status)}</button>
      `).join("")}</div>`;
    picker.querySelectorAll("button[data-draft]").forEach((b) => {
      b.addEventListener("click", () => { picker.style.display = "none"; loadDraftBoard(b.dataset.draft); });
    });
  } catch (e) {
    if (isServerFailure(e)) { showGateRetry(gate, "Couldn't load the draft board"); return; }
    gate.style.display = "";
    gate.querySelector(".gate-sub").textContent = e.message;
  }
}

$("#draft-gate-btn")?.addEventListener("click", (e) => (e.currentTarget.dataset.retry ? loadDraftTab() : goToLeagueConnect()));

// --------------------------------------------------------- trade finder ----
function playerChipsHtml(players) {
  return players.map((p) => `
    <div class="ts-player">
      <img ${headshotAttrs(p)} alt="">
      <span>${playerNameHtml(p)}</span>
    </div>`).join("");
}

// Purely presentational: the backend doesn't hand back a tier for a
// suggestion (just a real value_diff), so bucket it here the same way
// needBarClass() buckets a real need multiplier — a percentage of what
// you're giving up, not a fixed points cutoff, since "give" value scale
// varies a lot by player tier. Reuses the exact tier CSS/icons the Trade
// Analyzer already defines (.trade-tier-badge.tier-*) for visual parity.
function tradeReasonsHtml(s) {
  const r = s.reasons;
  if (!r || (!r.you.length && !r.them.length)) return "";
  const list = (title, items) => items.length ? `<div class="tr-why"><div class="tr-why-t">${esc(title)}</div><ul>${items.map((x) => `<li>${esc(x)}</li>`).join("")}</ul></div>` : "";
  return `<div class="tr-reasons">${list("Why you'd do it", r.you)}${list(`Why ${s.opponent_team_name} might`, r.them)}</div>`;
}

function tradeFinderTier(pctDiff) {
  if (pctDiff >= 15) return { css: "tier-great", label: "Great Value", icon: "🔥" };
  if (pctDiff >= 5) return { css: "tier-good", label: "Good Value", icon: "📈" };
  if (pctDiff >= -5) return { css: "tier-fair", label: "Fair Trade", icon: "⚖️" };
  if (pctDiff >= -20) return { css: "tier-questionable", label: "Slight Overpay", icon: "🤔" };
  return { css: "tier-bad", label: "Overpay", icon: "📉" };
}

// Realistic ways to land one specific player: the same trade finder, told who to get. Every suggestion includes him.
let finderVersion = 0;
async function runAcquire(results, version) {
  const want = state.tradeWant;
  const head = `<div class="tf-acquire"><div><span class="tf-acquire-k">Finding a trade for</span> <b>${esc(want.name)}</b></div>
    <button type="button" class="link-btn" id="tf-acquire-clear">Clear</button></div>`;
  results.innerHTML = head + `<div class="trade-analyzing"><div class="trade-scan-bar"></div><span>Looking for realistic offers for ${esc(want.name)}…</span></div>`;
  stillWorking(results.querySelector(".trade-analyzing span"));
  $("#tf-acquire-clear").addEventListener("click", () => { state.tradeWant = null; loadTradeFinder(); });
  try {
    const url = `/api/trade-finder?${(scoringQS() + `&want=${encodeURIComponent(want.player_id)}`).replace(/^&/, "")}`;
    const data = await api(url);
    if (version !== finderVersion) return;
    const t = data.target || {};
    const holder = results.querySelector(".trade-analyzing");
    if (!data.suggestions.length) {
      const why = t.on_my_roster ? `${esc(want.name)} is already on your team.`
        : !t.on_a_roster ? `${esc(want.name)} isn't on a roster in your league, so there's no trade to make. Check the waiver wire instead.`
        : `No realistic offer for ${esc(want.name)} turns up from ${esc(t.owner_team_name)} right now: every package that matches his value either costs you a starter you need or wouldn't help them. Try the builder below to make your own offer.`;
      holder.outerHTML = `<div class="empty tf-empty">${why}</div>`;
      return;
    }
    holder.outerHTML = `<div id="tf-acquire-results"></div>`;
    renderTradeFinderResults($("#tf-acquire-results"), data, url, version);
  } catch (e) {
    if (version !== finderVersion) return;
    results.querySelector(".trade-analyzing").replaceWith(retryBox(e.message, () => runAcquire(results, version)));
  }
}

async function loadTradeFinder(giveIds) {
  const version = ++finderVersion;
  const block = $("#trade-finder-block");
  if (!state.user || !activeTeam()) { block.style.display = "none"; return; }
  block.style.display = "";
  if (giveIds) state.tradeWant = null;       // shopping your own players or scanning replaces a pending "find a trade"
  await renderShopPicker();
  if (version !== finderVersion) return;
  if (!giveIds && state.tradeWant) { runAcquire($("#trade-finder-results"), version); $("#shop-clear-btn").style.display = "none"; return; }

  const results = $("#trade-finder-results");
  const clearBtn = $("#shop-clear-btn");
  clearBtn.style.display = state.shopSelected.size ? "" : "none";
  $("#shop-count").textContent = state.shopSelected.size ? " · " + state.shopSelected.size + " selected" : "";

  if (!giveIds) {
    results.innerHTML = '<div class="hint">Get up to three offers at a time. Choose players above to narrow the search.</div>';
    return;
  }
  $(".tf-choose").open = false;
  // Same scan-bar treatment as the Trade Analyzer's "Analyzing trade…" state
  // — this used to be a bare loading string, at a visibly lower visual tier
  // than the rest of the Trade tab.
  results.innerHTML = `<div class="trade-analyzing"><div class="trade-scan-bar"></div><span>Scanning the league for realistic trades…</span></div>`;
  stillWorking(results.querySelector(".trade-analyzing span"));
  try {
    const giveQS = giveIds.map((id) => `&give=${encodeURIComponent(id)}`).join("");
    // NOT `scoringQS().replace("&","?")` — that's a no-op when scoringQS()
    // is empty (the common default-scoring case), leaving giveQS glued
    // straight onto the path with no "?" at all: "/api/trade-finder&give=…"
    // is a literal 404 to the router, not a query string — exactly the
    // "trade finder always says Not Found" bug. A literal "?" plus
    // stripping one leading "&" is well-formed either way.
    const query = (scoringQS() + giveQS).replace(/^&/, "");
    const url = query ? `/api/trade-finder?${query}` : "/api/trade-finder";
    const data = await api(url);
    if (version !== finderVersion) return;
    if (!data.suggestions.length) {
      results.innerHTML = `<div class="empty tf-empty">No matching offers right now. Try another selection or build a trade.</div>`;
      return;
    }
    renderTradeFinderResults(results, data, url, version);
  } catch (e) {
    if (version !== finderVersion) return;
    results.replaceChildren(retryBox(e.message, () => loadTradeFinder(giveIds)));
  }
}

function renderTradeFinderResults(results, data, url, version, previous = 0) {
  const shown = data.suggestions;
  if (!previous) results.replaceChildren();
  const batch = document.createElement("div");
  const approved = shown.some((s) => s.analysis?.verdict?.status === "APPROVED");
  let html = !previous && !approved
    ? `<div class="tf-summary">These offers need adjustments. Check the suggested changes below.</div>` : "";
  html += shown.map((s, i) => `
      <div class="trade-suggestion tf-clickable${!previous && i === 0 && s.kind !== "fair" && s.analysis?.verdict?.status === "APPROVED" ? " best-value" : ""}" data-idx="${i}" tabindex="0" role="button" aria-label="Open trade details" style="animation-delay:${Math.min(i, 8) * 70}ms">
        <div class="ts-opp"><span>vs ${esc(s.opponent_team_name)}</span>${s.kind === "fair" ? `<span class="badge-fair">DEAD EVEN</span>` : ""}${!previous && i === 0 && s.analysis?.verdict?.status === "APPROVED" ? `<span class="badge-recommended">TOP PICK</span>` : ""}</div>
        <div class="ts-swap">
          <div class="ts-side"><b class="ll-kicker">You send</b>${playerChipsHtml(s.you_give)}</div>
          <div class="ts-swap-icon">⇄</div>
          <div class="ts-side"><b class="ll-kicker">You receive</b>${playerChipsHtml(s.you_get)}</div>
        </div>
        ${tradeVerdictHtml(s.analysis, true)}
        <div class="ts-footer">
          <button type="button" class="pill" data-details="${i}">Verdict</button>
          <button type="button" class="pill" data-offer="${i}">Tweak in builder</button>
        </div>
      </div>`).join("");
  batch.innerHTML = html;
  results.append(batch);
  batch.querySelectorAll("button[data-details]").forEach((b) => b.addEventListener("click", (e) => { e.stopPropagation(); openTradeVerdict(suggestionToCtx(shown[Number(b.dataset.details)])); }));
  if (data.next_cursor) {
    const more = document.createElement("button");
    more.type = "button";
    more.className = "pill tf-more";
    more.textContent = "Find more";
    more.addEventListener("click", async () => {
      if (more.disabled || version !== finderVersion) return;
      more.disabled = true;
      more.textContent = "Finding trades…";
      try {
        const next = await api(`${url}${url.includes("?") ? "&" : "?"}cursor=${encodeURIComponent(data.next_cursor)}`);
        if (version !== finderVersion) return;
        more.remove();
        renderTradeFinderResults(results, next, url, version, previous + shown.length);
      } catch (e) {
        if (version !== finderVersion) return;
        more.disabled = false;
        more.textContent = "Find more";
        showToast(e.message, "error");
      }
    });
    results.append(more);
  }
  if (previous) batch.querySelector(".tf-clickable")?.focus({preventScroll: true});
  batch.querySelectorAll("button[data-offer]").forEach((b) => {
    b.addEventListener("click", (e) => {
      e.stopPropagation();
      loadTradeIntoBuilder(shown[Number(b.dataset.offer)]);
    });
  });
  batch.querySelectorAll(".tf-clickable").forEach((card) => {
    const open = () => openTradeVerdict(suggestionToCtx(shown[Number(card.dataset.idx)]));
    card.addEventListener("click", (e) => { if (!e.target.closest("button, summary, details, a")) open(); });
    card.addEventListener("keydown", (e) => { if ((e.key === "Enter" || e.key === " ") && e.target === card) { e.preventDefault(); open(); } });
  });
}

function loadTradeIntoBuilder(offer) {
  if (offer.opponent_roster_id == null) return showToast("This offer is missing its partner. Refresh Trade Finder.");
  closeTradeVerdict();
  selectTradeTool("builder");
  selectTradeSide("a");
  loadTradeAnalyzer(offer);
  $("#trade-tabs").scrollIntoView({behavior: reducedMotion() ? "auto" : "smooth", block: "start"});
}

function tdPlayerRowHtml(p) {
  const tierN = p.tier;
  const flags = [p.injury_status && `<span class="injury-flag questionable">${esc(p.injury_status)}</span>`, p.bye && `<span class="muted small">Bye wk ${esc(p.bye)}</span>`].filter(Boolean).join(" ");
  return `<div class="td-player">
    <img ${headshotAttrs(p)} alt="">
    <div class="td-pinfo"><div class="name">${esc(p.player_display_name || p.name)}${teamTagHtml(p.recent_team)}</div>
      <div class="meta">${esc(p.position)}${tierN ? ` · Tier ${esc(tierN)}` : ""} ${flags}</div></div>
    <div class="td-pnums"><div><b>${p.trade != null ? FMT.d1(p.trade) : "—"}</b><small>chart value</small></div>
      <div><b>${p.value != null ? FMT.d1(p.value) : "—"}</b><small>proj PPG</small></div></div>
  </div>`;
}

function openTradeDetail(s) {
  if (!s) return;
  const a = s.analysis, c = a?.context || {};
  const total = (ps) => ps.reduce((t, p) => t + (p.trade || 0), 0);
  const benched = (list) => list?.length ? list.map((x) => `${esc(x.name)} (${FMT.d1(x.proj_ppg)} PPG)`).join(", ") : "nobody";
  const tags = (arr) => (arr && arr.length ? arr.map(esc).join(", ") : "none");
  const root = $("#modal-root");
  root.innerHTML = `<div class="modal-backdrop"><div class="modal tdetail">
    <div class="modal-header"><div><h2>Trade with ${esc(s.opponent_team_name)}</h2>
      <div class="muted">${s.kind === "fair" ? "Dead even on the trade chart" : "Helps both lineups"} · everything the engine checked</div></div>
      <button class="modal-close" aria-label="Close">✕</button></div>
    <div class="td-sides">
      <div class="td-side"><div class="section-label">You give <span class="muted">· ${FMT.d1(total(s.you_give))} chart value</span></div>${s.you_give.map(tdPlayerRowHtml).join("")}</div>
      <div class="td-side"><div class="section-label">You get <span class="muted">· ${FMT.d1(total(s.you_get))} chart value</span></div>${s.you_get.map(tdPlayerRowHtml).join("")}</div>
    </div>
    ${a ? tradeVerdictHtml(a, false) : ""}
    ${a ? `<div class="td-ctx">
      <div class="section-label">Lineup moves</div>
      <p><b>You:</b> ${benched(c.user_starter_replaced)} would lose a starting spot.<br><b>${esc(s.opponent_team_name)}:</b> ${benched(c.opponent_starter_replaced)} would lose a starting spot.</p>
      <div class="section-label">Both teams</div>
      <p><b>You</b> (${esc(c.user_record || "no record yet")}): needs ${tags(c.user_weaknesses)}; strong at ${tags(c.user_strengths)}.<br>
      <b>${esc(s.opponent_team_name)}</b> (${esc(c.opponent_record || "no record yet")}${c.opponent_archetype ? `, ${esc(c.opponent_archetype)}` : ""}): needs ${tags(c.opponent_weaknesses)}; strong at ${tags(c.opponent_strengths)}.</p>
    </div>` : ""}
    <div class="td-actions"><button class="primary-btn" id="td-load">Load into builder</button><button class="pill" id="td-close">Close</button></div>
  </div></div>`;
  syncModalScrollLock();
  root.querySelector(".modal-backdrop").addEventListener("click", (e) => { if (e.target.classList.contains("modal-backdrop")) closeModal(); });
  root.querySelector(".modal-close").addEventListener("click", closeModal);
  $("#td-close").addEventListener("click", closeModal);
  $("#td-load").addEventListener("click", () => { closeModal(); loadTradeIntoBuilder(s); });
  wireTradeVerdict(root);
}

// Shared "my own roster" cache — both the Trade Finder's shop picker and
// the Start/Sit picker draw from the same synced roster, one fetch covers both.
async function ensureMyRoster() {
  if (!state.shopRoster.length) {
    const owner = activeTeam();
    const data = await api(`/api/myteam?${scoringQS().replace(/^&/, "")}`);
    if (owner !== activeTeam()) return [];
    state.shopRoster = data.my_team.players;
  }
  return state.shopRoster;
}

async function renderShopPicker() {
  const picker = $("#shop-roster-picker");
  try {
    await ensureMyRoster();
  } catch (e) {
    picker.replaceChildren(retryBox(e.message, () => loadTradeFinder()));
    return;
  }
  // Trade Finder's backend (engine/tools.py trade_finder) can only value
  // a QB/RB/WR/TE that's actually in the scored board — DEF/K (which
  // never get a personal SCORE, see _defense_row/_kicker_row) and any
  // currently-unscored fallback player throw a hard ValueError if
  // selected as something to shop, surfacing as "trade finder doesn't
  // work" with no clue why. Filtering them out of the picker here fixes
  // the actual bug (offering a selection the backend can't handle) —
  // the fuller fix, giving DEF/K real shoppable trade values, is a
  // separate, bigger backend feature, not this bug's fault line.
  const shoppable = state.shopRoster.filter((p) => POSITIONS.includes(p.position) && p.SCORE != null && !p.inactive_roster);
  picker.innerHTML = shoppable.map((p) => `
    <button type="button" class="shop-chip${state.shopSelected.has(p.player_id) ? " selected" : ""}" data-pid="${esc(p.player_id)}">
      <img ${headshotAttrs(p)} alt="">
      <span class="pos-badge">${esc(p.position)}</span>
      <span>${playerNameHtml(p)}</span>
    </button>
  `).join("");
  picker.querySelectorAll(".shop-chip").forEach((chip) => {
    chip.addEventListener("click", () => {
      const pid = chip.dataset.pid;
      if (state.shopSelected.has(pid)) state.shopSelected.delete(pid);
      else {
        if (state.shopSelected.size >= 2) { showToast("Shop one or two players at a time."); return; }
        state.shopSelected.add(pid);
      }
      chip.classList.toggle("selected");
      $("#shop-count").textContent = state.shopSelected.size ? " · " + state.shopSelected.size + " selected" : "";
      $("#shop-clear-btn").style.display = state.shopSelected.size ? "" : "none";
      finderVersion++;
      state.tradeWant = null;
      $("#trade-finder-results").replaceChildren();
      updateFindButton();
    });
  });
  updateFindButton();
}

function updateFindButton() {
  $("#tf-scan-btn").textContent = state.shopSelected.size ? "Find trades for selected" : "Find my best trades";
}

function initTradeFinder() {
  $("#tf-scan-btn").onclick = async (event) => {
    const button = event.currentTarget;
    button.disabled = true;
    try { await loadTradeFinder([...state.shopSelected]); }
    finally { button.disabled = false; }
  };
  $("#shop-clear-btn").addEventListener("click", () => {
    state.shopSelected.clear();
    updateFindButton();
    loadTradeFinder();
  });
}

// ---------------------------------------------------------------- news ----
// -------------------------------------------------------- live scores ----
// Real in-game NFL scores (see /api/live-scores + engine/live_scores.py)
// — free, public, no key. Lives on My Team since that's the home tab;
// polls on a short interval only while that tab is actually the one
// showing, so it isn't hammering ESPN's endpoint from a background tab.
// ESPN and nflverse spell a few teams differently (TEAM_ALIAS, above); fold
// both to one key so a roster team lines up with a scoreboard team.
const teamKey = (t) => { const a = String(t || "").toUpperCase(); return TEAM_ALIAS[a] || a; };

// {team: how many of your players are on it}, from a My Team card.
function rosterTeamCounts(team) {
  const out = {};
  ((team && team.players) || []).forEach((p) => {
    const k = teamKey(p.recent_team);
    if (k) out[k] = (out[k] || 0) + 1;
  });
  return out;
}

function myPlayersInGame(g) {
  const m = state.myTeamAbbrs || {};
  return (m[teamKey(g.away.abbr)] || 0) + (m[teamKey(g.home.abbr)] || 0);
}

const GB_GROUPS = [["QB", "Quarterbacks"], ["RB", "Running backs"], ["WR", "Wide receivers"], ["TE", "Tight ends"], ["K", "Kickers"]];
const GB_GROUP_OF = { QB: "QB", RB: "RB", FB: "RB", WR: "WR", TE: "TE", K: "K", PK: "K" };

function gamePlayerHtml(p, team) {
  const pts = p.fantasy_points == null ? "" : `<b class="gb-pts">${FMT.d1(p.fantasy_points)}</b>`;
  const fb = initialsAvatarUri(p.name);
  const photo = p.headshot ? `<img class="gb-photo" src="${proxyImg(p.headshot)}" data-fb="${fb}" alt="" loading="lazy">` : `<img class="gb-photo" src="${fb}" alt="">`;
  const logo = team && team.logo ? `<img class="gb-tlogo" src="${proxyImg(team.logo)}" data-fb-hide="1" alt="">` : "";
  return `<div class="gb-player${p.mine ? " mine" : ""}">
    ${photo}
    <div class="gb-main">
      <div class="gb-head"><span class="gb-name">${p.mine ? '<span class="gb-star" title="On your team">★</span> ' : ""}${esc(p.name)}</span>${pts}</div>
      <div class="gb-sub">${logo}<span>${esc(p.position || "")} · ${esc(p.team || (team && team.abbr) || "")}</span></div>
      ${(p.lines || []).map((l) => `<div class="gb-line"><span class="gb-lbl">${esc(l.label)}</span>${esc(l.text)}</div>`).join("")}
    </div>
  </div>`;
}

function gameTeamHtml(t) {
  const groups = GB_GROUPS.map(([code, label]) => [label, (t.players || []).filter((p) => GB_GROUP_OF[p.position] === code)]).filter(([, ps]) => ps.length);
  const rest = (t.players || []).filter((p) => !GB_GROUP_OF[p.position]);
  const logo = t.logo ? `<img class="gb-teamlogo" src="${proxyImg(t.logo)}" data-fb-hide="1" alt="">` : "";
  return `<div class="gb-team">
    <button type="button" class="gb-team-head" data-team-page="${esc(t.abbr)}">${logo}<span>${esc(t.name || t.abbr)}</span><span class="gb-go" aria-hidden="true">›</span></button>
    ${groups.map(([label, ps]) => `<div class="gb-group">${esc(label)}</div>${ps.map((p) => gamePlayerHtml(p, t)).join("")}`).join("") || `<div class="muted">No stats yet.</div>`}
    ${rest.length ? `<details class="gb-rest"><summary>Defense &amp; other (${rest.length})</summary>${rest.map((p) => gamePlayerHtml(p, t)).join("")}</details>` : ""}
  </div>`;
}

function gameBodyHtml(box) {
  const teams = box.teams || [];
  if (!teams.length) return `<div class="empty">No box score yet. It appears once the game kicks off.</div>`;
  const mineLine = box.mine_count
    ? `<div class="gb-mine-summary">Your players in this game: <b>${box.mine_count}</b> · <b>${FMT.d1(box.mine_points)}</b> fantasy pts</div>`
    : "";
  return mineLine + `<div class="gb-teams">${teams.map(gameTeamHtml).join("")}</div>`;
}

// ---- team page: record, next game outlook, weekly results, stats and a roster of clickable player profiles ----
function teamPageMarkup(d) {
  return TeamPageUI.html(d, { esc, d1: FMT.d1, statusFlags: statusFlagsHtml, headshotAttrs, proxyImg, theme: TeamTheme.get(d.team) || {} });
}

async function openTeamModal(code) {
  const seq = ++teamModalSeq;
  const root = $("#modal-root");
  document.body.classList.add("tp-open");
  root.innerHTML = `<div class="modal-backdrop"><div class="modal tp-modal"><div class="modal-header"><div></div><button class="modal-close" aria-label="Close">✕</button></div>
    <div id="tp-body">${skeletonRows(6, 2)}</div></div></div>`;
  syncModalScrollLock();
  root.querySelector(".modal-backdrop").addEventListener("click", (e) => {
    if (e.target.classList.contains("modal-backdrop")) closeModal();
    const pl = e.target.closest(".tp-player");
    if (pl) openPlayerModal(pl.dataset.player, pl.dataset.opp);
  });
  root.querySelector(".modal-close").addEventListener("click", closeModal);
  try {
    const qs = scoringQS().replace(/^&/, "");
    const d = await api(`/api/team/${encodeURIComponent(code)}${qs ? "?" + qs : ""}`);
    const body = $("#tp-body");
    if (body && seq === teamModalSeq) body.innerHTML = teamPageMarkup(d);
  } catch (e) {
    const body = $("#tp-body");
    if (body && seq === teamModalSeq) body.innerHTML = `<div class="empty">Couldn't load this team. Try again in a moment.</div>`;
  }
}

// one delegated listener: the theme pill and any team name/logo marked data-team-page open the team page
document.addEventListener("click", (e) => {
  const el = e.target.closest ? e.target.closest("[data-team-page]") : null;
  if (el && el.dataset.teamPage) openTeamModal(el.dataset.teamPage);
});

var gameModalTimer = null;
var teamModalSeq = 0;

// The Live tab (static/live.js) owns the scoreboard, the game deep dive and its polling.
function initLiveScores() {
  if (window.LiveTab) LiveTab.init();
}

function initNews() {
  $("#news-scope-tabs").querySelectorAll("button[data-scope]").forEach((b) => {
    b.addEventListener("click", () => {
      if (state.newsScope === b.dataset.scope) return;
      state.newsScope = b.dataset.scope;
      $("#news-scope-tabs").querySelectorAll("button[data-scope]").forEach((x) => x.classList.toggle("active", x === b));
      loadNews();
    });
  });
}

// Real publisher photos (RSS enclosure, or the article's own og:image —
// see engine/news.py) — a headline whose image fails to load just drops
// back to a text-only card instead of showing a broken image.
function newsTagsHtml(it) {
  if (it.match_kind === "team") {
    return `<div class="news-matched"><span class="tag soft team">Team news</span>${(it.matched_teams || []).map((t) => `<span class="tag soft">${esc(t)}</span>`).join("")}</div>`;
  }
  return it.matched_players && it.matched_players.length
    ? `<div class="news-matched">${it.matched_players.map((m) => `<span class="tag soft">${esc(m.name)}</span>`).join("")}</div>` : "";
}

function newsCardHtml(it, featured, i) {
  // The story's own photo when we have it; until then (or when the feed has none) the headshot of the player it
  // is about, else his team's logo, so every card has a picture on first paint.
  const src = it.image || it.fallback_image;
  const isFallback = !it.image && !!it.fallback_image;
  return `<a class="news-card${featured ? " featured" : ""}" href="${safeUrl(it.link)}" target="_blank" rel="noopener noreferrer" style="animation-delay:${Math.min(i, 8) * 50}ms">
    <div class="news-img-wrap${src ? "" : " no-image"}${isFallback ? " is-fallback" : ""}">
      ${src ? `<img src="${proxyImg(src)}" alt="" loading="lazy" decoding="async" data-news-img="1" data-fb-noimage-wrap="1"${isFallback ? ` data-news-is-fallback="1"` : (it.fallback_image ? ` data-news-fallback="${proxyImg(it.fallback_image)}"` : "")}>` : ""}
      ${featured ? `<span class="news-badge">FEATURED</span>` : ""}
    </div>
    <div class="news-body">
      <div class="news-meta"><span>${esc(it.source)}</span><span>·</span><span>${esc(timeAgo(it.ts, it.published))}</span></div>
      ${newsTagsHtml(it)}
      <div class="news-title">${esc(it.title)}</div>
      <div class="news-summary">${esc(it.summary)}</div>
    </div>
  </a>`;
}

function renderNews(data, scope) {
  const list = $("#news-list");
  const src = (data.sources || []).join(", ");
  if (data.requires_team) {
    $("#news-hint").textContent = `${state.user ? "Connect a league in Settings" : "Sign in and connect a league"} to see ${scope === "opponent" ? "opponent" : "your team's"} news.`;
    list.innerHTML = `<div class="empty">${state.user ? `Connect a Sleeper or ESPN league to unlock this tab. <button type="button" class="pill" data-go-settings="1">${state.teams.length ? "Go to Settings" : "Connect your league"}</button>` : `Sign in and connect a league to unlock this tab. <button type="button" class="pill" data-go-settings="1">Sign in</button>`}</div>`;
    list.querySelector("[data-go-settings]")?.addEventListener("click", () => (state.user ? goToLeagueConnect() : switchTab("settings")));
    return;
  }
  if (scope === "favorite") {
    const t = TeamTheme.get(data.team);
    $("#news-hint").textContent = `Every headline about the ${t ? t.city + " " + t.name : "team"}${src ? ` (${src})` : ""}.`;
    if (!data.items.length) { list.innerHTML = `<div class="empty">No headlines about the ${esc(t ? t.name : "team")} right now. Check back later.</div>`; return; }
  } else if (scope === "team") {
    $("#news-hint").textContent = `${data.team_name ? `"${data.team_name}"` : "Your roster"}: stories naming your players, then news about their teams${src ? ` (${src})` : ""}.`;
  } else if (scope === "opponent") {
    $("#news-hint").textContent = data.team_name ? `This week's opponent, "${data.team_name}"${src ? ` (${src})` : ""}.` : "This week's opponent.";
  } else {
    $("#news-hint").textContent = `Every headline from ${src || "the NFL feeds"}; ones about someone in your league come first.`;
  }
  if (data.message) { list.innerHTML = `<div class="empty">${esc(data.message)}</div>`; return; }
  if (!data.items.length) {
    list.innerHTML = `<div class="empty">No headlines about your players or their teams right now. Check back later.</div>`;
    return;
  }
  // The big FEATURED slot is for a story's own photo; a stand-in headshot or logo would just be blown up.
  list.innerHTML = data.items.map((it, i) => newsCardHtml(it, i === 0 && it.match_kind !== "team" && !!it.image, i)).join("");
  // A photo that already failed (or is blocked) before the error listener could see it must not leave an empty box.
  const sweepBroken = () => list.querySelectorAll("img[data-news-img]").forEach((img) => {
    if (img.complete && !img.naturalWidth && img.getAttribute("src")) newsImgGiveUp(img);
  });
  sweepBroken();
  setTimeout(sweepBroken, 4000);
}

// Last answer per tab, kept for a few minutes so switching tabs (or coming back) paints at once while a
// fresh copy loads behind it.
const NEWS_CLIENT_TTL = 5 * 60 * 1000;

// The favorite-team tab: shown (labelled with the team's name) only while a team theme is chosen. First time News opens
// with a team set it becomes the selected tab; choosing the default theme again drops back to My Team.
function syncNewsFavTab() {
  const btn = $("#news-fav-tab");
  const t = TeamTheme.get(TeamTheme.current());
  if (btn) { btn.hidden = !t; if (t) btn.textContent = t.name; }
  if (t && !state.newsFavSeen) { state.newsFavSeen = true; state.newsScope = "favorite"; }
  if (!t && state.newsScope === "favorite") state.newsScope = "team";
  $("#news-scope-tabs").querySelectorAll("button[data-scope]").forEach((x) => x.classList.toggle("active", x.dataset.scope === state.newsScope));
}

async function loadNews() {
  const list = $("#news-list");
  syncNewsFavTab();
  const scope = state.newsScope;
  const fav = TeamTheme.current();
  // keyed by who is looking and at which team, so a sign-out or a league switch never shows someone else's stories
  const t = (typeof activeTeam === "function" && activeTeam()) || {};
  const key = `${state.user ? state.user.id : 0}|${t.league_id || ""}|${t.roster_id || ""}|${scope}|${scope === "favorite" ? fav : ""}`;
  state.newsCache = state.newsCache || {};
  const cached = state.newsCache[key] && Date.now() - state.newsCache[key].at < NEWS_CLIENT_TTL ? state.newsCache[key] : null;
  if (cached) renderNews(cached.data, scope);
  else list.innerHTML = Array.from({ length: 6 }, () => `<div class="news-card news-skel" aria-hidden="true"><div class="skel news-skel-img"></div><div class="news-body"><div class="skel skel-line short"></div><div class="skel skel-line" style="max-width:none"></div><div class="skel skel-line" style="max-width:70%"></div></div></div>`).join("");
  try {
    const data = await api(`/api/news?scope=${scope}${scope === "favorite" ? "&team=" + encodeURIComponent(fav) : ""}`);
    state.newsCache[key] = { at: Date.now(), data };
    if (state.newsScope === scope) renderNews(data, scope);     // the user may have switched tabs meanwhile
    // Photos are looked up in the background after the first download (engine/news.py), so on a cold server
    // some cards still carry a stand-in headshot/logo. Look again once, a few seconds later, to swap in the real photos.
    state.newsPhotoRetry = state.newsPhotoRetry || {};
    const items = data.items || [];
    if (items.filter((x) => !x.image).length >= Math.max(3, items.length * 0.2) && !state.newsPhotoRetry[key]) {
      state.newsPhotoRetry[key] = true;
      setTimeout(() => { if (state.tab === "news" && state.newsScope === scope) loadNews(); }, 6000);
    }
  } catch (e) {
    if (!cached && state.newsScope === scope) list.innerHTML = `<div class="empty">${esc(e.message)}</div>`;
  }
}

// ------------------------------------------------------------- account ----
function renderAccountButton() {
  const btn = $("#account-btn");
  const initial = state.user ? state.user.username.slice(0, 1).toUpperCase() : "👤";
  btn.innerHTML = `<span class="profile-avatar">${esc(initial)}</span>
    <span class="profile-name">${esc(state.user ? state.user.username : "Sign in")}</span>
    ${state.user ? '<span class="profile-chevron">⋯</span>' : ""}`;
  btn.onclick = () => (state.user ? toggleAccountDropdown() : openAuthModal("login"));
}

// ------------------------------------------------------- notifications ----
// Real, actionable alerts only — right now that's "a starter in your
// current lineup is marked OUT or Doubtful" (Questionable is normal
// noise every week and isn't worth interrupting anyone for).
function computeInjuryNotifications(myTeam) {
  if (!myTeam?.players) return [];
  return myTeam.players
    .filter((p) => p.is_starter && p.injury_status && p.injury_status !== "Questionable")
    .map((p) => ({ player_id: p.player_id, name: p.player_display_name, status: p.injury_status, slot: p.slot || p.position }));
}

function renderNotifBell() {
  const bell = $("#notif-bell");
  const badge = $("#notif-badge");
  const n = state.notifications.length;
  bell.style.display = state.user && n > 0 ? "flex" : "none";
  badge.style.display = n > 0 ? "flex" : "none";
  badge.textContent = n > 9 ? "9+" : String(n);
}

function toggleNotifDropdown() {
  const existing = document.querySelector(".notif-dropdown");
  if (existing) { existing.remove(); return; }
  const bell = $("#notif-bell");
  const rect = bell.getBoundingClientRect();
  const dd = el("div", "notif-dropdown");
  dd.style.top = `${rect.bottom + 8}px`;
  dd.style.left = `${rect.left}px`;
  dd.innerHTML = `<div class="ad-header">Lineup Alerts</div>` + (state.notifications.length
    ? state.notifications.map((n) => `<button data-pid="${esc(n.player_id)}">
        <span class="injury-flag">${esc(n.status.toUpperCase())}</span> ${esc(n.slot)} ${esc(n.name)} is in your starting lineup this week.
      </button>`).join("")
    : `<div class="hint" style="padding:12px 14px">All clear — no starter alerts.</div>`);
  dd.querySelectorAll("button[data-pid]").forEach((b) => b.addEventListener("click", () => { dd.remove(); openPlayerModal(b.dataset.pid); }));
  document.body.appendChild(dd);
  setTimeout(() => document.addEventListener("click", function closeOnce(e) {
    if (!dd.contains(e.target) && !e.target.closest("#notif-bell")) { dd.remove(); document.removeEventListener("click", closeOnce); }
  }), 0);
}

function toggleAccountDropdown() {
  const existing = document.querySelector(".account-dropdown");
  if (existing) { existing.remove(); return; }
  const dd = el("div", "account-dropdown");
  dd.innerHTML = `
    <div class="ad-header"><div class="ad-username">${esc(state.user.username)}</div><div class="ad-email">${esc(state.user.email)}</div></div>
    <button data-go="settings">Settings</button>
    <button data-go="myteam">My Team</button>
    <button id="ad-signout">Sign Out</button>`;
  dd.querySelectorAll("button[data-go]").forEach((b) => b.addEventListener("click", () => { dd.remove(); switchTab(b.dataset.go); }));
  dd.querySelector("#ad-signout").addEventListener("click", doSignOut);
  document.body.appendChild(dd);
  setTimeout(() => document.addEventListener("click", function closeOnce(e) {
    if (!dd.contains(e.target) && e.target.id !== "account-btn") { dd.remove(); document.removeEventListener("click", closeOnce); }
  }), 0);
}

// Everything tied to the signed-in person, dropped in one place (sign out and "session expired" share it).
function clearSignedInState() {
  stopDraftPolling();
  stopMyTeamLive();
  if (window.LiveFx) { LiveFx.stopBackground(); LiveFx.reset(); }
  if (typeof stopChatPolling === "function") stopChatPolling();
  if (window.LiveTab && LiveTab.resetRoster) LiveTab.resetRoster();   // "My players" must not outlive the login
  state.user = null; state.settings = null; state.teams = []; state.leagueScoringDict = null;
  state.shopRoster = []; state.shopSelected = new Set(); state.startsit = [];
  compareVersion++; suggestionVersion++; tradeVersion++; tradeAnalysisVersion++; finderVersion++; waiverVersion++; myTeamVersion++;
  state.tradeA = []; state.tradeB = []; state.tradeOpponentRosterId = null; state.tradeWant = null;
  // Trade alerts and the open verdict belong to the person who signed out: nothing of them survives into the next login.
  Object.assign(tradeHub, { alerts: [], unread: 0, available: true, note: "", loadedAt: 0, pendingAlert: null, last: null });
  closeTradeVerdict();
  renderTradeAlertUi();
  state.notifications = [];
  document.querySelector(".account-dropdown")?.remove();
  document.querySelector(".notif-dropdown")?.remove();
  renderNotifBell();
  renderAccountButton();
  refreshScoringLeagueOption();
  renderSidebarTeams();
  switchTab(DEFAULT_TAB);
}

async function doSignOut() {
  try {
    await api("/api/auth/logout", { method: "POST" });
  } catch (e) {
    // Offline (or the server hiccuped): the login cookie is still live, so say so instead of looking signed out.
    if (e.status !== 401) {
      showToast("Couldn't sign you out because Lineup Lab can't be reached. Check your connection and try again.", "error");
      return;
    }
  }
  clearSignedInState();
  await proceedPastGate(); // sign-in is mandatory — this brings the gate right back
}

// The server said this login is no longer valid (expired, or ended on another device).
let sessionExpiredShown = false;
function handleSessionExpired() {
  if (sessionExpiredShown || !state.user) return;
  sessionExpiredShown = true;
  clearSignedInState();
  renderGateAuth("login");
  const msg = el("div", "form-msg error");
  msg.setAttribute("role", "alert");
  msg.style.margin = "0 0 12px";
  msg.textContent = "Your session ended. Sign in again to keep going.";
  $("#gate-panel .modal-header")?.after(msg);
}

function closeAuthModal() { $("#auth-modal-root").innerHTML = ""; syncModalScrollLock(); }

// The visual (image/tagline/trust points) side of the split-screen auth
// experience — shared between the closable modal and the full-screen
// mandatory gate, just wrapped differently by each caller.
const AUTH_HEADLINE = "Set the lineup that wins.";
const AUTH_SUBCOPY = "Who to start, who to pick up and which trades help, worked out for your own fantasy roster.";
const AUTH_POINTS = ["Start/Sit with the matchup and weather behind each call", "Waivers weighed against the players on your bench",
  "Sleeper leagues, and ESPN in beta", "We only read your league. Nothing gets posted or changed."];
function authVisualPanelHtml(headline, subcopy) {
  return `
    <div class="auth-visual-brand">
      <img src="/icons/icon-192.png" alt="">
      <span>Lineup Lab</span>
    </div>
    <div class="auth-visual-copy">
      <h3>${esc(headline)}</h3>
      <p>${esc(subcopy)}</p>
    </div>
    <ul class="auth-visual-points">
      ${AUTH_POINTS.map((p) => `<li><span class="auth-visual-dot"></span>${p}</li>`).join("")}
    </ul>`;
}

// The form side (tabs, sign-in/create-account form, Google button) — same
// markup and same wiring (validation, submit) regardless of whether it's
// rendered inside the closable modal or the full-screen mandatory gate.
// `onSuccess` is what runs after a real signed-in user comes back — the
// modal closes and re-renders the current tab; the gate moves on to the
// league-sync step or reveals the app.
// True only inside the iOS/Android shell (mobile/ — Capacitor injects window.Capacitor
// into the remote page). Google blocks its sign-in inside an embedded web view
// (disallowed_useragent), so the Google button is web-only for now.
const IS_NATIVE_APP = !!(window.Capacitor && typeof window.Capacitor.isNativePlatform === "function"
  && window.Capacitor.isNativePlatform());

// Light tap feedback from the native Haptics plugin; a no-op on the web.
function nativeHaptic(style = "LIGHT") {
  try { window.Capacitor?.Plugins?.Haptics?.impact({ style }); } catch (_) { /* haptics are cosmetic */ }
}
if (IS_NATIVE_APP) {
  document.addEventListener("click", (e) => {
    if (e.target instanceof Element && e.target.closest("button, .pill, .tab-btn, [role=tab], a.oauth-btn")) nativeHaptic();
  }, { passive: true });
}

function authPanelHtml(mode) {
  return `
    <div class="auth-tabs">
      <button class="auth-tab-btn ${mode === "login" ? "active" : ""}" data-mode="login">Sign in</button>
      <button class="auth-tab-btn ${mode === "signup" ? "active" : ""}" data-mode="signup">Sign up</button>
    </div>
    <div id="auth-form-area"></div>
    ${state.meta?.oauth_google && !IS_NATIVE_APP ? `
      <div class="auth-divider"><span>or</span></div>
      <a class="oauth-btn google" href="/api/auth/google/start${signupSource() ? "?src=" + encodeURIComponent(signupSource()) : ""}">
        <svg viewBox="0 0 18 18" width="18" height="18" aria-hidden="true">
          <path fill="#4285F4" d="M17.64 9.2c0-.64-.06-1.25-.16-1.84H9v3.48h4.84a4.14 4.14 0 0 1-1.8 2.72v2.26h2.92c1.7-1.57 2.68-3.88 2.68-6.62z"/>
          <path fill="#34A853" d="M9 18c2.43 0 4.47-.8 5.96-2.18l-2.92-2.26c-.81.54-1.84.86-3.04.86-2.34 0-4.32-1.58-5.03-3.7H.96v2.33A9 9 0 0 0 9 18z"/>
          <path fill="#FBBC05" d="M3.97 10.72A5.4 5.4 0 0 1 3.68 9c0-.6.1-1.18.29-1.72V4.95H.96A9 9 0 0 0 0 9c0 1.45.35 2.83.96 4.05l3.01-2.33z"/>
          <path fill="#EA4335" d="M9 3.58c1.32 0 2.51.45 3.44 1.35l2.59-2.59C13.46.89 11.43 0 9 0A9 9 0 0 0 .96 4.95l3.01 2.33C4.68 5.16 6.66 3.58 9 3.58z"/>
        </svg>
        Continue with Google
      </a>` : ""}`;
}

// A password input with a Show / Hide button (wired once, below, for every form that uses it).
function passwordFieldHtml(id, label, placeholder, autocomplete) {
  return `<div class="pw-wrap">
    <input type="password" id="${id}" name="password" aria-label="${label}" placeholder="${placeholder}" autocomplete="${autocomplete}" autocapitalize="none" autocorrect="off" spellcheck="false">
    <button type="button" class="pw-toggle" data-pw="${id}" aria-label="Show password" aria-pressed="false">Show</button>
  </div>`;
}
document.addEventListener("click", (e) => {
  const b = e.target instanceof Element && e.target.closest(".pw-toggle");
  if (!b) return;
  const input = document.getElementById(b.dataset.pw);
  const show = input.type === "password";
  input.type = show ? "text" : "password";
  b.textContent = show ? "Hide" : "Show";
  b.setAttribute("aria-pressed", String(show));
});

// One request per submit: a second Enter or tap while it is in flight does nothing.
function onSubmit(form, handler) {
  form.addEventListener("submit", async (e) => {
    e.preventDefault();
    if (form.dataset.busy) return;
    form.dataset.busy = "1";
    try { await handler(); } finally { delete form.dataset.busy; }
  });
}

function wireAuthPanel(container, mode, onSuccess) {
  const renderForm = (m) => {
    const area = $("#auth-form-area");
    const nextLine = document.getElementById("auth-next");
    if (nextLine) nextLine.hidden = m !== "signup";
    const title = document.getElementById("auth-title");
    if (title) title.textContent = m === "signup" ? "Create your account" : "Welcome back";
    if (m === "login") {
      area.innerHTML = `<form class="form-grid" id="auth-form" novalidate>
        <input type="text" id="auth-identifier" name="username" aria-label="Username or email" placeholder="Username or email" autocomplete="username" autocapitalize="none" autocorrect="off" spellcheck="false">
        ${passwordFieldHtml("auth-password", "Password", "Password", "current-password")}
        <button type="submit" class="primary-btn" id="auth-submit">Sign in</button>
        <button class="link-btn" id="auth-forgot" type="button">Forgot password?</button>
        <div class="form-msg" id="auth-msg" role="alert"></div>
      </form>`;
      onSubmit($("#auth-form"), async () => {
        const msg = $("#auth-msg");
        msg.className = "form-msg"; msg.textContent = "";
        if (!$("#auth-identifier").value.trim() || !$("#auth-password").value) {
          msg.className = "form-msg error"; msg.textContent = "Enter your username or email and your password.";
          return;
        }
        try {
          const user = await api("/api/auth/login", {
            method: "POST", headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ identifier: $("#auth-identifier").value.trim(), password: $("#auth-password").value }),
          });
          await onSuccess(user);
        } catch (e) { msg.className = "form-msg error"; msg.textContent = e.message; }
      });
      $("#auth-forgot").addEventListener("click", () => renderForgotForm());
    } else {
      area.innerHTML = `<form class="form-grid signup-form" id="auth-form" novalidate>
        <div class="field">
          <input type="text" id="auth-username" aria-label="Username" placeholder="Username" autocomplete="username" autocapitalize="none" autocorrect="off" spellcheck="false">
          <div class="field-hint" id="hint-username" data-default="3-20 letters, numbers or _">3-20 letters, numbers or _</div>
        </div>
        <div class="field">
          <input type="email" id="auth-email" aria-label="Email" placeholder="Email" autocomplete="email">
          <div class="field-hint" id="hint-email"></div>
        </div>
        <div class="field">
          ${passwordFieldHtml("auth-password", "Password", "Password (8+ characters)", "new-password")}
          <div class="pw-strength" id="pw-strength"><div class="pw-strength-bar" id="pw-strength-bar"></div></div>
          <div class="field-hint" id="hint-password"></div>
        </div>
        <label class="terms-row" for="auth-terms">
          <input type="checkbox" id="auth-terms">
          <span>I agree to the <a href="/legal/terms" target="_blank" rel="noopener">Terms of Service</a> and <a href="/legal/privacy" target="_blank" rel="noopener">Privacy Policy</a></span>
        </label>
        <button type="submit" class="primary-btn" id="auth-submit" disabled>Create account</button>
        <div class="form-msg" id="auth-msg" role="alert">Fill in the fields and tick the box to create your account.</div>
      </form>`;

      const uField = $("#auth-username"), eField = $("#auth-email"), pField = $("#auth-password");
      const termsBox = $("#auth-terms"), submitBtn = $("#auth-submit");
      const uHint = $("#hint-username"), eHint = $("#hint-email"), pHint = $("#hint-password");
      const pwBar = $("#pw-strength-bar");
      const valid = { username: false, email: false, password: false };

      const setHint = (hintEl, fieldEl, text, ok) => {
        hintEl.textContent = text || "";
        hintEl.className = "field-hint" + (text ? (ok ? " ok" : " error") : "");
        fieldEl.classList.toggle("invalid", !!text && !ok);
        fieldEl.classList.toggle("valid", ok === true && !text);
      };

      const checkUsername = () => {
        const v = uField.value.trim();
        if (!v) { setHint(uHint, uField, "", false); uHint.textContent = uHint.dataset.default; valid.username = false; }
        else if (!/^[a-zA-Z0-9_]{3,20}$/.test(v)) {
          setHint(uHint, uField, "3-20 characters: letters, numbers, underscore only.", false);
          valid.username = false;
        } else { setHint(uHint, uField, "", true); uHint.textContent = uHint.dataset.default; uField.classList.add("valid"); valid.username = true; }
        updateSubmit();
      };

      const checkEmail = () => {
        const v = eField.value.trim();
        if (!v) { setHint(eHint, eField, "", false); valid.email = false; updateSubmit(); return; }
        const emailOk = /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v);
        if (!emailOk) {
          setHint(eHint, eField, "That doesn't look like a valid email address.", false);
          valid.email = false; updateSubmit(); return;
        }
        const suggestion = suggestEmailDomain(v);
        if (suggestion) {
          eHint.innerHTML = `Did you mean <button type="button" class="link-btn hint-fix" id="email-fix">${esc(suggestion)}</button>?`;
          eHint.className = "field-hint error";
          eField.classList.add("invalid"); eField.classList.remove("valid");
          $("#email-fix").addEventListener("click", () => { eField.value = suggestion; checkEmail(); });
          valid.email = true; // typo is a soft warning, not a hard block
        } else {
          setHint(eHint, eField, "", true); eField.classList.add("valid");
          valid.email = true;
        }
        updateSubmit();
      };

      const checkPassword = () => {
        const v = pField.value;
        const score = passwordStrength(v);
        pwBar.className = "pw-strength-bar" + (v ? ` s${score}` : "");
        pwBar.style.width = v ? `${(score + 1) * 20}%` : "0%";
        if (!v) { setHint(pHint, pField, "", false); valid.password = false; }
        else if (v.length < 8) {
          setHint(pHint, pField, "At least 8 characters.", false);
          valid.password = false;
        } else if (passwordRejection(v, uField.value, eField.value)) {
          setHint(pHint, pField, passwordRejection(v, uField.value, eField.value), false);
          pwBar.className = "pw-strength-bar s0";
          pwBar.style.width = "20%";
          valid.password = false;
        } else {
          const labels = ["Weak", "Weak", "Fair", "Good", "Strong"];
          setHint(pHint, pField, labels[score], true);
          pHint.classList.add("strength-label");
          valid.password = true;
        }
        updateSubmit();
      };

      const updateSubmit = () => {
        const filled = valid.username && valid.email && valid.password;
        submitBtn.disabled = !(filled && termsBox.checked);
        // a greyed-out button with no reason is a dead end: say what is left to do
        const msg = $("#auth-msg");
        msg.className = "form-msg";
        msg.textContent = !filled ? "Fill in the fields and tick the box to create your account."
          : !termsBox.checked ? "Tick the box above to create your account." : "";
      };

      uField.addEventListener("input", () => { checkUsername(); if (pField.value) checkPassword(); });
      eField.addEventListener("input", () => { checkEmail(); if (pField.value) checkPassword(); });
      pField.addEventListener("input", checkPassword);
      termsBox.addEventListener("change", updateSubmit);

      onSubmit($("#auth-form"), async () => {
        if (submitBtn.disabled) return;
        const msg = $("#auth-msg");
        msg.className = "form-msg"; msg.textContent = "";
        submitBtn.classList.add("loading");
        submitBtn.disabled = true;
        try {
          const user = await api("/api/auth/signup", {
            method: "POST", headers: { "Content-Type": "application/json" },
            body: JSON.stringify({
              username: uField.value.trim(), email: eField.value.trim(), password: pField.value,
              source: signupSource() || undefined,
            }),
          });
          submitBtn.classList.remove("loading");
          await onSuccess(user);
          showToast(user.verification_email === "sent"
            ? "Welcome to Lineup Lab — check your email to verify your account. If it's not in your inbox, look in spam or junk."
            : "Welcome to Lineup Lab! We couldn't send your verification email just now — you can resend it from your account settings.",
            user.verification_email === "sent" ? "success" : "error");
        } catch (e) {
          submitBtn.classList.remove("loading");
          submitBtn.disabled = false;
          msg.className = "form-msg error"; msg.textContent = e.message;
          // shake whichever wrapper actually has that class defined (the
          // modal does; the full-screen gate doesn't need it, and a
          // missing target here would just no-op harmlessly)
          const shakeTarget = container.querySelector(".modal") || container;
          shakeTarget.classList.remove("shake"); void shakeTarget.offsetWidth; shakeTarget.classList.add("shake");
        }
      });
    }
  };

  const renderForgotForm = () => {
    const area = $("#auth-form-area");
    const typed = ($("#auth-identifier") || {}).value || "";
    area.innerHTML = `<form class="form-grid" id="forgot-form" novalidate>
      <div class="hint" style="margin:0 0 4px">Enter your account email — if it matches an account, a reset link is sent to it. The email may land in your spam or junk folder.</div>
      <input type="email" id="forgot-email" name="email" aria-label="Email" placeholder="Email" autocomplete="email">
      <button type="submit" class="primary-btn" id="forgot-submit">Send Reset Link</button>
      <button class="link-btn" id="forgot-back" type="button">Back to sign in</button>
      <div class="form-msg" id="auth-msg" role="alert"></div>
    </form>`;
    $("#forgot-email").value = typed.includes("@") ? typed : "";
    onSubmit($("#forgot-form"), async () => {
      const msg = $("#auth-msg");
      msg.className = "form-msg"; msg.textContent = "";
      if (!$("#forgot-email").value.trim()) { msg.className = "form-msg error"; msg.textContent = "Enter your account email."; return; }
      try {
        const res = await api("/api/auth/forgot-password", {
          method: "POST", headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ email: $("#forgot-email").value.trim() }),
        });
        msg.className = "form-msg success"; msg.textContent = res.message;
      } catch (e) { msg.className = "form-msg error"; msg.textContent = e.message; }
    });
    $("#forgot-back").addEventListener("click", () => renderForm("login"));
  };

  renderForm(mode);

  container.querySelectorAll(".auth-tab-btn").forEach((b) => b.addEventListener("click", () => {
    container.querySelectorAll(".auth-tab-btn").forEach((x) => x.classList.remove("active"));
    b.classList.add("active");
    renderForm(b.dataset.mode);
  }));
}

function openAuthModal(mode) {
  const root = $("#auth-modal-root");
  root.innerHTML = `<div class="modal-backdrop auth-modal"><div class="modal auth-modal-shell">
    <button class="modal-close auth-modal-close" aria-label="Close">✕</button>
    <div class="auth-visual-panel">${authVisualPanelHtml(AUTH_HEADLINE, AUTH_SUBCOPY)}</div>
    <div class="auth-form-panel">
      <div class="modal-header"><h2>Account</h2></div>
      ${authPanelHtml(mode)}
    </div>
  </div></div>`;
  syncModalScrollLock();
  wireAuthPanel(root, mode, onAuthSuccess);
  root.querySelector(".modal-close").addEventListener("click", closeAuthModal);
  root.querySelector(".modal-backdrop").addEventListener("click", (e) => {
    if (e.target.classList.contains("modal-backdrop")) closeAuthModal();
  });
}

function openResetPasswordModal(token) {
  const root = $("#auth-modal-root");
  root.innerHTML = `<div class="modal-backdrop auth-modal"><div class="modal">
    <div class="modal-header"><h2>Reset your password</h2><button class="modal-close" aria-label="Close">✕</button></div>
    <form class="form-grid" id="reset-form" novalidate>
      ${passwordFieldHtml("reset-new-password", "New password", "New password (8+ characters)", "new-password")}
      <button type="submit" class="primary-btn" id="reset-submit">Set new password</button>
      <div class="form-msg" id="reset-msg" role="alert"></div>
      <button type="button" class="link-btn" id="reset-new-link" hidden>Send me a new link</button>
    </form>
  </div></div>`;
  syncModalScrollLock();
  onSubmit($("#reset-form"), async () => {
    const msg = $("#reset-msg");
    msg.className = "form-msg"; msg.textContent = "";
    try {
      const user = await api("/api/auth/reset-password", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ token, new_password: $("#reset-new-password").value }),
      });
      await onAuthSuccess(user);
      showToast("Password updated — you're signed in.", "success");
    } catch (e) {
      msg.className = "form-msg error"; msg.textContent = e.message;
      // an old or used link can't be fixed by retyping: offer the way forward
      if (/invalid or has expired/i.test(e.message || "")) $("#reset-new-link").hidden = false;
    }
  });
  $("#reset-new-link").addEventListener("click", () => {
    closeAuthModal();
    openAuthModal("login");
    const f = $("#auth-forgot");
    if (f) f.click();
  });
  root.querySelector(".modal-close").addEventListener("click", closeAuthModal);
  root.querySelector(".modal-backdrop").addEventListener("click", (e) => {
    if (e.target.classList.contains("modal-backdrop")) closeAuthModal();
  });
}

async function onAuthSuccess(user) {
  state.user = user;
  closeAuthModal();
  renderAccountButton();
  await loadSettingsIntoState();
  if (window.LiveFx) LiveFx.startBackground();
  if (state.tab === "settings") renderSettingsTab();
  if (state.tab === "myteam") loadMyTeam();
  if (state.tab === "news") loadNews();
}

async function loadSettingsIntoState() {
  if (!state.user) { state.settings = null; state.teams = []; state.leagueScoringDict = null; refreshScoringLeagueOption(); return; }
  try {
    state.settings = await api("/api/settings");
    ThemePicker.syncFromAccount(state.settings.theme);     // a new device picks up the account's team; a device with one keeps it
    const teamsRes = await api("/api/teams");
    state.teams = teamsRes.teams;
    const active = activeTeam();
    if (active) {
      state.leagueScoringDict = await fetchLeagueScoring(active);
    } else {
      state.leagueScoringDict = null;
    }
  } catch (e) { state.settings = null; state.teams = []; }
  refreshScoringLeagueOption();
  renderSidebarTeams();
}

// -------------------------------------------------------------- settings ----
function renderVerifyStatus() {
  const statusEl = $("#set-verify-status");
  const btn = $("#set-verify-resend");
  const msg = $("#verify-msg");
  msg.textContent = "";

  if (state.user.email_verified) {
    statusEl.innerHTML = `<span style="color:var(--accent)">✓ Email verified</span>`;
    btn.style.display = "none";
    return;
  }

  statusEl.innerHTML = `<span style="color:var(--avg)">Not verified</span>`;
  if (state.meta && state.meta.mail_configured) {
    btn.style.display = "";
    btn.onclick = async () => {
      btn.disabled = true; btn.textContent = "Sending…";
      try {
        await api("/api/auth/resend-verification", { method: "POST" });
        msg.className = "form-msg success"; msg.textContent = "Verification email sent — check your inbox, and your spam or junk folder if it's not there.";
      } catch (e) {
        msg.className = "form-msg error"; msg.textContent = e.message;
      } finally {
        btn.disabled = false; btn.textContent = "Resend Email";
      }
    };
  } else {
    btn.style.display = "none";
    msg.textContent = "Email sending isn't configured on this server yet (see .env.example).";
  }
}

// ---------------------------------------------------------------- toast ----
function showToast(text, kind) {
  const root = $("#toast-root");
  const t = el("div", `toast ${kind}`);
  t.innerHTML = `<span>${esc(text)}</span><button type="button" aria-label="Dismiss">✕</button>`;

  const AUTO_DISMISS_MS = 5000;
  let timer;
  const dismiss = () => {
    t.classList.add("leaving");
    // Don't gate actual removal on animationend firing — a near-zero
    // animation duration (prefers-reduced-motion, or some automated/headless
    // environments) can skip the event entirely, which would otherwise
    // leave the toast stuck in the DOM forever. The CSS transition still
    // plays for anyone with motion enabled; this timeout is just the
    // guaranteed backstop.
    setTimeout(() => t.remove(), 220);
  };
  const arm = () => { timer = setTimeout(dismiss, AUTO_DISMISS_MS); };
  const disarm = () => clearTimeout(timer);

  t.querySelector("button").addEventListener("click", () => { disarm(); dismiss(); });
  t.addEventListener("mouseenter", disarm);
  t.addEventListener("mouseleave", arm);
  arm();

  root.appendChild(t);
}

function handleUrlRedirects() {
  const params = new URLSearchParams(window.location.search);
  if (params.has("verified")) {
    const ok = params.get("verified") === "1";
    showToast(ok ? "Email verified — you're all set." : "That verification link is invalid or expired.", ok ? "success" : "error");
    params.delete("verified");
    params.set("auth", "login");     // keeps a signed-out visitor on the sign-in screen, where the message shows
    window.history.replaceState({}, "", window.location.pathname + (params.toString() ? `?${params}` : ""));
  }
  if (params.has("reset_token")) {
    const token = params.get("reset_token");
    params.delete("reset_token");
    window.history.replaceState({}, "", window.location.pathname + (params.toString() ? `?${params}` : ""));
    openResetPasswordModal(token);
  }
  if (params.has("oauth")) {
    showToast("Signed in.", "success");
    params.delete("oauth");
    window.history.replaceState({}, "", window.location.pathname + (params.toString() ? `?${params}` : ""));
  }
  if (params.has("oauth_error")) {
    showToast("Sign-in didn't go through — try again.", "error");
    params.delete("oauth_error");
    params.set("auth", "login");
    window.history.replaceState({}, "", window.location.pathname + (params.toString() ? `?${params}` : ""));
  }
}

function renderSettingsTab() {
  ThemePicker.render($("#team-picker"));
  const out = $("#settings-logged-out");
  const inArea = $("#settings-logged-in");
  if (!state.user) {
    out.style.display = ""; inArea.style.display = "none";
    $("#settings-signin-btn").onclick = () => openAuthModal("signup");
    return;
  }
  out.style.display = "none"; inArea.style.display = "";

  $("#set-username").textContent = state.user.username;
  $("#set-email").textContent = state.user.email;
  renderVerifyStatus();

  $("#settings-signout").onclick = doSignOut;
  $("#settings-open-draft").onclick = () => switchTab("draft");

  $("#cp-submit").onclick = async () => {
    const msg = $("#cp-msg");
    msg.className = "form-msg"; msg.textContent = "";
    try {
      await api("/api/auth/change-password", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ current_password: $("#cp-current").value, new_password: $("#cp-new").value }),
      });
      msg.className = "form-msg success"; msg.textContent = "Password updated.";
      $("#cp-current").value = ""; $("#cp-new").value = "";
    } catch (e) { msg.className = "form-msg error"; msg.textContent = e.message; }
  };

  // OAuth-only accounts have no password; the server only asks for one when it exists.
  $("#del-password").style.display = state.user.has_password === false ? "none" : "";
  $("#del-submit").onclick = async () => {
    const msg = $("#del-msg");
    msg.className = "form-msg"; msg.textContent = "";
    // two taps, in the page (no confirm(): the iOS web view can't be relied on to show it)
    const btn = $("#del-submit");
    if (!btn.classList.contains("armed")) {
      if ($("#del-confirm").value.trim() !== "DELETE") {
        msg.className = "form-msg error"; msg.textContent = "Type DELETE (all capitals) in the box above first.";
        return;
      }
      btn.classList.add("armed");
      btn.textContent = "Tap again to permanently delete";
      msg.className = "form-msg error";
      msg.textContent = "This deletes your account and everything saved to it. It can't be undone.";
      clearTimeout(btn._armTimer);
      btn._armTimer = setTimeout(() => {
        btn.classList.remove("armed"); btn.textContent = "Delete My Account"; msg.textContent = "";
      }, 8000);
      return;
    }
    clearTimeout(btn._armTimer);
    btn.classList.remove("armed"); btn.textContent = "Delete My Account";
    try {
      await api("/api/auth/delete-account", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ password: $("#del-password").value, confirm: $("#del-confirm").value }),
      });
      $("#del-password").value = ""; $("#del-confirm").value = "";
      await doSignOut();
      showToast("Your account has been deleted.", "success");
    } catch (e) { msg.className = "form-msg error"; msg.textContent = e.message; }
  };

  renderTeamsList();

  $("#set-espn-swid").value = "";
  $("#set-espn-s2").value = "";
  $("#set-espn-swid").placeholder = state.settings.espn_swid_set ? "•••••••• (already set — leave blank to keep)" : "SWID cookie (private leagues only)";
  $("#set-espn-s2").placeholder = state.settings.espn_s2_set ? "•••••••• (already set — leave blank to keep)" : "espn_s2 cookie (private leagues only)";
  $("#set-espn-save").onclick = async () => {
    const updates = {};
    if ($("#set-espn-swid").value) updates.espn_swid = $("#set-espn-swid").value;
    if ($("#set-espn-s2").value) updates.espn_s2 = $("#set-espn-s2").value;
    state.settings = await api("/api/settings", {
      method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(updates),
    });
    $("#set-espn-swid").value = ""; $("#set-espn-s2").value = "";
    $("#set-espn-swid").placeholder = state.settings.espn_swid_set ? "•••••••• (already set — leave blank to keep)" : "SWID cookie (private leagues only)";
    $("#set-espn-s2").placeholder = state.settings.espn_s2_set ? "•••••••• (already set — leave blank to keep)" : "espn_s2 cookie (private leagues only)";
  };

  renderScoringPills();

  $("#settings-season-info").textContent = state.meta ? `Currently serving ${state.meta.season} season data (auto-upgrades the moment a newer season is published).` : "";
  $("#settings-refresh").onclick = async () => {
    const msg = $("#refresh-msg");
    msg.textContent = "Refreshing…";
    try {
      await api("/api/refresh", { method: "POST" });
      msg.className = "form-msg success"; msg.textContent = "Data refreshed.";
      loadBoard();
    } catch (e) { msg.className = "form-msg error"; msg.textContent = e.message; }
  };
}

// ---- multi-team switcher: list connected teams as cards, plus a
// "connect another league" flow that accepts a pasted URL or bare ID ----
function renderTeamsList() {
  const list = $("#set-teams-list");
  if (!state.teams.length) {
    list.innerHTML = `<div class="hint">No leagues connected yet.</div>`;
  } else {
    list.innerHTML = state.teams.map((t) => `
      <div class="team-card${t.active ? " active" : ""}" data-team-id="${esc(t.id)}">
        ${t.avatar_url ? `<img src="${proxyImg(t.avatar_url)}" data-fb-hide="1" alt="">` : `<div class="team-card-noavatar">🏈</div>`}
        <div class="team-card-info">
          <div class="team-card-name">${esc(t.team_name)}</div>
          <div class="team-card-league">${esc(t.league_name || t.league_id)}</div>
        </div>
        ${t.active ? `<span class="tag soft">ACTIVE</span>` : `<button class="pill" data-activate="${esc(t.id)}">Switch</button>`}
        <button class="chip-x" data-remove="${esc(t.id)}" title="Remove" aria-label="Remove ${esc(t.team_name)}">✕</button>
      </div>`).join("");

    list.querySelectorAll("button[data-activate]").forEach((b) => b.addEventListener("click", async () => {
      b.disabled = true;
      try {
        const res = await api(`/api/teams/${b.dataset.activate}/activate`, { method: "POST" });
        await syncTeams(res.teams);
      } catch (e) { b.disabled = false; showToast(e.message, "error"); return; }
      reloadTeamTab();
      const active = activeTeam();
      showToast(`Switched to "${active ? active.team_name : ""}".`, "success");
    }));
    list.querySelectorAll("button[data-remove]").forEach((b) => b.addEventListener("click", async () => {
      const team = state.teams.find((t) => String(t.id) === b.dataset.remove);
      const name = team ? team.team_name : "this team";
      // two taps, in the page: the iOS app's web view shows no confirm() dialog (it just answers "no")
      if (!b.classList.contains("arm")) {
        b.classList.add("arm");
        b.textContent = "Remove?";
        b.setAttribute("aria-label", `Tap again to remove ${name}. Your league is not changed.`);
        setTimeout(() => { b.classList.remove("arm"); b.textContent = "✕"; b.setAttribute("aria-label", `Remove ${name}`); }, 4000);
        return;
      }
      b.disabled = true;
      try {
        const res = await api(`/api/teams/${b.dataset.remove}`, { method: "DELETE" });
        await syncTeams(res.teams);
      } catch (e) { b.disabled = false; showToast(e.message, "error"); return; }
      reloadTeamTab();
      showToast(`Removed "${name}".`, "success");
    }));
  }

  const connectArea = $("#set-connect-results");
  connectArea.innerHTML = "";
  $("#set-connect-input").value = "";

  let connectPlatform = "sleeper";
  $("#set-connect-platform").querySelectorAll(".pill").forEach((p) => {
    p.classList.toggle("active", p.dataset.platform === connectPlatform);
    p.onclick = () => {
      connectPlatform = p.dataset.platform;
      $("#set-connect-platform").querySelectorAll(".pill").forEach((x) => x.classList.toggle("active", x === p));
      $("#set-connect-input").placeholder = connectPlaceholder(connectPlatform);
      $("#set-espn-disclaimer").style.display = connectPlatform === "espn" ? "" : "none";
      $("#set-espn-public-note").style.display = connectPlatform === "espn" ? "" : "none";
      connectArea.innerHTML = "";
    };
  });

  $("#set-connect-form").onsubmit = async (e) => {
    e.preventDefault();
    const raw = $("#set-connect-input").value.trim();
    if (!raw) { $("#set-connect-input").focus(); return; }
    const btn = $("#set-connect-btn");
    btn.disabled = true; btn.textContent = "Loading…";
    await lookupLeague({
      raw, platform: connectPlatform, results: connectArea,
      onConnected: async (team, teams) => {
        await syncTeams(teams);
        reloadTeamTab();
        showToast(`Connected "${team.team_name}".`, "success");
      },
    });
    btn.disabled = false; btn.textContent = "Connect";
  };
}

function renderScoringPills() {
  const group = $("#set-scoring-pills");
  const options = [["", "PPR"], ["half_ppr", "Half PPR"], ["standard", "Standard"], ["te_premium", "TE Premium"]];
  if (activeTeam()) options.push(["league", "My League"]);
  group.innerHTML = "";
  options.forEach(([val, label]) => {
    const b = el("button", "pill" + (state.scoring === val ? " active" : ""), esc(label));
    b.addEventListener("click", async () => {
      state.scoring = val;
      saveScoring();
      group.querySelectorAll(".pill").forEach((p) => p.classList.remove("active"));
      b.classList.add("active");
      $("#scoring-select").value = val;
      if (val !== "league") {
        await api("/api/settings", {
          method: "POST", headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ scoring_preset: val }),
        });
      }
      loadBoard();
    });
    group.appendChild(b);
  });
}

// --------------------------------------------------------------- init -----
function initSearch() {
  let debounce;
  $("#search").addEventListener("input", (e) => {
    clearTimeout(debounce);
    debounce = setTimeout(() => {
      state.search = e.target.value;
      loadBoard();
    }, 150);
  });
}

// This week's slate and every team's bye, so any row can say BYE (statusFlagsHtml). Refreshed hourly; a failure just
// means no team-level BYE tags until the next try (rows the server already flagged still show).
async function loadSlate() {
  try {
    const d = await api("/api/slate");
    state.slateWeek = d.week;
    state.byeTeams = d.byes || {};
    if (window.ThemeFX) ThemeFX.setSlate({ week: d.week, byes: state.byeTeams });
  } catch (e) { /* keep whatever we had */ }
}
setInterval(loadSlate, 60 * 60 * 1000);

async function initMeta() {
  loadSlate();
  const meta = await api("/api/meta");
  state.meta = meta;
  // The "which season is stats data actually from" explanation (it's the
  // most recent one with games actually played, which can lag a newer
  // live league season) used to show as a sidebar badge — removed from
  // there, but the same real explanation is still surfaced in Settings
  // (see renderSettingsTab's #settings-season-info) for anyone who wants
  // to know exactly what's powering the numbers.
  const oppSelect = $("#opp-select");
  meta.teams.forEach((t) => {
    const opt = el("option");
    opt.value = t;
    opt.textContent = t;
    oppSelect.appendChild(opt);
  });
  oppSelect.addEventListener("change", () => {
    state.opp = oppSelect.value;
    loadBoard();
  });
}

// -------------------------------------------------------------- gate -----
// Sign-in is mandatory: nothing behind it renders until there's a real
// signed-in user. A signed-in user with no connected league gets one more
// full-screen step (skippable) before the app itself appears.
//
// Both functions below also clear .auth-pending (see index.html's
// #boot-veil / style.css) — real bug found in a redesign pass: main()
// awaits two sequential API calls (/api/meta, then /api/auth/me) before
// either of these ever runs, and #gate-root itself starts display:none,
// so there was a real window on every load where the full sidebar + tab
// shell sat there visible and clickable by default, for signed-in and
// signed-out visitors alike, before this function ever got a chance to
// decide which state should actually show.
function showGate() {
  document.documentElement.classList.remove("auth-pending");
  document.body.classList.remove("auth-pending");
  $("#gate-root").style.display = "flex";
  document.documentElement.classList.add("gate-locked");
  document.body.classList.add("gate-locked");
}
function hideGate() {
  document.documentElement.classList.remove("auth-pending");
  document.body.classList.remove("auth-pending");
  $("#gate-root").style.display = "none";
  document.documentElement.classList.remove("gate-locked");
  document.body.classList.remove("gate-locked");
}

function renderGateAuth(mode) {
  showGate();
  $("#gate-root").classList.remove("connect-mode");
  if (gateAuthPoints != null) $("#gate-points").innerHTML = gateAuthPoints;
  $("#gate-headline").textContent = AUTH_HEADLINE;
  $("#gate-subcopy").textContent = AUTH_SUBCOPY;
  const panel = $("#gate-panel");
  panel.innerHTML = `<div class="gate-form-wrap">
    ${IS_NATIVE_APP ? "" : `<a class="gate-home-link" href="/welcome">&larr; Home</a>`}
    <div class="gate-mobile-brand"><img src="/icons/icon-192.png" alt=""><span>Lineup Lab</span></div>
    <div class="modal-header"><h2 id="auth-title">Welcome back</h2></div>
    <p class="gate-next" id="auth-next" hidden>Next: connect your Sleeper or ESPN league.</p>
    ${authPanelHtml(mode)}
    <div class="gate-try"><p>Just looking? No account needed.</p>
      <a class="gate-play-link" href="/?sample=1">See a sample league<span>My Team, Start/Sit and Waivers with real players</span></a>
      <a class="gate-play-link" href="/play">Play today's Daily Drive<span>7 NFL trivia plays</span></a>
    </div>
  </div>`;
  wireAuthPanel(panel, mode, onGateAuthSuccess);
}

async function onGateAuthSuccess(user) {
  sessionExpiredShown = false;
  state.user = user;
  renderAccountButton();
  await loadSettingsIntoState();
  if (window.LiveFx) LiveFx.startBackground();
  await proceedPastGate();
}

// The single decision point: signed out -> auth step; signed in with no
// league -> connect step; signed in with a league -> reveal the app.
// Every gate success path (password login, signup, Google, connect a
// league, or skipping that step) funnels back through here.
async function proceedPastGate(firstConnect) {
  if (!state.user) {
    // A bare "/" visit from a signed-out person is the front door: show the landing page. Anything with a query
    // (?auth=login|signup from the landing page, ?verified=, ?oauth_error= and the like) goes straight to the gate.
    if (!window.location.search) { window.location.replace("/welcome"); return; }
    renderGateAuth(new URLSearchParams(window.location.search).get("auth") === "signup" ? "signup" : "login");
    return;
  }
  if (!state.teams.length) { renderGateConnectLeague(); return; }
  hideGate();
  initScoringSelect();
  switchTab(requestedTab());
  startTradeAlerts();
  if (firstConnect && state.tab === "myteam") showNextStepCard();
}

// One-time pointer shown on My Team right after the first league connect.
// It sits above #myteam-content so loadMyTeam's re-renders leave it alone.
const NEXT_STEP_KEY = "ll_next_step_seen";
function showNextStepCard() {
  try { if (localStorage.getItem(NEXT_STEP_KEY)) return; localStorage.setItem(NEXT_STEP_KEY, "1"); } catch (e) {}
  if ($("#next-step-card")) return;
  const card = el("div", "next-step-card", `<span>See who to start this week.</span>
    <button type="button" class="primary-btn" id="next-step-go">Review my lineup</button>
    <button type="button" class="next-step-x" id="next-step-x" aria-label="Dismiss">×</button>`);
  card.id = "next-step-card";
  $("#myteam-content").before(card);
  $("#next-step-go").addEventListener("click", () => { card.remove(); switchTab("startsit"); });
  $("#next-step-x").addEventListener("click", () => card.remove());
}

// The connect step's selling side. Every line has to be something the app really does.
const GATE_FEATURES = [
  ["Start/Sit for your roster", "Who to play, with the matchup and weather behind the call."],
  ["Waivers against your bench", "Pickups weighed against the players you already have, and who to drop."],
  ["Trade check", "See how an offer changes both starting lineups before you send it."],
  ["Live on game day", "Your players' points while the games are on."],
];
let gateAuthPoints = null;        // index.html's own list, kept so the sign-in step can have it back

const gateFeaturesHtml = () => GATE_FEATURES.map(([title, line]) => `<li><b>${title}</b><span>${line}</span></li>`).join("");
const gateDriveHtml = () => `<div class="cc-drive">
    <img src="/img/daily-drive-cover.webp" alt="" width="627" height="552">
    <div><em>Not ready yet?</em><b>Play today's Daily Drive</b><span>7 NFL trivia plays. No league needed.</span></div>
    <a class="cc-drive-go" href="/play">Play</a>
  </div>`;

function renderGateConnectLeague(opts = {}) {
  showGate();
  $("#gate-root").classList.add("connect-mode");
  $("#gate-headline").innerHTML = `Connect your league. <span>Get this week's answers.</span>`;
  $("#gate-subcopy").textContent = "We only read your league. Nothing in Sleeper or ESPN gets posted or changed.";
  const points = $("#gate-points");
  if (gateAuthPoints == null) gateAuthPoints = points.innerHTML;
  points.innerHTML = gateFeaturesHtml() + `<li class="cc-drive-item">${gateDriveHtml()}</li>`;
  const panel = $("#gate-panel");
  panel.innerHTML = `<div class="gate-form-wrap">
    <div class="gate-mobile-brand"><img src="/icons/icon-192.png" alt=""><span>Lineup Lab</span></div>
    <div class="modal-header"><h2>Where's your league?</h2></div>
    <p class="cc-sub">Pick your app and we'll find it.<span class="cc-phone-only"> We only read your league.</span></p>
    <div class="pill-group cc-tabs" id="gate-connect-platform" role="group" aria-label="League platform">
      <button type="button" class="pill active" data-platform="sleeper" aria-pressed="true">Sleeper</button>
      <button type="button" class="pill" data-platform="espn" aria-pressed="false">ESPN <span class="soon-badge">beta</span></button>
      <button type="button" class="pill" disabled>Yahoo <span class="soon-badge">soon</span></button>
    </div>
    <label class="cc-label" id="cc-sleeper-label" for="gate-connect-input">Your Sleeper username</label>
    <ol class="cc-steps" id="cc-espn-steps" hidden>
      <li><b>Open your league</b><a class="cc-open" href="https://fantasy.espn.com/football/" target="_blank" rel="noopener">Open ESPN Fantasy &#8599;</a></li>
      <li><b>Make sure it's public</b><span>Commissioner only: <em>League → Settings → Basic Settings</em>, tick <em>“Make League Viewable to Public”</em>. Not the commissioner? Send them this step.</span></li>
      <li><b>Copy your league's link and paste it here</b><span>It looks like <code>fantasy.espn.com/football/league?leagueId=1234567</code>. The number alone works too.</span></li>
    </ol>
    <form class="form-grid cc-form" id="gate-connect-form" novalidate>
      <input type="text" id="gate-connect-input" aria-label="Sleeper username, or Sleeper or ESPN league URL or ID" placeholder="Sleeper username or league URL" autocomplete="off" autocapitalize="none" autocorrect="off" spellcheck="false" enterkeyhint="go">
      <button type="submit" class="primary-btn" id="gate-connect-btn">Find my leagues</button>
    </form>
    <p class="cc-hint" id="cc-sleeper-hint">It's the username on your Sleeper profile. A league link works too. <a class="cc-open" href="https://sleeper.com/" target="_blank" rel="noopener">Open Sleeper &#8599;</a></p>
    <div id="cc-espn-extra" hidden>
      <p class="cc-hint">Private league? <button type="button" class="link-btn" id="gate-espn-private">Set it up in Settings</button></p>
      <p class="cc-hint">This isn't an official ESPN integration, and it may stop working if ESPN changes something on their end.</p>
    </div>
    <div id="gate-connect-results"></div>
    <div class="cc-out"><a class="link-btn" href="/?sample=1">See a sample league</a>
      <button class="link-btn" id="gate-skip-league" type="button">Skip for now</button></div>
    <div class="cc-phone-only">${gateDriveHtml()}<ul class="cc-features">${gateFeaturesHtml()}</ul></div>
  </div>`;

  const resultsArea = $("#gate-connect-results");
  // Same Sleeper/ESPN choice as Settings; the lookup and the add both carry it.
  let connectPlatform = "sleeper";
  const submitLabel = () => (connectPlatform === "espn" ? "Connect" : "Find my leagues");
  const tabs = $("#gate-connect-platform").querySelectorAll(".pill[data-platform]");
  tabs.forEach((p) => {
    p.addEventListener("click", () => {
      connectPlatform = p.dataset.platform;
      tabs.forEach((x) => { x.classList.toggle("active", x === p); x.setAttribute("aria-pressed", String(x === p)); });
      const espn = connectPlatform === "espn";
      $("#gate-connect-input").value = "";               // a Sleeper username means nothing in ESPN's box, and back
      $("#gate-connect-input").placeholder = connectPlaceholder(connectPlatform);
      $("#gate-connect-btn").textContent = submitLabel();
      $("#cc-espn-steps").hidden = $("#cc-espn-extra").hidden = !espn;
      $("#cc-sleeper-label").hidden = $("#cc-sleeper-hint").hidden = espn;
      resultsArea.innerHTML = "";
    });
  });
  const leaveGateFor = (fn) => { hideGate(); initScoringSelect(); fn(); };
  $("#gate-espn-private").addEventListener("click", () => leaveGateFor(goToSettingsConnect));
  $("#gate-connect-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const raw = $("#gate-connect-input").value.trim();
    if (!raw) { $("#gate-connect-input").focus(); return; }
    const btn = $("#gate-connect-btn");
    btn.disabled = true; btn.textContent = "Loading…";
    await lookupLeague({
      raw, platform: connectPlatform, results: resultsArea,
      onConnected: async (team, teams) => {
        await syncTeams(teams);
        showToast(`Connected "${team.team_name}".`, "success");
        await proceedPastGate(true);
      },
    });
    btn.disabled = false; btn.textContent = submitLabel();
  });
  // Skip goes back to the tab the person came from (a gate card), else the usual first tab.
  $("#gate-skip-league").addEventListener("click", () => leaveGateFor(() => switchTab(opts.back || DEFAULT_TAB)));
  // Typing is the one thing to do here. Not on a phone's first visit, where the keyboard would cover the pitch.
  if (opts.focus || window.matchMedia("(hover: hover) and (pointer: fine)").matches) {
    $("#gate-connect-input").focus({ preventScroll: true });
  }
}

async function main() {
  // A password-reset link lands here already carrying its own modal (via
  // handleUrlRedirects below) — don't stack the mandatory gate on top of
  // that flow, whatever the current sign-in state happens to be.
  const cameViaResetLink = new URLSearchParams(window.location.search).has("reset_token");

  // Safety net for the new .auth-pending boot veil (see index.html/
  // style.css): every REAL path below reaches showGate()/hideGate(),
  // which clear it immediately once the actual sign-in state is known —
  // but if anything in between throws (a real network failure on
  // initMeta(), say), this `finally` guarantees the veil still comes down
  // instead of leaving the page stuck on "Loading Lineup Lab…" forever
  // with no way out. Worse-looking (whatever was underneath, un-gated)
  // beats a permanently frozen spinner.
  // A cold Render instance can take most of a minute to answer /api/meta,
  // so after 8s the veil says why it is still up.
  const slowBoot = setTimeout(() => {
    const msg = $("#boot-veil span");
    if (msg && document.body.classList.contains("auth-pending")) msg.textContent = "Waking the server — this can take up to a minute.";
  }, 8000);
  try {
    handleUrlRedirects();
    initSidebar();
    initTabs();
    initPosPills();
    initWaiverControls();
    initSearch();
    initStartSit();
    initTrade();
    initTradeFinder();
    initCompareTray();
    initNews();
    initLiveScores();
    await initMeta();

    if (sampleMode()) {               // no account, no saved settings: straight into the sample screens
      state.user = SampleLeague.user(); state.teams = SampleLeague.teams(); state.scoring = "";
      renderSidebarTeams();
      hideGate();
      switchTab(requestedTab());
      return;
    }

    try {
      state.user = await api("/api/auth/me");
    } catch (e) {
      if (e.status !== 401) throw e;   // no signal or a server hiccup is not "signed out": show the retry card, not the login form
      state.user = null;
    }
    renderAccountButton();
    await loadSettingsIntoState();
    if (window.LiveFx && state.user) LiveFx.startBackground();

    if (cameViaResetLink) {
      // Same reasoning as showGate()/hideGate() — this branch is real
      // "reveal the app" too, just without the gate on top of it.
      document.documentElement.classList.remove("auth-pending");
      document.body.classList.remove("auth-pending");
      initScoringSelect();
      switchTab(DEFAULT_TAB);
      return;
    }
    await proceedPastGate();
  } catch (e) {
    // Only when nothing was revealed yet (e.g. /api/meta failed): a friendly
    // full-screen card instead of a blank shell.
    console.error(e);
    if (document.body.classList.contains("auth-pending")) showBootFailure();
  } finally {
    clearTimeout(slowBoot);
    document.documentElement.classList.remove("auth-pending");
    document.body.classList.remove("auth-pending");
  }
}

function showBootFailure() {
  const card = el("div", "boot-fail", `<div class="boot-fail-box" role="alert">
    <h2>Couldn't start Lineup Lab</h2>
    <p>The server didn't answer. Check your connection, then reload.</p>
    <button type="button" class="primary-btn" id="boot-fail-reload">Reload</button>
  </div>`);
  document.body.appendChild(card);
  $("#boot-fail-reload").addEventListener("click", () => window.location.reload());
}

main();

if ("serviceWorker" in navigator) {
  window.addEventListener("load", () => {
    navigator.serviceWorker.register("/sw.js").catch(() => {});
  });
}

// ---------------------------------------------------------- count-up ----
// Headline numbers (My Team's projected total, a Start/Sit card's proj)
// animate up from 0 the moment they land in the DOM, instead of just
// appearing — self-contained, so it works regardless of which function
// rendered the element and needs no changes to those render functions.
const COUNTUP_SELECTOR = ".mt-total, .ss-proj-num, .trade-verdict .big";

function animateCountUp(el) {
  if (el.dataset.counted) return;
  // Only the element's own leading text node gets touched — a sibling
  // label element (e.g. .ss-proj-num's "proj pts" <span>) has to survive
  // untouched. Reading/writing el.textContent here (the original
  // approach) flattens the whole element, silently deleting any child
  // element and its spacing along with it — found for real on the
  // Start/Sit cards ("19.4proj pts", no gap) once actually rendered
  // in-browser, not caught by testing the HTML string in isolation.
  const textNode = Array.prototype.find.call(el.childNodes, (n) => n.nodeType === 3 && n.textContent.trim());
  if (!textNode) return;
  const raw = textNode.textContent;
  const match = raw.match(/-?[\d,]+\.?\d*/);
  if (!match) return;
  const target = parseFloat(match[0].replace(/,/g, ""));
  if (!isFinite(target)) return;
  el.dataset.counted = "1";
  const decimals = (match[0].split(".")[1] || "").length;
  const prefix = raw.slice(0, match.index);
  const suffix = raw.slice(match.index + match[0].length);
  const dur = 650;
  const start = performance.now();
  (function frame(now) {
    const t = Math.min(1, (now - start) / dur);
    const eased = 1 - Math.pow(1 - t, 3);
    textNode.textContent = prefix + (target * eased).toFixed(decimals) + suffix;
    if (t < 1) requestAnimationFrame(frame);
  })(start);
}

if (!window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
  new MutationObserver((muts) => {
    for (const m of muts) {
      for (const node of m.addedNodes) {
        if (node.nodeType !== 1) continue;
        if (node.matches?.(COUNTUP_SELECTOR)) animateCountUp(node);
        node.querySelectorAll?.(COUNTUP_SELECTOR).forEach(animateCountUp);
      }
    }
  }).observe(document.getElementById("app"), { childList: true, subtree: true });
}


// ---- The Daily Drive link (first in the sidebar): a soft halo until today's drive is played (owner 2026-11-17).
// Played = this browser finished today's game (the /play page saves dd.played.<date>), or the signed-in account has a
// saved score for today (so a game finished on a phone counts here too). The Drive's day rolls over at midnight ET.
function ddTodayEt() {
  try { return new Intl.DateTimeFormat("en-CA", { timeZone: "America/New_York", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date()); }
  catch (e) { return new Date(Date.now() - 5 * 3600 * 1000).toISOString().slice(0, 10); }
}
function ddPlayedHere(day) { try { return !!window.localStorage.getItem("dd.played." + day); } catch (e) { return false; } }
function markDailyDrive() {
  const link = document.getElementById("nav-play");
  if (!link) return;
  const day = ddTodayEt();
  const set = (played) => {
    link.classList.toggle("fresh", !played);
    link.setAttribute("aria-label", played ? "The Daily Drive (played today)" : "The Daily Drive: today's game is ready");
  };
  if (ddPlayedHere(day)) { set(true); return; }
  set(false);
  fetch("/api/play/me", { credentials: "same-origin" })
    .then((r) => (r.ok ? r.json() : null))
    .then((me) => { if (me && me.history && me.history.some((g) => g.date === day)) set(true); })
    .catch(() => {});
}
markDailyDrive();
document.addEventListener("visibilitychange", () => { if (!document.hidden) markDailyDrive(); });
window.addEventListener("pageshow", markDailyDrive);
