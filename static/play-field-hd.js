/* The Daily Drive field, high-resolution art (owner 2026-12-15: "high res, more game-like graphics", "professional football like").
   play-field.js keeps all the rules of motion (formations, routes, camera, timing, effects); this file is the look: clean rounded athletes drawn at the real
   pixel size (not pixel sprites), crowd bokeh, turf grain, broadcast chips on the line of scrimmage and the first-down line, and the pro-TV big-play
   extras (lens flare, pyro fountains, a light sweep). Everything is canvas 2D at the device ratio. Exposes window.DDFieldHD; the field falls back to its
   plain shapes when this file is missing. */
(function () {
  "use strict";
  var TAU = Math.PI * 2, OUT = "rgba(3,8,16,0.82)";
  function lerp(a, b, t) { return a + (b - a) * t; }
  function clamp(v, a, b) { return v < a ? a : v > b ? b : v; }

  // ---------------------------------------------------------------- the athlete (front or back view; ground at (sx, sy), ~32k tall)
  function limb(c, x0, y0, x1, y1, w0, w1, col, k) {        // a tapered capsule with a dark outline and a soft highlight
    var dx = x1 - x0, dy = y1 - y0, d = Math.sqrt(dx * dx + dy * dy) || 1, nx = -dy / d, ny = dx / d, a = Math.atan2(ny, nx);
    function path(g) { c.beginPath(); c.moveTo(x0 + nx * (w0 + g) / 2, y0 + ny * (w0 + g) / 2); c.lineTo(x1 + nx * (w1 + g) / 2, y1 + ny * (w1 + g) / 2); c.arc(x1, y1, (w1 + g) / 2, a, a + Math.PI, true); c.lineTo(x0 - nx * (w0 + g) / 2, y0 - ny * (w0 + g) / 2); c.arc(x0, y0, (w0 + g) / 2, a + Math.PI, a, true); c.closePath(); }
    path(k * 0.9); c.fillStyle = OUT; c.fill(); path(0); c.fillStyle = col; c.fill();
    c.strokeStyle = "rgba(255,255,255,0.2)"; c.lineWidth = Math.max(0.5, Math.min(w0, w1) * 0.24); c.lineCap = "round"; c.beginPath(); c.moveTo(x0 - nx * w0 * 0.2, y0 - ny * w0 * 0.2); c.lineTo(x1 - nx * w1 * 0.2, y1 - ny * w1 * 0.2); c.stroke();
  }
  function leg(c, sd, lift, spread, hipY, k, wb, pants, sock, front) {
    var hx = sd * 2.4 * wb * k, fx = sd * (2.5 + spread) * wb * k, fy = (-0.7 - lift) * k, hy = hipY * k;
    var kx = (hx + fx) / 2 + sd * (0.9 + lift * 0.14 + spread * 0.5) * k, ky = (hy + fy) / 2 - lift * 0.1 * k;
    limb(c, kx, ky, fx, fy - 1.2 * k, 3.5 * k, 3.1 * k, sock, k);
    limb(c, hx, hy, kx, ky + 0.8 * k, 5.2 * wb * k, 4.2 * k, pants, k);
    var bw = (front ? 5.6 : 4.8) * k; c.fillStyle = OUT; c.beginPath(); c.ellipse(fx + sd * 0.3 * k, fy, bw / 2 + 0.5 * k, 1.8 * k, 0, 0, TAU); c.fill(); c.fillStyle = "#171c28"; c.beginPath(); c.ellipse(fx + sd * 0.3 * k, fy - 0.1 * k, bw / 2, 1.3 * k, 0, 0, TAU); c.fill();
  }
  function draw(c, e, sx, sy, k, HDS, env) {
    var TU = env.TU, HG = env.HG, FONT = env.font, off = e.team === "o", qb = e.k === "qb", back = e.back, t0 = e.t;
    if (qb) k *= 1.14; else if (t0 === "wr" || t0 === "rb" || t0 === "te") k *= 1.06; else if (t0 === "ol" || t0 === "dl") k *= 1.04;
    var wb = t0 === "ol" || t0 === "dl" ? 1.1 : t0 === "lb" ? 1.1 : t0 === "wr" || t0 === "cb" ? 0.94 : 1;
    var jersey = off ? "#16d27f" : "#eef2f9", trim = off ? "#0a7d4c" : "#9ba7c0", pants = off ? "#eef2f8" : "#303b56", sock = off ? "#16d27f" : "#cfd7e8", num = off ? "#ffffff" : "#16203a", skin = e.skin, glove = off ? "#ffffff" : "#d8e0f0";
    var nstroke = off ? "rgba(0,50,25,0.9)" : "rgba(255,255,255,0.9)", stripe = off ? "#ffffff" : "#33426a";
    if (TU) { var u = off ? TU.o : TU.d; jersey = u.jersey; trim = u.trim; pants = u.pants; sock = u.sock; num = u.num; glove = u.glove; nstroke = u.nstroke; stripe = u.stripe; }
    var ph = e.phase, sw = e.run ? Math.sin(ph) * e.amp : 0, bob = e.run ? -Math.abs(Math.sin(ph)) * 1.1 * k * e.amp : 0, cr = e.cr * 2.6, hipY = -10 + cr, shs = 1 - Math.min(0.5, e.z / 36);
    c.save(); c.translate(sx, sy); c.scale(1, 0.3); var sg = c.createRadialGradient(0, 0, 0, 0, 0, 9 * k * wb * shs); sg.addColorStop(0, "rgba(0,0,0,0.5)"); sg.addColorStop(0.6, "rgba(0,0,0,0.28)"); sg.addColorStop(1, "rgba(0,0,0,0)"); c.fillStyle = sg; c.beginPath(); c.arc(0, 0, 9 * k * wb * shs, 0, TAU); c.fill(); c.restore();
    c.save(); c.translate(sx, sy - e.z * k); if (e.rot) c.rotate(e.rot); if (e.sxs !== 1 || e.sys !== 1) c.scale(e.sxs, e.sys);
    var lL = Math.max(0, sw) * 3.6 + e.tapL * 3, lR = Math.max(0, -sw) * 3.6 + e.tapR * 3, spr = e.cr * 1.9;
    leg(c, -1, lL, spr, hipY, k, wb, pants, sock, !back); leg(c, 1, lR, spr, hipY, k, wb, pants, sock, !back);
    c.translate(0, bob + cr * k); if (e.run) c.rotate(Math.sin(ph) * 0.045 * e.amp);
    var ax = 7 * wb * k, ay = -17.9 * k, ex, ey;
    function arm(s, hx, hy) {          // sleeve to the elbow, bare forearm, glove
      ex = (s * ax + hx) / 2 + s * 1.7 * k; ey = (ay + hy) / 2 + 1.3 * k;
      limb(c, s * ax, ay, ex, ey, 4.4 * k, 3.5 * k, jersey, k); limb(c, ex, ey, hx, hy, 3.2 * k, 2.8 * k, skin, k);
      c.fillStyle = OUT; c.beginPath(); c.arc(hx, hy, 2.6 * k, 0, TAU); c.fill(); c.fillStyle = glove; c.beginPath(); c.arc(hx, hy, 2.0 * k, 0, TAU); c.fill();
      c.fillStyle = "rgba(255,255,255,0.35)"; c.beginPath(); c.arc(hx - 0.6 * k, hy - 0.7 * k, 0.8 * k, 0, TAU); c.fill();
    }
    if (back) { arm(-1, HDS[0] * k, HDS[1] * k); arm(1, HDS[2] * k, HDS[3] * k); }
    // hips, then the torso: shoulder pads down to a narrower waist, lit from above
    c.fillStyle = OUT; c.beginPath(); c.roundRect ? c.roundRect(-6.2 * wb * k, -12 * k, 12.4 * wb * k, 4.2 * k, 1.8 * k) : c.rect(-6.2 * wb * k, -12 * k, 12.4 * wb * k, 4.2 * k); c.fill();
    c.fillStyle = pants; c.beginPath(); c.roundRect ? c.roundRect(-5.7 * wb * k, -11.5 * k, 11.4 * wb * k, 3.2 * k, 1.4 * k) : c.rect(-5.7 * wb * k, -11.5 * k, 11.4 * wb * k, 3.2 * k); c.fill();
    function torso() { c.beginPath(); c.moveTo(-5.5 * wb * k, -10.8 * k); c.lineTo(-7 * wb * k, -17.4 * k); c.quadraticCurveTo(-8 * wb * k, -20.6 * k, -5 * wb * k, -21.4 * k); c.lineTo(5 * wb * k, -21.4 * k); c.quadraticCurveTo(8 * wb * k, -20.6 * k, 7 * wb * k, -17.4 * k); c.lineTo(5.5 * wb * k, -10.8 * k); c.closePath(); }
    torso(); c.lineJoin = "round"; c.strokeStyle = OUT; c.lineWidth = 1.5 * k; c.stroke();
    var tg = c.createLinearGradient(-7 * wb * k, 0, 7 * wb * k, 0); tg.addColorStop(0, jersey); tg.addColorStop(0.55, jersey); tg.addColorStop(1, trim); c.fillStyle = tg; c.fill();
    c.save(); torso(); c.clip(); var vg = c.createLinearGradient(0, -21.4 * k, 0, -10.8 * k); vg.addColorStop(0, "rgba(255,255,255,0.28)"); vg.addColorStop(0.45, "rgba(255,255,255,0)"); vg.addColorStop(1, "rgba(0,0,0,0.3)"); c.fillStyle = vg; c.fillRect(-9 * wb * k, -22 * k, 18 * wb * k, 12 * k);
    c.fillStyle = trim; c.fillRect(-6 * wb * k, -12.1 * k, 12 * wb * k, 1.3 * k); c.fillStyle = stripe; c.globalAlpha = 0.7; c.fillRect(-7 * wb * k, -17.2 * k, 14 * wb * k, 0.8 * k); c.globalAlpha = 1; c.restore();
    var label = String(e.n), nsz = (qb ? 9.8 : t0 === "ol" || t0 === "dl" ? 7.2 : 8) * k, ny = -14.6 * k;
    c.font = "800 " + nsz.toFixed(1) + "px " + FONT; c.textAlign = "center"; c.textBaseline = "middle"; c.lineJoin = "round"; c.lineWidth = 1.8 * k; c.strokeStyle = nstroke; c.strokeText(label, 0, ny); c.fillStyle = num; c.fillText(label, 0, ny);
    if (!back) { arm(-1, HDS[0] * k, HDS[1] * k); arm(1, HDS[2] * k, HDS[3] * k); }
    var hxl = HDS[2] * k * e.sxs, hyl = HDS[3] * k * e.sys + (bob + cr * k) * e.sys, cs = e.rot ? Math.cos(e.rot) : 1, sn = e.rot ? Math.sin(e.rot) : 0;
    e.hsx = sx + hxl * cs - hyl * sn; e.hsy = sy - e.z * k + hxl * sn + hyl * cs;
    // shoulder pads, neck, helmet
    [-1, 1].forEach(function (s) {
      var px = s * ax, g = c.createLinearGradient(0, ay - 3.4 * k, 0, ay + 3.2 * k); g.addColorStop(0, "rgba(255,255,255,0.45)"); g.addColorStop(0.35, jersey); g.addColorStop(1, trim);
      c.beginPath(); c.ellipse(px, ay, 4.3 * k, 3.3 * k, 0, 0, TAU); c.fillStyle = OUT; c.fill(); c.beginPath(); c.ellipse(px, ay, 3.7 * k, 2.8 * k, 0, 0, TAU); c.fillStyle = jersey; c.fill(); c.fillStyle = g; c.fill();
    });
    c.fillStyle = skin; c.fillRect(-2.4 * k, -23 * k, 4.8 * k, 3.4 * k); c.fillStyle = "#171b27"; c.beginPath(); c.ellipse(0, -20.8 * k, 4 * k, 1.1 * k, 0, 0, TAU); c.fill();
    var hy = -26.4 * k, hr = 5.9 * k;
    c.save(); c.translate(0, hy); c.scale(hr, hr * 0.96); c.beginPath(); c.arc(0, 0, 1.1, 0, TAU); c.fillStyle = OUT; c.fill(); c.beginPath(); c.arc(0, 0, 1, 0, TAU); c.fillStyle = off ? HG[0] : HG[1]; c.fill(); c.restore();
    c.save(); c.beginPath(); c.arc(0, hy, hr, 0, TAU); c.clip();
    if (stripe) { c.fillStyle = stripe; c.fillRect(-0.95 * k, hy - hr, 1.9 * k, back ? hr * 1.5 : hr * 0.7); }
    if (back) { c.fillStyle = "rgba(0,0,0,0.22)"; c.beginPath(); c.arc(0, hy + hr * 0.5, hr * 0.9, 0, Math.PI); c.fill(); }
    else { c.fillStyle = skin; c.beginPath(); c.ellipse(0, hy + 1.1 * k, hr * 0.66, hr * 0.52, 0, 0, TAU); c.fill(); c.fillStyle = "rgba(0,0,0,0.3)"; c.fillRect(-hr * 0.7, hy - 0.6 * k, hr * 1.4, 1.1 * k); }
    c.restore();
    if (!back) { c.strokeStyle = off ? "#e3eaf7" : "#8d99b8"; c.lineWidth = 0.9 * k; c.lineCap = "round"; c.beginPath(); c.moveTo(-hr * 0.82, hy + 0.9 * k); c.quadraticCurveTo(0, hy + 2.1 * k, hr * 0.82, hy + 0.9 * k); c.moveTo(-hr * 0.7, hy + 3.1 * k); c.quadraticCurveTo(0, hy + 4 * k, hr * 0.7, hy + 3.1 * k); c.moveTo(0, hy + 1 * k); c.lineTo(0, hy + 3.6 * k); c.stroke(); }
    c.fillStyle = "rgba(255,255,255,0.5)"; c.beginPath(); c.ellipse(-hr * 0.4, hy - hr * 0.55, hr * 0.38, hr * 0.16, -0.5, 0, TAU); c.fill();
    c.restore();
  }

  // ---------------------------------------------------------------- the stands: soft out-of-focus fans instead of squares
  function fan(b, x, y, d, body, head) {
    b.fillStyle = body; b.beginPath(); b.arc(x + d * 0.5, y + d * 0.55, d * 0.62, 0, TAU); b.fill();
    b.fillStyle = head; b.beginPath(); b.arc(x + d * 0.5, y - d * 0.15, d * 0.36, 0, TAU); b.fill();
  }
  // the turf grain: fine blades and mow-wear speckle, tiled in screen space and laid over the stripes
  function grain(dpr) {
    var n = 160, c = document.createElement("canvas"); c.width = c.height = Math.round(n * dpr); var x = c.getContext("2d"), s = 7, i, r;
    x.scale(dpr, dpr); function rn() { s = (s * 16807) % 2147483647; return s / 2147483647; }
    for (i = 0; i < 1400; i++) { r = rn(); x.fillStyle = r > 0.5 ? "rgba(255,255,255,0.05)" : "rgba(0,18,8,0.1)"; x.fillRect(rn() * n, rn() * n, 0.7, 1.2 + rn() * 2.6); }
    for (i = 0; i < 90; i++) { x.fillStyle = "rgba(120,170,90,0.05)"; x.beginPath(); x.arc(rn() * n, rn() * n, 2 + rn() * 5, 0, TAU); x.fill(); }
    return c;
  }

  // ---------------------------------------------------------------- broadcast chips on the field: the line of scrimmage and the first-down line
  function chip(c, x, y, txt, col, u, font) {
    c.save(); c.font = "800 italic " + (10.5 * u).toFixed(1) + "px " + font; var w = c.measureText(txt).width + 14 * u, h = 15 * u;
    c.translate(x, y); c.fillStyle = "rgba(4,10,20,0.82)"; c.beginPath(); c.moveTo(0, -h / 2); c.lineTo(w, -h / 2); c.lineTo(w - 4 * u, h / 2); c.lineTo(0, h / 2); c.closePath(); c.fill();
    c.fillStyle = col; c.fillRect(0, -h / 2, 3.4 * u, h); c.fillStyle = "#fff"; c.textAlign = "left"; c.textBaseline = "middle"; c.fillText(txt, 8 * u, 0.5); c.restore();
  }
  function yardLabel(y) { y = Math.round(y); return y >= 100 ? "GOAL" : y === 50 ? "50" : y < 50 ? "OWN " + y : "OPP " + (100 - y); }
  function after(c, A) {          // called at the end of the scene paint
    var S = A.S, u = A.L.u, XS = A.XS, fd = S.fd, los = S.losLine, pr;
    if (los >= 0 && los <= 100) { pr = A.pj(-XS, los); chip(c, pr.x + 4 * u, pr.y - 9 * u, yardLabel(los), "#3da5ff", u, A.font); }
    if (fd >= 0 && fd <= 110 && fd > los) { pr = A.pj(-XS, fd); chip(c, pr.x + 4 * u, pr.y - 9 * u, fd >= 100 ? "GOAL LINE" : "1ST DOWN", S.fdGreen ? "#2cf29a" : "#ffd60a", u, A.font); }
  }

  // ---------------------------------------------------------------- pro-TV big plays: a light sweep and a lens flare on the catch, pyro fountains on a touchdown
  var FX = [];
  function ev(name, o, A) {
    var t = A.S.time, sz = A.size(), W = sz[0], H = sz[1], i, d;
    if (name === "flare") FX.push({ k: "flare", x: 0, y: 0, c: o.color || "#ffffff", t0: t, d: 0.7 });
    else if (name === "pyro") { for (d = -1; d <= 1; d += 2) for (i = 0; i < 46; i++) FX.push({ k: "p", x: W * (d < 0 ? 0.08 : 0.92), y: H * 0.78, vx: -d * (20 + Math.random() * 70), vy: -(260 + Math.random() * 230), c: i % 3 ? "#ffd36a" : "#ffffff", t0: t + i * 0.012, d: 0.9 + Math.random() * 0.6 }); }
    else if (name === "sweep") FX.push({ k: "sweep", c: o.color || "#fff", t0: t, d: 0.8 });
  }
  function fx(c, A, dpr) {
    if (!FX.length) return false;
    var t = A.S.time, sz = A.size(), W = sz[0], H = sz[1], u = A.L.u, i, f, a, live = false;
    c.save(); if (A.S.bars > 0.01) { var bh = H * 0.085 * A.S.bars; c.beginPath(); c.rect(0, bh, W, H - 2 * bh); c.clip(); }
    c.globalCompositeOperation = "lighter";
    for (i = FX.length - 1; i >= 0; i--) {
      f = FX[i]; a = (t - f.t0) / f.d; if (a >= 1) { FX.splice(i, 1); continue; } if (a < 0) { live = true; continue; } live = true;
      if (f.k === "flare") {
        f.x = A.S.fcx || W / 2; f.y = A.S.fcy || H * 0.45; var r = 105 * u * (0.4 + a * 0.9), g = c.createRadialGradient(f.x, f.y, 0, f.x, f.y, r); g.addColorStop(0, "rgba(255,255,255," + 0.6 * (1 - a) + ")"); g.addColorStop(0.3, f.c); g.addColorStop(1, "rgba(0,0,0,0)"); c.globalAlpha = 0.26 * (1 - a) * (1 - A.S.bars * 0.6); c.fillStyle = g; c.fillRect(f.x - r, f.y - r, 2 * r, 2 * r);
        c.globalAlpha = 0.45 * (1 - a) * (1 - A.S.bars * 0.6); c.fillStyle = "#fff"; var sw = W * 0.9 * (0.3 + a), sl = c.createLinearGradient(f.x - sw / 2, 0, f.x + sw / 2, 0);
        sl.addColorStop(0, "rgba(255,255,255,0)"); sl.addColorStop(0.5, "rgba(255,255,255,1)"); sl.addColorStop(1, "rgba(255,255,255,0)"); c.fillStyle = sl; c.fillRect(f.x - sw / 2, f.y - 0.75 * u, sw, 1.5 * u);
      } else if (f.k === "sweep") {
        var sx = lerp(-W * 0.4, W * 1.2, a); c.globalAlpha = 0.28 * Math.sin(a * Math.PI); var sg = c.createLinearGradient(sx - W * 0.2, 0, sx + W * 0.2, 0); sg.addColorStop(0, "rgba(255,255,255,0)"); sg.addColorStop(0.5, "rgba(255,255,255,0.8)"); sg.addColorStop(1, "rgba(255,255,255,0)"); c.fillStyle = sg; c.save(); c.transform(1, 0, -0.35, 1, H * 0.17, 0); c.fillRect(sx - W * 0.2, 0, W * 0.4, H); c.restore();
      } else {
        var tt = t - f.t0, px = f.x + f.vx * tt, py = f.y + f.vy * tt + 330 * tt * tt; c.globalAlpha = 1 - a; c.strokeStyle = f.c; c.lineWidth = 2 * u; c.lineCap = "round"; c.beginPath(); c.moveTo(px, py); c.lineTo(px - f.vx * 0.03, py - (f.vy + 660 * tt) * 0.03); c.stroke();
      }
    }
    c.restore(); return live;
  }

  // ---------------------------------------------------------------- the INSTANT REPLAY frame: crisp black letterbox, a hairline in the play's color, one clean broadcast bug
  function sst(v) { v = clamp(v, 0, 1); return v * v * (3 - 2 * v); }
  function bars(c, A, b, P) {
    var sz = A.size(), W = sz[0], H = sz[1], u = A.L.u, bh = H * 0.085 * b, col = (P && P.color) || "#ffd36a", lab = String((P && P.label) || "").toUpperCase(), i;
    c.save();
    var vg = c.createRadialGradient(W / 2, H / 2, Math.min(W, H) * 0.42, W / 2, H / 2, Math.max(W, H) * 0.78); vg.addColorStop(0, "rgba(0,0,0,0)"); vg.addColorStop(1, "rgba(0,0,0," + (0.3 * b).toFixed(3) + ")");
    c.fillStyle = vg; c.fillRect(0, 0, W, H);
    c.fillStyle = "#000"; c.fillRect(0, 0, W, Math.ceil(bh)); c.fillRect(0, Math.floor(H - bh), W, Math.ceil(bh) + 1);
    c.globalAlpha = 0.85 * b; c.fillStyle = col; c.fillRect(0, Math.round(bh) - 1, W, 1); c.fillRect(0, Math.round(H - bh), W, 1);
    if (b > 0.5) {
      var a = sst((b - 0.5) * 2), h = Math.round(24 * u), y = Math.round(H - bh - h - 12 * u), x = Math.round(14 * u - (1 - a) * 46 * u), sk = 6 * u, ic = Math.round(30 * u);
      c.font = "800 italic " + (13.5 * u).toFixed(1) + "px " + A.font; c.textBaseline = "middle"; c.textAlign = "left";
      var tw = Math.ceil(c.measureText("INSTANT REPLAY").width), lw = lab ? Math.ceil(c.measureText(lab).width) : 0, mw = ic + tw + 18 * u, rw = lab ? lw + 20 * u : 0;
      c.globalAlpha = a; c.shadowColor = "rgba(0,0,0,0.55)"; c.shadowBlur = 8 * u; c.shadowOffsetY = 2 * u;
      var g = c.createLinearGradient(0, y, 0, y + h); g.addColorStop(0, "#1b2233"); g.addColorStop(1, "#080b12");
      c.fillStyle = g; c.beginPath(); c.moveTo(x, y); c.lineTo(x + mw + rw, y); c.lineTo(x + mw + rw - sk, y + h); c.lineTo(x, y + h); c.closePath(); c.fill();
      c.shadowColor = "transparent"; c.shadowBlur = 0; c.shadowOffsetY = 0;
      var rg = c.createLinearGradient(0, y, 0, y + h); rg.addColorStop(0, "#ff4650"); rg.addColorStop(1, "#c1121f");
      c.fillStyle = rg; c.beginPath(); c.moveTo(x, y); c.lineTo(x + ic + sk * 0.5, y); c.lineTo(x + ic - sk * 0.5, y + h); c.lineTo(x, y + h); c.closePath(); c.fill();
      c.fillStyle = "#fff"; c.beginPath(); c.moveTo(x + 9 * u, y + h / 2 - 5 * u); c.lineTo(x + 9 * u, y + h / 2 + 5 * u); c.lineTo(x + 17.5 * u, y + h / 2); c.closePath(); c.fill();
      c.fillStyle = "#fff"; c.fillText("INSTANT REPLAY", x + ic + 8 * u, y + h / 2 + 0.5);
      if (lab) {
        var cg = c.createLinearGradient(0, y, 0, y + h); cg.addColorStop(0, col); cg.addColorStop(1, col);
        c.fillStyle = col; c.beginPath(); c.moveTo(x + mw + sk * 0.5, y); c.lineTo(x + mw + rw, y); c.lineTo(x + mw + rw - sk, y + h); c.lineTo(x + mw - sk * 0.5, y + h); c.closePath(); c.fill();
        c.fillStyle = "rgba(255,255,255,0.28)"; c.fillRect(x + mw, y, rw, 1);
        c.fillStyle = "#0a0e17"; c.fillText(lab, x + mw + 9 * u, y + h / 2 + 0.5);
      }
      c.fillStyle = "rgba(255,255,255,0.14)"; c.fillRect(x + sk * 0.2, y, mw, 1);
    }
    c.restore();
  }

  // ---------------------------------------------------------------- the stands: curved, tiered seating with a soft crowd, concourse fascias and a glowing rail
  function bowl(b, W, bandH, wallH, u, rr, crowd, accent) {
    var pal = crowd ? [[crowd[0], 0.42], [crowd[1], 0.6], ["120,130,150", 0.7], [crowd[2], 0.8], ["255,205,140", 0.9], ["235,240,255", 1]]
      : [["70,92,140", 0.3], ["120,130,150", 0.5], ["25,224,138", 0.66], ["255,205,140", 0.8], ["235,240,255", 1]];
    var skins = ["255,226,196", "233,190,150", "198,146,106", "150,100,70", "110,72,50"], bot = bandH - wallH - 3 * u, top = bandH * 0.1, hs = bot - top;
    var tiers = [[0, 0.4], [0.4, 0.7], [0.7, 1]], sg = b.createLinearGradient(0, 0, 0, bandH), ti, r, x, y, i, k;
    sg.addColorStop(0, "#03050b"); sg.addColorStop(0.55, "#0b1322"); sg.addColorStop(1, "#16213a"); b.fillStyle = sg; b.fillRect(0, 0, W, bandH);
    function arch(x, amt) { var t = 2 * x / W - 1; return -(1 - t * t) * amt; }
    function aisleX(n, p) { return W / 2 + (n - 3) * (W / 6) * (0.93 + 0.1 * p); }
    function near(x, p, w) { for (var n = 1; n < 6; n++) if (Math.abs(x - aisleX(n, p)) < w) return true; return false; }
    for (ti = 2; ti >= 0; ti--) {                                                     // upper deck first, the lower bowl last (nearest)
      var y0 = bot - hs * tiers[ti][1], y1 = bot - hs * tiers[ti][0], amt = (1.2 + ti * 2.6) * u, rowH = (5.6 - ti * 0.9) * u, rows = Math.max(3, Math.floor((y1 - y0 - 5 * u) / rowH));
      var tgr = b.createLinearGradient(0, y0 - amt, 0, y1); tgr.addColorStop(0, "rgba(6,10,20,0.95)"); tgr.addColorStop(1, "rgba(22,34,60,0.9)");
      b.fillStyle = tgr; b.beginPath(); b.moveTo(0, y0); for (x = 0; x <= W; x += W / 24) b.lineTo(x, y0 + arch(x, amt)); b.lineTo(W, y1); b.lineTo(0, y1); b.closePath(); b.fill();
      for (r = 0; r < rows; r++) {
        var p = r / rows, yb = y0 + 5 * u + r * rowH, d = (1.7 + (1 - tiers[ti][1] * 0.45) * 0.9 + p * 1.3) * u, step = d * 2.3, dark = 0.62 + 0.38 * (1 - (ti * 0.28 + (1 - p) * 0.12));
        for (x = rr() * step; x < W; x += step * (0.82 + rr() * 0.4)) {
          if (near(x, (ti + p) / 3, 2.2 * u)) continue;
          var yy = yb + arch(x, amt) + (rr() - 0.5) * 0.7 * u, q = rr(), col = pal[pal.length - 1][0];
          for (k = 0; k < pal.length; k++) if (q <= pal[k][1]) { col = pal[k][0]; break; }
          var ca = ((0.3 + rr() * 0.42) * dark).toFixed(2);
          if (rr() < 0.1) { b.fillStyle = "rgba(14,24,46,0.7)"; b.beginPath(); b.roundRect ? b.roundRect(x - d * 0.55, yy - d * 0.2, d * 1.1, d * 1.3, d * 0.35) : b.rect(x - d * 0.55, yy - d * 0.2, d * 1.1, d * 1.3); b.fill(); continue; }   // an empty seat back
          var hd = rr() < 0.82;
          b.fillStyle = "rgba(" + col + "," + ca + ")"; b.beginPath(); b.ellipse(x, yy + d * 0.62, d * 0.64, d * 0.52, 0, Math.PI, 0); b.rect(x - d * 0.64, yy + d * 0.62, d * 1.28, d * 0.4); b.fill();
          if (rr() < 0.07) { b.strokeStyle = "rgba(" + col + "," + ca + ")"; b.lineWidth = d * 0.32; b.lineCap = "round"; b.beginPath(); b.moveTo(x - d * 0.5, yy + d * 0.5); b.lineTo(x - d * 0.8, yy - d * 0.7); b.moveTo(x + d * 0.5, yy + d * 0.5); b.lineTo(x + d * 0.8, yy - d * 0.7); b.stroke(); }
          if (hd) { b.fillStyle = "rgba(" + skins[(rr() * skins.length) | 0] + "," + (0.3 + rr() * 0.4) * dark + ")"; b.beginPath(); b.arc(x, yy + d * 0.02, d * 0.36, 0, TAU); b.fill(); if (rr() < 0.35) { b.fillStyle = "rgba(10,14,24," + 0.45 * dark + ")"; b.beginPath(); b.arc(x, yy - d * 0.08, d * 0.37, Math.PI * 1.05, Math.PI * 1.95); b.fill(); } }
          if (rr() < 0.045) { var pg = b.createRadialGradient(x, yy + d * 0.4, 0, x, yy + d * 0.4, d * 1.4); pg.addColorStop(0, "rgba(255,255,255,0.9)"); pg.addColorStop(0.25, "rgba(210,230,255,0.3)"); pg.addColorStop(1, "rgba(210,230,255,0)"); b.fillStyle = pg; b.fillRect(x - d * 1.4, yy - d, d * 2.8, d * 2.8); }          // a phone light
        }
        b.fillStyle = "rgba(0,0,0,0.26)"; b.beginPath(); for (x = 0; x <= W; x += W / 24) b.lineTo(x, yb + arch(x, amt) + d * 1.05); for (x = W; x >= 0; x -= W / 24) b.lineTo(x, yb + arch(x, amt) + d * 1.05 + 1.1 * u); b.closePath(); b.fill();   // the riser shadow
      }
      for (i = 1; i < 6; i++) {                                                        // the stair aisles, lit step by step
        b.fillStyle = "rgba(4,8,16,0.55)"; b.beginPath(); b.moveTo(aisleX(i, ti / 3) - 1.5 * u, y0 + arch(aisleX(i, ti / 3), amt)); b.lineTo(aisleX(i, (ti + 1) / 3) - 1.5 * u, y1); b.lineTo(aisleX(i, (ti + 1) / 3) + 1.5 * u, y1); b.lineTo(aisleX(i, ti / 3) + 1.5 * u, y0 + arch(aisleX(i, ti / 3), amt)); b.closePath(); b.fill();
      }
    }
    for (ti = 0; ti < 3; ti++) {                                                       // the concourse fascias between tiers (and above the top) with a glowing ribbon
      var fy = bot - hs * tiers[ti][1], am = (1.2 + ti * 2.6) * u, fh = 4.4 * u, fg = b.createLinearGradient(0, fy - fh, 0, fy + fh * 0.6);
      fg.addColorStop(0, "#32415f"); fg.addColorStop(0.18, "#1c2840"); fg.addColorStop(1, "#070b14");
      b.fillStyle = fg; b.beginPath(); for (x = 0; x <= W; x += W / 24) b.lineTo(x, fy - fh + arch(x, am)); for (x = W; x >= 0; x -= W / 24) b.lineTo(x, fy + fh * 0.6 + arch(x, am)); b.closePath(); b.fill();
      b.save(); b.shadowColor = accent || "#19e08a"; b.shadowBlur = 5 * u; b.strokeStyle = accent || "#19e08a"; b.globalAlpha = 0.75; b.lineWidth = 1.1 * u; b.beginPath(); for (x = 0; x <= W; x += W / 24) b.lineTo(x, fy - fh * 0.2 + arch(x, am)); b.stroke(); b.restore();
      b.strokeStyle = "rgba(255,255,255,0.16)"; b.lineWidth = 0.8; b.beginPath(); for (x = 0; x <= W; x += W / 24) b.lineTo(x, fy - fh + arch(x, am)); b.stroke();
      var sh = b.createLinearGradient(0, fy + fh * 0.6, 0, fy + fh * 0.6 + 7 * u); sh.addColorStop(0, "rgba(0,0,0,0.5)"); sh.addColorStop(1, "rgba(0,0,0,0)");
      b.fillStyle = sh; b.beginPath(); for (x = 0; x <= W; x += W / 24) b.lineTo(x, fy + fh * 0.6 + arch(x, am)); for (x = W; x >= 0; x -= W / 24) b.lineTo(x, fy + fh * 0.6 + 7 * u + arch(x, am)); b.closePath(); b.fill();
      if (ti < 2) { b.strokeStyle = "rgba(255,255,255,0.1)"; b.lineWidth = 0.8; b.beginPath(); for (x = 3 * u; x < W; x += 6 * u) { b.moveTo(x, fy - fh + arch(x, am)); b.lineTo(x, fy - fh - 2.6 * u + arch(x, am)); } b.stroke(); }
    }
    var hz = b.createLinearGradient(0, 0, 0, bandH); hz.addColorStop(0.4, "rgba(70,110,200,0)"); hz.addColorStop(0.8, "rgba(70,110,200,0.08)"); hz.addColorStop(1, "rgba(70,110,200,0)"); b.fillStyle = hz; b.fillRect(0, 0, W, bandH);
  }

  // ---------------------------------------------------------------- the team areas: rounded people instead of boxes, a smooth bench, a glossy sideline board
  function rrect(c, x, y, w, h, r) { c.beginPath(); if (c.roundRect) c.roundRect(x, y, w, h, r); else c.rect(x, y, w, h); }
  function person(c, bx, by, k, o) {
    var sh = c.createRadialGradient(bx, by, 0, bx, by, 5 * k); sh.addColorStop(0, "rgba(0,0,0,0.4)"); sh.addColorStop(1, "rgba(0,0,0,0)");
    c.save(); c.translate(bx, by); c.scale(1, 0.3); c.fillStyle = sh; c.beginPath(); c.arc(0, 0, 5 * k, 0, TAU); c.fill(); c.restore();
    c.fillStyle = o.pants; rrect(c, bx - 2.7 * k, by - 6.4 * k, 2.4 * k, 6.2 * k, 1.1 * k); c.fill(); rrect(c, bx + 0.3 * k, by - 6.4 * k, 2.4 * k, 6.2 * k, 1.1 * k); c.fill();
    c.fillStyle = "rgba(0,0,0,0.5)"; c.beginPath(); c.ellipse(bx - 1.5 * k, by - 0.3 * k, 1.5 * k, 0.7 * k, 0, 0, TAU); c.ellipse(bx + 1.5 * k, by - 0.3 * k, 1.5 * k, 0.7 * k, 0, 0, TAU); c.fill();
    var tg = c.createLinearGradient(bx - 3.6 * k, 0, bx + 3.6 * k, 0); tg.addColorStop(0, o.shirt); tg.addColorStop(0.6, o.shirt); tg.addColorStop(1, o.shade);
    c.beginPath(); c.moveTo(bx - 3 * k, by - 5.6 * k); c.lineTo(bx - 3.7 * k, by - 11 * k); c.quadraticCurveTo(bx - 3.9 * k, by - 13.5 * k, bx - 1.6 * k, by - 13.8 * k); c.lineTo(bx + 1.6 * k, by - 13.8 * k); c.quadraticCurveTo(bx + 3.9 * k, by - 13.5 * k, bx + 3.7 * k, by - 11 * k); c.lineTo(bx + 3 * k, by - 5.6 * k); c.closePath();
    c.fillStyle = tg; c.fill(); c.strokeStyle = "rgba(2,6,12,0.55)"; c.lineWidth = 0.6 * k; c.lineJoin = "round"; c.stroke();
    if (o.trim) { c.fillStyle = o.trim; c.fillRect(bx - 3.1 * k, by - 12.4 * k, 6.2 * k, 0.8 * k); }
    c.fillStyle = o.shirt; rrect(c, bx - 5 * k, by - 12.6 * k, 1.7 * k, 5.4 * k, 0.8 * k); c.fill(); rrect(c, bx + 3.3 * k, by - 12.6 * k, 1.7 * k, 5.4 * k, 0.8 * k); c.fill();
    c.fillStyle = o.skin; c.beginPath(); c.arc(bx - 4.15 * k, by - 7 * k, 0.9 * k, 0, TAU); c.arc(bx + 4.15 * k, by - 7 * k, 0.9 * k, 0, TAU); c.fill();
    var hg = c.createRadialGradient(bx - 0.7 * k, by - 16.8 * k, 0.2 * k, bx, by - 16 * k, 2.7 * k); hg.addColorStop(0, "rgba(255,255,255,0.4)"); hg.addColorStop(1, "rgba(0,0,0,0.25)");
    c.fillStyle = o.skin; c.beginPath(); c.arc(bx, by - 16 * k, 2.5 * k, 0, TAU); c.fill(); c.fillStyle = hg; c.fill();
    if (o.coach) { c.fillStyle = o.cap; c.beginPath(); c.arc(bx, by - 16.2 * k, 2.6 * k, Math.PI, 0); c.fill(); rrect(c, bx - 1 * k, by - 16 * k, 4 * k, 0.9 * k, 0.4 * k); c.fill(); }
    else if (o.n != null && 4.8 * k >= 5) { c.font = "800 " + (4.8 * k).toFixed(1) + "px " + o.font; c.textAlign = "center"; c.textBaseline = "middle"; c.fillStyle = o.num; c.fillText(String(o.n), bx, by - 8.7 * k); }
  }
  // a rounded polygon through screen points (the bench seen in perspective)
  function bench(c, A, sd) {
    var XS = A.XS, a = A.pj(sd * (XS + 7.2), 24), p1 = { x: a.x, y: a.y }, d = A.pj(sd * (XS + 7.2), 76), p4 = { x: d.x, y: d.y }, e = A.pj(sd * (XS + 8.2), 24), p2 = { x: e.x, y: e.y }, f = A.pj(sd * (XS + 8.2), 76), p3 = { x: f.x, y: f.y };
    var P = [p1, p2, p3, p4], i, r = 3 * A.L.u;
    function path(inset) { c.beginPath(); for (i = 0; i < 4; i++) { var q0 = P[(i + 3) % 4], q1 = P[i], q2 = P[(i + 1) % 4], l1 = Math.hypot(q1.x - q0.x, q1.y - q0.y) || 1, l2 = Math.hypot(q2.x - q1.x, q2.y - q1.y) || 1, rr = Math.min(r, l1 / 2, l2 / 2);
      var sx = q1.x + (q0.x - q1.x) / l1 * rr, sy = q1.y + (q0.y - q1.y) / l1 * rr, ex = q1.x + (q2.x - q1.x) / l2 * rr, ey = q1.y + (q2.y - q1.y) / l2 * rr; if (i) c.lineTo(sx, sy); else c.moveTo(sx, sy); c.quadraticCurveTo(q1.x, q1.y, ex, ey); } c.closePath(); }
    var xmin = Math.min(p1.x, p2.x, p3.x, p4.x), xmax = Math.max(p1.x, p2.x, p3.x, p4.x), g = c.createLinearGradient(xmin, 0, xmax, 0);
    g.addColorStop(0, "#1b2436"); g.addColorStop(0.5, "#0b101a"); g.addColorStop(1, "#1b2436");
    c.save(); c.shadowColor = "rgba(0,0,0,0.5)"; c.shadowBlur = 6 * A.L.u; path(); c.fillStyle = g; c.fill(); c.restore();
    path(); c.strokeStyle = "rgba(255,255,255,0.22)"; c.lineWidth = 1.1 * A.L.u; c.lineJoin = "round"; c.stroke();
  }
  function board(c, nx, ny, fx, fy, nh, fh) {
    var y0 = Math.min(ny - nh, fy - fh), y1 = Math.max(ny, fy), g = c.createLinearGradient(0, y0, 0, y1); g.addColorStop(0, "#1a2740"); g.addColorStop(0.35, "#0d1627"); g.addColorStop(1, "#060b15"); return g;
  }
  window.DDFieldHD = { bars: bars, bowl: bowl, person: person, bench: bench, board: board, draw: draw, fan: fan, grain: grain, after: after, ev: ev, fx: fx, live: function () { return FX.length > 0; } };
})();
