// Playoff Bracket on My Team: the league's REAL fantasy bracket (GET /api/myteam/bracket, engine/bracket.py).
// Loaded after app.js, so api(), esc(), proxyImg() and showToast() are in scope. Every API string goes through esc().
// The entry card only appears once the server says a real bracket exists; the sheet only draws once the data is in.
// Motion is CSS transform/opacity (plus one stroke-dashoffset draw on the connector lines) and is switched off
// entirely under prefers-reduced-motion. While a round is live the open sheet refreshes every 30 s.
(function () {
  "use strict";

  const POLL_MS = 30000;
  const TROPHY = '<svg class="pb-trophy-svg" viewBox="0 0 48 48" aria-hidden="true" focusable="false"><path d="M14 6h20v10a10 10 0 0 1-20 0V6Z" fill="currentColor"/><path d="M14 9H7v4a7 7 0 0 0 7 7M34 9h7v4a7 7 0 0 1-7 7" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round"/><path d="M21 26h6v7h-6zM15 41h18l-2-8H17z" fill="currentColor"/><rect x="13" y="40" width="22" height="3" rx="1.5" fill="currentColor"/></svg>';
  const PB = { data: null, which: "winners", open: false, timer: null, epoch: 0, lastFocus: null, ro: null, cache: {} };

  const reduced = () => !!(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches);
  const initials = (n) => String(n || "?").replace(/[^A-Za-z0-9 ]/g, "").trim().split(/\s+/).slice(0, 2).map((w) => w[0]).join("").toUpperCase() || "?";
  const sc = (v) => (v == null ? "" : Number(v).toFixed(2));

  function avatar(t) {
    return t.avatar ? `<img class="pb-av" src="${proxyImg(t.avatar)}" data-fb-hide="1" alt="" loading="lazy">`
      : `<span class="pb-av pb-av-ini" aria-hidden="true">${esc(initials(t.name))}</span>`;
  }

  // only a "winner of match N" feed draws a connector line; a loser feed (3rd place) stays unlinked
  const wireAttr = (t) => (t.from_kind === "w" && t.from_match != null ? ` data-from="${esc(t.from_match)}"` : "");

  function sideHtml(t, m) {
    if (t.tbd) {
      return `<div class="pb-side tbd"${wireAttr(t)}><span class="pb-seed">?</span><span class="pb-name">TBD</span><span class="pb-from">${esc(t.from)}</span></div>`;
    }
    const cls = ["pb-side", t.won ? "won" : "", t.lost ? "lost" : "", t.is_mine ? "mine" : ""].filter(Boolean).join(" ");
    const aria = `${t.name}${t.seed ? `, seed ${t.seed}` : ""}${t.score != null ? `, ${sc(t.score)} points` : ""}${t.won ? ", advanced" : ""}`;
    return `<div class="${cls}" role="group" aria-label="${esc(aria)}"${wireAttr(t)}>
      <span class="pb-seed">${t.seed == null ? "" : esc(t.seed)}</span>${avatar(t)}
      <span class="pb-name">${esc(t.name)}</span>${t.is_mine ? '<i class="pb-you">YOU</i>' : ""}
      <span class="pb-score${t.won ? " win" : ""}">${t.score == null ? (m.status === "set" && t.record ? `<small>${esc(t.record)}</small>` : "") : sc(t.score)}</span></div>`;
  }

  function matchHtml(m, finalRound) {
    const title = m.place === 1 ? "Championship" : m.place ? `${m.place === 3 ? "3rd place" : `${m.place}th place`}` : `Match ${m.id}`;
    const live = m.status === "live";
    const champ = m.place === 1;
    return `<article class="pb-match st-${esc(m.status)}${m.is_mine ? " mine" : ""}${champ ? " champ" : ""}" data-m="${esc(m.id)}" aria-label="${esc(title)}">
      <header class="pb-mh"><span>${champ ? TROPHY : ""}${esc(title)}</span>${live ? '<b class="pb-live"><i></i>LIVE</b>' : m.status === "done" ? "<em>FINAL</em>" : ""}</header>
      ${m.teams.map((t) => sideHtml(t, m)).join("")}</article>`;
  }

  function roundHtml(r, idx) {
    return `<section class="pb-round st-${esc(r.status)}" data-r="${esc(r.round)}" style="--ri:${idx}" aria-label="${esc(r.label)}">
      <h3 class="pb-rh"><span>${esc(r.label)}</span><small>Week ${esc(r.week)}</small></h3>
      <div class="pb-col">${r.matchups.map((m) => matchHtml(m)).join("")}</div></section>`;
  }

  function statusLine(d) {
    if (d.which !== "winners") return "Consolation bracket. Real results, no title on the line.";
    if (d.champion && d.champion.roster_id === d.my_roster_id) return "You are the league champion.";
    if (!d.in_bracket) return d.champion ? `${esc(d.champion.name)} won the title.` : "Your team is not in this bracket.";
    if (d.alive === false) return "Your run is over. Your path stays lit below.";
    const mine = d.rounds.flatMap((r) => r.matchups.map((m) => [r, m])).filter(([, m]) => m.is_mine && (d.which !== "winners" || m.place == null || m.place === 1)).pop();
    if (!mine) return "";
    const [r, m] = mine;
    const opp = m.teams.find((t) => !t.is_mine);
    if (m.status === "live") return `Live now in the ${esc(r.label)}${opp && !opp.tbd ? ` vs ${esc(opp.name)}` : ""}.`;
    return `You are alive. Next: ${esc(r.label)}${opp && !opp.tbd ? ` vs ${esc(opp.name)}` : ""}.`;
  }

  function sheetHtml(d) {
    const done = d.champion ? `<div class="pb-champ-banner"><span class="pb-champ-ico">${TROPHY}</span><div><small>League champion</small><b>${esc(d.champion.name)}</b></div></div>` : "";
    const hasConsolation = d.which === "winners" || PB.cache.losers;
    return `<div class="pb-sheet" role="dialog" aria-modal="true" aria-labelledby="pb-title" tabindex="-1">
      <header class="pb-head">
        <div class="pb-head-t"><span class="pb-kicker">${TROPHY}Playoffs${d.has_live ? '<b class="pb-live"><i></i>LIVE</b>' : ""}</span>
          <h2 id="pb-title">${esc(d.league_name || "League")} bracket</h2>
          <p class="pb-status">${statusLine(d)}</p></div>
        <button type="button" class="pb-x" id="pb-close" aria-label="Close bracket">✕</button>
      </header>
      ${hasConsolation ? `<div class="pb-tabs" role="tablist" aria-label="Bracket"><button role="tab" class="${d.which === "winners" ? "on" : ""}" data-which="winners" aria-selected="${d.which === "winners"}">Championship</button><button role="tab" class="${d.which === "losers" ? "on" : ""}" data-which="losers" aria-selected="${d.which === "losers"}">Consolation</button></div>` : ""}
      <nav class="pb-chips" aria-label="Jump to round">${d.rounds.map((r) => `<button type="button" data-jump="${esc(r.round)}" class="${r.status === "live" ? "live" : ""}">${esc(r.label)}</button>`).join("")}</nav>
      ${done}
      <div class="pb-scroll" tabindex="0" aria-label="Bracket, scroll sideways for later rounds"><div class="pb-board">
        <svg class="pb-wires" aria-hidden="true"></svg>
        ${d.rounds.map(roundHtml).join("")}</div></div>
      ${d.note ? `<p class="pb-note">${esc(d.note)}</p>` : ""}
    </div>`;
  }

  // ---- connector lines: a path from each winner-feeds-match link, measured from the real layout ------------------
  function drawWires(root, animate) {
    const board = root.querySelector(".pb-board"), svg = root.querySelector(".pb-wires");
    if (!board || !svg || !PB.data) return;
    const b = board.getBoundingClientRect();
    svg.setAttribute("width", board.scrollWidth); svg.setAttribute("height", board.scrollHeight);
    const byId = {};
    PB.data.rounds.forEach((r) => r.matchups.forEach((m) => { byId[m.id] = m; }));
    let out = "", n = 0;
    root.querySelectorAll(".pb-side[data-from]").forEach((slot) => {
      const from = slot.dataset.from;
      const src = from && board.querySelector(`.pb-match[data-m="${CSS.escape(from)}"]`);
      if (!src) return;
      const dst = slot.closest(".pb-match"), s = src.getBoundingClientRect(), t = slot.getBoundingClientRect();
      const x1 = s.right - b.left, y1 = s.top + s.height / 2 - b.top, x2 = t.left - b.left, y2 = t.top + t.height / 2 - b.top, mid = x1 + (x2 - x1) / 2;
      const sm = byId[from];
      const cls = ["pb-wire", sm && sm.status === "done" ? "adv" : "", sm && sm.is_mine && sm.winner === PB.data.my_roster_id ? "mine" : ""].filter(Boolean).join(" ");
      out += `<path class="${cls}" style="--wi:${n++}" pathLength="1" d="M${x1.toFixed(1)} ${y1.toFixed(1)}H${mid.toFixed(1)}V${y2.toFixed(1)}H${x2.toFixed(1)}"/>`;
    });
    svg.innerHTML = out;
    svg.classList.toggle("go", !!animate);
    svg.classList.toggle("still", !animate);
  }

  function updateChips(root) {
    const sc = root.querySelector(".pb-scroll");
    if (!sc) return;
    const cols = [...root.querySelectorAll(".pb-round")];
    let best = cols[0], dist = Infinity;
    cols.forEach((c) => { const d = Math.abs(c.offsetLeft - sc.scrollLeft); if (d < dist) { dist = d; best = c; } });
    root.querySelectorAll(".pb-chips button").forEach((x) => x.classList.toggle("on", best && x.dataset.jump === best.dataset.r));
  }

  function jumpTo(root, round, smooth) {
    const sc = root.querySelector(".pb-scroll"), col = root.querySelector(`.pb-round[data-r="${round}"]`);
    if (sc && col) sc.scrollTo({ left: Math.max(0, col.offsetLeft - 12), behavior: smooth && !reduced() ? "smooth" : "auto" });
  }

  function currentRound(d) {
    const live = d.rounds.find((r) => r.status === "live");
    if (live) return live.round;
    const mine = d.rounds.filter((r) => r.matchups.some((m) => m.is_mine)).pop();
    const next = d.rounds.find((r) => r.status !== "done");
    return (next || mine || d.rounds[d.rounds.length - 1]).round;
  }

  // an identifying selector for the focused control, so a repaint can put focus back on its replacement
  function focusSelector(el) {
    if (el.id) return "#" + CSS.escape(el.id);
    if (el.dataset && el.dataset.jump != null) return `[data-jump="${CSS.escape(el.dataset.jump)}"]`;
    if (el.dataset && el.dataset.which != null) return `[data-which="${CSS.escape(el.dataset.which)}"]`;
    if (el.classList && el.classList.contains("pb-scroll")) return ".pb-scroll";
    return null;
  }

  function paint(first) {
    const host = document.getElementById("pb-root");
    if (!host || !PB.data) return;
    const keep = host.querySelector(".pb-scroll");
    const left = keep ? keep.scrollLeft : null;
    const ae = document.activeElement;
    const focusSel = ae && host.contains(ae) ? focusSelector(ae) : null;
    host.innerHTML = sheetHtml(PB.data);
    if (focusSel) { const again = host.querySelector(focusSel); if (again) again.focus({ preventScroll: true }); }
    host.classList.toggle("pb-still", !first || reduced());
    const root = host;
    root.querySelector("#pb-close").addEventListener("click", closeSheet);
    root.querySelectorAll(".pb-tabs button").forEach((b) => b.addEventListener("click", () => switchWhich(b.dataset.which)));
    root.querySelectorAll(".pb-chips button").forEach((b) => b.addEventListener("click", () => jumpTo(root, b.dataset.jump, true)));
    const scroller = root.querySelector(".pb-scroll");
    let raf = 0;
    scroller.addEventListener("scroll", () => { cancelAnimationFrame(raf); raf = requestAnimationFrame(() => updateChips(root)); }, { passive: true });
    requestAnimationFrame(() => {
      drawWires(root, first && !reduced());
      if (left != null && !first) scroller.scrollLeft = left; else jumpTo(root, currentRound(PB.data), false);
      updateChips(root);
    });
    if (PB.ro) PB.ro.disconnect();
    if (typeof ResizeObserver === "function") {
      // the first callback just reports the initial size; redrawing then would cancel the draw-in. Redraw only on a real size change.
      let lw = -1, lh = -1;
      PB.ro = new ResizeObserver((entries) => {
        const r = entries && entries[0] && entries[0].contentRect;
        const w = r ? Math.round(r.width) : -1, h = r ? Math.round(r.height) : -1;
        if (lw === -1 && lh === -1) { lw = w; lh = h; return; }
        if (w === lw && h === lh) return;
        lw = w; lh = h; drawWires(root, false);
      });
      PB.ro.observe(root.querySelector(".pb-board"));
    }
  }

  async function fetchBracket(which) {
    return api(`/api/myteam/bracket?which=${which}`);
  }

  function unavailableHtml(msg) {
    return `<div class="pb-sheet pb-empty" role="dialog" aria-modal="true" aria-labelledby="pb-title" tabindex="-1">
      <button type="button" class="pb-x" id="pb-close" aria-label="Close">✕</button>
      <div class="pb-empty-ico">${TROPHY}</div><h2 id="pb-title">Bracket unavailable</h2><p>${esc(msg)}</p></div>`;
  }

  function showMessage(msg) {
    const host = document.getElementById("pb-root");
    if (!host) return;
    host.innerHTML = unavailableHtml(msg);
    host.querySelector("#pb-close").addEventListener("click", closeSheet);
  }

  async function switchWhich(which) {
    if (which === PB.which) return;
    const epoch = PB.epoch;
    let d = PB.cache[which];
    try { d = d || await fetchBracket(which); } catch (e) { return showToast("Couldn't load that bracket. Try again in a minute."); }
    if (epoch !== PB.epoch || !PB.open) return;
    if (!d || !d.available) return showToast(d && d.reason ? d.reason : "That bracket isn't available.");
    PB.epoch++;        // bump only on success: a failed switch leaves the pending live poll alive
    PB.cache[which] = d; PB.which = which; PB.data = d;
    paint(true);
    schedule();
  }

  function schedule() {
    clearTimeout(PB.timer);
    PB.timer = null;
    if (!PB.open || !PB.data || !PB.data.has_live) return;
    const epoch = PB.epoch;
    PB.timer = setTimeout(async () => {
      if (!PB.open || epoch !== PB.epoch) return;
      if (document.hidden) return schedule();
      try {
        const d = await fetchBracket(PB.which);
        if (!PB.open || epoch !== PB.epoch) return;
        if (d && d.available) { PB.data = PB.cache[PB.which] = d; paint(false); }
      } catch (e) { /* keep what is on screen */ }
      schedule();
    }, POLL_MS);
  }

  function onKey(e) {
    if (!PB.open) return;
    if (e.key === "Escape") { e.preventDefault(); closeSheet(); }
    if (e.key === "Tab") {
      const overlay = document.getElementById("pb-overlay");
      if (overlay && !overlay.contains(document.activeElement)) {
        e.preventDefault();
        const f = overlay.querySelector("button, [tabindex='0']");
        if (f) f.focus();
        return;
      }
      const nodes = [...document.querySelectorAll("#pb-overlay button, #pb-overlay [tabindex='0']")].filter((n) => n.offsetParent !== null);
      if (!nodes.length) return;
      const first = nodes[0], last = nodes[nodes.length - 1];
      if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
      else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
    }
  }

  function closeSheet() {
    PB.open = false; PB.epoch++;
    clearTimeout(PB.timer);
    if (PB.ro) { PB.ro.disconnect(); PB.ro = null; }
    document.removeEventListener("keydown", onKey);
    const o = document.getElementById("pb-overlay");
    if (o) o.remove();
    document.documentElement.classList.remove("modal-open"); document.body.classList.remove("modal-open");
    if (PB.lastFocus && document.contains(PB.lastFocus)) PB.lastFocus.focus();
  }

  async function openSheet() {
    if (PB.open) return;
    PB.open = true; PB.which = "winners"; PB.lastFocus = document.activeElement;
    const epoch = ++PB.epoch;
    const o = document.createElement("div");
    o.id = "pb-overlay"; o.className = "pb-overlay";
    o.innerHTML = `<div id="pb-root" class="pb-root"><div class="pb-sheet pb-loading" role="dialog" aria-modal="true" aria-label="Loading bracket" tabindex="-1"><div class="pb-spin" aria-hidden="true"></div><p>Loading the bracket…</p></div></div>`;
    o.addEventListener("click", (e) => { if (e.target === o) closeSheet(); });
    document.body.appendChild(o);
    document.documentElement.classList.add("modal-open"); document.body.classList.add("modal-open");
    document.addEventListener("keydown", onKey);
    o.querySelector(".pb-sheet").focus();
    let d = PB.cache.winners;
    try { d = await fetchBracket("winners"); } catch (e) { if (!d) { if (PB.open && epoch === PB.epoch) showMessage("Couldn't load the bracket. Try again in a minute."); return; } }
    if (!PB.open || epoch !== PB.epoch) return;
    if (!d || !d.available) return showMessage(d && d.reason ? d.reason : "Bracket unavailable for this league.");
    PB.cache.winners = PB.data = d; PB.at = Date.now();
    paint(true);
    const sheet = document.querySelector("#pb-root .pb-sheet");
    if (sheet) sheet.focus({ preventScroll: true });
    schedule();
    if (!PB.cache.losers) fetchBracket("losers").then((x) => { if (x && x.available) { PB.cache.losers = x; if (PB.open && PB.which === "winners" && !document.querySelector(".pb-tabs")) paint(false); } }).catch(() => {});
  }

  // ---- the entry card on My Team: appears only when a real bracket exists ---------------------------------------
  function mount(content, data, team) {
    if (!content || !data || (team && team.platform === "espn")) return;
    const reg = data.regular_season_weeks || 14, wk = data.live_week || data.nfl_week || 0;
    if (wk <= reg) return;
    const hint = content.querySelector(".mt-hint");
    if (!hint) return;
    const slot = document.createElement("div");
    slot.className = "pb-entry-slot";
    hint.insertAdjacentElement("afterend", slot);
    entry(slot, String((team && (team.league_id || team.roster_id)) || data.league_name || "") + ":" + wk);
  }

  // Draws the entry card into `slot` once a real bracket is known (My Team and My League both use it); `shown` runs then.
  function entry(slot, key, shown) {
    // keep the cache across mounts for the same league + week; never reset it while the sheet is open
    if (!PB.open && PB.key !== key) { PB.cache = {}; PB.at = 0; PB.key = key; }
    PB.key = key;
    // a re-render within a minute reuses the cached bracket instead of asking the server again
    if (PB.cache.winners && PB.at && Date.now() - PB.at < 60000) { draw(PB.cache.winners); return; }
    fetchBracket("winners").then((d) => {
      if (d && d.available) { PB.cache.winners = d; PB.at = Date.now(); }
      draw(d);
    }).catch(() => { /* no bracket card rather than a broken one */ });
    function draw(d) {
      if (!d || !d.available || !document.body.contains(slot)) return;
      const status = d.champion ? `${esc(d.champion.name)} took the title` : d.has_live ? "Live scores inside" : d.in_bracket ? "See your road to the title" : "See who is playing for the title";
      slot.innerHTML = `<button type="button" class="pb-entry${d.has_live ? " live" : ""}" id="pb-open"><span class="pb-entry-ico">${TROPHY}</span>
        <span class="pb-entry-t"><b>Playoff Bracket${d.has_live ? '<i class="pb-live"><i></i>LIVE</i>' : ""}</b><small>${status}</small></span><span class="pb-entry-go" aria-hidden="true">›</span></button>`;
      slot.querySelector("#pb-open").addEventListener("click", openSheet);
      if (shown) shown(d);
    }
  }

  window.PlayoffBracket = { mount, entry, open: openSheet, close: closeSheet, _state: PB };
})();
