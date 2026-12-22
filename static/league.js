// My League tab. Four views, each opening with a plain answer to the question it is for:
//   Standings  am I making the playoffs?   the table with playoff odds, then the bracket
//   Teams      who is actually good?       power rankings; a team opens to its roster, strengths and weak spots
//   Activity   what happened?              trades, adds and drops, and who won each trade
//   This week  what is on the line?        this week's games and stakes, then the recap of any scored week
// Loaded after app.js, so api(), esc(), state, activeTeam() and switchTab() are in scope. One request
// (GET /api/league/overview, engine/my_league.py) feeds them all; This week adds My Team's own payload for its projections.
// ?tab=league&view=<name> or LeagueTab.open(name) opens a view; the seven older names still work. Every API string goes
// through esc() before innerHTML.
// Motion is CSS transform/opacity plus a requestAnimationFrame count-up, starts when a card scrolls into view, and is skipped
// entirely under prefers-reduced-motion (the final numbers are simply drawn).
(function () {
  "use strict";

  var LG = { data: null, leagueKey: null, view: "standings", team: null, week: null, feed: "all", loading: false, error: null, games: null, gamesKey: null, jump: null };
  var VIEWS = [["standings", "Standings"], ["teams", "Teams"], ["activity", "Activity"], ["week", "This week"]];
  // Where each older section went: [view, activity filter, section to scroll to]
  var ALIAS = { playoffs: ["standings", null, "lg-playoffs"], bracket: ["standings", null, "lg-playoffs"], power: ["teams"], lookback: ["activity", "graded"], trades: ["activity", "trades"], recap: ["week", null, "lg-recap"] };

  // ---------------------------------------------------------------- pure ----
  function resolve(name) {
    var a = Object.prototype.hasOwnProperty.call(ALIAS, name) ? ALIAS[name] : [name];
    var known = VIEWS.some(function (v) { return v[0] === a[0]; });
    return { view: known ? a[0] : "standings", feed: a[1] || null, jump: a[2] || null };
  }
  function ord(n) { var t = n % 100, u = n % 10; return n + (t > 10 && t < 14 ? "th" : u === 1 ? "st" : u === 2 ? "nd" : u === 3 ? "rd" : "th"); }
  function plural(n, w) { return n + " " + w + (n === 1 ? "" : "s"); }
  // Odds as a person says them. Only a proven clinch or elimination reads as 100 or 0.
  function oddsText(p, clinch) {
    if (clinch === "clinched") return "100%";
    if (clinch === "eliminated") return "0%";
    if (num(p) == null) return null;
    return p < 0.01 ? "<1%" : p > 0.99 ? ">99%" : Math.round(p * 100) + "%";
  }

  function oddsTone(p) { return p >= 0.65 ? "in" : p >= 0.3 ? "bubble" : "out"; }

  // "Am I making the playoffs?" -> {tone, big, unit, head, line}
  function playoffAnswer(d) {
    var s = d.standings || {}, rows = s.rows || [], n = s.playoff_teams, w = d.week || {};
    var r = rows.filter(function (x) { return Number(x.roster_id) === Number(d.my_roster_id); })[0];
    if (!r || !n) return null;
    var left = r.rem, last = rows[n - 1], next = rows[n], in_ = r.rank <= n;
    if (n >= rows.length) return { tone: "in", head: "You're in", line: "Every team makes the playoffs here. You're the " + ord(r.rank) + " seed" + (left === 0 ? "." : " today.") };
    var gb = r.games_back;
    var gap = in_ ? (next ? (r.wins + r.ties / 2) - (next.wins + next.ties / 2) : null) : gb;
    if (left === 0) {
      return in_ ? { tone: "in", head: "You made the playoffs", line: "You finished as the " + ord(r.rank) + " seed at " + rec(r) + "." }
        : { tone: "out", head: "You missed the playoffs", line: "You finished " + ord(r.rank) + " at " + rec(r) + (gb ? ", " + plural(gb, "game") + " back." : ", level on wins and behind on points.") };
    }
    if (r.clinch === "clinched") return { tone: "in", head: "You're in", line: "You've clinched a playoff spot. " + ord(r.rank) + " seed today with " + plural(left, "game") + " left." };
    if (r.clinch === "eliminated") return { tone: "out", head: "You're out", line: "The " + plural(left, "game") + " left can't get you into the top " + n + "." };
    var where = in_ ? "You hold the " + ord(r.rank) + " of " + n + " spots, " + (gap ? plural(gap, "game") + " clear of " + next.name : "ahead of " + next.name + " on points only")
      : "You're " + ord(r.rank) + ", " + (gap ? plural(gap, "game") + " behind " + last.name : "behind " + last.name + " on points only") + " for the last spot";
    var o = num(r.odds);
    return { tone: o != null ? oddsTone(o) : r.status || "bubble", big: oddsText(o, null),
      head: o == null ? (in_ ? "In, as it stands" : "Out, as it stands") : o >= 0.9 ? "Almost certainly in" : o >= 0.65 ? "Likely in" : o >= 0.55 ? "Better than even" : o >= 0.45 ? "A coin flip" : o >= 0.2 ? "Work to do" : "A long shot",
      line: where + (left != null ? ", with " + plural(left, "game") + " left." : ".") };
  }
  function rec(r) { return r.wins + "-" + r.losses + (r.ties ? "-" + r.ties : ""); }

  // "Who is actually good?" The best roster, then the team whose record tells the biggest lie.
  function powerAnswer(d) {
    var p = (d.power || {}).rows || [], seat = {};
    ((d.standings || {}).rows || []).forEach(function (r) { seat[r.roster_id] = r.rank; });
    if (!p.length || !seat[p[0].roster_id]) return null;
    var who = function (r) { return Number(r.roster_id) === Number(d.my_roster_id) ? "You" : r.name; };
    var mine = p.filter(function (r) { return Number(r.roster_id) === Number(d.my_roster_id); })[0], bits = [];
    if (mine && mine !== p[0]) bits.push("You're " + ord(mine.rank) + " of " + p.length + ".");
    var off = p.slice().map(function (r) { return { r: r, by: seat[r.roster_id] - r.rank }; }).sort(function (a, b) { return Math.abs(b.by) - Math.abs(a.by); })[0];
    if (off && Math.abs(off.by) >= 2) {
      var you = who(off.r) === "You";
      bits.push(who(off.r) + (you ? " are " : " is ") + (off.by > 0 ? "better" : "worse") + " than " + (you ? "your" : "their") + " record: " + ord(seat[off.r.roster_id]) + " in the standings, " + ord(off.r.rank) + " in power.");
    }
    return { tone: mine && mine.rank <= Math.ceil(p.length / 3) ? "in" : "", head: (who(p[0]) === "You" ? "You have" : p[0].name + " has") + " the strongest team", line: bits.join(" ") || "Power and the standings agree right now." };
  }

  // "What happened?" The season's count and the trade that worked out best.
  function activityAnswer(d) {
    var a = d.activity || {}, h = d.hindsight || {}, t = 0, m = 0, best = null;
    (a.items || []).forEach(function (x) { if (x.kind === "trade") t++; else m++; });
    if (!t && !m) return null;
    (h.trades || []).forEach(function (x) { (x.sides || []).forEach(function (s) { if (num(s.net_points) > 0 && (!best || s.net_points > best.net_points)) best = s; }); });
    var full = (a.items || []).length >= 80;      // the feed holds the newest 80
    return { tone: "", head: (full ? "Latest: " : "") + [t ? plural(t, "trade") : "", m ? plural(m, "add and drop").replace("add and drops", "adds and drops") : ""].filter(Boolean).join(", "),
      line: best ? "Best trade so far: " + (Number(best.roster_id) === Number(d.my_roster_id) ? "yours" : best.team + "'s") + ", " + sgn(best.net_points) + " points since the deal." : "" };
  }

  // "What is on the line this week?" from the simulated split on my next game.
  function stakesAnswer(d) {
    var st = d.stakes, r = ((d.standings || {}).rows || []).filter(function (x) { return Number(x.roster_id) === Number(d.my_roster_id); })[0];
    if (!st || !r) return null;
    var g = st.games.filter(function (p) { return p.map(Number).indexOf(Number(d.my_roster_id)) >= 0; })[0];
    if (!g) return null;
    var opp = d.standings.rows.filter(function (x) { return Number(x.roster_id) === Number(Number(g[0]) === Number(d.my_roster_id) ? g[1] : g[0]); })[0];
    var vs = "Week " + st.week + (opp ? " vs " + opp.name : "");
    if (r.clinch) return { tone: r.clinch === "clinched" ? "in" : "out", head: vs, line: r.clinch === "clinched" ? "You're already in. This one is for seeding." : "You can't make the playoffs any more. You can still ruin someone's season." };
    if (r.if_win == null || r.if_lose == null) return null;
    return { tone: "", head: vs, win: oddsText(r.if_win), lose: oddsText(r.if_lose), swing: Math.round((r.if_win - r.if_lose) * 100), line: "" };
  }

  function num(v) { return v == null || v === "" || isNaN(Number(v)) ? null : Number(v); }
  function d1(v) { return num(v) == null ? "—" : Number(v).toFixed(1); }
  function d2(v) { return num(v) == null ? "—" : Number(v).toFixed(2); }
  function sgn(v, d) { var n = num(v); return n == null ? "—" : (n > 0 ? "+" : n < 0 ? "−" : "") + Math.abs(n).toFixed(d == null ? 1 : d); }
  function gradeClass(g) { return !g ? "none" : g.charAt(0) === "A" ? "a" : g.charAt(0) === "B" ? "b" : g.charAt(0) === "C" ? "c" : "d"; }
  function initials(name) { return String(name || "?").replace(/[^A-Za-z0-9 ]/g, "").split(/\s+/).filter(Boolean).slice(0, 2).map(function (w) { return w.charAt(0).toUpperCase(); }).join("") || "?"; }
  function roundName(i, round, total) {
    var real = round.filter(function (m) { return m.b; }).length;
    if (i === total - 1) return "Championship";
    if (i === 0 && real < round.length) return "Wild card round";
    var left = round.length;
    return left === 2 ? "Semifinals" : left === 4 ? "Quarterfinals" : "Round " + (i + 1);
  }
  function weekText(w) { return w == null ? "" : "Wk " + w; }
  function streakClass(s) { return !s ? "" : /W$/.test(s) ? "up" : /L$/.test(s) ? "down" : ""; }

  // ---------------------------------------------------------------- dom ----
  var root = function () { return document.getElementById("league-root"); };
  function reduced() { return !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches); }
  function av(url, name, cls) {
    var c = "lg-av " + (cls || "");
    return url ? '<img class="' + c + '" src="' + esc(url) + '" alt="" loading="lazy" referrerpolicy="no-referrer" data-ini="' + esc(initials(name)) + '">'
      : '<span class="' + c + ' lg-av-ini" aria-hidden="true">' + esc(initials(name)) + "</span>";
  }
  function count(v, dec) { return '<b class="lg-count" data-to="' + (num(v) == null ? "" : Number(v)) + '" data-dec="' + (dec == null ? 1 : dec) + '">' + (dec === 0 ? (num(v) == null ? "—" : Math.round(v)) : d1(v)) + "</b>"; }
  function gradeBadge(g, delay) {
    return g ? '<span class="lg-grade lg-reveal-x g-' + gradeClass(g) + '" style="--gd:' + (delay || 0) + 'ms" title="Lineup Lab grade"><i class="lg-grade-wipe"></i><b>' + esc(g) + "</b></span>"
      : '<span class="lg-grade g-none" title="Not enough to grade yet"><b>—</b></span>';
  }
  function empty(reason) { return '<div class="lg-empty"><div class="lg-empty-ico" aria-hidden="true">◌</div><p>' + esc(reason || "Nothing to show yet.") + "</p></div>"; }
  function note(t) { return t ? '<p class="lg-note">' + esc(t) + "</p>" : ""; }
  function me(id) { return LG.data && LG.data.my_roster_id != null && Number(LG.data.my_roster_id) === Number(id); }
  function youTag(id) { return me(id) ? '<span class="lg-you">YOU</span>' : ""; }
  function answer(a) {
    if (!a) return "";
    return '<div class="lg-answer ' + (a.tone || "") + '">' + (a.big ? '<div class="lg-answer-big"><b>' + esc(a.big) + "</b><small>to make it</small></div>" : "") +
      '<div class="lg-answer-t"><b>' + esc(a.head) + "</b>" + (a.line ? "<p>" + esc(a.line) + "</p>" : "") + "</div></div>";
  }

  // -------------------------------------------------------------- views ----
  function standingsView(d) {
    var s = d.standings;
    if (!s || !s.available) return empty(s && s.reason);
    var n = s.playoff_teams, rows = s.rows, html = [], odds = rows.some(function (r) { return num(r.odds) != null; });
    rows.forEach(function (r, i) {
      if (n && i === n) html.push('<div class="lg-line" role="separator" aria-label="Playoff line"><i></i><span>PLAYOFF LINE · top ' + n + " make it</span><i></i></div>");
      html.push(
        '<div class="lg-row ' + (me(r.roster_id) ? "me " : "") + (r.clinch ? (r.clinch === "clinched" ? "in" : "out") : odds && num(r.odds) != null ? oddsTone(r.odds) : r.status || "") + '" style="--i:' + i + '">' +
        '<span class="lg-rank">' + r.rank + "</span>" + av(r.avatar, r.name) +
        '<div class="lg-who"><b class="lg-name">' + esc(r.name) + "</b>" + youTag(r.roster_id) +
        '<span class="lg-sub">' + (r.owner ? esc(r.owner) + " · " : "") + "PF " + count(r.pf, 1) + " · PA " + d1(r.pa) + "</span></div>" +
        '<div class="lg-rec"><b>' + r.wins + "-" + r.losses + (r.ties ? "-" + r.ties : "") + "</b>" +
        '<span class="lg-tags">' + (r.streak ? '<em class="lg-streak ' + streakClass(r.streak) + '">' + esc(r.streak) + "</em>" : "") +
        (r.clinch ? '<em class="lg-clinch ' + r.clinch + '">' + (r.clinch === "clinched" ? "CLINCHED" : "ELIMINATED") + "</em>"
          : odds && num(r.odds) != null ? '<em class="lg-chip ' + oddsTone(r.odds) + '">' + esc(oddsText(r.odds)) + " odds</em>"
          : r.status ? '<em class="lg-chip ' + r.status + '">' + r.status.toUpperCase() + "</em>" : "") + "</span></div></div>");
    });
    var over = rows.length && rows[0].rem === 0;
    return answer(playoffAnswer(d)) + '<div class="lg-list">' + html.join("") + "</div>" + note(s.note || "") +
      note("Order is record, then points scored. " + (over ? "" : "CLINCHED and ELIMINATED only appear when the games left prove it. " + (odds ? "" : n ? "BUBBLE means within a game of the line. " : "")) + (s.odds_note || "")) +
      '<div id="lg-playoffs">' + playoffsView(d) + "</div>";
  }

  function sideLabel(side, standings) {
    if (!side) return '<div class="lg-slot bye-open">—</div>';
    if (side.winner_of) return '<div class="lg-slot tbd"><span class="lg-seed">?</span><span class="lg-slot-name">Winner of game ' + (side.winner_of[1] + 1) + "</span></div>";
    var t = (standings || []).filter(function (r) { return r.rank === side.seed; })[0] || {};
    return '<div class="lg-slot ' + (me(t.roster_id) ? "me" : "") + '"><span class="lg-seed">' + side.seed + "</span>" + av(t.avatar, t.name, "sm") +
      '<span class="lg-slot-name">' + esc(t.name || "Seed " + side.seed) + "</span>" + (side.bye ? '<em class="lg-bye">BYE</em>' : "") +
      '<span class="lg-slot-rec">' + esc(t.record || "") + "</span>" +
      (t.clinch ? '<em class="lg-clinch ' + t.clinch + '">' + (t.clinch === "clinched" ? "IN" : "OUT") + "</em>" : "") + "</div>";
  }

  function playoffsView(d) {
    var p = d.playoffs;
    if (!p || !p.available) return "";        // the standings note already says why there is no line
    var done = p.weeks_left === 0;
    var rows = (d.standings.rows || []).map(function (r) { return { rank: r.rank, roster_id: r.roster_id, name: r.name, avatar: r.avatar, record: r.wins + "-" + r.losses + (r.ties ? "-" + r.ties : ""), clinch: r.clinch }; });
    var h = ['<div class="lg-sec-title">' + (done ? "The bracket" : "If the playoffs started today") + ' <small>' + p.playoff_teams + " teams make it" + (p.weeks_left ? ", " + plural(p.weeks_left, "week") + " left" : "") + '</small></div><div class="pb-entry-slot" id="lg-real-bracket"></div><div id="lg-seeds"><div class="lg-bracket">'];
    p.bracket.forEach(function (round, ri) {
      h.push('<div class="lg-round" style="--r:' + ri + '"><div class="lg-round-title">' + esc(roundName(ri, round, p.bracket.length)) + "</div>");
      round.forEach(function (m, mi) {
        if (!m.b && ri === 0) {
          h.push('<div class="lg-match bye" style="--m:' + mi + '">' + sideLabel(Object.assign({ bye: true }, m.a), rows) + "</div>");
          return;
        }
        h.push('<div class="lg-match" style="--m:' + mi + '"><i class="lg-wire"></i>' + sideLabel(m.a, rows) + '<div class="lg-vs">vs</div>' + sideLabel(m.b, rows) + "</div>");
      });
      h.push("</div>");
    });
    h.push("</div>");
    // The teams themselves are in the table right above; what it doesn't say is how far back each one is.
    if (p.bubble && p.bubble.length) {
      h.push(note("Just outside: " + p.bubble.map(function (b) {
        return b.name + (b.clinch === "eliminated" ? ", eliminated" : b.games_back == null ? "" : b.games_back === 0 ? ", level on wins" : ", " + plural(b.games_back, "game") + " back");
      }).join("; ") + "."));
    }
    return h.join("") + note(p.note + " The bracket is a fixed one with no re-seeding; top seeds skip round one when the field isn't a power of two.") + "</div>";
  }

  function teamsView(d) {
    var t = d.teams, p = d.power;
    var byId = {};
    (t && t.available ? t.rows : []).forEach(function (r) { byId[r.roster_id] = r; });
    var sel = LG.team != null ? byId[LG.team] : null;
    if (sel) return teamView(d, sel);
    if (!p || !p.available) return empty((p && p.reason) || (t && t.reason));
    var top = Math.max.apply(null, p.rows.map(function (r) { return r.score || 0; })) || 1;
    return answer(powerAnswer(d)) + '<div class="lg-list">' + p.rows.map(function (r, i) {
      var mv = r.move, k = byId[r.roster_id];
      var arrow = !p.has_movement || !mv ? "" : mv > 0 ? '<span class="lg-move up" title="Up from last week">▲ ' + mv + "</span>" : '<span class="lg-move down" title="Down from last week">▼ ' + Math.abs(mv) + "</span>";
      var pips = (r.form || "").split("").map(function (c) { return '<i class="lg-pip ' + c + '"></i>'; }).join("");
      var tags = !k ? "" : k.strong.map(function (x) { return '<em class="lg-chip in">' + esc(x) + " strong</em>"; }).concat(k.weak.map(function (x) { return '<em class="lg-chip out">' + esc(x) + " thin</em>"; })).join("");
      var inner = '<span class="lg-rank big">' + r.rank + "</span>" + av(r.avatar, r.name) +
        '<div class="lg-who"><b class="lg-name">' + esc(r.name) + "</b>" + youTag(r.roster_id) + arrow +
        '<span class="lg-bar"><i style="--w:' + Math.max(4, Math.round((r.score || 0) / top * 100)) + '%"></i></span>' +
        '<span class="lg-sub">' + esc(r.record) + (pips ? ' <span class="lg-pips" title="Last ' + r.form.length + ' results, newest last">' + pips + "</span>" : "") + " <span class=\"lg-keep\">lineup " + d1(r.strength) + " · scores " + d1(r.pf_pg) + "</span></span>" +
        (tags ? '<span class="lg-traits">' + tags + "</span>" : "") + "</div>" +
        '<div class="lg-rec"><b>' + count(r.score, 0) + '</b><span class="lg-tags"><em class="lg-sub-tag">power</em></span></div>';
      var cls = "lg-row " + (me(r.roster_id) ? "me " : "");
      return k ? '<button class="' + cls + 'lg-tap" style="--i:' + i + '" data-team="' + r.roster_id + '">' + inner + '<span class="lg-go" aria-hidden="true">›</span></button>' : '<div class="' + cls + '" style="--i:' + i + '">' + inner + "</div>";
    }).join("") + "</div>" + note("Lineup is the best legal lineup's projected points a game; scores is points a game so far. " + (p.note || ""));
  }

  function teamView(d, sel) {
    var t = d.teams, pow = ((d.power || {}).rows || []).filter(function (r) { return r.roster_id === sel.roster_id; })[0];
    var maxPts = Math.max.apply(null, ["QB", "RB", "WR", "TE"].map(function (k) { var g = sel.groups[k]; return Math.max(g.pts || 0, g.avg || 0); })) || 1;
    var groups = ["QB", "RB", "WR", "TE"].map(function (k, i) {
      var g = sel.groups[k];
      return '<div class="lg-grp ' + (g.label || "") + '" style="--i:' + i + '"><b>' + k + '</b><span class="lg-grp-bar"><i style="--w:' + Math.round((g.pts || 0) / maxPts * 100) + '%"></i><u style="--w:' + Math.round((g.avg || 0) / maxPts * 100) + '%"></u></span>' +
        '<span class="lg-grp-n">' + d1(g.pts) + '</span><em class="lg-grp-d">' + (g.delta_pct == null ? "—" : (g.delta_pct > 0 ? "+" : g.delta_pct < 0 ? "−" : "") + Math.abs(g.delta_pct) + "%") + "</em></div>";
    }).join("");
    var player = function (c) {
      return '<li class="lg-pl">' + (c.slot ? '<span class="lg-slotname">' + esc(slotLabel({ slot: c.slot })) + "</span>" : "") +
        '<span class="lg-pl-name"><b>' + esc(c.name) + "</b><small>" + esc([c.position, c.team].filter(Boolean).join(" · ")) + (c.injury ? ' · <span class="lg-inj">' + esc(c.injury) + "</span>" : "") + "</small></span>" +
        '<span class="lg-pl-proj">' + (c.proj == null ? "—" : d1(c.proj)) + "<small>proj</small></span></li>";
    };
    return '<button class="lg-back" data-back="1">‹ All teams</button><div class="lg-team-head">' + av(sel.avatar, sel.name, "lg") + '<div><h2>' + esc(sel.name) + " " + youTag(sel.roster_id) + "</h2><p>" + esc(sel.record) + " · " + ord(sel.rank) + " in the standings" + (pow && pow.rank ? " · " + ord(pow.rank) + " in power" : "") + "</p></div></div>" +
      '<div class="lg-sec-title">Strengths and weak spots <small>best players vs league average</small></div><div class="lg-groups">' + groups + "</div>" +
      (sel.strong.length || sel.weak.length ? '<p class="lg-verdict">' + (sel.strong.length ? "Strong at " + esc(sel.strong.join(", ")) + ". " : "") + (sel.weak.length ? "Thin at " + esc(sel.weak.join(", ")) + "." : "") + "</p>" : "") +
      (sel.starters.length ? '<div class="lg-sec-title">Starters</div><ul class="lg-plist">' + sel.starters.map(player).join("") + "</ul>" : "") +
      '<div class="lg-sec-title">' + (sel.starters.length ? "Bench" : "Roster, best first") + "</div><ul class=\"lg-plist\">" + sel.bench.map(player).join("") + "</ul>" +
      (sel.injured_reserve.length ? '<div class="lg-sec-title">Injured reserve</div><ul class="lg-plist">' + sel.injured_reserve.map(player).join("") + "</ul>" : "") + note(t.note);
  }

  function nameList(items) { return items.length ? items.map(function (i) { return "<b>" + esc(i.name) + "</b>"; }).join(", ") : "<em>nothing</em>"; }

  function activityView(d) {
    var a = d.activity, h = d.hindsight, graded = h && h.available && h.trades.length;
    if ((!a || !a.available) && !graded) return empty(a && a.reason);
    var items = a.items.filter(function (x) { return LG.feed === "all" || (LG.feed === "trades" ? x.kind === "trade" : x.kind === "move"); });
    var pills = [["all", "All"], ["trades", "Trades"], ["moves", "Adds & drops"], ["graded", "Who won each trade"]].map(function (p) { return '<button class="lg-pill ' + (LG.feed === p[0] ? "on" : "") + '" data-feed="' + p[0] + '">' + p[1] + "</button>"; }).join("");
    var top = answer(activityAnswer(d)) + '<div class="lg-pills">' + pills + "</div>";
    if (LG.feed === "graded") return top + lookbackView(d);
    var cards = items.map(function (x, i) {
      if (x.kind === "trade") {
        return '<article class="lg-card lg-reveal" style="--i:' + (i % 8) + '"><header><span class="lg-kind trade">TRADE</span><span class="lg-wk">' + weekText(x.week) + "</span></header><div class=\"lg-sides\">" +
          x.sides.map(function (s, si) {
            return '<div class="lg-side ' + (me(s.roster_id) ? "me" : "") + '"><div class="lg-side-top"><b>' + esc(s.team) + "</b>" + gradeBadge(s.grade, 250 + si * 220) + '</div><p><span class="lg-get">gets</span> ' + nameList(s.receives) +
              '</p><p><span class="lg-give">gives</span> ' + nameList(s.gives) + "</p></div>";
          }).join("") + "</div></article>";
      }
      return '<article class="lg-card lg-reveal" style="--i:' + (i % 8) + '"><header><span class="lg-kind move">' + (x.method === "waiver" ? "WAIVER" : "FREE AGENT") + '</span><span class="lg-wk">' + weekText(x.week) + (x.bid != null ? " · $" + esc(x.bid) : "") + "</span></header>" +
        '<div class="lg-side ' + (me(x.roster_id) ? "me" : "") + '"><div class="lg-side-top"><b>' + esc(x.team) + "</b>" + gradeBadge(x.grade, 250) + "</div>" +
        (x.added.length ? '<p><span class="lg-get">adds</span> ' + x.added.map(function (p) { return "<b>" + esc(p.name) + "</b> <small>" + esc(p.position || "") + (p.proj != null ? " · " + d1(p.proj) + " proj" : "") + "</small>"; }).join(", ") + "</p>" : "") +
        (x.dropped.length ? '<p><span class="lg-give">drops</span> ' + x.dropped.map(function (p) { return "<b>" + esc(p.name) + "</b> <small>" + esc(p.position || "") + "</small>"; }).join(", ") + "</p>" : "") + "</div></article>";
    }).join("");
    return top + (cards || empty("Nothing of that kind yet.")) + note(a.note);
  }

  // This week's games. Projections come from My Team's own payload (GET /api/myteam), fetched when this view opens; a
  // total there is real points for anyone who has finished plus the projection of everyone else, so it is never called a projection.
  function gamesHtml(d) {
    var g = LG.games, st = d.stakes, seat = {};
    ((d.standings || {}).rows || []).forEach(function (r) { seat[r.roster_id] = r; });
    var list = g && g.league_matchups && g.league_matchups.length ? g.league_matchups.map(function (m) { return { teams: m.teams }; })
      : st ? st.games.map(function (p) { return { teams: p.map(function (id) { var r = seat[id] || {}; return { roster_id: id, team_name: r.name || "Team " + id, avatar_url: r.avatar }; }) }; }) : [];
    if (!list.length) return g === false ? empty("Couldn't load this week's games. Tap refresh to try again.") : g ? empty("This week's matchups aren't set yet.") : '<div class="lg-loading" role="status"><i></i><i></i><i></i><span>Loading this week\'s games…</span></div>';
    var wk = g ? g.nfl_week : st.week, stakes = st && st.week === wk, ko = g && wk > (g.regular_season_weeks || 99);
    list.sort(function (a, b) { return mineIn(b) - mineIn(a); });
    var rows = list.map(function (m, i) {
      var t = m.teams, lead = t.length === 2 && num(t[0].total_proj) != null && num(t[1].total_proj) != null ? t[0].total_proj - t[1].total_proj : null;
      return '<div class="lg-game lg-reveal' + (mineIn(m) ? " me" : "") + '" style="--i:' + i + '">' + t.map(function (x, k) {
        var r = seat[x.roster_id] || {}, split = stakes && !r.clinch && r.if_win != null && r.if_lose != null;
        return '<div class="lg-gs' + (lead != null && (k ? lead < 0 : lead > 0) ? " ahead" : "") + '">' + av(x.avatar_url || r.avatar, x.team_name, "sm") +
          '<span class="lg-gs-t"><b>' + esc(x.team_name) + "</b>" + youTag(x.roster_id) + "<small>" + (r.wins != null ? rec(r) : "") +
          (split && oddsText(r.if_win) === oddsText(r.if_lose) ? " · playoffs " + oddsText(r.if_win) + " either way" : split ? ' · playoffs: <span class="up">win ' + oddsText(r.if_win) + '</span>, <span class="down">lose ' + oddsText(r.if_lose) + "</span>" : r.clinch && stakes ? " · " + (r.clinch === "clinched" ? "already in" : "eliminated") : "") + "</small></span>" +
          (num(x.total_proj) == null ? "" : '<span class="lg-gs-n">' + d1(x.total_proj) + "</span>") + "</div>";
      }).join("") + "</div>";
    }).join("");
    return '<div class="lg-sec-title">Week ' + esc(wk) + (ko ? " playoffs" : "") + (g ? " <small>expected finals</small>" : "") + '</div><div class="lg-games">' + rows + "</div>" +
      note(g ? "Expected finals are real points for players who are done plus projections for the rest." : "");
  }
  function mineIn(m) { return m.teams.some(function (t) { return me(t.roster_id); }) ? 1 : 0; }

  function stakesHtml(d) {
    var g = LG.games, s = d.stakes && (!g || g.nfl_week === d.stakes.week) ? stakesAnswer(d) : null;
    if (s && s.win) {
      return '<div class="lg-answer lg-stakes"><div class="lg-answer-t"><b>' + esc(s.head) + "</b><p>" + (s.swing >= 15 ? "A big one: " + s.swing + " points of playoff odds ride on it." : s.swing >= 5 ? s.swing + " points of playoff odds ride on it." : "It barely moves your playoff odds.") +
        '</p></div><div class="lg-split"><span class="w"><small>Win</small><b>' + esc(s.win) + '</b></span><span class="l"><small>Lose</small><b>' + esc(s.lose) + "</b></span></div></div>";
    }
    if (s) return answer(s);
    if (g && g.opponent && g.win_prob != null) {
      var p = Math.round(g.win_prob * 100), ko = g.nfl_week > (g.regular_season_weeks || 99);
      if (g.win_prob > 0 && g.win_prob < 1) p = Math.min(99, Math.max(1, p));
      return '<div class="lg-answer"><div class="lg-answer-big"><b>' + p + "%</b><small>to win</small></div><div class=\"lg-answer-t\"><b>You vs " + esc(g.opponent.team_name) + "</b><p>" + "Week " + esc(g.nfl_week) + (ko ? ", in the playoff weeks." : ".") + "</p></div></div>";
    }
    return "";
  }

  function weekView(d) {
    return stakesHtml(d) + gamesHtml(d) + '<div id="lg-recap">' + recapView(d) + "</div>";
  }

  function recapView(d) {
    var r = d.recap;
    if (!r || !r.available) return '<div class="lg-sec-title">Last week</div>' + empty(r && r.reason);
    var wk = LG.week != null && r.weeks.indexOf(LG.week) >= 0 ? LG.week : r.latest;
    var rc = r.by_week[String(wk)], i = r.weeks.indexOf(wk);
    var tile = function (cls, label, big, sub, k) {
      return '<div class="lg-tile ' + cls + ' lg-reveal" style="--i:' + k + '"><span class="lg-eyebrow">' + label + "</span>" + big + '<div class="lg-tile-sub">' + sub + "</div></div>";
    };
    var game = function (g) { return "<b>" + esc(g.winner_name) + "</b> " + d1(g.winner_pts) + " – " + d1(g.loser_pts) + " " + esc(g.loser_name); };
    var tiles = [
      tile("gold", "Top score", '<div class="lg-big">' + count(rc.top_score.pts, 1) + "</div>", "<b>" + esc(rc.top_score.team) + "</b>", 0),
      tile("low", "Lowest score", '<div class="lg-big">' + count(rc.low_score.pts, 1) + "</div>", "<b>" + esc(rc.low_score.team) + "</b>", 1),
    ];
    if (rc.blowout) tiles.push(tile("", "Biggest blowout", '<div class="lg-big">' + count(rc.blowout.margin, 1) + "<small> pts</small></div>", game(rc.blowout), 2));
    if (rc.closest) tiles.push(tile("", "Closest game", '<div class="lg-big">' + count(rc.closest.margin, 1) + "<small> pts</small></div>", game(rc.closest), 3));
    if (rc.best_lineup) tiles.push(tile("gold", "Best lineup call", '<div class="lg-big">' + (rc.best_lineup.perfect ? "Perfect" : count(rc.best_lineup.left, 1) + "<small> left</small>") + "</div>",
      "<b>" + esc(rc.best_lineup.team) + "</b> " + (rc.best_lineup.perfect ? "started the best possible lineup" : "left just " + d1(rc.best_lineup.left) + " pts on the bench"), 4));
    if (rc.worst_lineup) tiles.push(tile("low", "Worst lineup call", '<div class="lg-big">' + count(rc.worst_lineup.left, 1) + "<small> left</small></div>",
      "<b>" + esc(rc.worst_lineup.team) + "</b> left " + d1(rc.worst_lineup.left) + " pts on the bench" + (rc.worst_lineup.top_bench ? " (" + esc(rc.worst_lineup.top_bench.name) + " scored " + d1(rc.worst_lineup.top_bench.pts) + ")" : ""), 5));
    var picks = rc.pickups && rc.pickups.length ? '<div class="lg-sec-title">Waiver pickups that scored</div><ul class="lg-plist">' + rc.pickups.map(function (p) {
      return '<li class="lg-pl"><span class="lg-pl-name"><b>' + esc(p.name) + "</b><small>" + esc([p.position, p.team].filter(Boolean).join(" · ")) + (p.bid != null ? " · $" + esc(p.bid) : "") + (p.started ? " · started" : " · benched") + '</small></span><span class="lg-pl-proj">' + d1(p.pts) + "<small>pts</small></span></li>";
    }).join("") + "</ul>" : '<div class="lg-sec-title">Waiver pickups that scored</div>' + empty("No waiver or free-agent pickups scored this week.");
    return '<div class="lg-weeknav"><button data-week="' + (i > 0 ? r.weeks[i - 1] : "") + '" ' + (i > 0 ? "" : "disabled") + ' aria-label="Previous week">‹</button><b>Week ' + wk + " recap</b><button data-week=\"" + (i < r.weeks.length - 1 ? r.weeks[i + 1] : "") + '" ' + (i < r.weeks.length - 1 ? "" : "disabled") + ' aria-label="Next week">›</button></div>' +
      '<div class="lg-tiles">' + tiles.join("") + "</div>" + picks + note("Lineup calls compare each team's real starters with the best legal lineup from everyone on its roster that week.");
  }

  function lookbackView(d) {
    var h = d.hindsight;
    if (!h || !h.available) return empty(h && h.reason);
    if (!h.trades.length) return empty("No trades have been made in this league this season.");
    var cards = h.cards.length ? '<div class="lg-sec-title">Trade report cards</div><div class="lg-list">' + h.cards.map(function (c, i) {
      return '<div class="lg-row ' + (me(c.roster_id) ? "me" : "") + '" style="--i:' + i + '"><span class="lg-rank">' + (i + 1) + "</span>" + gradeBadge(c.grade, 150 + i * 120) +
        '<div class="lg-who"><b class="lg-name">' + esc(c.team) + "</b>" + youTag(c.roster_id) + '<span class="lg-sub">' + c.trades + " trade" + (c.trades === 1 ? "" : "s") + " · " + c.won + " won · " + c.lost + " lost · " + c.even + " even</span></div>" +
        '<div class="lg-rec"><b class="' + (c.net_points > 0 ? "up" : c.net_points < 0 ? "down" : "") + '">' + sgn(c.net_points) + '</b><span class="lg-tags"><em class="lg-sub-tag">net pts</em></span></div></div>';
    }).join("") + "</div>" : "";
    var trades = h.trades.map(function (t, i) {
      return '<article class="lg-card lg-reveal" style="--i:' + (i % 8) + '"><header><span class="lg-kind trade">TRADE</span><span class="lg-wk">' + weekText(t.week) + (t.has_picks ? " · picks not priced" : "") + '</span></header><div class="lg-sides">' +
        t.sides.map(function (s, si) {
          return '<div class="lg-side ' + (me(s.roster_id) ? "me" : "") + '"><div class="lg-side-top"><b>' + esc(s.team) + "</b>" + (s.verdict ? '<em class="lg-verdict-chip ' + s.verdict + '">' + s.verdict.toUpperCase() + "</em>" : "") + gradeBadge(s.grade, 250 + si * 260) + "</div>" +
            '<p><span class="lg-get">got</span> ' + s.got.map(function (g) { return "<b>" + esc(g.name) + "</b> <small>" + d1(g.points) + " pts since" + (g.ros != null ? " · " + d1(g.ros) + " to go" : "") + "</small>"; }).join(", ") + "</p>" +
            (s.gave.length ? '<p><span class="lg-give">gave</span> ' + s.gave.map(function (g) { return "<b>" + esc(g.name) + "</b> <small>" + d1(g.points) + " pts since" + (g.ros != null ? " · " + d1(g.ros) + " to go" : "") + "</small>"; }).join(", ") + "</p>" : "") +
            '<div class="lg-net"><span>Points since <b class="' + (s.net_points > 0 ? "up" : s.net_points < 0 ? "down" : "") + '">' + sgn(s.net_points) + "</b></span><span>Outlook <b class=\"" + (s.net_ros > 0 ? "up" : s.net_ros < 0 ? "down" : "") + '">' + sgn(s.net_ros) + "</b></span></div></div>";
        }).join("") + "</div></article>";
    }).join("");
    return cards + '<div class="lg-sec-title">Every trade, with hindsight</div>' + trades + note(h.note);
  }

  // ------------------------------------------------------------- shell ----
  function head(d) {
    var wk = d.week && d.week.last_scored;
    return '<div class="lg-head"><div><span class="lg-eyebrow">' + esc(d.platform === "espn" ? "ESPN" : "Sleeper") + " · season " + esc(d.season || "") + (wk ? " · through week " + wk : "") + "</span><h2>" + esc(d.league_name || "Your league") + '</h2></div><button class="lg-refresh" id="lg-refresh" aria-label="Refresh league data" title="Refresh">↻</button></div>';
  }
  function tabs() {
    return '<nav class="lg-tabs" role="tablist" aria-label="My League sections">' + VIEWS.map(function (v) { return '<button role="tab" class="lg-tab ' + (LG.view === v[0] ? "on" : "") + '" aria-selected="' + (LG.view === v[0]) + '" data-view="' + v[0] + '">' + v[1] + "</button>"; }).join("") + "</nav>";
  }
  function body(d) {
    if (!d.started && LG.view !== "week") return empty("This league hasn't started yet. Standings, power rankings and the recap fill in once week 1 is scored.");
    return ({ standings: standingsView, teams: teamsView, activity: activityView, week: weekView }[LG.view] || standingsView)(d);
  }

  function render() {
    var r = root();
    if (!r) return;
    if (LG.loading && !LG.data) { r.innerHTML = '<div class="lg-loading" role="status"><i></i><i></i><i></i><span>Loading your league…</span></div>'; return; }
    if (LG.error && !LG.data) { r.innerHTML = '<div class="empty" role="alert"><div>' + esc(LG.error) + '</div><button type="button" class="pill err-retry-btn" id="lg-retry">Try again</button></div>'; return; }
    if (!LG.data) return;
    if (LG.view === "week") loadGames();
    var focused = document.activeElement && r.contains(document.activeElement) && document.activeElement.dataset.view;
    r.innerHTML = head(LG.data) + tabs() + '<div class="lg-view" id="lg-view" data-v="' + LG.view + '">' + body(LG.data) + "</div>";
    if (focused) { var tab = r.querySelector('.lg-tab[data-view="' + LG.view + '"]'); if (tab) tab.focus({ preventScroll: true }); }
    animate(r);
    if (LG.view === "standings") realBracket();
    if (LG.jump) {
      var to = document.getElementById(LG.jump);
      LG.jump = null;
      if (to) requestAnimationFrame(function () { to.scrollIntoView({ behavior: reduced() ? "auto" : "smooth", block: "start" }); });
    }
  }

  // Once the playoffs are set, the league's real bracket (bracket.js) replaces the "as it stands" one.
  function realBracket() {
    var slot = document.getElementById("lg-real-bracket"), p = LG.data.playoffs;
    if (!slot || !p || p.weeks_left !== 0 || LG.data.platform === "espn" || !window.PlayoffBracket || !PlayoffBracket.entry) return;
    PlayoffBracket.entry(slot, key(), function () { var s = document.getElementById("lg-seeds"); if (s) s.hidden = true; });
  }

  // My Team's payload for this week's games: null while loading, false when it could not be read.
  function loadGames() {
    if (LG.gamesKey === key() && (LG.games || LG.gamesBusy)) return;
    var k = key(), qs = typeof scoringQS === "function" ? scoringQS().replace(/^&/, "") : "";
    LG.gamesKey = k; LG.games = null; LG.gamesBusy = true;
    api("/api/myteam" + (qs ? "?" + qs : "")).then(function (x) { return x; }, function () { return false; }).then(function (x) {
      if (k !== LG.gamesKey) return;
      LG.games = x; LG.gamesBusy = false;
      if (LG.view === "week" && LG.data) render();
      if (x === false) LG.gamesKey = null;      // the next visit tries again
    });
  }

  // Opens one view by name; the seven older section names still land in the right place.
  function open(name) {
    var to = resolve(name);
    LG.view = to.view; LG.team = null; LG.jump = to.jump;
    if (to.feed) LG.feed = to.feed;
    if (state.tab === "league" && LG.data) render(); else switchTab("league");
  }

  // Count-ups and grade reveals start when a card first scrolls into view (all at once if there is no IntersectionObserver or motion is reduced).
  var io = null;
  function runCounts(el) {
    el.querySelectorAll(".lg-count").forEach(function (c) {
      var to = parseFloat(c.dataset.to), dec = parseInt(c.dataset.dec, 10);
      if (isNaN(to)) return;
      var t0 = null, dur = 900;
      (function step(t) {
        if (t0 == null) t0 = t;
        var p = Math.min(1, (t - t0) / dur), e = 1 - Math.pow(1 - p, 3);
        c.textContent = (to * e).toFixed(dec);
        if (p < 1) requestAnimationFrame(step); else c.textContent = to.toFixed(dec);
      })(performance.now());
    });
  }
  function show(el) { el.classList.add("lg-shown"); if (!reduced()) runCounts(el); }
  function animate(r) {
    var targets = r.querySelectorAll(".lg-row, .lg-reveal, .lg-line, .lg-match, .lg-tile, .lg-grp, .lg-bracket, .lg-card");
    if (reduced() || typeof IntersectionObserver === "undefined") { targets.forEach(function (t) { t.classList.add("lg-shown"); }); return; }
    if (io) io.disconnect();
    io = new IntersectionObserver(function (es) { es.forEach(function (e) { if (e.isIntersecting) { show(e.target); io.unobserve(e.target); } }); }, { rootMargin: "0px 0px 120px 0px", threshold: 0.05 });
    targets.forEach(function (t) { io.observe(t); });
  }

  function key() { var t = typeof activeTeam === "function" ? activeTeam() : null; return t ? t.league_id + ":" + t.platform : null; }

  async function fetchData(refresh) {
    if (refresh || LG.gamesKey !== key()) { LG.games = null; LG.gamesKey = null; LG.gamesBusy = false; }
    LG.loading = true; LG.error = null;
    if (!LG.data) render();
    try {
      LG.data = await api("/api/league/overview" + (refresh ? "?refresh=true" : ""));
      LG.leagueKey = key();
    } catch (e) { LG.error = (e && e.message) || "Couldn't load your league."; }
    LG.loading = false;
    render();
  }

  function gate() {
    root().innerHTML = '<div class="gate-card"><div class="gate-icon">⬢</div><div class="gate-title">Sync your league to see it here</div><div class="gate-sub">' + (state.user ? "Type your Sleeper username and pick your team. We only read your league." : "Sign in, then connect your Sleeper or ESPN league.") +
      '</div><button class="primary-btn" id="lg-gate-btn">' + gateButtonLabel() + "</button></div>";
    var b = document.getElementById("lg-gate-btn");
    if (b) b.onclick = function () { if (state.user) goToLeagueConnect(); else switchTab("settings"); };
  }

  var asked = false;
  window.loadLeagueTab = function () {
    var r = root();
    if (!r) return;
    if (!asked) {                              // ?tab=league&view=... once, on the first open
      asked = true;
      var want = new URLSearchParams(window.location.search).get("view");
      if (want) { var to = resolve(want); LG.view = to.view; LG.jump = to.jump; if (to.feed) LG.feed = to.feed; }
    }
    if (!state.user || !(typeof activeTeam === "function" && activeTeam())) { gate(); return; }
    if (LG.data && LG.leagueKey === key()) { LG.games = null; LG.gamesKey = null; LG.gamesBusy = false; render(); fetchData(false); return; }   // show what we have, quietly refresh behind it
    LG.data = null; LG.team = null; LG.week = null;
    fetchData(false);
  };

  document.addEventListener("click", function (e) {
    var r = root();
    if (!r || !r.contains(e.target)) return;
    var t = e.target.closest("button");
    if (!t) return;
    if (t.dataset.view) { LG.view = t.dataset.view; LG.team = null; render(); return; }
    if (t.dataset.team) { LG.team = Number(t.dataset.team); LG.view = "teams"; render(); window.scrollTo({ top: 0, behavior: reduced() ? "auto" : "smooth" }); return; }
    if (t.dataset.back) { LG.team = null; render(); return; }
    if (t.dataset.feed) { LG.feed = t.dataset.feed; render(); return; }
    if (t.dataset.week) { LG.week = Number(t.dataset.week); render(); return; }
    if (t.id === "lg-refresh") { fetchData(true); return; }
    if (t.id === "lg-retry") { fetchData(true); return; }
  });
  // a broken team picture becomes the team's initials
  document.addEventListener("error", function (e) {
    var im = e.target;
    if (im && im.tagName === "IMG" && im.classList.contains("lg-av")) {
      var s = document.createElement("span");
      s.className = im.className + " lg-av-ini"; s.textContent = im.dataset.ini || "?"; s.setAttribute("aria-hidden", "true");
      im.replaceWith(s);
    }
  }, true);

  window.LeagueTab = { gradeClass: gradeClass, initials: initials, roundName: roundName, sgn: sgn, open: open, resolve: resolve, oddsText: oddsText,
    playoffAnswer: playoffAnswer, powerAnswer: powerAnswer, activityAnswer: activityAnswer, stakesAnswer: stakesAnswer };
})();
