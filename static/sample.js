// The sample league: the real My Team, Start/Sit and Waivers screens on a made-up league, with no account.
// Open it with /?sample=1 (add &tab=startsit or &tab=waivers). It runs the same code as a connected league: app.js asks
// route() where each request should go, and only the three league answers are swapped for their /api/sample twins.
// Read-only by construction: any request this file does not list is refused here and never leaves the browser.
// Loaded before app.js.
(function (root) {
  "use strict";
  var TABS = ["myteam", "startsit", "waivers"];
  var CONNECT_URL = "/?auth=signup";                 // signed in already, this lands on the connect step instead
  var SOURCE_KEY = "ll_signup_src";

  function isSample(search) { return new URLSearchParams(search || "").get("sample") === "1"; }
  function tabFrom(search) {
    var t = new URLSearchParams(search || "").get("tab");
    return TABS.indexOf(t) >= 0 ? t : TABS[0];
  }

  // Where one api() call goes in sample mode: {path, opts} to fetch, {answer} already known, or {error} refused.
  var SWAPS = { "/api/myteam": 1, "/api/startsit/suggestions": 1, "/api/startsit/labs-choice": 1, "/api/waivers/engine": 1 };
  var OPEN = /^\/api\/(meta|slate|search|live-scores|player\/[^/?]+(\/(explain|ros|projection-compare|news))?|team\/[^/?]+)$/;
  function route(path, opts) {
    var bare = String(path).split("?")[0], method = ((opts && opts.method) || "GET").toUpperCase();
    if (method === "GET" && SWAPS[bare]) return { path: bare.replace("/api/", "/api/sample/"), opts: opts };
    if (method === "GET" && OPEN.test(bare)) return { path: path, opts: opts };
    if (method === "POST" && bare === "/api/startsit") {
      var ids = [];
      try { ids = JSON.parse(opts.body).player_ids || []; } catch (e) { /* the server answers "pick two players" */ }
      return { path: "/api/sample/startsit", opts: Object.assign({}, opts, { body: JSON.stringify({ player_ids: ids }) }) };
    }
    if (bare === "/api/startsit/track") return { answer: { logged: false } };
    if (bare === "/api/track-record") return { answer: { resolved: 0, pending: 0 } };
    return { error: "This is a sample league. Connect your league to use this." };
  }

  var S = {
    on: false, TABS: TABS, CONNECT_URL: CONNECT_URL,
    isSample: isSample, tabFrom: tabFrom, route: route,
    allows: function (tab) { return TABS.indexOf(tab) >= 0; },
  };
  root.SampleLeague = S;
  if (!root.document || !root.location || !isSample(root.location.search)) return;

  var doc = root.document;
  S.on = true;
  doc.documentElement.classList.add("sample-mode");

  // What app.js puts in `state` instead of asking who is signed in. Nothing here is an account.
  S.user = function () { return { id: "sample", username: "Sample", email_verified: true }; };
  S.teams = function () {
    return [{ id: "sample", platform: "sleeper", league_id: "sample", roster_id: 1, team_name: "Sample Team",
      league_name: "Sample League", active: true }];
  };

  function bar() {
    if (doc.getElementById("sample-bar")) return;
    var b = doc.createElement("div");
    b.id = "sample-bar";
    b.setAttribute("role", "region");
    b.setAttribute("aria-label", "Sample league");
    b.innerHTML = '<div class="smp-say"><b><i aria-hidden="true"></i>Sample league</b><span id="smp-line">Real players, made-up teams</span></div>' +
      '<a class="smp-go" href="' + CONNECT_URL + '">Connect your league</a>' +
      '<div class="smp-tabs" role="group" aria-label="Sample screens">' +
      [["myteam", "My Team"], ["startsit", "Start/Sit"], ["waivers", "Waivers"]].map(function (t) {
        return '<button type="button" data-smp="' + t[0] + '">' + t[1] + "</button>";
      }).join("") + "</div>";
    var app = doc.getElementById("app");
    app.insertBefore(b, app.firstChild);
    b.addEventListener("click", function (e) {
      var t = e.target.closest("[data-smp]");
      if (t && typeof switchTab === "function") switchTab(t.dataset.smp);
    });
    var side = doc.getElementById("sidebar-teams-list");
    if (side) {
      var more = doc.createElement("div");
      more.className = "smp-more";
      more.innerHTML = "<b>With your own league</b><p>Your roster, live scoring, trade checks and league matchups.</p>" +
        '<a class="smp-go" href="' + CONNECT_URL + '">Connect your league</a>';
      side.after(more);
    }
    // Someone who first arrived with no source and signs up from here is counted as "sample". First touch still wins.
    doc.addEventListener("click", function (e) {
      if (!e.target.closest || !e.target.closest(".smp-go")) return;
      try { if (!localStorage.getItem(SOURCE_KEY)) localStorage.setItem(SOURCE_KEY, "sample"); } catch (x) { /* storage off */ }
    });
  }

  // app.js calls this on every tab switch: keeps the address shareable and the bar's own buttons in step.
  S.shown = function (tab) {
    bar();
    doc.querySelectorAll("[data-smp]").forEach(function (b) {
      b.classList.toggle("on", b.dataset.smp === tab);
      b.setAttribute("aria-pressed", String(b.dataset.smp === tab));
    });
    try { root.history.replaceState(null, "", "/?sample=1&tab=" + tab); } catch (e) { /* cosmetic */ }
  };
  S.locked = function () {
    if (typeof showToast === "function") showToast("That's not part of the sample. Connect your league to use it.");
  };
  // After the last week there is nothing left to advise on: say whose results these are.
  S.loaded = function (data) {
    var line = doc.getElementById("smp-line");
    if (line && data && data.sample && data.sample.season_over) line.textContent = "The season is over. These are the final week's real results.";
  };
})(typeof window !== "undefined" ? window : globalThis);
if (typeof module !== "undefined" && module.exports) module.exports = globalThis.SampleLeague;
