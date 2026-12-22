// Start/Sit "Your Team" command center: your projected score against this week's opponent with a win-probability
// bar, a lineup status line, one-click lineup solves, and a slide-over to swap any starter for a bench player in place.
// Pure helpers live on window.SSTeam (tested under node); the DOM part only runs in the browser.
(function () {
  "use strict";

  var ELIGIBLE = {
    QB: ["QB"], RB: ["RB"], WR: ["WR"], TE: ["TE"],
    FLEX: ["RB", "WR", "TE"], WRRB_FLEX: ["RB", "WR"], REC_FLEX: ["WR", "TE"],
    SUPER_FLEX: ["QB", "RB", "WR", "TE"], K: ["K"], DEF: ["DEF"],
    "RB/WR/TE": ["RB", "WR", "TE"], "RB/WR": ["RB", "WR"], "WR/TE": ["WR", "TE"], OP: ["QB", "RB", "WR", "TE"], "D/ST": ["DEF"]
  };

  function eligible(slot, position) {
    var allowed = Object.prototype.hasOwnProperty.call(ELIGIBLE, slot) ? ELIGIBLE[slot] : [slot];
    return allowed.indexOf(position) !== -1;
  }

  function unavailable(p) { return !!p.empty || !!p.on_bye || ["Out", "IR", "PUP", "Sus", "NA", "DNR"].indexOf(p.injury_status) !== -1; }
  // His game has started (or is over): his slot is frozen, so he can't be swapped in or out.
  function locked(list) { var s = starters(list).filter(function (p) { return p.player_id && !p.empty; }); return s.length > 0 && s.every(started); }
  function started(p) { return !!p.final || (!!p.kickoff && Date.parse(p.kickoff) <= Date.now()); }
  function starters(players) { return players.filter(function (p) { return p.is_starter; }); }
  function total(players) { return starters(players).reduce(function (a, p) { return a + (+p.PROJ || 0); }, 0); }

  // Win probability is My Team's calculation (engine/win_prob.py). The server sends each player's expected final and
  // rest-of-game variance (`win_prob_inputs`, replaced by /api/myteam/live's once games are on); a lineup is the sum of
  // its starters, so a previewed swap is priced exactly as My Team would price it.
  function expected(players, inputs) {
    return starters(players).reduce(function (a, p) {
      var x = inputs && inputs[p.player_id];
      return a + (x ? +x.mean || 0 : +p.PROJ || 0);
    }, 0);
  }

  function variance(players, inputs) {
    return starters(players).reduce(function (a, p) { return a + (+((inputs[p.player_id] || {}).var) || 0); }, 0);
  }

  // The same inputs with the live numbers laid over them: {player_id: {mean, var}} from GET /api/myteam/live.
  function liveInputs(inputs, live) {
    if (!live || !live.live || !live.scoreboard_ok) return inputs;
    var out = Object.assign({}, inputs);
    [live.my_team, live.opponent].forEach(function (t) {
      if (t) (t.players || []).concat(t.bench || []).forEach(function (p) { out[p.player_id] = { mean: p.mean, var: p.var }; });
    });
    return out;
  }

  function erf(x) {      // Abramowitz and Stegun 7.1.26
    var s = x < 0 ? -1 : 1; x = Math.abs(x);
    var t = 1 / (1 + 0.3275911 * x);
    var y = 1 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * Math.exp(-x * x);
    return s * y;
  }

  // Chance `mine` outscores `opp`, 0 to 1. No opponent or no server numbers means no number.
  function winProb(mine, opp, inputs) {
    if (!opp || !opp.length || !inputs) return null;
    var d = expected(mine, inputs) - expected(opp, inputs), v = variance(mine, inputs) + variance(opp, inputs);
    if (v <= 1e-12) return d > 1e-9 ? 1 : d < -1e-9 ? 0 : 0.5;
    return 0.5 * (1 + erf(d / Math.sqrt(2 * v)));
  }

  // Percent for the bar, rounded as My Team rounds it: 0 and 100 only when nothing is left to play.
  function wpShown(p) { return p == null ? null : p >= 1 ? 100 : p <= 0 ? 0 : Math.min(99, Math.max(1, Math.round(p * 100))); }

  function status(players) {
    var st = starters(players);
    var ok = st.filter(function (p) { return !unavailable(p); });
    return {
      active: ok.length,
      open: st.length - ok.length,                       // starting slots filled by someone who cannot play this week
      empty: st.filter(function (p) { return p.empty; }).length,     // starting slots with nobody in them at all
      offline: players.filter(function (p) { return unavailable(p) && !p.empty; }).length   // everyone on a bye or ruled out
    };
  }

  // Bench players who can take this starter's slot, best projection first, with what the swap does to the total.
  function candidates(players, starterId) {
    var s = players.filter(function (p) { return p.player_id === starterId; })[0];
    if (!s || started(s)) return [];
    return players.filter(function (p) { return !p.is_starter && !started(p) && !p.inactive_roster && !p.unresolved && !["IR", "IL", "TAXI"].includes(p.slot) && !unavailable(p) && eligible(s.slot, p.position); })
      .map(function (p) { return { player: p, delta: Math.round(((+p.PROJ || 0) - (+s.PROJ || 0)) * 10) / 10 }; })
      .sort(function (a, b) { return (+b.player.PROJ || 0) - (+a.player.PROJ || 0); });
  }

  // The lineup stacked top to bottom in football order, with running backs and receivers side by side in one row.
  // Rows: QB, SKILL (RBs left, WRs right), TE, FLEX, K, DEF. A slot belongs to the row its label names; any flex-type
  // label (FLEX, SUPER_FLEX, WRRB_FLEX, REC_FLEX, RB/WR/TE, OP...) goes in the FLEX row.
  function slotGroup(p) {
    var slot = String(p.slot || p.position || "").toUpperCase();
    if (slot === "QB" || slot === "RB" || slot === "WR" || slot === "TE" || slot === "K" || slot === "DEF") return slot;
    if (slot === "D/ST" || slot === "DST") return "DEF";
    return "FLEX";
  }

  function layout(players) {
    var by = { QB: [], RB: [], WR: [], TE: [], FLEX: [], K: [], DEF: [] };
    starters(players).forEach(function (p) { by[slotGroup(p)].push(p); });
    var rows = [];
    if (by.QB.length) rows.push({ key: "QB", cols: [by.QB] });
    ["RB", "WR", "TE", "FLEX", "K", "DEF"].forEach(function (k) { if (by[k].length) rows.push({ key: k, cols: [by[k]] }); });
    return rows;
  }

  // For every starter who cannot play (bye, OUT, IR, PUP), the best bench players who can take his slot.
  function replacements(players, n) {
    return starters(players).filter(unavailable).map(function (s) {
      return { starter: s, options: candidates(players, s.player_id).slice(0, n || 2) };
    });
  }

  // New roster with the bench player in the starter's slot and the starter on the bench.
  function swap(players, starterId, benchId) {
    var s = players.filter(function (p) { return p.player_id === starterId; })[0];
    var b = players.filter(function (p) { return p.player_id === benchId; })[0];
    if (!s || !b || !s.is_starter || b.is_starter || !eligible(s.slot, b.position)) return players;
    if (s.empty) {          // filling an empty slot: nobody goes to the bench
      return players.filter(function (p) { return p !== s; }).map(function (p) {
        return p === b ? Object.assign({}, p, { is_starter: true, slot: s.slot }) : p;
      });
    }
    return players.map(function (p) {
      if (p === s) return Object.assign({}, p, { is_starter: false, slot: null });
      if (p === b) return Object.assign({}, p, { is_starter: true, slot: s.slot });
      return p;
    });
  }

  // Re-seat the roster to a solved lineup ([{slot, player_id}]), keeping everyone else on the bench.
  function applyLineup(players, lineup) {
    var slotOf = {};
    lineup.forEach(function (l) { if (l.player_id) slotOf[l.player_id] = l.slot; });
    var seated = players.filter(function (p) { return !p.empty; }).map(function (p) {
      return slotOf[p.player_id] !== undefined ? Object.assign({}, p, { is_starter: true, slot: slotOf[p.player_id] })
        : Object.assign({}, p, { is_starter: false, slot: null });
    });
    // a slot the solver could not fill stays visible as an empty slot
    var gaps = lineup.filter(function (l) { return !l.player_id; }).map(function (l, i) {
      return { player_id: "empty:" + i, position: null, player_display_name: "Empty " + l.slot + " slot", PROJ: 0, is_starter: true, slot: l.slot, empty: true };
    });
    return seated.concat(gaps);
  }

  var SSTeam = { eligible: eligible, total: total, expected: expected, liveInputs: liveInputs, winProb: winProb, wpShown: wpShown, status: status,
    candidates: candidates, started: started, replacements: replacements, layout: layout, swap: swap, applyLineup: applyLineup, unavailable: unavailable };
  if (typeof window !== "undefined") window.SSTeam = SSTeam;
  if (typeof module !== "undefined") module.exports = SSTeam;
  if (typeof document === "undefined" || typeof window === "undefined" || !window.document.getElementById) return;

  // -------------------------------------------------------------- browser ----
  var model = null;         // {week, league, mine: [players], opp: [players]|null, oppName, myName}
  var drawerFor = null;

  function $(s) { return document.querySelector(s); }
  function esc(x) { return window.esc ? window.esc(x) : String(x == null ? "" : x).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function d1(v) { return v == null ? "—" : Number(v).toFixed(1); }
  function reduced() { return !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches); }

  function tween(el, to, ms) {
    var from = parseFloat(el.textContent) || 0;
    if (reduced() || from === to) { el.textContent = d1(to); return; }
    var t0 = performance.now();
    (function step(now) {
      var k = Math.min(1, (now - t0) / ms), e = 1 - Math.pow(1 - k, 3);
      el.textContent = d1(from + (to - from) * e);
      if (k < 1) requestAnimationFrame(step);
    })(t0);
  }

  function vsAt(p) { return p && p.home === false ? "@" : "vs"; }

  function face(p) { return '<img class="sst-face" ' + headshotAttrs({ headshot_url: p.headshot_url, player_display_name: p.player_display_name }) + ' alt="">'; }

  // How he is listed (BYE, QUESTIONABLE, OUT, IR, PUP...) from the app's one shared renderer, plus the play chance
  // and a red LIVE marker while his game is on.
  function extraTags(p) {
    var f = "";
    if (p.p_play != null && !p.on_bye) f += '<span class="sst-tag q">' + Math.round(p.p_play * 100) + "% to play</span>";
    return f + liveMark(p);
  }
  // name, team, then the injury tag (the app's one name line), with the play chance and LIVE marker after it
  function nameLine(p) {
    if (window.playerNameHtml) return window.playerNameHtml(p, extraTags(p));
    return esc(p.player_display_name) + (window.statusFlagsHtml ? window.statusFlagsHtml(p) : "") + extraTags(p);
  }

  function liveMark(p) {
    var lt = window.LiveTab && window.LiveTab.liveTeams ? window.LiveTab.liveTeams() : [];
    return lt.indexOf(window.LiveTab ? window.LiveTab.key(p.recent_team) : "") !== -1 ? ' <span class="live-mark" title="His game is on now"><i></i>LIVE</span>' : "";
  }

  // Thin 10th-to-90th percentile bar with a tick at the projection, drawn on one scale for the whole lineup.
  function rangeBar(p, max) {
    var b = window.LabsChoice && window.LabsChoice.rangeBar ? window.LabsChoice.rangeBar(p.floor, p.ceiling, p.PROJ, max) : null;
    if (!b || unavailable(p)) return "";
    return '<span class="sst-rng" role="img" aria-label="Typical range ' + Math.round(p.floor) + " to " + Math.round(p.ceiling) + ' points"><i class="sst-rng-fill" style="left:' + b.left + "%;width:" + b.width + '%"></i>' +
      (b.mark == null ? "" : '<i class="sst-rng-mark" style="left:' + b.mark + '%"></i>') + "</span>";
  }

  // "vs CAR · Easy matchup" plus the weather icon: the same facts the comparison card uses.
  function gameBits(p) {
    if (!p.opponent) return p.on_bye ? "Bye week" : "";
    var tag = { soft: "easy", tough: "tough", average: "average" }[p.matchup_tag];
    var w = window.weatherEmoji ? window.weatherEmoji(p.game_wx) : null;
    return vsAt(p) + " " + esc(p.opponent) + (tag ? " · " + tag : "") + (w ? ' <span class="mg-wx" role="img" aria-label="' + esc(w.title) + '" title="' + esc(w.title) + '">' + w.emoji + "</span>" : "");
  }

  function starterCard(p, max) {
    var range = p.floor != null && p.ceiling != null && !unavailable(p) ? '<small>' + Math.round(p.floor) + "–" + Math.round(p.ceiling) + "</small>" : "";
    return '<button type="button" class="sst-slot' + (unavailable(p) ? " down need" : "") + '" data-pid="' + esc(p.player_id) + '" title="' + (unavailable(p) ? "Replace " : "Swap ") + esc(p.player_display_name) + '">' +
      '<span class="sst-slot-label">' + (unavailable(p) ? "FILL" : esc(p.slot || p.position)) + "</span>" + face(p) +
      '<span class="sst-slot-name">' + nameLine(p) + '<small class="sst-game">' + gameBits(p) + "</small></span>" +
      '<span class="sst-slot-proj"><b>' + d1(p.PROJ) + "</b>" + range + "</span>" + rangeBar(p, max) + "</button>";
  }

  function benchChip(p) {
    return '<div class="sst-bench-chip' + (unavailable(p) ? " down" : "") + '">' + face(p) + "<span>" + nameLine(p) +
      '<small>' + esc(p.position) + (p.opponent ? " · " + vsAt(p) + " " + esc(p.opponent) : "") + "</small></span><b>" + d1(p.PROJ) + "</b></div>";
  }

  // A starter who cannot play (bye, OUT, IR, PUP) is not a start/sit question: his slot needs filling.
  function needAlert(mine) {
    var gone = starters(mine).filter(unavailable);
    if (!gone.length) return "";
    return '<div class="sst-alert" role="alert">' + gone.map(function (p) {
      if (p.empty) return '<button type="button" class="sst-alert-row" data-pid="' + esc(p.player_id) + '"><b>Your ' + esc(p.slot) +
        " slot is empty</b> and scores 0. Tap to pick who starts there.</button>";
      return '<button type="button" class="sst-alert-row" data-pid="' + esc(p.player_id) + '"><b>' + esc(p.player_display_name) + "</b> " + (window.statusFlagsHtml ? window.statusFlagsHtml(p) : "") +
        ' can\'t play this week. Tap to pick who takes his ' + esc(p.slot || p.position) + " slot.</button>";
    }).join("") + "</div>";
  }

  function render(first) {
    var host = $("#ss-hero");
    if (!host) return;
    if (!model) { host.innerHTML = '<div class="sst-load">' + (window.skeletonRows ? window.skeletonRows(3, 2) : "Loading your team…") + "</div>"; return; }
    var mine = model.mine, opp = model.opp, me = expected(mine, model.inputs), them = opp ? expected(opp, model.inputs) : null;
    var wp = wpShown(winProb(mine, opp, model.inputs)), st = status(mine), label = model.started ? "live projection" : "projected";
    var rmax = Math.max.apply(null, starters(mine).map(function (p) { return Math.max(+p.ceiling || 0, +p.PROJ || 0); }).concat([1])) * 1.05;
    var bench = mine.filter(function (p) { return !p.is_starter; }).sort(function (a, b) { return (+b.PROJ || 0) - (+a.PROJ || 0); });
    if (host.classList) host.classList.toggle("synced", mine === model.synced);        // CSS drops the team strip the verdict card repeats (never a previewed swap's numbers)
    host.innerHTML =
      '<div class="sst-top">' +
        '<div class="sst-side"><div class="sst-label">' + esc(model.myName || "Your team") + '</div><div class="sst-score" id="sst-me">' + d1(first ? 0 : me) + '</div><div class="sst-sub">' + label + '</div></div>' +
        '<div class="sst-mid"><div class="sst-vs">Week ' + esc(model.week) + "</div>" +
          (wp == null ? '<div class="sst-sub">No head-to-head matchup set yet</div>' :
            '<div class="sst-bar" role="img" aria-label="Win probability ' + wp + '%"><i style="width:' + (first ? 50 : wp) + '%" id="sst-bar-fill"></i><span class="sst-bar-me">' + wp + '%</span><span class="sst-bar-opp">' + (100 - wp) + '%</span></div><div class="sst-sub">win probability</div>') +
        "</div>" +
        '<div class="sst-side opp"><div class="sst-label">' + esc(model.oppName || "Opponent") + '</div><div class="sst-score" id="sst-opp">' + (them == null ? "—" : d1(first ? 0 : them)) + '</div><div class="sst-sub">' + label + '</div></div>' +
      "</div>" +
      '<div class="sst-status"><span><b>' + st.active + "</b> active starters</span><span class=\"" + (st.open ? "warn" : "") + '"><b>' + st.open + "</b> open slot" + (st.open === 1 ? "" : "s") + "</span><span class=\"" + (st.offline ? "warn" : "") + '"><b>' + st.offline + "</b> on bye / out</span></div>" +
      '<div class="sst-actions"><strong>' + (mine === model.synced ? "Synced lineup" : "Preview only") + '</strong>' +
        (mine === model.synced ? '<span class="muted small">' + (locked(mine) ? "Every game has started, so this lineup is set." : "Tap a starter to try a swap.") + '</span>' :
          '<button type="button" class="sst-btn" id="sst-reset">Restore synced lineup</button>') + '</div>' +
      needAlert(mine) +
      '<div class="sst-lineup">' + layout(mine).map(function (row) {
        return '<div class="sst-row sst-row-' + row.key.toLowerCase() + '" data-cols="' + row.cols.length + '">' +
          row.cols.map(function (col) { return '<div class="sst-col">' + col.map(function (p) { return starterCard(p, rmax); }).join("") + "</div>"; }).join("") + "</div>";
      }).join("") +
      "</div>" +
      (bench.length ? '<div class="sst-bench-head">Bench</div><div class="sst-bench">' + bench.map(benchChip).join("") + '<div class="wa-slot" data-wa="1"></div></div>' : "");
    if (window.mountWaiverAdd) window.mountWaiverAdd();
    if (first) {          // count up and fill the bar on first paint
      tween($("#sst-me"), me, 700);
      if (them != null) tween($("#sst-opp"), them, 700);
      var fill = $("#sst-bar-fill");
      if (fill) requestAnimationFrame(function () { requestAnimationFrame(function () { fill.style.width = wp + "%"; }); });
    }
  }

  function closeDrawer() {
    drawerFor = null;
    var d = $("#sst-drawer");
    if (d) { d.classList.remove("open"); d.setAttribute("aria-hidden", "true"); }
    var b = $("#sst-scrim");
    if (b) b.classList.remove("open");
  }

  function openDrawer(pid) {
    var s = model.mine.filter(function (p) { return p.player_id === pid; })[0];
    if (!s) return;
    drawerFor = pid;
    var list = candidates(model.mine, pid);
    var host = $("#sst-drawer");
    host.innerHTML =
      '<div class="sst-d-head"><div><div class="sst-label">Swap ' + esc(s.slot || s.position) + '</div><h3>' + esc(s.player_display_name) + '</h3>' +
        '<div class="sst-sub">' + d1(s.PROJ) + ' projected' + (s.opponent ? " · " + vsAt(s) + " " + esc(s.opponent) : "") + '</div></div><button type="button" class="modal-close" id="sst-d-close" aria-label="Close">✕</button></div>' +
      (list.length ? list.map(function (c) {
        var p = c.player, up = c.delta >= 0;
        var compare = !unavailable(s) && ["QB","RB","WR","TE"].includes(s.position) && Number.isFinite(p.PROJ) && Number.isFinite(s.PROJ)
          ? '<button type="button" class="sst-compare" data-compare="' + esc(p.player_id) + '">Compare with ' + esc(p.player_display_name) + '</button>' : "";
        return '<button type="button" class="sst-cand" data-bench="' + esc(p.player_id) + '">' + face(p) +
          '<span class="sst-cand-main"><b>' + nameLine(p) + "</b><small>" + esc(p.position) +
          (p.opponent ? " · " + vsAt(p) + " " + esc(p.opponent) : "") + (p.matchup_tag ? ' · <em class="mt-' + esc(p.matchup_tag) + '">' + esc(p.matchup_tag) + " matchup</em>" : "") + "</small>" +
          '<span class="sst-impact ' + (up ? "up" : "dn") + '">' + esc(p.player_display_name) + " (" + (up ? "+" : "") + c.delta.toFixed(1) + " pts) vs " + esc(s.player_display_name) + "</span></span>" +
          '<span class="sst-cand-proj">' + d1(p.PROJ) + "</span></button>" + compare;
      }).join("") : '<div class="empty">No bench player can play ' + esc(s.slot || s.position) + " this week.</div>");
    host.classList.add("open");
    host.setAttribute("aria-hidden", "false");
    $("#sst-scrim").classList.add("open");
    $("#sst-d-close").focus();
  }

  function doSwap(benchId) {
    var s = drawerFor, before = expected(model.mine, model.inputs);
    model.mine = swap(model.mine, s, benchId);
    renderLineupAdvisor(null, "manual");
    closeDrawer();
    render(false);
    var me = $("#sst-me");
    if (me) { me.textContent = d1(before); tween(me, expected(model.mine, model.inputs), 450); }
    var card = document.querySelector('.sst-slot[data-pid="' + benchId + '"]');
    if (card) card.classList.add("swapped");
    var wp = wpShown(winProb(model.mine, model.opp, model.inputs)), fill = $("#sst-bar-fill");
    if (fill && wp != null) fill.style.width = wp + "%";
  }

  // While the live week's games are on, the head-to-head follows /api/myteam/live, the same feed My Team polls.
  var liveTimer = null;
  async function followLive(request, qs) {
    if (liveTimer) clearTimeout(liveTimer);
    if (request !== version || !model) return;
    var again = null;
    if (document.hidden || !$("#ss-hero").offsetParent) again = 30000;          // no requests while nobody can see it
    else {
      try {
        var live = await api("/api/myteam/live" + qs);
        if (request !== version || !model) return;
        if (live.live && live.scoreboard_ok) {
          var inputs = liveInputs(model.pregame, live), started = [live.my_team, live.opponent].some(function (t) {
            return t && t.players.some(function (p) { return p.game_state === "in" || p.game_state === "post"; });
          });
          var changed = started !== model.started || JSON.stringify(inputs) !== JSON.stringify(model.inputs);
          model.inputs = inputs;
          model.started = started;
          if (changed && !drawerFor) render(false);                     // redraw only when a number moved
          again = live.active ? 30000 : live.wake_in_seconds != null ? live.wake_in_seconds * 1000 : null;
        }
      } catch (e) { again = 60000; }
    }
    if (again != null) liveTimer = setTimeout(function () { followLive(request, qs); }, Math.min(again, 2147000000));
  }

  // Only preview a solution for the roster that requested it.
  var version = 0;
  SSTeam.preview = function (res) {
    if (!model || res.week !== model.week || !res.lineup.some(function (p) { return p.player_id; })) return false;
    var ids = new Set(model.synced.map(function (p) { return p.player_id; }));
    if (res.lineup.some(function (p) { return p.player_id && !ids.has(p.player_id); })) return false;
    model.mine = applyLineup(model.synced, res.lineup);
    render(false);
    return true;
  };
  SSTeam.restore = function () {
    if (!model || model.mine === model.synced) return;
    model.mine = model.synced;
    render(false);
  };

  async function load() {
    var host = $("#ss-hero");
    if (!host) return;
    var request = ++version;
    model = null;
    closeDrawer();
    render(false);
    renderLineupAdvisor(null, "roster");
    try {
      var qs = scoringQS().replace(/^&/, "");
      var d = await api("/api/myteam" + (qs ? "?" + qs : ""));
      if (request !== version) return;
      model = { week: d.nfl_week, myName: d.my_team.team_name, mine: d.my_team.players || [],
        opp: d.opponent ? d.opponent.players || [] : null, oppName: d.opponent ? d.opponent.team_name : null, weekParam: null,
        pregame: d.win_prob_inputs || null, inputs: d.win_prob_inputs || null, started: false };
      model.synced = model.mine;
      render(true);
      renderLineupAdvisor();
      if (d.live_week && d.live_week === d.nfl_week) followLive(request, qs ? "?" + qs : "");
      return d;
    } catch (e) {
      if (request !== version) return;
      renderLineupAdvisor(null, "failed");
      host.innerHTML = '<div class="empty">' + esc(e.message || "Couldn\'t load your team.") + "</div>";
    }
  }

  document.addEventListener("click", function (e) {
    var t = e.target && e.target.closest ? e.target : null;
    if (!t || !model) return;
    var slot = t.closest(".sst-slot, .sst-alert-row");
    if (slot) { openDrawer(slot.dataset.pid); return; }
    var compare = t.closest(".sst-compare");
    if (compare) {
      var starterId = drawerFor;
      closeDrawer();
      loadSuggestionIntoCompare(starterId, compare.dataset.compare);
      return;
    }
    var cand = t.closest(".sst-cand");
    if (cand) { doSwap(cand.dataset.bench); return; }
    if (t.closest("#sst-d-close") || t.closest("#sst-scrim")) { closeDrawer(); return; }
    if (t.closest("#sst-reset")) {
      SSTeam.restore();
      if (window.LabsChoice && window.LabsChoice.restored) window.LabsChoice.restored();
      renderLineupAdvisor();
      var run = $("#adv-run");
      if (run) run.focus({preventScroll: true});
    }
  });
  document.addEventListener("keydown", function (e) { if (e.key === "Escape" && drawerFor) closeDrawer(); });

  // The synced roster and the roster as previewed, for the recommended-changes card.
  SSTeam.roster = function () { return model ? model.synced : []; };
  SSTeam.current = function () { return model ? model.mine : []; };
  // Previews one swap (a starter out, a bench player in) exactly as the drawer does.
  SSTeam.previewSwap = function (starterId, benchId) {
    if (!model) return;
    drawerFor = starterId;
    doSwap(benchId);
  };
  SSTeam.load = load;
  SSTeam.reset = function () { version++; model = null; if (liveTimer) clearTimeout(liveTimer); closeDrawer(); };
})();
