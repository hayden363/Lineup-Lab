/* Lineup Lab kickoff, high-resolution art (owner 2026-12-15: carry the HD title look through the whole game, "professional football like").
   Takes over from play-title-hd.js the moment PLAY is pressed: the same night stadium and turf, the title ball pulls back onto a tee, a drawn kicker
   (vector athlete, no sprite sheet) runs in and kicks, a camera shake + flash + shock ring on contact, the ball tumbles up through the logo with
   motion blur and the camera tilting after it, stadium lights flare, then the ball comes down into the game field (which the title slides in underneath).
   Timing, positions and hand-off are the title's own (play-title.js passes them in); this file only draws. Everything is canvas at the device ratio (cap 3),
   static layers are painted once per resize. Falls back to the pixel kickoff when this file is missing or ?old=1. */
(function () {
  "use strict";
  var TAU = Math.PI * 2, F = "'Barlow Condensed', Impact, sans-serif";
  function cl(v, a, b) { return v < a ? a : v > b ? b : v; }
  function lerp(a, b, t) { return a + (b - a) * t; }
  function ss(t) { t = cl(t, 0, 1); return t * t * (3 - 2 * t); }
  function eo(t) { t = cl(t, 0, 1); return 1 - Math.pow(1 - t, 3); }
  function eio(t) { t = cl(t, 0, 1); return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2; }
  function rnd(s) { return function () { s |= 0; s = s + 0x6D2B79F5 | 0; var t = Math.imul(s ^ s >>> 15, 1 | s); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; }
  function mk(w, h) { var c = document.createElement("canvas"); c.width = Math.max(1, Math.ceil(w)); c.height = Math.max(1, Math.ceil(h)); return c; }
  function glow(c, x, y, r, rgb, a) { var g = c.createRadialGradient(x, y, 0, x, y, r); g.addColorStop(0, "rgba(" + rgb + "," + a + ")"); g.addColorStop(0.35, "rgba(" + rgb + "," + a * 0.35 + ")"); g.addColorStop(1, "rgba(" + rgb + ",0)"); c.fillStyle = g; c.fillRect(x - r, y - r, r * 2, r * 2); }

  // ---------------------------------------------------------------- the athlete (profile, facing right). Lengths are fractions of body height.
  var LEN = { th: 0.235, sh: 0.235, ft: 0.1, tr: 0.3, ua: 0.15, fa: 0.14, hr: 0.07 };
  var KIT = { jersey: ["#3fe39a", "#1b9a62", "#0d5a3a"], pants: ["#fbfdfc", "#cfd9db", "#8e9fa3"], sock: "#16603f", skin: "#c68a5c", helmet: ["#ffffff", "#dfe8ea", "#8f9fa4"], stripe: "#34d399", mask: "#18262e", shoe: "#0a1218", line: "#04140d" };
  function limb(c, x0, y0, x1, y1, w0, w1, col, dark) {   // a tapered capsule (w0 at the start, w1 at the end): outline, body, highlight, shade
    var dx = x1 - x0, dy = y1 - y0, d = Math.sqrt(dx * dx + dy * dy) || 1, nx = -dy / d, ny = dx / d, o = Math.max(1.6, w0 * 0.1);
    function path(k) { c.beginPath(); c.moveTo(x0 + nx * (w0 + k) / 2, y0 + ny * (w0 + k) / 2); c.lineTo(x1 + nx * (w1 + k) / 2, y1 + ny * (w1 + k) / 2); c.arc(x1, y1, (w1 + k) / 2, Math.atan2(ny, nx), Math.atan2(ny, nx) + Math.PI, true); c.lineTo(x0 - nx * (w0 + k) / 2, y0 - ny * (w0 + k) / 2); c.arc(x0, y0, (w0 + k) / 2, Math.atan2(ny, nx) + Math.PI, Math.atan2(ny, nx), true); c.closePath(); }
    c.lineJoin = "round"; path(o * 2); c.fillStyle = KIT.line; c.fill(); path(0); c.fillStyle = col; c.fill();
    c.strokeStyle = "rgba(255,255,255,.22)"; c.lineWidth = Math.max(1, Math.min(w0, w1) * 0.26); c.lineCap = "round"; c.beginPath(); c.moveTo(x0 - nx * w0 * 0.2, y0 - ny * w0 * 0.2); c.lineTo(x1 - nx * w1 * 0.2, y1 - ny * w1 * 0.2); c.stroke();
    if (dark) { path(0); c.fillStyle = "rgba(2,10,14," + dark + ")"; c.fill(); }
  }
  function leg(c, hx, hy, th, fl, S, dark) {       // thigh angle from straight down (+ forward), knee flex (+ bends the shin backward)
    var kx = hx + Math.sin(th) * LEN.th * S, ky = hy + Math.cos(th) * LEN.th * S, a = th - fl, ax = kx + Math.sin(a) * LEN.sh * S, ay = ky + Math.cos(a) * LEN.sh * S;
    limb(c, kx, ky, ax, ay, S * 0.082, S * 0.058, KIT.sock, dark);
    limb(c, hx, hy, kx, ky, S * 0.14, S * 0.09, KIT.pants[0], dark);
    c.strokeStyle = KIT.stripe; c.lineWidth = Math.max(1.6, S * 0.013); c.lineCap = "round"; c.beginPath(); c.moveTo(hx + S * 0.02, hy + S * 0.015); c.lineTo(kx + S * 0.012, ky - S * 0.004); c.stroke();
    var fx = ax + Math.cos(a) * LEN.ft * S, fy = ay - Math.sin(a) * LEN.ft * S + S * 0.012;     // the cleat points along the shin's normal
    limb(c, ax - Math.cos(a) * S * 0.01, ay + S * 0.004, fx, fy, S * 0.062, S * 0.042, KIT.shoe, dark);
    return { x: ax, y: ay, fx: fx, fy: fy, kx: kx, ky: ky };
  }
  function arm(c, sx, sy, a1, e, S, dark) {
    var ex = sx + Math.sin(a1) * LEN.ua * S, ey = sy + Math.cos(a1) * LEN.ua * S, b = a1 + e, hx = ex + Math.sin(b) * LEN.fa * S, hy = ey + Math.cos(b) * LEN.fa * S;
    limb(c, sx, sy, ex, ey, S * 0.082, S * 0.066, KIT.jersey[1], dark); limb(c, ex, ey, hx, hy, S * 0.06, S * 0.05, KIT.skin, dark);
    c.fillStyle = KIT.pants[1]; c.strokeStyle = KIT.line; c.lineWidth = 1.5; c.beginPath(); c.arc(hx, hy, S * 0.032, 0, TAU); c.fill(); c.stroke();
  }
  function athlete(c, P, S) {                      // P: hx, hy (hip), lean, tilt, near leg (tn,kn), far leg (tf,kf), near arm (an,en), far arm (af,ef)
    var ux = Math.sin(P.lean), uy = -Math.cos(P.lean), px = -uy, py = ux, sx = P.hx + ux * LEN.tr * 0.88 * S, sy = P.hy + uy * LEN.tr * 0.88 * S;
    arm(c, sx, sy, P.af, P.ef, S, 0.38); leg(c, P.hx, P.hy, P.tf, P.kf, S, 0.38);
    // torso: shoulder pads to a narrow waist, jersey gradient across, number panel and sleeve stripe
    var hw = S * 0.058, sw = S * 0.1, g = c.createLinearGradient(P.hx - px * sw, P.hy - py * sw, P.hx + px * sw, P.hy + py * sw); g.addColorStop(0, KIT.jersey[0]); g.addColorStop(0.5, KIT.jersey[1]); g.addColorStop(1, KIT.jersey[2]);
    c.beginPath(); c.moveTo(P.hx - px * hw, P.hy - py * hw); c.lineTo(sx - px * sw * 0.95, sy - py * sw * 0.95); c.quadraticCurveTo(sx + ux * S * 0.075 - px * sw * 0.1, sy + uy * S * 0.075 - py * sw * 0.1, sx + px * sw, sy + py * sw); c.lineTo(P.hx + px * hw * 1.1, P.hy + py * hw * 1.1); c.closePath();
    c.lineJoin = "round"; c.strokeStyle = KIT.line; c.lineWidth = Math.max(2.2, S * 0.016); c.stroke(); c.fillStyle = g; c.fill();
    c.fillStyle = "rgba(255,255,255,.92)"; c.beginPath(); c.moveTo(P.hx + ux * S * 0.1 - px * hw * 0.6, P.hy + uy * S * 0.1 - py * hw * 0.6); c.lineTo(P.hx + ux * S * 0.1 + px * hw * 0.6, P.hy + uy * S * 0.1 + py * hw * 0.6); c.lineTo(P.hx + ux * S * 0.125 + px * hw * 0.6, P.hy + uy * S * 0.125 + py * hw * 0.6); c.lineTo(P.hx + ux * S * 0.125 - px * hw * 0.6, P.hy + uy * S * 0.125 - py * hw * 0.6); c.fill();
    c.fillStyle = "#fbfdfc"; c.beginPath(); c.ellipse(P.hx, P.hy, S * 0.075, S * 0.05, P.lean, 0, TAU); c.fill();
    // neck, then the helmet: white shell, green stripe, glossy highlight, a simple face cage
    var ha = P.lean + P.tilt, nx2 = sx + Math.sin(ha) * S * 0.03, ny2 = sy - Math.cos(ha) * S * 0.03, hx = sx + Math.sin(ha) * (LEN.hr + 0.04) * S, hy = sy - Math.cos(ha) * (LEN.hr + 0.04) * S, r = LEN.hr * S;
    limb(c, sx, sy, nx2, ny2, S * 0.05, S * 0.045, KIT.skin, 0);
    c.save(); c.translate(hx, hy); c.rotate(ha * 0.5);
    var hg = c.createRadialGradient(-r * 0.4, -r * 0.5, r * 0.1, 0, 0, r * 1.35); hg.addColorStop(0, KIT.helmet[0]); hg.addColorStop(0.55, KIT.helmet[1]); hg.addColorStop(1, KIT.helmet[2]);
    c.beginPath(); c.moveTo(-r * 1.15, r * 0.3); c.bezierCurveTo(-r * 1.2, -r * 1.2, r * 0.9, -r * 1.3, r * 1.2, -r * 0.1); c.lineTo(r * 1.15, r * 0.55); c.lineTo(-r * 0.5, r * 0.95); c.bezierCurveTo(-r * 1.0, r * 0.9, -r * 1.2, r * 0.7, -r * 1.15, r * 0.3); c.closePath(); c.strokeStyle = KIT.line; c.lineWidth = Math.max(2.2, S * 0.016); c.stroke(); c.fillStyle = hg; c.fill();
    c.save(); c.clip(); c.fillStyle = KIT.stripe; c.fillRect(-r * 1.4, -r * 0.28, r * 2.8, r * 0.26); c.restore();
    c.fillStyle = "rgba(255,255,255,.7)"; c.beginPath(); c.ellipse(-r * 0.35, -r * 0.62, r * 0.4, r * 0.17, -0.45, 0, TAU); c.fill();
    c.strokeStyle = KIT.mask; c.lineWidth = Math.max(1.8, S * 0.013); c.lineCap = "round"; c.lineJoin = "round"; c.beginPath(); c.moveTo(r * 0.6, -r * 0.45); c.quadraticCurveTo(r * 1.55, -r * 0.2, r * 1.28, r * 0.52); c.lineTo(r * 0.45, r * 0.75); c.stroke(); c.beginPath(); c.moveTo(r * 1.05, -r * 0.12); c.lineTo(r * 0.45, r * 0.12); c.moveTo(r * 1.22, r * 0.3); c.lineTo(r * 0.4, r * 0.44); c.stroke();
    c.restore();
    var f = leg(c, P.hx, P.hy, P.tn, P.kn, S, 0); arm(c, sx, sy, P.an, P.en, S, 0);
    return f;
  }
  // the kick, by the clock. Run cycle while approaching, then keyframes: plant, cock the leg back, whip it through, follow through, settle.
  function runPose(ph) {
    function lg(q) { return [0.72 * Math.sin(q), 0.15 + 1.15 * Math.max(0, Math.cos(q + 0.35))]; }
    var n = lg(ph), f = lg(ph + Math.PI);
    return { lean: 0.3, tilt: -0.1, tn: n[0], kn: n[1], tf: f[0], kf: f[1], an: -0.85 * Math.sin(ph), en: 1.15, af: 0.85 * Math.sin(ph), ef: 1.15, bob: Math.abs(Math.sin(ph)) * 0.022, x: 0 };
  }
  function keys(T) {
    var run = runPose(Math.PI * 2 * (T.run - T.t0) / 0.5 + 0.4);
    function K(t, o) { var q = {}; for (var k in run) q[k] = o[k] != null ? o[k] : run[k]; q.t = t; return q; }
    return [
      K(T.run, run),
      K(T.c - 0.32, { lean: 0.26, tilt: -0.12, tn: -0.55, kn: 0.6, tf: 0.08, kf: 0.35, an: -0.9, en: 0.6, af: 0.8, ef: 0.6, bob: 0 }),      // plant the far foot, cock the kicking leg back
      K(T.c - 0.14, { lean: 0.2, tilt: -0.08, tn: -0.95, kn: 1.75, tf: 0.1, kf: 0.3, an: -1.1, en: 0.4, af: 0.55, ef: 0.5, bob: 0 }),        // the wind-up: leg fully cocked
      K(T.c, { lean: 0.02, tilt: 0.02, tn: 0.95, kn: 0.12, tf: 0.08, kf: 0.28, an: -1.0, en: 0.35, af: 1.0, ef: 0.5, bob: 0.01 }),           // contact, leg whipped through, boot on the ball
      K(T.c + 0.26, { lean: -0.22, tilt: 0.1, tn: 1.38, kn: 0.05, tf: 0.1, kf: 0.2, an: -0.6, en: 0.5, af: 1.2, ef: 0.6, bob: 0.03 }),       // follow through, hop on the plant foot
      K(T.c + 0.8, { lean: 0.02, tilt: 0, tn: 0.35, kn: 0.25, tf: 0, kf: 0.1, an: 0.15, en: 0.3, af: -0.1, ef: 0.3, bob: 0 })
    ];
  }
  function poseAt(K, T, p) {
    if (p < T.run) return runPose(Math.PI * 2 * (p - T.t0) / 0.5 + 0.4);
    var i = 1; while (i < K.length - 1 && p > K[i].t) i++;
    var a = K[i - 1], b = K[i], u = ss((p - a.t) / (b.t - a.t)), q = {};
    for (var k in a) if (k !== "t") q[k] = lerp(a[k], b[k], u);
    return q;
  }

  function mount(box, hd, U) {
    var cv = document.createElement("canvas"), c = cv.getContext("2d"), P0 = null, D = 1, W = 0, H = 0, G = null, sc = 1, st0 = null;
    var skyC, letters = [], lab = null, parts = [], rings = [], K = null, S = 0, rr = rnd(5), lights = [], stars = [], hitFired = false, lastP = 0, shake = 0, launched = false;
    cv.className = "dt-hk"; cv.setAttribute("aria-hidden", "true"); cv.style.cssText = "position:absolute;inset:0;width:100%;height:100%;image-rendering:auto;display:none";
    box.insertBefore(cv, box.querySelector(".dt-hd") ? box.querySelector(".dt-hd").nextSibling : box.firstChild);
    if (!document.getElementById("dthk-css")) { var st = document.createElement("style"); st.id = "dthk-css"; st.textContent = ".dt.hd.go .dt-play{opacity:0;transform:translateY(70px) scale(.92);pointer-events:none;transition:opacity .28s,transform .45s cubic-bezier(.5,0,.8,.4)}.dt.hd.tip{background:none}.dt.hd.go .dt-hk{display:block}.dt.hd.go .dt-hd{opacity:1;transition:none}"; document.head.appendChild(st); }

    function letter(ch, li, off, tw) {          // one logo letter as its own sprite, in the title's style: extruded, outlined, white-to-green
      var fs = li.fs, dpt = li.dpt, P = Math.ceil(dpt * 2 + 8), m = mk(4, 4).getContext("2d"); m.font = "italic 900 " + fs + "px " + F; var cw = Math.ceil(m.measureText(ch).width) + P * 2, h = li.h, k;
      var cvs = mk(cw * D, h * D), x = cvs.getContext("2d"); x.scale(D, D); x.font = "italic 900 " + fs + "px " + F; x.textAlign = "left"; x.textBaseline = "alphabetic"; x.lineJoin = "round";
      for (k = dpt; k >= 1; k -= 0.5) { x.fillStyle = k > dpt * 0.5 ? "#06281a" : "#0b3f2a"; x.fillText(ch, P + k * 0.55, li.by + k); }
      x.lineWidth = Math.max(3, fs * 0.04); x.strokeStyle = "#04140d"; x.strokeText(ch, P, li.by);
      var g = x.createLinearGradient(0, li.by - fs * 0.75, 0, li.by); g.addColorStop(0, "#ffffff"); g.addColorStop(0.5, "#e6fff0"); g.addColorStop(0.52, "#9ff5bf"); g.addColorStop(1, "#34d399"); x.fillStyle = g; x.fillText(ch, P, li.by);
      return { c: cvs, cw: cw, h: h, rx: off - P };
    }
    function build() {
      var p = hd.parts(); if (!p || !p.G || !p.G.li) return false;
      G = p.G; D = p.D; W = p.W; H = p.H; p.ballW = p.G.bw; sc = U.sc; cv.width = Math.round(W * D); cv.height = Math.round(H * D); P0 = p;
      var r = rnd(31), i, j, f, li = G.li, hz = G.hz;
      // the tall sky above the stadium: stars, haze, the canopy's light banks (drawn bright every frame, so only their housings are here)
      var sh = Math.round(H * 1.2); skyC = mk(W * D, sh * D); f = skyC.getContext("2d"); f.scale(D, D);
      var g = f.createLinearGradient(0, 0, 0, sh); g.addColorStop(0, "#010208"); g.addColorStop(0.5, "#030b1a"); g.addColorStop(1, "#02060f"); f.fillStyle = g; f.fillRect(0, 0, W, sh);
      for (i = 0; i < 190; i++) { f.fillStyle = "rgba(225,240,255," + (0.12 + r() * 0.6) + ")"; f.fillRect(r() * W, r() * sh * 0.9, r() < 0.12 ? 1.6 : 1, r() < 0.12 ? 1.6 : 1); }
      lights = []; stars = [];
      [0.16, 0.84].forEach(function (kx, n) {
        var by = sh * 0.42, bx = W * kx; f.fillStyle = "#0a1424"; f.fillRect(bx - W * 0.14, by - 10, W * 0.28, 22);
        for (j = 0; j < 7; j++) { var lx = bx - W * 0.12 + j * W * 0.04; lights.push([lx, by + 1, 1]); f.fillStyle = "#101c30"; f.fillRect(lx - 7, by - 6, 14, 14); }
        var cone = f.createLinearGradient(bx, by, bx + (n ? -1 : 1) * W * 0.1, sh); cone.addColorStop(0, "rgba(190,255,225,.12)"); cone.addColorStop(1, "rgba(190,255,225,0)"); f.fillStyle = cone; f.beginPath(); f.moveTo(bx - W * 0.13, by + 8); f.lineTo(bx + W * 0.13, by + 8); f.lineTo(bx + W * 0.13 + (n ? -1 : 1) * W * 0.1, sh); f.lineTo(bx - W * 0.13 + (n ? -1 : 1) * W * 0.1, sh); f.fill();
      });
      // the letters and the plate, cut from the title's own logo so they match it exactly
      letters = []; var m = mk(4, 4).getContext("2d"); m.font = "italic 900 " + li.fs + "px " + F; var word = "LINEUP", tot = m.measureText(word).width, left = li.cx - tot / 2, lx0 = (W - p.logoC.width / D) / 2, ly0 = G.ly;
      for (i = 0; i < word.length; i++) { var off = left + m.measureText(word.slice(0, i)).width, L = letter(word[i], li, off, tot); L.x = lx0 + L.rx; L.y = ly0; L.i = i; L.hit = -1; L.dx = L.dy = L.r = L.vx = L.vy = L.vr = 0; letters.push(L); }
      var ys = li.by + li.dpt + 8 - 6, lh = li.h - ys, lc = mk(li.w * D, lh * D); lc.getContext("2d").drawImage(p.logoC, 0, ys * D, li.w * D, lh * D, 0, 0, li.w * D, lh * D);
      lab = { c: lc, cw: li.w, h: lh, x: lx0, y: ly0 + ys, i: 6, hit: -1, dx: 0, dy: 0, r: 0, vx: 0, vy: 0, vr: 0 };
      S = Math.min(H * 0.36, 300 * Math.max(0.9, W / 390)); K = keys(U.T);
      // where the kicker's hip has to be so the boot meets the ball (found by running the pose once)
      var tb = U.tee(), c0 = mk(4, 4).getContext("2d"), pose = poseAt(K, U.T, U.T.c), foot = athlete(c0, { hx: 0, hy: 0, lean: pose.lean, tilt: pose.tilt, tn: pose.tn, kn: pose.kn, tf: pose.tf, kf: pose.kf, an: pose.an, en: pose.en, af: pose.af, ef: pose.ef }, S);
      var ex = tb.x * sc - tb.A * sc * 0.42, ey = tb.y * sc + tb.A * sc * 0.42; G.hip = { x: ex - foot.fx, y: ey - foot.fy };
      G.ground = U.tee().ty * sc; G.legL = (Math.cos(pose.tf) * LEN.th + Math.cos(pose.tf - pose.kf) * LEN.sh) * S;
      return true;
    }

    function spark(x, y, n, sp, cols, g, life, sz) { for (var i = 0; i < n; i++) { var a = rr() * TAU, v = sp * (0.3 + rr()); parts.push({ x: x, y: y, vx: Math.cos(a) * v, vy: Math.sin(a) * v - sp * 0.5, g: g, l: life * (0.5 + rr() * 0.6), m: life, c: cols[rr() * cols.length | 0], s: sz * (0.6 + rr() * 0.9) }); } }
    function ballGhost(b, ang, a) { c.globalAlpha = a; c.save(); c.translate(b.x, b.y); c.rotate(ang); var k = b.A * 2 / P0.ballW; c.scale(k, k); c.drawImage(P0.ballC, -P0.ballC.width / D / 2, -P0.ballC.height / D / 2, P0.ballC.width / D, P0.ballC.height / D); c.restore(); c.globalAlpha = 1; }

    function draw(s) {
      sc = U.sc; if (!G && !build()) return; cv.style.display = "block"; var hdc = box.querySelector(".dt-hd"); if (hdc) hdc.style.visibility = "hidden";
      var p = s.p, tau = s.tau, hitT = s.hitT, up = s.up, tp = s.tp, dt = s.dt, t = s.t, T = U.T, i, k, tb = U.tee(p), rise = up * H * 1.25, hz = G.hz, M = P0.M;
      if (!st0) st0 = hd.drift(); var ease = 1 - ss(p / 0.7), dx = st0.dx * ease, dy = st0.dy * ease;
      c.setTransform(D, 0, 0, D, 0, 0); c.globalAlpha = 1; c.globalCompositeOperation = "source-over"; c.clearRect(0, 0, W, H);
      if (hitT > 0 && hitT < 0.45) shake = (1 - hitT / 0.45); else shake = 0;
      var punch = hitT > 0 ? 1 + 0.05 * Math.exp(-hitT * 7) : 1, sxk = shake * 5 * (rr() - 0.5) * 2, syk = shake * 5 * (rr() - 0.5) * 2;
      c.save(); c.translate(sxk, syk); if (punch > 1.001) { var px = tb.x * sc, py = tb.y * sc; c.translate(px, py); c.scale(punch, punch); c.translate(-px, -py); }
      // clip to the sky above the field once the game field is sliding in underneath
      var gt = tp > 0 ? s.gt * sc : H + 40; if (tp > 0) { c.save(); c.beginPath(); c.rect(-20, -20, W + 40, gt + 20); c.clip(); }
      var farTop = tp > 0 ? H * 1.15 - tp * H * 0.9 : rise * 0.92; c.fillStyle = "#02060f"; c.fillRect(-20, -20, W + 40, H + 40);
      var shy = farTop - (G.skyH || (G.skyH = skyC.height / D)); c.drawImage(skyC, 0, shy, W, skyC.height / D);
      if (tp <= 0) {
        c.drawImage(P0.far, -M + dx * 0.5, -M + dy * 0.3 + rise * 0.92, P0.far.width / D, P0.far.height / D);
        var gy0 = -M + dy * 0.3 + rise * 0.92 + P0.far.height / D - 3, gy1 = hz - M + dy + rise * 1.05 + 3; if (gy1 > gy0) { var gg = c.createLinearGradient(0, gy0, 0, gy1); gg.addColorStop(0, "#16604a"); gg.addColorStop(1, "#12513a"); c.fillStyle = gg; c.fillRect(-20, gy0, W + 40, gy1 - gy0); }
        c.drawImage(P0.near, -M + dx * 1.4, hz - M + dy + rise * 1.05, P0.near.width / D, P0.near.height / D);
      }
      // floodlights and canopy lights: bloom, flare as the camera tilts up, flash bulbs in the crowd
      c.globalCompositeOperation = "lighter";
      var pulse = 0.85 + 0.15 * Math.sin(t * 5.3);
      if (tp <= 0) for (i = 0; i < P0.lights.length; i++) { var L = P0.lights[i], q = (0.8 + 0.2 * Math.sin(t * 1.3 + i * 2)) * (1 + up * 0.9); glow(c, L[0] + dx * 0.5, L[1] + rise * 0.92, 150 * q, "150,255,200", 0.28 * Math.min(1.4, q)); c.fillStyle = "rgba(220,255,235," + 0.16 * q + ")"; c.fillRect(L[0] - W * 0.34 + dx * 0.5, L[1] + rise * 0.92 - 1, W * 0.68, 2); }
      var cOff = shy; for (i = 0; i < lights.length; i++) { var Q = lights[i], on = ss((up - 0.05) / 0.5) * (1 - tp * 0.4), ly = Q[1] + cOff; if (ly < -40 || ly > H + 60) continue; glow(c, Q[0], ly, 16 + 12 * on, "200,255,225", 0.2 + 0.55 * on * pulse); if (on > 0.2) { c.fillStyle = "rgba(235,255,245," + 0.28 * on * pulse + ")"; c.fillRect(Q[0] - W * 0.09, ly - 0.6, W * 0.18, 1.2); } }
      if (tp <= 0) for (i = 0; i < P0.flash.length; i++) { var q2 = P0.flash[i], a = Math.sin(t * (1.3 + q2[2] * 0.4) + q2[2] * 9) + (hitT > 0 ? 0.1 + 0.05 * Math.sin(t * 30 + i) : 0); if (a > 0.9) { var fa = Math.min(1, (a - 0.9) * 10), fx = q2[0] + dx * 0.5, fy = q2[1] + rise * 0.92; glow(c, fx, fy, 13 * q2[3], "255,255,255", 0.95 * fa); c.fillStyle = "rgba(255,255,255," + 0.5 * fa + ")"; c.fillRect(fx - 9 * q2[3], fy - 0.5, 18 * q2[3], 1); } }
      c.globalCompositeOperation = "source-over";
      // speed streaks while the camera tilts up
      if (up > 0.02 && up < 0.97 && tp <= 0) { c.fillStyle = "#9fe9c3"; for (i = 0; i < 18; i++) { var sx = (i * 53 + 17) % W, sy = ((i * 97 + tau * 900 * (0.6 + (i % 3) * 0.3)) % (H + 160)) - 80, sl = 30 + 90 * Math.sin(up * Math.PI); c.globalAlpha = Math.sin(up * Math.PI) * 0.5; c.fillRect(sx, sy, 1.4, sl); } c.globalAlpha = 1; }

      if (tp > 0) c.restore();
      // ---- the logo, in letters, bobbing; the ball knocks them loose
      var b = tau > 0 ? U.ballAt(tau) : null, B = b ? { x: b.x * sc, y: b.y * sc, A: b.A * sc } : null, all = letters.concat([lab]);
      for (i = 0; i < all.length; i++) {
        var Lt = all[i], X = Lt.x, Y = Lt.y + Math.sin(t * 2.2 - Lt.i * 0.45) * 1.3 + dy * 0.4 * (1 - ss(p / 0.7)), mx = X + Lt.cw / 2, my = Y + Lt.h / 2;
        if (Lt.hit < 0 && B && B.y - (16 + B.A * 0.5 * 0) * sc - B.A * 0.5 < my + Math.abs(mx - B.x) * 0.22) {
          Lt.hit = tau; var ax = mx - B.x, dd = Math.max(18 * sc, Math.abs(ax)); Lt.vx = (ax < 0 ? -1 : 1) * (70 * sc + 5200 * sc * sc / dd) * (0.8 + rr() * 0.4); Lt.vy = (-120 - rr() * 120) * sc; Lt.vr = (ax < 0 ? -1 : 1) * (5 + rr() * 8);
          spark(mx, my, 9, 90 * sc, ["#ffffff", "#7cf2a6", "#34d399"], 260 * sc, 0.7, 2.4 * sc); parts.push({ x: mx, y: my, vx: 0, vy: 0, g: 0, l: 0.25, m: 0.25, c: "rgba(255,255,255,.8)", s: 26 * sc });
        }
        if (Lt.hit >= 0) { Lt.vy += 620 * sc * dt; Lt.dx += Lt.vx * dt; Lt.dy += Lt.vy * dt; Lt.r += Lt.vr * dt; if (Lt.dy > H + 200) continue; c.save(); c.translate(mx + Lt.dx, my + Lt.dy); c.rotate(Lt.r); c.drawImage(Lt.c, -Lt.cw / 2, -Lt.h / 2, Lt.cw, Lt.h); c.restore(); }
        else c.drawImage(Lt.c, X, Y, Lt.cw, Lt.h);
      }

      // ---- tee, kicker, shadows (these ride the camera down with the field)
      if (tp <= 0) {
        var ty = tb.ty * sc + rise * 1.05, tx = tb.x * sc;
        c.save(); c.translate(tx, ty); c.scale(1, 0.16); glow(c, 0, 0, 120 * (tb.A * sc / 60 + 0.4), "0,8,4", 0.55); c.restore();
        if (tau < 0.1) {            // the kicking tee, knocked away on contact
          c.save(); c.translate(tx, ty - 8 * sc * 0.5); if (tau > 0) { c.translate(-4 * sc + tau * 150 * sc, -tau * 170 * sc + tau * tau * 430 * sc); c.rotate(tau * 14); }
          var tg = c.createLinearGradient(-12 * sc, 0, 12 * sc, 0); tg.addColorStop(0, "#f7a64a"); tg.addColorStop(0.5, "#ffd89a"); tg.addColorStop(1, "#c97a1c"); c.fillStyle = tg; c.strokeStyle = "#04140d"; c.lineWidth = 1.6; c.beginPath(); c.moveTo(-8 * sc, -5 * sc); c.lineTo(8 * sc, -5 * sc); c.lineTo(11 * sc, 6 * sc); c.lineTo(-11 * sc, 6 * sc); c.closePath(); c.fill(); c.stroke(); c.restore();
        }
        if (p >= T.t0 - 0.05) {     // the kicker
          var pose = poseAt(K, T, p), rt = cl((p - T.t0) / (T.c - T.t0 - 0.2), 0, 1), hipX = G.hip.x - (1 - rt) * (G.hip.x + 0.18 * S), baseY = G.ground - G.legL;
          var hy = baseY - pose.bob * S + rise * 1.05 , hx = hipX + (p > T.c ? Math.min(0.12 * S, (p - T.c) * 0.35 * S) : 0);
          c.save(); c.globalAlpha = 0.5; c.fillStyle = "rgba(2,8,6,.9)"; c.beginPath(); c.ellipse(hx + 0.04 * S, G.ground + rise * 1.05, S * 0.26, S * 0.035, 0, 0, TAU); c.fill(); c.globalAlpha = 1;
          athlete(c, { hx: hx, hy: hy, lean: pose.lean, tilt: pose.tilt, tn: pose.tn, kn: pose.kn, tf: pose.tf, kf: pose.kf, an: pose.an, en: pose.en, af: pose.af, ef: pose.ef }, S); c.restore();
          if (p < T.c && Math.random() < 0.4 && dt > 0 && p > T.t0 + 0.05) spark(hx + 0.05 * S, G.ground + rise * 1.05 - 3, 1, 40 * sc, ["#25a161", "#1c7d4d", "#145c36"], 260 * sc, 0.35, 1.6 * sc);
        }
      }

      // ---- the ball
      var bw2 = P0.G.bw, ang, A;
      if (tau <= 0) {
        var u = ss(p / 0.62), bobY = Math.sin(t * 1.5) * 6 * (1 - u), hero = { x: P0.G.bx - st0.dx * 0.7 * ease, y: P0.G.by + bobY - 8 }, tx2 = tb.x * sc, ty2 = tb.y * sc;
        var cx2 = lerp(hero.x, tx2, eio(p / 0.62)), cy2 = lerp(hero.y, ty2, eio(p / 0.62)); A = lerp(bw2 / 2, tb.A * sc, eio(p / 0.62));
        ang = lerp(-0.1, -1.62, eio(p / 0.62)) + (hitT > 0 ? 0.28 : 0);
        var sq = hitT > 0 ? 1 : 0; c.save(); c.translate(cx2, cy2); c.rotate(ang);
        var k0 = A * 2 / bw2; c.scale(k0 * (sq ? 0.9 : 1), k0 * (sq ? 1.12 : 1)); c.drawImage(P0.ballC, -P0.ballC.width / D / 2, -P0.ballC.height / D / 2, P0.ballC.width / D, P0.ballC.height / D); c.restore();
        P0.ballW = bw2;
      } else {
        P0.ballW = bw2; ang = -1.62 + U.tumble(tau) * 0.82;
        c.globalCompositeOperation = "lighter"; glow(c, B.x, B.y, B.A * 2.6, "120,255,190", 0.22); c.globalCompositeOperation = "source-over";
        if (tau < 2.2) for (i = 4; i > 0; i--) { var gb = U.ballAt(Math.max(0.01, tau - i * 0.026)); ballGhost({ x: gb.x * sc, y: gb.y * sc, A: gb.A * sc }, -1.62 + U.tumble(Math.max(0.01, tau - i * 0.026)) * 0.82, 0.13 + (4 - i) * 0.02); }
        ballGhost(B, ang, 1); launched = true;
      }

      // ---- effects: shock ring, flash, sparks, lens glints
      if (hitT > 0 && !hitFired) { hitFired = true; var fx0 = tb.x * sc - tb.A * sc * 0.3, fy0 = tb.y * sc + tb.A * sc * 0.3; spark(fx0, fy0, 40, 170 * sc, ["#25a161", "#1c7d4d", "#7cf2a6", "#f5c26b", "#ffffff"], 430 * sc, 0.9, 2.6 * sc); rings.push({ x: fx0, y: fy0, t0: p, r: 105 * sc, a: 0.55 }); }
      c.globalCompositeOperation = "lighter";
      for (i = rings.length - 1; i >= 0; i--) { var R = rings[i], ra = (p - R.t0) / 0.5; if (ra >= 1) { rings.splice(i, 1); continue; } c.strokeStyle = "rgba(200,255,225," + R.a * (1 - ra) + ")"; c.lineWidth = 4 * (1 - ra) + 0.6; c.beginPath(); c.arc(R.x, R.y, R.r * eo(ra), 0, TAU); c.stroke(); }
      if (hitT > 0 && hitT < 0.3) { var q3 = hitT / 0.3, hx2 = tb.x * sc - tb.A * sc * 0.3, hy2 = tb.y * sc + tb.A * sc * 0.3; glow(c, hx2, hy2, 190 * sc * (0.5 + q3), "255,244,210", 0.9 * (1 - q3)); c.strokeStyle = "rgba(255,255,255," + 0.7 * (1 - q3) + ")"; c.lineWidth = 2; for (i = 0; i < 14; i++) { var aa = i / 14 * TAU + 0.2, r1 = 30 * sc * (0.3 + q3), r2 = r1 + (60 + (i % 3) * 50) * sc * (1 - q3 * 0.4); c.beginPath(); c.moveTo(hx2 + Math.cos(aa) * r1, hy2 + Math.sin(aa) * r1); c.lineTo(hx2 + Math.cos(aa) * r2, hy2 + Math.sin(aa) * r2); c.stroke(); } }
      c.globalCompositeOperation = "source-over";
      for (i = parts.length - 1; i >= 0; i--) { var m = parts[i]; m.l -= dt; if (m.l <= 0) { parts.splice(i, 1); continue; } m.vy += m.g * dt; m.x += m.vx * dt; m.y += m.vy * dt; c.globalAlpha = Math.min(1, m.l / m.m * 2); c.fillStyle = m.c; c.beginPath(); c.arc(m.x, m.y + (tau > 0 && tp <= 0 ? rise * 0.2 : 0), m.s, 0, TAU); c.fill(); }
      c.globalAlpha = 1; c.restore();
      if (hitT > 0 && hitT < 0.1) { c.globalAlpha = 0.45 * (1 - hitT / 0.1); c.fillStyle = "#fff"; c.fillRect(0, 0, W, H); c.globalAlpha = 1; }
      // ---- broadcast framing: a TV lower-third, then the vignette
      var ly1 = ss((p - 0.15) / 0.3) * (1 - ss((p - 1.35) / 0.3));
      if (ly1 > 0.01 && tp <= 0) { var bx0 = -260 * (1 - ly1) + 14, by0 = H - 84, bwid = Math.min(W - 28, 250); c.save(); c.globalAlpha = ly1; c.translate(bx0, by0); c.fillStyle = "#04140d"; c.beginPath(); c.moveTo(8, 0); c.lineTo(bwid + 8, 0); c.lineTo(bwid, 44); c.lineTo(0, 44); c.closePath(); c.fill(); var lg = c.createLinearGradient(0, 0, 0, 44); lg.addColorStop(0, "#9ff5bf"); lg.addColorStop(1, "#34d399"); c.fillStyle = lg; c.fillRect(0, 0, 64, 44); c.fillStyle = "#04140d"; c.font = "italic 900 24px " + F; c.textBaseline = "middle"; c.fillText("LIVE", 11, 23); c.fillStyle = "#fff"; c.font = "italic 900 26px " + F; c.fillText("KICKOFF", 78, 23); c.fillStyle = "#7cf2a6"; c.font = "700 13px " + F; c.textAlign = "right"; c.fillText("THE DAILY DRIVE", bwid - 12, 23); c.restore(); }
      var v = c.createRadialGradient(W / 2, H * 0.5, Math.min(W, H) * 0.35, W / 2, H * 0.5, Math.max(W, H) * 0.85); v.addColorStop(0, "rgba(2,6,14,0)"); v.addColorStop(1, "rgba(2,6,14,.6)"); c.fillStyle = v; c.fillRect(0, 0, W, H);
    }
    return { draw: draw, layout: function () { G = null; letters = []; }, remove: function () { cv.remove(); } };
  }
  window.DDKickHD = { mount: mount, _: { athlete: athlete, keys: keys, poseAt: poseAt, runPose: runPose } };
})();
