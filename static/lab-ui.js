// Lab UI v2 (static/lab-ui.css): a short label above each page title, and the command bar.
// Command bar: press "/" or Ctrl/Cmd+K anywhere (or the "Jump to…" field in the side menu) to go to any tab or open any
// player's card. Tabs come from the side menu itself, so a new tab shows up here with no change to this file. Players come
// from GET /api/search (public, the same search the Big Board uses). Nothing here runs on the Daily Drive page.
(function () {
  "use strict";

  // ---- page eyebrows: a numbered label above each title ("03 // Matchup center") -------------------------------------
  var EYEBROW = {
    live: "Game day", myteam: "Matchup center", league: "League office", startsit: "Lineup decisions", trade: "Trade desk",
    waivers: "Free agents", board: "Rankings", draft: "Draft room", mockdraft: "Mock draft", news: "The wire",
    stats: "Stat lab", chat: "League chat", settings: "Account",
  };
  function navTabs() {
    return Array.prototype.slice.call(document.querySelectorAll("#sidebar .nav-item[data-tab]"));
  }
  function setEyebrows() {
    navTabs().forEach(function (b, i) {
      var tab = b.dataset.tab, head = document.querySelector("#tab-" + tab + " .page-header");
      if (!head) return;
      var n = String(i + 1).padStart(2, "0");
      head.setAttribute("data-eyebrow", n + " // " + (EYEBROW[tab] || label(b)));
    });
  }
  function label(b) {
    var l = b.querySelector(".nav-label");
    return (l ? l.textContent : b.textContent).trim();
  }

  // ---- command bar ----------------------------------------------------------------------------------------------------
  var ICON_SEARCH = '<svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><circle cx="9" cy="9" r="5.5"/><path d="M13.2 13.2 17 17"/></svg>';
  var ICON_USER = '<svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><circle cx="10" cy="7" r="3.2"/><path d="M4 17c.9-3 3.2-4.6 6-4.6s5.1 1.6 6 4.6"/></svg>';
  var isMac = /Mac|iPhone|iPad/.test(navigator.platform || navigator.userAgent || "");
  var root = null, input = null, list = null, items = [], sel = 0, lastFocus = null, searchSeq = 0, searchTimer = null;

  function escHtml(s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }
  function signedIn() { return !document.body.classList.contains("auth-pending") && !!document.querySelector("#sidebar"); }

  function build() {
    root = document.createElement("div");
    root.className = "cmdk-backdrop";
    root.hidden = true;
    root.innerHTML =
      '<div class="cmdk" role="dialog" aria-modal="true" aria-label="Jump to a page or player">' +
      '<div class="cmdk-top">' + ICON_SEARCH +
      '<input class="cmdk-input" type="text" autocomplete="off" spellcheck="false" placeholder="Jump to a page or search a player" aria-label="Jump to a page or search a player" role="combobox" aria-expanded="true" aria-controls="cmdk-list">' +
      "<kbd>esc</kbd></div>" +
      '<ul class="cmdk-list" id="cmdk-list" role="listbox"></ul>' +
      '<div class="cmdk-foot"><span><kbd>↑</kbd><kbd>↓</kbd> move</span><span><kbd>enter</kbd> open</span><span><kbd>' + (isMac ? "⌘" : "ctrl") + "</kbd><kbd>K</kbd> anytime</span></div>" +
      "</div>";
    document.body.appendChild(root);
    input = root.querySelector(".cmdk-input");
    list = root.querySelector(".cmdk-list");
    root.addEventListener("mousedown", function (e) { if (e.target === root) close(); });
    input.addEventListener("input", function () { render(); queueSearch(); });
    input.addEventListener("keydown", onKey);
    list.addEventListener("mousemove", function (e) {
      var li = e.target.closest(".cmdk-item");
      if (li) select(+li.dataset.i, false);
    });
    list.addEventListener("click", function (e) {
      var li = e.target.closest(".cmdk-item");
      if (li) run(items[+li.dataset.i]);
    });
  }

  function pageItems(q) {
    var out = [];
    navTabs().forEach(function (b) {
      if (b.style.display === "none") return;    // e.g. Draft Board until a draft exists
      var name = label(b), hay = (name + " " + (EYEBROW[b.dataset.tab] || "")).toLowerCase();
      if (q && hay.indexOf(q) === -1) return;
      var ic = b.querySelector(".nav-icon svg");
      out.push({ kind: "page", tab: b.dataset.tab, title: name, meta: EYEBROW[b.dataset.tab] || "", icon: ic ? ic.outerHTML : "" });
    });
    return out;
  }

  var players = [];
  function queueSearch() {
    clearTimeout(searchTimer);
    var q = input.value.trim();
    if (q.length < 2) { players = []; render(); return; }
    var seq = ++searchSeq;
    searchTimer = setTimeout(function () {
      fetch("/api/search?q=" + encodeURIComponent(q) + "&limit=8", { credentials: "same-origin" })
        .then(function (r) { return r.ok ? r.json() : { results: [] }; })
        .then(function (d) {
          if (seq !== searchSeq || root.hidden) return;
          players = (d.results || []).map(function (p) {
            return { kind: "player", id: p.player_id, title: p.player_display_name, meta: [p.position, p.recent_team].filter(Boolean).join(" · "), img: p.headshot_url };
          });
          render();
        })
        .catch(function () { /* search is a bonus: the page list still works */ });
    }, 160);
  }

  function render() {
    var q = input.value.trim().toLowerCase();
    var pages = pageItems(q);
    items = pages.concat(players);
    if (sel >= items.length) sel = 0;
    var html = "";
    if (pages.length) html += '<li class="cmdk-group" role="presentation">Pages</li>';
    items.forEach(function (it, i) {
      if (it.kind === "player" && (i === 0 || items[i - 1].kind !== "player")) html += '<li class="cmdk-group" role="presentation">Players</li>';
      var ic = it.kind === "player"
        ? (it.img && typeof proxyImg === "function" ? '<img alt="" src="' + escHtml(proxyImg(it.img)) + '" loading="lazy">' : ICON_USER)
        : it.icon;
      html += '<li class="cmdk-item" role="option" id="cmdk-o' + i + '" data-i="' + i + '" aria-selected="' + (i === sel) + '">' +
        '<span class="ci-ic">' + ic + '</span><span class="ci-t">' + escHtml(it.title) + '</span><span class="ci-m">' + escHtml(it.meta) + "</span></li>";
    });
    if (!items.length) {
      html = '<li class="cmdk-empty">' + (q.length >= 2 ? "No page or player matches “" + escHtml(input.value.trim()) + "”." : "Type a page or a player's name.") + "</li>";
    }
    list.innerHTML = html;
    if (items.length) input.setAttribute("aria-activedescendant", "cmdk-o" + sel); else input.removeAttribute("aria-activedescendant");
    list.querySelectorAll(".cmdk-item img").forEach(function (img) {
      img.addEventListener("error", function () { img.replaceWith(document.createRange().createContextualFragment(ICON_USER)); }, { once: true });
    });
  }

  function select(i, scroll) {
    if (!items.length) return;
    sel = (i + items.length) % items.length;
    list.querySelectorAll(".cmdk-item").forEach(function (li) { li.setAttribute("aria-selected", String(+li.dataset.i === sel)); });
    input.setAttribute("aria-activedescendant", "cmdk-o" + sel);
    if (scroll !== false) { var li = list.querySelector('[data-i="' + sel + '"]'); if (li) li.scrollIntoView({ block: "nearest" }); }
  }

  function onKey(e) {
    if (e.key === "ArrowDown") { e.preventDefault(); select(sel + 1); }
    else if (e.key === "ArrowUp") { e.preventDefault(); select(sel - 1); }
    else if (e.key === "Enter") { e.preventDefault(); if (items[sel]) run(items[sel]); }
    else if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); close(); }
    else if (e.key === "Tab") { e.preventDefault(); }   // focus stays in the dialog
  }

  function run(it) {
    close();
    if (it.kind === "page") {
      var b = document.querySelector('#sidebar .nav-item[data-tab="' + it.tab + '"]');
      if (b) b.click(); else if (typeof switchTab === "function") switchTab(it.tab);
    } else if (it.kind === "player" && typeof openPlayerModal === "function") {
      openPlayerModal(it.id);
    }
  }

  function open() {
    if (!root) build();
    if (!root.hidden) return;
    lastFocus = document.activeElement;
    players = []; sel = 0; input.value = "";
    root.hidden = false;
    render();
    input.focus();
  }
  function close() {
    if (!root || root.hidden) return;
    root.hidden = true;
    clearTimeout(searchTimer); searchSeq++;
    if (lastFocus && lastFocus.focus && document.contains(lastFocus)) lastFocus.focus({ preventScroll: true });
  }

  function typing(t) {
    return t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName));
  }
  document.addEventListener("keydown", function (e) {
    if (!signedIn()) return;
    var k = (e.key || "").toLowerCase();
    if ((e.metaKey || e.ctrlKey) && k === "k") { e.preventDefault(); root && !root.hidden ? close() : open(); return; }
    if (k === "/" && !e.metaKey && !e.ctrlKey && !e.altKey && !typing(e.target) && !document.querySelector(".modal")) { e.preventDefault(); open(); }
  });

  function addHint() {
    var nav = document.querySelector("#sidebar .sidebar-nav");
    if (!nav || document.querySelector(".cmdk-hint")) return;
    var b = document.createElement("button");
    b.type = "button"; b.className = "cmdk-hint"; b.setAttribute("aria-label", "Jump to a page or player");
    b.innerHTML = ICON_SEARCH + "<span>Jump to…</span><kbd>" + (isMac ? "⌘K" : "/") + "</kbd>";
    b.addEventListener("click", open);
    nav.parentNode.insertBefore(b, nav);
  }

  // Some pages (Stats) draw their header only when first opened, so label new headers as they appear.
  function watchHeaders() {
    if (!("MutationObserver" in window)) return;
    var main = document.querySelector("main") || document.body, queued = false;
    new MutationObserver(function () {
      if (queued) return;
      queued = true;
      requestAnimationFrame(function () {
        queued = false;
        if (document.querySelector(".page-header:not([data-eyebrow])")) setEyebrows();
      });
    }).observe(main, { childList: true, subtree: true });
  }

  function init() { setEyebrows(); addHint(); watchHeaders(); }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", init); else init();
  window.LabUI = { open: open, close: close };
})();
