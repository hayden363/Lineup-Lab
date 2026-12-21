/* Mock Draft tab (2027 NFL Draft, round 1). Data: /api/mockdraft. The draft logic at the top has no DOM in it, so
   tests/test_mock_draft.py runs it under node. Uses app.js's esc / api / proxyImg / initialsAvatarUri at run time. */
(function () {
  "use strict";

  // ---------------------------------------------------------------- draft logic ----
  const ROUND = 32;
  const AUTO_WEIGHTS = [0.6, 0.23, 0.11, 0.06];   // the computer takes one of the best 4 left, mostly the best

  function available(state, prospects) {
    const taken = new Set(state.picks.map((p) => p.id));
    return prospects.filter((p) => !taken.has(p.id));
  }

  // Needs-aware computer: the highest-ADP player left who fills one of the team's listed needs goes to the front of
  // the pool (where the weights favour him) when he is within NEED_WINDOW consensus spots of the best player left.
  const NEED_WINDOW = 6;
  function needsMap(data) {
    const out = {}, t = data && data.needs && data.needs.teams;
    if (t) for (const k of Object.keys(t)) out[k] = t[k].map((n) => n.pos);
    return out;
  }

  function autoPick(state, prospects, rng, needs) {
    const sorted = available(state, prospects).sort((a, b) => a.consensus_rank - b.consensus_rank);
    const want = needs && !isDone(state) ? needs[state.order[state.picks.length]] : null;
    if (want && want.length && sorted.length) {
      const fit = sorted.find((p) => want.includes(p.position));
      if (fit && fit !== sorted[0] && fit.consensus_rank - sorted[0].consensus_rank <= NEED_WINDOW) {
        sorted.splice(sorted.indexOf(fit), 1);
        sorted.unshift(fit);
      }
    }
    const pool = sorted.slice(0, AUTO_WEIGHTS.length);
    if (!pool.length) return null;
    const total = pool.reduce((s, _, i) => s + AUTO_WEIGHTS[i], 0);
    let roll = (rng || Math.random)() * total;
    for (let i = 0; i < pool.length; i++) { roll -= AUTO_WEIGHTS[i]; if (roll < 0) return pool[i]; }
    return pool[pool.length - 1];
  }

  const isDone = (state) => state.picks.length >= ROUND;
  const onClock = (state) => (isDone(state) ? null : state.order[state.picks.length]);
  const isUsersTurn = (state) => !isDone(state) && (state.mode === "all" || onClock(state) === state.team);

  // The best player left by our consensus board (the same order the computer follows), or null when none are left.
  function bestAvailable(state, prospects) {
    let best = null;
    for (const p of available(state, prospects)) if (!best || p.consensus_rank < best.consensus_rank) best = p;
    return best;
  }

  // One computer pick, for the slow / normal speeds that show the picks coming in one at a time.
  function autoStep(state, prospects, rng, needs) {
    if (isDone(state) || isUsersTurn(state)) return null;
    const p = autoPick(state, prospects, rng, needs);
    if (p) state.picks.push({ id: p.id, own: false });
    return p;
  }

  function runAuto(state, prospects, rng, needs) {
    while (!isDone(state) && !isUsersTurn(state)) {
      const p = autoPick(state, prospects, rng, needs);
      if (!p) break;
      state.picks.push({ id: p.id, own: false });
    }
    return state;
  }

  function newState(data, mode, team, rng, stepwise) {
    const state = { v: 1, updated: data.updated, mode, team: mode === "team" ? team : null,
      order: data.order.picks.map((k) => k.team), picks: [], submit: null };
    return stepwise ? state : runAuto(state, data.prospects, rng, needsMap(data));
  }

  function userPick(state, id, prospects, rng, stepwise, needs) {
    if (!isUsersTurn(state) || !available(state, prospects).some((p) => p.id === id)) return false;
    state.picks.push({ id, own: true });
    if (!stepwise) runAuto(state, prospects, rng, needs);
    return true;
  }

  const canUndo = (state) => state.picks.some((p) => p.own);

  // Back to just before the person's latest pick (computer picks made after it go with it).
  function undo(state) {
    for (let i = state.picks.length - 1; i >= 0; i--) {
      if (state.picks[i].own) { state.picks.length = i; state.submit = null; return true; }
    }
    return false;
  }

  // A saved mock survives a weekly update only if the pick order and every picked player are still there.
  function restore(saved, data) {
    if (!saved || saved.v !== 1 || !Array.isArray(saved.picks) || !Array.isArray(saved.order)) return null;
    const ids = new Set(data.prospects.map((p) => p.id));
    const order = data.order.picks.map((k) => k.team);
    if (saved.order.join() !== order.join() || saved.picks.some((p) => !p || !ids.has(p.id))) return null;
    if (saved.updated !== data.updated) saved.updated = data.updated;
    return saved;
  }

  const core = { ROUND, NEED_WINDOW, needsMap, bestAvailable, autoStep, autoPick, available, newState, userPick, undo, canUndo, restore, isDone, isUsersTurn, onClock };
  if (typeof module !== "undefined" && module.exports) { module.exports = core; return; }

  // ---------------------------------------------------------------- page ----
  const KEY = "ll_mockdraft_v1";
  const POS_ORDER = ["QB", "RB", "WR", "TE", "OT", "IOL", "EDGE", "DL", "LB", "CB", "S"];
  const view = { data: null, draft: null, loading: false, setup: { mode: "all", team: null }, q: "", pos: "ALL",
    pane: "players", sort: "consensus", notice: "", sending: false, opener: null,
    speed: "normal", hint: null, timer: 0 };
  const SPEEDS = { slow: 1700, normal: 750, instant: 0 };
  const SPEED_KEY = "ll_mockdraft_speed";
  try { const sp = localStorage.getItem(SPEED_KEY); if (sp in SPEEDS) view.speed = sp; } catch (e) { /* default speed */ }
  // The theme table uses WAS where the pick order says WSH.
  const themeOf = (abbr) => (window.TEAM_THEMES || {})[abbr === "WSH" ? "WAS" : abbr] || null;
  const root = () => document.getElementById("md-root");

  function store() {
    try {
      if (view.draft) localStorage.setItem(KEY, JSON.stringify(view.draft));
      else localStorage.removeItem(KEY);
    } catch (e) { /* storage off: the mock still works until the page closes */ }
  }
  function readSaved() {
    try { return JSON.parse(localStorage.getItem(KEY) || "null"); } catch (e) { return null; }
  }

  const byId = (id) => view.data.prospects.find((p) => p.id === id);
  const pickInfo = (n) => view.data.order.picks[n - 1];
  const llAdp = (p) => view.data.lineup_lab.adp[p.id];
  const niceDate = (iso) => {
    const d = iso ? new Date(iso + "T12:00:00") : null;
    return d && !isNaN(d) ? d.toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric" }) : "unknown date";
  };
  const link = (url, text) => `<a href="${esc(url)}" target="_blank" rel="noopener noreferrer">${esc(text)}</a>`;

  function face(p, cls) {
    const fallback = initialsAvatarUri(p.name);
    const src = p.photo ? proxyImg(p.photo) : fallback;
    return `<img class="${cls}" src="${src}" data-fb="${fallback}" alt="" loading="lazy" decoding="async">`;
  }
  function logo(abbr, cls) {
    return `<img class="${cls || "md-logo"}" src="${proxyImg(`https://a.espncdn.com/i/teamlogos/nfl/500/${abbr.toLowerCase()}.png`)}" data-fb-hide alt="" loading="lazy" decoding="async">`;
  }

  // College logo from the ESPN team id stored with the prospect; nothing at all when the id is unknown or the image fails.
  function schoolLogo(p, cls) {
    if (!p.school_espn_id) return "";
    return `<img class="${cls}" src="${proxyImg(`https://a.espncdn.com/i/teamlogos/ncaa/500/${p.school_espn_id}.png`)}" data-fb-hide alt="" loading="lazy" decoding="async">`;
  }

  // ---- team needs (computed offline from real snap, contract and play-by-play data; see engine/team_needs.py)
  const needsOf = (team) => ((view.data && view.data.needs && view.data.needs.teams[team]) || []);
  const needTitle = (team, n) => `${team} ${n.pos}: ${n.reasons.join("; ")}`;
  // Tappable chips (reasons in the tip); `max` chips then "+N more". A plain text line when `plain`.
  function needChips(team, max, plain) {
    const list = needsOf(team);
    if (!list.length) return "";
    const shown = list.slice(0, max).map((n) => plain
      ? `<span class="md-need" title="${esc(needTitle(team, n))}">${esc(n.pos)}</span>`
      : `<span class="md-need" role="button" tabindex="${plain === false ? 0 : -1}" data-md="need" data-team="${esc(team)}" data-needpos="${esc(n.pos)}" title="${esc(needTitle(team, n))}">${esc(n.pos)}</span>`);
    const more = list.length - shown.length;
    return shown.join("") + (more > 0 ? `<span class="md-need-more">+${more} more</span>` : "");
  }

  function showTip(el) {
    hideTip();
    const team = el.dataset.team, n = needsOf(team).find((x) => x.pos === el.dataset.needpos);
    if (!n) return;
    const tip = document.createElement("div");
    tip.id = "md-tip";
    tip.setAttribute("role", "tooltip");
    tip.innerHTML = `<strong>${esc(team)} · ${esc(n.pos)} need</strong><ul>${n.reasons.map((r) => `<li>${esc(r)}</li>`).join("")}</ul>`;
    document.body.appendChild(tip);
    const r = el.getBoundingClientRect(), w = tip.offsetWidth, h = tip.offsetHeight;
    const left = Math.max(8, Math.min(window.innerWidth - w - 8, r.left + r.width / 2 - w / 2));
    const below = r.bottom + 8 + h <= window.innerHeight || r.top - 8 - h < 0;
    tip.style.left = left + "px";
    tip.style.top = Math.max(8, below ? r.bottom + 8 : r.top - 8 - h) + "px";
    view.tipFor = el;
  }
  function hideTip() {
    const tip = document.getElementById("md-tip");
    if (tip) tip.remove();
    view.tipFor = null;
  }

  function howNeedsHtml() {
    const nd = view.data.needs;
    if (!nd) return "";
    return `<p><strong>Team needs</strong> (as of ${esc(niceDate(nd.as_of))}, through week ${esc(nd.through_week)}): ${esc(nd.method)}</p>
      <p class="md-small">Sources: ${nd.sources.map((s) => link(s.url, s.name)).join(", ")}.</p>`;
  }
  function openHow() {
    closeCard(true);
    view.opener = document.activeElement;
    const overlay = document.createElement("div");
    overlay.id = "md-overlay";
    overlay.innerHTML = `<div class="md-card" role="dialog" aria-modal="true" aria-label="How needs work">
      <div class="md-card-head"><div><h2>How needs work</h2><p class="muted">Computed from real data. Never typed in by hand.</p></div>
        <button type="button" class="md-close" data-md="close" aria-label="Close">×</button></div>
      <div class="md-card-body md-how">${howNeedsHtml()}<p class="md-small">The computer weighs these too: it takes the best player left who fills one of the team's needs when he is within ${NEED_WINDOW} spots of the best player left. The Best available button ignores needs.</p></div></div>`;
    overlay.addEventListener("click", (e) => { if (e.target === overlay) closeCard(); else onClick(e); });
    document.body.appendChild(overlay);
    document.body.classList.add("md-locked");
    overlay.querySelector(".md-close").focus();
  }

  async function load() {
    if (view.loading || !root()) return;
    view.loading = true;
    if (!view.data) root().innerHTML = `<p class="muted">Loading the board…</p>`;
    try {
      view.data = await api("/api/mockdraft");
      const saved = view.draft || readSaved();
      view.draft = restore(saved, view.data);
      view.notice = saved && !view.draft ? "The draft board was updated, so your earlier mock was cleared." : "";
      render();
      maybeSubmit();
      advance();
    } catch (e) {
      if (!view.data) {
        root().innerHTML = `<div class="md-box"><p>${esc(e.message)}</p><button type="button" class="primary-btn" data-md="retry">Try again</button></div>`;
      }
    } finally {
      view.loading = false;
    }
  }

  function render() {
    hideTip();
    if (!view.data) return;
    if (!view.draft) return renderStart();
    if (isDone(view.draft)) return renderResults();
    return renderDraft();
  }

  // ---- start
  function aboutHtml() {
    const d = view.data, o = d.order;
    return `<details class="md-box md-about"><summary>Where this comes from (updated ${esc(niceDate(d.updated))})</summary>
      <p><strong>Projected order</strong> from NFL standings as of ${esc(niceDate(o.as_of))}. ${esc(o.note)} The order is not final.</p>
      ${howNeedsHtml()}
      <p><strong>Traded first round picks:</strong> ${o.trades.map((t) => esc(t.why)).join("; ")}. Sources: ${o.trade_sources.map((s) => link(s.url, s.name)).join(", ")}.</p>
      <p><strong>Consensus ADP</strong> is the average rank across these public boards (read ${esc(niceDate(d.board.sources[0].fetched))}):</p>
      <ul>${d.board.sources.map((s) => `<li>${link(s.url, s.name)}${s.published ? ` · ${esc(niceDate(s.published))}` : ""}</li>`).join("")}</ul>
      <p><strong>Lineup Lab ADP</strong> is the average pick where people took a player in mocks finished here (computer picks don't count). It shows once a player has ${d.lineup_lab.min_drafts} picks. One mock per account counts per board update.</p>
      <p>Photos and college stats: ESPN.</p></details>`;
  }

  function renderStart() {
    const d = view.data, s = view.setup;
    const teams = {};
    d.order.picks.forEach((k) => { (teams[k.team] = teams[k.team] || { name: k.name, picks: [] }).picks.push(k.pick); });
    const card = (mode, title, sub) => `<button type="button" class="md-mode${s.mode === mode ? " on" : ""}" data-md="mode" data-mode="${mode}" aria-pressed="${s.mode === mode}"><strong>${title}</strong><span>${sub}</span></button>`;
    root().innerHTML = `${view.notice ? `<p class="md-notice">${esc(view.notice)}</p>` : ""}
      <div class="md-modes">${card("all", "Draft for every team", "You make all 32 picks.")}${card("team", "Draft for one team", "Everyone else picks automatically.")}</div>
      ${s.mode === "team" ? `<h2 class="md-h2">Pick your team</h2><div class="md-teams">${Object.keys(teams)
        .sort((a, b) => teams[a].picks[0] - teams[b].picks[0])
        .map((a) => `<button type="button" class="md-team${s.team === a ? " on" : ""}" data-md="team" data-team="${esc(a)}" aria-pressed="${s.team === a}">${logo(a)}<span><strong>${esc(teams[a].name)}</strong><em>Pick ${teams[a].picks.join(", ")}</em>${needsOf(a).length ? `<span class="md-needs-row"><i>Needs</i>${needChips(a, 3, true)}</span>` : ""}</span></button>`).join("")}</div>
        <p class="muted md-small">Teams not listed have no first round pick in this projection.</p>` : ""}
      <button type="button" class="primary-btn md-start" data-md="start"${s.mode === "team" && !s.team ? " disabled" : ""}>Start mock draft</button>
      <p class="muted md-small">${d.prospects.length} prospects. Projected order from standings as of ${esc(niceDate(d.order.as_of))}.</p>
      ${aboutHtml()}`;
  }

  // ---- draft
  function nextUpHtml(n) {
    const items = [];
    for (let i = n + 1; i <= Math.min(ROUND, n + 4); i++) {
      const k = pickInfo(i), mine = view.draft.mode === "team" && k.team === view.draft.team;
      const nd = needsOf(k.team).slice(0, 3).map((x) => x.pos).join(" ");
      items.push(`<li class="${mine ? "mine" : ""}"${nd ? ` title="${esc(k.team)} needs: ${esc(nd)}"` : ""}><b>${i}</b>${logo(k.team, "md-logo")}<span>${esc(k.team)}</span>${nd ? `<em class="md-needs-mini">${esc(nd)}</em>` : ""}</li>`);
    }
    return items.length ? `<div class="md-next"><span class="md-next-label">Next up</span><ul>${items.join("")}</ul></div>` : "";
  }

  function clockHtml() {
    const d = view.draft, n = d.picks.length + 1, k = pickInfo(n), th = themeOf(k.team);
    const via = k.original !== k.team ? ` · from ${esc(k.original)} (${esc(k.original_record)})` : "";
    const users = isUsersTurn(d);
    const kicker = d.mode === "team" ? (users ? "You're on the clock" : "On the clock · computer picking") : "On the clock";
    const style = th ? ` style="--md-team:${esc(th.primary)};--md-team-2:${esc(th.secondary)}"` : "";
    return `<div class="md-clock${th ? " themed" : ""}${users ? "" : " cpu"}"${style}>
      <div class="md-clock-main">${logo(k.team)}<div class="md-clock-who"><span class="md-kicker">${kicker}</span>
        <strong>${esc(k.name)}</strong><span class="muted">${esc(k.record)}${via}</span></div>
        <div class="md-clock-num" aria-label="Pick ${n} of ${ROUND}"><span>Pick</span><strong>${n}</strong><em>of ${ROUND}</em></div></div>
      ${needsOf(k.team).length ? `<div class="md-clock-needs"><span class="md-next-label">Top needs</span><span class="md-need-list">${needChips(k.team, 4, false)}</span>
        <button type="button" class="md-how-btn" data-md="how">How needs work</button></div>` : ""}
      ${nextUpHtml(n)}
      <div class="md-clock-foot">${d.mode === "team" ? speedHtml() : ""}<div class="md-actions"><button type="button" class="md-btn" data-md="undo"${canUndo(d) ? "" : " disabled"}>Undo</button>
        <button type="button" class="md-btn" data-md="restart">Restart</button></div></div></div>`;
  }

  function speedHtml() {
    return `<div class="md-speed" role="group" aria-label="Computer pick speed"><span>Computer speed</span>${["slow", "normal", "instant"]
      .map((k) => `<button type="button" class="md-chip${view.speed === k ? " on" : ""}" data-md="speed" data-speed="${k}" aria-pressed="${view.speed === k}">${k[0].toUpperCase() + k.slice(1)}</button>`).join("")}</div>`;
  }

  // Team mode only: the picks the person has made, and how many of their picks are still ahead.
  function yoursHtml() {
    const d = view.draft;
    if (d.mode !== "team") return "";
    const mine = d.picks.map((m, i) => ({ m, n: i + 1 })).filter((x) => x.m.own);
    const total = d.order.filter((t) => t === d.team).length;
    const chips = mine.map(({ m, n }) => { const p = byId(m.id);
      return `<button type="button" class="md-mine" data-md="card" data-id="${esc(p.id)}">${face(p, "md-face sm")}<span><strong>${esc(p.name)}</strong><em>#${n} · ${esc(p.position)} · ${esc(p.school)}</em></span></button>`; });
    return `<div class="md-yours"><div class="md-yours-head"><strong>Your picks · ${esc(d.team)}</strong><span>${mine.length} made · ${total - mine.length} left</span></div>
      ${chips.length ? `<div class="md-yours-list">${chips.join("")}</div>` : `<p class="muted md-small">Your picks show up here.</p>`}</div>`;
  }

  function pickRow(n) {
    const k = pickInfo(n), made = view.draft.picks[n - 1], p = made && byId(made.id);
    const current = n === view.draft.picks.length + 1;
    const mine = view.draft.mode === "team" && k.team === view.draft.team;
    const nd = needsOf(k.team).slice(0, 3);
    const inner = `<span class="md-num">${n}</span>${logo(k.team)}<span class="md-pick-team">${esc(k.team)}${nd.length ? `<span class="md-needs-line">${nd.map((x) => `<span class="md-need" role="button" tabindex="-1" data-md="need" data-team="${esc(k.team)}" data-needpos="${esc(x.pos)}" title="${esc(needTitle(k.team, x))}">${esc(x.pos)}</span>`).join("")}</span>` : ""}</span>` +
      (p ? `${face(p, "md-face sm")}<span class="md-pick-name"><strong>${esc(p.name)}</strong><em>${esc(p.position)} · ${esc(p.school)}</em></span>`
        : `<span class="md-pick-name muted">${current ? "On the clock" : ""}</span>`);
    const cls = `md-pick${current ? " current" : ""}${mine ? " mine" : ""}`;
    // A div, not a button: the need chips inside it are tappable.
    return p ? `<div role="button" tabindex="0" class="${cls}" data-md="card" data-id="${esc(p.id)}">${inner}</div>` : `<div class="${cls}">${inner}</div>`;
  }

  function renderDraft() {
    const made = view.draft.picks.length;
    const last = made ? `Last pick: ${made}. ${esc(pickInfo(made).team)} took ${esc(byId(view.draft.picks[made - 1].id).name)}` : "No picks yet.";
    const positions = POS_ORDER.filter((pos) => view.data.prospects.some((p) => p.position === pos));
    const hasLl = Object.keys(view.data.lineup_lab.adp).length > 0;
    const focused = document.activeElement && document.activeElement.id === "md-search"
      ? { at: document.activeElement.selectionStart } : null;
    root().innerHTML = `${view.notice ? `<p class="md-notice">${esc(view.notice)}</p>` : ""}${clockHtml()}${yoursHtml()}
      <p class="muted md-small md-last">${last}</p>
      <div class="md-seg" role="group" aria-label="Show">
        <button type="button" data-md="pane" data-pane="players" class="${view.pane === "players" ? "on" : ""}">Players</button>
        <button type="button" data-md="pane" data-pane="board" class="${view.pane === "board" ? "on" : ""}">Draft board (${made}/${ROUND})</button>
      </div>
      <div class="md-draft" data-pane="${view.pane}">
        <div class="md-players">
          <div class="md-find"><input type="search" class="md-search" id="md-search" placeholder="Search player or school" aria-label="Search player or school" value="${esc(view.q)}" autocomplete="off">
            <button type="button" class="md-btn md-best-btn${view.hint ? " on" : ""}" data-md="best" aria-pressed="${!!view.hint}">Best available</button></div>
          <div class="md-chips" role="group" aria-label="Position">${["ALL"].concat(positions)
            .map((pos) => `<button type="button" class="md-chip${view.pos === pos ? " on" : ""}" data-md="pos" data-mdpos="${pos}">${pos === "ALL" ? "All" : pos}</button>`).join("")}</div>
          ${hasLl ? `<div class="md-chips" role="group" aria-label="Sort by">${[["consensus", "Sort: consensus ADP"], ["ll", "Sort: Lineup Lab ADP"]]
            .map(([k, t]) => `<button type="button" class="md-chip${view.sort === k ? " on" : ""}" data-md="sort" data-sort="${k}">${t}</button>`).join("")}</div>` : ""}
          <div class="md-list" id="md-list"></div>
        </div>
        <div class="md-board"><h2 class="md-h2">Draft board</h2>${Array.from({ length: ROUND }, (_, i) => pickRow(i + 1)).join("")}</div>
      </div>`;
    renderList();
    const search = document.getElementById("md-search");
    search.addEventListener("input", (e) => { view.q = e.target.value; renderList(); });
    if (focused) { search.focus({ preventScroll: true }); try { search.setSelectionRange(focused.at, focused.at); } catch (e) { /* not supported on search inputs */ } }
  }

  function renderList() {
    const list = document.getElementById("md-list");
    if (!list) return;
    const q = view.q.trim().toLowerCase();
    const sortKey = view.sort === "ll" ? (p) => (llAdp(p) ? llAdp(p).adp : 1000 + p.consensus_rank) : (p) => p.consensus_rank;
    const rows = available(view.draft, view.data.prospects)
      .filter((p) => (view.pos === "ALL" || p.position === view.pos) && (!q || `${p.name} ${p.school}`.toLowerCase().includes(q)))
      .sort((a, b) => sortKey(a) - sortKey(b));
    const mine = isUsersTurn(view.draft);
    const best = view.hint ? byId(view.hint) : null;
    const note = best ? `<p class="md-hint" role="status"><strong>Best available:</strong> ${esc(best.name)}, the highest player left on the consensus ADP board (${best.avg_rank.toFixed(1)}).</p>` : "";
    list.innerHTML = note + rows.map((p) => {
      const ll = llAdp(p);
      // A div, not a button: the Draft button inside it must not be a button within a button.
      return `<div class="md-row${p.id === view.hint ? " md-best" : ""}" role="button" tabindex="0" data-md="card" data-id="${esc(p.id)}">${face(p, "md-face")}
        <span class="md-who"><strong>${esc(p.name)}</strong>${p.id === view.hint ? `<span class="md-best-tag">Best available</span>` : ""}<em>${esc(p.position)} · ${schoolLogo(p, "md-school")}${esc(p.school)}</em></span>
        <span class="md-adp"><strong>${p.avg_rank.toFixed(1)}</strong><em>ADP${ll ? ` · LL ${ll.adp.toFixed(1)}` : ""}</em></span>
        ${mine ? `<button type="button" class="md-draft-btn" data-md="draft" data-id="${esc(p.id)}" aria-label="Draft ${esc(p.name)}">Draft</button>` : ""}</div>`;
    }).join("") || `<p class="muted">No available player matches.</p>`;
  }

  // ---- results
  function submitLine() {
    const s = view.draft.submit;
    if (view.sending) return "Saving your mock…";
    if (s === "saved") return "Counted toward Lineup Lab ADP.";
    if (s === "unsaved") return "Not counted: saving mocks isn't available right now.";
    if (s) return `Not counted: ${esc(s)} <button type="button" class="md-btn" data-md="resend">Try again</button>`;
    return "";
  }

  function renderResults() {
    root().innerHTML = `<div class="md-results-head"><div><h2 class="md-h2">Round 1 complete</h2>
        <p class="muted md-small" id="md-submit">${submitLine()}</p></div>
        <div class="md-actions"><button type="button" class="md-btn" data-md="undo"${canUndo(view.draft) ? "" : " disabled"}>Undo last pick</button>
        <button type="button" class="md-btn" data-md="restart">Restart</button></div></div>
      <div class="md-results">${Array.from({ length: ROUND }, (_, i) => pickRow(i + 1)).join("")}</div>
      <p class="muted md-small">Projected order from standings as of ${esc(niceDate(view.data.order.as_of))}. ${view.draft.mode === "team" ? "Highlighted picks were yours; the rest were automatic." : ""}</p>
      ${aboutHtml()}`;
  }

  async function maybeSubmit() {
    const draft = view.draft;
    if (!draft || !isDone(draft) || draft.submit || view.sending) return;
    view.sending = true;
    const line = () => { const el_ = document.getElementById("md-submit"); if (el_) el_.innerHTML = submitLine(); };
    line();
    try {
      const res = await api("/api/mockdraft/submit", { method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ updated: draft.updated, mode: draft.mode, team: draft.team, picks: draft.picks.map((p) => p.id) }) });
      draft.submit = res.saved ? "saved" : "unsaved";
    } catch (e) {
      draft.submit = e.message;
    }
    view.sending = false;
    if (view.draft === draft) { store(); line(); }
  }

  // ---- player card
  function statsHtml(p) {
    if (!p.stats || !p.stats.length) return `<p class="muted">College stats: not available.</p>`;
    const title = { passing: "Passing", rushing: "Rushing", receiving: "Receiving", defensive: "Defense" };
    return p.stats.map((c) => `<h3>${title[c.name] || esc(c.name)}</h3><div class="md-scroll"><table class="md-table">
      <thead><tr><th>Season</th><th>School</th>${c.labels.map((l) => `<th>${esc(l)}</th>`).join("")}</tr></thead>
      <tbody>${c.rows.map((r) => `<tr><td>${esc(r.season)}</td><td>${esc(r.team || "—")}</td>${r.values.map((v) => `<td>${esc(v)}</td>`).join("")}</tr>`).join("")}</tbody></table></div>`).join("");
  }

  function cardHtml(p) {
    const d = view.data, ll = llAdp(p), na = "not available";
    const taken = view.draft ? view.draft.picks.findIndex((x) => x.id === p.id) : -1;
    const canDraft = view.draft && taken < 0 && isUsersTurn(view.draft);
    const llText = ll ? `${ll.adp.toFixed(1)} <em>(${ll.drafts} drafts)</em>`
      : `<em>${d.lineup_lab.available ? "not enough drafts yet" : na}</em>`;
    return `<div class="md-card" role="dialog" aria-modal="true" aria-label="${esc(p.name)}">
      <div class="md-card-head">${face(p, "md-face lg")}<div><h2>${esc(p.name)}</h2>
        <p class="md-card-school">${esc(p.position)} · ${schoolLogo(p, "md-school lg")}${esc(p.school)}</p>
        <p class="muted">Class: ${esc(p.class || na)} · Height: ${esc(p.height || na)} · Weight: ${esc(p.weight || na)}</p></div>
        <button type="button" class="md-close" data-md="close" aria-label="Close">×</button></div>
      <div class="md-card-body">
        <div class="md-tiles"><div><span>Consensus ADP</span><strong>${p.avg_rank.toFixed(1)}</strong><em>${p.sources_count} of ${d.board.sources.length} boards</em></div>
          <div><span>Lineup Lab ADP</span><strong>${llText}</strong></div></div>
        ${statsHtml(p)}
        <h3>Rank on each board</h3>
        <ul class="md-ranks">${d.board.sources.map((s) => `<li>${link(s.url, s.name)}<span>${p.ranks[s.id] ? "#" + p.ranks[s.id] : "not listed"}</span></li>`).join("")}</ul>
        <p class="muted md-small">${p.espn_url ? `Stats and photo: ${link(p.espn_url, "ESPN player page")}.` : "No ESPN match, so no photo or stats."}
          ${p.class_source ? `Class as listed by ${esc((d.board.sources.find((s) => s.id === p.class_source) || {}).name || p.class_source)}.` : ""}</p>
      </div>
      <div class="md-card-foot">${canDraft ? `<button type="button" class="primary-btn" data-md="draft" data-id="${esc(p.id)}">Draft ${esc(p.name)}</button>`
        : taken >= 0 ? `<span class="muted">Taken at pick ${taken + 1} by ${esc(pickInfo(taken + 1).team)}</span>` : ""}</div></div>`;
  }

  function openCard(id) {
    const p = byId(id);
    if (!p) return;
    closeCard(true);
    view.opener = document.activeElement;
    const overlay = document.createElement("div");
    overlay.id = "md-overlay";
    overlay.innerHTML = cardHtml(p);
    overlay.addEventListener("click", (e) => { if (e.target === overlay) closeCard(); else onClick(e); });
    document.body.appendChild(overlay);
    document.body.classList.add("md-locked");
    overlay.querySelector(".md-close").focus();
  }

  function closeCard(keepFocus) {
    const overlay = document.getElementById("md-overlay");
    if (!overlay) return;
    overlay.remove();
    document.body.classList.remove("md-locked");
    if (!keepFocus && view.opener && view.opener.isConnected) view.opener.focus({ preventScroll: true });
  }

  // ---- pick-is-in animation. One at a time: a new pick replaces the one on screen. Tap to skip; ~1.5 s otherwise.
  let fxTimer = 0;
  function pickFx(p, n) {
    const old = document.getElementById("md-fx");
    if (old) old.remove();
    clearTimeout(fxTimer);
    const k = pickInfo(n);
    const fx = document.createElement("div");
    fx.id = "md-fx";
    fx.setAttribute("role", "status");
    fx.innerHTML = `<div class="md-fx-sweep"></div><div class="md-fx-card">
      <div class="md-fx-pick">${logo(k.team, "md-logo md-fx-team")}<span>PICK #${n}</span></div>
      ${face(p, "md-face md-fx-face")}<strong class="md-fx-name">${esc(p.name)}</strong>
      <span class="md-fx-sub">${esc(p.position)} · ${schoolLogo(p, "md-school lg")}${esc(p.school)}</span>
      <span class="md-fx-brand"><img src="/icons/icon-192.png" alt="">LINEUP LAB</span></div>`;
    const done = () => { clearTimeout(fxTimer); fx.remove(); };
    fx.addEventListener("click", done);
    document.body.appendChild(fx);
    fxTimer = setTimeout(done, 1500);
  }

  // The one place a pick is made: the Draft button on a row and the one in the player card both come here.
  function draftPlayer(id) {
    const n = view.draft.picks.length + 1;
    if (!userPick(view.draft, id, view.data.prospects, null, view.speed !== "instant", needsMap(view.data))) return;
    closeCard(true); view.q = ""; view.hint = null; store(); render(); maybeSubmit();
    window.scrollTo({ top: 0 });
    pickFx(byId(id), n);
    advance();
  }

  // The computer's picks. Instant makes them all at once; slow and normal make one, wait, and make the next.
  function stopAuto() { clearTimeout(view.timer); view.timer = 0; }
  function advance() {
    stopAuto();
    const d = view.draft;
    if (!d || isDone(d) || isUsersTurn(d) || !root()) return;
    const step = () => {
      view.timer = 0;
      if (view.draft !== d) return;
      view.hint = null;
      autoStep(d, view.data.prospects, null, needsMap(view.data));
      store(); render();
      if (isDone(d)) return maybeSubmit();
      advance();
    };
    if (view.speed === "instant") { while (!isDone(d) && !isUsersTurn(d)) autoStep(d, view.data.prospects, null, needsMap(view.data)); view.hint = null; store(); render(); if (isDone(d)) maybeSubmit(); return; }
    view.timer = setTimeout(step, SPEEDS[view.speed]);
  }

  function showBest() {
    if (view.hint) { view.hint = null; return renderDraft(); }
    const best = bestAvailable(view.draft, view.data.prospects);
    if (!best) return;
    view.hint = best.id; view.q = ""; view.pos = "ALL";
    renderDraft();
    const row = document.querySelector(".md-row.md-best");
    if (row) row.scrollIntoView({ block: "center", behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
  }

  // ---- actions
  function onClick(e) {
    const t = e.target.closest("[data-md]");
    if (!t || t.disabled) return;
    const act = t.dataset.md;
    if (act === "retry") return load();
    if (act === "need") { e.stopPropagation(); return view.tipFor === t ? hideTip() : showTip(t); }
    if (act === "how") return openHow();
    if (act === "mode") { view.setup.mode = t.dataset.mode; return renderStart(); }
    if (act === "team") { view.setup.team = t.dataset.team; return renderStart(); }
    if (act === "start") {
      view.draft = newState(view.data, view.setup.mode, view.setup.team, null, view.speed !== "instant");
      Object.assign(view, { q: "", pos: "ALL", pane: "players", notice: "", hint: null });
      store(); render(); window.scrollTo({ top: 0 }); return advance();
    }
    if (act === "pos") {
      view.pos = t.dataset.mdpos;   // not data-pos: skin.js CSS paints that
      t.parentNode.querySelectorAll(".md-chip").forEach((b) => b.classList.toggle("on", b === t));
      return renderList();
    }
    if (act === "sort") {
      view.sort = t.dataset.sort;
      t.parentNode.querySelectorAll(".md-chip").forEach((b) => b.classList.toggle("on", b === t));
      return renderList();
    }
    if (act === "pane") { view.pane = t.dataset.pane; return render(); }
    if (act === "card") return openCard(t.dataset.id);
    if (act === "close") return closeCard();
    if (act === "draft") { e.stopPropagation(); return draftPlayer(t.dataset.id); }
    if (act === "undo") { stopAuto(); view.hint = null; if (undo(view.draft)) { store(); render(); } advance(); return; }
    if (act === "best") return showBest();
    if (act === "speed") {
      view.speed = t.dataset.speed;
      try { localStorage.setItem(SPEED_KEY, view.speed); } catch (e) { /* kept for this visit only */ }
      render(); return advance();
    }
    if (act === "resend") { view.draft.submit = null; return maybeSubmit(); }
    if (act === "restart") {
      if (t.dataset.armed !== "1") {          // two taps, so one stray tap can't wipe a mock
        const label = t.textContent;
        t.dataset.armed = "1"; t.textContent = "Tap again to restart";
        setTimeout(() => { t.dataset.armed = ""; t.textContent = label; }, 3000);
        return;
      }
      stopAuto(); view.draft = null; view.notice = ""; view.hint = null; store(); render();
      return window.scrollTo({ top: 0 });
    }
  }

  const host = root();
  if (host) host.addEventListener("click", onClick);
  // Hover shows a need's reasons on a mouse; tap/click does it everywhere; anything else dismisses it.
  document.addEventListener("mouseover", (e) => {
    const t = e.target.closest && e.target.closest(".md-need[data-md='need']");
    if (t && t !== view.tipFor && window.matchMedia("(hover: hover)").matches) showTip(t);
    else if (!t && view.tipFor && !e.target.closest("#md-tip")) hideTip();
  });
  document.addEventListener("click", (e) => { if (view.tipFor && !e.target.closest(".md-need, #md-tip")) hideTip(); });
  window.addEventListener("scroll", () => { if (view.tipFor) hideTip(); }, { passive: true });
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape") { hideTip(); closeCard(); const fx = document.getElementById("md-fx"); if (fx) fx.click(); }
    const row = e.target.closest && e.target.closest(".md-row, .md-pick[data-md='card']");
    if (row && e.target === row && (e.key === "Enter" || e.key === " ")) { e.preventDefault(); openCard(row.dataset.id); }
    const need = e.target.matches && e.target.matches(".md-need[data-md='need']");
    if (need && (e.key === "Enter" || e.key === " ")) { e.preventDefault(); e.target.click(); }
  });

  window.MockDraft = Object.assign({ load }, core);
})();
