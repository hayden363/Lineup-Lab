/* The Lineup Lab title screen and the kickoff into the Daily Drive (owner 2026-11-29).
   Title (football on a tee) -> PLAY -> the camera pulls back, the kicker runs in and kicks -> the ball smashes through the logo -> up past the
   moon -> the camera tips down and the title's pixels dissolve into the real field (play-field.js) -> the returner catches it and runs it
   back to the 5 -> everyone runs to the line -> play 1 from your own 5. One canvas over the page. Also keeps the page on today's game: DDTitle.watch(today).
   The kicker (static/img/dd-kicker.webp) is an EveryGen clip morphed between two drawn poses, cut out and snapped to this palette. */
(function () {
  "use strict";
  var TAU = Math.PI * 2, F = "'Barlow Condensed', Impact, sans-serif";
  var PAL = ["#020607", "#05100e", "#0a1c17", "#0e2d23", "#12422f", "#16603f", "#1c7d4d", "#25a161", "#34d399", "#7cf2a6", "#c9ffdd", "#ffffff",
    "#1c0a05", "#3a160a", "#5c2611", "#813a1a", "#a75428", "#c9773f", "#e6a468", "#f5c26b", "#ffe6a0", "#b8862f",
    "#10181d", "#25333a", "#45565f", "#75878f", "#a8b7bd", "#dde6e8", "#08101f", "#0f1d38", "#1a3157", "#2a4b7d", "#8a5a3a", "#c68a5c", "#0e5a5e", "#0b3f55", "#ffd60a", "#2f80ed", "#1f7b37"]
    .map(function (h) { return [1, 3, 5].map(function (i) { return parseInt(h.substr(i, 2), 16); }); });
  var LUT = new Int16Array(32768).fill(-1), BY = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
  function near(r, g, b) {
    var k = (r >> 3) << 10 | (g >> 3) << 5 | b >> 3, v = LUT[k]; if (v >= 0) return v;
    for (var i = 0, bd = 1e9; i < PAL.length; i++) { var p = PAL[i], d = (r - p[0]) * (r - p[0]) * 0.9 + (g - p[1]) * (g - p[1]) * 1.4 + (b - p[2]) * (b - p[2]) * 0.7; if (d < bd) { bd = d; v = i; } }
    return (LUT[k] = v);
  }
  function b8(v) { return v < 0 ? 0 : v > 255 ? 255 : v | 0; }
  function cl(v, a, b) { return v < a ? a : v > b ? b : v; }
  function lerp(a, b, t) { return a + (b - a) * t; }
  function eio(t) { t = cl(t, 0, 1); return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2; }
  function eo(t) { t = cl(t, 0, 1); return 1 - Math.pow(1 - t, 3); }
  function ss(t) { t = cl(t, 0, 1); return t * t * (3 - 2 * t); }
  function rnd(s) { return function () { s |= 0; s = s + 0x6D2B79F5 | 0; var t = Math.imul(s ^ s >>> 15, 1 | s); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; }
  function mk(w, h) { var c = document.createElement("canvas"); c.width = Math.max(1, Math.ceil(w)); c.height = Math.max(1, Math.ceil(h)); var x = c.getContext("2d", { willReadFrequently: true }); x.imageSmoothingEnabled = false; return x; }
  function quant(c, sp) {      // snap a layer to the palette with an ordered dither; alpha becomes on/off
    var W = c.canvas.width, H = c.canvas.height, im = c.getImageData(0, 0, W, H), d = im.data;
    for (var y = 0, i = 0; y < H; y++) for (var x = 0; x < W; x++, i += 4) {
      if (d[i + 3] < 118) { d[i + 3] = 0; continue; }
      var n = (BY[(y & 3) * 4 + (x & 3)] / 16 - 0.47) * sp, p = PAL[near(b8(d[i] + n), b8(d[i + 1] + n), b8(d[i + 2] + n))];
      d[i] = p[0]; d[i + 1] = p[1]; d[i + 2] = p[2]; d[i + 3] = 255;
    }
    c.putImageData(im, 0, 0); return c.canvas;
  }
  function hard(c) { var im = c.getImageData(0, 0, c.canvas.width, c.canvas.height), d = im.data; for (var i = 3; i < d.length; i += 4) d[i] = d[i] > 118 ? 255 : 0; c.putImageData(im, 0, 0); return c; }
  function tint(m, f) { var t = mk(m.canvas.width, m.canvas.height); t.drawImage(m.canvas, 0, 0); t.globalCompositeOperation = "source-in"; t.fillStyle = typeof f === "string" ? f : f(t); t.fillRect(0, 0, m.canvas.width, m.canvas.height); return t.canvas; }
  function P2(c, d, f, o) { var p = new Path2D(d); if (o) { c.strokeStyle = "#020607"; c.lineWidth = o; c.lineJoin = "round"; c.stroke(p); } c.fillStyle = f; c.fill(p); }
  function rr(c, x, y, w, h, f) { c.fillStyle = f; c.fillRect(x + 3, y, w - 6, h); c.fillRect(x + 1, y + 1, w - 2, h - 2); c.fillRect(x, y + 3, w, h - 6); }

  // ---------------------------------------------------------------- the football: a real 3D body, marched per pixel, so it can tumble end over end
  var PROF = [], DPR = []; (function () { for (var i = 0; i <= 64; i++) { var u = i / 64; PROF.push(Math.pow(Math.max(0, 1 - u * u), 0.72)); DPR.push(u > 0.97 ? 3 : 1.44 * u * Math.pow(Math.max(0.001, 1 - u * u), -0.28)); } })();
  var ballC = null;
  function ball(out, cx, cy, A, ax, ay, az, roll, sq) {
    var B = A * 0.576, R = Math.ceil(A * (sq || 1)) + 2, n = R * 2 + 1, x, y, i;
    if (!ballC || ballC.canvas.width < n) ballC = mk(n + 8, n + 8);
    var im = ballC.createImageData(n, n), d = im.data, sx = 1 / (sq ? 1 / sq : 1), steps = A < 14 ? 10 : 18;
    // lace direction: start facing the viewer, rolled around the long axis
    var lx = -az * ax, ly = -az * ay, lz = 1 - az * az, ll = Math.hypot(lx, ly, lz); if (ll < 0.05) { lx = 0; ly = -1 + ay * ay; lz = ay * az; ll = Math.hypot(lx, ly, lz) || 1; }
    lx /= ll; ly /= ll; lz /= ll; var mx = ay * lz - az * ly, my = az * lx - ax * lz, mz = ax * ly - ay * lx, cr = Math.cos(roll), sr = Math.sin(roll);
    var ex = lx * cr + mx * sr, ey = ly * cr + my * sr, ez = lz * cr + mz * sr, fx = mx * cr - lx * sr, fy = my * cr - ly * sr, fz = mz * cr - lz * sr;
    function ins(px, py, pz) { var u = px * ax + py * ay + pz * az, qu = Math.abs(u) / A; if (qu >= 1) return false; var rx = px - u * ax, ry = py - u * ay, rz = pz - u * az, w = PROF[qu * 64 | 0] * B; return rx * rx + ry * ry + rz * rz < w * w; }
    for (y = -R; y <= R; y++) for (x = -R; x <= R; x++) {
      if (x * x + y * y > (A + 1) * (A + 1) * 1.1) continue;
      var px = x * sx, py = y, z0 = A, zh = null, s = 2 * A / steps, k;
      for (k = 0; k <= steps; k++) { var z = A - k * s; if (ins(px, py, z)) { zh = z; z0 = z + s; break; } }
      if (zh === null) continue;
      for (k = 0; k < 5; k++) { var zm = (zh + z0) / 2; if (ins(px, py, zm)) zh = zm; else z0 = zm; }
      var u = px * ax + py * ay + zh * az, rx = px - u * ax, ry = py - u * ay, rz = zh - u * az, rl = Math.hypot(rx, ry, rz) || 1, q = Math.abs(u) / A, sl = DPR[q * 64 | 0] * 0.576 * (u < 0 ? -1 : 1);
      var nx = rx / rl + ax * sl, ny = ry / rl + ay * sl, nz = rz / rl + az * sl, nl = Math.hypot(nx, ny, nz); nx /= nl; ny /= nl; nz /= nl;
      var li = Math.max(0, -nx * 0.5 - ny * 0.6 + nz * 0.62), sp = Math.pow(Math.max(0, -nx * 0.42 - ny * 0.5 + nz * 0.75), 16), th = Math.atan2(rx * fx + ry * fy + rz * fz, rx * ex + ry * ey + rz * ez);
      var r = 128, g = 58, b = 26, kk = 0.36 + 0.95 * li; if (q > 0.6 && q < 0.72) { r = 236; g = 240; b = 238; }
      r = r * kk + sp * 120; g = g * kk + sp * 100; b = b * kk + sp * 80;
      if (A > 8 && q < 0.6 && Math.abs(((th + TAU * 2) % (Math.PI / 2))) < 1.4 / A) { r *= 0.55; g *= 0.55; b *= 0.55; }
      var uu = u / A, e = 0.72 + 0.35 * li; if (Math.abs(uu) < 0.36 && Math.abs(th) < 0.085) { r = g = b = 245 * e; }
      if (Math.abs(uu) < 0.35 && Math.abs(th) < 0.36) { var qq = (uu + 0.35) / 0.7 * 8, rq = Math.round(qq); if (Math.abs(qq - rq) < 0.21 && rq > 0 && rq < 8) { r = 240 * e; g = 244 * e; b = 240 * e; } }
      i = ((y + R) * n + x + R) * 4; var dn = (BY[(y + R & 3) * 4 + (x + R & 3)] / 16 - 0.47) * 16, p = PAL[near(b8(r + dn), b8(g + dn), b8(b + dn))]; d[i] = p[0]; d[i + 1] = p[1]; d[i + 2] = p[2]; d[i + 3] = 255;
    }
    var ol = A > 20 ? 2 : 1, hit = [];      // outline
    for (y = 0; y < n; y++) for (x = 0; x < n; x++) { i = (y * n + x) * 4; if (d[i + 3]) continue; var on = false; for (var a = -ol; a <= ol && !on; a++) for (var c = -ol; c <= ol; c++) { var X = x + c, Y = y + a; if (a * a + c * c <= ol * ol + 1 && X >= 0 && Y >= 0 && X < n && Y < n && d[(Y * n + X) * 4 + 3]) { on = true; break; } } if (on) hit.push(i); }
    hit.forEach(function (j) { d[j] = 2; d[j + 1] = 6; d[j + 2] = 7; d[j + 3] = 255; });
    ballC.clearRect(0, 0, ballC.canvas.width, ballC.canvas.height); ballC.putImageData(im, 0, 0);
    out.drawImage(ballC.canvas, 0, 0, n, n, Math.round(cx) - R, Math.round(cy) - R, n, n);
  }

  // ---------------------------------------------------------------- art layers (drawn once, palette-snapped)
  function buildSky(w, h) {      // tall: the bottom of the layer is the horizon
    var c = mk(w, h), g = c.createLinearGradient(0, 0, 0, h), r = rnd(5), i;
    g.addColorStop(0, "#04080f"); g.addColorStop(0.35, "#081326"); g.addColorStop(0.72, "#0d1c33"); g.addColorStop(0.9, "#0e2436"); g.addColorStop(1, "#1c4a55"); c.fillStyle = g; c.fillRect(0, 0, w, h);
    var mxx = w / 2, myy = h * 0.4, mr = Math.min(w, 260) * 0.27; g = c.createRadialGradient(mxx, myy, mr * 0.7, mxx, myy, mr * 2.6); g.addColorStop(0, "rgba(160,235,210,.42)"); g.addColorStop(1, "rgba(120,220,190,0)"); c.fillStyle = g; c.fillRect(0, 0, w, h);
    g = c.createRadialGradient(mxx - mr * 0.3, myy - mr * 0.35, mr * 0.1, mxx, myy, mr); g.addColorStop(0, "#ffffff"); g.addColorStop(0.7, "#dde6e8"); g.addColorStop(1, "#a8b7bd"); c.fillStyle = g; c.beginPath(); c.arc(mxx, myy, mr, 0, TAU); c.fill();
    [[0.3, -0.2, 0.16], [-0.35, 0.3, 0.2], [0.1, 0.45, 0.12], [-0.1, -0.5, 0.1], [0.5, 0.35, 0.1]].forEach(function (m) { c.fillStyle = "#a8b7bd"; c.beginPath(); c.arc(mxx + m[0] * mr, myy + m[1] * mr, m[2] * mr, 0, TAU); c.fill(); });
    var cv = quant(c, 16);
    for (i = 0; i < w * h / 520; i++) { var x = r() * w | 0, y = r() * h * 0.82 | 0; if (Math.hypot(x - mxx, y - myy) < mr + 4) continue; c.fillStyle = r() > 0.75 ? "#ffffff" : r() > 0.5 ? "#a8b7bd" : "#2a4b7d"; c.fillRect(x, y, 1, 1); if (r() > 0.94) { c.fillStyle = "#dde6e8"; c.fillRect(x - 1, y, 3, 1); c.fillRect(x, y - 1, 1, 3); } }
    return { c: cv, moon: myy };
  }
  function buildLights() {
    var c = mk(140, 170), g = c.createRadialGradient(70, 62, 1, 70, 62, 62); g.addColorStop(0, "rgba(220,255,240,.8)"); g.addColorStop(0.28, "rgba(150,240,200,.3)"); g.addColorStop(1, "rgba(120,240,190,0)");
    var glow = mk(140, 124), y, x; glow.fillStyle = g; glow.fillRect(0, 0, 140, 124);
    var im = glow.getImageData(0, 0, 140, 124), d = im.data;      // glow as dithered dots so it can sit over any sky
    for (y = 0; y < 124; y++) for (x = 0; x < 140; x++) { var i = (y * 140 + x) * 4, a = d[i + 3] / 255; var on = a * 1.15 > (BY[(y & 3) * 4 + (x & 3)] + 0.5) / 16; d[i] = a > 0.5 ? 201 : 69; d[i + 1] = a > 0.5 ? 255 : 110; d[i + 2] = a > 0.5 ? 221 : 110; d[i + 3] = on ? 255 : 0; }
    glow.putImageData(im, 0, 0); c.drawImage(glow.canvas, 0, 0); c.fillStyle = "#10181d"; c.fillRect(69, 62, 3, 108); c.fillRect(55, 53, 30, 18);
    for (var j = 0; j < 3; j++) for (var k = 0; k < 5; k++) { c.fillStyle = "#fff"; c.fillRect(57 + k * 5.6 | 0, 55 + j * 5.4 | 0, 4, 3); }
    return c.canvas;
  }
  function buildField(w, h) {
    var c = mk(w, h), vy = -30, y, k, s;
    for (y = 0; y < h; y++) { var dd = 2200 / (y - vy), st = Math.floor(dd * 0.62) & 1, f = 0.62 + 0.5 * y / h, a = st ? [22, 96, 58] : [30, 122, 74]; c.fillStyle = "rgb(" + a.map(function (v) { return v * f | 0; }) + ")"; c.fillRect(0, y, w, 1); }
    for (k = 1; k < 11; k++) { y = vy + (h - vy) / (1 + k * 0.36) - 2; if (y < 0) continue; c.globalAlpha = 0.85; c.fillStyle = "#dde6e8"; c.fillRect(0, y, w, Math.max(1, 3.4 / (1 + k * 0.4))); }
    c.globalAlpha = 0.85; [-0.2, 0.2].forEach(function (s) { for (y = 0; y < h; y++) { var ww = y - vy; if (((4840 / ww) | 0) % 2) continue; c.fillRect(Math.round(w / 2 + s * ww * 1.1), y, Math.max(1, ww / 60), 1); } });
    c.globalAlpha = 1; return quant(c, 14);
  }
  function buildLogo(lw, lh) {      // every letter is its own sprite so the ball can knock it loose
    var lines = lh >= 400 ? [["LINEUP", Math.min(172, lw - 24)], ["LAB", 92]] : [["LINEUP LAB", Math.min(lw - 20, 250)]], out = [], y = 0, m = mk(4, 4), f = "italic 900 $px " + F;
    lines.forEach(function (ln) {
      var z = 14; for (; z < 150; z++) { m.font = f.replace("$", z); if (m.measureText(ln[0]).width > ln[1]) break; } z--; m.font = f.replace("$", z);
      var tw = m.measureText(ln[0]).width, x0 = lw / 2 - tw / 2 - z * 0.02, cap = z * 0.7, top = y, i;
      for (i = 0; i < ln[0].length; i++) {
        var ch = ln[0][i]; if (ch === " ") continue;
        var cx = x0 + m.measureText(ln[0].slice(0, i)).width, w = Math.ceil(m.measureText(ch).width) + 26, hh = Math.ceil(z * 1.05) + 22, t = mk(w, hh), base = 6 + cap;
        t.font = f.replace("$", z); t.textBaseline = "alphabetic"; t.fillStyle = "#fff"; t.fillText(ch, 10 + (cx - Math.floor(cx)), base); hard(t);
        var L = mk(w, hh), blk = tint(t, "#020607"), e1 = tint(t, "#12422f"), e2 = tint(t, "#16603f"), dp = Math.max(4, Math.round(z / 11)), k;
        for (k = dp; k >= 0; k--) [[-2, 0], [2, 0], [0, -2], [0, 2], [-1, -1], [1, -1], [-1, 1], [1, 1], [-2, 1], [2, 1]].forEach(function (o) { L.drawImage(blk, o[0], o[1] + k); });
        for (k = dp - 1; k >= 1; k--) L.drawImage(k > dp / 2 ? e1 : e2, 0, k);
        L.drawImage(tint(t, function (q) { var g = q.createLinearGradient(0, base - cap, 0, base); g.addColorStop(0, "#fff"); g.addColorStop(0.46, "#fff"); g.addColorStop(0.47, "#7cf2a6"); g.addColorStop(0.72, "#7cf2a6"); g.addColorStop(0.73, "#34d399"); g.addColorStop(1, "#34d399"); return g; }), 0, 0);
        out.push({ c: L.canvas, x: Math.floor(cx) - 10, y: top - 6, w: w, h: hh, i: out.length, hit: -1, vx: 0, vy: 0, vr: 0, dx: 0, dy: 0, r: 0 });
      }
      y += cap + (lh >= 400 ? 10 : 6);
    });
    out.height = y; return out;
  }

  // ---------------------------------------------------------------- the kicker: [x, y, w, h in the sheet, left, top in the clip's frame]
  var KF = [[0,0,137,187,4,118],[138,0,126,194,14,120],[265,0,101,190,33,123],[367,0,79,187,46,126],[447,0,73,188,52,126],[521,0,89,190,37,124],[611,0,100,190,27,120],[712,0,116,184,19,118],[829,0,132,185,15,118],[0,195,127,190,19,118],[128,195,108,193,28,120],[237,195,105,191,42,123],[343,195,123,188,36,125],[467,195,142,188,23,125],[610,195,146,192,18,121],[757,195,142,192,19,118],[0,389,141,182,20,116],[142,389,145,185,25,124],[288,389,150,183,20,126],[439,389,152,182,16,127],[592,389,151,181,15,128],[744,389,148,180,16,129],[0,575,145,172,18,129],[146,575,144,169,20,129],[291,575,144,172,21,129],[436,575,141,175,24,130],[578,575,139,175,26,131],[718,575,135,175,29,131],[854,575,130,174,31,131],[0,751,132,176,31,129],[133,751,139,182,30,126],[273,751,158,184,28,124],[432,751,170,183,27,122],[603,751,183,186,25,119],[787,751,188,187,25,118],[0,939,190,189,26,116],[191,939,184,190,28,115],[376,939,178,191,30,114],[555,939,174,192,30,113],[730,939,169,193,29,112],[0,1133,166,194,27,111],[167,1133,162,195,26,110],[330,1133,162,200,24,105],[493,1133,159,205,24,100],[653,1133,158,211,22,94],[812,1133,158,213,20,92],[0,1347,160,212,19,93],[161,1347,163,209,19,96]];
  var RUN_N = 17, HIT = 31, FOOT = [176, 284];              // frames 0-16 run, 17-31 plant and swing, 31 meets the ball at FOOT, the rest follow through
  function kickFrame(p) {                                  // seconds since PLAY -> sprite index
    if (p < T_RUN0) return -1;
    var t = p - T_RUN0, run = RUN_N / 30;
    if (t < run) return Math.min(RUN_N - 1, t * 30 | 0);
    t -= run; var sw = (HIT - RUN_N) / 29;
    if (t < sw) return RUN_N + Math.min(HIT - RUN_N - 1, t * 29 | 0);
    t -= sw + T_FZ; if (t < 0) return HIT;
    return Math.min(KF.length - 1, HIT + (t * 26 | 0));
  }
  var T_RUN0 = 0.2, T_FZ = 0.09, T_C = T_RUN0 + RUN_N / 30 + (HIT - RUN_N) / 29, T_UP = 1.2, T_DN = 1.25, T_CATCH = 2.6, T_RUN = 1.3, T_HIT = 0.5, T_SET = 0.9;   // seconds; T_UP on are after the kick
  var FAR = 21, HERO = 66;                                 // ball half-length: on the tee after the pull-back, on the title
  var HOW = { q: "Name a player drafted No. 1 overall in the NFL Draft since 2000", easy: "Joe Burrow", rare: "Eric Fisher",
    tiers: [["Checkdown", 10, "#75808f"], ["Quick Slant", 15, "#2f8fc4"], ["Chain Mover", 30, "#c9303a"], ["Chunk Play", 60, "#8a3fd0"], ["Bomb", 85, "#b8a90f"], ["Highlight Reel TD", 100, "#c47a08"]] };
  var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  function dayNumber(iso) { return Math.round((Date.parse(iso + "T00:00:00Z") - Date.parse("2026-11-16T00:00:00Z")) / 864e5) + 1; }   // Nov 16, 2026 was drive #1
  function dayLabel(iso) { var p = iso.split("-"); return "Drive #" + dayNumber(iso) + " · " + MONTHS[+p[1] - 1] + " " + (+p[2]); }
  var CSS = ".dt{position:fixed;inset:0;z-index:60;overflow:hidden;background:#0b1830;touch-action:manipulation;-webkit-tap-highlight-color:transparent;user-select:none;-webkit-user-select:none;transition:opacity .35s}" +
    ".dt.off{opacity:0;pointer-events:none}.dt canvas{position:absolute;inset:0;width:100%;height:100%;image-rendering:pixelated;display:block;transition:opacity .45s}.dt.tip{background:none}.dt.fin canvas{opacity:0}" +
    ".dt-play{position:absolute;background:none;border:0;padding:0;margin:0;cursor:pointer;color:transparent;font-size:1px}.dt-play:focus-visible{outline:3px solid #fff;outline-offset:6px;border-radius:14px}" +
    ".dt-day{position:absolute;left:0;right:0;top:calc(env(safe-area-inset-top,0px) + 14px);text-align:center;font:700 17px/1 " + F + ";letter-spacing:.06em;color:#c9ffdd;text-shadow:0 1px 0 #020607,0 0 8px #020607;pointer-events:none;transition:opacity .2s}" +
    ".dt-links{position:absolute;left:0;right:0;bottom:calc(env(safe-area-inset-bottom,0px) + 16px);display:flex;gap:10px;justify-content:center;transition:opacity .2s}" +
    ".dt-links button{font:700 18px/1 " + F + ";color:#fff;background:rgba(2,6,7,.66);border:0;border-radius:99px;padding:13px 18px;min-height:44px;cursor:pointer}.dt-links button:focus-visible{outline:2px solid #fff}" +
    ".dt-tag{position:absolute;left:16px;right:16px;text-align:center;pointer-events:none;color:#fff;text-shadow:0 2px 0 #020607,0 0 10px #020607,0 0 18px #020607;transition:opacity .2s}.dt-tag b{display:block;font:800 22px/1.15 " + F + ";letter-spacing:.05em;color:#7cf2a6}.dt-tag span{display:block;font:700 20px/1.2 " + F + ";margin-top:2px}" +
    ".dt-how{position:absolute;inset:0;z-index:2;display:grid;place-items:center;overflow-y:auto;padding:calc(env(safe-area-inset-top,0px) + 14px) 14px calc(env(safe-area-inset-bottom,0px) + 14px);background:rgba(2,6,12,.82)}" +
    ".dt-how>div{width:min(430px,100%);border:3px solid #34d399;border-radius:14px;background:#08151a;box-shadow:0 0 0 4px #020607,0 24px 60px #000;padding:18px 18px 16px;color:#e8f6ee;font:600 18px/1.3 " + F + "}" +
    ".dt-how h2{margin:0 0 10px;font:italic 900 34px/1 " + F + ";color:#fff}.dt-how ol{list-style:none;margin:0;padding:0;display:grid;gap:12px}.dt-how li{display:grid;grid-template-columns:34px 1fr;gap:10px;align-items:start;min-width:0}.dt-how li>i{font:italic 900 26px/34px " + F + ";text-align:center;border-radius:8px;background:#34d399;color:#04140d}.dt-how li b{display:block;font-weight:800;font-size:21px;color:#fff}" +
    ".dt-q{margin-top:6px;border-left:4px solid #34d399;border-radius:6px;background:#0e2d23;padding:8px 10px;font-weight:700;color:#fff}.dt-lad{display:grid;gap:4px;margin-top:8px}.dt-lad div{display:grid;grid-template-columns:1fr auto;gap:8px;align-items:center;padding:4px 10px;border-radius:6px;background:linear-gradient(90deg,var(--c) var(--w),#10181d var(--w));color:#fff;font-weight:700;text-shadow:0 1px 2px #000,0 0 5px #000}.dt-how p{margin:12px 0 0;color:#a8c9b8}" +
    ".dt-how .go{display:block;width:100%;margin-top:14px;min-height:52px;border:0;border-radius:10px;background:#7cf2a6;color:#04140d;font:800 26px/1 " + F + ";cursor:pointer;box-shadow:0 5px 0 #12422f}.dt-how .go:active{transform:translateY(4px);box-shadow:0 1px 0 #12422f}.dt-how .alt{display:block;width:100%;margin-top:8px;min-height:44px;border:0;background:none;color:#7cf2a6;font:700 18px/1 " + F + ";cursor:pointer;text-decoration:underline;text-underline-offset:3px}.dt-how button:focus-visible{outline:3px solid #fff;outline-offset:2px}" +
    "@media(max-height:760px){.dt-how>div{padding:12px 14px;font-size:16px;line-height:1.22}.dt-how h2{font-size:27px;margin-bottom:6px}.dt-how ol{gap:7px}.dt-how li b{font-size:18px}.dt-lad{grid-template-columns:1fr 1fr}.dt-lad div{font-size:14px;padding:3px 7px}.dt-how p{margin-top:8px;font-size:15px}.dt-how .go{margin-top:10px;min-height:46px}.dt-how .alt{margin-top:4px}}" +
    ".dt.go .dt-tag,.dt.wait .dt-tag{opacity:0}" +
    ".dt.go .dt-links,.dt.go .dt-day,.dt.wait .dt-day,.dt.wait .dt-links,.dt.wait .dt-play{opacity:0;pointer-events:none}html.dt-on .ll-nav{transform:translate(-50%,-100px)}html.dt-on .ll-nav,html.dt-nav .ll-nav{transition:transform .5s cubic-bezier(.2,.9,.25,1)}" +
    ".dd[data-mode=kick] .dd-hud,.dd[data-mode=kick] .dd-prompt,.dd[data-mode=kick] .dd-scroll{display:none}" +
    ".dt-next{display:flex;align-items:center;justify-content:center;gap:8px;margin:0 0 10px;padding:11px 14px;border-radius:12px;border:1px solid rgba(124,242,166,.3);background:rgba(6,16,12,.9);color:#d9f7e5;font:700 16px/1.2 " + F + ";letter-spacing:.02em}.dt-next b{font-variant-numeric:tabular-nums;color:#7cf2a6}.dt-next button{font:800 16px/1 " + F + ";color:#04140d;background:#7cf2a6;border:0;border-radius:99px;padding:11px 16px;min-height:40px;cursor:pointer}";
  function css() { if (document.getElementById("dt-css")) return; var st = document.createElement("style"); st.id = "dt-css"; st.textContent = CSS; document.head.appendChild(st); }

  function show(o) {
    css();
    var root = document.getElementById("app"), box = document.createElement("div"), cv = document.createElement("canvas"), btn = document.createElement("button"), links = document.createElement("div"), tag = document.createElement("div");
    box.className = "dt wait"; cv.setAttribute("aria-hidden", "true"); btn.className = "dt-play"; btn.type = "button"; btn.textContent = "Play"; btn.setAttribute("aria-label", "Play today's drive"); links.className = "dt-links"; tag.className = "dt-day"; tag.textContent = o.date ? dayLabel(o.date) : "";
    function link(text, go) { var b = document.createElement("button"); b.type = "button"; b.textContent = text; b.onclick = go; links.appendChild(b); }
    var login = document.documentElement.classList.contains("in-app") ? null : function () { return document.querySelector('.ll-auth a[href*="login"]'); };
    if (login) { link("Sign in", function () { var a = login(); location.href = a ? a.href : "/?auth=login"; }); var si = links.firstChild; si.hidden = !login(); var tries = 0, lk = setInterval(function () { si.hidden = !login(); if (++tries > 20 || !si.hidden || done) clearInterval(lk); }, 250); }
    link("How to play", function () { how(false); });
    var say = document.createElement("div"); say.className = "dt-tag"; say.innerHTML = "<b>DAILY NFL TRIVIA</b><span>The rarer your answer, the bigger the play.</span>";
    box.appendChild(cv); box.appendChild(say); box.appendChild(tag); box.appendChild(btn); box.appendChild(links); document.body.appendChild(box); document.documentElement.classList.add("dt-on"); if (root) root.inert = true;
    var c = cv.getContext("2d"), lw = 196, lh = 426, sc = 2, art = null, raf = 0, t0 = performance.now(), press = null, down = false, done = false, parts = [], caught = false, set = false, shk = 0, last = 0, playW = 148, crowd = [], lastT = 0, K = null, catchPt = null, gy0 = 0, gx0 = 0, gw = 0, gh = 0, mos = null, hitDone = false;
    var hd = window.DDTitleHD && !/[?&]old=1(&|$)/.test(window.location.search) ? window.DDTitleHD.mount(box, { still: o.reduced }) : null;   // the high-res title art (play-title-hd.js); ?old=1 keeps the pixel one
    var hk = hd && window.DDKickHD ? window.DDKickHD.mount(box, hd, { get sc() { return sc; }, T: { t0: T_RUN0, run: T_RUN0 + RUN_N / 30, c: T_C }, tee: function (p) { return teeBall(p == null ? 9 : p); }, ballAt: function (u) { return ballAt(u); }, tumble: tumble }) : null;   // the high-res kickoff (play-kick-hd.js)
    var kicker = new Image(); kicker.src = o.sprite || "/img/dd-kicker.webp";

    function layout() {
      var vw = box.clientWidth, vh = box.clientHeight; if (!vw || !vh) return;
      if (vh / vw >= 1.7) { lw = 196; lh = Math.round(196 * vh / vw); } else { lh = 350; lw = Math.round(350 * vw / vh); }
      sc = vw / lw; cv.width = lw; cv.height = lh; c.imageSmoothingEnabled = false;
      var probe = document.createElement("div"); probe.style.cssText = "position:absolute;visibility:hidden;height:env(safe-area-inset-top,0px)"; box.appendChild(probe); var safe = probe.offsetHeight / sc; probe.remove();
      art = { sky: buildSky(lw, Math.round(lh * 2.3)), light: buildLights(), field: buildField(lw, 172), logo: buildLogo(lw, lh), cx: lw / 2, hz: lh - 164, by: lh - 168, tee: lh - 92, py: lh - 92, ly: (lh >= 400 ? 34 : 28) + safe, kx: lw / 2 + 26, ky: lh - 84 };
      var r = rnd(77), n = Math.round(1500 * lw / 196), i; crowd = []; for (i = 0; i < n; i++) crowd.push([r() * lw | 0, r(), r() * 6 | 0, r() * 100]);
      say.style.top = (art.ly + art.logo.height + (lh >= 400 ? 10 : 8)) * sc + "px";
      if (hd) { var g = hd.layout(); if (g) { if (hk) hk.layout(); say.style.top = g.tagY + "px"; btn.style.cssText = "left:" + g.btn.x + "px;top:" + g.btn.y + "px;width:" + g.btn.w + "px;height:" + g.btn.h + "px"; hd.start(); return; } }
      btn.style.cssText = "left:" + (art.cx - playW / 2) * sc + "px;top:" + art.py * sc + "px;width:" + playW * sc + "px;height:" + 48 * sc + "px";
    }
    function stands(dy, hype, t) {
      var top = art.hz - 46, bot = art.hz + dy, w = lw, cols = ["#25a161", "#34d399", "#dde6e8", "#45565f", "#16603f", "#c68a5c"], i, e, y, q; top += dy; if (top - 20 > lh) return;
      c.fillStyle = "#05100e"; for (i = 0; i < w; i += 2) { e = Math.pow((i - w / 2) / (w / 2), 2); c.fillRect(i, top + 1 - 17 * e | 0, 2, bot - top + 20); }
      for (i = 0; i < crowd.length; i++) { q = crowd[i]; e = Math.pow((q[0] - w / 2) / (w / 2), 2); y = top + 4 - 18 * e; y = y + q[1] * (bot - y) | 0; c.fillStyle = cols[q[2]]; c.globalAlpha = 0.4 + 0.5 * q[1]; c.fillRect(q[0], y - (Math.sin(t * (5 + hype * 9) + q[3]) > 0.86 - hype * 0.9 ? 1 + (hype > 0.3 ? 1 : 0) : 0), 2, 2); if (Math.sin(t * 1.7 + q[3] * 9) > 0.9985 - hype * 0.03) { c.globalAlpha = 1; c.fillStyle = "#fff"; c.fillRect(q[0] - 1, y - 1, 3, 3); } }
      c.globalAlpha = 1; c.fillStyle = "#0e2d23"; c.fillRect(0, bot - 5, w, 5); c.fillStyle = "#34d399"; c.fillRect(0, bot - 5, w, 1);
    }
    function posts(dy) {
      var cx = art.cx, by = art.hz + dy, w = 122, h = 104, ch = 22; c.fillStyle = "#b8862f"; c.fillRect(cx - 1, by - ch, 5, ch); c.fillStyle = "#ffe6a0"; c.fillRect(cx - w / 2, by - ch - 3, w, 4); c.fillRect(cx - w / 2, by - ch - h, 4, h); c.fillRect(cx + w / 2 - 3, by - ch - h, 4, h); c.fillStyle = "#b8862f"; c.fillRect(cx - w / 2 + 3, by - ch - h, 1, h); c.fillRect(cx + w / 2, by - ch - h, 1, h);
    }
    function playBtn(t, dy) {
      var b = down || press != null ? 4 : 0, x = art.cx - playW / 2 | 0, y0 = art.py + dy | 0, y = y0 + b, w = playW, h = 42, i; if (y0 > lh + 10) return;
      rr(c, x - 3, y0 - 3, w + 6, h + 13, "#020607"); if (!b) rr(c, x, y0 + 6, w, h, "#12422f"); rr(c, x, y, w, h, "#34d399"); rr(c, x + 2, y + 2, w - 4, h - 5, Math.sin(t * 4) > 0.4 && !b ? "#8ff7b3" : "#7cf2a6"); c.fillStyle = "#c9ffdd"; c.fillRect(x + 5, y + 3, w - 10, 2);
      c.fillStyle = "#05100e"; for (i = 0; i < 20; i++) c.fillRect(x + 32, y + 10 + i, 1 + (i < 10 ? i : 19 - i) * 1.7, 1);
      c.drawImage(art.lab || (art.lab = label("PLAY", 38, "#05100e")), x + 46, y + 1);
    }
    function label(s, z, col) { var m = mk(110, z * 1.2); m.font = "800 " + z + "px " + F; m.textBaseline = "alphabetic"; m.fillStyle = "#fff"; m.fillText(s, 12, z * 0.9); hard(m); return tint(m, col); }
    function spark(x, y, n, sp, cols, g, life) { for (var i = 0; i < n; i++) { var a = Math.random() * TAU, v = sp * (0.3 + Math.random()); parts.push({ x: x, y: y, vx: Math.cos(a) * v, vy: Math.sin(a) * v - sp * 0.5, g: g, l: life * (0.5 + Math.random() * 0.6), c: cols[Math.random() * cols.length | 0], s: 1 + Math.random() * 3 | 0 }); } }
    function ballAxis(an) { return [Math.sin(0.12) * Math.cos(an), Math.cos(an), Math.sin(an)]; }
    // the pull-back: the hero ball and tee settle to where the kicker can reach them
    function pull(p) { return p < 0 ? 0 : eio(p / 0.62); }
    function teeBall(p, t) { var u = pull(p), w = p > 0 ? 0 : 0; return { x: lerp(art.cx, art.kx, u) + w, y: lerp(art.by, art.ky - FAR + 2, u), A: lerp(HERO, FAR, u), k: lerp(1, FAR / HERO, u), ty: lerp(art.tee, art.ky + 14, u) }; }
    function cam(tau) { return tau < T_DN ? eio((tau - 0.12) / (T_UP - 0.12)) : 1; }
    function tip(tau) { return eio((tau - T_DN) / (T_CATCH - 0.4 - T_DN)); }
    function ballAt(tau) {
      var b0 = teeBall(9), top = lh * 0.42, x, y, s;
      if (tau < T_DN) { var u = cl(tau / 1.3, 0, 1), over = Math.pow(Math.sin(Math.min(1, u * 1.15) * Math.PI), 1.3) * lh * 0.3; x = lerp(b0.x, art.cx, eo(u * 1.6)); y = lerp(b0.y, top, eo(u * 1.25)) - over; s = lerp(FAR, 34, ss(u * 2.2)); }
      else { var v = cl((tau - T_DN) / (T_CATCH - T_DN), 0, 1), w = v * v * (2.2 - 1.2 * v); x = lerp(art.cx, catchPt.x, w); y = (1 - w) * (1 - w) * top + 2 * (1 - w) * w * (lh * 0.1) + w * w * catchPt.y; s = lerp(34, catchPt.s, ss(v)); }
      return { x: x, y: y, A: s };
    }
    function tumble(tau) { var slow = ss((tau - 0.9) / 0.3) * (1 - ss((tau - 1.45) / 0.35)); return tau * 11 - slow * Math.max(0, Math.min(tau, 1.6) - 0.95) * 6.5; }

    // ------------------------------------------------ the real field, set up as a kickoff return
    // [x, yards] where everyone is when the ball is kicked, when it comes down, and when the returner is brought down at the 5
    var LOS = 5, PATHS = {
      ol1: [[-11, 14], [-8.5, 5], [-9, 8]], ol2: [[-5.5, 12], [-4.2, 4], [-4.8, 7.4]], c: [[0, 15], [0, 5], [-0.6, 8.6]], ol4: [[5.5, 12], [4.2, 4], [7, 7.6]], ol5: [[11, 14], [8.5, 5], [11, 8.4]],
      te: [[15, 19], [12, 7], [14, 9.4]], wrL: [[-17, 20], [-15.5, 8], [-14.4, 9.4]], wrR: [[18, 21], [15.5, 8], [17, 10]], qb: [[-6.5, -1], [-5, -2.5], [-4.4, 1.6]], rb: [[0, -6.2], [0, -6.2], [2, 5]],
      dl1: [[-12, 46], [-8.6, 14], [-9.4, 9.5]], dl2: [[-5, 48], [-3.6, 13], [-4.4, 8.9]], dl3: [[3, 47], [1.6, 13.6], [0.2, 10]], dl4: [[10, 49], [7, 14], [7.6, 9.1]], lbL: [[-17, 45], [-10, 13], [-3.2, 0.4]], lbR: [[16, 46], [11, 14], [3.3, 5.9]],
      cbL: [[-22, 48], [-17, 16], [-15, 10.9]], cbR: [[22, 47], [16, 16], [14.8, 10.9]], sL: [[-8, 58], [-7, 25], [-6, 13]], sR: [[9, 59], [6, 24], [0.6, 5.7]] };
    var RUNX = [[0, 0], [0.3, -2.8], [0.5, -2.2], [0.78, 4], [1, 2]], BLOCK = { ol1: 1, ol2: 1, c: 1, ol4: 1, ol5: 1, te: 1, wrL: 1, wrR: 1 };
    var now2 = 0, tackled = false;
    function along(k, u) { for (var i = 1; i < k.length; i++) if (u <= k[i][0]) return lerp(k[i - 1][1], k[i][1], ss((u - k[i - 1][0]) / (k[i][0] - k[i - 1][0]))); return k[k.length - 1][1]; }
    function setupField() {
      o.field.setScene(LOS, LOS + 10, { number: 1 }); o.field.setView(0.575, true); o.field.setAmbient(true);
      K = o.field.kick && o.field.kick(); if (!K) return;
      now2 = 0; K.S.cam = 0; K.S.losLine = K.S.fd = -80; K.setR({ fn: pose }); pose(0); K.need();
    }
    // the whole return, posed by the clock: the kick team runs down, the wedge sets, #28 catches it, cuts past a diving tackler, goes down at the 5
    function pose() {
      var tau = now2, S = K.S, g = S.ballG, i, e, q, u1 = ss((tau - 1.3) / (T_CATCH + 0.05 - 1.3)), u2 = cl((tau - T_CATCH - 0.12) / T_RUN, 0, 1), hit = cl((tau - T_CATCH - 0.12 - T_RUN) / T_HIT, 0, 1), h3 = eo(hit * 1.5), air = tau < T_CATCH;
      for (i = 0; i < K.E.length; i++) {
        e = K.E[i]; q = PATHS[e.k]; e.z = 0; e.rot = 0; e.sxs = e.sys = 1; e.arms = "idle"; e.aq = e.cq = e.ov = e.cr = 0; e.amp = 1; e.tapL = e.tapR = 0;
        if (e.k === "rb") continue;
        var v = e.team === "o" ? ss(u2 * 1.15) : ss(u2); if (e.k === "lbL") v = ss(u2 / 0.5);
        e.wx = lerp(lerp(q[0][0], q[1][0], u1), q[2][0], v); e.wy = lerp(lerp(q[0][1], q[1][1], u1), q[2][1], v);
        e.run = (u1 > 0.02 && u1 < 0.97) || (u2 > 0.01 && v < 0.97);
        if (BLOCK[e.k] && u2 > 0.2) { e.arms = "block"; e.aq = ss((u2 - 0.2) / 0.2); e.ov = 2; if (hit > 0) e.run = false; else e.amp = 0.5; }
        if (/^(dl|cb)/.test(e.k) && u2 > 0.35) { e.arms = "block"; e.aq = ss((u2 - 0.35) / 0.2); e.ov = 1; if (hit > 0) e.run = false; else e.amp = 0.5; }
        if (e.k === "lbL" && u2 > 0.36) { var dv = cl((u2 - 0.36) / 0.2, 0, 1); e.rot = 1.35 * eo(dv); e.z = 3 * Math.sin(dv * Math.PI); e.run = false; e.arms = "up"; e.aq = 1; e.ov = 1; }      // dives and misses
        if (e.k === "lbR" || e.k === "sR") { if (u2 > 0.7) { e.arms = "wrap"; e.aq = ss((u2 - 0.7) / 0.2); e.ov = 1; } if (hit > 0) { e.rot = (e.k === "lbR" ? -1 : 1) * 0.95 * h3; e.run = false; e.aq = 1; e.z = 2 * Math.sin(h3 * Math.PI); } }
      }
      var rb = K.EK.rb; rb.wx = along(RUNX, u2); rb.wy = lerp(-6.2, LOS, u2 < 1 ? u2 * (0.75 + 0.25 * u2) : 1); rb.run = u2 > 0 && u2 < 1; rb.ov = 2;
      if (air) { if (tau > T_CATCH - 0.45) { rb.arms = "up"; rb.aq = ss((tau - T_CATCH + 0.45) / 0.25); } rb.z = 2.4 * Math.sin(cl((tau - T_CATCH + 0.1) / 0.1, 0, 1) * Math.PI / 2); g.held = null; g.sc = 0; g.x = 0; g.y = -6.2; g.h = Math.max(8, (T_CATCH - tau) * 130); }
      else {
        rb.z = 2.4 * Math.max(0, 1 - (tau - T_CATCH) / 0.14); rb.arms = "hold"; g.held = "rb"; g.sc = 1 + 0.5 * Math.max(0, 1 - (tau - T_CATCH) / 0.3); g.x = rb.wx + 0.3; g.y = rb.wy + 0.1; g.h = 12; g.pinS = g.pinE = 0;
        if (hit > 0) { rb.rot = 1.25 * h3; rb.sys = 1 - 0.2 * h3; rb.arms = "wrap"; rb.aq = 1; rb.z = 3 * Math.sin(h3 * Math.PI); }
      }
      S.zoom = 1 + 0.34 * ss((tau - T_CATCH + 0.05) / 0.35) * (1 - ss((hit - 0.45) / 0.55)); S.cam = lerp(0, LOS, ss(u2)); S.los = LOS;
      if (hit > 0 && !tackled) { tackled = true; K.dust(rb.wx, rb.wy, 12); K.ring(rb.wx, rb.wy, "#7cf2a6", 0.8); K.shake(4, 0.35); haptic("light"); }
      if (u2 > 0.02 && u2 < 0.95 && Math.random() < 0.18) K.dust(rb.wx, rb.wy - 0.4, 2);
    }
    function toFormation() {
      var S = K.S, g = S.ballG, p = { x: g.x, y: g.y }; S.zoom = 1; S.losLine = LOS; S.fd = LOS + 10; S.fdPulse = S.time;
      K.setR({ t: 0, dur: T_SET, from: K.E.map(function (e) { return { x: e.wx, y: e.wy, z: e.z, rot: e.rot, sxs: e.sxs, sys: e.sys }; }), bx: p.x, by: p.y, bh: 4 });
    }
    function catchPoint() {      // where the returner's hands are, in title pixels
      var r = o.stage.getBoundingClientRect(), sh = parseFloat(o.stage.dataset.dtY || 0) || 0; gy0 = (r.top - sh) / sc; gx0 = r.left / sc; gw = r.width / sc; gh = r.height / sc;
      if (!K) return { x: art.cx, y: lh * 0.66, s: 3 };
      K.pj(0, -6.2); var k = K.ksz(K.PR.s); return { x: (r.left + K.PR.x) / sc, y: (r.top - sh + K.PR.y - 30 * k) / sc, s: 8 * k / sc };
    }
    function driveField(tau) {
      if (!K) return; now2 = tau; K.need();
      if (tau >= T_CATCH + 0.12 + T_RUN + T_HIT && !set) { set = true; toFormation(); }
    }
    // three steps with a real question (the bank's own tiers): shown once before a first kickoff, and from the How to play button
    function seen(set) { try { if (set) localStorage.setItem("dt.how", "1"); return localStorage.getItem("dt.how") === "1"; } catch (e) { return true; } }
    function how(first) {
      if (box.querySelector(".dt-how")) return;
      var w = document.createElement("div"), T = HOW.tiers.map(function (t) { return '<div style="--c:' + t[2] + ";--w:" + t[1] + '%"><span>' + t[0] + "</span><span>+" + t[1] + " yds</span></div>"; }).join("");
      w.className = "dt-how"; w.setAttribute("role", "dialog"); w.setAttribute("aria-modal", "true"); w.setAttribute("aria-label", "How to play");
      w.innerHTML = '<div><h2>HOW TO PLAY</h2><ol><li><i>1</i><div><b>Read the play</b><div class="dt-q">' + HOW.q + '</div></div></li><li><i>2</i><div><b>Name one answer</b>You get 25 seconds. Last names work.</div></li><li><i>3</i><div><b>Rarer answers gain more</b>' + HOW.easy + " is the easy answer, +10. " + HOW.rare + ' is the rare one, +100.<div class="dt-lad">' + T + "</div></div></li></ol><p>7 plays a day, 700 yards max. A wrong answer or no answer is a sack, 0 yards. Everyone gets the same drive, and a new one comes at midnight Eastern.</p></div>";
      var card = w.firstChild, go = document.createElement("button"), alt = document.createElement("button");
      go.type = alt.type = "button"; go.className = "go"; alt.className = "alt"; go.textContent = first ? "Kick off" : "Got it"; alt.textContent = "Practice and leaderboard";
      function shut() { document.removeEventListener("keydown", key); w.remove(); seen(true); }
      function key(e) { if (e.key === "Escape") { shut(); btn.focus(); } }
      go.onclick = function () { shut(); if (first) begin(); else btn.focus(); }; alt.onclick = function () { shut(); close(); };
      card.appendChild(go); if (!first) card.appendChild(alt); box.appendChild(w); document.addEventListener("keydown", key); go.focus({ preventScroll: true });
    }
    function tap() { if (press == null && !done && art && !seen()) how(true); else begin(); }
    function begin() {
      if (press != null || done || !art) return; press = performance.now(); box.classList.add("go"); btn.style.pointerEvents = "none"; if (hd) setTimeout(hd.stop, 450);
      if (o.onStart) o.onStart();
      setupField();
      if (o.reduced) { finish(); return; }
      catchPt = catchPoint(); stageY(box.clientHeight + 40);
      setTimeout(function () { box.addEventListener("pointerdown", skip); document.addEventListener("keydown", skip); }, 350);
    }
    function skip() { if (!done) finish(); }
    function stageY(px) { o.stage.style.translate = px ? "0 " + px.toFixed(1) + "px" : ""; o.stage.dataset.dtY = px || 0; }
    function off() { done = true; if (hd) hd.remove(); if (root) root.inert = false; cancelAnimationFrame(raf); window.removeEventListener("resize", layout); document.removeEventListener("keydown", skip); document.documentElement.classList.remove("dt-on"); document.documentElement.classList.add("dt-nav"); }
    function finish() {
      if (done) return; off(); stageY(0); if (K) { K.S.ballG.sc = 1; K.S.ballG.held = null; K.S.zoom = 1; K.setR(null); o.field.setScene(LOS, LOS + 10, { number: 1 }); }
      box.classList.add("off"); setTimeout(function () { box.remove(); }, 400); o.onPlay();
    }
    function close() { off(); box.remove(); if (root) { var b = root.querySelector(".dd-btn"); if (b) try { b.focus(); } catch (e) { /* ignore */ } } }

    // the title's pixels -> the game's: the real field is redrawn at the title's pixel size and palette, then dissolves away dot by dot
    function mosaic(gt, rev) {
      if (rev >= 1) return;
      var src = o.stage.querySelector("canvas"); if (!src || !src.width || !gw) return;
      var h = Math.min(lh, Math.ceil(gh)), top = Math.round(gt), vis = Math.min(h, lh - top); if (vis < 2) return;
      if (!mos || mos.canvas.width !== lw || mos.canvas.height !== h) { mos = mk(lw, h); mos.imageSmoothingEnabled = true; }
      mos.clearRect(0, 0, lw, h); mos.drawImage(src, 0, 0, src.width, src.height * vis / gh, gx0, 0, gw, vis);
      var im = mos.getImageData(0, 0, lw, vis), d = im.data, x, y, i, bx;
      for (y = 0, i = 0; y < vis; y++) for (x = 0; x < lw; x++, i += 4) {
        if (d[i + 3] < 40) { d[i + 3] = 0; continue; }
        bx = BY[(y >> 1 & 3) * 4 + (x >> 1 & 3)] / 16 + BY[(y & 3) * 4 + (x & 3)] / 256;
        if (bx < rev) { d[i + 3] = 0; continue; }
        var n = (BY[(y & 3) * 4 + (x & 3)] / 16 - 0.47) * 14, p = PAL[near(b8(d[i] + n), b8(d[i + 1] + n), b8(d[i + 2] + n))]; d[i] = p[0]; d[i + 1] = p[1]; d[i + 2] = p[2]; d[i + 3] = 255;
      }
      mos.clearRect(0, 0, lw, h); mos.putImageData(im, 0, 0); c.drawImage(mos.canvas, 0, 0, lw, vis, 0, top, lw, vis);
    }

    function frame(now) {
      if (done) return; raf = requestAnimationFrame(frame); if (!art) return;
      if (hd && press == null) return;
      if (press == null && now - last < 45) return; last = now;
      var t = (now - t0) / 1000, dt = Math.min(0.05, t - lastT); lastT = t;
      var p = press == null ? -1 : (now - press) / 1000, tau = p - T_C - T_FZ, hitT = p - T_C, i;
      if (press != null && tau > 0) { driveField(tau); if (tau < T_CATCH) catchPt = catchPoint(); }
      var up = tau > 0 ? cam(tau) : 0, tp = tau > 0 ? tip(tau) : 0, rise = up * lh * 1.25, hype = p < 0 ? 0 : hitT < 0 ? 0.15 + p / T_C * 0.3 : 1;
      if (hk && press != null) {      // the HD kickoff draws everything; the clock, the field hand-off and the finish stay here
        var gtp = tp > 0 ? lerp(lh + 70, gy0, tp) : 0; if (tp > 0) { box.classList.add("tip"); stageY(Math.max(0, (gtp - gy0) * sc)); }
        if (hitT > 0 && !hitDone) { hitDone = true; haptic("light"); }
        hk.draw({ p: p, tau: tau, hitT: hitT, up: up, tp: tp, dt: dt, t: t, gt: gtp }); tail(tau); return;
      }
      var sx = 0, sy = 0; if (hitT > 0 && hitT < 0.4) { shk = (1 - hitT / 0.4) * 4; sx = Math.round((Math.random() - 0.5) * 2 * shk); sy = Math.round((Math.random() - 0.5) * 2 * shk); }
      c.setTransform(1, 0, 0, 1, 0, 0);
      var skyH = art.sky.c.height, base = art.hz + 6 - skyH, want = lh * 0.42 - art.sky.moon, so = lerp(base, want, up); if (tp > 0) so = want - tp * lh * 0.9;
      c.fillStyle = "#0d1c33"; c.fillRect(0, 0, lw, lh); c.drawImage(art.sky.c, 0, Math.round(so)); if (so + skyH < lh) { c.fillStyle = "#12313a"; c.fillRect(0, Math.round(so + skyH), lw, lh); }
      c.translate(sx, sy);
      if (tp <= 0) {
        if (up > 0.02 && up < 0.97) { c.fillStyle = "#2a4b7d"; for (i = 0; i < 16; i++) { var lx = (i * 53 + 17) % lw, ly = ((i * 97 + tau * 900 * (0.6 + (i % 3) * 0.3)) % (lh + 80)) - 60, ll = 14 + 46 * Math.sin(up * Math.PI); c.globalAlpha = Math.sin(up * Math.PI) * 0.8; c.fillRect(lx, ly | 0, 1, ll | 0); } c.globalAlpha = 1; }
        var li = Math.max(0, lw - 400) / 6; c.drawImage(art.light, 22 + li - 70, art.hz - 164 + rise * 0.92 | 0); c.drawImage(art.light, lw - 22 - li - 70, art.hz - 164 + rise * 0.92 | 0);
        stands(rise | 0, hype, t); c.drawImage(art.field, 0, art.hz + rise * 1.05 | 0); posts(rise * 1.02 | 0);
      }
      var tb = teeBall(p, t), b = tau > 0 ? ballAt(tau) : { x: tb.x, y: tb.y, A: tb.A };
      for (i = 0; i < art.logo.length; i++) {          // the logo: bobs in a wave, then the ball goes through it
        var L = art.logo[i], X = L.x, Y = art.ly + L.y + Math.sin(t * 2.2 - L.i * 0.45) * 1.3, mx = X + L.w / 2, my = Y + L.h / 2;
        if (L.hit < 0 && tau > 0 && b.y - 16 - b.A * 0.5 < my + Math.abs(mx - b.x) * 0.22) { L.hit = tau; var ax = mx - b.x, dd = Math.max(18, Math.abs(ax)); L.vx = (ax < 0 ? -1 : 1) * (70 + 5200 / dd) * (0.8 + Math.random() * 0.4); L.vy = -120 - Math.random() * 120; L.vr = (ax < 0 ? -1 : 1) * (5 + Math.random() * 8); spark(mx, my, 7, 90, ["#ffffff", "#7cf2a6", "#34d399"], 260, 0.6); }
        if (L.hit >= 0) { L.vy += 620 * dt; L.dx += L.vx * dt; L.dy += L.vy * dt; L.r += L.vr * dt; if (L.dy > lh) continue; c.save(); c.translate(mx + L.dx | 0, my + L.dy | 0); c.rotate(Math.round(L.r * 6) / 6); c.drawImage(L.c, -L.w / 2 | 0, -L.h / 2 | 0); c.restore(); }
        else c.drawImage(L.c, X | 0, Math.round(Y));
      }
      var ki = p >= 0 ? kickFrame(p) : -1, kf = ki >= 0 ? KF[ki] : null, ty = rise * 1.05 | 0;
      if (tp <= 0) {                                   // shadows and tee
        c.fillStyle = "rgba(2,8,6,.55)"; if (tau < 0.1) { c.beginPath(); c.ellipse(tb.x, tb.ty + ty, 36 * tb.k + 3, 6 * tb.k + 1, 0, 0, TAU); c.fill(); }
        c.save(); c.translate(tb.x, tb.ty - 8 * tb.k + ty); if (tau > 0) { c.translate(-4 + tau * 150, -tau * 170 + tau * tau * 430); c.rotate(tau * 14); }
        c.scale(tb.k, tb.k); P2(c, "M-12 -6h24l7 12h-38z", "#f5c26b", 4 / tb.k * 0.7); c.restore();
      }
      if (tp > 0) {                                    // tipping down into the game
        box.classList.add("tip");
        var gt = lerp(lh + 70, gy0, tp), rev = ss((tp - 0.72) / 0.28) * 0.35 + ss((tau - (T_CATCH - 0.55)) / 0.75) * 0.7; stageY(Math.max(0, (gt - gy0) * sc));
        c.drawImage(art.light, 14 - 70, gt - 112 | 0); c.drawImage(art.light, lw - 14 - 70, gt - 112 | 0); c.fillStyle = "#05100e"; c.fillRect(0, gt - 3 | 0, lw, lh);
        c.setTransform(1, 0, 0, 1, 0, 0); c.clearRect(0, Math.round(gt), lw, lh); mosaic(gt, cl(rev, 0, 1));
      }
      playBtn(t, p > 0.1 ? -(p - 0.1) * 110 + (p - 0.1) * (p - 0.1) * 1300 : 0);
      var A = b.A, an, ax3;                             // the ball
      if (tau <= 0) { if (hitT > 0) ball(c, b.x + 2, b.y - 2, A, 0.45, 0.88, 0.1, 0.5, 0.84); else ball(c, b.x, b.y, A, -0.12, 0.99, 0.05, Math.sin(t * 0.8) * 0.28 * (1 - pull(p))); }
      else if (tau < T_CATCH) { an = tumble(tau); ax3 = ballAxis(an); if (tau < 0.95) for (i = 3; i > 0; i--) { var g = ballAt(Math.max(0.01, tau - i * 0.03)); c.globalAlpha = 0.18; c.fillStyle = "#c9ffdd"; c.beginPath(); c.ellipse(g.x, g.y + i * 4, g.A * 0.6, g.A * 0.7, 0, 0, TAU); c.fill(); } c.globalAlpha = 1; ball(c, b.x, b.y, Math.max(2.2, A), ax3[0], ax3[1], ax3[2], 0.3); }
      if (kf && tp <= 0 && kicker.complete && kicker.naturalWidth) {        // the kicker, anchored so frame HIT's boot meets the ball
        var rt = cl((p - T_RUN0) / (RUN_N / 30 + 0.1), 0, 1), dx = -(1 - rt) * 150, dy = (1 - rt) * 26, hx = art.kx - 3 - FOOT[0] + dx, hy = art.ky - 5 - FOOT[1] + dy + rise * 1.1;
        c.fillStyle = "rgba(2,8,6,.45)"; if (hitT < 0.4) { c.beginPath(); c.ellipse(hx + kf[4] + kf[2] * 0.55 | 0, hy + 304 | 0, 34, 5, 0, 0, TAU); c.fill(); }
        c.drawImage(kicker, kf[0], kf[1], kf[2], kf[3], Math.round(hx + kf[4]), Math.round(hy + kf[5]), kf[2], kf[3]);
        if (tau < 0 && ki < RUN_N && (ki % 6) === 2 && dt > 0 && Math.random() < 0.5) spark(hx + kf[4] + kf[2] * 0.5, hy + 302, 2, 26, ["#25a161", "#1c7d4d"], 200, 0.3);
      }
      if (hitT > 0 && !hitDone) { hitDone = true; spark(art.kx - 4, art.ky - 6, 30, 130, ["#25a161", "#1c7d4d", "#7cf2a6", "#f5c26b"], 420, 0.8); haptic("light"); }
      if (hitT > 0 && hitT < 0.22) {
        var q = hitT / 0.22; c.save(); c.translate(art.kx - 8, art.ky - 8); c.fillStyle = q < 0.5 ? "#ffffff" : "#ffe6a0"; c.beginPath(); for (i = 0; i < 16; i++) { var rr2 = (i % 2 ? 12 : 42) * (1 - q * 0.55) * (0.6 + q); c.lineTo(Math.cos(i / 16 * TAU + 0.2) * rr2, Math.sin(i / 16 * TAU + 0.2) * rr2); } c.fill(); c.restore();
        if (hitT < 0.05) { c.globalAlpha = 0.4; c.fillStyle = "#fff"; c.fillRect(-9, -9, lw + 18, lh + 18); c.globalAlpha = 1; }
      }
      for (i = parts.length - 1; i >= 0; i--) { var m = parts[i]; m.l -= dt; if (m.l <= 0) { parts.splice(i, 1); continue; } m.vy += m.g * dt; m.x += m.vx * dt; m.y += m.vy * dt; c.fillStyle = m.c; c.fillRect(m.x | 0, m.y + (tau > 0 ? rise : 0) | 0, m.s, m.s); }
      tail(tau);
    }
    function tail(tau) {
      if (tau >= T_CATCH && !caught) { caught = true; if (o.field.flash) o.field.flash("#ffffff", 0.2, 0.3); haptic("success"); document.documentElement.classList.add("dt-nav"); document.documentElement.classList.remove("dt-on"); }
      if (tau >= T_CATCH + 0.2) box.classList.add("fin");
      if (tau >= T_CATCH + 0.12 + T_RUN + T_HIT + T_SET) finish();
    }
    function haptic(kind) { try { window.webkit.messageHandlers.haptic.postMessage(kind); } catch (e) { /* not in the app */ } }
    btn.addEventListener("pointerdown", function () { down = true; }); window.addEventListener("pointerup", function () { down = false; }); btn.addEventListener("click", tap);
    window.addEventListener("resize", layout);
    var go = function () { if (done) return; box.classList.remove("wait"); layout(); raf = requestAnimationFrame(frame); try { btn.focus({ preventScroll: true }); } catch (e) { /* ignore */ }
      // the iOS app's own title screen has PLAY, so it opens /play?kick=1 and this one kicks without a second press
      if (/[?&]kick=1(&|$)/.test(window.location.search)) { if (kicker.complete) tap(); else kicker.onload = kicker.onerror = tap; } };
    (document.fonts && document.fonts.load ? Promise.race([Promise.all([document.fonts.load("italic 900 60px 'Barlow Condensed'"), document.fonts.load("800 30px 'Barlow Condensed'")]), new Promise(function (r) { setTimeout(r, 1200); })]) : Promise.resolve()).then(go, go);
    // dev only (/play?demo=1): freeze the kickoff at `sec` seconds after PLAY
    function seek(sec) { if (!art) layout(); cancelAnimationFrame(raf); begin(); var b0 = press, k; for (k = 0; k <= sec; k += 1 / 60) { cancelAnimationFrame(raf); frame(b0 + k * 1000); } cancelAnimationFrame(raf); }
    return { play: begin, close: close, seek: seek, idle: function () { return press == null && !done; } };
  }

  // ---------------------------------------------------------------- a new game every day, like the morning paper: a page left open never shows
  // yesterday's drive as if it were today's. The day turns over at midnight Eastern for everyone.
  var TODAY = null, timer = 0, EL = null;
  function etParts(ms) { var o = {}; new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit" }).formatToParts(new Date(ms)).forEach(function (x) { o[x.type] = x.value; }); return o; }
  function etDate(ms) { var p = etParts(ms == null ? Date.now() : ms); return p.year + "-" + p.month + "-" + p.day; }
  function left(ms) { var p = etParts(ms == null ? Date.now() : ms); return 86400 - ((+p.hour) * 3600 + (+p.minute) * 60 + (+p.second)); }
  function clockText(s) { function z(n) { return (n < 10 ? "0" : "") + n; } return (s / 3600 | 0) + ":" + z(s / 60 % 60 | 0) + ":" + z(s % 60 | 0); }
  function busy() { var m = (document.getElementById("app") || { getAttribute: function () {} }).getAttribute("data-mode"); return m === "play" || m === "practice" || m === "kick"; }
  function stale() { return TODAY && etDate() > TODAY; }
  function tick() {
    var app = document.getElementById("app"); if (!app || !TODAY) return;
    if (stale() && !busy() && !document.hidden && app.getAttribute("data-mode") !== "result") { location.reload(); return; }
    var sc = app.querySelector(".dd-scroll");
    if (app.getAttribute("data-mode") === "result" && sc && sc.firstChild) {
      if (!EL || !sc.contains(EL)) { css(); EL = document.createElement("div"); EL.className = "dt-next"; EL.setAttribute("role", "status"); EL.setAttribute("aria-live", "off"); sc.insertBefore(EL, sc.firstChild); EL.dataset.s = ""; }
      var st = stale() ? "new" : "wait";
      if (EL.dataset.s !== st) { EL.dataset.s = st; EL.textContent = ""; if (st === "new") { EL.appendChild(document.createTextNode("A new drive is ready.")); var b = document.createElement("button"); b.type = "button"; b.textContent = "Play it"; b.onclick = function () { location.href = "/play"; }; EL.appendChild(b); } else { EL.appendChild(document.createTextNode("Next drive in ")); EL.appendChild(document.createElement("b")); } }
      if (st === "wait") EL.lastChild.textContent = clockText(left());
    }
  }
  function watch(today) {
    TODAY = today; if (timer) return; timer = setInterval(tick, 1000); tick();
    ["visibilitychange", "pageshow", "focus"].forEach(function (e) { (e === "visibilitychange" ? document : window).addEventListener(e, tick); });
  }
  window.DDTitle = { show: show, watch: watch, dayNumber: dayNumber, _: { how: HOW, etDate: etDate, left: left, clockText: clockText, kickFrame: kickFrame, frames: KF } };
})();
