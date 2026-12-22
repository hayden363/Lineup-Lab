// Start/Sit comparison: the one card every start/sit decision uses (recommended changes, toughest calls, the manual
// "compare players" result). Answer first ("Start X over Y", how sure we are, up to 3 plain reasons), then a small
// side-by-side with the same rows in the same order, then everything deeper behind one closed "See the details".
// Pure helpers live on window.SSCompare (tested under node); the DOM part only needs the page's esc / headshotAttrs.
(function () {
  "use strict";

  function num(v) { return v == null || v === "" || isNaN(Number(v)) ? null : Number(v); }
  function first() { for (var i = 0; i < arguments.length; i++) { var n = num(arguments[i]); if (n != null) return n; } return null; }
  function d1(v) { return num(v) == null ? "—" : Number(v).toFixed(1); }
  function r1(v) { return Math.round(v * 10) / 10; }
  function wxWords(w) { return w.text.toLowerCase().replace(/°f/g, "°F"); }   // weather inside a sentence
  function esc(x) { return typeof window !== "undefined" && window.esc ? window.esc(x) : String(x == null ? "" : x).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function lastName(n) { var w = String(n || "").trim().split(/\s+/); return /^(jr\.?|sr\.?|ii|iii|iv)$/i.test(w[w.length - 1]) && w.length > 1 ? w[w.length - 2] : w[w.length - 1] || ""; }

  var MATCHUP_WORD = { soft: "Easy", average: "Average", tough: "Tough" };
  var MATCHUP_RANK = { soft: 2, average: 1, tough: 0 };
  var HEALTH_RANK = { "": 4, healthy: 4, questionable: 2, doubtful: 1, out: 0, ir: 0, pup: 0, sus: 0, na: 0, dnr: 0 };

  // ---- one player, whatever endpoint he came from (My Team row, /api/startsit row, Lab's Choice row) ----
  function weatherOf(p) {
    if (p.game_wx) {
      var g = p.game_wx;
      if (g.indoor) return { text: "Indoors", bad: false, indoor: true };
      var bits = [];
      if (num(g.temp) != null) bits.push(Math.round(g.temp) + "°F");
      if (num(g.wind) != null && g.wind >= 1) bits.push(Math.round(g.wind) + " mph wind");
      if (num(g.snow_cm) > 0) bits.push("snow"); else if (num(g.precip_mm) >= 1) bits.push("rain");
      return bits.length ? { text: bits.join(", "), bad: (num(g.wind) || 0) >= 15 || (num(g.temp) != null && g.temp <= 25) || (num(g.precip_mm) || 0) >= 1 || (num(g.snow_cm) || 0) > 0, indoor: false } : null;
    }
    var w = p.weather;
    if (!w) {
      var env = ((p.environment || {}).game) || {};
      if (env.roof === "dome" || env.roof === "closed") return { text: "Indoors", bad: false, indoor: true };
      w = env.weather;
    }
    if (!w) return null;
    if (w.label === "Indoors") return { text: "Indoors", bad: false, indoor: true };
    var parts = [];
    if (num(w.temp) != null) parts.push(Math.round(w.temp) + "°F");
    if (num(w.wind) != null && w.wind >= 1) parts.push(Math.round(w.wind) + " mph wind");
    if (!parts.length) return null;
    var lab = String(w.label || "");
    return { text: parts.join(", "), bad: (num(w.wind) || 0) >= 15 || (num(w.temp) != null && w.temp <= 25) || /rain|snow|storm|sleet|shower/i.test(lab), indoor: false };
  }

  function norm(p) {
    p = p || {};
    var o = p.outcomes || {}, inj = p.injury_status || (p.injury && p.injury.status) || null;
    var name = p.player_display_name || p.name || "";
    return {
      player_id: p.player_id, id: p.player_id, player_display_name: name, name: name,
      recent_team: p.recent_team || p.team || null, position: p.position || null, headshot_url: p.headshot_url || null,
      injury_status: inj, on_bye: !!p.on_bye, bye_week: p.bye_week, injury_factor: p.injury_factor, injury_sample_n: p.injury_sample_n, injury_body_part: p.injury_body_part,
      proj: num(p.PROJ) == null ? null : r1(num(p.PROJ)), lo: first(p.p10, p.floor, o.p10), hi: first(p.p90, p.ceiling, o.p90), avg: num(p.fpts_per_game),
      matchup: p.matchup_tag && MATCHUP_RANK[p.matchup_tag] != null ? p.matchup_tag : null,
      opponent: p.opponent || null, home: p.home, kickoff: p.kickoff || null, p_play: first(p.p_play, o.p_play),
      wx: weatherOf(p),
      mnote: (p.matchup_context && p.matchup_context.note) || null, inote: (p.injury_context && p.injury_context.note) || null,
      PROJ: num(p.PROJ) == null ? null : r1(num(p.PROJ)), player_obj: p
    };
  }

  function healthOf(s) {
    if (s.on_bye) return { text: "Bye week", rank: 0 };
    var st = s.injury_status ? String(s.injury_status) : "";
    var rank = HEALTH_RANK[st.toLowerCase()];
    if (rank == null) rank = 2;
    var text = st ? st.charAt(0).toUpperCase() + st.slice(1).toLowerCase() : "Healthy";
    if (s.p_play != null && s.p_play < 0.995 && rank > 0) { text += " · " + Math.round(s.p_play * 100) + "% to play"; rank = Math.min(rank, 3 + s.p_play - 1) ; }
    return { text: text, rank: rank };
  }

  function rangeText(s) { return s.lo == null || s.hi == null ? null : Math.round(s.lo) + " to " + Math.round(s.hi); }
  function matchupText(s) {
    if (!s.opponent) return s.on_bye ? "No game" : null;
    return (MATCHUP_WORD[s.matchup] || "Average") + " (" + (s.home === false ? "@" : "vs") + " " + s.opponent + ")";
  }

  // ---- how sure, in words and a number ----
  function sureWords(pct) { return pct == null ? null : pct >= 75 ? "Clear call" : pct >= 62 ? "Fairly clear" : pct >= 52 ? "Close call" : "Toss-up"; }

  // Up to 3 reasons that favor `a` (the pick) over `b`, in everyday words, and one thing that favors `b`.
  function reasons(a, b) {
    var why = [], ha = healthOf(a), hb = healthOf(b);
    var dProj = a.proj != null && b.proj != null ? r1(a.proj - b.proj) : null;
    var list = [];
    if (dProj != null && dProj >= 0.5) list.push([10, "Projected for " + d1(dProj) + " more points (" + d1(a.proj) + " vs " + d1(b.proj) + ")."]);
    if (a.matchup && b.matchup && MATCHUP_RANK[a.matchup] > MATCHUP_RANK[b.matchup]) list.push([8, "Easier matchup this week (" + MATCHUP_WORD[a.matchup].toLowerCase() + " vs " + MATCHUP_WORD[b.matchup].toLowerCase() + ")."]);
    if (ha.rank > hb.rank && (hb.rank < 4)) list.push([9, b.name + " is listed " + (b.on_bye ? "on a bye" : hb.text.toLowerCase()) + "; " + a.name + " is " + (ha.rank >= 4 ? "healthy" : ha.text.toLowerCase()) + "."]);
    if (a.wx && b.wx && !a.wx.bad && b.wx.bad) list.push([5, "Better weather: " + wxWords(a.wx) + " vs " + wxWords(b.wx) + "."]);
    if (a.lo != null && b.lo != null && a.lo - b.lo >= 1.5) list.push([6, "Safer floor: a bad week is still " + Math.round(a.lo) + " points, vs " + Math.round(b.lo) + "."]);
    if (a.avg != null && b.avg != null && a.avg - b.avg >= 1.5) list.push([4, "Scores more per game this season (" + d1(a.avg) + " vs " + d1(b.avg) + ")."]);
    list.sort(function (x, y) { return y[0] - x[0]; });
    why = list.slice(0, 3).map(function (x) { return x[1]; });
    var not = [];
    if (dProj != null && dProj <= -0.5) not.push([10, b.name + " is projected for " + d1(-dProj) + " more points (" + d1(b.proj) + " vs " + d1(a.proj) + ")."]);
    if (a.matchup && b.matchup && MATCHUP_RANK[b.matchup] > MATCHUP_RANK[a.matchup]) not.push([8, b.name + " has the easier matchup."]);
    if (hb.rank > ha.rank && ha.rank < 4) not.push([9, a.name + " is listed " + ha.text.toLowerCase() + "."]);
    if (b.wx && a.wx && !b.wx.bad && a.wx.bad) not.push([5, "The weather is worse for " + a.name + " (" + wxWords(a.wx) + ")."]);
    if (a.hi != null && b.hi != null && b.hi - a.hi >= 2) not.push([6, b.name + " has the bigger upside: a big week is " + Math.round(b.hi) + " points, vs " + Math.round(a.hi) + "."]);
    if (a.avg != null && b.avg != null && b.avg - a.avg >= 1.5) not.push([4, b.name + " averages more per game (" + d1(b.avg) + " vs " + d1(a.avg) + ")."]);
    not.sort(function (x, y) { return y[0] - x[0]; });
    return { why: why, whyNot: not.length ? not[0][1] : null };
  }

  // The sentence under the headline. `pct` = chance the pick outscores the other (0 to 100) when we know it.
  function sureLine(a, b, pct, gain) {
    if (gain != null && gain < -0.05) {
      return "Picked for your chance to win, not for points: " + b.name + " is projected " + d1(-gain) + " higher, but " + a.name + " gives your whole lineup the better shot this week." +
        (pct != null ? " Head to head, " + a.name + " outscores " + b.name + " in " + Math.round(pct) + "% of simulated weeks." : "");
    }
    if (pct != null) return sureWords(pct) + ": " + a.name + " outscores " + b.name + " in " + Math.round(pct) + "% of simulated weeks.";
    if (gain != null && gain > 0.05) return a.name + " is projected for " + d1(gain) + " more points.";
    return "These two are projected about the same.";
  }

  // The side-by-side rows, same order for everyone. `win` is the index of the better side (or -1).
  function rows(sides) {
    var out = [];
    function best(vals, higher) {
      var ok = vals.map(function (v) { return v == null ? null : v; });
      var top = null, idx = -1, tie = false;
      ok.forEach(function (v, i) { if (v == null) return; if (top == null || (higher ? v > top + 1e-9 : v < top - 1e-9)) { top = v; idx = i; tie = false; } else if (Math.abs(v - top) < 1e-9) tie = true; });
      return tie ? -1 : idx;
    }
    var proj = sides.map(function (s) { return s.proj; });
    out.push({ label: "Projected points", cells: sides.map(function (s) { return d1(s.proj); }), win: best(proj, true) });
    var rng = sides.map(rangeText);
    if (rng.some(function (x) { return x != null; })) out.push({ label: "Likely range", cells: rng.map(function (x) { return x == null ? "—" : x; }), win: best(sides.map(function (s) { return s.lo != null && s.hi != null ? s.lo + s.hi : null; }), true) });
    var av = sides.map(function (s) { return s.avg; });
    if (av.some(function (x) { return x != null; })) out.push({ label: "Season average", cells: av.map(function (x) { return x == null ? "—" : d1(x) + " per game"; }), win: best(av, true) });
    out.push({ label: "Matchup", cells: sides.map(function (s) { return matchupText(s) || "—"; }), win: best(sides.map(function (s) { return s.opponent && s.matchup ? MATCHUP_RANK[s.matchup] : null; }), true) });
    out.push({ label: "Health", cells: sides.map(function (s) { return healthOf(s).text; }), win: best(sides.map(function (s) { return healthOf(s).rank; }), true) });
    if (sides.some(function (s) { return s.wx; })) out.push({ label: "Weather", cells: sides.map(function (s) { return s.wx ? s.wx.text : "—"; }), win: sides.length === 2 && sides[0].wx && sides[1].wx && sides[0].wx.bad !== sides[1].wx.bad ? (sides[0].wx.bad ? 1 : 0) : -1 });
    return out;
  }

  // What a swap is worth: the difference of the two projections as they are shown (one decimal), so it always adds up.
  function gainOf(inn, out) { return inn.proj == null || out.proj == null ? null : r1(inn.proj - out.proj); }

  // Rank toss-ups: for any list of players the pick is the higher projection; the "over" is the runner-up.
  function order(sides) { return sides.slice().sort(function (a, b) { return (b.proj == null ? -1e9 : b.proj) - (a.proj == null ? -1e9 : a.proj); }); }

  // The notes the other agent adds to a player's payload: one small muted line each, nothing when absent.
  function notesOf(s) {
    var o = [];
    if (s.mnote) o.push(String(s.mnote));
    if (s.inote) o.push(String(s.inote));
    return o;
  }
  function notesHtml(p) {
    var s = p && p.proj !== undefined && p.mnote !== undefined ? p : norm(p);
    return notesOf(s).map(function (t) { return '<p class="sc-note">' + esc(t) + "</p>"; }).join("");
  }

  var SSCompare = { norm: norm, healthOf: healthOf, rangeText: rangeText, matchupText: matchupText, sureWords: sureWords, reasons: reasons, sureLine: sureLine,
    rows: rows, gainOf: gainOf, order: order, notesOf: notesOf, notesHtml: notesHtml, weatherOf: weatherOf, lastName: lastName };
  if (typeof window !== "undefined") window.SSCompare = SSCompare;
  if (typeof module !== "undefined") module.exports = SSCompare;
  if (typeof document === "undefined" || typeof window === "undefined" || !window.document.getElementById) return;

  // -------------------------------------------------------------- browser ----
  // Name, team, injury tag on one line. In the narrow phone cards a long name (or one with an injury tag) has a short form
  // ("B. Young") that takes over when the card is too narrow for the full name.
  function nameLine(s) {
    var parts = String(s.name || "").trim().split(/\s+/), short = parts.length > 1 ? parts[0].charAt(0) + ". " + parts.slice(1).join(" ") : s.name;
    var flagged = !!(s.injury_status && !/^healthy$/i.test(s.injury_status)) || String(s.name || "").length > 13;
    var team = s.recent_team ? '<span class="pn-team" data-team-page="' + esc(s.recent_team) + '" role="link" tabindex="0">' + esc(s.recent_team) + "</span>" : "";
    var flags = typeof window.statusFlagsHtml === "function" ? window.statusFlagsHtml(s.player_obj || s) : "";
    return '<span class="pn-line' + (flagged ? " tight" : "") + '"><span class="pn-name"><span class="n-full">' + esc(s.name) + '</span><span class="n-short" aria-hidden="true">' + esc(short) + "</span></span>" + team + flags + "</span>";
  }
  function face(s) { return '<img class="sc-face" ' + (window.headshotAttrs ? window.headshotAttrs({ headshot_url: s.headshot_url, player_display_name: s.name }) : "") + ' alt="">'; }
  function gameText(s) {
    if (s.on_bye) return "Bye week";
    if (!s.opponent) return "No game this week";
    var when = s.kickoff && window.gameKickoffLabel ? window.gameKickoffLabel(s.kickoff) : "";
    return (when ? when + " " : "") + (s.home === false ? "@" : "vs") + " " + s.opponent;
  }

  // The matchup and injury notes, full width under the reasons, each starting with the player's last name.
  function cardNote(s) {
    return [s.mnote, s.inote].filter(Boolean).map(function (t) { return '<p class="sc-note"><b>' + esc(lastName(s.name)) + ":</b> " + esc(t) + "</p>"; }).join("");
  }

  function sideHtml(s, role, i) {
    return '<div class="sc-side ' + role + '" data-pid="' + esc(s.id) + '">' +
      (role === "start" ? '<span class="sc-tag">START</span>' : role === "sit" ? '<span class="sc-tag">SIT</span>' : "") + face(s) +
      '<div class="sc-who">' + nameLine(s) + '<span class="sc-game">' + esc(gameText(s)) + "</span></div>" +
      '<div class="sc-big"><b>' + d1(s.proj) + "</b><small>projected</small></div></div>";
  }

  // opts: {kind, kicker, sides: [raw players, the pick first], pct, gain, actionHtml, detailsHtml, headline}
  function html(opts) {
    var sides = opts.sides.map(norm), a = sides[0], b = sides[1];
    var gain = opts.gain != null ? opts.gain : gainOf(a, b);
    var why = reasons(a, b);
    var over = sides.slice(1).map(function (s) { return s.name; });
    var head = opts.headline || ("Start " + a.name + " over " + over.join(" and "));
    var tbl = rows(sides);
    var table = '<table class="sc-table"><thead><tr><th scope="col"><span class="sr-only">Stat</span></th>' + sides.map(function (s, i) { return '<th scope="col" class="' + (i === 0 ? "start" : "sit") + '">' + esc(lastName(s.name)) + "</th>"; }).join("") + "</tr></thead><tbody>" +
      tbl.map(function (r) { return "<tr><th scope=\"row\">" + esc(r.label) + "</th>" + r.cells.map(function (c, i) { return '<td class="' + (r.win === i ? "win" : "") + '">' + esc(c) + "</td>"; }).join("") + "</tr>"; }).join("") + "</tbody></table>";
    return '<section class="sc-card" data-kind="' + esc(opts.kind || "compare") + '" data-pick="' + esc(a.id) + '" data-over="' + esc(b.id) + '">' +
      '<div class="sc-kicker">' + esc(opts.kicker || "") + "</div>" +
      '<h3 class="sc-headline">' + esc(head) + "</h3>" +
      '<p class="sc-sure">' + esc(opts.sure || sureLine(a, b, opts.pct, gain)) + "</p>" +
      '<div class="sc-vs">' + sideHtml(a, "start") + '<span class="sc-vsbadge">VS</span>' + sides.slice(1).map(function (s) { return sideHtml(s, "sit"); }).join("") + "</div>" +
      (why.why.length ? '<ul class="sc-why">' + why.why.map(function (t) { return "<li>" + esc(t) + "</li>"; }).join("") + "</ul>" : "") +
      sides.map(cardNote).join("") +
      (why.whyNot ? '<p class="sc-whynot"><b>Why you might not:</b> ' + esc(why.whyNot) + "</p>" : "") +
      table + (opts.actionHtml ? '<div class="sc-actions">' + opts.actionHtml + "</div>" : "") +
      (opts.detailsHtml ? '<details class="sc-more"><summary>See the details</summary><div class="sc-more-body">' + opts.detailsHtml + "</div></details>" : "") +
      "</section>";
  }
  SSCompare.html = html;
})();
