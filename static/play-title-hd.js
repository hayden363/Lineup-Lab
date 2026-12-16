/* Lineup Lab title screen, high-resolution art (owner 2026-12-15: "high res, more game-like graphics").
   Drawn at the device's own pixel ratio (up to 3x) instead of the 196 px pixel canvas: a night stadium with depth, floodlight bloom,
   mown turf with yard lines in perspective, a lit leather football, the broadcast-style logo lockup, and a little motion (light sweep,
   camera drift, motes). Static layers are painted once per resize; a frame is a handful of drawImage calls. prefers-reduced-motion = one still frame.
   play-title.js mounts this under its own DOM (PLAY button, tagline, links) and falls back to the pixel art if this file is missing or ?old=1. */
(function () {
  "use strict";
  var TAU = Math.PI * 2, F = "'Barlow Condensed', Impact, sans-serif", M = 14;
  function rnd(s) { return function () { s |= 0; s = s + 0x6D2B79F5 | 0; var t = Math.imul(s ^ s >>> 15, 1 | s); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; }
  function mk(w, h) { var c = document.createElement("canvas"); c.width = Math.max(1, Math.ceil(w)); c.height = Math.max(1, Math.ceil(h)); return c; }
  function glow(c, x, y, r, rgb, a) { var g = c.createRadialGradient(x, y, 0, x, y, r); g.addColorStop(0, "rgba(" + rgb + "," + a + ")"); g.addColorStop(0.35, "rgba(" + rgb + "," + a * 0.35 + ")"); g.addColorStop(1, "rgba(" + rgb + ",0)"); c.fillStyle = g; c.fillRect(x - r, y - r, r * 2, r * 2); }

  var CSS = ".dt.hd{background:#050d1c}.dt .dt-hd{image-rendering:auto;transition:opacity .35s}.dt.go .dt-hd{opacity:0}" +
    ".dt.hd .dt-play{display:flex;align-items:center;justify-content:center;gap:12px;overflow:hidden;color:#04140d;font:italic 900 40px/1 " + F + ";letter-spacing:.05em;text-transform:uppercase;border:3px solid #04140d;border-radius:18px;" +
    "background:linear-gradient(180deg,#d5ffe3 0%,#7cf2a6 38%,#34d399 62%,#1c7d4d 100%);box-shadow:0 7px 0 #0b3f2a,0 7px 0 3px #04140d,0 16px 34px rgba(52,211,153,.5),inset 0 2px 0 rgba(255,255,255,.85);" +
    "transition:transform .08s,box-shadow .08s;-webkit-tap-highlight-color:transparent}.dt.hd .dt-play::before{content:'';width:22px;height:26px;background:#04140d;clip-path:polygon(0 0,100% 50%,0 100%)}" +
    ".dt.hd .dt-play::after{content:'';position:absolute;top:-20%;bottom:-20%;left:0;width:34%;background:linear-gradient(100deg,transparent,rgba(255,255,255,.65),transparent);transform:translateX(-160%) skewX(-18deg);animation:dthd-shine 3.6s ease-in-out 1.2s infinite}" +
    ".dt.hd .dt-play:active,.dt.hd .dt-play.dn{transform:translateY(6px) scale(.985);box-shadow:0 1px 0 #0b3f2a,0 1px 0 3px #04140d,0 6px 14px rgba(52,211,153,.4),inset 0 2px 0 rgba(255,255,255,.6)}" +
    "@keyframes dthd-shine{0%{transform:translateX(-160%) skewX(-18deg)}38%,100%{transform:translateX(420%) skewX(-18deg)}}" +
    ".dt.hd .dt-tag b{font-size:21px;letter-spacing:.2em;color:#7cf2a6}.dt.hd .dt-tag span{font-size:19px;font-weight:600;color:#e8f6ee}" +
    ".dt.hd .dt-links button{background:rgba(5,13,28,.62);border:1px solid rgba(124,242,166,.35);-webkit-backdrop-filter:blur(6px);backdrop-filter:blur(6px)}" +
    "@media(prefers-reduced-motion:reduce){.dt.hd .dt-play::after{animation:none;display:none}.dt .dt-hd{transition:none}}";

  function mount(box, o) {
    if (!document.getElementById("dthd-css")) { var st = document.createElement("style"); st.id = "dthd-css"; st.textContent = CSS; document.head.appendChild(st); }
    var cv = document.createElement("canvas"), c = cv.getContext("2d"); cv.className = "dt-hd"; cv.setAttribute("aria-hidden", "true");
    cv.style.cssText = "position:absolute;inset:0;width:100%;height:100%";
    box.insertBefore(cv, box.firstChild.nextSibling); box.classList.add("hd");
    var W = 0, H = 0, D = 1, far, near, ballC, logoC, sweepC, drift = { dx: 0, dy: 0 }, G = null, raf = 0, t0 = performance.now(), motes = [], flash = [], lights = [], hide = false;

    function build() {
      D = Math.min(window.devicePixelRatio || 1, 3); W = box.clientWidth; H = box.clientHeight; if (!W || !H) return null;
      cv.width = Math.round(W * D); cv.height = Math.round(H * D);
      var hz = Math.round(H * 0.47), wide = W > H * 0.8, r = rnd(11), i, j, x, y, bowl = Math.min(H * 0.17, 150);
      var bw = Math.min(W * 0.66, H * 0.34 * 1.7, 330), lw = Math.min(W * 0.88, wide ? 600 : 460);
      G = { hz: hz, bw: bw, lw: lw, bx: W / 2, by: hz + (H - hz) * 0.27 };
      // ---- far layer: sky, floodlights, stadium bowl (parallax: drifts least)
      far = mk((W + 2 * M) * D, (hz + M + 6) * D); var f = far.getContext("2d"); f.scale(D, D); f.translate(M, M);
      var sk = f.createLinearGradient(0, -M, 0, hz); sk.addColorStop(0, "#02060f"); sk.addColorStop(0.5, "#081a33"); sk.addColorStop(0.85, "#0f3a4a"); sk.addColorStop(1, "#16604a");
      f.fillStyle = sk; f.fillRect(-M, -M, W + 2 * M, hz + M + 6);
      for (i = 0; i < 70; i++) { f.fillStyle = "rgba(220,240,255," + (0.15 + r() * 0.5) + ")"; f.fillRect(r() * W, r() * hz * 0.5, 1, 1); }
      lights = [];
      [0.1, 0.9].forEach(function (k, n) {
        var lx = W * k, ly = Math.max(H * 0.2, 96); lights.push([lx, ly + 18]);
        var cone = f.createLinearGradient(lx, ly, lx + (n ? -1 : 1) * W * 0.22, hz); cone.addColorStop(0, "rgba(210,255,230,.2)"); cone.addColorStop(1, "rgba(210,255,230,0)");
        f.fillStyle = cone; f.beginPath(); f.moveTo(lx - 16, ly); f.lineTo(lx + 16, ly); f.lineTo(lx + (n ? -1 : 1) * W * 0.32 + 120, hz); f.lineTo(lx + (n ? -1 : 1) * W * 0.32 - 120, hz); f.fill();
        f.fillStyle = "#0a1424"; f.fillRect(lx - 3, ly + 40, 6, hz - ly); f.fillStyle = "#101c30"; f.fillRect(lx - 26, ly - 2, 52, 44);
        for (j = 0; j < 12; j++) { var gx = lx - 20 + (j % 4) * 13.3, gy = ly + 4 + ((j / 4) | 0) * 13; f.fillStyle = "#f4fffa"; f.beginPath(); f.arc(gx, gy + 3, 4, 0, TAU); f.fill(); }
        f.globalCompositeOperation = "lighter"; glow(f, lx, ly + 18, 120, "170,255,210", 0.55); glow(f, lx, ly + 18, 46, "255,255,255", 0.8); f.globalCompositeOperation = "source-over";
      });
      // the bowl: a dark wall with rows of fans that get bigger, brighter and sharper toward the field
      var top = hz - bowl, bg = f.createLinearGradient(0, top - 20, 0, hz); bg.addColorStop(0, "#050c18"); bg.addColorStop(1, "#0a1f2a");
      f.fillStyle = bg; for (x = -M; x < W + M; x += 3) { var e = Math.pow((x - W / 2) / (W / 2), 2); f.fillRect(x, top - 26 * e - 4, 3, bowl + 30 * e + 6); }
      // the crowd, out of focus: soft discs of colour (jerseys, faces, phones) that grow, brighten and sharpen toward the field, plus bokeh rings and flash bulbs
      var rows = Math.round(bowl / 4.2), cols = ["#25a161", "#34d399", "#dde6e8", "#8fa3ad", "#16603f", "#c68a5c", "#f5c26b", "#e8f6ee"], discs = {};
      function disc(col) { if (discs[col]) return discs[col]; var d = mk(32, 32), q = d.getContext("2d"), g = q.createRadialGradient(16, 16, 0, 16, 16, 16); g.addColorStop(0, col); g.addColorStop(0.45, col); g.addColorStop(1, "rgba(0,0,0,0)"); q.fillStyle = g; q.fillRect(0, 0, 32, 32); q.globalCompositeOperation = "destination-in"; var m = q.createRadialGradient(16, 16, 0, 16, 16, 16); m.addColorStop(0, "rgba(0,0,0,1)"); m.addColorStop(0.5, "rgba(0,0,0,.8)"); m.addColorStop(1, "rgba(0,0,0,0)"); q.fillStyle = m; q.fillRect(0, 0, 32, 32); return (discs[col] = d); }
      for (j = 0; j < rows; j++) {
        var k = j / rows, s = 1.3 + 3.4 * k, yy = top + 4 + k * (bowl - 10);
        for (x = r() * s; x < W + M; x += s * 1.25) { var ee = Math.pow((x - W / 2) / (W / 2), 2), cc = cols[(r() * cols.length) | 0], rr = s * (0.7 + r() * 0.6), cy = yy - 24 * ee * (1 - k * 0.4); f.globalAlpha = (0.16 + 0.5 * k) * (0.45 + r() * 0.75); f.drawImage(disc(cc), x - rr, cy - rr, rr * 2, rr * 2);
          if (k > 0.55 && r() > 0.93) { f.globalAlpha = 0.22; f.strokeStyle = cc; f.lineWidth = 0.8; f.beginPath(); f.arc(x, cy, rr * 1.5, 0, TAU); f.stroke(); } }
        if (j % 9 === 8) { f.globalAlpha = 0.5; f.fillStyle = "#050c18"; f.fillRect(-M, yy + s * 1.2, W + 2 * M, 2 + k * 3); }   // tier gaps
      }
      f.globalAlpha = 0.5; var soft = f.createLinearGradient(0, top, 0, hz); soft.addColorStop(0, "rgba(5,12,24,.55)"); soft.addColorStop(1, "rgba(5,12,24,0)"); f.fillStyle = soft; f.fillRect(-M, top - 20, W + 2 * M, bowl + 20);
      f.globalAlpha = 1; var hzG = f.createLinearGradient(0, hz - 44, 0, hz); hzG.addColorStop(0, "rgba(52,211,153,0)"); hzG.addColorStop(1, "rgba(124,242,166,.38)"); f.fillStyle = hzG; f.fillRect(-M, hz - 44, W + 2 * M, 44);
      flash = []; for (i = 0; i < 26; i++) flash.push([r() * W, top + 8 + r() * bowl * 0.8, r() * 6, 1 + r() * 1.6]);
      // ---- near layer: the turf, striped, with yard lines running into the distance (drifts most)
      near = mk((W + 2 * M) * D, (H - hz + 2 * M) * D); var n = near.getContext("2d"); n.scale(D, D); n.translate(M, -hz + M);
      var rowsN = Math.ceil((H - hz) * 1.0), dep = function (u) { return 1 / (u + 0.07); };
      for (y = hz; y < H + M; y += 1) {
        var u = (y - hz) / (H - hz), d = dep(u), sI = Math.floor(d * 2.2) & 1, li = 0.55 + 0.6 * Math.pow(u, 0.6);
        n.fillStyle = "rgb(" + ((sI ? 14 : 20) * li | 0) + "," + ((sI ? 82 : 100) * li | 0) + "," + ((sI ? 46 : 58) * li | 0) + ")"; n.fillRect(-M, y, W + 2 * M, 1.4);
      }
      n.globalAlpha = 0.75; n.fillStyle = "#e8fff0";
      for (j = 2; j < 14; j++) { var dl = j * 0.9 + 1.2, ul = 1 / dl - 0.07; if (ul <= 0.005 || ul > 1.1) continue; var yl = hz + ul * (H - hz), th = 0.7 + 4.5 * ul; n.globalAlpha = 0.22 + 0.6 * ul; n.fillRect(-M, yl, W + 2 * M, th); }
      n.globalAlpha = 0.8; n.strokeStyle = "#e8fff0"; [-1, 1].forEach(function (sd) { n.lineWidth = 1.5; n.beginPath(); n.moveTo(W / 2 + sd * W * 0.02, hz); n.lineTo(W / 2 + sd * W * 1.5, H + M); n.stroke(); });
      n.globalAlpha = 1;
      for (i = 0; i < W * (H - hz) / 90; i++) { var gy = hz + Math.pow(r(), 0.6) * (H - hz); n.fillStyle = r() > 0.5 ? "rgba(255,255,255,.06)" : "rgba(0,20,10,.12)"; var gl = 1 + (gy - hz) / (H - hz) * 5; n.fillRect(r() * W, gy, 0.8, gl); }
      var sp = n.createRadialGradient(W / 2, G.by, 10, W / 2, G.by, Math.max(W, H) * 0.7); sp.addColorStop(0, "rgba(180,255,210,.28)"); sp.addColorStop(0.5, "rgba(80,200,140,.06)"); sp.addColorStop(1, "rgba(0,0,0,.5)");
      n.fillStyle = sp; n.fillRect(-M, hz, W + 2 * M, H - hz + M);
      var fade = n.createLinearGradient(0, hz, 0, hz + 40); fade.addColorStop(0, "rgba(22,96,74,.7)"); fade.addColorStop(1, "rgba(22,96,74,0)"); n.fillStyle = fade; n.fillRect(-M, hz, W + 2 * M, 40);
      ballC = ball(bw); logoC = logo(lw);
      sweepC = mk(logoC.width, logoC.height);
      G.lh = logoC.height / D; G.ly = Math.round(Math.max(H * 0.085, 62) + (wide ? 0 : 6));
      G.btn = { w: Math.min(W - 64, wide ? 300 : 280), h: 70 }; G.btn.x = Math.round((W - G.btn.w) / 2); G.btn.y = Math.round(H * 0.775);
      G.by = Math.round(Math.min(hz + (H - hz) * 0.3, G.btn.y - bw * 0.2 - 30));
      G.tagY = G.ly + G.lh + 6; motes = []; for (i = 0; i < (wide ? 46 : 30); i++) motes.push([r() * W, r() * H, 0.4 + r() * 1.5, 6 + r() * 16, r() * TAU]);
      return G;
    }
    function ball(bw) {       // a lit leather football, long axis horizontal: a symmetric prolate spheroid, key light from above-left, green bounce from the turf
      var a = bw / 2, b = a * 0.5, pad = 14, cvb = mk((bw + pad * 2) * D, (b * 2 + pad * 2) * D), x = cvb.getContext("2d"), i; x.scale(D, D); x.translate(a + pad, b + pad);
      function prof(u) { return b * Math.pow(Math.max(0, 1 - u * u), 0.7); }
      function shape() { x.beginPath(); for (i = -48; i <= 48; i++) { var u = i / 48; x[i === -48 ? "moveTo" : "lineTo"](u * a, -prof(u)); } for (i = 48; i >= -48; i--) { var v = i / 48; x.lineTo(v * a, prof(v)); } x.closePath(); }
      shape(); var g = x.createLinearGradient(0, -b, 0, b); g.addColorStop(0, "#e8a266"); g.addColorStop(0.3, "#c2703a"); g.addColorStop(0.62, "#8a4120"); g.addColorStop(1, "#3a1708"); x.fillStyle = g; x.fill();
      x.save(); shape(); x.clip();
      var e = x.createLinearGradient(-a, 0, a, 0); e.addColorStop(0, "rgba(20,6,2,.55)"); e.addColorStop(0.2, "rgba(20,6,2,0)"); e.addColorStop(0.8, "rgba(20,6,2,0)"); e.addColorStop(1, "rgba(20,6,2,.55)"); x.fillStyle = e; x.fillRect(-a, -b, a * 2, b * 2);   // both ends fall away equally
      x.fillStyle = "rgba(0,0,0,.11)"; for (i = 0; i < 300; i++) x.fillRect((Math.sin(i * 12.9) * 0.5 + 0.5) * a * 2 - a, (Math.sin(i * 78.2) * 0.5 + 0.5) * b * 2 - b, 1.2, 1.2);   // leather pebble
      [-1, 1].forEach(function (sd) {   // the two white bands, mirrored, curving round the body
        var x0 = sd * a * 0.6, w = a * 0.07, bow = sd * a * 0.045; x.fillStyle = "#f6f6f0"; x.beginPath(); x.moveTo(x0 - w / 2, -b * 1.1); x.quadraticCurveTo(x0 - w / 2 + bow * 2, 0, x0 - w / 2, b * 1.1); x.lineTo(x0 + w / 2, b * 1.1); x.quadraticCurveTo(x0 + w / 2 + bow * 2, 0, x0 + w / 2, -b * 1.1); x.fill();
        x.fillStyle = "rgba(0,0,0,.18)"; x.beginPath(); x.moveTo(x0 + w / 2, -b * 1.1); x.quadraticCurveTo(x0 + w / 2 + bow * 2, 0, x0 + w / 2, b * 1.1); x.lineTo(x0 + w / 2 + 1.5, b * 1.1); x.quadraticCurveTo(x0 + w / 2 + 1.5 + bow * 2, 0, x0 + w / 2 + 1.5, -b * 1.1); x.fill(); });
      x.strokeStyle = "rgba(40,16,6,.55)"; x.lineCap = "round"; x.lineWidth = Math.max(3.2, a * 0.036); x.beginPath(); x.moveTo(-a * 0.3, -b * 0.34); x.lineTo(a * 0.3, -b * 0.34); x.stroke();   // lace seam + shadow, then the laces
      x.strokeStyle = "#f6f6f0"; x.lineWidth = Math.max(2.2, a * 0.026); x.beginPath(); x.moveTo(-a * 0.29, -b * 0.35); x.lineTo(a * 0.29, -b * 0.35); x.stroke();
      x.lineWidth = Math.max(1.8, a * 0.022); for (i = -4; i <= 4; i++) { x.beginPath(); x.moveTo(i * a * 0.062, -b * 0.52); x.lineTo(i * a * 0.062, -b * 0.18); x.stroke(); }
      var sh = x.createLinearGradient(0, -b, 0, b); sh.addColorStop(0, "rgba(255,255,255,.26)"); sh.addColorStop(0.32, "rgba(255,255,255,0)"); sh.addColorStop(0.7, "rgba(0,0,0,.16)"); sh.addColorStop(1, "rgba(0,0,0,.5)"); x.fillStyle = sh; x.fillRect(-a, -b * 1.4, a * 2, b * 2.8);
      var bn = x.createLinearGradient(0, b * 0.4, 0, b); bn.addColorStop(0, "rgba(52,211,153,0)"); bn.addColorStop(1, "rgba(124,242,166,.32)"); x.fillStyle = bn; x.fillRect(-a, b * 0.4, a * 2, b * 0.7);   // green bounce light off the turf
      x.restore();
      x.save(); var sp = x.createRadialGradient(0, 0, 0, 0, 0, a * 0.42); sp.addColorStop(0, "rgba(255,244,225,.7)"); sp.addColorStop(0.45, "rgba(255,235,205,.18)"); sp.addColorStop(1, "rgba(255,235,205,0)"); x.fillStyle = sp; x.translate(-a * 0.16, -b * 0.6); x.scale(1.7, 0.34); x.beginPath(); x.arc(0, 0, a * 0.42, 0, TAU); x.fill(); x.restore();
      x.strokeStyle = "rgba(2,6,7,.92)"; x.lineWidth = 2; x.lineJoin = "round"; shape(); x.stroke();
      return cvb;
    }
    function logo(lw) {       // LINEUP in extruded broadcast type over a green LAB slab
      var meas = mk(4, 4).getContext("2d"); meas.font = "italic 900 100px " + F; var tw = meas.measureText("LINEUP").width || 330, fs = Math.min(100 * lw / tw, 150), dpt = Math.max(5, fs * 0.075), slab = fs * 0.5;
      var w = lw + 28, h = fs * 0.86 + dpt + slab + 40, cl = mk(w * D, h * D), x = cl.getContext("2d"); x.scale(D, D); x.font = "italic 900 " + fs + "px " + F; x.textAlign = "center"; x.textBaseline = "alphabetic"; x.lineJoin = "round";
      var cx = w / 2 - dpt * 0.3, by = fs * 0.82 + 10, k; if (G) G.li = { fs: fs, dpt: dpt, slab: slab, w: w, h: h, cx: cx, by: by };
      for (k = dpt; k >= 1; k -= 0.5) { x.fillStyle = k > dpt * 0.5 ? "#06281a" : "#0b3f2a"; x.fillText("LINEUP", cx + k * 0.55, by + k); }
      x.lineWidth = Math.max(3, fs * 0.04); x.strokeStyle = "#04140d"; x.strokeText("LINEUP", cx, by);
      var g = x.createLinearGradient(0, by - fs * 0.75, 0, by); g.addColorStop(0, "#ffffff"); g.addColorStop(0.5, "#e6fff0"); g.addColorStop(0.52, "#9ff5bf"); g.addColorStop(1, "#34d399"); x.fillStyle = g; x.fillText("LINEUP", cx, by);
      var sy = by + dpt + 8, sw = fs * 1.55, sx = w / 2 - sw / 2 - dpt * 0.3;
      x.save(); x.translate(w / 2, sy); x.transform(1, 0, -0.2, 1, 0, 0); x.translate(-w / 2, -sy);
      x.fillStyle = "#04140d"; x.fillRect(sx - 4, sy - 3, sw + 8, slab + 6); var sg = x.createLinearGradient(0, sy, 0, sy + slab); sg.addColorStop(0, "#9ff5bf"); sg.addColorStop(0.5, "#34d399"); sg.addColorStop(1, "#16603f"); x.fillStyle = sg; x.fillRect(sx, sy, sw, slab); x.fillStyle = "rgba(255,255,255,.4)"; x.fillRect(sx, sy, sw, 2);
      x.fillStyle = "#04140d"; x.font = "italic 900 " + slab * 0.92 + "px " + F; x.fillText("LAB", w / 2 - dpt * 0.3 + 3, sy + slab * 0.82); x.restore();
      x.fillStyle = "rgba(124,242,166,.85)"; var ry = sy + slab * 0.5; x.fillRect(12, ry - 1, sx - 30, 2); x.fillRect(sx + sw + 18 + 8, ry - 1, w - (sx + sw + 18 + 8) - 12, 2);
      return cl;
    }
    function draw(t, dn) {
      if (!G) return; var dx = Math.sin(t * 0.35) * 4, dy = Math.cos(t * 0.27) * 2.4, i, hz = G.hz; drift.dx = dx; drift.dy = dy;
      c.setTransform(D, 0, 0, D, 0, 0); c.globalAlpha = 1; c.globalCompositeOperation = "source-over";
      c.drawImage(far, -M + dx * 0.5, -M + dy * 0.3, far.width / D, far.height / D);
      c.drawImage(near, -M + dx * 1.4, hz - M + dy, near.width / D, near.height / D);
      c.globalCompositeOperation = "lighter";            // floodlight bloom and lens streaks breathe
      for (i = 0; i < lights.length; i++) { var L = lights[i], p = 0.8 + 0.2 * Math.sin(t * 1.3 + i * 2); glow(c, L[0] + dx * 0.5, L[1], 150 * p, "150,255,200", 0.28); c.fillStyle = "rgba(220,255,235," + 0.16 * p + ")"; c.fillRect(L[0] - W * 0.34 + dx * 0.5, L[1] - 1, W * 0.68, 2); }
      for (i = 0; i < flash.length; i++) { var q = flash[i], a = Math.sin(t * (1.3 + q[2] * 0.4) + q[2] * 9); if (a > 0.9) { var fa = (a - 0.9) * 10, fx = q[0] + dx * 0.5; glow(c, fx, q[1], 13 * q[3], "255,255,255", 0.95 * fa); c.fillStyle = "rgba(255,255,255," + 0.5 * fa + ")"; c.fillRect(fx - 9 * q[3], q[1] - 0.5, 18 * q[3], 1); c.fillRect(fx - 0.5, q[1] - 6 * q[3], 1, 12 * q[3]); } }
      c.globalCompositeOperation = "source-over";
      var bob = Math.sin(t * 1.5) * 6, bx = G.bx - dx * 0.7, by = G.by + bob - 8, sc = 1 - bob * 0.004;     // contact shadow on the turf tightens as the ball rises
      var shy = G.by + ballC.height / D * 0.34 + 14 + dy; c.save(); c.translate(bx, shy); c.scale(1, 0.16); glow(c, 0, 0, G.bw * 0.62 * (1 + bob * 0.006), "0,8,4", 0.62); c.restore();
      glow(c, bx, by, G.bw * 0.8, "52,211,153", 0.2);
      c.save(); c.translate(bx, by); c.rotate(-0.1 + Math.sin(t * 0.9) * 0.02); c.scale(sc, sc); c.drawImage(ballC, -ballC.width / D / 2, -ballC.height / D / 2, ballC.width / D, ballC.height / D); c.restore();
      var lx = (W - logoC.width / D) / 2 + dx * 0.25, ly = G.ly + dy * 0.4; c.drawImage(logoC, lx, ly, logoC.width / D, logoC.height / D);
      var ph = (t % 5.2) / 1.1;                          // a light sweep crosses the logo for ~1.1 s every ~5 s
      if (ph < 1 && !o.still) {
        var s = sweepC.getContext("2d"), sw = sweepC.width, sh = sweepC.height; s.setTransform(1, 0, 0, 1, 0, 0); s.globalCompositeOperation = "source-over"; s.clearRect(0, 0, sw, sh);
        var gx = -sw * 0.3 + ph * sw * 1.6, sg = s.createLinearGradient(gx, 0, gx + sw * 0.28, sh * 0.5); sg.addColorStop(0, "rgba(255,255,255,0)"); sg.addColorStop(0.5, "rgba(255,255,255,.85)"); sg.addColorStop(1, "rgba(255,255,255,0)");
        s.fillStyle = sg; s.fillRect(0, 0, sw, sh); s.globalCompositeOperation = "destination-in"; s.drawImage(logoC, 0, 0); c.drawImage(sweepC, lx, ly, sw / D, sh / D);
      }
      c.globalCompositeOperation = "lighter";
      for (i = 0; i < motes.length; i++) { var m = motes[i], my = ((m[1] - t * m[3]) % (H + 20) + H + 20) % (H + 20) - 10, mx = m[0] + Math.sin(t * 0.6 + m[4]) * 12 + dx; c.fillStyle = "rgba(190,255,215," + (0.12 + 0.22 * (0.5 + 0.5 * Math.sin(t * 2 + m[4]))) + ")"; c.beginPath(); c.arc(mx, my, m[2], 0, TAU); c.fill(); }
      c.globalCompositeOperation = "source-over";
      var v = c.createRadialGradient(W / 2, H * 0.5, Math.min(W, H) * 0.35, W / 2, H * 0.5, Math.max(W, H) * 0.85); v.addColorStop(0, "rgba(2,6,14,0)"); v.addColorStop(1, "rgba(2,6,14,.62)"); c.fillStyle = v; c.fillRect(0, 0, W, H);
      var bt = c.createLinearGradient(0, H - 150, 0, H); bt.addColorStop(0, "rgba(2,6,14,0)"); bt.addColorStop(1, "rgba(2,6,14,.7)"); c.fillStyle = bt; c.fillRect(0, H - 150, W, 150);
    }
    function loop(now) { raf = requestAnimationFrame(loop); draw((now - t0) / 1000); }
    return {
      parts: function () { return G && { far: far, near: near, ballC: ballC, logoC: logoC, G: G, D: D, W: W, H: H, M: M, lights: lights, flash: flash }; },
      drift: function () { return { dx: drift.dx, dy: drift.dy }; },
      layout: function () { build(); if (G && (o.still || !raf)) draw(1.1); return G; },
      start: function () { if (o.still) { draw(1.1); return; } if (!raf) raf = requestAnimationFrame(loop); },
      stop: function () { cancelAnimationFrame(raf); raf = 0; },
      remove: function () { cancelAnimationFrame(raf); raf = 0; cv.remove(); box.classList.remove("hd"); }
    };
  }
  window.DDTitleHD = { mount: mount };
})();
