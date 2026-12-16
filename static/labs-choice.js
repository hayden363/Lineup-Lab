// Start/Sit "The Lab's Choice": the lineup the lab would start (picked by win chance, server: engine/labs_choice.py), shown
// as a broadcast-style game-day board, plus the toughest start/sit calls in it with the latest data behind each.
// Pure helpers live on window.LabsChoice (tested under node); the DOM part only runs in the browser.
// Motion is CSS transform/opacity only, plays once per lineup when it scrolls into view, and is skipped entirely under
// prefers-reduced-motion (the final state is simply drawn).
(function () {
  "use strict";

  // ---------------------------------------------------------------- pure ----
  function num(v) { return v == null || v === "" || isNaN(Number(v)) ? null : Number(v); }
  function d1(v) { return num(v) == null ? "—" : Number(v).toFixed(1); }
  function pct(p) { return num(p) == null ? null : Math.max(0, Math.min(100, Math.round(Number(p) * 100))); }

  // The 10th-90th range on a shared scale: left edge, width and projection tick as percentages of the track.
  function rangeBar(p10, p90, proj, max) {
    var lo = num(p10), hi = num(p90), m = num(proj), top = num(max);
    if (lo == null || hi == null || !top || top <= 0) return null;
    var c = function (x) { return Math.max(0, Math.min(100, x / top * 100)); };
    return { left: +c(lo).toFixed(1), width: +Math.max(2, c(hi) - c(lo)).toFixed(1), mark: m == null ? null : +c(m).toFixed(1) };
  }

  // The widest p90 (or projection) in a lineup: every bar in it is drawn against the same scale.
  function scaleMax(rows) {
    return (rows || []).reduce(function (a, r) { return Math.max(a, num(r.p90) || 0, num(r.PROJ) || 0); }, 0) * 1.05;
  }

  function weatherText(w) {
    if (!w) return null;
    if (w.label === "Indoors") return "Indoors";
    var bits = [];
    if (num(w.temp) != null) bits.push(Math.round(w.temp) + "°F");
    if (num(w.wind) != null && w.wind >= 1) bits.push(Math.round(w.wind) + " mph wind");
    if (!bits.length) return null;
    var lab = String(w.label || "");
    return (lab && !/^(none|clear|calm)$/i.test(lab) ? lab + " · " : "") + bits.join(", ");
  }

  function statusText(r) {
    if (!r) return null;
    if (r.on_bye) return "Bye week";
    return r.injury && r.injury.status ? r.injury.status : null;
  }

  function matchupText(r) {
    if (!r || !r.opponent) return null;
    return (r.home === false ? "@ " : "vs ") + r.opponent + (r.matchup_tag ? " · " + r.matchup_tag : "");
  }

  // Which side of a stat row is better ("a", "b" or null) so the winner can be lit.
  function better(a, b, higher) {
    var x = num(a), y = num(b);
    if (x == null || y == null || x === y) return null;
    return (x > y) === (higher !== false) ? "a" : "b";
  }

  // Rows of the side-by-side card, only where at least one side has real data.
  function callRows(call) {
    var s = call.starter, a = call.alt, rows = [];
    function add(label, va, vb, win) { if (va != null || vb != null) rows.push({ label: label, a: va == null ? "—" : va, b: vb == null ? "—" : vb, win: win || null }); }
    add("Projection", d1(s.PROJ), d1(a.PROJ), better(s.PROJ, a.PROJ));
    if (num(s.p10) != null && num(s.p90) != null && num(a.p10) != null && num(a.p90) != null) {
      add("Range", Math.round(s.p10) + "–" + Math.round(s.p90), Math.round(a.p10) + "–" + Math.round(a.p90), better(s.p10 + s.p90, a.p10 + a.p90));
    }
    add("Matchup", matchupText(s), matchupText(a), null);
    add("Status", statusText(s) || (s.injury === null || s.injury === undefined ? "Healthy" : null), statusText(a) || "Healthy", null);
    add("Weather", weatherText(s.weather), weatherText(a.weather), null);
    add("Season avg", num(s.fpts_per_game) == null ? null : d1(s.fpts_per_game) + " ppg", num(a.fpts_per_game) == null ? null : d1(a.fpts_per_game) + " ppg", better(s.fpts_per_game, a.fpts_per_game));
    add("Expert rank", num(s.expert_rank) == null ? null : "#" + s.expert_rank, num(a.expert_rank) == null ? null : "#" + a.expert_rank, better(s.expert_rank, a.expert_rank, false));
    return rows;
  }

  function updatedText(res, now) {
    var t = num(res && res.generated_at);
    if (t == null) return null;
    var d = new Date(t * 1000);
    return isNaN(d) ? null : d.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
  }

  var LabsChoice = { rangeBar: rangeBar, scaleMax: scaleMax, weatherText: weatherText, statusText: statusText, matchupText: matchupText,
    better: better, callRows: callRows, pct: pct, updatedText: updatedText };
  if (typeof window !== "undefined") window.LabsChoice = LabsChoice;
  if (typeof module !== "undefined") module.exports = LabsChoice;
  if (typeof document === "undefined" || typeof window === "undefined" || !window.document.getElementById) return;

  // -------------------------------------------------------------- browser ----
  var $ = function (s) { return document.querySelector(s); };
  var lab = { res: null, loading: false, error: null, version: 0, intro: {}, previewed: false };

  function reduced() { return !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches); }

  function face(p) { return '<img class="lc-face" ' + headshotAttrs({ headshot_url: p.headshot_url, player_display_name: p.name || "" }) + ' alt="">'; }

  function countUp(el, to, ms, delay, fmt) {
    if (!el || to == null) return;
    var out = fmt || d1;
    if (reduced()) { el.textContent = out(to); return; }
    el.textContent = out(0);
    var t0 = performance.now() + (delay || 0);
    (function step(now) {
      var k = Math.max(0, Math.min(1, (now - t0) / ms)), e = 1 - Math.pow(1 - k, 3);
      el.textContent = out(to * e);
      if (k < 1) requestAnimationFrame(step);
    })(performance.now());
  }

  function chip(text, cls) { return text ? '<span class="lc-chip ' + (cls || "") + '">' + esc(text) + "</span>" : ""; }

  function rowHtml(r, i, max) {
    if (!r.player_id) return '<li class="lc-row empty" style="--i:' + i + '"><span class="lc-slot">' + esc(r.slot) + '</span><span class="lc-name muted">Nobody available for this slot</span></li>';
    var bar = rangeBar(r.p10, r.p90, r.PROJ, max);
    var st = statusText(r), wx = weatherText(r.weather), mu = matchupText(r);
    var warn = st && /out|ir|pup|sus|bye|doubt/i.test(st);
    return '<li class="lc-row" style="--i:' + i + '" data-pid="' + esc(r.player_id) + '">' +
      '<span class="lc-slot">' + esc(r.slot) + "</span>" + face(r) +
      '<div class="lc-name"><b>' + esc(r.name) + "</b><small>" + esc(r.position) + (r.team ? " · " + esc(r.team) : "") + "</small>" +
        '<div class="lc-chips">' + chip(mu, "") + chip(st, warn ? "warn" : "q") + chip(wx, "wx") + "</div></div>" +
      '<div class="lc-proj"><b class="lc-num" data-to="' + (num(r.PROJ) == null ? "" : r.PROJ) + '">' + d1(r.PROJ) + "</b><small>proj</small></div>" +
      (bar ? '<div class="lc-range" role="img" aria-label="Range ' + Math.round(r.p10) + " to " + Math.round(r.p90) + ' points"><i class="lc-range-fill" style="left:' + bar.left + "%;width:" + bar.width + '%"></i>' +
        (bar.mark == null ? "" : '<i class="lc-range-mark" style="left:' + bar.mark + '%"></i>') +
        '<span class="lc-range-lo">' + Math.round(r.p10) + '</span><span class="lc-range-hi">' + Math.round(r.p90) + "</span></div>" : "") +
      "</li>";
  }

  function wpCell(label, side, kind) {
    var w = pct(side.win_prob);
    return '<div class="lc-bugcol ' + kind + '"><span class="lc-bugk">' + label + "</span>" +
      '<div class="lc-bugstat"><b class="lc-num lc-total" data-to="' + (side.projected == null ? "" : side.projected) + '">' + d1(side.projected) + "</b><small>projected points</small></div>" +
      '<div class="lc-bugstat"><b class="lc-num lc-wp" data-to="' + (w == null ? "" : w) + '">' + (w == null ? "—" : w + "%") + "</b><small>win probability</small></div>" +
      (w == null ? "" : '<div class="lc-wpbar"><i style="--w:' + w + '"></i></div>') + "</div>";
  }

  function callHtml(c, i) {
    var s = c.starter, a = c.alt, rows = callRows(c);
    var conf = c.p_starter == null ? "" : '<div class="lc-conf"><span>Lab confidence · <b>' + esc(c.confidence || "") + "</b></span>" +
      '<div class="lc-confbar"><i style="--w:' + pct(c.p_starter) + '"></i></div><small>' + esc(s.name) + " outscores " + esc(a.name) + " in " + pct(c.p_starter) + "% of simulated weeks</small></div>";
    var gap = c.margin >= 0 ? "+" + c.margin.toFixed(1) : c.margin.toFixed(1);
    return '<article class="lc-call" style="--i:' + i + '">' +
      '<div class="lc-call-head"><span class="lc-slot">' + esc(c.slot) + '</span><span class="lc-gap">' + gap + " pts · closest call</span></div>" +
      '<div class="lc-vs"><div class="lc-side start">' + face(s) + '<span class="lc-tag">START</span><b>' + esc(s.name) + "</b><small>" + esc(s.position) + (s.team ? " · " + esc(s.team) : "") + "</small></div>" +
      '<span class="lc-vsbadge">VS</span>' +
      '<div class="lc-side sit">' + face(a) + '<span class="lc-tag">BENCH</span><b>' + esc(a.name) + "</b><small>" + esc(a.position) + (a.team ? " · " + esc(a.team) : "") + "</small></div></div>" +
      '<dl class="lc-table">' + rows.map(function (r) {
        return '<div class="lc-trow"><dd class="' + (r.win === "a" ? "win" : "") + '">' + esc(r.a) + "</dd><dt>" + esc(r.label) + '</dt><dd class="' + (r.win === "b" ? "win" : "") + '">' + esc(r.b) + "</dd></div>";
      }).join("") + "</dl>" + conf +
      '<button type="button" class="lc-compare" data-starter="' + esc(s.player_id) + '" data-bench="' + esc(a.player_id) + '">Compare these two in detail</button></article>';
  }

  function board(res) {
    var max = scaleMax(res.lineup), ok = res.lineup.filter(function (r) { return r.player_id; });
    var team = activeTeam() && activeTeam().platform === "espn" ? "ESPN" : "Sleeper";
    var action = !res.changed ? '<div class="lc-same">Your lineup already is the Lab\'s Choice.</div>' :
      lab.previewed ? '<button type="button" class="sst-btn" id="adv-run">Restore synced lineup</button>' :
      '<button type="button" class="primary-btn" id="adv-run">Preview the Lab\'s lineup</button>';
    var changes = res.changed && res.changes.length ? '<ul class="lc-changes">' + res.changes.map(function (c) {
      return "<li>Start <b>" + esc(c.in_name) + "</b> at " + esc(c.slot) + (c.out_name ? " over " + esc(c.out_name) : "") + "</li>";
    }).join("") + "</ul>" : "";
    var calls = res.calls && res.calls.length
      ? res.calls.map(callHtml).join("")
      : '<div class="lc-none">No close calls. Every starter clearly beats the best bench option for his slot.</div>';
    var upd = updatedText(res);
    var injAsOf = res.injury_report_updated ? new Date(res.injury_report_updated) : null;
    return '<div class="lc-head"><div><span class="lc-kicker">Week ' + esc(res.week) + (res.opponent ? " · vs " + esc(res.opponent) : "") + "</span><h2>The Lab's Choice</h2></div>" +
      '<span class="lc-live"><i></i>Game day</span></div>' +
      '<p class="lc-why">' + esc(res.why) + "</p>" +
      '<div class="lc-bug">' + wpCell("Your lineup now", res.before, "before") + '<span class="lc-arrow" aria-hidden="true">&#9654;</span>' + wpCell("Lab's lineup", res.after, "after") + "</div>" +
      changes +
      '<div class="lc-stage"><div class="lc-sub">Starting lineup <small>bar = 10th to 90th percentile, tick = projection</small></div>' +
      '<ol class="lc-lineup">' + res.lineup.map(function (r, i) { return rowHtml(r, i, max); }).join("") + "</ol></div>" +
      '<div class="lc-actions">' + (ok.length ? action : "") + '<div class="lc-note">Preview only. Set your starters in ' + team + ".</div></div>" +
      '<section class="lc-callswrap"><div class="lc-sub">Toughest calls <small>smallest gap between a starter and his best bench option</small></div>' +
      '<div class="lc-calls">' + calls + "</div></section>" +
      '<div class="lc-foot">' + (upd ? "Updated " + esc(upd) + " · " : "") + "projections, matchups and weather as of this load" +
      (injAsOf && !isNaN(injAsOf) ? " · latest injury note " + esc(injAsOf.toLocaleDateString([], { month: "short", day: "numeric" })) : "") + "</div>";
  }

  // Add the entrance classes only the first time this lineup is shown, then play when it scrolls into view.
  function animate(host, key) {
    var root = host.querySelector(".lc");
    if (!root) return;
    var finals = function () {
      root.querySelectorAll(".lc-num[data-to]").forEach(function (el) { if (el.dataset.to !== "") el.textContent = el.classList.contains("lc-wp") ? el.dataset.to + "%" : d1(el.dataset.to); });
    };
    if (lab.intro[key] || reduced()) { lab.intro[key] = true; finals(); return; }
    lab.intro[key] = true;
    root.classList.add("lc-anim");
    var play = function (el) {
      el.classList.add("go");
      el.querySelectorAll(".lc-num[data-to]").forEach(function (n, i) {
        if (n.dataset.to === "") return;
        var isWp = n.classList.contains("lc-wp");
        countUp(n, Number(n.dataset.to), 750, 120 + (n.closest(".lc-row") ? (Number((n.closest(".lc-row").style.getPropertyValue("--i")) || 0) * 55) : 0),
          isWp ? function (v) { return Math.round(v) + "%"; } : null);
      });
    };
    var groups = [root.querySelector(".lc-head"), root.querySelector(".lc-bug"), root.querySelector(".lc-stage"), root.querySelector(".lc-callswrap")].filter(Boolean);
    if (!("IntersectionObserver" in window)) { groups.forEach(play); return; }
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) { if (e.isIntersecting) { io.unobserve(e.target); play(e.target); } });
    }, { threshold: 0.12 });
    groups.forEach(function (g) { io.observe(g); });
  }

  async function fetchLab() {
    var v = ++lab.version;
    lab.loading = true; lab.error = null;
    try {
      var qs = scoringQS().replace(/^&/, "");
      var res = await api("/api/startsit/labs-choice" + (qs ? "?" + qs : ""));
      if (v !== lab.version) return;
      lab.res = res; lab.loading = false; lab.previewed = false;
    } catch (e) {
      if (v !== lab.version) return;
      lab.loading = false; lab.error = (e && e.message) || "Couldn’t check your lineup. Please try again.";
    }
    window.renderLineupAdvisor();
  }

  // Called by ss-team.js for every roster state: ("roster") loading, ("failed"), ("manual") a swap was tried, () ready.
  window.renderLineupAdvisor = function (res, phase) {
    var host = $("#ss-lineup-advisor");
    if (!host) return;
    if (phase === "roster") { lab.version++; lab.res = null; lab.loading = false; lab.error = null; lab.previewed = false; }
    var body;
    if (phase === "roster") body = '<div class="lc lc-state"><h2>The Lab\'s Choice</h2><div class="lc-wait">Loading your roster…</div></div>';
    else if (phase === "failed") body = '<div class="lc lc-state"><h2>The Lab\'s Choice</h2><div class="lc-wait">Your roster is unavailable.</div><button type="button" class="primary-btn" id="adv-run" data-act="reload">Reload roster</button></div>';
    else if (lab.error) body = '<div class="lc lc-state"><h2>The Lab\'s Choice</h2><div class="form-msg error">' + esc(lab.error) + '</div><button type="button" class="primary-btn" id="adv-run" data-act="retry">Try again</button></div>';
    else if (!lab.res) {
      body = '<div class="lc lc-state"><h2>The Lab\'s Choice</h2><div class="lc-wait lc-pulse">The lab is running your lineups against this week\'s opponent…</div></div>';
      if (!lab.loading) fetchLab();
    } else {
      if (phase === "manual") lab.previewed = false;
      body = '<div class="lc' + (phase === "manual" ? " custom" : "") + '">' + board(lab.res) + "</div>";
    }
    host.innerHTML = body;
    var old = document.getElementById("ss-suggestions");      // Toughest calls replaces the older closest-calls list
    if (old && host.querySelector(".lc-call")) old.style.display = "none";
    if (lab.res && !lab.error && phase !== "roster" && phase !== "failed") animate(host, lab.res.week + "|" + lab.res.lineup.map(function (r) { return r.player_id || ""; }).join(","));
  };

  LabsChoice.restored = function () { lab.previewed = false; };

  document.addEventListener("click", function (e) {
    var t = e.target && e.target.closest ? e.target : null;
    if (!t) return;
    var run = t.closest("#adv-run");
    if (run && run.closest("#ss-lineup-advisor")) {
      if (run.dataset.act === "reload") return loadStartSitSuggestions(SSTeam.load());
      if (run.dataset.act === "retry") { lab.error = null; return fetchLab().then(function () {}); }
      if (lab.previewed) { SSTeam.restore(); lab.previewed = false; }
      else if (lab.res && SSTeam.preview(lab.res)) lab.previewed = true;
      else { lab.error = "Your roster changed. Reload to check again."; }
      window.renderLineupAdvisor();
      var b = $("#adv-run"); if (b) b.focus({ preventScroll: true });
      return;
    }
    var cmp = t.closest(".lc-compare");
    if (cmp) loadSuggestionIntoCompare(cmp.dataset.starter, cmp.dataset.bench);
  });
})();
