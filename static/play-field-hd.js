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
    c.save(); c.globalCompositeOperation = "lighter";
    for (i = FX.length - 1; i >= 0; i--) {
      f = FX[i]; a = (t - f.t0) / f.d; if (a >= 1) { FX.splice(i, 1); continue; } if (a < 0) { live = true; continue; } live = true;
      if (f.k === "flare") {
        f.x = A.S.fcx || W / 2; f.y = A.S.fcy || H * 0.45; var r = 105 * u * (0.4 + a * 0.9), g = c.createRadialGradient(f.x, f.y, 0, f.x, f.y, r); g.addColorStop(0, "rgba(255,255,255," + 0.6 * (1 - a) + ")"); g.addColorStop(0.3, f.c); g.addColorStop(1, "rgba(0,0,0,0)"); c.globalAlpha = 0.34 * (1 - a); c.fillStyle = g; c.fillRect(f.x - r, f.y - r, 2 * r, 2 * r);
        c.globalAlpha = 0.85 * (1 - a); c.fillStyle = "#fff"; c.fillRect(f.x - W * 0.45 * (0.3 + a), f.y - 1, W * 0.9 * (0.3 + a), 2); c.globalAlpha = 0.4 * (1 - a); c.fillStyle = f.c; c.fillRect(f.x - W * 0.5 * (0.3 + a), f.y - 4, W * (0.3 + a), 8);
        [0.35, 0.7, 1.15].forEach(function (m, n) { c.globalAlpha = 0.18 * (1 - a); c.strokeStyle = f.c; c.lineWidth = 2; c.beginPath(); c.arc(lerp(f.x, W / 2, -m * 0.9) , lerp(f.y, H / 2, -m * 0.9), (14 + n * 9) * u, 0, TAU); c.stroke(); });
      } else if (f.k === "sweep") {
        var sx = lerp(-W * 0.4, W * 1.2, a); c.globalAlpha = 0.28 * Math.sin(a * Math.PI); var sg = c.createLinearGradient(sx - W * 0.2, 0, sx + W * 0.2, 0); sg.addColorStop(0, "rgba(255,255,255,0)"); sg.addColorStop(0.5, "rgba(255,255,255,0.8)"); sg.addColorStop(1, "rgba(255,255,255,0)"); c.fillStyle = sg; c.save(); c.transform(1, 0, -0.35, 1, H * 0.17, 0); c.fillRect(sx - W * 0.2, 0, W * 0.4, H); c.restore();
      } else {
        var tt = t - f.t0, px = f.x + f.vx * tt, py = f.y + f.vy * tt + 330 * tt * tt; c.globalAlpha = 1 - a; c.strokeStyle = f.c; c.lineWidth = 2 * u; c.lineCap = "round"; c.beginPath(); c.moveTo(px, py); c.lineTo(px - f.vx * 0.03, py - (f.vy + 660 * tt) * 0.03); c.stroke();
      }
    }
    c.restore(); return live;
  }
  window.DDFieldHD = { draw: draw, fan: fan, grain: grain, after: after, ev: ev, fx: fx, live: function () { return FX.length > 0; } };
})();
