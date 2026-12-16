/* The Daily Drive: the Team Vault, high-resolution look (owner 2026-12-16: the vault was still pixel art).
   play-vault.js keeps the data, the cast and the timing (cast, plan); this file only changes how a moment is drawn: smooth vector athletes from the
   same HD artwork as the field (DDFieldHD.draw), curved tiered stands, lit turf with grain, a glowing ball with a trail, soft sparks and confetti,
   and a broadcast INSTANT REPLAY frame. Canvas 2D at the device ratio, no images. Exposes window.DDVaultHD.makeScene; play-vault.js falls back to
   its pixel scene when this file or DDFieldHD is missing. */
(function () {
  "use strict";
  var TAU = Math.PI * 2, PX = 2.55, PY = 3.7, LOW_W = 150, SK = ["#f1c9a5", "#d9a273", "#b07a4f", "#8a5a3a", "#5e3b26"];
  var FONT = '"Barlow Condensed","Roboto Condensed","Arial Narrow","Helvetica Neue",Arial,sans-serif';
  var LABEL = { 4: "CHUNK PLAY", 5: "BOMB", 6: "HIGHLIGHT REEL" };
  function clamp(v, a, b) { return v < a ? a : v > b ? b : v; }
  function sst(v) { v = clamp(v, 0, 1); return v * v * (3 - 2 * v); }
  function rgb(h) { h = String(h || "#888888").replace("#", ""); if (h.length === 3) h = h.replace(/./g, "$&$&"); var n = parseInt(h, 16) || 0; return [(n >> 16) & 255, (n >> 8) & 255, n & 255]; }
  function lum(h) { var c = rgb(h); return (0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]) / 255; }
  function shade(h, k) { var c = rgb(h); return "rgb(" + Math.min(255, Math.round(c[0] * k)) + "," + Math.min(255, Math.round(c[1] * k)) + "," + Math.min(255, Math.round(c[2] * k)) + ")"; }
  function rgba(h, a) { var c = rgb(h); return "rgba(" + c[0] + "," + c[1] + "," + c[2] + "," + a + ")"; }
  function mk(w, h, dpr) { var c = document.createElement("canvas"); c.width = Math.max(1, Math.round(w * dpr)); c.height = Math.max(1, Math.round(h * dpr)); var x = c.getContext("2d"); x.scale(dpr, dpr); return { c: c, x: x }; }
  function seeded(n) { var s = n || 7; return function () { s = (s * 16807) % 2147483647; return s / 2147483647; }; }
  function tiled(g, cv, dpr) { var p = g.createPattern(cv, "repeat"); if (p && p.setTransform && window.DOMMatrix) p.setTransform(new DOMMatrix([1 / dpr, 0, 0, 1 / dpr, 0, 0])); return p; }
  function pos(pos2) { return { OL: "ol", DL: "dl", LB: "lb", CB: "cb", S: "cb", WR: "wr", TE: "te", RB: "rb", FB: "rb", QB: "qb" }[pos2] || "wr"; }

  function makeScene(m, cv, uni, api) {
    var FH = window.DDFieldHD;
    if (!FH || !FH.draw || !FH.bowl || !FH.bars) return null;
    var dpr = Math.min(2.5, Math.max(1, window.devicePixelRatio || 1)), W = cv.clientWidth || 390, H = cv.clientHeight || 700, S = W / LOW_W, ppx = PX * S, ppy = PY * S, u = clamp(W / 390, 0.8, 1.3);
    cv.width = Math.round(W * dpr); cv.height = Math.round(H * dpr); cv.style.imageRendering = "auto";
    var g = cv.getContext("2d"), team = api.cast(m), pl = api.plan(m, team.target), T = pl.T, cam = 0, home = uni[m.team], away = uni[m.opp], tier = m.tier, cfg = api.PACE[tier], hash = api.hash;
    var col = api.COLOR[tier], year = String(m.iso_date).slice(0, 4), kSize = 1.28 * u, standH = 0, wallH = 14 * u, i;
    var accent = home.trim && lum(home.trim) > 0.18 ? home.trim : home.num;
    var HG = [home.helmet, away.helmet], ENV = { TU: null, HG: HG, font: FONT };
    function uni2(c) {
      var l = lum(c.num);
      return { jersey: c.jersey, trim: c.trim, pants: c.pants, sock: c.jersey, num: c.num, glove: "#ffffff", nstroke: l > 0.55 ? "rgba(0,0,0,0.85)" : "rgba(255,255,255,0.9)", stripe: c.stripe || c.trim };
    }
    ENV.TU = { o: uni2(home), d: uni2(away) };

    // ---- the baked layers: stands + wall + scoreboard, the side crowd, turf grain, vignette
    var rr = seeded(11), crowdH = Math.round(H * 0.34), skyH = Math.round(H * 0.28), B, b, x, y, j;
    standH = crowdH + skyH; B = mk(W, standH, dpr); b = B.x;
    var skg = b.createLinearGradient(0, 0, 0, skyH); skg.addColorStop(0, "#04060d"); skg.addColorStop(1, "#0c1424"); b.fillStyle = skg; b.fillRect(0, 0, W, skyH + 2);
    for (i = 0; i < 26; i++) { var st = hash("star" + i); b.fillStyle = "rgba(255,255,255," + (0.25 + (st % 5) * 0.1) + ")"; b.beginPath(); b.arc(st % W, (st >>> 9) % Math.max(1, skyH - 40 * u), 0.5 + (st % 3) * 0.3, 0, TAU); b.fill(); }
    var CR = mk(W, crowdH, dpr); FH.bowl(CR.x, W, crowdH, wallH, u, rr, [rgb(home.jersey).join(","), "125,135,158", "255,205,140"], accent); b.drawImage(CR.c, 0, skyH, W, crowdH);
    var bw = W / 8;
    b.font = "800 " + (8.6 * u).toFixed(1) + "px " + FONT; b.textAlign = "center"; b.textBaseline = "middle";
    for (j = 0; j < 8; j++) {
      var lg = b.createLinearGradient(0, standH - wallH, 0, standH), lit = j % 2;
      lg.addColorStop(0, lit ? shade(home.jersey, 1.15) : "#1a2438"); lg.addColorStop(1, lit ? shade(home.jersey, 0.55) : "#090e19");
      b.fillStyle = lg; b.fillRect(j * bw, standH - wallH, bw + 1, wallH);
      b.fillStyle = lit ? home.num : "rgba(235,242,255,0.88)"; b.fillText(j % 4 === 1 ? m.team : j % 2 ? "LINEUP LAB" : j % 4 === 0 ? "DAILY DRIVE" : "THE VAULT", j * bw + bw / 2, standH - wallH / 2 + 0.5);
      b.fillStyle = "rgba(255,255,255,0.22)"; b.fillRect(j * bw, standH - wallH, bw, 1);
      b.fillStyle = "rgba(0,0,0,0.35)"; b.fillRect(j * bw, standH - wallH, 1, wallH);
    }
    [0.09, 0.91].forEach(function (fxp) {                                                    // light towers: a pole and a bank of lamps
      var lx = W * fxp, ly = skyH - 20 * u; b.fillStyle = "#2a3550"; b.fillRect(lx - 1.1 * u, ly, 2.2 * u, 22 * u);
      var bgr = b.createLinearGradient(0, ly - 26 * u, 0, ly); bgr.addColorStop(0, "#3a4666"); bgr.addColorStop(1, "#1d2740"); b.fillStyle = bgr;
      if (b.roundRect) { b.beginPath(); b.roundRect(lx - 12 * u, ly - 24 * u, 24 * u, 22 * u, 2.5 * u); b.fill(); } else b.fillRect(lx - 12 * u, ly - 24 * u, 24 * u, 22 * u);
      for (var r2 = 0; r2 < 3; r2++) for (var c2 = 0; c2 < 4; c2++) { b.fillStyle = "#fff6d2"; b.beginPath(); b.arc(lx - 8.4 * u + c2 * 5.6 * u, ly - 20 * u + r2 * 6.6 * u, 1.9 * u, 0, TAU); b.fill(); }
    });
    var sbW = 98 * u, sbH = 38 * u, sbX = (W - sbW) / 2, sbY = skyH - sbH - 8 * u;           // the video board on its pole
    b.fillStyle = "#26324a"; b.fillRect(W / 2 - 2 * u, sbY + sbH, 4 * u, 9 * u);
    b.save(); b.shadowColor = rgba(accent, 0.6); b.shadowBlur = 14 * u;
    var sg = b.createLinearGradient(0, sbY, 0, sbY + sbH); sg.addColorStop(0, "#1a2236"); sg.addColorStop(1, "#05070d"); b.fillStyle = sg;
    if (b.roundRect) { b.beginPath(); b.roundRect(sbX, sbY, sbW, sbH, 5 * u); b.fill(); } else b.fillRect(sbX, sbY, sbW, sbH); b.restore();
    b.fillStyle = home.jersey; b.fillRect(sbX + 5 * u, sbY + 4 * u, sbW - 10 * u, 2.6 * u);
    b.font = "800 italic " + (24 * u).toFixed(1) + "px " + FONT; b.fillStyle = "#ffd84d"; b.shadowColor = "rgba(255,216,77,0.7)"; b.shadowBlur = 8 * u; b.fillText(year, W / 2, sbY + sbH * 0.62); b.shadowBlur = 0;
    b.globalCompositeOperation = "lighter";                                                  // stadium lights
    [[0.09, 0.0, 0.6], [0.91, 0.0, 0.6], [0.3, 0.0, 0.3], [0.7, 0.0, 0.3]].forEach(function (p, ix) {
      var lx = W * p[0], ly = ix < 2 ? skyH - 20 * u : 0, rd = Math.min(W, standH) * p[2], lgr = b.createRadialGradient(lx, ly, 0, lx, ly, rd);
      lgr.addColorStop(0, "rgba(215,235,255,0.55)"); lgr.addColorStop(0.16, "rgba(150,200,255,0.16)"); lgr.addColorStop(1, "rgba(80,140,255,0)"); b.fillStyle = lgr; b.fillRect(0, 0, W, standH);
    });
    b.globalCompositeOperation = "source-over";
    var standCv = B.c, rs = seeded(23), SC = mk(96, 96, dpr), sc = SC.x, d2;
    sc.fillStyle = "#0a101e"; sc.fillRect(0, 0, 96, 96);
    for (y = 4; y < 96; y += 7.5) for (x = rs() * 6; x < 96; x += 6.2 + rs() * 1.6) {
      d2 = 3.1 + rs() * 0.9; var q = rs(), cc = q < 0.5 ? rgb(home.jersey) : q < 0.7 ? [125, 135, 158] : q < 0.85 ? [255, 205, 140] : [235, 240, 255];
      FH.fan(sc, x, y, d2, "rgba(" + cc.join(",") + "," + (0.35 + rs() * 0.4).toFixed(2) + ")", "rgba(255,226,196," + (0.35 + rs() * 0.35).toFixed(2) + ")");
    }
    var sidePat = tiled(g, SC.c, dpr), GR = mk(128, 128, dpr), gx = GR.x;
    for (i = 0; i < 520; i++) { gx.fillStyle = rs() > 0.5 ? "rgba(255,255,255,0.05)" : "rgba(0,18,8,0.1)"; gx.fillRect(rs() * 128, rs() * 128, 0.7, 1.2 + rs() * 2.6); }
    var grainPat = tiled(g, GR.c, dpr), VG = mk(W, H, dpr), vx = VG.x, vg = vx.createRadialGradient(W / 2, H * 0.5, Math.min(W, H) * 0.36, W / 2, H * 0.5, Math.max(W, H) * 0.78);
    vg.addColorStop(0, "rgba(0,0,0,0)"); vg.addColorStop(1, "rgba(0,0,0,0.55)"); vx.fillStyle = vg; vx.fillRect(0, 0, W, H);

    // ---- sparks and confetti (deterministic)
    var sparks = [], conf = [], cols = [home.jersey, home.trim, home.helmet, "#ffffff", col];
    for (i = 0; i < cfg.sparks; i++) {
      var a = hash("a" + i) / 4294967295 * TAU, sp = 30 + (hash("s" + i) % 90);
      sparks.push({ vx: Math.cos(a) * sp, vy: Math.sin(a) * sp - 34, c: cols[i % cols.length], z: 0.7 + (hash("z" + i) % 3) * 0.55, life: 0.6 + (hash("l" + i) % 70) / 100 });
    }
    if (m.td) for (i = 0; i < 46; i++) conf.push({ x: (hash("cx" + i) % 1000) / 1000 * W, v: 70 + (hash("cv" + i) % 90), r: (hash("cr" + i) % 628) / 100, c: cols[i % cols.length], w: 3 + (hash("cw" + i) % 3), d: 0.15 + (hash("cd" + i) % 60) / 100 });

    // ---- the cast
    var ents = team.all.map(function (e, n) {
      return { src: e, team: e.t, k: e.key === "qb" ? "qb" : "", back: e.t === "o", t: e.key === "qb" ? "qb" : pos(e.g), skin: SK[hash("sk" + n + e.t) % SK.length], phase: 0, run: false, amp: 1, cr: 0, z: 0, rot: 0, sxs: 1, sys: 1, tapL: 0, tapR: 0, n: e.n == null ? "" : e.n };
    });
    var HDS = [0, 0, 0, 0];
    function sx(v) { return W / 2 + v * ppx; }
    function sy(v) { return H * 0.58 - (v - cam) * ppy; }
    function sflash(x0, x1, y0, y1, t) {
      if (x1 <= x0 || y1 <= y0) return;
      var tick = Math.floor(t * 9), k, h, px, py, r;
      for (k = 0; k < 22; k++) {
        h = hash(tick + ":" + k + ":" + x0); px = x0 + h % (x1 - x0); py = y0 + (h >>> 8) % (y1 - y0); r = 1.1 * u + (h & 3) * 0.5 * u;
        var fg = g.createRadialGradient(px, py, 0, px, py, r * 3.2); fg.addColorStop(0, "rgba(255,255,255,0.95)"); fg.addColorStop(0.3, "rgba(220,235,255,0.35)"); fg.addColorStop(1, "rgba(220,235,255,0)"); g.fillStyle = fg; g.fillRect(px - r * 3.2, py - r * 3.2, r * 6.4, r * 6.4);
      }
    }
    function ball(b2, t) {              // a leather ball with stitching, seen from the side
      var bx = sx(b2.x), by = sy(b2.y), fly = by - b2.h * S, ang = -0.5 + Math.sin(t * 14) * 0.12;
      if (b2.h > 8.5) { g.fillStyle = "rgba(0,0,0,0.32)"; g.beginPath(); g.ellipse(bx, by, 5 * u, 1.7 * u, 0, 0, TAU); g.fill(); }
      g.save(); g.translate(bx, fly); g.rotate(ang);
      var bg = g.createLinearGradient(0, -3.6 * u, 0, 3.6 * u); bg.addColorStop(0, "#c87a3c"); bg.addColorStop(0.55, "#8a4720"); bg.addColorStop(1, "#4d2410");
      g.beginPath(); g.ellipse(0, 0, 6.2 * u, 3.7 * u, 0, 0, TAU); g.fillStyle = "rgba(10,4,0,0.55)"; g.fill();
      g.beginPath(); g.ellipse(0, 0, 5.7 * u, 3.3 * u, 0, 0, TAU); g.fillStyle = bg; g.fill();
      g.strokeStyle = "rgba(255,255,255,0.92)"; g.lineWidth = 0.7 * u; g.beginPath(); g.moveTo(-1.9 * u, -3 * u); g.quadraticCurveTo(-2.8 * u, 0, -1.9 * u, 3 * u); g.moveTo(1.9 * u, -3 * u); g.quadraticCurveTo(2.8 * u, 0, 1.9 * u, 3 * u); g.stroke();
      g.lineWidth = 0.6 * u; g.beginPath(); g.moveTo(-1.5 * u, 0); g.lineTo(1.5 * u, 0); g.stroke();
      g.fillStyle = "rgba(255,255,255,0.28)"; g.beginPath(); g.ellipse(-1.2 * u, -1.5 * u, 2.6 * u, 0.8 * u, 0, 0, TAU); g.fill();
      g.restore();
    }

    return {
      T: T, hd: true,
      draw: function (t, opts) {
        opts = opts || {};
        var b2 = pl.ball(t), hit = t >= T.hit, age = t - T.hit, hot = hit && tier >= 5, k, p, e, now = performance.now();
        cam = Math.min(b2.y + 1, 98);
        var shake = hit && age < 0.26 && tier >= 5 ? Math.sin(age * 70) * (tier === 6 ? 2.4 : 1.2) : 0;
        g.setTransform(dpr, 0, 0, dpr, 0, 0); g.clearRect(0, 0, W, H);
        if (opts.zoom) { var fx = sx(b2.x), fy = sy(b2.y) - 6 * S; g.setTransform(dpr * 2, 0, 0, dpr * 2, dpr * (W / 2 - fx * 2), dpr * (H * 0.46 - fy * 2)); }
        else if (shake) g.setTransform(dpr, 0, 0, dpr, dpr * shake, 0);
        g.fillStyle = "#07110c"; g.fillRect(-W, -H, 3 * W, 3 * H);
        // stands
        var wallY = Math.round(sy(112)), edgeL = sx(-26.6), edgeR = sx(26.6), fieldTop = Math.max(-H, wallY);
        var tg = g.createLinearGradient(0, wallY - standH, 0, wallY - standH + 40); tg.addColorStop(0, "#03050b"); tg.addColorStop(1, "#03050b"); g.fillStyle = tg; g.fillRect(-W, -H, 3 * W, wallY - standH + H + 1);
        g.drawImage(standCv, 0, wallY - standH, W, standH); if (opts.zoom || shake) { g.drawImage(standCv, -W, wallY - standH, W, standH); g.drawImage(standCv, W, wallY - standH, W, standH); }
        if (hot) sflash(0, W, Math.max(0, wallY - crowdH), wallY - wallH, t);
        // side crowd, then the sideline wall and boards
        g.save(); g.translate(0, (cam * ppy) % 96); g.fillStyle = sidePat; g.fillRect(-W, fieldTop - 96, edgeL + W, H * 2 + 96); g.fillRect(edgeR, fieldTop - 96, W + W, H * 2 + 96); g.restore();
        var shL = g.createLinearGradient(edgeL - 14 * u, 0, edgeL, 0), shR = g.createLinearGradient(edgeR, 0, edgeR + 14 * u, 0);
        shL.addColorStop(0, "rgba(4,8,16,0.2)"); shL.addColorStop(1, "rgba(4,8,16,0.92)"); shR.addColorStop(0, "rgba(4,8,16,0.92)"); shR.addColorStop(1, "rgba(4,8,16,0.2)");
        g.fillStyle = shL; g.fillRect(edgeL - 14 * u, fieldTop, 14 * u, H * 2); g.fillStyle = shR; g.fillRect(edgeR, fieldTop, 14 * u, H * 2);
        if (hot) { sflash(0, edgeL, Math.max(0, fieldTop), H, t); sflash(edgeR, W, Math.max(0, fieldTop), H, t + 0.5); }
        // turf: 5-yard mowing stripes, each lit from the lights
        var top = cam + H * 0.58 / ppy + 2, bot = cam - H * 0.42 / ppy - 2, yd, wide = edgeR - edgeL;
        for (yd = Math.floor(bot / 5) * 5; yd < top; yd += 5) {
          if (yd < 0 || yd >= 100) continue;
          var y0 = sy(yd + 5), hh = 5 * ppy + 1, tgr = g.createLinearGradient(0, y0, 0, y0 + hh), odd = (yd / 5) & 1;
          tgr.addColorStop(0, odd ? "#23883f" : "#1d7a37"); tgr.addColorStop(1, odd ? "#1a7234" : "#166a2f"); g.fillStyle = tgr; g.fillRect(edgeL, y0, wide, hh);
        }
        g.fillStyle = grainPat; g.globalAlpha = 0.9; g.fillRect(edgeL, Math.max(-H, sy(110)), wide, H * 3); g.globalAlpha = 1;
        var lg2 = g.createRadialGradient(W / 2, H * 0.55, 0, W / 2, H * 0.55, H * 0.6); lg2.addColorStop(0, "rgba(255,255,230,0.1)"); lg2.addColorStop(1, "rgba(255,255,230,0)"); g.fillStyle = lg2; g.fillRect(edgeL, Math.max(-H, sy(110)), wide, H * 3);
        g.lineCap = "butt";
        for (yd = Math.floor(bot / 5) * 5; yd < top; yd += 5) {
          if (yd < 0 || yd > 100) continue;
          g.strokeStyle = "rgba(255,255,255," + (yd === 0 || yd === 100 ? 0.95 : 0.7) + ")"; g.lineWidth = Math.max(1, (yd === 0 || yd === 100 ? 0.9 : 0.5) * S); g.beginPath(); g.moveTo(edgeL, Math.round(sy(yd)) + 0.5); g.lineTo(edgeR, Math.round(sy(yd)) + 0.5); g.stroke();
          if (yd % 10 === 0 && yd > 0 && yd < 100) {
            var nn = yd <= 50 ? yd : 100 - yd; g.font = "800 " + (7.2 * S).toFixed(1) + "px " + FONT; g.textAlign = "center"; g.textBaseline = "middle"; g.fillStyle = "rgba(255,255,255,0.5)";
            g.fillText(String(nn), sx(-18), sy(yd) + 5.6 * S); g.fillText(String(nn), sx(18), sy(yd) + 5.6 * S);
          }
        }
        g.strokeStyle = "rgba(255,255,255,0.42)"; g.lineWidth = Math.max(0.8, 0.3 * S); g.beginPath();
        for (yd = Math.max(1, Math.floor(bot)); yd < Math.min(100, top); yd++) { if (yd % 5 === 0) continue; var hy = Math.round(sy(yd)) + 0.5; g.moveTo(sx(-3.4), hy); g.lineTo(sx(-2.7), hy); g.moveTo(sx(2.7), hy); g.lineTo(sx(3.4), hy); }
        g.stroke();
        if (top > 100) {                                                                       // the end zone and the goal post
          var ez0 = sy(110), ez1 = sy(100), eg = g.createLinearGradient(0, ez0, 0, ez1); eg.addColorStop(0, shade(home.jersey, 0.78)); eg.addColorStop(1, shade(home.jersey, 1.08));
          g.fillStyle = eg; g.fillRect(edgeL, ez0, wide, ez1 - ez0);
          g.save(); g.beginPath(); g.rect(edgeL, ez0, wide, ez1 - ez0); g.clip(); g.strokeStyle = "rgba(255,255,255,0.12)"; g.lineWidth = 4.5 * S; g.beginPath();
          for (j = -4; j < 16; j++) { g.moveTo(edgeL + j * 6.5 * S, ez0 + (ez1 - ez0)); g.lineTo(edgeL + j * 6.5 * S + 9 * S, ez0); } g.stroke(); g.restore();
          g.font = "800 italic " + (15 * S).toFixed(1) + "px " + FONT; g.textAlign = "center"; g.textBaseline = "middle"; g.lineJoin = "round"; g.lineWidth = 2.4 * S; g.strokeStyle = rgba(home.jersey, 0.8); g.strokeText(m.team, W / 2, (ez0 + ez1) / 2 + 1.5 * S); g.fillStyle = rgba(home.num, 0.55); g.fillText(m.team, W / 2, (ez0 + ez1) / 2 + 1.5 * S);
          g.strokeStyle = "rgba(255,255,255,0.95)"; g.lineWidth = Math.max(1.4, 0.9 * S); g.beginPath(); g.moveTo(edgeL, ez1); g.lineTo(edgeR, ez1); g.moveTo(edgeL, ez0); g.lineTo(edgeR, ez0); g.stroke();
          g.save(); g.strokeStyle = "#ffd84d"; g.shadowColor = "rgba(255,216,77,0.75)"; g.shadowBlur = 7 * u; g.lineWidth = 0.9 * S; g.lineCap = "round"; g.lineJoin = "round";
          g.beginPath(); g.moveTo(W / 2, ez0 + 1 * S); g.lineTo(W / 2, ez0 - 5.2 * S); g.moveTo(sx(-3.1), ez0 - 5.2 * S); g.lineTo(sx(3.1), ez0 - 5.2 * S); g.moveTo(sx(-3.1), ez0 - 5.2 * S); g.lineTo(sx(-3.1), ez0 - 14 * S); g.moveTo(sx(3.1), ez0 - 5.2 * S); g.lineTo(sx(3.1), ez0 - 14 * S); g.stroke(); g.restore();
        }
        var ft = Math.max(-H, Math.round(sy(110)));
        g.strokeStyle = "rgba(233,238,242,0.95)"; g.lineWidth = Math.max(1.4, 0.8 * S); g.beginPath(); g.moveTo(edgeL, ft); g.lineTo(edgeL, H * 3); g.moveTo(edgeR, ft); g.lineTo(edgeR, H * 3); g.stroke();
        g.save(); g.shadowColor = "rgba(74,168,255,0.85)"; g.shadowBlur = 6 * u; g.strokeStyle = "#4aa8ff"; g.lineWidth = Math.max(1.5, 0.7 * S); g.beginPath(); g.moveTo(edgeL, Math.round(sy(pl.los)) + 0.5); g.lineTo(edgeR, Math.round(sy(pl.los)) + 0.5); g.stroke(); g.restore();

        // the players, far to near; the key players stand in a soft ring of the play's color
        var list = ents.map(function (en) { return { e: en, p: placeFor(en, t) }; });
        list.sort(function (a2, c2) { return c2.p.y - a2.p.y; });
        list.forEach(function (r) { if (r.e.src.key) { var rx = sx(r.p.x), ry = sy(r.p.y), pulse = 1 + 0.06 * Math.sin(t * 8); g.save(); g.translate(rx, ry); g.scale(1, 0.34); var rg = g.createRadialGradient(0, 0, 3 * u, 0, 0, 13 * u * pulse); rg.addColorStop(0, rgba(col, 0)); rg.addColorStop(0.7, rgba(col, 0.4)); rg.addColorStop(1, rgba(col, 0)); g.fillStyle = rg; g.beginPath(); g.arc(0, 0, 13 * u * pulse, 0, TAU); g.fill(); g.strokeStyle = rgba(col, 0.9); g.lineWidth = 1.3 * u / 0.34 * 0.34; g.beginPath(); g.arc(0, 0, 9 * u, 0, TAU); g.stroke(); g.restore(); } });
        list.forEach(function (r) { pose(r.e, r.p, t); FH.draw(g, r.e, sx(r.p.x), sy(r.p.y), kSize, HDS, ENV); });
        // the ball: a short trail in the play's color while it is thrown
        if (m.kind === "pass" && t > T.go && t < T.hit + 0.12) for (k = 7; k >= 1; k--) { var tb = pl.ball(Math.max(T.go, t - k * 0.035)); g.fillStyle = rgba(col, 0.34 * (1 - k / 8)); g.beginPath(); g.arc(sx(tb.x), sy(tb.y) - tb.h * S, (3.2 - k * 0.3) * u, 0, TAU); g.fill(); }
        ball(b2, t);
        // the hit: a shock ring, soft sparks and (on a touchdown) confetti
        if (hit && tier >= 5 && age < 0.55) { var ra = age / 0.55, rcx = sx(b2.x), rcy = sy(b2.y); g.save(); g.translate(rcx, rcy); g.scale(1, 0.4); g.strokeStyle = rgba(col, 0.8 * (1 - ra)); g.lineWidth = 2.4 * u * (1 - ra) + 0.6; g.beginPath(); g.arc(0, 0, (8 + ra * 60) * u, 0, TAU); g.stroke(); g.restore(); }
        if (hit && age < 1.5 && (m.td || tier >= 5)) {
          var ox = sx(b2.x), oy = sy(b2.y) - 9 * S; g.save(); g.globalCompositeOperation = "lighter";
          sparks.forEach(function (s2) {
            if (age >= s2.life) return; var al = 1 - age / s2.life, px = ox + s2.vx * age * S, py = oy + (s2.vy * age + 62 * age * age) * S, rd = s2.z * S * 0.7;
            g.globalAlpha = al; g.fillStyle = s2.c; g.beginPath(); g.arc(px, py, rd, 0, TAU); g.fill();
            g.globalAlpha = al * 0.28; g.beginPath(); g.arc(px, py, rd * 2.6, 0, TAU); g.fill();
          });
          g.restore();
        }
        if (conf.length && hit && age > conf[0].d - 0.15) conf.forEach(function (c2) {
          var ca = age - c2.d; if (ca < 0 || ca > 3) return; g.save(); g.globalAlpha = Math.min(1, (3 - ca) * 1.4); g.translate(c2.x + Math.sin(ca * 3 + c2.r) * 12 * u, -10 + ca * c2.v * 1.5 * u); g.rotate(c2.r + ca * 5); g.scale(1, Math.cos(ca * 7 + c2.r));
          g.fillStyle = c2.c; g.fillRect(-c2.w * u / 2, -c2.w * u / 4, c2.w * u, c2.w * u / 2); g.restore();
        });
        g.setTransform(dpr, 0, 0, dpr, 0, 0);
        g.drawImage(VG.c, 0, 0, W, H);
        if (hit && age < 0.3 && tier >= 5) { g.fillStyle = "rgba(255,255,255," + ((0.3 - age) * (tier === 6 ? 1.5 : 0.8)).toFixed(2) + ")"; g.fillRect(0, 0, W, H); }
        // the replay frame: letterbox, one clean broadcast bug
        var rb = 0;
        if (opts.zoom) { this.rt = this.rt || now; this.rl = now; rb = sst((now - this.rt) / 260); } else if (this.rl) { rb = 1 - sst((now - this.rl) / 260); if (rb <= 0) { this.rl = 0; this.rt = 0; } }
        if (rb > 0.01) FH.bars(g, { size: function () { return [W, H, dpr]; }, L: { u: u }, S: { bars: rb }, font: FONT }, rb, { color: col, label: LABEL[tier] });
      },
      count: team.all.length
    };

    function ease(v) { return sst(v); }
    function lerp(x0, x1, v) { return x0 + (x1 - x0) * v; }
    function out(v) { v = clamp(v, 0, 1); return 1 - (1 - v) * (1 - v) * (1 - v); }
    function placeFor(en, t) {          // the same movement rules as the pixel scene (positions in yards)
      var e = en.src;
      if (e.key === "qb") return pl.qb(t);
      if (e.key === "target") return pl.target(t);
      var s = ease((t - T.snap) / 0.5), los = pl.los, pass = m.kind !== "run", dir = e.x0 > 0 ? -1 : 1;
      if (e.t === "o") {
        if (e.g === "OL") return { x: e.x0 + Math.sin(t * 6 + e.x0) * 0.18 * s, y: los + e.y0 + (pass ? -1.2 : 1.3) * s };
        if (e.g === "WR" || (e.g === "TE" && pass)) return { x: e.x0 + dir * 2.4 * ease((t - T.snap - 0.35) / 0.8), y: los + e.y0 + ease((t - T.snap) / 1.4) * (e.g === "WR" ? 14 : 6) };
        return { x: e.x0 * (1 - s * 0.3), y: los + e.y0 + s * 2.6 };
      }
      var b3 = pl.ball(t), q = pl.qb(t), chase = ease((t - T.hit + 0.5) / 0.9), base, reach = e.g === "DL" ? 0.25 : 0.84;
      if (e.g === "DL") base = { x: e.x0 + (q.x - e.x0) * 0.22 * s, y: los + e.y0 - 1.7 * s };
      else if (e.g === "LB") base = { x: e.x0, y: los + e.y0 + (pass ? 3 : -1.6) * s };
      else base = { x: e.x0 + dir * 1.4 * s, y: los + e.y0 + (pass ? 6 : -1) * s };
      return { x: lerp(base.x, b3.x + e.x0 * 0.13, chase * reach), y: lerp(base.y, b3.y + e.y0 * 0.12 - 0.5, chase * reach) };
    }
    function pose(en, p, t) {
      var src = en.src, running = t > T.snap && src.g !== "OL" && src.g !== "DL" && (src.key !== "target" || t < T.end - 0.12), line = src.g === "OL" || src.g === "DL";
      en.run = running; en.phase = t * 13 + p.x * 2.2; en.amp = 1; en.cr = line && t < T.snap + 0.1 ? 1 : 0; en.z = src.key === "target" ? pl.jump(t) * S / kSize : 0;
      var s = running ? Math.sin(en.phase) : 0, lx = -8.2, ly = -10.8 - s * 3.8, rx = 8.2, ry = -10.8 + s * 3.8;
      if (line && t < T.snap + 0.1) { lx = -5.6; ly = -7; rx = 5.6; ry = -7; }
      else if (line) { lx = -4.6; ly = -15; rx = 4.6; ry = -15; }
      if (src.key === "qb") { if (t < T.go) { lx = -2.6; ly = -14; rx = 2.8; ry = -14.2; } else if (t < T.go + 0.45) { var q = (t - T.go) / 0.45; rx = 3 + 4.4 * sst(q); ry = -14 - 24 * sst(q); lx = -2.6 - 5 * sst(q); ly = -14 - 8 * sst(q); } }
      if (src.key === "target") {
        if (m.kind === "pass" && t > T.hit - 0.4 && t < T.hit + 0.08) { var w = sst((t - T.hit + 0.4) / 0.32); lx = -3.4 + (1 - w) * -4.8; ly = -10.8 + w * -26; rx = 3.4 + (1 - w) * 4.8; ry = ly; }
        else if (t >= T.hit) { rx = 4.8; ry = -12.6; lx = -8; ly = -11.5 - s * 3; if (m.td && t > T.end - 0.5) { lx = -9.6; ly = -33; rx = 9.6; ry = -33; } }
      }
      HDS[0] = lx; HDS[1] = ly; HDS[2] = rx; HDS[3] = ry;
    }
  }

  window.DDVaultHD = { makeScene: makeScene };
})();
