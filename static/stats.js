// Stats tab: a hub of three preview cards (Team Stats, Player Stats, Award Races) that open into full deep dives.
// Loaded after app.js, so api() and esc() are in scope. Every API string goes through esc() before it touches innerHTML.
// Data comes from /api/v1/stats/{teams,players,awards} (engine/stats_api.py). Stand-in metrics are flagged with an asterisk.

const ST = {
  view: "hub",
  cache: {},
  logos: {},
  teams: { conf: "ALL", division: "ALL", sort: "net_epa_play", dir: "desc", q: "" },
  players: { pos: "ALL", min: 25, mode: "advanced", sort: null, dir: "desc", q: "" },
  award: "MVP",
  hubPos: "QB",
};

const ST_AWARD_ORDER = ["MVP", "OPOY", "DPOY", "OROY", "DROY", "CPOY", "COTY"];
const ST_TEAM_SORTS = [
  ["net_epa_play", "Net EPA/play", "desc"], ["off_epa_play", "Offensive EPA", "desc"], ["def_epa_play", "Defensive EPA", "asc"],
  ["pass_pro_pct", "Pressure-free %*", "desc"], ["run_block_pctile", "Line yards pctile*", "desc"],
  ["pressure_rate_generated", "Pressure generated", "desc"],
];
const ST_HUB_METRIC = {
  QB: { key: "epa_per_dropback", label: "EPA/dropback", sub: "cpoe", subLabel: "CPOE", min: 50 },
  RB: { key: "ryoe_per_att", label: "RYOE/att", sub: "xfp", subLabel: "xFP*", min: 40 },
  WR: { key: "yprr", label: "Yds/pass snap*", sub: "target_share", subLabel: "Tgt share", min: 50 },
  TE: { key: "yprr", label: "Yds/pass snap*", sub: "target_share", subLabel: "Tgt share", min: 40 },
};

// Measured by award_backtest.py over 2022-2025, final week (docs/AWARD_BACKTEST.md).
const ST_BACKTEST = "Replayed on the 2022-2025 seasons, the real winner was in its top 3 in 46% of races and ranked first in 11%.";

// ------------------------------------------------------------ helpers ----
function stOmitted(d) {
  return (d.omitted || []).length ? `<p class="st-note">Left out until the source catches up: ${d.omitted.map(esc).join("; ")}.</p>` : "";
}

const stRoot = () => document.getElementById("stats-root");

function stFetch(url) {
  if (!ST.cache[url]) {
    ST.cache[url] = api(url).catch((e) => { delete ST.cache[url]; throw e; });
  }
  return ST.cache[url];
}

function stNum(v, fmt) {
  if (v == null || Number.isNaN(Number(v))) return "—";
  const n = Number(v);
  switch (fmt) {
    case "int": return Math.round(n).toLocaleString();
    case "dec1": return n.toFixed(1);
    case "dec2": return n.toFixed(2);
    case "dec3": return n.toFixed(3);
    case "pct": return `${(n * 100).toFixed(1)}%`;
    default: return String(n);
  }
}
const stSigned = (v, d = 2) => (v == null ? "—" : `${v > 0 ? "+" : v < 0 ? "−" : ""}${Math.abs(v).toFixed(d)}`);
const stPct = (v, d = 0) => (v == null ? "—" : `${(v * 100).toFixed(d)}%`);
// ESPN team logos are 500px originals (~50 KB each); ESPN's own resizer serves the ~28px logo at 96px (~4 KB).
const stSized = (url) => {
  const m = /^https:\/\/a\.espncdn\.com(\/i\/teamlogos\/[^?#]+)$/.exec(url || "");
  return m ? `https://a.espncdn.com/combiner/i?img=${m[1].replace(/\/500\/(nyg|lar)\.png$/, "/500-dark/$1.png")}&w=96&h=96` : url;
};
// Every image goes through the app's proxyImg (cached, same-origin; NFL headshots resized to 200px). It returns an escaped URL.
const stImg = (url, cls, alt = "") => {
  const src = url ? proxyImg(stSized(url)) : "";
  return src
    ? `<img class="${cls}" src="${src}" alt="${esc(alt)}" loading="lazy" referrerpolicy="no-referrer" data-fb-invisible="1">`
    : `<span class="${cls} st-img-empty"></span>`;
};
const stLogo = (abbr, cls = "st-logo") => stImg(ST.logos[abbr], cls, abbr);
const stSpin = (msg) => `<div class="st-loading" role="status">${esc(msg || "Loading real NFL data…")}</div>`;
const stErr = (e, url) => `<div class="st-error" role="alert">${esc(e && e.status === 503 ? "Stats are warming up. Give it a minute, then try again." : (e && e.message) || "Could not load stats.")}
  <button type="button" class="st-ghost" data-st-retry="${esc(url || "")}">Try again</button></div>`;
// One delegated listener: retry buttons, and player rows / cards (data-pid) opening the existing player card.
document.addEventListener("click", (ev) => {
  const root = stRoot();
  if (!root || !root.contains(ev.target)) return;
  const retry = ev.target.closest("[data-st-retry]");
  if (retry) { delete ST.cache[retry.dataset.stRetry]; stRender(); return; }
  const row = ev.target.closest("[data-pid]");
  if (row && row.dataset.pid) openPlayerModal(row.dataset.pid);
});
document.addEventListener("keydown", (ev) => {
  if (ev.key !== "Enter" || !ev.target.matches || !ev.target.matches("#stats-root [data-pid]")) return;
  openPlayerModal(ev.target.dataset.pid);
});
// Fade on the right edge of a wide table while more columns sit off-screen.
function stHint(table) {
  const sc = table.closest(".st-scroll");
  const wrap = sc && sc.parentElement;
  if (!wrap) return;
  const upd = () => wrap.classList.toggle("st-more", sc.scrollLeft + sc.clientWidth < sc.scrollWidth - 4);
  if (!sc._stHint) { sc._stHint = true; sc.addEventListener("scroll", upd, { passive: true }); window.addEventListener("resize", upd); }
  upd();
}
// "What do these mean?": the column tips, so no abbreviation is explained only by hover.
function stGlossary(cols) {
  const items = cols.filter((c) => c.tip).map((c) => `<li><b>${esc(c.label)}:</b> ${esc(c.tip)}</li>`);
  return items.length ? `<details class="st-how st-gloss"><summary>What do these mean?</summary><ul>${items.join("")}</ul></details>` : "";
}
const stStandIn = (show) => (show ? `<p class="st-foot">* = stand-in measure: the real figure is not published for free, so a close substitute is shown. "What do these mean?" above explains each one.</p>` : "");
const stMeta = (d) => `Season ${esc(d.season)} · through Week ${esc(d.through_week)}`;

async function stLoadLogos() {
  if (Object.keys(ST.logos).length) return;
  try {
    const t = await stFetch("/api/v1/stats/teams");
    t.teams.forEach((x) => { ST.logos[x.team] = x.logo; });
  } catch (e) { /* logos are decoration */ }
}

// ------------------------------------------------------------ routing ----
function loadStatsTab() {
  stRender();
}

function stGo(view, extra) {
  ST.view = view;
  if (extra) Object.assign(ST, extra);
  stRender();
  window.scrollTo({ top: 0 });
}

function stRender() {
  const root = stRoot();
  if (!root) return;
  root.innerHTML = `<div class="st-view" data-view="${ST.view}"></div>`;
  const host = root.firstElementChild;
  ({ hub: stHub, teams: stTeams, players: stPlayers, awards: ST_AWARDS_ON ? stAwards : stHub }[ST.view] || stHub)(host);
}

function stBack(title, sub) {
  return `<div class="st-top"><button type="button" class="st-back" data-act="hub">← Stats Hub</button>
    <div><h1>${esc(title)}</h1><p>${sub}</p></div></div>`;
}

function stWireBack(host) {
  host.querySelector("[data-act='hub']")?.addEventListener("click", () => stGo("hub"));
}

// ---------------------------------------------------------------- hub ----
// Award races stay hidden until the model is better: in the 2022-2025 backtest it picked the real winner first only 11% of the time.
const ST_AWARDS_ON = false;

function stHub(host) {
  host.innerHTML = `
    <div class="page-header"><h1>Stats</h1><p id="st-hub-meta">Team and player analytics built from public NFL data.</p></div>
    <div class="st-bento">
      <article class="st-card st-card-teams" data-go="teams">
        <header><span class="st-eyebrow st-cyan">Team Stats</span><h2 id="st-h-teams">Teams by net EPA per play</h2></header>
        <div class="st-body" id="st-b-teams">${stSpin()}</div>
        <button type="button" class="st-cta" data-go="teams">Open Team Stats <span class="st-arrow">→</span></button>
      </article>
      <article class="st-card st-card-players" data-go="players">
        <header><span class="st-eyebrow st-cyan">Player Stats</span><h2>Usage and efficiency leaders</h2></header>
        <div class="st-tabs" role="tablist" aria-label="Position">
          ${["QB", "RB", "WR", "TE"].map((p) => `<button type="button" role="tab" class="st-tab${p === ST.hubPos ? " on" : ""}" data-hubpos="${p}" aria-selected="${p === ST.hubPos}">${p}</button>`).join("")}
        </div>
        <div class="st-body" id="st-b-players">${stSpin()}</div>
        <button type="button" class="st-cta" data-go="players">View Full Player Matrix <span class="st-arrow">→</span></button>
      </article>
      ${ST_AWARDS_ON ? `<article class="st-card st-card-awards" data-go="awards">
        <header><span class="st-eyebrow st-emerald">Award Races</span><h2>Lineup Lab model ranking</h2></header>
        <div class="st-body" id="st-b-awards">${stSpin()}</div>
        <button type="button" class="st-cta" data-go="awards">Explore All 7 Award Races <span class="st-arrow">→</span></button>
      </article>` : ""}
    </div>
    <p class="st-foot">Everything here is computed from free public nflverse data. Metrics marked * are stand-ins where the real measure is not published for free; the deep dives explain each one.</p>`;
  host.querySelectorAll(".st-card[data-go]").forEach((card) => {
    card.addEventListener("click", (ev) => {
      if (ev.target.closest("[data-hubpos],[data-pid]")) return;
      stGo(card.dataset.go);
    });
  });
  host.querySelectorAll("[data-hubpos]").forEach((b) => b.addEventListener("click", (ev) => {
    ev.stopPropagation();
    ST.hubPos = b.dataset.hubpos;
    host.querySelectorAll("[data-hubpos]").forEach((x) => {
      x.classList.toggle("on", x === b);
      x.setAttribute("aria-selected", x === b);
    });
    stHubPlayers(host);
  }));
  stHubTeams(host);
  stHubPlayers(host);
  if (ST_AWARDS_ON) stHubAwards(host);
}

async function stHubTeams(host) {
  const body = host.querySelector("#st-b-teams");
  try {
    const d = await stFetch("/api/v1/stats/teams");
    d.teams.forEach((x) => { ST.logos[x.team] = x.logo; });
    host.querySelector("#st-hub-meta").textContent = `Season ${d.season} · through Week ${d.through_week}`;
    host.querySelector("#st-h-teams").textContent = `${d.teams.length} teams by net EPA per play`;
    const row = (t, i) => `<li><span class="st-rk">${i}</span>${stLogo(t.team)}<span class="st-nm">${esc(t.nick || t.team)}<small>${stRecord(t).replace(/ · $/, "")}</small></span>
      <span class="st-bar ${t.net_epa_play >= 0 ? "pos" : "neg"}"><i style="--w:${Math.min(100, Math.abs(t.net_epa_play) / 0.25 * 100)}%"></i></span>
      <b class="${t.net_epa_play >= 0 ? "st-emerald" : "st-rose"}">${stSigned(t.net_epa_play)}</b></li>`;
    const withNet = d.teams.filter((t) => t.net_epa_play != null);
    const top = withNet.slice(0, 3), bottom = withNet.slice(-3).reverse();
    body.innerHTML = `<div class="st-twocol"><div><div class="st-sub">Top 3 · Net EPA/play</div><ol class="st-list">${top.map((t, i) => row(t, i + 1)).join("")}</ol></div>
      <div><div class="st-sub">Bottom 3</div><ol class="st-list">${bottom.map((t, i) => row(t, withNet.length - i)).join("")}</ol></div></div>`;
  } catch (e) { body.innerHTML = stErr(e, "/api/v1/stats/teams"); }
}

async function stHubPlayers(host) {
  const body = host.querySelector("#st-b-players");
  const m = ST_HUB_METRIC[ST.hubPos];
  const pos = ST.hubPos;
  body.innerHTML = stSpin();
  const hubUrl = `/api/v1/stats/players?position=${pos}&sort_by=${m.key}&min_snaps=${m.min}&limit=15`;
  try {
    const d = await stFetch(hubUrl);
    if (ST.hubPos !== pos) return;       // user switched tabs while this was loading
    // A two-game hot start should not top a season leaderboard: require ~40% of the games played so far.
    const minGames = Math.max(3, Math.ceil(d.through_week * 0.4));
    const leaders = d.players.filter((p) => (p.games || 0) >= minGames).slice(0, 3);
    const snaps = d.players.some((p) => p.snap_pct != null);
    body.innerHTML = `<div class="st-sub">${esc(pos)} leaders · ${esc(m.label)} · ${snaps ? `min ${m.min}% snaps, ` : ""}${minGames}+ games</div><ol class="st-list">${leaders.map((p, i) => {
      const spec = d.columns.find((c) => c.key === m.sub) || {};
      return `<li${p.id ? ` data-pid="${esc(p.id)}" tabindex="0"` : ""}><span class="st-rk">${i + 1}</span>${stImg(p.headshot, "st-face", p.name)}<span class="st-nm"><span>${esc(p.name)}${teamTagHtml(p.team)}</span><small>${esc(m.subLabel)} ${esc(stNum(p.values[m.sub], spec.fmt))}</small></span>
        <b class="st-cyan">${esc(stNum(p.values[m.key], (d.columns.find((c) => c.key === m.key) || {}).fmt))}</b></li>`;
    }).join("") || "<li class='st-muted'>No qualifying players yet.</li>"}</ol>`;
  } catch (e) { body.innerHTML = stErr(e, hubUrl); }
}

function stDelta(delta) {
  if (delta == null || Math.abs(delta) < 0.0005) return `<span class="st-delta flat">— 0.0 pts this week</span>`;
  const up = delta > 0;
  return `<span class="st-delta ${up ? "up" : "down"}">${up ? "▲ +" : "▼ −"}${Math.abs(delta * 100).toFixed(1)} pts this week</span>`;
}

async function stHubAwards(host) {
  const body = host.querySelector("#st-b-awards");
  try {
    const d = await stFetch("/api/v1/stats/awards");
    const mvp = d.awards.MVP.candidates.slice(0, 3);
    const spot = (code) => {
      const c = (d.awards[code] || { candidates: [] }).candidates[0];
      return c ? `<div class="st-spot"><span class="st-eyebrow">${code} leader</span><b>${esc(c.name)}</b><small>${esc(c.team)} · ${stPct(c.probability, 0)} ${stDelta(c.delta)}</small></div>` : "";
    };
    body.innerHTML = `<div class="st-sub">MVP front-runners · model win share</div>
      <ol class="st-list">${mvp.map((c, i) => `<li${c.id ? ` data-pid="${esc(c.id)}" tabindex="0"` : ""}><span class="st-rk">${i + 1}</span>${stImg(c.headshot, "st-face", c.name)}
        <span class="st-nm">${esc(c.name)}<small>${esc(c.team)} · ${esc(c.position)} ${stDelta(c.delta)}</small></span>
        <span class="st-bar emerald"><i style="--w:${Math.min(100, c.probability * 100 * 3)}%"></i></span><b class="st-emerald">${stPct(c.probability, 0)}</b></li>`).join("")}</ol>
      <div class="st-spots">${spot("OROY")}${spot("DPOY")}</div>
      <p class="st-note">Model share, not a forecast. ${ST_BACKTEST}</p>`;
  } catch (e) { body.innerHTML = stErr(e, "/api/v1/stats/awards"); }
}

// -------------------------------------------------------------- teams ----
const ST_RADAR = [
  ["off_epa_play", "Offense", 1], ["def_epa_play", "Defense", -1], ["pass_pro_pct", "Pass pro*", 1],
  ["run_block_pctile", "Line yds*", 1], ["pressure_rate_generated", "Pass rush", 1], ["explosive_rate_allowed", "Big-play D", -1],
];

function stPercentile(teams, key, sign, value) {
  const vals = teams.map((t) => t[key]).filter((v) => v != null);
  if (!vals.length || value == null) return 0.5;
  const below = vals.filter((v) => (sign > 0 ? v < value : v > value)).length;
  return below / Math.max(1, vals.length - 1);
}

function stRadar(team, teams) {
  const axes = ST_RADAR.filter(([k]) => team[k] != null);
  const n = axes.length, c = 90, r = 70;
  if (n < 3) return "";
  const pt = (i, f) => { const a = -Math.PI / 2 + (2 * Math.PI * i) / n; return [c + Math.cos(a) * r * f, c + Math.sin(a) * r * f]; };
  const poly = axes.map(([k, , s], i) => pt(i, stPercentile(teams, k, s, team[k])).join(",")).join(" ");
  const rings = [0.25, 0.5, 0.75, 1].map((f) => `<polygon class="st-ring" points="${axes.map((_, i) => pt(i, f).join(",")).join(" ")}"/>`).join("");
  const spokes = axes.map((_, i) => `<line class="st-ring" x1="${c}" y1="${c}" x2="${pt(i, 1)[0]}" y2="${pt(i, 1)[1]}"/>`).join("");
  const labels = axes.map(([, l], i) => { const [x, y] = pt(i, 1.22); return `<text x="${x}" y="${y}" text-anchor="middle" dominant-baseline="middle">${esc(l)}</text>`; }).join("");
  return `<svg class="st-radar" viewBox="0 0 180 180" role="img" aria-label="${esc(team.name || team.team)} percentile profile across ${n} team metrics">${rings}${spokes}<polygon class="st-shape" points="${poly}"/>${labels}</svg>`;
}

async function stTeams(host) {
  host.innerHTML = stBack("Team Stats", "Loading…") + stSpin();
  stWireBack(host);
  let d;
  try { d = await stFetch("/api/v1/stats/teams"); } catch (e) { host.innerHTML = stBack("Team Stats", "") + stErr(e, "/api/v1/stats/teams"); stWireBack(host); return; }
  d.teams.forEach((x) => { ST.logos[x.team] = x.logo; });
  const f = ST.teams;
  const teamCols = stTeamColumns(d).flatMap((g) => g[1]);
  const divisions = [...new Set(d.teams.map((t) => t.division).filter(Boolean))].sort();
  host.innerHTML = `${stBack("Team Stats", `${stMeta(d)} · EPA splits, line and defense units`)}${stOmitted(d)}
    ${stGlossary(teamCols.map(([, label, , tip]) => ({ label, tip })))}
    <div class="st-filters">
      <input type="search" id="st-t-q" placeholder="Search team" value="${esc(f.q)}" aria-label="Search team">
      <div class="st-seg" role="group" aria-label="Conference">${["ALL", "AFC", "NFC"].map((c) => `<button type="button" data-conf="${c}" class="${f.conf === c ? "on" : ""}">${c === "ALL" ? "All" : c}</button>`).join("")}</div>
      <select id="st-t-div" aria-label="Division"><option value="ALL">All divisions</option>${divisions.map((x) => `<option ${x === f.division ? "selected" : ""}>${esc(x)}</option>`).join("")}</select>
      <div class="st-pair"><select id="st-t-sort" aria-label="Sort by">${ST_TEAM_SORTS.map(([k, l]) => `<option value="${k}" ${k === f.sort ? "selected" : ""}>Sort: ${esc(l)}</option>`).join("")}</select>
      <button type="button" id="st-t-dir" class="st-ghost" aria-label="Reverse order">${f.dir === "desc" ? "High → low" : "Low → high"}</button></div>
    </div>
    <div class="st-scrollwrap"><div class="st-scroll"><table class="st-table" id="st-t-table"></table></div></div>
    ${stStandIn(teamCols.some((c) => /\*/.test(c[1])))}
    <details class="st-how"><summary>How these are calculated (and what is a stand-in)</summary>
      <ul>
        <li><b>EPA/play, success rate, dropback and rush splits:</b> from play-by-play; success = a play with positive EPA. Defensive numbers are what the defense allows, so lower is better.</li>
        <li><b>Pressure-free %*:</b> ${esc(d.assumptions.proxies.pass_pro_pct)}</li>
        <li><b>Line yards pctile*:</b> ${esc(d.assumptions.proxies.run_block_pctile)}</li>
        <li><b>Time to throw:</b> Next Gen Stats, attempt-weighted across a team's quarterbacks.</li>
        <li><b>Pressure generated:</b> ${esc(d.assumptions.proxies.pressure_rate_generated)}</li>
        <li>No injury-adjusted strength score: the positional weights it would need are not measured anywhere free.</li>
      </ul></details>`;
  stWireBack(host);
  const table = host.querySelector("#st-t-table");
  const draw = () => stDrawTeams(table, d);
  host.querySelector("#st-t-q").addEventListener("input", (e) => { f.q = e.target.value; draw(); });
  host.querySelectorAll("[data-conf]").forEach((b) => b.addEventListener("click", () => {
    f.conf = b.dataset.conf;
    host.querySelectorAll("[data-conf]").forEach((x) => x.classList.toggle("on", x === b));
    draw();
  }));
  host.querySelector("#st-t-div").addEventListener("change", (e) => { f.division = e.target.value; draw(); });
  host.querySelector("#st-t-sort").addEventListener("change", (e) => {
    f.sort = e.target.value;
    f.dir = (ST_TEAM_SORTS.find((s) => s[0] === f.sort) || [0, 0, "desc"])[2];
    host.querySelector("#st-t-dir").textContent = f.dir === "desc" ? "High → low" : "Low → high";
    draw();
  });
  host.querySelector("#st-t-dir").addEventListener("click", (e) => { f.dir = f.dir === "desc" ? "asc" : "desc"; e.target.textContent = f.dir === "desc" ? "High → low" : "Low → high"; draw(); });
  draw();
}

function stMeter(v, lo, hi, text, cls) {
  if (v == null) return `<span class="st-muted">—</span>`;
  const w = Math.max(4, Math.min(100, ((v - lo) / (hi - lo || 1)) * 100));
  return `<span class="st-meter ${cls || ""}"><i style="--w:${w}%"></i><b>${esc(text)}</b></span>`;
}

// A column whose feed is missing has no values anywhere, so it is not drawn.
function stTeamColumns(d) {
  const num = (k, digits, suffix) => (t) => (t[k] == null ? "—" : esc(t[k].toFixed(digits)) + (suffix || ""));
  const pct = (k, digits) => (t) => esc(stPct(t[k], digits));
  const epa = (k, goodLow) => (t) => `<b class="${(goodLow ? t[k] <= 0 : t[k] >= 0) ? "st-emerald" : "st-rose"}">${stSigned(t[k])}</b>`;
  const range = (k) => { const v = d.teams.map((t) => t[k]).filter((x) => x != null); return [Math.min(...v), Math.max(...v)]; };
  const meter = (k, lo, hi) => (t) => stMeter(t[k], lo, hi, t[k] == null ? "" : t[k].toFixed(0), "cyan");
  const has = (k) => d.teams.some((t) => t[k] != null);
  const [ppLo, ppHi] = range("pass_pro_pct");
  const groups = [
    ["Efficiency (EPA/play)", [
      ["off_epa_play", "Off", epa("off_epa_play")], ["def_epa_play", "Def", epa("def_epa_play", true)], ["net_epa_play", "Net", epa("net_epa_play")],
      ["off_success", "Success O / D", (t) => `${esc(stPct(t.off_success, 0))} / ${esc(stPct(t.def_success_allowed, 0))}`, "Share of plays with positive EPA, offense / defense allowed"]]],
    ["Offensive line", [
      ["pass_pro_pct", "Pressure-free %*", meter("pass_pro_pct", ppLo, ppHi), d.assumptions.proxies.pass_pro_pct],
      ["run_block_pctile", "Line yards pctile*", meter("run_block_pctile", 0, 100), d.assumptions.proxies.run_block_pctile],
      ["pressure_rate_allowed", "Pressure allowed", pct("pressure_rate_allowed", 1)], ["time_to_throw", "Time to throw", num("time_to_throw", 2, "s")]]],
    ["Defense", [
      ["pressure_rate_generated", "Pressure gen.", pct("pressure_rate_generated", 1)],
      ["explosive_rate_allowed", "Explosive allowed", pct("explosive_rate_allowed", 1), "Runs of 12+ and passes of 20+ yards, share of plays allowed"],
      ["rz_td_pct_allowed", "RZ TD% allowed", pct("rz_td_pct_allowed", 0)], ["ypa_allowed", "Yds/att allowed", num("ypa_allowed", 1)]]],
  ];
  return groups.map(([name, cols]) => [name, cols.filter((c) => has(c[0]))]).filter(([, cols]) => cols.length);
}

function stDrawTeams(table, d) {
  const f = ST.teams;
  const q = f.q.trim().toLowerCase();
  let rows = d.teams.filter((t) => (f.conf === "ALL" || t.conf === f.conf) && (f.division === "ALL" || t.division === f.division)
    && (!q || `${t.name} ${t.team} ${t.nick}`.toLowerCase().includes(q)));
  rows = rows.slice().sort((a, b) => {
    const x = a[f.sort], y = b[f.sort];
    if (x == null) return 1;
    if (y == null) return -1;
    return f.dir === "desc" ? y - x : x - y;
  });
  const groups = stTeamColumns(d);
  const cols = groups.flatMap((g) => g[1]);
  table.innerHTML = `<thead><tr class="st-grp"><th></th>${groups.map(([name, c]) => `<th colspan="${c.length}">${esc(name)}</th>`).join("")}</tr>
    <tr><th class="st-sticky">Team</th>${cols.map(([, label, , tip]) => `<th title="${esc(tip || label)}">${esc(label)}</th>`).join("")}</tr></thead>
    <tbody>${rows.map((t) => `<tr>
      <td class="st-sticky"><button type="button" class="st-team" data-team="${esc(t.team)}" aria-label="${esc(t.name || t.team)} profile">${stLogo(t.team)}<span><b>${esc(t.name || t.team)}</b><small>${stRecord(t)}${esc(t.division || "")}</small></span></button></td>
      ${cols.map(([, , cell]) => `<td>${cell(t)}</td>`).join("")}
    </tr>`).join("") || `<tr><td colspan="${cols.length + 1}" class="st-muted">No teams match.</td></tr>`}</tbody>`;
  table.querySelectorAll("button[data-team]").forEach((b) => b.addEventListener("click", () => stDrawer(d, b.dataset.team, b)));
  stHint(table);
}

function stRecord(t) {
  return t.wins == null ? "" : `${esc(t.wins)}-${esc(t.losses)}${t.ties ? "-" + esc(t.ties) : ""} · `;
}

function stDrawer(d, abbr, opener) {
  document.querySelector(".st-drawer-wrap")?.remove();
  const t = d.teams.find((x) => x.team === abbr);
  const wrap = document.createElement("div");
  wrap.className = "st-drawer-wrap";
  wrap.innerHTML = `<div class="st-scrim" data-close></div>
    <aside class="st-drawer" role="dialog" aria-modal="true" aria-label="${esc(t.name || abbr)} profile">
      <button type="button" class="st-x" data-close aria-label="Close">×</button>
      <div class="st-team big">${stLogo(abbr)}<span><b>${esc(t.name || abbr)}</b><small>${stRecord(t)}${esc(t.division || "")}</small></span></div>
      <div class="st-compare"><div><small>Offense EPA/play</small><b>${esc(stSigned(t.off_epa_play))}</b></div>
        <div><small>Defense EPA/play</small><b>${esc(stSigned(t.def_epa_play))}</b></div>
        <div><small>Net EPA/play</small><b>${esc(stSigned(t.net_epa_play))}</b></div></div>
      ${stRadar(t, d.teams)}
      <p class="st-note">Each point is this team's percentile among the 32; further out is better.</p>
    </aside>`;
  document.body.appendChild(wrap);
  const close = () => { wrap.remove(); document.removeEventListener("keydown", onKey); opener?.focus(); };
  const onKey = (e) => { if (e.key === "Escape") close(); };
  document.addEventListener("keydown", onKey);
  wrap.querySelectorAll("[data-close]").forEach((b) => b.addEventListener("click", close));
  wrap.querySelector(".st-x").focus();
  requestAnimationFrame(() => wrap.classList.add("open"));
}

// ------------------------------------------------------------ players ----
async function stPlayers(host) {
  const f = ST.players;
  host.innerHTML = stBack("Player Stats", "Loading…") + stSpin();
  stWireBack(host);
  let d;
  const url = `/api/v1/stats/players?position=${f.pos}&min_snaps=${f.pos === "K" ? 0 : f.min}&limit=300`;
  try {
    await stLoadLogos();
    d = await stFetch(url);
  } catch (e) { host.innerHTML = stBack("Player Stats", "") + stErr(e, url); stWireBack(host); return; }
  const cols = d.columns.filter((c) => c.view === f.mode);
  if (!f.sort || !d.columns.some((c) => c.key === f.sort)) { f.sort = (d.columns.find((c) => c.view === "advanced") || d.columns[0]).key; f.dir = "desc"; }
  const proxies = d.columns.filter((c) => c.proxy && c.view === f.mode);
  const snaps = d.players.some((p) => p.snap_pct != null);
  host.innerHTML = `${stBack("Player Stats", `${stMeta(d)} · QB, RB, WR, TE and K`)}${stOmitted(d)}
    ${stGlossary(cols)}
    <div class="st-filters">
      <div class="st-seg" role="group" aria-label="Position">${["ALL", "QB", "RB", "WR", "TE", "K"].map((p) => `<button type="button" data-stpos="${p}" class="${f.pos === p ? "on" : ""}">${p === "ALL" ? "All Skill" : p}</button>`).join("")}</div>
      <div class="st-seg" role="group" aria-label="Stat set"><button type="button" data-mode="standard" class="${f.mode === "standard" ? "on" : ""}">Standard Stats</button><button type="button" data-mode="advanced" class="${f.mode === "advanced" ? "on" : ""}">Lineup Lab Advanced</button></div>
      <div class="st-pair"><input type="search" id="st-p-q" placeholder="Search players" value="${esc(f.q)}" aria-label="Search players">
      <select id="st-p-min" aria-label="Minimum snap rate" ${f.pos === "K" || !snaps ? "disabled" : ""}>${[[0, "Any snap rate"], [25, "Min 25% snaps"], [50, "Min 50% snaps"], [70, "Min 70% snaps"]].map(([v, l]) => `<option value="${v}" ${v === f.min ? "selected" : ""}>${l}</option>`).join("")}</select></div>
    </div>
    <div class="st-scrollwrap"><div class="st-scroll tall"><table class="st-table st-ptable" id="st-p-table"></table></div></div>
    <p class="st-foot">${d.total > d.players.length ? `Top ${esc(d.players.length)} of ${esc(d.total)}` : esc(d.total)} players${f.pos === "K" || !snaps ? "" : ` at ${esc(f.min)}%+ snap share`}. Click a column to sort; click again to reverse.</p>
    ${proxies.length ? `<details class="st-how" open><summary>Metrics marked * are stand-ins</summary><ul>${proxies.map((c) => `<li><b>${esc(c.label)}:</b> ${esc(c.tip)}</li>`).join("")}</ul></details>` : ""}`;
  stWireBack(host);
  host.querySelectorAll("[data-stpos]").forEach((b) => b.addEventListener("click", () => { f.pos = b.dataset.stpos; f.sort = null; stRender(); }));
  host.querySelectorAll("[data-mode]").forEach((b) => b.addEventListener("click", () => { f.mode = b.dataset.mode; stRender(); }));
  host.querySelector("#st-p-min").addEventListener("change", (e) => { f.min = Number(e.target.value); stRender(); });
  const table = host.querySelector("#st-p-table");
  host.querySelector("#st-p-q").addEventListener("input", (e) => { f.q = e.target.value; stDrawPlayers(table, d, cols); });
  stDrawPlayers(table, d, cols);
}

function stDrawPlayers(table, d, cols) {
  const f = ST.players;
  const q = f.q.trim().toLowerCase();
  const val = (p, k) => (k === "snap_pct" ? p.snap_pct : p.values[k]);
  let rows = d.players.filter((p) => !q || `${p.name} ${p.team}`.toLowerCase().includes(q));
  rows = rows.slice().sort((a, b) => {
    const x = val(a, f.sort), y = val(b, f.sort);
    if (x == null) return 1;
    if (y == null) return -1;
    return f.dir === "desc" ? y - x : x - y;
  });
  const head = (c) => `<th scope="col" aria-sort="${f.sort === c.key ? (f.dir === "desc" ? "descending" : "ascending") : "none"}" title="${esc(c.tip || c.label)}">
    <button type="button" data-sort="${esc(c.key)}">${esc(c.label)}${f.sort === c.key ? (f.dir === "desc" ? " ▼" : " ▲") : ""}</button></th>`;
  table.innerHTML = `<thead><tr><th class="st-sticky" scope="col">Player</th>${d.position === "K" || !d.players.some((p) => p.snap_pct != null) ? "" : head({ key: "snap_pct", label: "Snap %", tip: "Average share of team offensive snaps in games played" })}${cols.map(head).join("")}</tr></thead>
    <tbody>${rows.map((p) => `<tr${p.id ? ` data-pid="${esc(p.id)}" tabindex="0"` : ""}><td class="st-sticky"><span class="st-team">${stImg(p.headshot, "st-face", p.name)}<span><b>${esc(p.name)}${teamTagHtml(p.team)}</b><small>${esc(p.position)}${p.games != null ? ` · ${esc(p.games)} GP` : ""}</small></span></span></td>
      ${d.position === "K" || !d.players.some((x) => x.snap_pct != null) ? "" : `<td>${esc(stNum(p.snap_pct, "pct"))}</td>`}
      ${cols.map((c) => `<td class="${f.sort === c.key ? "st-sorted" : ""}">${esc(stNum(p.values[c.key], c.fmt))}</td>`).join("")}</tr>`).join("") || `<tr><td colspan="${cols.length + 2}" class="st-muted">No players match.</td></tr>`}</tbody>`;
  table.querySelectorAll("[data-sort]").forEach((b) => b.addEventListener("click", () => {
    if (f.sort === b.dataset.sort) f.dir = f.dir === "desc" ? "asc" : "desc"; else { f.sort = b.dataset.sort; f.dir = "desc"; }
    stDrawPlayers(table, d, cols);
  }));
  stHint(table);
}

// ------------------------------------------------------------- awards ----
async function stAwards(host) {
  host.innerHTML = stBack("Award Races", "Loading…") + stSpin();
  stWireBack(host);
  let d;
  try { await stLoadLogos(); d = await stFetch("/api/v1/stats/awards"); } catch (e) { host.innerHTML = stBack("Award Races", "") + stErr(e, "/api/v1/stats/awards"); stWireBack(host); return; }
  const codes = ST_AWARD_ORDER.filter((c) => d.awards[c]);
  if (!d.awards[ST.award]) ST.award = codes[0];
  host.innerHTML = `${stBack("Award Races", `${stMeta(d)} · model win share for all seven NFL Honors awards`)}
    <div class="st-awardtabs" role="tablist" aria-label="Award">${codes.map((c) => `<button type="button" role="tab" data-award="${c}" class="st-tab${c === ST.award ? " on" : ""}" aria-selected="${c === ST.award}">${c}</button>`).join("")}</div>
    <div id="st-award-body"></div>
    <details class="st-how"><summary>How the model works (and what it is not)</summary><ul>
      <li><b>Award score</b> = ${Object.entries(d.method.weights).map(([k, v]) => `${Math.round(v * 100)}% ${esc(k)}`).join(" + ")}, each a z-score against every eligible player (capped at ±3).</li>
      <li><b>Win share</b> turns the top 20 scores into percentages that sum to 100%. It is flatter early in the season and sharper late (temperature ${esc(d.method.base_temperature)} at a full season, assumed).</li>
      <li><b>Not a forecast.</b> The model has not been calibrated against past votes, so treat it as a ranking with a scale, not odds. ${ST_BACKTEST}</li>
      <li><b>Defenders</b> are scored on impact points (sacks, takeaways, tackles for loss, passes defended and forced fumbles weigh most; tackles least). The weights are assumed, and free data has no per-snap grades, so efficiency and production are correlated.</li>
      <li><b>Comeback</b> candidates are veterans who played 10 or fewer games last season. <b>Momentum</b> is the last three weeks against the season so far (change versus last year for comebacks).</li></ul></details>`;
  stWireBack(host);
  const body = host.querySelector("#st-award-body");
  const draw = () => { body.innerHTML = stAwardBody(d.awards[ST.award], d); };
  host.querySelectorAll("[data-award]").forEach((b) => b.addEventListener("click", () => {
    ST.award = b.dataset.award;
    host.querySelectorAll("[data-award]").forEach((x) => { x.classList.toggle("on", x === b); x.setAttribute("aria-selected", x === b); });
    draw();
  }));
  draw();
}

function stAwardBody(a, d) {
  if (!a.candidates.length) return `<p class="st-muted">${esc(a.note || "No eligible candidates yet.")}</p>`;
  const L = a.labels || {};
  const z = (c, k) => { const v = c.z[k]; return `<div class="st-z"><span>${esc(k === "wins" ? "Team success" : (L[k] || k))}</span><span class="st-bar ${v >= 0 ? "emerald" : "rose"}"><i style="--w:${Math.min(100, Math.abs(v) / 3 * 100)}%"></i></span><b>${esc(stSigned(v, 1))}</b></div>`; };
  const stat = (c) => {
    const s = c.stats || {};
    const bits = [];
    if (s.efficiency != null) bits.push(`${esc(L.efficiency || "Efficiency")} ${esc(Math.abs(s.efficiency) < 5 ? stSigned(s.efficiency, 2) : s.efficiency.toFixed(1))}`);
    if (s.counting != null) bits.push(`${esc(L.counting || "Production")} ${esc(Number(s.counting).toFixed(1))}`);
    if (s.team_win_pct != null) bits.push(`Team ${esc(stPct(s.team_win_pct, 0))} wins`);
    return bits.join(" · ");
  };
  return `<p class="st-note">${esc(a.name)} · ${esc(a.pool)} candidates scored. Model share, not a forecast.</p>
    <div class="st-podium">${a.candidates.map((c) => `<article class="st-cand${c.rank === 1 ? " lead" : ""}"${c.id ? ` data-pid="${esc(c.id)}" tabindex="0"` : ""}>
      <div class="st-cand-head"><span class="st-place">${esc(c.rank)}</span>${stImg(c.headshot, "st-headshot", c.name)}
        <div><h3>${esc(c.name)}</h3><small>${stLogo(c.team, "st-logo sm")} ${esc(c.team)} · ${esc(c.position)}</small></div>
        <div class="st-prob"><b>${stPct(c.probability, 1)}</b><small>model share</small></div></div>
      <div class="st-probbar"><i style="--w:${Math.min(100, c.probability * 100)}%"></i></div>
      <div class="st-cand-meta">${stDelta(c.delta)}<span>${stat(c)}</span></div>
      <div class="st-zs">${["efficiency", "counting", "wins", "momentum"].map((k) => z(c, k)).join("")}</div>
      <div class="st-cases"><div><h4 class="st-emerald">The case for</h4><ul>${c.case_for.map((x) => `<li>${esc(x)}</li>`).join("")}</ul></div>
        <div><h4 class="st-rose">The case against</h4><ul>${c.case_against.length ? c.case_against.map((x) => `<li>${esc(x)}</li>`).join("") : "<li class='st-muted'>Nothing stands out against the field.</li>"}</ul></div></div>
      ${c.benchmark ? `<p class="st-note">Past winners: ${esc(JSON.stringify(c.benchmark))}</p>` : ""}
    </article>`).join("")}</div>`;
}
