// My League tab: standings with a live playoff line, the playoff picture, power rankings, every team's roster, league activity,
// the weekly recap and a trade look-back. Loaded after app.js, so api(), esc(), state, activeTeam() and switchTab() are in scope.
// One request (GET /api/league/overview, engine/my_league.py) feeds every sub-tab. Every API string goes through esc() before innerHTML.
// Motion is CSS transform/opacity plus a requestAnimationFrame count-up, starts when a card scrolls into view, and is skipped
// entirely under prefers-reduced-motion (the final numbers are simply drawn).
(function () {
  "use strict";

  var LG = { data: null, leagueKey: null, view: "standings", team: null, week: null, feed: "all", loading: false, error: null, bench: {} };
  var VIEWS = [["standings", "Standings"], ["playoffs", "Playoffs"], ["power", "Power"], ["teams", "Teams"], ["activity", "Activity"], ["week", "This week"], ["lookback", "Look-back"]];

  // ---------------------------------------------------------------- pure ----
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
  function section(s) { return LG.data && LG.data[s]; }

  // -------------------------------------------------------------- views ----
  function standingsView(d) {
    var s = d.standings;
    if (!s || !s.available) return empty(s && s.reason);
    var n = s.playoff_teams, rows = s.rows, html = [];
    html.push('<div class="lg-legend"><span class="lg-chip in">IN</span> inside the line <span class="lg-chip bubble">BUBBLE</span> within a game <span class="lg-chip out">OUT</span></div>');
    rows.forEach(function (r, i) {
      if (n && i === n) html.push('<div class="lg-line" role="separator" aria-label="Playoff line"><i></i><span>PLAYOFF LINE · top ' + n + " make it</span><i></i></div>");
      html.push(
        '<div class="lg-row ' + (me(r.roster_id) ? "me " : "") + (r.status || "") + '" style="--i:' + i + '">' +
        '<span class="lg-rank">' + r.rank + "</span>" + av(r.avatar, r.name) +
        '<div class="lg-who"><b class="lg-name">' + esc(r.name) + "</b>" + youTag(r.roster_id) +
        '<span class="lg-sub">' + (r.owner ? esc(r.owner) + " · " : "") + "PF " + count(r.pf, 1) + " · PA " + d1(r.pa) + "</span></div>" +
        '<div class="lg-rec"><b>' + r.wins + "-" + r.losses + (r.ties ? "-" + r.ties : "") + "</b>" +
        '<span class="lg-tags">' + (r.streak ? '<em class="lg-streak ' + streakClass(r.streak) + '">' + esc(r.streak) + "</em>" : "") +
        (r.clinch ? '<em class="lg-clinch ' + r.clinch + '">' + (r.clinch === "clinched" ? "CLINCHED" : "ELIMINATED") + "</em>"
          : r.status ? '<em class="lg-chip ' + r.status + '">' + r.status.toUpperCase() + "</em>" : "") + "</span></div></div>");
    });
    if (n && n >= rows.length) html.push(note("Every team makes the playoffs in this league."));
    return '<div class="lg-list">' + html.join("") + "</div>" + note("Order is record, then points scored. A CLINCHED or ELIMINATED badge only appears when the games left prove it. Everything else is as it stands today.");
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
    if (!p || !p.available) return empty(p && p.reason);
    var rows = (d.standings.rows || []).map(function (r) { return { rank: r.rank, roster_id: r.roster_id, name: r.name, avatar: r.avatar, record: r.wins + "-" + r.losses + (r.ties ? "-" + r.ties : ""), clinch: r.clinch }; });
    var h = ['<div class="lg-pp-head"><b>' + p.playoff_teams + "</b> teams make it" + (p.weeks_left != null ? " · <b>" + p.weeks_left + "</b> regular-season weeks left" : "") + "</div>", '<div class="lg-bracket">'];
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
    if (p.bubble && p.bubble.length) {
      h.push('<div class="lg-sec-title">Just outside the line</div><div class="lg-list">');
      p.bubble.forEach(function (b, i) {
        h.push('<div class="lg-row out ' + (me(b.roster_id) ? "me" : "") + '" style="--i:' + i + '"><span class="lg-rank">' + b.seed + "</span>" + av(b.avatar, b.name) +
          '<div class="lg-who"><b class="lg-name">' + esc(b.name) + "</b>" + youTag(b.roster_id) + '<span class="lg-sub">' + (b.games_back != null ? (b.games_back === 0 ? "level on wins with the last team in" : d1(b.games_back) + " games back") : "") + "</span></div>" +
          '<div class="lg-rec"><b>' + esc(b.record) + "</b>" + (b.clinch === "eliminated" ? '<span class="lg-tags"><em class="lg-clinch eliminated">ELIMINATED</em></span>' : "") + "</div></div>");
      });
      h.push("</div>");
    }
    return h.join("") + note(p.note + " The bracket is a fixed one with no re-seeding; top seeds skip round one when the field isn't a power of two.");
  }

  function powerView(d) {
    var p = d.power;
    if (!p || !p.available) return empty(p && p.reason);
    var top = Math.max.apply(null, p.rows.map(function (r) { return r.score || 0; })) || 1;
    return '<div class="lg-list">' + p.rows.map(function (r, i) {
      var mv = r.move;
      var arrow = !p.has_movement || mv == null ? "" : mv > 0 ? '<span class="lg-move up">▲ ' + mv + "</span>" : mv < 0 ? '<span class="lg-move down">▼ ' + Math.abs(mv) + "</span>" : '<span class="lg-move flat">—</span>';
      var pips = (r.form || "").split("").map(function (c) { return '<i class="lg-pip ' + c + '"></i>'; }).join("");
      return '<button class="lg-row lg-tap ' + (me(r.roster_id) ? "me " : "") + '" style="--i:' + i + '" data-team="' + r.roster_id + '">' +
        '<span class="lg-rank big">' + r.rank + "</span>" + av(r.avatar, r.name) +
        '<div class="lg-who"><b class="lg-name">' + esc(r.name) + "</b>" + youTag(r.roster_id) + arrow +
        '<span class="lg-bar"><i style="--w:' + Math.max(4, Math.round((r.score || 0) / top * 100)) + '%"></i></span>' +
        '<span class="lg-sub">Lineup ' + d1(r.strength) + " pts/g · scoring " + d1(r.pf_pg) + "/g · " + esc(r.record) + (pips ? ' <span class="lg-pips">' + pips + "</span>" : "") + "</span></div>" +
        '<div class="lg-rec"><b>' + count(r.score, 1) + '</b><span class="lg-tags"><em class="lg-sub-tag">power</em></span></div></button>';
    }).join("") + "</div>" + note(p.note);
  }

  function teamsView(d) {
    var t = d.teams;
    if (!t || !t.available) return empty(t && t.reason);
    var sel = LG.team != null ? t.rows.filter(function (r) { return r.roster_id === LG.team; })[0] : null;
    if (!sel) {
      return '<div class="lg-list">' + t.rows.map(function (r, i) {
        var tags = r.strong.map(function (p) { return '<em class="lg-chip in">' + esc(p) + " strong</em>"; }).concat(r.weak.map(function (p) { return '<em class="lg-chip out">' + esc(p) + " thin</em>"; })).join("");
        return '<button class="lg-row lg-tap ' + (me(r.roster_id) ? "me" : "") + '" style="--i:' + i + '" data-team="' + r.roster_id + '">' +
          '<span class="lg-rank">' + r.rank + "</span>" + av(r.avatar, r.name) + '<div class="lg-who"><b class="lg-name">' + esc(r.name) + "</b>" + youTag(r.roster_id) +
          '<span class="lg-sub">' + (tags || "No big strengths or gaps") + '</span></div><div class="lg-rec"><b>' + esc(r.record) + '</b><span class="lg-go">›</span></div></button>';
      }).join("") + "</div>" + note(t.note);
    }
    var maxPts = Math.max.apply(null, ["QB", "RB", "WR", "TE"].map(function (k) { var g = sel.groups[k]; return Math.max(g.pts || 0, g.avg || 0); })) || 1;
    var groups = ["QB", "RB", "WR", "TE"].map(function (k, i) {
      var g = sel.groups[k];
      return '<div class="lg-grp ' + (g.label || "") + '" style="--i:' + i + '"><b>' + k + '</b><span class="lg-grp-bar"><i style="--w:' + Math.round((g.pts || 0) / maxPts * 100) + '%"></i><u style="--w:' + Math.round((g.avg || 0) / maxPts * 100) + '%"></u></span>' +
        '<span class="lg-grp-n">' + d1(g.pts) + '</span><em class="lg-grp-d">' + (g.delta_pct == null ? "—" : (g.delta_pct > 0 ? "+" : g.delta_pct < 0 ? "−" : "") + Math.abs(g.delta_pct) + "%") + "</em></div>";
    }).join("");
    var player = function (c) {
      return '<li class="lg-pl">' + (c.slot ? '<span class="lg-slotname">' + esc(c.slot.replace("SUPER_FLEX", "SFLX").replace("FLEX", "FLX")) + "</span>" : "") +
        '<span class="lg-pl-name"><b>' + esc(c.name) + "</b><small>" + esc([c.position, c.team].filter(Boolean).join(" · ")) + (c.injury ? ' · <span class="lg-inj">' + esc(c.injury) + "</span>" : "") + "</small></span>" +
        '<span class="lg-pl-proj">' + (c.proj == null ? "—" : d1(c.proj)) + "<small>proj</small></span></li>";
    };
    var shown = LG.bench[sel.roster_id] ? sel.bench : sel.bench.slice(0, 8);
    return '<button class="lg-back" data-back="1">‹ All teams</button><div class="lg-team-head">' + av(sel.avatar, sel.name, "lg") + '<div><h2>' + esc(sel.name) + " " + youTag(sel.roster_id) + "</h2><p>" + esc(sel.record) + " · #" + sel.rank + " in the standings</p></div></div>" +
      '<div class="lg-sec-title">Strengths and weak spots <small>best players vs league average</small></div><div class="lg-groups">' + groups + "</div>" +
      (sel.strong.length || sel.weak.length ? '<p class="lg-verdict">' + (sel.strong.length ? "Strong at " + esc(sel.strong.join(", ")) + ". " : "") + (sel.weak.length ? "Thin at " + esc(sel.weak.join(", ")) + "." : "") + "</p>" : "") +
      (sel.starters.length ? '<div class="lg-sec-title">Starters</div><ul class="lg-plist">' + sel.starters.map(player).join("") + "</ul>" : "") +
      '<div class="lg-sec-title">' + (sel.starters.length ? "Bench" : "Roster, best first") + "</div><ul class=\"lg-plist\">" + shown.map(player).join("") + "</ul>" +
      (sel.bench.length > 8 && !LG.bench[sel.roster_id] ? '<button class="lg-more" data-bench="' + sel.roster_id + '">Show all ' + sel.bench.length + "</button>" : "") +
      (sel.injured_reserve.length ? '<div class="lg-sec-title">Injured reserve</div><ul class="lg-plist">' + sel.injured_reserve.map(player).join("") + "</ul>" : "") + note(t.note);
  }

  function nameList(items) { return items.length ? items.map(function (i) { return "<b>" + esc(i.name) + "</b>"; }).join(", ") : "<em>nothing</em>"; }

  function activityView(d) {
    var a = d.activity;
    if (!a || !a.available) return empty(a && a.reason);
    var items = a.items.filter(function (x) { return LG.feed === "all" || (LG.feed === "trades" ? x.kind === "trade" : x.kind === "move"); });
    var pills = [["all", "All"], ["trades", "Trades"], ["moves", "Adds & drops"]].map(function (p) { return '<button class="lg-pill ' + (LG.feed === p[0] ? "on" : "") + '" data-feed="' + p[0] + '">' + p[1] + "</button>"; }).join("");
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
    return '<div class="lg-pills">' + pills + "</div>" + (cards || empty("Nothing of that kind yet.")) + note(a.note);
  }

  function weekView(d) {
    var r = d.recap;
    if (!r || !r.available) return empty(r && r.reason);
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
    if (!d.started) return empty("This league hasn't started yet. Standings, power rankings and the recap fill in once week 1 is scored.");
    return ({ standings: standingsView, playoffs: playoffsView, power: powerView, teams: teamsView, activity: activityView, week: weekView, lookback: lookbackView }[LG.view] || standingsView)(d);
  }

  function render() {
    var r = root();
    if (!r) return;
    if (LG.loading && !LG.data) { r.innerHTML = '<div class="lg-loading" role="status"><i></i><i></i><i></i><span>Loading your league…</span></div>'; return; }
    if (LG.error && !LG.data) { r.innerHTML = '<div class="empty" role="alert"><div>' + esc(LG.error) + '</div><button type="button" class="pill err-retry-btn" id="lg-retry">Try again</button></div>'; return; }
    if (!LG.data) return;
    r.innerHTML = head(LG.data) + tabs() + '<div class="lg-view" id="lg-view" data-v="' + LG.view + '">' + body(LG.data) + "</div>";
    var on = r.querySelector(".lg-tab.on"), nav = r.querySelector(".lg-tabs");
    if (on && nav) nav.scrollLeft = Math.max(0, on.offsetLeft - (nav.clientWidth - on.offsetWidth) / 2);
    animate(r);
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
    root().innerHTML = '<div class="gate-card"><div class="gate-icon">⬢</div><div class="gate-title">Sync your league to see it here</div><div class="gate-sub">' + (state.user ? "Connect your Sleeper or ESPN league in Settings." : "Sign in, then connect your Sleeper or ESPN league.") +
      '</div><button class="primary-btn" id="lg-gate-btn">' + (state.user ? "Go to Settings" : "Sign in") + "</button></div>";
    var b = document.getElementById("lg-gate-btn");
    if (b) b.onclick = function () { switchTab("settings"); };
  }

  window.loadLeagueTab = function () {
    var r = root();
    if (!r) return;
    if (!state.user || !(typeof activeTeam === "function" && activeTeam())) { gate(); return; }
    if (LG.data && LG.leagueKey === key()) { render(); fetchData(false); return; }   // show what we have, quietly refresh behind it
    LG.data = null; LG.team = null; LG.week = null;
    fetchData(false);
  };

  document.addEventListener("click", function (e) {
    var r = root();
    if (!r || !r.contains(e.target)) return;
    var t = e.target.closest("button");
    if (!t) return;
    if (t.dataset.view) { LG.view = t.dataset.view; if (LG.view !== "teams") LG.team = null; render(); return; }
    if (t.dataset.team) { LG.team = Number(t.dataset.team); LG.view = "teams"; render(); window.scrollTo({ top: 0, behavior: reduced() ? "auto" : "smooth" }); return; }
    if (t.dataset.back) { LG.team = null; render(); return; }
    if (t.dataset.bench) { LG.bench[t.dataset.bench] = true; render(); return; }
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

  window.LeagueTab = { gradeClass: gradeClass, initials: initials, roundName: roundName, sgn: sgn };
})();
