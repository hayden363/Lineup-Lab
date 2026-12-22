// Start/Sit "The Lab's Choice": the lineup the lab would start (picked by win chance, server: engine/labs_choice.py), shown
// as a broadcast-style game-day board, plus the toughest start/sit calls in it with the latest data behind each.
// Pure helpers live on window.LabsChoice (tested under node); the DOM part only runs in the browser.
// Nothing is shown until it is complete: the card is built off-screen, every image has loaded (or been swapped for its
// initials fallback), and only then is it revealed in one go. While waiting there is one skeleton; on an error it hides.
// Motion is CSS transform/opacity only, plays once per lineup, and is skipped entirely under prefers-reduced-motion.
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

  // ---- the "don't reveal until ready" gate (pure; duck-typed so it is tested under node) ----
  // Resolves once every image has loaded, or has been swapped for its fallback (data-fb) after an error or the timeout.
  function waitForImages(imgs, timeoutMs) {
    imgs = Array.prototype.slice.call(imgs || []);
    return new Promise(function (resolve) {
      var left = imgs.length, finished = false, timer = null;
      function done() { if (finished) return; finished = true; if (timer) clearTimeout(timer); resolve(); }
      if (!left) return done();
      function settle(img) { if (img.__lcDone) return; img.__lcDone = true; if (--left <= 0) done(); }
      function fallback(img) {
        var fb = img.dataset && img.dataset.fb;
        if (fb && img.src !== fb && !img.__lcFb) { img.__lcFb = true; img.__lcDone = false; img.src = fb; return true; }
        return false;
      }
      imgs.forEach(function (img) {
        if (img.complete && img.naturalWidth > 0) return settle(img);
        img.addEventListener("load", function () { settle(img); });
        img.addEventListener("error", function () { if (!fallback(img)) settle(img); else if (img.complete) settle(img); });
        if (img.complete && img.naturalWidth === 0 && img.src) { if (!fallback(img)) settle(img); }
      });
      timer = setTimeout(function () {                     // a slow or dead image never holds the card back for long
        imgs.forEach(function (img) { if (!img.__lcDone) { if (img.dataset && img.src) img.dataset.late = img.src; fallback(img); settle(img); } });
        done();
      }, timeoutMs == null ? 1500 : timeoutMs);
    });
  }

  // Entrance plays only the first time a given lineup is revealed, and never under reduced motion.
  function shouldAnimate(intro, key, reducedMotion) { return !reducedMotion && !intro[key]; }

  // A render token: only the newest render may reveal, so a slow older one can never paint over a newer card.
  function makeGate() { var n = 0; return { begin: function () { return ++n; }, valid: function (t) { return t === n; } }; }

  // The player the card features: the first player the lab swaps in, else the best projection in the lineup. Real fields only.
  function spotlightOf(res) {
    var lineup = (res && res.lineup || []).filter(function (r) { return r.player_id; });
    if (!lineup.length) return null;
    var c = res.changes && res.changes[0];
    var row = c ? lineup.filter(function (r) { return r.player_id === c.in; })[0] : null;
    if (row) return { row: row, kind: "in", outName: c.out_name || null, delta: num(c.delta_mean) };
    var best = lineup.reduce(function (a, r) { return (num(r.PROJ) || 0) > (num(a.PROJ) || 0) ? r : a; }, lineup[0]);
    return { row: best, kind: "top", outName: null, delta: null };
  }

  // Degrees the gauge needle/fill is rotated: 0% = -180deg (hidden), 100% = 0deg (full half ring).
  function gaugeAngle(p) { var v = pct(p == null ? null : p / 100); return v == null ? null : -180 + 1.8 * v; }

  // The ONE source for a player's numbers on Start/Sit: the My Team row (projection and 10th-90th range) laid over the
  // Lab's row (weather, expert rank, notes). Recommended changes, toughest calls and the manual comparison all use it.
  function sideFor(roster, pid, labRow) {
    var r = (roster && roster[pid]) || {}, raw = Object.assign({}, labRow || {}, r);
    if (r.floor != null && r.ceiling != null) { raw.p10 = null; raw.p90 = null; }
    return raw;
  }

  var LabsChoice = { sideFor: sideFor, rangeBar: rangeBar, scaleMax: scaleMax, weatherText: weatherText, statusText: statusText, matchupText: matchupText,
    better: better, callRows: callRows, pct: pct, updatedText: updatedText, waitForImages: waitForImages, shouldAnimate: shouldAnimate,
    makeGate: makeGate, spotlightOf: spotlightOf, gaugeAngle: gaugeAngle };
  if (typeof window !== "undefined") window.LabsChoice = LabsChoice;
  if (typeof module !== "undefined") module.exports = LabsChoice;
  if (typeof document === "undefined" || typeof window === "undefined" || !window.document.getElementById) return;

  // -------------------------------------------------------------- browser ----
  var $ = function (s) { return document.querySelector(s); };
  var lab = { res: null, loading: false, error: null, version: 0, intro: {}, previewed: false, gate: makeGate(), lastH: 0, refocus: false, recs: [], calls: [], sel: null };

  function reduced() { return !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches); }

  // Eager (not lazy): the card is built off-screen and must have every face before it is shown.
  function face(p, cls) {
    return '<img class="lc-face ' + (cls || "") + '" ' + headshotAttrs({ headshot_url: p.headshot_url, player_display_name: p.name || "" }).replace('loading="lazy"', 'loading="eager"') + ' alt="" width="96" height="96">';
  }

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

  // A half-ring gauge. The fill is a static ring rotated into place, so the sweep is a transform only.
  function gaugeHtml(p, label, mini, sub) {
    var v = pct(p == null ? null : p / 100);
    if (v == null) return "";
    return '<div class="lc-gauge' + (mini ? " mini" : "") + '" style="--p:' + v + '" role="img" aria-label="' + esc(label) + " " + v + ' percent">' +
      '<span class="lc-g-track"></span><span class="lc-g-fill"></span><span class="lc-g-mid"></span>' +
      '<div class="lc-g-read"><b class="lc-num lc-wp" data-to="' + v + '">' + v + "%</b><small>" + esc(sub || label) + "</small></div></div>";
  }

  // Once a starter's game is over the server's "projected" is his real score, so the label has to say which it is.
  // phase: "open" (something can still change), "locked" (every starter has kicked off) or "final" (every one is done).
  function lineupState(res, roster, recCount) {
    var filled = (res.lineup || []).filter(function (r) { return r.player_id; });
    var done = filled.filter(function (r) { return (roster[r.player_id] || {}).final; }).length;
    var phase = !filled.length || recCount || (res.locked_slots || []).length < filled.length ? "open" : done === filled.length ? "final" : "locked";
    return { phase: phase, points: !done ? "projected points" : done === filled.length ? "final points" : "actual + projected" };
  }
  function gameToday(res, roster) {
    var today = new Date().toDateString();
    return (res.lineup || []).some(function (r) { var k = (roster[r.player_id] || {}).kickoff; return k && new Date(k).toDateString() === today; });
  }

  function sideStat(label, side, kind, points) {
    var w = pct(side.win_prob);
    return '<div class="lc-side-stat ' + kind + '"><span class="lc-bugk">' + label + "</span>" +
      '<b class="lc-num lc-total" data-to="' + (side.projected == null ? "" : side.projected) + '">' + d1(side.projected) + "</b><small>" + (points || "projected points") + "</small>" +
      (w == null ? "" : '<em><span class="lc-num lc-wp" data-to="' + w + '">' + w + "%</span> win chance</em>") + "</div>";
  }

  // ---- the recommended changes: the lab's lineup against your starters, one change per arrival ----
  // A change is only recommended when both men can still be moved (game not started, in must be able to play).
  function rosterMap() {
    var out = {};
    ((window.SSTeam && SSTeam.roster && SSTeam.roster()) || []).forEach(function (p) { out[p.player_id] = p; });
    return out;
  }
  function currentStarters() {
    var out = {};
    ((window.SSTeam && SSTeam.current && SSTeam.current()) || []).forEach(function (p) { if (p.is_starter) out[p.player_id] = true; });
    return out;
  }
  function sideRaw(pid, labRow, roster) { return sideFor(roster, pid, labRow); }
  function recommendations(res, roster) {
    var out = [];
    (res.changes || []).forEach(function (c) {
      var a = roster[c["in"]], b = roster[c.out];
      if (!a || !b || SSTeam.started(a) || SSTeam.started(b) || SSTeam.unavailable(a)) return;
      var inn = SSCompare.norm(sideRaw(c["in"], c.in_row, roster)), off = SSCompare.norm(sideRaw(c.out, c.out_row, roster));
      var gain = SSCompare.gainOf(inn, off);
      // A points-picking lens that shows a lower projection for the arrival is a number that disagrees with itself: leave it out.
      if (res.mode_used === "balanced" && (gain == null || gain <= 0)) return;
      out.push({ c: c, inRaw: sideRaw(c["in"], c.in_row, roster), outRaw: sideRaw(c.out, c.out_row, roster), gain: gain, pct: c.p_in == null ? null : c.p_in * 100, slot: c.slot });
    });
    out.sort(function (x, y) { return (y.gain == null ? -99 : y.gain) - (x.gain == null ? -99 : x.gain); });
    return out;
  }
  // Toughest calls are close decisions where your CURRENT (synced) starter stays: "to keep" always describes him.
  // Any player in a lab swap (shown or not) is left out, so this list can never contradict the recommended changes.
  function toughCalls(res, roster) {
    var swapped = {};
    (res.changes || []).forEach(function (c) { swapped[c["in"]] = true; swapped[c.out] = true; });
    var out = [];
    (res.calls || []).forEach(function (c) {
      var ia = c.starter.player_id, ib = c.alt.player_id, a = roster[ia], b = roster[ib];
      if (!a || !b || swapped[ia] || swapped[ib] || SSTeam.started(a) || SSTeam.started(b)) return;
      if (!!a.is_starter === !!b.is_starter) return;
      var keepA = !!a.is_starter, keep = keepA ? c.starter : c.alt, other = keepA ? c.alt : c.starter;
      var p = c.p_starter == null ? null : (keepA ? c.p_starter : 1 - c.p_starter) * 100;
      out.push({ c: c, inRaw: sideRaw(keep.player_id, keep, roster), outRaw: sideRaw(other.player_id, other, roster), pct: p, slot: c.slot });
    });
    return out;
  }
  function gainText(g) { return g == null ? "" : (g > 0 ? "+" : "") + g.toFixed(1) + " pts"; }

  function labFacts(labRow) {   // the extra lines that live behind "See the details": expert rank, injury note, weather
    var bits = [];
    if (!labRow) return bits;
    if (num(labRow.expert_rank) != null) bits.push("Expert rank #" + labRow.expert_rank);
    if (labRow.injury && labRow.injury.note) bits.push(String(labRow.injury.note));
    return bits;
  }

  function cardHtml(item, kind, res) {
    var c = item.c, inLab = kind === "rec" ? c.in_row : c.starter, outLab = kind === "rec" ? c.out_row : c.alt;
    var inId = kind === "rec" ? c["in"] : c.starter.player_id, outId = kind === "rec" ? c.out : c.alt.player_id;
    var applied = kind === "rec" && !!currentStarters()[inId] && !currentStarters()[outId];
    var action = kind === "rec"
      ? (applied ? '<button type="button" class="sst-btn" data-lc-restore="1">Undo preview</button><p class="lc-previewing" role="status">Previewing: ' + esc(item.inRaw.player_display_name || item.inRaw.name) + ' is in. <button type="button" class="lc-see" data-lc-see="1">See it in your lineup</button></p>'
        : '<button type="button" class="primary-btn" data-lc-swap data-out="' + esc(outId) + '" data-in="' + esc(inId) + '">Preview this swap</button>')
      : '<button type="button" class="sst-btn" data-lc-swap data-out="' + esc(inId) + '" data-in="' + esc(outId) + '">Try swapping them</button>';
    var facts = labFacts(inLab).map(function (t) { return "<li>" + esc(c.in_name || (inLab && inLab.name) || "") + ": " + esc(t) + "</li>"; })
      .concat(labFacts(outLab).map(function (t) { return "<li>" + esc(c.out_name || (outLab && outLab.name) || "") + ": " + esc(t) + "</li>"; }));
    var detail = (facts.length ? '<ul class="sc-facts">' + facts.join("") + "</ul>" : "") +
      '<button type="button" class="lc-compare" data-starter="' + esc(inId) + '" data-bench="' + esc(outId) + '">Open the full breakdown</button>';
    var kicker = kind === "rec" ? "Recommended change · " + item.slot : "Toughest call · " + item.slot + " · we keep your starter";
    return SSCompare.html({ kind: kind, kicker: kicker, sides: [item.inRaw, item.outRaw], pct: item.pct, gain: kind === "rec" ? item.gain : null, actionHtml: action, detailsHtml: detail });
  }

  function recListHtml(recs, sel) {
    return '<ol class="lc-recs" aria-label="Recommended changes">' + recs.map(function (r, i) {
      var a = SSCompare.norm(r.inRaw), b = SSCompare.norm(r.outRaw);
      return '<li><button type="button" class="lc-rec' + (sel === i ? " on" : "") + '" data-rec="' + i + '" aria-pressed="' + (sel === i) + '"><span class="lc-rec-slot">' + esc(r.slot) + "</span>" +
        '<span class="lc-rec-txt"><b>Start ' + esc(a.name) + teamTagHtml(a.recent_team) + "</b><small>over " + esc(b.name) + teamTagHtml(b.recent_team) + "</small></span>" +
        '<span class="lc-rec-gain ' + (r.gain != null && r.gain > 0 ? "up" : "") + '">' + esc(gainText(r.gain)) + "</span></button></li>";
    }).join("") + "</ol>";
  }

  function toughHtml(calls, sel) {
    if (!calls.length) return '<div class="lc-none">No close calls. Every starter clearly beats the best bench option for his slot.</div>';
    return '<ol class="lc-recs lc-toughs">' + calls.map(function (r, i) {
      var a = SSCompare.norm(r.inRaw), b = SSCompare.norm(r.outRaw);
      return '<li><button type="button" class="lc-rec' + (sel === i ? " on" : "") + '" data-tough="' + i + '"><span class="lc-rec-slot">' + esc(r.slot) + "</span>" +
        '<span class="lc-rec-txt"><b>' + esc(a.name) + teamTagHtml(a.recent_team) + "</b><small>vs " + esc(b.name) + teamTagHtml(b.recent_team) + "</small></span>" +
        '<span class="lc-rec-gain">' + (r.pct == null ? "" : Math.round(r.pct) + "% to keep") + "</span></button></li>";
    }).join("") + "</ol>";
  }

  function board(res) {
    var roster = rosterMap(), recs = recommendations(res, roster), calls = toughCalls(res, roster);
    lab.recs = recs; lab.calls = calls;
    var sel = lab.sel;
    if (!sel || (sel.kind === "rec" && !recs[sel.i]) || (sel.kind === "call" && !calls[sel.i])) sel = lab.sel = recs.length ? { kind: "rec", i: 0 } : calls.length ? { kind: "call", i: 0 } : null;
    var team = activeTeam() && activeTeam().platform === "espn" ? "ESPN" : "Sleeper";
    var ok = res.lineup.filter(function (r) { return r.player_id; });
    var allOn = recs.length > 1;
    var action = !recs.length ? "" : lab.previewed ? '<button type="button" class="sst-btn" id="adv-run">Restore synced lineup</button>' :
      allOn ? '<button type="button" class="sst-btn" id="adv-run">Preview all ' + recs.length + " changes</button>" : "";
    var upd = updatedText(res);
    var injAsOf = res.injury_report_updated ? new Date(res.injury_report_updated) : null;
    var win = pct(res.after && res.after.win_prob), was = pct(res.before && res.before.win_prob);
    var lvl = win == null ? 100 : win;
    var gauge = gaugeHtml(win == null ? null : win, "Lab win chance", false, "win chance this week");
    var delta = win != null && was != null && win !== was ? '<span class="lc-delta ' + (win > was ? "up" : "dn") + '">' + (win > was ? "+" : "") + (win - was) + "% win chance vs now</span>" : "";
    var st = lineupState(res, roster, recs.length), over = st.phase !== "open";
    var title = recs.length ? "Recommended changes" : st.phase === "final" ? "Your games are final" : over ? "Your lineup is locked" : "Your lineup is already the best one";
    var badge = st.phase === "final" ? "Final" : over ? "Locked" : gameToday(res, roster) ? "Game day" : "";
    var same = !recs.length && res.before.projected === res.after.projected && was === win;
    var cardHost = sel ? '<div class="lc-h2h" id="lc-h2h">' + cardHtml(sel.kind === "rec" ? recs[sel.i] : calls[sel.i], sel.kind, res) + "</div>"
      : over ? "" : '<div class="lc-none">Nothing to change this week, and no close calls on your roster.</div>';
    var sideCol = '<aside class="lc-side-col">' + (recs.length > 1 ? recListHtml(recs, sel && sel.kind === "rec" ? sel.i : -1) : "") +
        '<div class="lc-gaugecard">' + gauge + delta +
        (same ? '<div class="lc-bug one">' + sideStat("Your lineup", res.after, "after", st.points) + "</div>" :
          '<div class="lc-bug">' + sideStat("Your lineup now", res.before, "before", st.points) + '<span class="lc-arrow" aria-hidden="true">&#9654;</span>' + sideStat("Lab's lineup", res.after, "after", st.points) + "</div>") + "</div></aside>";
    var why = '<p class="lc-why">' + (st.phase === "final" ? "All of your starters have finished, so there's nothing left to change this week." :
      over ? "Every starter's game has kicked off, so there's nothing left to change this week." : esc(res.why)) + "</p>";
    var actions = over ? "" : '<div class="lc-actions">' + (ok.length ? action : "") + '<div class="lc-note">Preview only. Set your starters in ' + team + ".</div></div>";
    var foot = '<div class="lc-foot">' + (upd ? "Updated " + esc(upd) + " · " : "") + "projections, matchups and weather as of this load" +
      (injAsOf && !isNaN(injAsOf) ? " · latest injury note " + esc(injAsOf.toLocaleDateString([], { month: "short", day: "numeric" })) : "") + "</div>";
    var head = '<div class="lc-scan" aria-hidden="true"></div>' +
      '<div class="lc-head"><div class="lc-lid" aria-hidden="true"><span>Lab result &middot; sealed</span></div>' +
      '<span class="lc-tube" aria-hidden="true" style="--lvl:' + lvl + '"><i></i><b></b><b></b></span>' +
      '<div class="lc-headtxt"><span class="lc-kicker">Week ' + esc(res.week) + (res.opponent ? " · vs " + esc(res.opponent) : "") + "</span><h2>" + title + "</h2></div>" +
      (badge ? '<span class="lc-live"><i></i>' + badge + "</span>" : "") + "</div>";
    // Nothing to compare: the verdict text, the preview note and the "Updated" line share one column (centered against the
    // gauge) instead of leaving a hole between them. On a phone the column dissolves and the order is text, gauge, note.
    if (!sel) return head + '<div class="lc-grid lc-vgrid"><div class="lc-vtext">' + why + cardHost + actions + foot + "</div>" + sideCol + "</div>";
    return head + why + '<div class="lc-grid"><div class="lc-main">' + cardHost + "</div>" + sideCol + "</div>" + actions + foot;
  }

  // On a wide card the toughest calls sit in the empty space under the win-chance gauge; on a phone (or a narrow card)
  // they stay under "Your lineup". One element, moved: never two copies.
  function homeTough() {
    var t = $("#ss-tough"), main = $(".ss-main");
    if (t && main && t.parentNode !== main) main.appendChild(t);
    if (main) main.classList.remove("solo");
  }
  function placeTough() {
    var t = $("#ss-tough"), main = $(".ss-main"), grid = $("#ss-lineup-advisor .lc-grid"), aside = $("#ss-lineup-advisor .lc-side-col");
    if (!t || !main || !grid || !aside || t.hidden) return homeTough();
    var wide = getComputedStyle(grid).gridTemplateColumns.split(" ").length > 1;
    if (!wide) return homeTough();
    if (t.parentNode !== aside) aside.appendChild(t);
    main.classList.add("solo");
  }
  window.addEventListener("resize", function () { clearTimeout(placeTough.t); placeTough.t = setTimeout(placeTough, 120); });

  // Toughest calls: its own block under "Your lineup"; each one loads into the same comparison card at the top.
  function paintTough() {
    var host = $("#ss-tough");
    if (!host) return;
    var calls = lab.calls || [];
    if (!lab.res || !calls.length) { host.hidden = true; host.replaceChildren(); return; }
    host.hidden = false;
    host.innerHTML = '<div class="lc-sub">Toughest calls <small>close decisions where we keep your starter. These are not recommended changes.</small></div>' +
      toughHtml(calls, lab.sel && lab.sel.kind === "call" ? lab.sel.i : -1);
    placeTough();
  }

  // Builds the whole card off-screen. animate=true marks it for the one-time entrance (hidden until .lc-go).
  function buildCard(res, phase, animate) {
    var el = document.createElement("div");
    el.className = "lc" + (phase === "manual" ? " custom" : "") + (animate ? " lc-anim" : "");
    el.innerHTML = board(res);
    return el;
  }

  // Count-ups for the numbers, once, in step with the CSS timeline (~1.2s in total).
  function playNumbers(el) {
    el.querySelectorAll(".lc-num[data-to]").forEach(function (n) {
      if (n.dataset.to === "") return;
      var isWp = n.classList.contains("lc-wp"), row = null;
      var delay = row ? 380 + Math.min(Number(row.style.getPropertyValue("--i")) || 0, 8) * 45 : 260;
      countUp(n, Number(n.dataset.to), row ? 520 : 900, delay, isWp ? function (v) { return Math.round(v) + "%"; } : null);
    });
  }

  function playCalls(wrap) {
    wrap.classList.add("go");
    wrap.querySelectorAll(".lc-num[data-to]").forEach(function (n) {
      countUp(n, Number(n.dataset.to), 700, 350, function (v) { return Math.round(v) + "%"; });
    });
  }

  function commit(host, el, animate, key) {
    homeTough();
    host.hidden = false;
    host.classList.remove("lc-sk");
    host.style.minHeight = "";
    host.replaceChildren(el);
    lab.intro[key] = true;
    // A photo that was only slow (not broken) gets its real face back once it arrives, instead of initials for good.
    el.querySelectorAll("img[data-late]").forEach(function (img) {
      var real = img.dataset.late, probe = new Image();
      probe.onload = function () { img.src = real; };
      probe.src = real;
    });
    paintTough();
    if (lab.refocus) { lab.refocus = false; var b = el.querySelector("#adv-run"); if (b) b.focus({ preventScroll: true }); }
    requestAnimationFrame(function () { lab.lastH = host.offsetHeight || lab.lastH; });
    if (!animate) return;
    requestAnimationFrame(function () {
      requestAnimationFrame(function () {                       // second frame: the hidden start state is painted first
        el.classList.add("lc-go");
        playNumbers(el);
      });
    });
  }

  // Nothing at all for the first moment, then one skeleton the size of the finished card (no layout jump).
  function showSkeleton(host) {
    homeTough();
    host.hidden = false;
    host.classList.add("lc-sk");
    host.style.minHeight = (lab.lastH || (window.innerWidth < 760 ? 640 : 520)) + "px";
    host.innerHTML = '<div class="lc-skel" role="status"><p class="lc-skel-txt">Lab is picking your lineup\u2026</p><i class="a"></i><i class="b"></i><i class="c"></i><i class="d"></i><i class="d"></i><i class="d"></i></div>';
  }

  function hideHost(host) {
    homeTough();
    host.hidden = true;
    host.classList.remove("lc-sk");
    host.style.minHeight = "";
    host.replaceChildren();
    var t = $("#ss-tough");
    if (t) { t.hidden = true; t.replaceChildren(); }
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
      lab.loading = false; lab.error = (e && e.message) || "unavailable";
    }
    window.renderLineupAdvisor();
  }

  // Called by ss-team.js for every roster state: ("roster") loading, ("failed"), ("manual") a swap was tried, () ready.
  window.renderLineupAdvisor = function (res, phase) {
    var host = $("#ss-lineup-advisor");
    if (!host) return;
    var token = lab.gate.begin();
    if (phase === "roster") { lab.version++; lab.res = null; lab.loading = false; lab.error = null; lab.previewed = false; lab.sel = null; }
    if (phase === "roster") return showSkeleton(host);
    if (phase === "failed" || lab.error) return hideHost(host);
    if (!lab.res) { showSkeleton(host); if (!lab.loading) fetchLab(); return; }
    if (phase === "manual") lab.previewed = false;
    var key = lab.res.week + "|" + lab.res.lineup.map(function (r) { return r.player_id || ""; }).join(",");
    var animate = shouldAnimate(lab.intro, key, reduced());
    var el;
    try { el = buildCard(lab.res, phase, animate); } catch (e) { if (window.console) console.error("Lab's Choice card", e); return hideHost(host); }   // never show a half-built card
    waitForImages(el.querySelectorAll("img"), 1500).then(function () {
      if (!lab.gate.valid(token)) return;                       // a newer render owns the host
      commit(host, el, animate, key);
    });
  };

  // Loads the picked recommendation or call into the one comparison card; only that card and the two lists change.
  function paintSel(scroll) {
    var host = $("#lc-h2h"), sel = lab.sel;
    if (!host || !sel || !lab.res) return window.renderLineupAdvisor();
    var item = sel.kind === "rec" ? lab.recs[sel.i] : lab.calls[sel.i];
    if (!item) return;
    host.innerHTML = cardHtml(item, sel.kind, lab.res);
    document.querySelectorAll("#ss-lineup-advisor [data-rec]").forEach(function (b) { var on = sel.kind === "rec" && +b.dataset.rec === sel.i; b.classList.toggle("on", on); b.setAttribute("aria-pressed", String(on)); });
    document.querySelectorAll("#ss-tough [data-tough]").forEach(function (b) { b.classList.toggle("on", sel.kind === "call" && +b.dataset.tough === sel.i); });
    if (scroll && sel.kind === "call") host.scrollIntoView({ behavior: reduced() ? "auto" : "smooth", block: "nearest" });
  }

  LabsChoice.rosterMap = rosterMap; LabsChoice.recommendations = recommendations; LabsChoice.toughCalls = toughCalls;
  LabsChoice.restored = function () { lab.previewed = false; };

  document.addEventListener("click", function (e) {
    var t = e.target && e.target.closest ? e.target : null;
    if (!t) return;
    var run = t.closest("#adv-run");
    if (run && run.closest("#ss-lineup-advisor")) {
      if (lab.previewed) { SSTeam.restore(); lab.previewed = false; }
      else if (lab.res && SSTeam.preview(lab.res)) lab.previewed = true;
      else { lab.res = null; lab.error = null; }              // roster changed under us: check again, silently
      lab.refocus = true;
      window.renderLineupAdvisor();
      return;
    }
    var cmp = t.closest(".lc-compare");
    if (cmp) { loadSuggestionIntoCompare(cmp.dataset.starter, cmp.dataset.bench); return; }
    var rec = t.closest("[data-rec]"), tough = t.closest("[data-tough]");
    if (rec || tough) {
      lab.sel = rec ? { kind: "rec", i: +rec.dataset.rec } : { kind: "call", i: +tough.dataset.tough };
      paintSel(true);
      return;
    }
    var sw = t.closest("[data-lc-swap]");
    if (sw && window.SSTeam) { SSTeam.previewSwap(sw.dataset.out, sw.dataset["in"]); return; }
    if (t.closest("[data-lc-see]")) { var hero = $("#ss-hero"); if (hero) hero.scrollIntoView({ behavior: reduced() ? "auto" : "smooth", block: "start" }); return; }
    if (t.closest("[data-lc-restore]") && window.SSTeam) { SSTeam.restore(); lab.previewed = false; window.renderLineupAdvisor(); }
  });
})();
