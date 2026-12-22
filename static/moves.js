/* Waivers and Trade: the answer first.
   Top half is pure (no DOM, no globals) so tests can run it under node; the bottom half draws with app.js's helpers. */
(function (root) {
  "use strict";
  const num = (v) => { const n = typeof v === "number" ? v : parseFloat(v); return Number.isFinite(n) ? n : 0; };
  const d1 = (v) => Math.abs(num(v)).toFixed(1);
  const signed = (v) => `${num(v) > 0 ? "+" : num(v) < 0 ? "−" : ""}${d1(v)}`;
  const list = (xs) => (xs.length < 2 ? xs.join("") : `${xs.slice(0, -1).join(", ")} and ${xs[xs.length - 1]}`);

  // ---------------------------------------------------------------- waivers
  // The number a move is sold on: per week for the rest of the season, or over the next 3 weeks when it is a fill-in.
  function moveGain(s) {
    return s.gain_ros > 0 ? { value: s.gain_ros, when: "pts/wk" } : { value: s.gain_next3, when: "pts/wk, next 3 weeks" };
  }

  const MATCHUPS = { A: "easy", B: "good", C: "average", D: "tough", F: "very tough" };

  // Why this pickup, in order of weight. Every line is built from engine fields; a missing field drops its line.
  function moveReasons(s) {
    const out = [], r = s.role || {};
    const slot = r.slot ? (/flex|\//i.test(r.slot) ? "flex" : r.slot) : s.position;
    if (r.starts && r.replaces) {
      const same = s.drop && s.drop.player_id === r.replaces.player_id;
      out.push(same ? `Takes over ${r.replaces.name}'s starting spot at ${slot}.`
        : `Starts at ${slot}. ${r.replaces.name} (${d1(r.replaces.ros)} pts/wk) goes to your bench.`);
    } else if (r.starts) out.push(`Goes straight into your lineup at ${slot}, a spot you can't fill today.`);
    else if (r.weeks && r.weeks.length) out.push(`Fill-in: he starts for you in week${r.weeks.length > 1 ? "s" : ""} ${list(r.weeks.map(String))}.`);
    if (s.need_reasons && s.need_reasons[0]) out.push(`${s.need_reasons[0]}.`);
    const work = [s.snap_pct != null && `${Math.round(s.snap_pct)}% of snaps last game`, s.target_share ? `${Math.round(s.target_share)}% of his team's targets` : null].filter(Boolean);
    if (work.length) out.push(`${work.join(", ")}.`);
    const opps = ((s.schedule && s.schedule.opponents) || []).map((o) => o.opponent);
    if (opps.length && MATCHUPS[s.schedule.grade]) out.push(`Next up: ${list(opps)}. ${MATCHUPS[s.schedule.grade][0].toUpperCase()}${MATCHUPS[s.schedule.grade].slice(1)} matchups for a ${s.position}.`);
    return out;
  }

  // Backups to your own running backs who are free right now, minus anyone already recommended above.
  function insurance(d) {
    const shown = new Set((d.smart_match || []).map((s) => s.player_id));
    return (d.handcuffs || []).filter((c) => c.yours && c.available && !shown.has(c.backup_id));
  }

  // ----------------------------------------------------------------- trades
  // "Should I take it?" is a question about YOUR team; the engine's status answers a different one, whether the other
  // manager would agree. An offer far in your favor is VETOED ("dead on arrival") yet is exactly the one to accept, so the
  // call reads your side (lineup points, trade chart, rest-of-season value) and the status only decides the borderline and
  // the "will they say yes" line.
  const LINEUP_EDGE = 0.5, CHART_LOW = 95, CHART_HIGH = 105, VALUE_EDGE = 1.5;
  function tradeCall(t) {
    const my = num(t.my), fi = t.fairness == null ? 100 : num(t.fairness), net = num(t.net), ok = t.status === "APPROVED";
    const up = my >= LINEUP_EDGE, down = my <= -LINEUP_EDGE, cheap = fi < CHART_LOW, dear = fi > CHART_HIGH;
    let key, why;
    if (t.rosterOk === false) {
      key = down || dear ? "decline" : "counter"; why = "The player counts don't work: someone would have to cut a starter or take on too many bodies.";
    } else if (up && (!dear || ok)) {
      key = "accept"; why = dear ? "Your lineup gains enough to be worth paying a little extra." : cheap ? "Your lineup gets better and you get back more trade value than you send." : "Your lineup gets better at a fair price.";
    } else if (up) {
      key = "counter"; why = "It helps your lineup, but you send more trade value than you get back. Ask for a little more.";
    } else if (down) {
      if (cheap && net > -VALUE_EDGE) { key = "counter"; why = "You win on trade value but lose starting points. Ask for a piece that would start for you."; }
      else { key = "decline"; why = dear ? "Your lineup gets worse and you send more value than you get back." : "Your starting lineup gets worse."; }
    } else if (dear) { key = "decline"; why = "You send more trade value than you get back and your lineup doesn't improve."; }
    else if (cheap && net >= -VALUE_EDGE) { key = "accept"; why = "Your lineup holds steady and you get back more trade value than you send."; }
    else if (cheap) { key = "even"; why = "You win on trade value, but the player you send projects for more points the rest of the way."; }
    else { key = "even"; why = "Even on value and it barely moves your lineup. Only do it if you prefer the player."; }
    const words = t.closed ? { accept: "Good for you", counter: "Close", decline: "Bad for you", even: "Toss-up" } : t.sending ? { accept: "Send it", counter: "Adjust it", decline: "Skip it", even: "Even swap" }
      : { accept: "Accept", counter: "Counter", decline: "Decline", even: "Toss-up" };
    return { key, why, word: words[key], cls: { accept: "tv-ok", counter: "tv-warn", decline: "tv-bad", even: "tv-even" }[key] };
  }

  function gainSentence(my, their, name) {
    const mine = num(my), other = num(their), who = name || "They";
    const a = Math.abs(mine) < 0.05 ? "Your starting lineup doesn't change." : `You ${mine > 0 ? "gain" : "lose"} ${d1(mine)} pts/wk.`;
    const b = Math.abs(other) < 0.05 ? `${name ? `${name}'s` : "Their"} lineup doesn't change.` : `${who} ${name ? (other > 0 ? "gains" : "loses") : (other > 0 ? "gain" : "lose")} ${d1(other)}.`;
    return `${a} ${b}`;
  }

  // The other manager's side of it: the engine's status in plain words, without its own headline in front.
  function theirAnswer(v) {
    const pct = v.acceptance_probability_pct;
    const lead = v.status === "APPROVED" ? "Realistic" : v.status === "MODIFICATION_REQUIRED" ? "Close" : "Long shot";
    const reason = v.status === "APPROVED" ? "" : String(v.summary_reason || "").replace(/^(Dead on arrival|Close but not there):\s*/, "");
    return { lead, pct, reason: reason ? reason[0].toUpperCase() + reason.slice(1) : "" };
  }

  // Type a name, find the player (and whose team he is on). Every typed word has to start a word of the name.
  const norm = (s) => String(s || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/['’.]/g, "").replace(/[^a-z0-9]+/g, " ").trim();
  function findPlayers(pool, text, limit) {
    const q = norm(text);
    if (!q) return [];
    const words = q.split(" ");
    const score = (p) => {
      const name = norm(p.player_display_name), parts = name.split(" ");
      if (name === q) return 3;
      if (!words.every((w) => parts.some((x) => x.startsWith(w)))) return name.replace(/ /g, "").startsWith(q.replace(/ /g, "")) ? 1 : 0;
      return name.startsWith(q) ? 2 : 1;
    };
    return pool.map((p, i) => [score(p), i, p]).filter((x) => x[0]).sort((a, b) => b[0] - a[0] || a[1] - b[1]).slice(0, limit || 6).map((x) => x[2]);
  }

  // Offers that help you come before swaps that change nothing; the engine's order holds inside each group.
  function rankOffers(list_) {
    const rank = (s) => (s.kind === "fair" ? (num(s.my_gain) >= LINEUP_EDGE ? 1 : 2) : 0);
    return list_.map((s, i) => [rank(s), i, s]).sort((a, b) => a[0] - b[0] || a[1] - b[1]).map((x) => x[2]);
  }

  // A counter worth suggesting: the first version (best for you first) that doesn't cost you anything.
  function pickCounter(offers, callOf) {
    return rankOffers(offers).find((s) => callOf(s).key !== "decline") || null;
  }

  const pure = { pickCounter, moveGain, moveReasons, insurance, tradeCall, gainSentence, theirAnswer, findPlayers, rankOffers, signed };
  if (typeof module !== "undefined" && module.exports) { module.exports = pure; return; }

  // ============================================================== drawing ====
  const face = (p) => `<img ${headshotAttrs(p)} alt="">`;
  // Name then team, with the tag glued to the last word so it can never land on a line of its own.
  const nameTag = (name, team) => {
    const words = String(name || "").split(" "), last = words.pop();
    return `${esc(words.join(" "))} <span class="mv-nw">${esc(last)}${teamTagHtml(team)}</span>`;
  };
  const posChip = (pos) => `<span class="pos-chip pos-${esc(pos)}">${esc(pos)}</span>`;

  function factsHtml(st, week) {
    if (!st) return `<span>For week <b>${esc(week)}</b></span>`;
    const facts = [`<span>For week <b>${esc(week)}</b></span>`];
    if (st.is_faab) facts.push(`<span><b>$${fmtTotal(st.faab_remaining)}</b> of $${fmtTotal(st.faab_budget)} left</span>`);
    if (st.priority != null) facts.push(`<span>Priority <b>#${esc(st.priority)}</b> of ${esc(st.teams)}</span>`);
    if (st.next_run) facts.push(`<span title="${esc(st.next_run_label)}">Next run <b class="wv-live" id="wv-countdown" data-at="${esc(st.next_run)}" data-every="${esc(st.next_run_every_days || 7)}"></b></span>`);
    else if (st.waiver_type && !st.is_faab) facts.push(`<span>${esc(st.waiver_type === "Waivers" ? "No bidding" : st.waiver_type)}</span>`);
    return facts.join("");
  }

  function sideHtml(label, p, cls) {
    return `<div class="mv-side ${cls}"><span class="mv-k">${label}</span>${face(p)}
      <div class="mv-who"><button type="button" class="mv-name" data-pid="${esc(p.player_id)}">${nameTag(p.name, p.team)}</button>
        <small>${posChip(p.position)}${injuryFlagHtml(p.injury_status)}<span>${p.ros == null ? "" : `${d1(p.ros)} pts/wk`}</span></small></div></div>`;
  }

  function bidHtml(s) {
    const b = (s.bids || []).find((x) => x.recommended);
    if (!b) return "";
    const range = b.dollars[0] === b.dollars[1] ? `$${b.dollars[1]}` : `$${b.dollars[0]} to $${b.dollars[1]}`;
    return `<div class="mv-bid"><span>Bid <b>${range}</b></span><small>${esc(b.why)}${b.rivals ? ` ${esc(b.rivals_can_cover)} of ${esc(b.rivals)} rivals could top it.` : ""}</small></div>`;
  }

  function heroHtml(s, d) {
    const g = moveGain(s), add = wvPlayer(s);
    const drop = s.drop && { ...wvPlayer(s.drop), headshot_url: s.swap && s.swap.drop ? s.swap.drop.headshot_url : null };
    const site = activeTeam() && activeTeam().platform === "espn" ? "ESPN" : "Sleeper";
    const trap = s.badge === "trap" ? `<li class="warn">Careful: ${esc(s.badge_reason)}.</li>` : "";
    return `<article class="mv-hero" aria-label="Your best move">
      <div class="mv-hero-top"><span class="mv-k">Your best move</span>
        <div class="mv-gain"><b>${signed(g.value)}</b><small>${g.when}</small></div></div>
      <div class="mv-swap">${sideHtml("Pick up", add, "add")}${drop ? sideHtml("Drop", drop, "drop")
        : `<div class="mv-side drop open"><span class="mv-k">Drop</span><div class="mv-who"><b>Nobody</b><small><span>You have an open roster spot</span></small></div></div>`}</div>
      ${bidHtml(s)}
      <ul class="mv-why">${moveReasons(s).map((r) => `<li>${esc(r)}</li>`).join("")}${trap}</ul>
      <div class="mv-foot"><button type="button" class="primary-btn" data-swap="0">Compare the swap</button>
        <small>Make the move in ${site}${d.league && d.league.next_run_label ? ` before ${esc(d.league.next_run_label)}` : ""}.</small></div>
      <details class="tv-more"><summary>How he scores</summary><div class="wv-parts">${WV_PARTS.map(([k, label]) => {
        const v = Math.round(s.wps_parts[k]);
        return `<span class="wv-part"><em>${label}<b>${v}</b></em><s><i style="width:${v}%"></i></s></span>`;
      }).join("")}</div>${wvBidsHtml(s.bids)}</details>
    </article>`;
  }

  function moveRowHtml(s, i) {
    const g = moveGain(s);
    return `<button type="button" class="mv-row" data-swap="${i}" aria-label="Compare: pick up ${esc(s.name)}${s.drop ? `, drop ${esc(s.drop.name)}` : ""}">
      ${face(wvPlayer(s))}
      <span class="mv-row-main"><b>${nameTag(s.name, s.team)}</b>
        <small>${posChip(s.position)}<span>${s.drop ? `drop ${esc(s.drop.name)}` : "uses your open spot"}</span></small></span>
      <span class="mv-gain"><b>${signed(g.value)}</b><small>${g.when}</small></span></button>`;
  }

  function insuranceHtml(cuffs) {
    if (!cuffs.length) return "";
    return `<section class="mv-panel"><h2>Back up your backs</h2><p>Free now, and next in line if your starter goes down.</p>
      ${cuffs.map((c) => `<button type="button" class="mv-row" data-pid="${esc(c.backup_id)}">
        <span class="mv-row-main"><b>${nameTag(c.backup, c.team)}</b>
          <small><span>behind your ${esc(c.starter)}</span>${c.starter_status ? `<span class="wv-chip warn">${esc(c.starter_status)}</span>` : ""}</small></span>
        <span class="mv-gain plain"><b>${d1(c.index)}</b><small>starter's pts/wk</small></span></button>`).join("")}</section>`;
  }

  function noMoveHtml(d) {
    const c = d.closest;
    return `<article class="mv-hero hold"><span class="mv-k">Your best move</span><h2>Keep the roster you have</h2>
      <p>No free agent would add points to your starting lineup right now.</p>
      ${c ? `<p class="mv-close">Closest is <button type="button" class="mv-name" data-pid="${esc(c.player_id)}">${nameTag(c.name, c.team)}</button> at ${d1(c.ros)} pts/wk.
        ${c.gap < 0.05 ? `That's level with ${esc(c.starter.name)}, the ${esc(c.starter.position)} he'd replace.` : `${esc(c.starter.name)}, the ${esc(c.starter.position)} he'd replace, is at ${d1(c.starter.ros)}.`}</p>` : ""}</article>`;
  }

  function renderWaiverAnswer(d) {
    const host = $("#wv-smart");
    if (!d.has_league) {
      const linked = state.user && activeTeam();
      host.innerHTML = `<article class="mv-hero hold"><span class="mv-k">Your best move</span><h2>${linked ? "We couldn't match your team" : "See who to pick up, and who to drop"}</h2>
        <p>${linked ? "Your league didn't load this time, so these lists aren't checked against your roster." : "Connect your Sleeper or ESPN league and every free agent is scored against your roster."}</p>
        <div class="mv-foot"><button type="button" class="primary-btn" id="wv-connect">${linked ? "Try again" : state.user ? "Connect your league" : "Sign in to connect"}</button></div></article>`;
      $("#wv-connect").addEventListener("click", () => {
        if (linked) { state.wvCache = null; loadWaivers(); } else if (state.user) goToLeagueConnect(); else switchTab("settings");
      });
      return;
    }
    const [top, ...rest] = d.smart_match, cuffs = insurance(d);
    const side = (rest.length ? `<section class="mv-panel"><h2>Other good moves</h2><p>Each one is instead of the move above, not on top of it.</p>${rest.map((s, i) => moveRowHtml(s, i + 1)).join("")}</section>` : "") + insuranceHtml(cuffs);
    host.innerHTML = `<div class="mv-answer${side ? " two" : ""}">${top ? heroHtml(top, d) : noMoveHtml(d)}${side ? `<div class="mv-rest">${side}</div>` : ""}</div>`;
    host.querySelectorAll("[data-swap]").forEach((b) => b.addEventListener("click", () => wvSwapModal(d.smart_match[Number(b.dataset.swap)])));
    host.querySelectorAll("[data-pid]").forEach((b) => b.addEventListener("click", () => openPlayerModal(b.dataset.pid)));
  }

  function waiverLoading(host) {
    host.innerHTML = `<article class="mv-hero hold loading-card"><span class="mv-k">Your best move</span><div class="trade-scan-bar"></div><p>Checking every free agent against your roster…</p></article>`;
    stillWorking(host.querySelector("p"));
  }

  // ---- trade: the two name boxes ----
  function tradePool(side) {
    const teams = (tradeTeams && tradeTeams.teams) || [], mine = tradeTeams && String(tradeTeams.my_roster_id);
    const own = side === "a";
    const fromIndex = teams.filter((t) => (String(t.roster_id) === mine) === own)
      .flatMap((t) => (t.players || []).map((p) => ({ ...p, roster_id: t.roster_id, owner: own ? "" : t.team_name })));
    if (fromIndex.length) return fromIndex;
    // no name list from the server: the two rosters on screen still work
    const r = own ? state.tradeTeamA : state.tradeTeamB;
    return ((r && r.players) || []).map((p) => ({ ...p, roster_id: own ? null : state.tradeOpponentRosterId, owner: "" }));
  }

  function pickTradePlayer(side, p) {
    const key = side === "a" ? "tradeA" : "tradeB", team = side === "a" ? state.tradeTeamA : state.tradeTeamB;
    if (side === "b" && String(p.roster_id) !== String(state.tradeOpponentRosterId)) {
      const switched = state.tradeB.length > 0;
      state.tradeOpponentRosterId = p.roster_id;
      state.tradeB = [p];
      if (switched) showToast(`${p.player_display_name} is on ${p.owner}, so that's now your trade partner.`);
      selectTradeSide("b");
      loadTradeAnalyzer();
      return;
    }
    // Rosters loaded: use the priced player, and say so when there isn't one.
    const ready = $(`#trade-${side}-roster .trade-roster-row`);
    const known = ready && team ? team.players.find((x) => x.player_id === p.player_id) : p;
    if (!known) return showToast(`We can't value ${p.player_display_name} yet.`);
    if (!state[key].some((x) => x.player_id === known.player_id)) state[key].push(known);
    renderTradeChips(side);
  }

  function initTradeEntry() {
    ["a", "b"].forEach((side) => {
      const input = $(`#trade-quick-${side}`), box = $(`#trade-quick-${side}-list`);
      let hits = [], at = 0;
      const close = () => { box.hidden = true; box.replaceChildren(); input.setAttribute("aria-expanded", "false"); input.removeAttribute("aria-activedescendant"); hits = []; };
      const mark = () => {
        [...box.children].forEach((o, i) => o.setAttribute("aria-selected", String(i === at)));
        if (hits[at]) input.setAttribute("aria-activedescendant", `tq-${side}-${at}`);
      };
      const pick = (p) => { input.value = ""; close(); pickTradePlayer(side, p); input.focus(); };
      const draw = () => {
        const text = input.value.trim();
        if (!text) return close();
        hits = findPlayers(tradePool(side), text, 6); at = 0;
        box.hidden = false;
        input.setAttribute("aria-expanded", "true");
        box.innerHTML = hits.length ? hits.map((p, i) => `<div role="option" id="tq-${side}-${i}" data-i="${i}">${face(p)}<span><b>${nameTag(p.player_display_name, p.recent_team)}</b><small>${esc(p.position)}${p.owner ? ` · ${esc(p.owner)}` : ""}</small></span></div>`).join("")
          : `<div class="tq-none">${tradeTeams ? (side === "a" ? "Nobody by that name on your team." : "Nobody by that name on another team in your league.") : "Still loading your league…"}</div>`;
        mark();
      };
      input.addEventListener("input", draw);
      input.addEventListener("focus", draw);
      input.addEventListener("blur", () => setTimeout(close, 120));
      box.addEventListener("mousedown", (e) => e.preventDefault());      // keep focus in the box so blur doesn't beat the click
      box.addEventListener("click", (e) => { const o = e.target.closest("[data-i]"); if (o) pick(hits[Number(o.dataset.i)]); });
      input.addEventListener("keydown", (e) => {
        if (e.key === "Escape") return close();
        if (e.key === "Enter") { e.preventDefault(); if (hits[at]) pick(hits[at]); return; }
        if ((e.key === "ArrowDown" || e.key === "ArrowUp") && hits.length) { e.preventDefault(); at = (at + (e.key === "ArrowDown" ? 1 : hits.length - 1)) % hits.length; mark(); }
      });
    });
  }

  // ---- trade: the call ----
  // After the league's deadline a trade can still be judged but not made, so nothing here says "accept" or "send it".
  let deadlinePassed = false;
  function showDeadline(d) {
    deadlinePassed = !!(d && d.passed);
    const box = $("#trade-deadline");
    box.hidden = !deadlinePassed;
    box.innerHTML = deadlinePassed ? `<b>Your league's trade deadline has passed (${esc(d.label)}).</b> You can still see who a trade would help, but it can't go through this season.` : "";
  }

  function callFor(ev, net, sending) {
    const q = ev.quantitative_breakdown;
    return tradeCall({ closed: deadlinePassed, my: q.user_starting_delta_ppg, fairness: q.fairness_index, net, status: ev.verdict.status, sending,
      rosterOk: ev.gate_audit ? ev.gate_audit.roster_fit_passed !== false : true });
  }

  function gainBarsHtml(my, their, name) {
    const a = num(my), b = num(their), mx = Math.max(Math.abs(a), Math.abs(b), 1);
    const row = (label, v) => `<div class="mv-bar"><span>${esc(label)}</span><i class="${v < 0 ? "neg" : "pos"}"><u style="width:${(Math.abs(v) / mx * 50).toFixed(1)}%"></u></i><b class="${v > 0 ? "pos" : v < 0 ? "neg" : ""}">${signed(v)}</b></div>`;
    return `<div class="mv-bars" role="img" aria-label="Starting lineup change in points per week: you ${signed(a)}, ${esc(name)} ${signed(b)}">${row("You", a)}${row(name, b)}<small>Starting lineup, pts/wk</small></div>`;
  }

  function callHeroHtml(ev, net, name, sending, extra) {
    const q = ev.quantitative_breakdown, c = callFor(ev, net, sending), t = theirAnswer(ev.verdict);
    return `<div class="tvs-hero mv-call ${c.cls}"><div class="tvs-hero-main">
        <span class="mv-k">Our call</span><div class="mv-word">${c.word}</div>
        <div class="mv-lead">${esc(gainSentence(q.user_starting_delta_ppg, q.opponent_starting_delta_ppg, name))}</div>
        <div class="tvs-why">${esc(c.why)}</div>${extra || ""}</div>
      ${gainBarsHtml(q.user_starting_delta_ppg, q.opponent_starting_delta_ppg, name || "Them")}
      ${deadlinePassed ? "" : `<div class="mv-their"><b>${sending ? "Will they say yes?" : "If you're the one offering:"}</b> ${t.lead}, ${t.pct}% estimated chance.${t.reason ? ` ${esc(t.reason)}` : ""}</div>`}</div>`;
  }

  function offerCall(s) {
    const sum = (ps) => ps.reduce((n, p) => n + num(p.value), 0);
    return callFor(s.analysis, sum(s.you_get) - sum(s.you_give), true);
  }

  function compactCallHtml(s) {
    const ev = s.analysis, q = ev.quantitative_breakdown;
    const c = offerCall(s), t = theirAnswer(ev.verdict);
    return `<div class="mv-offer ${c.cls}"><b class="mv-offer-word">${c.word}</b>
      <span class="mv-offer-line">${esc(gainSentence(q.user_starting_delta_ppg, q.opponent_starting_delta_ppg, s.opponent_team_name))}</span>
      ${deadlinePassed ? "" : `<small>${t.lead}, ${t.pct}% estimated chance they say yes.${t.reason ? ` ${esc(t.reason)}` : ""}</small>`}</div>`;
  }

  root.Moves = { ...pure, showDeadline, closed: () => deadlinePassed, factsHtml, renderWaiverAnswer, waiverLoading, initTradeEntry, callFor, callHeroHtml, offerCall, compactCallHtml };
})(typeof window !== "undefined" ? window : globalThis);
