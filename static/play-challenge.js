/* Challenge a Friend on the Daily Drive (owner 2026-11-22, mockup A: play by play). The link is
   /play?c=<signed code>&n=<name>: the code holds the sender's date and the tier gained on each play, never an answer.
   play.js calls load() before it asks for a puzzle, invite() in place of the title screen, and results() on the end
   screen. Everything a sender types (their name) is only ever set as text. */
(function () {
  "use strict";
  var F = "var(--cond,'Barlow Condensed','Arial Narrow',sans-serif)";
  var CSS = ".ch-over{position:fixed;inset:0;z-index:60;overflow-y:auto;display:grid;place-items:center;padding:calc(env(safe-area-inset-top,0px) + 16px) 14px calc(env(safe-area-inset-bottom,0px) + 16px);background:radial-gradient(700px 420px at 50% 0,rgba(52,211,153,.16),transparent 70%),#08100d}" +
    ".ch-box{background:#18181b;border:1px solid rgba(255,255,255,.09);border-radius:20px;padding:18px 16px;text-align:center}.ch-invite{width:min(420px,100%)}" +
    ".ch-box .ch-kick{font:800 15px/1.2 " + F + ";letter-spacing:.16em;text-transform:uppercase;color:var(--accent);margin:0 0 10px}" +
    ".ch-box .ch-h{font:italic 900 clamp(32px,10vw,44px)/1.02 " + F + ";text-transform:uppercase;color:#fff;margin:0 0 12px;overflow-wrap:anywhere}.ch-box .ch-h em{font-style:inherit;color:#ffab1a}" +
    ".ch-box p{color:var(--muted);font-size:15px;line-height:1.45;margin:0 0 14px}.ch-box .dd-btn{width:100%}" +
    ".ch-card{width:min(520px,100%);margin:0 auto 14px;display:grid;gap:12px;grid-template-columns:minmax(0,1fr)}" +
    ".ch-scores{display:grid;grid-template-columns:minmax(0,1fr) auto minmax(0,1fr);gap:8px;align-items:center}.ch-scores span{display:block;font:800 17px/1.2 " + F + ";letter-spacing:.1em;text-transform:uppercase;color:var(--muted);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}" +
    ".ch-scores b{display:block;font:900 clamp(56px,18vw,82px)/1 " + F + ";color:#fff}.ch-scores .them b{color:#ffab1a}.ch-scores i{font:800 14px/1 " + F + ";font-style:normal;text-transform:uppercase;color:var(--muted)}" +
    ".ch-table{padding:10px 12px}.ch-row{display:grid;grid-template-columns:66px minmax(0,1fr) 66px;gap:8px;align-items:center;padding:8px 0;border-top:1px solid rgba(255,255,255,.08)}.ch-row.head{border:0;padding:2px 0 6px;font:800 13px/1.2 " + F + ";letter-spacing:.1em;text-transform:uppercase;color:var(--muted)}.ch-row.head span{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}" +
    ".ch-cell{border:1px solid transparent;border-radius:12px;padding:6px 2px;font-size:19px;line-height:1.15}.ch-cell b{display:block;font:900 19px/1.1 " + F + ";color:#fff}.ch-cell.zero b{color:var(--muted)}.ch-cell.win{border-color:rgba(52,211,153,.55);background:rgba(52,211,153,.14)}.ch-cell.them.win{border-color:rgba(255,171,26,.55);background:rgba(255,171,26,.14)}" +
    ".ch-q b{display:block;font:800 13px/1.2 " + F + ";letter-spacing:.12em;text-transform:uppercase;color:var(--muted)}.ch-q span{display:block;font-size:13.5px;line-height:1.35;color:var(--muted)}" +
    ".ch-acts{display:grid;grid-template-columns:1fr 1fr;gap:10px}.ch-acts .dd-btn{font-size:14px;letter-spacing:.04em;padding-left:6px;padding-right:6px}" +
    ".ch-send{display:grid;gap:8px;margin:12px 0 10px}.ch-send label{display:grid;gap:4px;font-size:13px;color:var(--muted);text-align:left}.ch-send input{width:100%;min-height:44px;border-radius:10px;border:1px solid rgba(255,255,255,.16);background:#0e0e11;color:#fff;font:600 16px var(--sans);padding:0 12px}.ch-send small{font-size:12px;color:var(--muted)}" +
    ".ch-note{position:fixed;left:50%;transform:translateX(-50%);bottom:calc(env(safe-area-inset-bottom,0px) + 76px);z-index:70;width:min(420px,calc(100% - 24px));background:#18181b;border:1px solid rgba(255,255,255,.16);border-radius:12px;padding:12px 14px;text-align:center;font-size:14px;color:#fff;box-shadow:0 10px 30px #000}";

  var cur = null;          // the challenge this page was opened with: {code, name, date, tiers, yards}
  var notice = "";         // why a link couldn't be used

  function css() { if (document.getElementById("ch-css")) return; var s = document.createElement("style"); s.id = "ch-css"; s.textContent = CSS; document.head.appendChild(s); }
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function add(parent) { for (var i = 1; i < arguments.length; i++) if (arguments[i]) parent.appendChild(arguments[i]); return parent; }
  function button(cls, text, go) { var b = el("button", cls, text); b.type = "button"; if (go) b.addEventListener("click", function () { go(b); }); return b; }
  function get(k) { try { return window.localStorage.getItem(k) || ""; } catch (e) { return ""; } }
  function set(k, v) { try { window.localStorage.setItem(k, v); } catch (e) { /* storage blocked */ } }
  function clean(s) { return String(s || "").replace(/[\u0000-\u001f\u007f-\u009f]/g, " ").replace(/\s+/g, " ").trim().slice(0, 20); }
  function day(iso) { return new Date(iso + "T12:00:00").toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric" }); }
  function shortDay(iso) { return new Date(iso + "T12:00:00").toLocaleDateString("en-US", { month: "short", day: "numeric" }); }
  function headline(parts) {          // [["ALEX", true], [" wins by 40"]]: the true parts are set in the friend's color
    var h = el("h2", "ch-h");
    parts.forEach(function (p) { h.appendChild(p[1] ? el("em", "", p[0]) : document.createTextNode(p[0])); });
    return h;
  }

  // fetch that gives up after 15 s and never shows a developer message: an HTML error page becomes a plain sentence
  function fetchJson(path, opts) {
    var ctl = window.AbortController ? new AbortController() : null, timer = null, o = {};
    for (var k in (opts || {})) o[k] = opts[k];
    if (ctl) { o.signal = ctl.signal; timer = setTimeout(function () { ctl.abort(); }, 15000); }
    return fetch(path, o).then(function (r) {
      return r.text().then(function (txt) { var j = null; try { j = txt ? JSON.parse(txt) : null; } catch (e) { j = null; } return { r: r, j: j }; });
    }).then(function (x) { if (timer) clearTimeout(timer); return x; },
            function () { if (timer) clearTimeout(timer); throw new Error("Couldn't reach the server. Try again."); });
  }

  function load() {
    var q = new URLSearchParams(window.location.search), code = q.get("c");
    cur = null; notice = "";
    if (!code) return Promise.resolve(null);
    return fetchJson("/api/play/challenge?c=" + encodeURIComponent(code)).then(function (x) {
      if (!x.r.ok || !x.j) throw new Error(x.j && typeof x.j.detail === "string" && x.j.detail ? x.j.detail : "That challenge link didn't work.");
      return x.j;
    }).then(function (j) {
      cur = { code: code, name: clean(q.get("n")) || "Your friend", date: j.date, tiers: j.tiers, yards: j.yards };
      return cur;
    }).catch(function (e) { notice = e.message; return null; });
  }

  // The first screen for someone who was sent a link. Returns true when it covers the page (the title screen stays off).
  function invite(puzzle, root, kickoff) {
    css();
    if (!cur || cur.date !== puzzle.date) {
      if (notice) { var n = el("div", "ch-note", notice); n.setAttribute("role", "status"); document.body.appendChild(n); setTimeout(function () { n.remove(); }, 7000); notice = ""; }
      return false;
    }
    var over = el("div", "ch-over"); over.setAttribute("role", "dialog"); over.setAttribute("aria-modal", "true"); over.setAttribute("aria-label", "You've been challenged");
    var go = button("dd-btn", "Kickoff", function () { over.remove(); if (root) root.inert = false; kickoff(); });
    add(over, add(el("div", "ch-box ch-invite"), el("p", "ch-kick", "You've been challenged"),
      headline([[cur.name, true], [" gained " + cur.yards + " yards"]]),
      el("p", "", "Same 7 questions" + (puzzle.date === puzzle.today ? "" : " from " + shortDay(puzzle.date)) + ". Beat " + cur.yards + " and you win. You'll see every play side by side at the end."),
      el("p", "", "Name one player per play. The rarer your answer, the more yards. 25 seconds each."), go));
    if (root) root.inert = true;
    document.body.appendChild(over);
    go.focus({ preventScroll: true });
    return true;
  }

  function roll(b, to) {              // broadcast score count-up (skipped with reduced motion)
    if (!to || (window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches)) return;
    var t0 = 0; b.textContent = "0";
    (function tick(now) { t0 = t0 || now; var u = Math.min(1, (now - t0 - 350) / 1000); if (u > 0) b.textContent = String(Math.round(to * (1 - Math.pow(1 - u, 3)))); if (u < 1) requestAnimationFrame(tick); })(performance.now());
  }

  function compare(o, send) {
    var mine = o.rec.yards, theirs = cur.yards, diff = mine - theirs, card = el("div", "ch-card");
    var line = !diff ? [["Dead even"]] : diff > 0 ? [["You win by " + diff]] : [[cur.name, true], [" wins by " + -diff]];
    function side(label, yards, cls) { var b = el("b", "", String(yards)); roll(b, yards); return add(el("div", cls + (yards > (cls ? mine : theirs) ? " lead" : "")), el("span", "", label), b); }
    var table = add(el("div", "ch-box ch-table"), add(el("div", "ch-row head"), el("span", "", "You"), el("span", "", "Play by play"), el("span", "", cur.name)));
    o.puzzle.prompts.forEach(function (p, i) {
      var a = o.rec.tiers[i] || 0, b = cur.tiers[i] || 0;
      function cell(t, other, cls) {
        var y = t ? o.tiers[t][1] : 0, c = el("div", "ch-cell " + cls + (t > other ? " win" : "") + (t ? "" : " zero"));
        return add(c, el("div", "", t ? o.tiers[t][2] : o.sack), el("b", "", t ? "+" + y : "0"));
      }
      add(table, add(el("div", "ch-row"), cell(a, b, "you"), add(el("div", "ch-q"), el("b", "", "Play " + (i + 1)), el("span", "", p.text)), cell(b, a, "them")));
    });
    var back = button("dd-btn", "Send it back", function (btn) { send(btn, "I got " + mine + " yards on your Daily Drive challenge. Beat me."); });
    var other = button("dd-btn alt", "Challenge someone", function (btn) { send(btn); });
    back.disabled = other.disabled = true;
    add(card, add(el("div", "ch-box"), el("p", "ch-kick", "The Daily Drive · " + day(o.puzzle.date) + " · Challenge"), headline(line),
        add(el("div", "ch-scores" + (diff > 0 ? " you-win" : diff < 0 ? " they-win" : "")), side("You", mine, ""), el("i", "", "vs"), side(cur.name, theirs, "them"))),
      table, add(el("div", "ch-acts"), back, other));
    return { card: card, ready: function () { back.disabled = other.disabled = false; }, gone: function () { back.parentNode.remove(); } };
  }

  // End screen. o: {puzzle, rec, device, saving, sum, share, top, tiers, sack, send(text, button)}.
  function results(o) {
    css();
    var date = o.puzzle.date, made = null, input = null, vs = null;
    function link() {        // this player's challenge link, with the name they typed
      var name = clean(input && input.value) || "";
      if (name) set("dd.name", name);
      var base = o.puzzle.share_url || window.location.origin + "/play?src=dd-share";
      return base + (base.indexOf("?") < 0 ? "?" : "&") + "c=" + encodeURIComponent(made.code) + (name ? "&n=" + encodeURIComponent(name) : "");
    }
    function text(line) {
      var url = link();
      var when = date === o.puzzle.today ? "today's Daily Drive" : "the " + shortDay(date) + " Daily Drive";
      return (line || "I got " + made.yards + " yards on " + when + ". Beat me.") + "\n" + url;
    }
    function send(btn, line) { if (made) o.send(text(line), btn); }          // synchronous: share sheets need the tap
    if (cur && cur.date === date && cur.code !== get("dd.ch.mine") && o.top.parentNode) {
      vs = compare(o, send);
      o.top.parentNode.insertBefore(vs.card, o.top);
    }
    return o.saving.catch(function () { return null; }).then(function () {
      return fetchJson("/api/play/challenge", { method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ date: date, device_id: o.device, tokens: o.rec.tokens || [] }) });
    }).then(function (x) { return x.r.ok ? x.j : null; }).then(function (j) {
      if (!j || !j.available) { if (vs) vs.gone(); return; }
      made = j; set("dd.ch.mine", j.code);
      var box = el("div", "ch-send"), label = el("label", "", "Your name, so your friend knows it's you");
      input = el("input"); input.type = "text"; input.maxLength = 20; input.autocomplete = "nickname";
      input.value = get("dd.name") || clean(j.name);
      label.appendChild(input);
      // One button: "Share result" now carries the challenge link, so a friend who opens it plays the same 7 questions.
      add(box, label, el("small", "", date === o.puzzle.today ? "Shared results include a challenge link that works until the end of tomorrow (ET)." : "Shared results include a challenge link that works until midnight ET tonight."));
      o.sum.insertBefore(box, o.share);
      if (o.useLink) o.useLink(link);
      o.share.textContent = "Share and challenge a friend";
      if (vs) vs.ready();
    }).catch(function () { if (vs) vs.gone(); });
  }

  window.DDChallenge = { load: load, invite: invite, results: results };
})();
