// Game Plan on My Team: every move worth making right now, in one short ranked list. Loaded after app.js.
// It decides nothing new: lineup moves are the Lab's Choice (GET /api/startsit/labs-choice), pickups are the waiver
// engine's (the shared waiverFetch), trades are the pending ones in the trade alerts, and byes, injuries and kickoffs are
// already on the My Team payload. This file only turns them into actions, prices each one with My Team's own numbers
// (projection and win probability), drops anything that has kicked off, and ranks what is left.
// The page never waits for it: the first list is built from data already on screen, the rest arrives behind it.
// The pure part (build and everything above "browser") is tested under node: tests/test_game_plan.py.
(function () {
  "use strict";

  var HOUR = 3600000;
  var MIN_GAIN = 0.5;            // points a week below which a pickup or a next-week swap is noise, not advice
  var LAST_WEEK = 18;

  // ---------------------------------------------------------------- pure ----
  function team() { return typeof window !== "undefined" && window.SSTeam ? window.SSTeam : require("./ss-team.js"); }
  function num(v) { return v == null || v === "" || isNaN(Number(v)) ? null : Number(v); }
  function r1(v) { return Math.round(v * 10) / 10; }
  function ms(iso) { var t = iso ? Date.parse(iso) : NaN; return isNaN(t) ? null : t; }
  function started(p, now) { var k = ms(p.kickoff); return !!p.final || (k != null && k <= now); }
  function name(p) { return p.player_display_name || p.name || "Player"; }
  function earliest(list) { var t = list.map(ms).filter(function (x) { return x != null; }); return t.length ? Math.min.apply(null, t) : null; }

  // Where this week stands for me. "open": a starting slot can still change. "locked": every starter has kicked off.
  // "ahead": every starter is finished, so the only useful advice is about what comes next.
  function phase(players, now) {
    var st = (players || []).filter(function (p) { return p.is_starter; });
    var live = st.filter(function (p) { return !p.empty && !p.on_bye; });
    if (live.length && live.every(function (p) { return p.final; })) {
      var fix = st.some(function (p) { return (p.empty || p.on_bye) && covers(players, p, now).length; });
      return fix ? "open" : "ahead";
    }
    if (st.length && live.length && live.every(function (p) { return started(p, now); }) && !openDecision(players, now)) return "locked";
    return "open";
  }

  // Bench players who could take this starter's slot and still have a game to play, best projection first.
  function covers(players, starter, now) {
    if (!starter.empty && started(starter, now)) return [];
    return team().candidates(players, starter.player_id).map(function (o) { return o.player; })
      .filter(function (p) { return !started(p, now) && (num(p.PROJ) || 0) > 0; });
  }

  // Is there any lineup choice left? If not, the lineup solver has nothing to say and is not asked.
  function openDecision(players, now) {
    return players.some(function (p) { return p.is_starter && covers(players, p, now).length > 0; });
  }

  // My chance to win with these men in and those men out, on the same model as the ring at the top of My Team.
  function chance(ctx, moves) {
    if (!ctx.opp || !ctx.opp.length || !ctx.inputs) return null;
    var ins = {}, outs = {};
    moves.forEach(function (m) { ins[m["in"].player_id] = 1; if (m.out) outs[m.out.player_id] = 1; });
    var mine = ctx.players.map(function (p) {
      var on = ins[p.player_id] ? true : outs[p.player_id] ? false : p.is_starter;
      return on === p.is_starter ? p : Object.assign({}, p, { is_starter: on });
    });
    return team().winProb(mine, ctx.opp, ctx.inputs);
  }

  function move(inn, out, slot) {
    var dead = !out || out.empty || team().unavailable(out);
    return { "in": inn, out: out && !out.empty ? out : null, slot: slot, dead: dead, gain: r1((num(inn.PROJ) || 0) - (dead ? 0 : num(out.PROJ) || 0)) };
  }

  // The Lab's lineup against mine. Same rules as the Start/Sit card, so the two can never disagree: both men still
  // have to be movable, and a points-picking lens never recommends a lower projection.
  function labMoves(res, players, now) {
    var by = {}, out = [];
    players.forEach(function (p) { by[p.player_id] = p; });
    ((res && res.changes) || []).forEach(function (c) {
      var a = by[c["in"]], b = c.out ? by[c.out] : null;
      if (!a || started(a, now) || team().unavailable(a) || (c.out && !b) || (b && started(b, now))) return;
      var m = move(a, b, c.slot);
      if (res.mode_used === "balanced" && m.gain <= 0) return;
      m.mode = res.mode_used;
      out.push(m);
    });
    return out;
  }

  // Without the Lab (before it answers, and for next week): the best bench swaps by projection. `deadOnly` keeps just the
  // slots that would score zero, which need no second opinion.
  function benchMoves(players, now, deadOnly) {
    var cur = players, orig = {}, i, best;
    players.forEach(function (p) { orig[p.player_id] = p; });
    for (i = 0; i < 12; i++) {
      best = null;
      cur.filter(function (p) { return p.is_starter; }).forEach(function (s) {
        var o = covers(cur, s, now)[0];
        if (!o) return;
        var m = move(o, s, s.slot);
        if ((deadOnly && !m.dead) || m.gain < (m.dead ? 0.1 : MIN_GAIN)) return;
        if (!best || m.gain > best.gain) best = Object.assign(m, { id: s.player_id });
      });
      if (!best) break;
      cur = team().swap(cur, best.id, best["in"].player_id);
    }
    // What really changed, start to finish: a man who moved in and back out is not a move.
    var wasIn = {}, isIn = {};
    players.forEach(function (p) { if (p.is_starter) wasIn[p.player_id] = p; });
    cur.forEach(function (p) { if (p.is_starter && !p.empty) isIn[p.player_id] = p; });
    var ins = Object.keys(isIn).filter(function (k) { return !wasIn[k]; }).map(function (k) { return isIn[k]; });
    var outs = Object.keys(wasIn).filter(function (k) { return !isIn[k]; }).map(function (k) { return wasIn[k]; });
    ins.sort(function (a, b) { return (num(b.PROJ) || 0) - (num(a.PROJ) || 0); });
    return ins.map(function (p) {
      var k = outs.findIndex(function (o) { return o.slot === p.slot; });
      if (k < 0) k = outs.findIndex(function (o) { return o.position === p.position; });
      var o = outs.splice(k < 0 ? 0 : k, 1)[0] || null;
      return move(orig[p.player_id] || p, o, p.slot);
    });
  }

  function urgency(deadline, now) {
    if (deadline == null) return 0.8;
    var h = (deadline - now) / HOUR;
    return h <= 3 ? 3 : h <= 24 ? 2 : h <= 72 ? 1.4 : 1;
  }

  // Highest payoff first, weighted by how soon the chance is gone. Anything past its deadline is dropped.
  function rank(items, now) {
    return items.filter(function (i) { return i.deadline == null || i.deadline > now; })
      .map(function (i, n) { return Object.assign({}, i, { score: i.value * urgency(i.deadline, now), n: n }); })
      .sort(function (a, b) { return b.score - a.score || a.n - b.n; });
  }

  // A Questionable starter is only worth a line close to a decision. The case people get burned by: the bench players who
  // could cover him all kick off before he does, so the real deadline is theirs, not his.
  function watchItems(ctx, moves, now) {
    var used = {};
    moves.forEach(function (m) { used[m["in"].player_id] = 1; if (m.out) used[m.out.player_id] = 1; });
    return ctx.players.filter(function (p) {
      return p.is_starter && !p.empty && !used[p.player_id] && !started(p, now) && (p.injury_status === "Questionable" || p.injury_status === "Doubtful");
    }).map(function (p) {
      var opts = covers(ctx.players, p, now).filter(function (o) { return !used[o.player_id]; });
      var own = ms(p.kickoff), last = null, lateOption = false;
      opts.forEach(function (o) { var k = ms(o.kickoff); if (k == null) return; if (own != null && k >= own) lateOption = true; last = last == null ? k : Math.max(last, k); });
      var trap = !lateOption && last != null && own != null && last < own;
      var deadline = trap ? last : own;
      if (deadline == null || deadline - now > (trap ? 48 : 24) * HOUR) return null;
      var play = num(p.p_play), cover = opts[0] || null;
      if (trap) cover = opts.filter(function (o) { return ms(o.kickoff) === last; })[0] || cover;
      var atRisk = (1 - (play == null ? 0.75 : play)) * (cover ? num(cover.PROJ) || 0 : num(p.PROJ) || 0);
      return { kind: "watch", key: "watch:" + p.player_id, player: p, cover: cover, trap: trap, p_play: play, deadline: deadline, value: atRisk };
    }).filter(Boolean);
  }

  /* ctx: { players, opp, inputs, now, week, live (this is the league's current week), lab (labs-choice payload or null),
            waivers (engine payload or null), alerts (trade alerts), next ({week, players, opp, inputs, oppName} or null) }
     -> { phase, items (ranked), before, after (win chance over the lineup moves), week (the week the lineup moves are for) } */
  function build(ctx) {
    var now = ctx.now, ph = ctx.live ? phase(ctx.players, now) : "future";
    var at = ph === "ahead" ? (ctx.next && ctx.next.opp ? Object.assign({ now: now }, ctx.next) : null) : ctx;
    var moves = [], items = [];
    if (at && ph !== "locked") {
      moves = ph === "open" && ctx.lab ? labMoves(ctx.lab, at.players, now) : benchMoves(at.players, now, ph === "open" && !(ctx.failed && ctx.failed.lab));
      // The Lab can be a few minutes older than the roster on screen: a slot that would score zero is always covered.
      if (ph === "open" && ctx.lab) {
        var taken = {};
        moves.forEach(function (m) { taken[m["in"].player_id] = 1; if (m.out) taken[m.out.player_id] = 1; });
        if (!moves.some(function (m) { return m.dead; })) {
          benchMoves(at.players, now, true).forEach(function (m) { if (!taken[m["in"].player_id] && !(m.out && taken[m.out.player_id])) moves.push(m); });
        }
      }
    }
    var before = at ? chance(at, []) : null, after = moves.length && at ? chance(at, moves) : before;
    moves.forEach(function (m) {
      var wp = before == null ? null : chance(at, [m]);
      m.wp = wp == null ? null : wp - before;
      items.push({ kind: "lineup", key: "lineup:" + m["in"].player_id, move: m, week: at.week, next: ph === "ahead",
        deadline: earliest([m["in"].kickoff, m.out && !m.dead ? m.out.kickoff : null]),
        value: Math.max(m.gain, (m.wp || 0) * 50, 0.3) });
    });
    // A starting slot that will score zero and nobody on the bench can fill: the fix is on waivers.
    if (at && (ph === "open" || ph === "future" || ph === "ahead")) {
      var covered = {};
      moves.forEach(function (m) { covered[m.slot] = (covered[m.slot] || 0) + 1; });
      at.players.filter(function (p) { return p.is_starter && team().unavailable(p) && (p.empty || p.on_bye || !started(p, now)); }).forEach(function (p) {
        if (moves.some(function (m) { return m.out && m.out.player_id === p.player_id; })) return;
        if (p.empty && covered[p.slot]) { covered[p.slot]--; return; }
        items.push({ kind: "gap", key: "gap:" + (p.player_id || p.slot), player: p, slot: p.slot || p.position, week: at.week, next: ph === "ahead", deadline: null, value: 8 });
      });
    }
    if (ph === "open") items = items.concat(watchItems(ctx, moves, now));
    // The best pickup, unless it would cut a man this plan just told you to start.
    var over = ph === "ahead" && ctx.week >= LAST_WEEK - 1 && !(ctx.next && ctx.next.opp);
    if (ctx.waivers && ctx.waivers.has_league && ph !== "future" && !over) {
      var starts = {};
      moves.concat(at ? benchMoves(at.players, now, false) : []).forEach(function (m) { starts[m["in"].player_id] = 1; });
      var pick = (ctx.waivers.smart_match || []).filter(function (s) { return s.gain_ros >= MIN_GAIN && !(s.drop && starts[s.drop.player_id]); })[0];
      if (pick) items.push({ kind: "waiver", key: "waiver:" + pick.player_id, pick: pick, deadline: ms(ctx.waivers.league && ctx.waivers.league.next_run), value: pick.gain_ros });
    }
    (ctx.alerts || []).filter(function (a) { return a.kind === "offer" && a.involves_me && (!a.trade || a.trade.status !== "Completed"); }).forEach(function (a) {
      items.push({ kind: "trade", key: "trade:" + a.id, alert: a, deadline: null, value: 4 });
    });
    return { phase: ph, items: rank(items, now), before: before, after: after, week: at ? at.week : ctx.week, over: over };
  }

  function pct(p) { return p == null ? null : p >= 1 ? 100 : p <= 0 ? 0 : Math.min(99, Math.max(1, Math.round(p * 100))); }
  // Win-chance gain in whole points; null when it rounds to nothing.
  function wpGain(d) { var n = d == null ? 0 : Math.round(d * 100); return n >= 1 ? n : null; }

  // The one line shown when there is nothing to do. It only claims what was really checked.
  function restLine(plan, ctx) {
    var n = ctx.next, tail = "";
    if (plan.phase === "locked") return ["You're locked in.", "Every starter has kicked off, so there is nothing left to set."];
    if (plan.phase === "ahead") {
      if (plan.over) return ["Your week is done.", "Nothing left to do."];
      if (ctx.failed && ctx.failed.next) return ["Your games are done.", "Nothing left to do in Week " + ctx.week + "."];
      if (!n) return ["Your games are done.", ""];
      if (!n.opp) return ["Your games are done.", "Nothing to do until your Week " + n.week + " matchup is set."];
      tail = plan.before == null ? "" : ", " + pct(plan.before) + "% to win";
      return ["You're set for Week " + n.week + ".", "Best lineup already in against " + (n.oppName || "your opponent") + tail + "."];
    }
    if (plan.phase === "future") return ["You're set for Week " + ctx.week + ".", "Nobody on your bench projects better than your starters."];
    if (ctx.failed && ctx.failed.lab) return ["Your lineup is set.", "Nobody on your bench projects better than your starters."];
    return ["Your lineup is set.", ctx.waivers && ctx.waivers.has_league ? "Nothing on your bench or on waivers beats it right now." : "Nothing on your bench beats it right now."];
  }

  var GamePlan = { build: build, phase: phase, rank: rank, urgency: urgency, benchMoves: benchMoves, labMoves: labMoves, openDecision: openDecision,
    watchItems: watchItems, restLine: restLine, pct: pct, wpGain: wpGain };
  if (typeof module !== "undefined") module.exports = GamePlan;
  if (typeof window === "undefined" || typeof document === "undefined" || !document.getElementById) return;
  window.GamePlan = GamePlan;

  // -------------------------------------------------------------- browser ----
  var gp = { ctx: null, epoch: 0, html: "", timer: null, waiting: {}, live: null };
  var labCache = {}, nextCache = {};
  var CACHE_MS = 3 * 60 * 1000;

  function b(t) { return "<b>" + esc(t) + "</b>"; }
  function when(t) { return gameKickoffLabel(new Date(t).toISOString()); }
  // "locks Sun 1:00 PM", or a countdown once it is close.
  function clock(t, word, now) {
    if (t == null) return "";
    var m = Math.round((t - now) / 60000);
    var close = m <= 360;
    var txt = close ? word + " in " + (m >= 60 ? Math.floor(m / 60) + "h" + (m % 60 ? " " + m % 60 + "m" : "") : Math.max(1, m) + "m") : word + " " + when(t);
    return '<span class="gp-clock' + (close ? " soon" : "") + '">' + esc(txt) + "</span>";
  }
  function why(p) { return p.on_bye ? "bye" : p.injury_status ? String(p.injury_status) : "not playing"; }

  // One row: what to do, why, what it is worth, and where a tap goes.
  function view(i, now, solo) {
    if (i.kind === "lineup") {
      var m = i.move, slot = slotLabel({ slot: m.slot }), w = wpGain(m.wp), pts = m.gain > 0 ? "+" + m.gain.toFixed(1) : null;
      var text = !m.out ? "Start " + b(name(m["in"])) + " in your empty " + esc(slot) + " slot" : "Start " + b(name(m["in"])) + " over " + b(name(m.out)) + (m.dead ? ' <i class="gp-why">(' + esc(why(m.out)) + ")</i>" : "");
      var note = m.mode === "upside" && !pts ? "Bigger upside" : m.mode === "safe" && !pts ? "Safer floor" : "";
      return { go: i.next ? "next" : "lineup", text: text, big: pts || (w ? "+" + w + "%" : ""), unit: pts ? "pts" : w ? "to win" : "",
        sub: [esc(note), pts && w && !solo ? '<span class="gp-win">+' + w + "% to win</span>" : "", clock(i.deadline, "locks", now)] };
    }
    if (i.kind === "gap") {
      return { go: "waivers", hot: true, text: "Fill your " + b(slotLabel({ slot: i.slot })) + " slot", big: "0", unit: "pts now",
        sub: [i.player.empty ? "It's empty" : esc(name(i.player) + " (" + why(i.player) + ")"), "nobody on your bench can cover"] };
    }
    if (i.kind === "watch") {
      var play = i.p_play == null ? "" : Math.round(i.p_play * 100) + "% to play";
      return { go: "player", pid: i.player.player_id, text: (i.trap ? "Decide on " : "Check on ") + b(name(i.player)) + (i.trap ? " before your last cover plays" : ""), big: "", unit: "",
        sub: [esc(i.player.injury_status + (play ? ", " + play : "")), !i.cover ? "no cover on your bench" : esc((i.trap ? "" : "cover: ") + name(i.cover) + " projects " + Number(i.cover.PROJ).toFixed(1)), clock(i.deadline, "locks", now)] };
    }
    if (i.kind === "waiver") {
      var s = i.pick, bid = (s.bids || []).filter(function (x) { return x.recommended; })[0];
      return { go: "waivers", text: "Add " + b(s.name) + (s.drop ? ", drop " + b(s.drop.name) : ""), big: "+" + Number(s.gain_ros).toFixed(1), unit: "pts/wk",
        sub: [s.drop ? "" : "You have an open spot", esc(s.need_reasons && s.need_reasons[0] || ""), bidText(bid), clock(i.deadline, "waivers run", now)] };
    }
    var a = i.alert, sides = (a.trade && a.trade.sides) || [], mine = sides.filter(function (x) { return x.roster_id === a.trade.my_roster_id; })[0], other = sides.filter(function (x) { return x !== mine; })[0];
    return { go: "trade", id: a.id, text: "Judge the pending trade" + (other ? " with " + b(other.team) : ""), big: "Verdict", unit: "", word: true,
      sub: [esc(String(a.body || "").replace(/^Pending trade with [^:]*: y/, "Y"))] };
  }
  function bidText(x) { var d = x && x.dollars; return !d ? "" : "bid $" + esc(d[0]) + (d[1] > d[0] ? "–$" + esc(d[1]) : ""); }

  function rowHtml(i, n, now, solo) {
    var v = view(i, now, solo), sub = v.sub.filter(Boolean).map(function (x) { return '<span class="gp-bit">' + x + "</span>"; }).join(" ");
    return '<li><button type="button" class="gp-row k-' + i.kind + (v.hot || (i.kind === "lineup" && i.move.dead) ? " hot" : "") + '" data-gp="' + v.go + '"' +
      (v.pid ? ' data-gp-pid="' + esc(v.pid) + '"' : "") + (v.id != null ? ' data-gp-id="' + esc(v.id) + '"' : "") + (i.kind === "lineup" ? ' data-gp-in="' + esc(i.move["in"].player_id) + '" data-gp-out="' + esc(i.move.out ? i.move.out.player_id : "") + '"' : "") +
      '><span class="gp-n" aria-hidden="true">' + (n + 1) + '</span><span class="gp-t"><span class="gp-do">' + v.text + "</span>" + (sub ? '<span class="gp-sub">' + sub + "</span>" : "") + "</span>" +
      (v.big ? '<span class="gp-pay' + (v.word ? " word" : "") + '"><b>' + esc(v.big) + "</b>" + (v.unit ? "<small>" + esc(v.unit) + "</small>" : "") + "</span>" : "") + "</button></li>";
  }

  function html(ctx) {
    var plan = build(ctx), now = ctx.now, busy = Object.keys(gp.waiting).length > 0;
    var a = pct(plan.before), z = pct(plan.after);
    var gain = plan.items.some(function (i) { return i.kind === "lineup"; }) && a != null && z > a
      ? '<span class="gp-odds" title="Your win chance now, and with these lineup moves">' + (plan.phase === "ahead" ? a + '% <i aria-hidden="true">→</i> <b>' + z + "%</b> to win" : "<b>+" + (z - a) + "%</b> to win") + "</span>" : "";      // this week's chance is already the ring beside it
    var solo = !!gain && plan.items.filter(function (i) { return i.kind === "lineup"; }).length === 1;     // the header already says what it is worth
    var title = "Game plan" + (plan.phase === "ahead" && plan.items.length && ctx.next && ctx.next.opp ? ' <em>Week ' + esc(ctx.next.week) + "</em>" : "");
    var busyDot = busy ? '<span class="gp-busy" role="status"><i></i>checking</span>' : "";
    if (!plan.items.length) {
      var line = busy ? ["Game plan", plan.phase === "ahead" ? "Your games are done. Looking at next week and waivers…" : "Checking your bench and waivers…"] : restLine(plan, ctx);
      return '<div class="gp-rest' + (busy ? " busy" : "") + '"><span class="gp-ok" aria-hidden="true">' + (busy ? "<i></i>" : "✓") + "</span><p><b>" + esc(line[0]) + "</b> " + esc(line[1]) + "</p></div>";
    }
    return '<div class="gp-head"><h2>' + title + "</h2>" + busyDot + gain + "</div>" +
      '<ol class="gp-list" style="--n:' + Math.min(plan.items.length, 3) + '">' + plan.items.map(function (i, n) { return rowHtml(i, n, now, solo); }).join("") + "</ol>";
  }

  function context(data, live) {
    return { players: data.my_team.players || [], opp: data.opponent ? data.opponent.players || [] : null, week: data.nfl_week,
      inputs: live ? SSTeam.liveInputs(data.win_prob_inputs || null, live) : data.win_prob_inputs || null };
  }

  // The sample league has no live week of its own (nothing there polls for scores), but its plan is this week's plan.
  function isLive(data) { return data.sample ? !data.sample.season_over : !!(data.live_week && data.live_week === data.nfl_week); }

  // The first paint, called while My Team's own HTML is being built: only what the payload already says. Never throws.
  GamePlan.slotHtml = function (data) {
    gp.epoch++; gp.ctx = null; gp.html = ""; gp.live = null; gp.waiting = {};
    clearTimeout(gp.timer);
    try {
      var live = isLive(data);
      if (!data.my_team || !(data.my_team.players || []).length || !window.SSTeam) return "";
      if (!live && !(data.live_week ? data.nfl_week > data.live_week : false)) return "";      // a past week has nothing to plan
      gp.ctx = Object.assign(context(data), { now: Date.now(), live: live, lab: null, waivers: null, alerts: [], next: null, failed: {} });
      if (live) gp.waiting = { start: 1 };
      gp.html = html(gp.ctx);
      return '<section class="gp" id="gp" aria-label="Game plan">' + gp.html + "</section>";
    } catch (e) { if (window.console) console.error("Game plan", e); gp.ctx = null; return ""; }
  };

  function paint() {
    var el = document.getElementById("gp");
    if (!el || !gp.ctx) return;
    gp.ctx.now = Date.now();
    try {
      gp.ctx.alerts = typeof tradeHub !== "undefined" ? tradeHub.alerts : [];
      var next = html(gp.ctx);
      if (next === gp.html) return;
      var had = document.activeElement && el.contains(document.activeElement) ? document.activeElement.dataset : null;
      gp.html = next; el.innerHTML = next;
      if (had && had.gp) { var again = el.querySelector('[data-gp="' + had.gp + '"]' + (had.gpIn ? '[data-gp-in="' + CSS.escape(had.gpIn) + '"]' : "")); if (again) again.focus({ preventScroll: true }); }
    } catch (e) { if (window.console) console.error("Game plan", e); }
  }

  function tick(epoch) {      // countdowns and expired deadlines, once a minute and only while My Team is on screen
    gp.timer = setTimeout(function () { if (epoch !== gp.epoch || state.tab !== "myteam") return; if (!document.hidden) paint(); tick(epoch); }, 60000);
  }

  function cached(store, key, load) {
    var hit = store[key];
    if (hit && Date.now() - hit.at < CACHE_MS) return hit.p;
    var p = load();
    store[key] = { at: Date.now(), p: p };
    p.catch(function () { if (store[key] && store[key].p === p) delete store[key]; });
    return p;
  }

  // The rest of the plan, after the page is on screen. Every source is optional: one that fails is simply not claimed.
  GamePlan.load = function (data) {
    var ctx = gp.ctx, epoch = gp.epoch;
    if (!ctx) return;
    tick(epoch);
    if (!ctx.live) return;
    var qs = scoringQS().replace(/^&/, ""), t = activeTeam(), id = (t ? t.id + ":" + t.roster_id : "") + "|" + qs + "|" + data.nfl_week;
    var ph = phase(ctx.players, Date.now());
    gp.waiting = {};
    function source(key, promise, use) {
      gp.waiting[key] = 1;
      promise.then(function (d) { if (epoch === gp.epoch) use(d); }, function () { if (epoch === gp.epoch) ctx.failed[key] = true; })
        .then(function () { if (epoch !== gp.epoch) return; delete gp.waiting[key]; paint(); });
    }
    // The Lab is only asked when there is still a lineup choice to make; the answer is kept for this exact roster.
    if (ph === "open" && openDecision(ctx.players, Date.now())) {
      var sig = ctx.players.map(function (p) { return p.player_id + (p.is_starter ? "*" : "") + (p.injury_status || "") + (started(p, Date.now()) ? "!" : ""); }).join(",");
      source("lab", cached(labCache, id + "|" + sig, function () { return api("/api/startsit/labs-choice" + (qs ? "?" + qs : "")); }), function (d) { ctx.lab = d; });
    }
    if (ph === "ahead" && data.nfl_week < LAST_WEEK && !data.sample) {
      source("next", cached(nextCache, id, function () { return api("/api/myteam?" + (qs ? qs + "&" : "") + "week=" + (data.nfl_week + 1)); }), function (d) {
        ctx.next = Object.assign(context(d), { oppName: d.opponent ? d.opponent.team_name : null });
      });
    }
    source("waivers", waiverFetch(), function (d) { ctx.waivers = d; });
    if (typeof loadTradeAlerts === "function" && !data.sample) loadTradeAlerts();        // paints through GamePlan.alerts when it lands
    paint();
  };

  // New live numbers move the win chances and lock slots.
  GamePlan.live = function (live, data) {
    if (!gp.ctx || !gp.ctx.live) return;
    gp.ctx.inputs = SSTeam.liveInputs(data.win_prob_inputs || null, live);
    paint();
  };
  GamePlan.alerts = function () { if (gp.ctx && gp.ctx.live && state.tab === "myteam") paint(); };
  GamePlan.forget = function () { labCache = {}; nextCache = {}; };

  // One tap to the right place.
  document.addEventListener("click", function (e) {
    var r = e.target && e.target.closest ? e.target.closest("[data-gp]") : null;
    if (!r) return;
    var go = r.dataset.gp;
    if (go === "waivers") { state.wvFocus = true; switchTab("waivers"); }
    else if (go === "player") openPlayerModal(r.dataset.gpPid);
    else if (go === "trade") openTradeFromAlert(Number(r.dataset.gpId));
    else if (go === "next") loadMyTeam(gp.ctx.next.week);
    else if (gp.ctx && gp.ctx.live) switchTab("startsit");
    else spotlight([r.dataset.gpIn, r.dataset.gpOut]);
  });
  // On a future week the two men are already on this page: bring them into view and light them up.
  function spotlight(ids) {
    var rows = ids.filter(Boolean).map(function (id) { return document.querySelector('#mt-roster-mine .myteam-roster-row[data-pid="' + CSS.escape(id) + '"]'); }).filter(Boolean);
    if (!rows.length) return;
    var mine = document.querySelector('.mt-roster-picker [data-side="mine"]');
    if (mine) mine.click();
    rows.forEach(function (x) { x.classList.remove("gp-lit"); void x.offsetWidth; x.classList.add("gp-lit"); setTimeout(function () { x.classList.remove("gp-lit"); }, 2400); });
    rows[rows.length - 1].scrollIntoView({ behavior: reducedMotion() ? "auto" : "smooth", block: "center" });
  }
})();
