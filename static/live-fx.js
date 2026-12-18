// Live score FX: what happens on screen when a rostered player's fantasy points go UP between two polls of
// GET /api/myteam/live. Real data only: the feed carries each starter's points, game state and (through game_lines) the
// box-score line, nothing about the play itself. So:
//   TD        the player's touchdown count in his stat line went up since the last poll (a fact from the box score)
//   BIG PLAY  no TD in the stat line, but his points jumped by BIG_PLAY or more
//   (plain)   any other rise: just the +X.X
// A TD is never claimed from the size of a jump alone.
// The pure part (snapshot / detect / collapse / label / queue) runs under node (tests/test_live_fx.py); the DOM part only
// runs in the browser. Motion is transform and opacity only, and none of it plays under prefers-reduced-motion.
(function () {
  "use strict";
  var BIG_PLAY = 6;          // fantasy points in one poll that count as a "big play" when the box score shows no new TD
  var MIN_DELTA = 0.05;      // below this a rise is rounding noise
  var MAX_GAP_S = 90;        // two polls further apart than this (a tab left alone) are a new baseline, not an event
  var MAX_QUEUED = 4;        // more scorers than this at once are folded into one summary
  var GAP_MS = 650, TD_GAP_MS = 1500;

  function r1(x) { return Math.round(x * 10) / 10; }
  function td(stat) {        // "22 car, 89 yds, 1 TD · 3 rush yds" -> 1; passing and rushing/receiving TDs add up
    var n = 0;
    String(stat || "").replace(/(\d+)\s*TD\b/g, function (m, d) { n += +d; return m; });
    return n;
  }

  // ---- pure: one poll -> a flat snapshot ----------------------------------------------------------------------------
  // `names` is {player_id: {name, team}} (from /api/myteam); `key` ties the snapshot to a league + team + week.
  function snapshot(live, names, key) {
    if (!live || !live.live) return null;
    var lines = live.game_lines || {};
    function side(t) {
      var out = {};
      ((t && t.players) || []).forEach(function (p) {          // starters only: the bench never counts toward a total
        var pid = String(p.player_id), info = (names && names[pid]) || {}, gl = lines[pid];
        out[pid] = { pts: p.points == null ? null : +p.points, state: p.game_state || null, td: gl && gl.stat != null ? td(gl.stat) : null,
                     name: info.name || null, team: info.team || null };
      });
      return out;
    }
    return { key: key == null ? null : String(key), week: live.week, asOf: live.as_of == null ? null : +live.as_of,
             mine: side(live.my_team), opp: side(live.opponent),
             myTotal: live.my_team ? live.my_team.points_total : null, oppTotal: live.opponent ? live.opponent.points_total : null,
             wp: live.win_prob == null ? null : live.win_prob };
  }

  // ---- pure: previous vs next snapshot -> the scoring events ---------------------------------------------------------
  // First load (no previous), another league / week, a stale or repeated poll, a long gap: no events. A fall in points
  // (a stat correction) is not an event. A player absent from the previous poll cannot be compared, so he is skipped.
  function detect(prev, next) {
    if (!prev || !next) return [];
    if (prev.key !== next.key || prev.week !== next.week) return [];
    if (prev.asOf != null && next.asOf != null) {
      if (next.asOf <= prev.asOf || next.asOf - prev.asOf > MAX_GAP_S) return [];
    }
    var events = [];
    ["mine", "opp"].forEach(function (sd) {
      Object.keys(next[sd]).forEach(function (pid) {
        var a = prev[sd][pid], b = next[sd][pid];
        if (!a || b.pts == null) return;
        if (a.state !== "pre" && a.state !== "in") return;      // a settled score is not a play
        if (b.state !== "in" && b.state !== "post") return;
        var from = a.pts == null ? (a.state === "pre" ? 0 : null) : a.pts;
        if (from == null) return;                                // the league site gave no number before: nothing to compare
        var delta = r1(b.pts - from);
        if (delta < MIN_DELTA) return;
        var kind = (a.td != null && b.td != null && b.td > a.td) ? "td" : delta >= BIG_PLAY ? "big" : "score";
        events.push({ side: sd, pid: pid, name: b.name || a.name, team: b.team || a.team, from: from, to: b.pts, delta: delta, kind: kind });
      });
    });
    return events.sort(function (x, y) { return (y.delta - x.delta) || (x.side === y.side ? 0 : x.side === "mine" ? -1 : 1); });
  }

  // Several scorers at once play one after another; past MAX_QUEUED the rest become one "+N more" summary.
  function collapse(events, max) {
    var m = max == null ? MAX_QUEUED : max;
    if (events.length <= m) return events.slice();
    var head = events.slice(0, m - 1), rest = events.slice(m - 1);
    return head.concat([{ side: rest.some(function (e) { return e.side === "mine"; }) ? "mine" : "opp", kind: "summary", count: rest.length,
                          delta: r1(rest.reduce(function (s, e) { return s + e.delta; }, 0)), name: null }]);
  }

  function label(ev) {
    var who = ev.kind === "summary" ? ev.count + " more scores" : (ev.name || (ev.side === "mine" ? "Your player" : "Opponent's player"));
    var tag = ev.kind === "td" ? " \u00b7 TD" : ev.kind === "big" ? " \u00b7 BIG PLAY" : "";
    return (ev.side === "opp" ? "Opp: " : "") + who + " +" + ev.delta.toFixed(1) + tag;
  }

  // A tiny serial queue. `play(ev)` shows one event; the next starts after its gap. `later` is injectable for tests.
  function createQueue(play, later) {
    var q = [], busy = false, wait = later || function (fn, ms) { return setTimeout(fn, ms); };
    function next() {
      if (busy || !q.length) return;
      var ev = q.shift();
      busy = true;
      try { play(ev); } catch (e) { /* a broken effect must not stall the queue */ }
      wait(function () { busy = false; next(); }, ev.kind === "td" ? TD_GAP_MS : GAP_MS);
    }
    return { push: function (events) { collapse(events).forEach(function (e) { q.push(e); }); next(); },
             size: function () { return q.length; } };
  }

  var LiveFx = { BIG_PLAY: BIG_PLAY, MAX_GAP_S: MAX_GAP_S, td: td, snapshot: snapshot, detect: detect, collapse: collapse, label: label,
                 createQueue: createQueue };

  // ---- browser only ----------------------------------------------------------------------------------------------------
  if (typeof window !== "undefined" && typeof document !== "undefined") {
    var last = null, names = {}, namesKey = null, bg = { timer: null, epoch: 0, fails: 0, idle: false };
    var reduced = function () { return !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches); };
    var st = function () { return typeof state !== "undefined" ? state : {}; };

    function teamKey(week) {
      var t = typeof activeTeam === "function" ? activeTeam() : null;
      return [t ? t.id : "", t ? t.roster_id : "", week == null ? "" : week].join("|");
    }

    // The effect for one event, chosen by where the user is.
    function toast(ev) {
      if (typeof showToast !== "function") return;
      showToast(label(ev), "fx-score" + (ev.kind === "td" ? " fx-td" : ev.kind === "big" ? " fx-big" : "") + (ev.side === "opp" ? " fx-opp" : ""));
    }
    function playMyTeam(ev) {
      var content = document.getElementById("myteam-content");
      var card = content && content.querySelector(ev.side === "mine" ? ".myteam-card:not(.opponent)" : ".myteam-card.opponent");
      var row = card && ev.pid && card.querySelector('.myteam-roster-row[data-pid="' + (window.CSS && CSS.escape ? CSS.escape(ev.pid) : ev.pid) + '"]');
      if (!row || row.offsetParent === null) return toast(ev);       // not on screen (e.g. the other side of the phone toggle)
      var calm = reduced();
      // A second pulse on the same row replaces the first cleanly: its leftovers go now and its timer must not cut this one short.
      clearTimeout(row._fxEnd);
      (row._fxMade || []).forEach(function (n) { n.remove(); });
      row.classList.remove("fx-row", "fx-opp", "fx-mine", "fx-td", "fx-big", "fx-static");
      void row.offsetWidth;
      row.classList.add(calm ? "fx-static" : "fx-row", ev.side === "opp" ? "fx-opp" : "fx-mine");
      if (ev.kind !== "score") row.classList.add(ev.kind === "td" ? "fx-td" : "fx-big");
      var made = row._fxMade = [];
      function add(tag, cls, text, host) { var n = document.createElement(tag); n.className = cls; n.textContent = text; (host || row).appendChild(n); made.push(n); return n; }
      if (!calm) {
        add("span", "fx-float", "+" + ev.delta.toFixed(1), row.querySelector(".lv") || row);
        if (ev.kind !== "score") {
          var sweep = add("span", "fx-sweep", "");
          var inner = document.createElement("b"); inner.className = "fx-sweep-in"; inner.textContent = ev.kind === "td" ? "TOUCHDOWN" : "BIG PLAY";
          sweep.appendChild(inner);
        }
        tick(card.querySelector(".mt-total"));
        if (ev.side === "mine") tick(content.querySelector(".matchup-vs-center .wp"));
      }
      row._fxEnd = setTimeout(function () {
        made.forEach(function (n) { n.remove(); });
        row._fxMade = null;
        row.classList.remove("fx-row", "fx-opp", "fx-mine", "fx-td", "fx-big", "fx-static");
      }, calm ? 2400 : 2300);
    }
    function tick(elm) {                                                   // a quick lift on the team total / win-probability ring
      if (!elm) return;
      elm.classList.remove("fx-tick"); void elm.offsetWidth; elm.classList.add("fx-tick");
      clearTimeout(elm._fxT); elm._fxT = setTimeout(function () { elm.classList.remove("fx-tick"); }, 900);
    }
    function play(ev) {
      var tab = st().tab;
      if (ev.kind === "summary") return toast(ev);
      if (tab === "myteam") return playMyTeam(ev);
      if (tab === "live" && window.LiveTab && LiveTab.pulsePlayer && LiveTab.pulsePlayer(ev, reduced())) return;
      toast(ev);
    }
    var queue = createQueue(play);

    // Both pollers (My Team's and the background one) feed every answer through here, so there is one baseline.
    LiveFx.ingest = function (live) {
      var snap = snapshot(live, names, teamKey(live && live.week));
      var events = detect(last, snap);
      // Never move the baseline backwards: a stale or repeated answer would make the next poll replay old scoring.
      if (snap && (!last || snap.asOf == null || last.asOf == null || snap.asOf > last.asOf || snap.key !== last.key || snap.week !== last.week)) last = snap;
      if (events.length) queue.push(events);
      return events;
    };
    LiveFx.reset = function () { last = null; names = {}; namesKey = null; };
    // Names come from My Team's own data when it is on screen, else one /api/myteam read (cached server-side).
    LiveFx.setNames = function (team) {
      var m = {};
      [team && team.my_team, team && team.opponent].forEach(function (t) {
        ((t && t.players) || []).forEach(function (p) { m[String(p.player_id)] = { name: p.player_display_name, team: p.recent_team }; });
      });
      names = m;
      if (last) ["mine", "opp"].forEach(function (sd) { Object.keys(last[sd]).forEach(function (pid) { var i = m[pid]; if (i) { last[sd][pid].name = last[sd][pid].name || i.name; last[sd][pid].team = last[sd][pid].team || i.team; } }); });
    };

    // ---- background poll: toasts and LIVE-tab pulses while the user is anywhere but My Team ---------------------------
    // Starts after sign-in with a connected league; checks every 10 minutes until a game of the user's is on, then every 30 s.
    var BG_POLL_MS = 30000, BG_IDLE_MS = 600000;
    function bgSchedule(epoch, ms) { clearTimeout(bg.timer); bg.timer = ms == null ? null : setTimeout(function () { bgPoll(epoch); }, Math.min(ms, 2147000000)); }
    async function bgPoll(epoch) {
      var s = st();
      if (epoch !== bg.epoch || !s.user) return;
      if (s.tab === "myteam" || document.hidden) return bgSchedule(epoch, BG_POLL_MS);   // My Team has its own poll; nothing in a hidden tab
      var team = typeof activeTeam === "function" ? activeTeam() : null;
      if (!team) return bgSchedule(epoch, BG_IDLE_MS);
      try {
        if (namesKey !== teamKey("")) {
          var d = await api("/api/myteam");
          if (epoch !== bg.epoch) return;
          LiveFx.setNames(d);
          namesKey = teamKey("");
          // Not the live week: /api/myteam/live has nothing to say, so skip it and look again in 10 minutes.
          bg.idle = !(d && d.live_week != null && d.live_week === d.nfl_week);
        }
        if (bg.idle) { namesKey = null; bg.fails = 0; return bgSchedule(epoch, BG_IDLE_MS); }
        var qs = typeof scoringQS === "function" ? scoringQS().replace(/^&/, "") : "";
        var live = await api("/api/myteam/live" + (qs ? "?" + qs : ""));
        if (epoch !== bg.epoch) return;
        bg.fails = 0;
        if (live && live.live) {
          // A scoreboard blip keeps the baseline and retries soon; only a real "not live" answer drops it.
          if (live.scoreboard_ok && st().tab !== "myteam") LiveFx.ingest(live);
          if (live.active || !live.scoreboard_ok) return bgSchedule(epoch, BG_POLL_MS);
          return bgSchedule(epoch, live.wake_in_seconds != null ? live.wake_in_seconds * 1000 : BG_IDLE_MS);
        }
        last = null;                                              // not the live week: the next live poll starts a fresh baseline
        bgSchedule(epoch, BG_IDLE_MS);
      } catch (e) {
        bgSchedule(epoch, ++bg.fails < 5 ? BG_POLL_MS * 2 : BG_IDLE_MS);
      }
    }
    LiveFx.startBackground = function () { LiveFx.stopBackground(); bg.fails = 0; bg.idle = false; namesKey = null; bgPoll(bg.epoch); };
    LiveFx.stopBackground = function () { bg.epoch++; clearTimeout(bg.timer); bg.timer = null; };
  }

  if (typeof window !== "undefined") window.LiveFx = LiveFx;
  if (typeof module !== "undefined") module.exports = LiveFx;
})();
