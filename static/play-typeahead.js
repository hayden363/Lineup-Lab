/* THE DAILY DRIVE - the typing helper (owner 2026-12-17: "help you not too much but a little so people don't get frustrated
   when they can't spell correct").

   After 3+ typed letters the answer box shows up to 4 player names, picked from EVERY name the game accepts
   (GET /api/play/names), never from this prompt's answers, so a suggestion can't tell you what is right. Matching
   forgives spelling: a name that starts with what you typed comes first, then near-misses (a typo, a dropped or swapped
   letter, or a wrong vowel: "wanham" finds DJ Wonnum, "hutchinsen" finds Aidan Hutchinson).

   Keys: Up/Down move, Enter on a highlighted name fills it and snaps, Esc closes. A tap fills and snaps too.
   window.DDTypeahead = { norm, distance, match(names, typed, max), attach(opts) }. match() is pure and unit-tested. */
(function (root) {
  "use strict";
  var SUFFIX = { jr: 1, sr: 1, ii: 1, iii: 1, iv: 1, v: 1 };
  var MAX = 4, MIN_LETTERS = 3, NO = 9;

  // same folding the server uses to judge an answer (engine.daily_drive.norm_name): accents, dots, hyphens, suffixes
  function norm(s) {
    s = String(s == null ? "" : s);
    if (s.normalize) s = s.normalize("NFKD").replace(/[\u0300-\u036f]/g, "");
    s = s.toLowerCase().replace(/-/g, " ").replace(/[.'`\u2019]/g, "").replace(/[^a-z0-9 ]/g, " ");
    return s.split(" ").filter(function (t) { return t && !SUFFIX[t]; }).join(" ");
  }

  // edit distance where swapping two neighbouring letters costs 1 (optimal string alignment). With `max` it gives up early
  // and answers max+1 once the words are surely farther apart than that (this runs over thousands of names per keystroke).
  function distance(a, b, max) {
    var n = a.length, m = b.length, i, j;
    if (max == null) max = n + m;
    if (Math.abs(n - m) > max) return max + 1;
    var p2 = null, p1 = [], cur;
    for (j = 0; j <= m; j++) p1[j] = j;
    for (i = 1; i <= n; i++) {
      cur = [i];
      var low = i;
      for (j = 1; j <= m; j++) {
        var c = a.charAt(i - 1) === b.charAt(j - 1) ? 0 : 1, v = Math.min(p1[j] + 1, cur[j - 1] + 1, p1[j - 1] + c);
        if (p2 && j > 1 && a.charAt(i - 1) === b.charAt(j - 2) && a.charAt(i - 2) === b.charAt(j - 1)) v = Math.min(v, p2[j - 2] + 1);
        cur[j] = v;
        if (v < low) low = v;
      }
      if (low > max) return max + 1;
      p2 = p1; p1 = cur;
    }
    return p1[m];
  }

  // consonant skeleton: keeps the first letter, drops the other vowels, collapses doubles ("wonnum" -> "wnm")
  function skeleton(s) {
    var out = s.charAt(0), prev = out;
    for (var i = 1; i < s.length; i++) {
      var ch = s.charAt(i);
      if ("aeiouy".indexOf(ch) >= 0 || ch === prev) continue;
      out += ch; prev = ch;
    }
    return out;
  }

  // cost of one typed word against one name word: 0 = a prefix of it; 1-2 = a near miss (a different first letter costs
  // one more); NO = not a match. Words under 4 letters must match exactly as a prefix.
  function wordCost(q, w) {
    if (w.indexOf(q) === 0) return 0;
    var L = q.length, lim = L < 4 ? 0 : (L < 5 ? 1 : 2);
    if (!lim) return NO;
    var best = Math.min(distance(q, w.slice(0, L), lim), distance(q, w.slice(0, L + 1), lim), distance(q, w.slice(0, L - 1), lim), distance(q, w, lim));
    if (best > 1) {
      var sq = skeleton(q);       // a wrong vowel or a dropped one: compare the consonants too
      if (sq.length >= 4) {       // (3 consonants match far too many names)
        var sw = skeleton(w);
        best = Math.min(best, 1 + Math.min(distance(sq, sw, 1), distance(sq, sw.slice(0, sq.length), 1)));
      }
    }
    if (q.charAt(0) !== w.charAt(0)) best++;
    return best <= lim ? best : NO;
  }

  // the typed words must line up with consecutive words of a name; the total cost has to stay within 2
  function nameCost(qts, nts, memo) {
    var best = NO;
    for (var j = 0; j + qts.length <= nts.length; j++) {
      var sum = 0;
      for (var i = 0; i < qts.length && sum < NO; i++) {
        var w = nts[j + i], m = memo[i], c = m[w];
        if (c === undefined) c = m[w] = wordCost(qts[i], w);
        sum = c >= NO ? NO : sum + c;
      }
      if (sum <= 2 && sum < best) best = sum;
      if (best === 0) break;
    }
    return best;
  }

  var indexed = null;     // the names list last indexed -> its normalized words
  function index(names) {
    if (indexed && indexed.names === names) return indexed.words;
    var words = new Array(names.length);
    for (var i = 0; i < names.length; i++) words[i] = norm(names[i]).split(" ");
    indexed = { names: names, words: words };
    return words;
  }

  // up to `max` names for what was typed, best first (ties: the list's own order, most known player first)
  function match(names, typed, max) {
    var q = norm(typed), qts = q ? q.split(" ") : [];
    max = max || MAX;
    if (!names || q.replace(/ /g, "").length < MIN_LETTERS) return [];
    var words = index(names), hits = [], i, c, memo = qts.map(function () { return {}; });
    for (i = 0; i < names.length && hits.length < max; i++) {     // pass 1: starts like what you typed
      if (words[i].length >= qts.length && nameCost(qts, words[i], memo) === 0) hits.push(i);
    }
    if (hits.length < max) {                                       // pass 2: spelled a little off
      var near = [];
      for (i = 0; i < names.length; i++) {
        if (hits.indexOf(i) >= 0 || words[i].length < qts.length) continue;
        c = nameCost(qts, words[i], memo);
        if (c < NO) near.push([c, i]);
      }
      near.sort(function (a, b) { return a[0] - b[0] || a[1] - b[1]; });
      for (i = 0; i < near.length && hits.length < max; i++) hits.push(near[i][1]);
    }
    return hits.map(function (k) { return names[k]; });
  }

  // ------------------------------------------------------------------ the dropdown
  var seq = 0, namesP = null;
  function loadNames() {      // one fetch per page; the server lets the browser keep it for a day. A failure is silent.
    if (!namesP) {
      namesP = fetch("/api/play/names").then(function (r) { return r.ok ? r.json() : null; })
        .then(function (j) { if (!j || !Array.isArray(j.names)) throw new Error("no names"); return j.names; })
        .catch(function () { namesP = null; return null; });
    }
    return namesP;
  }

  // o: {input, dock, before (the element to sit above), avoid (an element the list must not cover), onPick(name)}
  function attach(o) {
    var input = o.input, id = "ddta" + (++seq), items = [], active = -1, stamp = 0;
    var list = document.createElement("ul");
    list.className = "dd-ta"; list.id = id; list.hidden = true;
    list.setAttribute("role", "listbox"); list.setAttribute("aria-label", "Name suggestions");
    o.dock.insertBefore(list, o.before);
    input.setAttribute("role", "combobox"); input.setAttribute("aria-autocomplete", "list");
    input.setAttribute("aria-controls", id); input.setAttribute("aria-expanded", "false");

    function mark() {
      for (var i = 0; i < list.children.length; i++) list.children[i].setAttribute("aria-selected", i === active ? "true" : "false");
      if (active >= 0) input.setAttribute("aria-activedescendant", id + "-" + active); else input.removeAttribute("aria-activedescendant");
    }
    function close() {
      stamp++; items = []; active = -1; list.hidden = true; list.textContent = "";
      input.setAttribute("aria-expanded", "false"); input.removeAttribute("aria-activedescendant");
    }
    function pick(i) {
      var name = items[i]; if (name == null) return;
      close(); input.value = name; input.classList.remove("bad"); o.onPick(name);
    }
    function show(found) {
      items = found; active = -1; list.textContent = "";
      if (!items.length || input.disabled) { close(); return; }
      items.forEach(function (n, i) {
        var li = document.createElement("li");
        li.id = id + "-" + i; li.setAttribute("role", "option"); li.textContent = n;
        li.addEventListener("click", function () { pick(i); });
        list.appendChild(li);
      });
      list.hidden = false; input.setAttribute("aria-expanded", "true");
      if (o.avoid) {      // a short phone with the keyboard up: drop rows rather than cover the question
        var floor = o.avoid.getBoundingClientRect().bottom + 6;
        while (items.length > 1 && list.getBoundingClientRect().top < floor) { items.pop(); list.removeChild(list.lastChild); }
      }
      mark();
    }
    function update() {
      var my = ++stamp, q = input.value;
      if (input.disabled || norm(q).replace(/ /g, "").length < MIN_LETTERS) { close(); stamp = my; return; }
      loadNames().then(function (names) { if (my === stamp && names) show(match(names, q, MAX)); });
    }
    list.addEventListener("pointerdown", function (e) { e.preventDefault(); });   // a tap must not drop the keyboard
    input.addEventListener("input", update);
    input.addEventListener("focus", loadNames);                                   // warm the list before the first 3 letters
    input.addEventListener("blur", function () { setTimeout(function () { if (document.activeElement !== input) close(); }, 150); });
    input.addEventListener("keydown", function (e) {
      if (list.hidden) return;
      if (e.key === "ArrowDown") { active = (active + 1) % items.length; mark(); e.preventDefault(); }
      else if (e.key === "ArrowUp") { active = active <= 0 ? items.length - 1 : active - 1; mark(); e.preventDefault(); }
      else if (e.key === "Enter" && active >= 0) { e.preventDefault(); pick(active); }
      else if (e.key === "Escape") { close(); e.preventDefault(); e.stopPropagation(); }
    });
    if (input.form) input.form.addEventListener("submit", close);
    return { close: close };
  }

  root.DDTypeahead = { norm: norm, distance: distance, match: match, attach: attach };
})(typeof window !== "undefined" ? window : this);
