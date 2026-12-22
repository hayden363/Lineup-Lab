/* The Daily Drive in 3D: the plays, seen from the field. Wraps window.DDField (play-field.js), which keeps drawing the title screen and stays the
   fallback when WebGL2 is missing. Everything is made in code: player meshes, a jointed skeleton with a keyframed sprint, the stadium, and one
   piece of choreography per play. The simulation steps at a fixed 1/60 s, so a play always looks the same and always ends exactly at the yards earned.
   Units are yards: x right, y up, z downfield (0 = own goal line, 100 = the other one). */
(function () {
  "use strict";
  var Base = window.DDField; if (!Base) return;
  var PI = Math.PI, TAU = PI * 2, D = PI / 180, DT = 1 / 60, SN = Math.sin, CS = Math.cos;
  function cl(v, a, b) { return v < a ? a : v > b ? b : v; }
  function lp(a, b, t) { return a + (b - a) * t; }
  function ss(a, b, t) { t = cl((t - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); }
  function rgb(h) { h = String(h || "#000").replace("#", ""); if (h.length === 3) h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2]; var n = parseInt(h, 16) || 0; return [(n >> 16 & 255) / 255, (n >> 8 & 255) / 255, (n & 255) / 255]; }
  function css(c) { return "rgb(" + c.map(function (v) { return Math.round(v * 255); }).join(",") + ")"; }
  function angd(a, b) { var d = (b - a) % TAU; return d > PI ? d - TAU : d < -PI ? d + TAU : d; }
  function rng(a) { a = a >>> 0; return function () { a = (a + 0x6D2B79F5) | 0; var t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; }

  // ------------------------------------------------------------------ matrices (column major)
  function mul(a, b) { var o = new Float32Array(16), i, j; for (i = 0; i < 4; i++) for (j = 0; j < 4; j++) o[i * 4 + j] = a[j] * b[i * 4] + a[4 + j] * b[i * 4 + 1] + a[8 + j] * b[i * 4 + 2] + a[12 + j] * b[i * 4 + 3]; return o; }
  function T(x, y, z) { return new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, y, z, 1]); }
  function Sc(x, y, z) { return new Float32Array([x, 0, 0, 0, 0, y, 0, 0, 0, 0, z, 0, 0, 0, 0, 1]); }
  function RX(a) { var c = CS(a), s = SN(a); return new Float32Array([1, 0, 0, 0, 0, c, s, 0, 0, -s, c, 0, 0, 0, 0, 1]); }
  function RY(a) { var c = CS(a), s = SN(a); return new Float32Array([c, 0, -s, 0, 0, 1, 0, 0, s, 0, c, 0, 0, 0, 0, 1]); }
  function RZ(a) { var c = CS(a), s = SN(a); return new Float32Array([c, s, 0, 0, -s, c, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]); }
  function ch() { var m = arguments[0]; for (var i = 1; i < arguments.length; i++) m = mul(m, arguments[i]); return m; }
  function at(m, x, y, z) { return [m[0] * x + m[4] * y + m[8] * z + m[12], m[1] * x + m[5] * y + m[9] * z + m[13], m[2] * x + m[6] * y + m[10] * z + m[14]]; }
  function nrm(v) { var l = Math.hypot(v[0], v[1], v[2]) || 1; return [v[0] / l, v[1] / l, v[2] / l]; }
  function crs(a, b) { return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]; }
  function view(e, t, roll) { var f = nrm([t[0] - e[0], t[1] - e[1], t[2] - e[2]]), r = nrm(crs([0, 1, 0], f)), u = crs(f, r); if (roll) { var c = CS(roll), s = SN(roll), r2 = r.map(function (v, i) { return v * c + u[i] * s; }); u = u.map(function (v, i) { return v * c - r[i] * s; }); r = r2; }
    return new Float32Array([r[0], u[0], f[0], 0, r[1], u[1], f[1], 0, r[2], u[2], f[2], 0, -(r[0] * e[0] + r[1] * e[1] + r[2] * e[2]), -(u[0] * e[0] + u[1] * e[1] + u[2] * e[2]), -(f[0] * e[0] + f[1] * e[1] + f[2] * e[2]), 1]); }
  function persp(fy, as, n, f, sy) { var t = 1 / Math.tan(fy / 2); return new Float32Array([t / as, 0, 0, 0, 0, t, 0, 0, 0, sy, (f + n) / (f - n), 1, 0, 0, -2 * f * n / (f - n), 0]); }

  // ------------------------------------------------------------------ poses: joint angles in degrees. L/R pairs; hip/shoulder + = forward, knee/elbow + = bent
  var J = { hL: 0, hR: 1, kL: 2, kR: 3, aL: 4, aR: 5, oL: 6, oR: 7, sp: 8, tw: 9, ro: 10, hp: 11, hy: 12, sL: 13, sR: 14, bL: 15, bR: 16, eL: 17, eR: 18, iL: 19, iR: 20, pp: 21, pt: 22 }, NJ = 23;
  function pose(o) { var a = new Float32Array(NJ); for (var k in o) a[J[k]] = o[k]; return a; }
  var POSE = {
    stand: pose({ hL: 8, hR: 4, kL: 12, kR: 10, aL: 4, aR: 6, oL: 7, oR: 7, sp: 8, bL: 14, bR: 14, eL: 24, eR: 24, sL: 4, sR: 4 }),
    wr: pose({ hL: 48, hR: -8, kL: 52, kR: 38, aL: 6, aR: -20, oL: 3, oR: 3, sp: 34, hp: -26, sL: -6, sR: 34, bL: 12, bR: 10, eL: 62, eR: 70 }),
    line: pose({ hL: 100, hR: 78, kL: 104, kR: 112, aL: 6, aR: -18, oL: 14, oR: 14, sp: 40, pp: 34, hp: -52, sL: 40, sR: 84, bL: 14, bR: 2, eL: 78, eR: 4, iL: 20 }),
    cr: pose({ hL: 50, hR: 44, kL: 62, kR: 58, aL: 12, aR: 12, oL: 15, oR: 15, sp: 30, hp: -24, sL: 26, sR: 26, bL: 18, bR: 18, eL: 46, eR: 46 }),
    gun: pose({ hL: 26, hR: 20, kL: 34, kR: 32, aL: 8, aR: 10, oL: 11, oR: 11, sp: 16, hp: -10, sL: 40, sR: 40, bL: 4, bR: 4, eL: 62, eR: 62, iL: 18, iR: 18 }),
    set: pose({ hL: 34, hR: 14, kL: 40, kR: 40, aL: 6, aR: 12, oL: 14, oR: 16, sp: 10, tw: 42, hy: -42, hp: -4, pt: 26, sL: 50, sR: 44, bL: 10, bR: 16, eL: 104, eR: 112, iL: 34, iR: 26 }),
    cock: pose({ hL: 40, hR: -14, kL: 34, kR: 34, aL: 0, aR: -10, oL: 12, oR: 14, sp: -8, tw: 66, hy: -62, pt: 34, sL: 82, sR: 12, bL: 18, bR: 88, eL: 40, eR: 100, iL: 30, iR: -80 }),
    rel: pose({ hL: 30, hR: -26, kL: 22, kR: 40, aL: 6, aR: -34, oL: 9, oR: 8, sp: 22, tw: -18, hy: 14, pt: -8, sL: 6, sR: 156, bL: 26, bR: 22, eL: 92, eR: 26 }),
    fol: pose({ hL: 34, hR: 6, kL: 30, kR: 62, aL: 6, aR: -30, oL: 8, oR: 6, sp: 38, tw: -46, hy: 34, hp: -20, pt: -18, sL: -24, sR: 52, bL: 22, bR: -14, eL: 80, eR: 26, iR: 40 }),
    hi: pose({ hL: 20, hR: -16, kL: 46, kR: 26, aL: -20, aR: -28, oL: 5, oR: 6, sp: -8, hp: -26, sL: 158, sR: 158, bL: 7, bR: 7, eL: 22, eR: 22, iL: 10, iR: 10 }),
    chest: pose({ hL: 30, hR: -10, kL: 44, kR: 40, sp: 14, hp: -8, sL: 84, sR: 84, bL: 4, bR: 4, eL: 34, eR: 34, iL: 16, iR: 16 }),
    block: pose({ hL: 58, hR: 8, kL: 58, kR: 34, aL: 6, aR: -16, oL: 14, oR: 14, sp: 24, hp: -20, sL: 84, sR: 84, bL: 8, bR: 8, eL: 34, eR: 34, iL: 8, iR: 8 }),
    wrap: pose({ hL: 34, hR: -30, kL: 40, kR: 30, aL: -10, aR: -34, oL: 10, oR: 10, sp: 38, hp: -34, sL: 96, sR: 96, bL: 34, bR: 34, eL: 58, eR: 58, iL: 52, iR: 52 }),
    down: pose({ hL: 4, hR: -8, kL: 26, kR: 6, aL: -46, aR: -48, oL: 14, oR: 8, sp: -2, hp: -34, sL: 120, sR: 112, bL: 26, bR: 26, eL: 62, eR: 62, iL: 60, iR: 60 }),
    dive: pose({ hL: -14, hR: 10, kL: 34, kR: 14, aL: -40, aR: -40, oL: 9, oR: 9, sp: -10, hp: -48, sL: 164, sR: 158, bL: 12, bR: 14, eL: 14, eR: 10 }),
    prone: pose({ hL: 20, hR: -6, kL: 34, kR: 8, aL: -44, aR: -48, oL: 18, oR: 9, sp: -4, hp: -30, sL: 128, sR: 40, bL: 34, bR: 20, eL: 72, eR: 108, iR: 60 }),
    supine: pose({ hL: 40, hR: 12, kL: 66, kR: 24, aL: -10, aR: -20, oL: 12, oR: 14, sp: 14, hp: 16, sL: 20, sR: 34, bL: 62, bR: 20, eL: 34, eR: 104, iR: 60 }),
    up: pose({ hL: 6, hR: 6, kL: 8, kR: 8, aL: 2, aR: 2, oL: 13, oR: 13, sp: -8, hp: -12, sL: 172, sR: 172, bL: 18, bR: 18, eL: 10, eR: 10 }),
    flex: pose({ hL: 10, hR: 8, kL: 16, kR: 14, aL: 4, aR: 4, oL: 18, oR: 18, sp: 6, hp: -8, sL: 4, sR: 4, bL: 86, bR: 86, eL: 112, eR: 112, iL: -86, iR: -86 }),
    first: pose({ hL: 8, hR: 10, kL: 12, kR: 14, aL: 4, aR: 4, oL: 9, oR: 11, sp: 0, hp: -4, sL: 90, sR: 26, bL: 2, bR: 16, eL: 3, eR: 100, iR: 56 }),
    spike: pose({ hL: 34, hR: 0, kL: 44, kR: 20, oL: 10, oR: 12, sp: 34, hp: -10, sL: -20, sR: 70, bL: 26, bR: 10, eL: 50, eR: 12 }),
    stiff: pose({ sL: 78, bL: 44, eL: 6 })
  };
  // One leg of a sprint: phase 0 = foot strike, 0.25 = toe off, 0.7 = highest knee.
  var KEY = [0, 0.12, 0.25, 0.4, 0.55, 0.7, 0.86, 1], HIP = [38, 12, -24, -10, 44, 78, 62, 38], KNEE = [22, 40, 16, 84, 122, 98, 36, 22], ANK = [4, 20, -34, -26, -10, 4, 8, 4];
  function cur(V, p) {
    p -= Math.floor(p); var i = 0, n = 7; while (i < n - 1 && p >= KEY[i + 1]) i++;
    var k0 = KEY[i], k1 = KEY[i + 1], u = (p - k0) / (k1 - k0), a = V[(i + n - 1) % n], b = V[i], c = V[i + 1], d = V[(i + 2) % n], w = k1 - k0;
    var h0 = k0 - (i ? KEY[i - 1] : KEY[n - 1] - 1), h2 = (i + 2 <= n ? KEY[i + 2] : 1 + KEY[1]) - k1, m0 = ((c - b) / w + (b - a) / h0) / 2 * w, m1 = ((d - c) / h2 + (c - b) / w) / 2 * w, u2 = u * u, u3 = u2 * u;
    return (2 * u3 - 3 * u2 + 1) * b + (u3 - 2 * u2 + u) * m0 + (3 * u2 - 2 * u3) * c + (u3 - u2) * m1;
  }
  function runPose(o, ph, sp, ball) {
    var q = cl(sp / 10, 0, 1.1), g = 0.35 + 0.65 * cl(q, 0, 1), s = SN((ph + 0.05) * TAU), i;
    for (i = 0; i < NJ; i++) o[i] = 0;
    o[0] = cur(HIP, ph) * g; o[1] = cur(HIP, ph + 0.5) * g; o[2] = 10 + cur(KNEE, ph) * (0.25 + 0.75 * q) * 0.95; o[3] = 10 + cur(KNEE, ph + 0.5) * (0.25 + 0.75 * q) * 0.95;
    o[4] = cur(ANK, ph); o[5] = cur(ANK, ph + 0.5); o[6] = o[7] = 3;
    o[8] = 7 + 13 * q; o[11] = -6 - 9 * q; o[22] = 9 * s * g; o[9] = -21 * s * g; o[12] = 12 * s * g;
    var c = CS((ph - 0.02) * TAU);                      // arms swing against the legs
    o[13] = 4 - 58 * c * g; o[14] = 4 + 58 * c * g; o[15] = o[16] = 14; o[17] = 88 - 26 * c * g; o[18] = 88 + 26 * c * g; o[19] = 14 + 10 * c; o[20] = 14 - 10 * c;
    if (ball) { o[14] = 16 + 13 * c * g; o[16] = 13; o[18] = 116; o[20] = 44; }       // high and tight in the right arm
    return o;
  }
  function backPose(o, ph) { var c = CS(ph * TAU), s = SN(ph * TAU); for (var i = 0; i < NJ; i++) o[i] = POSE.cr[i]; o[0] = 30 - 26 * c; o[1] = 30 + 26 * c; o[2] = 46 + 30 * Math.max(0, s); o[3] = 46 + 30 * Math.max(0, -s); o[8] = 20; o[13] = 20 + 24 * c; o[14] = 20 - 24 * c; o[17] = o[18] = 84; return o; }

  // ------------------------------------------------------------------ meshes: interleaved position, normal, uv
  function Mesh() { this.v = []; this.i = []; }
  Mesh.prototype.grid = function (nu, nv, f) {           // f(u, v) -> [x, y, z]; the normal comes from neighbours
    var b = this.v.length / 8, u, v, e = 1e-3;
    for (v = 0; v <= nv; v++) for (u = 0; u <= nu; u++) {
      var U = u / nu, V = v / nv, p = f(U, V), a = f(U + e, V), a2 = f(U - e, V), V1 = Math.min(1, V + e), V0 = Math.max(0, V - e), c = f(U, V1), c2 = f(U, V0);
      var n = crs([a[0] - a2[0], a[1] - a2[1], a[2] - a2[2]], [c[0] - c2[0], c[1] - c2[1], c[2] - c2[2]]), l = Math.hypot(n[0], n[1], n[2]);
      if (l < 1e-9) { c = f(U + 0.25, V === 0 ? 0.02 : V === 1 ? 0.98 : V); n = [0, V < 0.5 ? (f(0, 0)[1] > f(0, 1)[1] ? 1 : -1) : (f(0, 0)[1] > f(0, 1)[1] ? -1 : 1), 0]; l = 1; }
      this.v.push(p[0], p[1], p[2], n[0] / l, n[1] / l, n[2] / l, U, V);
      if (u < nu && v < nv) { var k = b + v * (nu + 1) + u; this.i.push(k, k + 1, k + nu + 1, k + 1, k + nu + 2, k + nu + 1); }
    } return this;
  };
  function loft(R, nu, sq) {                             // rings [y, rx, rz, zOffset]; sq = squareness
    return new Mesh().grid(nu, (R.length - 1) * 2, function (u, v) {
      var x = v * (R.length - 1), i = Math.min(R.length - 2, Math.floor(x)), f = x - i, a = R[Math.max(0, i - 1)], b = R[i], c = R[i + 1], d = R[Math.min(R.length - 1, i + 2)], o = [], k;
      for (k = 0; k < 4; k++) { var m0 = ((c[k] || 0) - (a[k] || 0)) / 2, m1 = ((d[k] || 0) - (b[k] || 0)) / 2, f2 = f * f, f3 = f2 * f; o[k] = (2 * f3 - 3 * f2 + 1) * (b[k] || 0) + (f3 - 2 * f2 + f) * m0 + (3 * f2 - 2 * f3) * (c[k] || 0) + (f3 - f2) * m1; }
      var t = u * TAU, cx = CS(t), sz = SN(t), e = 2 / (sq || 2); return [Math.sign(cx) * Math.pow(Math.abs(cx), e) * Math.max(0, o[1]), o[0], Math.sign(sz) * Math.pow(Math.abs(sz), e) * Math.max(0, o[2]) + o[3]];
    });
  }
  function limb(r1, rm, r2) { return loft([[0.1, 0.0, 0.0], [0.07, r1 * 0.8, r1 * 0.8], [0, r1, r1], [-0.35, rm, rm], [-0.7, (rm + r2) / 2, (rm + r2) / 2], [-1, r2, r2], [-1.05, r2 * 0.75, r2 * 0.75], [-1.08, 0, 0]], 12); }
  function tube(P, r) { return new Mesh().grid(5, P.length - 1, function (u, v) { var x = v * (P.length - 1), i = Math.min(P.length - 2, Math.floor(x)), f = x - i, a = P[i], b = P[i + 1], d = nrm([b[0] - a[0], b[1] - a[1], b[2] - a[2]]), s = nrm(crs(Math.abs(d[1]) > 0.8 ? [1, 0, 0] : [0, 1, 0], d)), w = crs(d, s), c = CS(u * TAU) * r, q = SN(u * TAU) * r; return [0, 1, 2].map(function (k) { return lp(a[k], b[k], f) + s[k] * c + w[k] * q; }); }); }
  function join() { var o = new Mesh(); [].forEach.call(arguments, function (m) { var b = o.v.length / 8; o.v = o.v.concat(m.v); m.i.forEach(function (k) { o.i.push(k + b); }); }); return o; }
  function arc(y, z, rx, a) { var P = [], i; for (i = 0; i <= 8; i++) { var t = lp(-a, a, i / 8); P.push([SN(t) * rx, y, CS(t) * z]); } return P; }
  function patch(sgn) { return new Mesh().grid(8, 5, function (u, v) { var a = (u - 0.5) * 1.5, y = lp(0.24, 0.55, v), w = 0.235 + 0.075 * ss(0.2, 0.5, y), d = 0.152 + 0.05 * ss(0.2, 0.5, y); return [SN(a) * w * (sgn < 0 ? 1 : -1) * 0.8, y, sgn * (Math.pow(CS(a), 0.7) * d + 0.012)]; }); }
  function MESHES() {
    return {
      torso: loft([[-0.02, 0, 0], [-0.01, 0.17, 0.125], [0.12, 0.185, 0.135], [0.28, 0.225, 0.155], [0.42, 0.285, 0.185], [0.54, 0.315, 0.195], [0.62, 0.27, 0.175], [0.67, 0.14, 0.12], [0.69, 0.085, 0.085], [0.76, 0.08, 0.08], [0.77, 0, 0]], 18, 2.5),
      hips: loft([[0.12, 0, 0], [0.11, 0.165, 0.125], [0, 0.195, 0.15, -0.01], [-0.1, 0.19, 0.15, -0.015], [-0.17, 0.12, 0.1], [-0.19, 0, 0]], 14, 2.3),
      pad: loft([[0.13, 0, 0], [0.12, 0.08, 0.09], [0.05, 0.145, 0.16], [-0.04, 0.155, 0.165], [-0.1, 0.13, 0.14], [-0.11, 0, 0]], 12),
      arm: limb(0.098, 0.094, 0.068), fore: limb(0.072, 0.072, 0.05), thigh: limb(0.14, 0.13, 0.092), shin: limb(0.092, 0.094, 0.055),
      hand: loft([[0.03, 0, 0], [0.02, 0.045, 0.045], [-0.05, 0.062, 0.05], [-0.13, 0.052, 0.042], [-0.17, 0, 0]], 8),
      shoe: loft([[0.05, 0, 0], [0.045, 0.055, 0.07, -0.01], [-0.02, 0.066, 0.12, 0.04], [-0.075, 0.074, 0.165, 0.075], [-0.1, 0.07, 0.16, 0.075], [-0.105, 0, 0, 0.07]], 12, 2.6),
      helm: loft([[0.235, 0, 0, -0.01], [0.225, 0.075, 0.09, -0.01], [0.17, 0.158, 0.19, -0.012], [0.07, 0.196, 0.236, -0.008], [-0.04, 0.194, 0.232, 0], [-0.13, 0.17, 0.2, 0.005], [-0.19, 0.135, 0.16, 0.012], [-0.2, 0, 0, 0.01]], 22, 2.15),
      mask: join(tube(arc(-0.035, 0.29, 0.185, 1.25), 0.0125), tube(arc(-0.1, 0.305, 0.18, 1.2), 0.0125), tube(arc(-0.17, 0.28, 0.15, 1.1), 0.0125), tube([[-0.055, 0.03, 0.235], [-0.056, -0.06, 0.292], [-0.05, -0.17, 0.275]], 0.011), tube([[0.055, 0.03, 0.235], [0.056, -0.06, 0.292], [0.05, -0.17, 0.275]], 0.011)),
      ball: loft([[0.2, 0, 0], [0.185, 0.03, 0.03], [0.12, 0.078, 0.078], [0, 0.11, 0.11], [-0.12, 0.078, 0.078], [-0.185, 0.03, 0.03], [-0.2, 0, 0]], 14),
      numB: patch(-1), numF: patch(1)
    };
  }

  // ------------------------------------------------------------------ shaders
  var HEAD = "#version 300 es\nprecision highp float;precision highp sampler2DShadow;\n";
  var LIT = "uniform vec3 uEye;uniform mat4 uL;uniform sampler2DShadow uSh;uniform float uT;const vec3 K=normalize(vec3(-.55,.95,-.42));const vec3 K2=normalize(vec3(.75,.55,.6));" +
    "float shd(vec3 w){vec4 q=uL*vec4(w,1.);vec3 s=q.xyz*.5+.5;if(s.x<.01||s.x>.99||s.y<.01||s.y>.99||s.z>1.)return 1.;float o=0.,e=1./1024.;for(int i=-1;i<=1;i++)for(int j=-1;j<=1;j++)o+=texture(uSh,vec3(s.xy+vec2(i,j)*e*1.2,s.z-.0016));return o/9.;}" +
    "vec3 fog(vec3 c,vec3 w){float d=distance(w,uEye);return mix(c,vec3(.045,.062,.07),1.-exp(-pow(d*.0085,1.6)));}";
  var VS = HEAD + "layout(location=0)in vec3 p;layout(location=1)in vec3 n;layout(location=2)in vec2 uv;layout(location=3)in mat4 m;layout(location=7)in vec4 a;layout(location=8)in vec4 b;uniform mat4 uVP;out vec3 W,N,O;out vec2 U;out vec4 A,B;" +
    "void main(){vec4 w=m*vec4(p,1.);W=w.xyz;vec3 s=vec3(dot(m[0].xyz,m[0].xyz),dot(m[1].xyz,m[1].xyz),dot(m[2].xyz,m[2].xyz));N=mat3(m)*(n/s);O=p;U=uv;A=a;B=b;gl_Position=uVP*w;}";
  var FS = HEAD + LIT + "in vec3 W,N,O;in vec2 U;in vec4 A,B;uniform sampler2D uNum;out vec4 o;void main(){vec3 n=normalize(N),v=normalize(uEye-W);if(dot(n,v)<0.)n=-n;vec3 c=A.rgb;float g=.12,sp=18.;int k=int(B.w+.5);" +
    "if(k==0){float e=fwidth(U.y);c=mix(A.rgb,B.rgb,smoothstep(A.w-e,A.w+e,U.y));}" +
    "else if(k==1){float e=fwidth(O.x);c=mix(B.rgb,A.rgb,smoothstep(.03-e,.03+e,abs(O.x)));g=.75;sp=70.;float f=smoothstep(.135,.125,abs(O.x))*smoothstep(.045,.03,O.y)*smoothstep(.09,.1,O.z);c=mix(c,mix(vec3(.025),vec3(A.w,A.w*.68,A.w*.5)*.75,smoothstep(-.04,-.08,O.y)),f);g*=1.-f;}" +
    "else if(k==2){vec4 q=texture(uNum,vec2((A.x+U.x)*.125,1.-(A.y+1.-U.y)*.125));if(q.a<.45)discard;c=q.rgb/max(q.a,.01);g=.05;}" +
    "else if(k==3){float s=step(.72,abs(O.y)*5.)*step(abs(O.y)*5.,.84);c=mix(c,vec3(.95),s);float l=step(abs(O.x),.012)*step(abs(O.y),.06)*step(0.,O.z);c=mix(c,vec3(.95),l);}" +
    "float s=shd(W+n*.02),d=max(dot(n,K),0.)*s,d2=max(dot(n,K2),0.),h=n.y*.5+.5,fr=pow(1.-max(dot(n,v),0.),3.);vec3 am=mix(vec3(.13,.19,.15),vec3(.42,.46,.52),h);" +
    "c=c*(am+vec3(1.,.97,.9)*d*.92+vec3(.5,.58,.7)*d2*.34)+vec3(1.)*g*(pow(max(dot(n,normalize(K+v)),0.),sp)*s+.5*pow(max(dot(n,normalize(K2+v)),0.),sp))+vec3(.75,.85,1.)*fr*.2*(h*.6+.4);o=vec4(fog(c,W),1.);}";
  var SVS = HEAD + "layout(location=0)in vec3 p;layout(location=3)in mat4 m;uniform mat4 uVP;void main(){gl_Position=uVP*m*vec4(p,1.);}", SFS = HEAD + "void main(){}";
  var GVS = HEAD + "layout(location=0)in vec3 p;uniform mat4 uVP;out vec3 W;void main(){W=p;gl_Position=uVP*vec4(p,1.);}";
  var GFS = HEAD + LIT + "in vec3 W;uniform sampler2D uPaint;uniform vec3 uEZ,uEZ2,uTurf,uLine;out vec4 o;float h2(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}float ns(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h2(i),h2(i+vec2(1,0)),f.x),mix(h2(i+vec2(0,1)),h2(i+1.),f.x),f.y);}" +
    "float ln(float d,float w,float e){return 1.-smoothstep(w-e,w+e,abs(d));}" +
    "void main(){vec2 p=W.xz;vec2 e=max(fwidth(p),.002)*.8;float ax=abs(p.x),z=p.y,dist=distance(W,uEye),fine=exp(-dist*.055);float st=smoothstep(-.03,.03,sin(z*.62831853));vec3 c=uTurf*mix(.86,1.1,st);" +
    "float gr=ns(p*vec2(46.,30.))*.55+ns(p*vec2(16.,9.))*.45;c*=1.+(gr-.5)*.55*fine+(ns(p*.55)-.5)*.13;" +
    "float inf=step(ax,26.67),ez=inf*(step(z,0.)*step(-10.,z)+step(100.,z)*step(z,110.));c=mix(c,uEZ*(.8+gr*.3),ez*.9);" +
    "float w=0.;if(z>-.2&&z<100.2){float y=z/5.;w=max(w,ln((y-floor(y+.5))*5.,.07,e.y)*inf);float t=ln(z-floor(z+.5),.05,e.y);w=max(w,t*(ln(ax-3.08,.33,e.x)+ln(ax-26.1,.33,e.x)+ln(ax-15.,.0,e.x)));}" +
    "w=max(w,max(ln(z,.13,e.y),ln(z-100.,.13,e.y))*inf);w=max(w,step(26.67,ax)*step(ax,28.7)*step(-12.,z)*step(z,112.));w=max(w,step(ax,28.7)*(step(-12.,z)*step(z,-10.)+step(110.,z)*step(z,112.)));" +
    "vec2 gx=dFdx(p),gy=dFdy(p);float yn=floor(z/10.+.5);if(yn>.5&&yn<9.5&&ax>15.5&&ax<20.){float sx=sign(p.x);vec2 q=vec2((z-yn*10.)*-sx/5.4+.5,(ax-16.2)/2.7);float m=yn>5.?10.-yn:yn;if(q.x>0.&&q.x<1.&&q.y>0.&&q.y<1.){vec2 k=vec2(1./5.4,1./2.7);w=max(w,textureGrad(uPaint,vec2(q.x*.2+(m-1.)*.2,.75+(1.-q.y)*.24),vec2(gx.y,gx.x)*k*vec2(.2,.24),vec2(gy.y,gy.x)*k*vec2(.2,.24)).r);}}" +
    "vec3 pc=vec3(.94,.97,.95);if(ez>.5){float f=z<50.?1.:-1.;vec2 q=vec2(p.x/46.+.5,(z<50.?z+9.:109.-z)/8.);if(q.x>0.&&q.x<1.&&q.y>0.&&q.y<1.){float t=textureGrad(uPaint,vec2(z<50.?q.x:q.x,.5+(z<50.?q.y:1.-q.y)*.24),gx*vec2(1./46.,.03),gy*vec2(1./46.,.03)).r;c=mix(c,uEZ2,t*.92);}}" +
    "vec2 lq=vec2(p.x/15.+.5,(z-50.)/9.+.5);if(lq.x>0.&&lq.x<1.&&lq.y>0.&&lq.y<1.){vec4 t=textureGrad(uPaint,vec2(lq.x*.5,lq.y*.48),gx*vec2(.033,.053),gy*vec2(.033,.053));c=mix(c,vec3(.94,.97,.95),t.r*.8);c=mix(c,vec3(.1,.88,.54),t.g*(1.-t.r)*.85);}" +
    "c=mix(c,pc*(.86+gr*.16),w*.93);if(ax>28.7||z<-12.||z>112.)c=vec3(.055,.085,.075)*(.9+gr*.2);" +
    "float s=shd(W);c*=mix(.42,1.,s)*(1.02+.12*sin(z*.05+p.x*.03));c*=.9+.18*exp(-pow((ax)/22.,2.));" +
    "if(inf>.5){float a=ln(z-uLine.x,.11,e.y),b=ln(z-uLine.y,.13,e.y);c=mix(c,vec3(.16,.5,.95),a*.85*uLine.z);c=mix(c,vec3(1.,.83,.1),b*.95*uLine.z);}o=vec4(fog(c,W),1.);}";
  // The bowl: crowd in seats (a random fan per cell), aisles, walls and LED boards. u runs along the stands in yards, v = row (or a negative code for boards).
  var CVS = HEAD + "layout(location=0)in vec3 p;layout(location=1)in vec3 n;layout(location=2)in vec2 uv;uniform mat4 uVP;out vec3 W;out vec2 U;out float C;void main(){W=p;U=uv;C=n.x;gl_Position=uVP*vec4(p,1.);}";
  var CFS = HEAD + "in vec3 W;in vec2 U;in float C;uniform vec3 uEye,uC1,uC2,uC3;uniform float uT,uHype;uniform sampler2D uLed;out vec4 o;float h(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}" +
    "vec3 fan(float r){return r<.36?uC1:r<.52?uC2:r<.6?uC3:r<.8?vec3(.82,.84,.86):r<.92?vec3(.12,.13,.15):vec3(.5,.36,.27);}" +
    "void main(){vec3 c;if(C>1.5){vec2 q=vec2(-U.x/44.+uT*.025,U.y);vec3 t=texture(uLed,q).rgb;c=vec3(.012,.03,.022)+t*1.15;}else if(C>.5){c=vec3(.05,.06,.065)*(.7+.5*U.y);}" +
    "else{vec2 s=vec2(U.x/.62,U.y);vec2 id=floor(s);float r=h(id),r2=h(id+7.3);float up=uHype*.32*abs(sin(uT*(5.+r*3.)+r2*6.3));vec2 f=fract(s);vec2 w=fwidth(s);float lod=clamp(max(w.x,w.y)*1.1-.25,0.,1.);" +
    "float body=smoothstep(.37,.27,abs(f.x-.5))*smoothstep(.62+up,.56+up,f.y);float head=smoothstep(.2,.14,length((f-vec2(.5,.7+up))*vec2(1.,1.1)));vec3 sk=mix(vec3(.42,.27,.18),vec3(.85,.65,.5),r2);vec3 seat=vec3(.035,.045,.05);" +
    "vec3 near=mix(seat,fan(r)*.62,body);near=mix(near,sk*.6,head);vec3 far=uC1*.17+uC2*.07+vec3(.085);vec3 mid=mix(far,fan(r)*.34,.55);c=mix(near,mix(mid,far,smoothstep(.5,1.,lod)),smoothstep(0.,.55,lod));c*=mix(.6,1.,smoothstep(12.,45.,distance(W,uEye)));float ai=smoothstep(.5,.44,abs(fract(U.x/17.)*17.-8.5));c=mix(c,vec3(.075,.085,.09),ai*.8);" +
    "c*=1.02-U.y*.011;float fl=step(.9985-uHype*.004,h(id+floor(uT*7.+r*9.)))*smoothstep(.5,.0,length(f-vec2(.5,.7)));c+=vec3(1.,.98,.94)*fl*1.8;c*=mix(.8,1.,h(floor(s*vec2(.09,.13))));}" +
    "float d=distance(W,uEye);c=mix(c,vec3(.045,.062,.07),1.-exp(-pow(d*.0068,1.7)));o=vec4(c,1.);}";
  var PVS = HEAD + "layout(location=0)in vec2 q;layout(location=1)in vec4 p;layout(location=2)in vec4 c;layout(location=3)in vec4 d;uniform mat4 uVP;uniform vec3 uR,uU;out vec2 Q;out vec4 K;out float M;void main(){float s=sin(d.x),k=cos(d.x);vec2 r=vec2(q.x*k-q.y*s,q.x*s+q.y*k)*vec2(p.w*d.z,p.w);vec3 w=d.y>2.5?p.xyz+vec3(q.x*p.w,.03,q.y*p.w):p.xyz+uR*r.x+uU*r.y;Q=q;K=c;M=d.y;gl_Position=uVP*vec4(w,1.);}";
  var PFS = HEAD + "in vec2 Q;in vec4 K;in float M;out vec4 o;void main(){float r=length(Q),a;if(M<.5)a=smoothstep(1.,0.,r);else if(M<1.5)a=1.;else if(M<2.5)a=pow(max(0.,1.-r),2.4)+.9*smoothstep(.16,.05,r);else a=smoothstep(.12,0.,abs(r-.86));a*=K.a;o=vec4(K.rgb*a,(M>1.5?0.:a));}";

  // ------------------------------------------------------------------ the formation: shotgun, two wide, tight end; 4-2-5 look
  var F = [["ol1", 1, -3, 0, 72, "line", 1.12], ["ol2", 1, -1.5, 0, 64, "line", 1.12], ["c", 1, 0, 0, 52, "line", 1.1], ["ol4", 1, 1.5, 0, 66, "line", 1.12], ["ol5", 1, 3, 0, 76, "line", 1.12], ["te", 1, 4.6, -0.2, 85, "line", 1.05],
    ["wrL", 1, -11, -0.3, 11, "wr", 0.98], ["wrR", 1, 11, -0.3, 18, "wr", 0.98], ["rb", 1, -1.9, -5.3, 28, "cr", 0.97], ["qb", 1, 0, -5, 1, "gun", 1],
    ["dl1", 0, -3.6, 1.15, 91, "line", 1.1], ["dl2", 0, -0.9, 1.15, 97, "line", 1.14], ["dl3", 0, 1.2, 1.15, 93, "line", 1.14], ["dl4", 0, 4, 1.15, 99, "line", 1.1], ["lbL", 0, -3.2, 5, 54, "cr", 1.04], ["lbR", 0, 3.2, 5, 52, "cr", 1.04],
    ["cbL", 0, -10.6, 5.6, 24, "cr", 0.96], ["cbR", 0, 10.6, 5.6, 21, "cr", 0.96], ["sL", 0, -5.5, 12.5, 29, "cr", 0.98], ["sR", 0, 6, 13, 31, "cr", 0.98], ["nb", 0, 6.6, 4.6, 26, "cr", 0.96]];
  var SKIN = [0.93, 0.62, 0.42, 0.8, 0.5];
  var SLOT = { o: { ol1: ["ol", 0], ol2: ["ol", 1], c: ["ol", 2], ol4: ["ol", 3], ol5: ["ol", 4], te: ["te", 0], wrL: ["wr", 0], wrR: ["wr", 1], rb: ["rb", 0], qb: ["qb", 0] }, d: { dl1: ["dl", 0], dl2: ["dl", 1], dl3: ["dl", 2], dl4: ["dl", 3], lbL: ["lb", 0], lbR: ["lb", 1], cbL: ["cb", 0], cbR: ["cb", 1], sL: ["s", 0], sR: ["s", 1], nb: ["cb", 2] } };

  // ------------------------------------------------------------------ the plays. Paths are lists of [t, x, y] from the line of scrimmage; the runner's last point is the yards earned.
  function book(o) {
    var g = o.gain, rem = 100 - o.p0, td = !!o.score || o.p0 + g >= 100; if (td) g = Math.max(3, rem + 0.0);
    var s = { tier: o.tier, g: g, td: td, who: "wrR", thr: 1.15, dive: [], cut: [], kind: "hi", fin: "drag", arc: 3 }, a, v = o.variant || 0, k;
    if (o.tier === 1) { a = Math.min(1.5, g * 0.3); s.who = "rb"; s.thr = 0.95; s.tc = 1.42; s.te = 2.75; s.kind = "chest"; s.arc = 0.7; s.tk = "lbL"; s.fin = "hit"; s.pre = [[0.12, -1.9, -5.3], [0.7, -5.2, -3.6], [1.42, -9, a]]; s.run = [[1.95, -11, a + (g - a) * 0.34], [2.75, -10.4, g]]; s.cut = []; s.chase = ["cbL", "nb"]; }
    else if (o.tier === 2) { a = Math.min(6, g * 0.5); s.thr = 0.85; s.tc = 1.3; s.te = 2.6; s.kind = "chest"; s.arc = 0.8; s.tk = "sR"; s.fin = "hit"; s.pre = [[0.05, 11, -0.3], [0.5, 11, a * 0.42], [1.3, 5.4, a]]; s.run = [[1.8, 1.6, a + (g - a) * 0.42], [2.6, -0.6, g]]; s.chase = ["cbR", "lbR", "nb"]; }
    else if (o.tier === 3) { a = Math.min(17, g * 0.62); s.who = "wrL"; s.thr = 1.4; s.tc = 2.15; s.te = 3.6; s.arc = 2.2; s.tk = "sR"; s.fin = "drag"; s.pre = [[0.05, -11, -0.3], [1.35, -10.6, a - 0.6], [1.6, -9, a + 0.2], [2.15, -3.4, a]]; s.run = [[2.6, 1.4, a + (g - a) * 0.3], [3.6, 5.2, g]]; s.dive = [["lbR", 2.72, 1]]; s.chase = ["cbL", "sL", "lbL"]; }
    else if (o.tier === 4) { a = Math.min(34, g * 0.58); s.thr = 1.35; s.tc = 2.55; s.te = 4.75; s.arc = 7; s.tk = "cbR"; s.fin = "drag"; s.pre = [[0.05, 11, -0.3], [1.55, 11.4, a * 0.6], [2.55, 3, a]]; s.run = [[3.0, 0.2, a + (g - a) * 0.17], [3.35, -3.6, a + (g - a) * 0.36], [4.05, -6.2, a + (g - a) * 0.68], [4.75, -7.6, g]]; s.dive = [["sL", 3.12, 1], ["sR", 2.72, -1]]; s.cut = [[3.08, -1]]; s.chase = ["cbR", "nb", "lbR"]; }
    else if (o.tier === 5) { a = Math.min(52, g * 0.62); s.who = "wrL"; s.thr = 1.4; s.tc = 3.15; s.te = 5.4; s.arc = 13; s.tk = "sR"; s.fin = "drag"; s.pre = [[0.05, -11, -0.3], [0.7, -12.6, 5], [3.15, -13, a]]; s.run = [[3.8, -11.4, a + (g - a) * 0.3], [4.6, -8, a + (g - a) * 0.66], [5.4, -6, g]]; s.dive = [["cbL", 3.55, -1]]; s.stiff = [4.3, 4.95]; s.chase = ["sL", "cbL", "lbL"]; }
    else if (v === 0) { a = rem + 4.6; s.thr = 1.4; s.tc = 2.95; s.te = 3.5; s.arc = 9; s.fin = "one"; s.pre = [[0.05, 11, -0.3], [0.7, 12.6, Math.min(5, a * 0.2)], [2.95, 9.5, a]]; s.run = [[3.5, 9, a + 1.6]]; s.chase = ["cbR", "sR"]; }
    else if (v === 1) { a = rem + 6.4; s.thr = 1.4; s.tc = 2.95; s.te = 3.55; s.arc = 9; s.fin = "toe"; s.pre = [[0.05, 11, -0.3], [0.8, 14, Math.min(6, a * 0.2)], [2.2, 20.5, a * 0.76], [2.95, 25.2, a]]; s.run = [[3.55, 26.2, a + 1.1]]; s.chase = ["cbR", "sR"]; }
    else { a = cl(rem * 0.4, 3, 36); s.who = "wrL"; s.thr = 1.3; s.tc = 2.4; k = rem - a; s.te = 2.4 + cl(k / 13, 1.1, 3.4); s.arc = 5; s.fin = "pylon"; k = s.te - 2.4; s.pre = [[0.05, -11, -0.3], [1.3, -11, a * 0.62], [2.4, -4, a]];
      s.run = [[2.4 + k * 0.25, -7, a + (rem - a) * 0.2], [2.4 + k * 0.45, 3, a + (rem - a) * 0.42], [2.4 + k * 0.75, 15, a + (rem - a) * 0.73], [s.te, 24.8, rem + 0.2]]; s.dive = [["sL", 2.4 + k * 0.24, 1], ["sR", 2.4 + k * 0.52, -1]]; s.cut = [[2.4 + k * 0.24, 1]]; s.spin = 2.4 + k * 0.5; s.chase = ["cbR", "cbL", "nb"]; }
    if (td && o.tier < 6) { s.fin = "walk"; k = s.run[s.run.length - 1]; s.run[s.run.length - 1] = [k[0], k[1], rem + 0.5]; s.run.push([k[0] + 0.55, k[1], rem + 5]); s.te = k[0] + 0.55; s.tk = null; }
    s.tl = td && o.tier < 6 ? s.te - 0.55 : s.te; s.end = s.te + (td ? 1.75 : 1.05); s.path = s.pre.concat(s.run); s.air = a; s.ct = path(s.path, s.tc); return s;
  }
  function path(P, t) {                                   // smooth path through [t, x, y] points; returns position and velocity
    var n = P.length; if (t <= P[0][0]) return [P[0][1], P[0][2], 0, 0]; if (t >= P[n - 1][0]) return [P[n - 1][1], P[n - 1][2], 0, 0];
    var i = 0; while (i < n - 2 && t > P[i + 1][0]) i++;
    function sl(j, k) { if (j <= 0) return (P[1][k] - P[0][k]) / (P[1][0] - P[0][0]) * 0.35; if (j >= n - 1) return (P[n - 1][k] - P[n - 2][k]) / (P[n - 1][0] - P[n - 2][0]); return (P[j + 1][k] - P[j - 1][k]) / (P[j + 1][0] - P[j - 1][0]); }
    var a = P[i], b = P[i + 1], w = b[0] - a[0], u = (t - a[0]) / w, u2 = u * u, u3 = u2 * u, o = [], k;
    for (k = 1; k < 3; k++) { var m0 = sl(i, k) * w, m1 = sl(i + 1, k) * w; o[k - 1] = (2 * u3 - 3 * u2 + 1) * a[k] + (u3 - 2 * u2 + u) * m0 + (3 * u2 - 2 * u3) * b[k] + (u3 - u2) * m1; o[k + 1] = ((6 * u2 - 6 * u) * a[k] + (3 * u2 - 4 * u + 1) * m0 + (6 * u - 6 * u2) * b[k] + (3 * u2 - 2 * u) * m1) / w; }
    return o;
  }
  window.DDPlays3D = { book: book, path: path };          // tests read these

  function create(canvas, options) {
    var base = Base.create(canvas, options), glc = document.createElement("canvas"), gl = null;
    try { gl = glc.getContext("webgl2", { antialias: true, alpha: false, powerPreference: "high-performance" }); } catch (e) { gl = null; }
    if (!gl) return base;
    glc.className = "dd-scene dd-scene3"; glc.setAttribute("aria-hidden", "true"); glc.style.display = "none";
    var RQ = window.matchMedia ? window.matchMedia("(prefers-reduced-motion: reduce)") : null;
    function reduced() { return !!(RQ && RQ.matches); }

    // -------------------------------------------------------------- programs, buffers, textures
    function prog(v, f) { var p = gl.createProgram(); [[gl.VERTEX_SHADER, v], [gl.FRAGMENT_SHADER, f]].forEach(function (s) { var h = gl.createShader(s[0]); gl.shaderSource(h, s[1]); gl.compileShader(h); if (!gl.getShaderParameter(h, gl.COMPILE_STATUS)) throw new Error("3D shader: " + gl.getShaderInfoLog(h)); gl.attachShader(p, h); }); gl.linkProgram(p); var u = {}, n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); for (var i = 0; i < n; i++) { var a = gl.getActiveUniform(p, i).name; u[a] = gl.getUniformLocation(p, a); } return { p: p, u: u }; }
    var PG, M = {}, STR = 24, inst, shTex, shFb, numTex, paintTex, ledTex, field, bowl, posts, quad, partBuf, PN = 420, partA = new Float32Array(PN * 12);
    function vao(m, instanced) {
      var a = gl.createVertexArray(), b = gl.createBuffer(), e = gl.createBuffer(), k; gl.bindVertexArray(a);
      gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(m.v), gl.STATIC_DRAW);
      [[0, 3, 0], [1, 3, 12], [2, 2, 24]].forEach(function (q) { gl.enableVertexAttribArray(q[0]); gl.vertexAttribPointer(q[0], q[1], gl.FLOAT, false, 32, q[2]); });
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, e); gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(m.i), gl.STATIC_DRAW);
      var o = { a: a, n: m.i.length };
      if (instanced) { o.b = gl.createBuffer(); o.d = new Float32Array(STR * instanced); o.c = 0; gl.bindBuffer(gl.ARRAY_BUFFER, o.b); gl.bufferData(gl.ARRAY_BUFFER, o.d.byteLength, gl.DYNAMIC_DRAW); for (k = 0; k < 6; k++) { gl.enableVertexAttribArray(3 + k); gl.vertexAttribPointer(3 + k, 4, gl.FLOAT, false, STR * 4, k * 16); gl.vertexAttribDivisor(3 + k, 1); } }
      gl.bindVertexArray(null); return o;
    }
    function tex(c, wrap) { var t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, t); gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, c); gl.generateMipmap(gl.TEXTURE_2D); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, wrap ? gl.REPEAT : gl.CLAMP_TO_EDGE); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE); var x = gl.getExtension("EXT_texture_filter_anisotropic"); if (x) gl.texParameterf(gl.TEXTURE_2D, x.TEXTURE_MAX_ANISOTROPY_EXT, 8); return t; }
    function cv(w, h) { var c = document.createElement("canvas"); c.width = w; c.height = h; return c.getContext("2d"); }

    // -------------------------------------------------------------- teams and paint
    var TM, KIT = { home: { j: "#12a566", t: "#eafff4", p: "#f2f5f4", s: "#0d8a54", h: "#0b1512", hs: "#19e08a", n: "#ffffff" }, away: { j: "#eef1f5", t: "#1b2028", p: "#23282f", s: "#eef1f5", h: "#dfe4ea", hs: "#23282f", n: "#1b2028" }, ez: "#0c5a3a", ezt: "#eafff4", turf: "#23793c", name: "LINEUP LAB", name2: "THE DAILY DRIVE", crowd: ["#12a566", "#e9eef0", "#19e08a"], nums: {} };
    TM = KIT;
    var FNT = '"Barlow Condensed","Arial Narrow",Arial,sans-serif';
    function paint() {
      var g = cv(1024, 1024), i, P = players(); g.textAlign = "center"; g.textBaseline = "middle"; g.lineJoin = "round"; g.font = "800 118px " + FNT;
      for (i = 0; i < P.length; i++) { var k = P[i].o ? TM.home : TM.away, x = (i % 8) * 128 + 64, y = Math.floor(i / 8) * 128 + 68; g.lineWidth = 9; g.strokeStyle = k.t === k.n ? k.j : k.t; g.strokeText(P[i].n, x, y); g.fillStyle = k.n; g.fillText(P[i].n, x, y); }
      if (numTex) gl.deleteTexture(numTex); numTex = tex(g.canvas);
      g = cv(2048, 1024); g.fillStyle = "#000"; g.fillRect(0, 0, 2048, 1024); g.textAlign = "center"; g.textBaseline = "middle"; g.fillStyle = "#f00"; g.font = "700 236px " + FNT;
      for (i = 1; i < 6; i++) { g.save(); g.translate((i - 0.5) * 409.6, 134); g.scale(1.25, 1); g.fillText(i, -84, 0); g.fillText("0", 84, 0); g.restore(); }
      function word(w, y) { g.font = "italic 900 232px " + FNT; var s = Math.min(1.5, 1880 / g.measureText(w).width); g.save(); g.translate(1024, y); g.scale(s, 1); g.fillText(w, 0, 8); g.restore(); }
      word(TM.name, 389);
      g.strokeStyle = "#f00"; g.lineWidth = 12; g.beginPath(); g.moveTo(40, 780); g.quadraticCurveTo(512, 470, 984, 780); g.quadraticCurveTo(512, 1090, 40, 780); g.stroke(); g.fillStyle = "#0f0"; [[300, 90], [420, 140], [540, 200]].forEach(function (b) { g.fillRect(b[0], 880 - b[1], 84, b[1]); }); g.strokeStyle = "#0f0"; g.lineWidth = 22; g.beginPath(); g.moveTo(270, 760); g.lineTo(440, 690); g.lineTo(530, 720); g.lineTo(730, 610); g.stroke(); g.beginPath(); g.moveTo(660, 610); g.lineTo(736, 606); g.lineTo(716, 680); g.stroke();
      if (paintTex) gl.deleteTexture(paintTex); paintTex = tex(g.canvas);
      g = cv(2048, 64); g.fillStyle = "#000"; g.fillRect(0, 0, 2048, 64); g.textBaseline = "middle"; g.font = "italic 900 50px " + FNT; g.fillStyle = "#19e08a"; g.fillText("LINEUP LAB", 60, 35); g.fillStyle = "#f4fff9"; g.fillText(TM.name2, 700, 35); g.fillStyle = "#19e08a"; g.fillText("LINEUP LAB", 1420, 35); if (ledTex) gl.deleteTexture(ledTex); ledTex = tex(g.canvas, true);
    }
    function loopPt(d, u) {                                // a rounded rectangle around the field, d yards outside the sideline
      var hx = 32 + d, hz = 68 + d, a = u * TAU, c = CS(a), s = SN(a), e = 2 / 5, x = Math.sign(c) * Math.pow(Math.abs(c), e) * hx, z = Math.sign(s) * Math.pow(Math.abs(s), e) * hz; return [x, z + 50];
    }
    function stands() {
      var m = new Mesh(), N = 120, prof = [[0, 0, 1, 0, 1], [0, 1.2, 1, 1, 1], [0.05, 0.25, 2, 0, 2], [0.05, 1.15, 2, 1, 2], [0.2, 1.2, 0, 0, 0], [21, 11.5, 0, 24, 0], [21, 11.5, 1, 0, 1], [21, 14.6, 1, 1, 1], [20.9, 12.4, 2, 0, 2], [20.9, 14, 2, 1, 2], [21, 14.6, 0, 26, 0], [42, 33, 0, 54, 0], [42, 33, 1, 0, 1], [42, 37, 1, 1, 1]], i, k, L = [0];
      for (i = 1; i <= N; i++) { var a = loopPt(8, (i - 1) / N), b = loopPt(8, i / N); L[i] = L[i - 1] + Math.hypot(a[0] - b[0], a[1] - b[1]); }
      for (k = 0; k < prof.length; k += 2) { var bs = m.v.length / 8; for (i = 0; i <= N; i++) [prof[k], prof[k + 1]].forEach(function (q) { var p = loopPt(q[0], i / N); m.v.push(p[0], q[1], p[1], q[2], 0, 0, L[i], q[3]); }); for (i = 0; i < N; i++) m.i.push(bs + i * 2, bs + i * 2 + 1, bs + i * 2 + 2, bs + i * 2 + 1, bs + i * 2 + 3, bs + i * 2 + 2); }
      return m;
    }
    function build() {
      PG = { m: prog(VS, FS), s: prog(SVS, SFS), g: prog(GVS, GFS), c: prog(CVS, CFS), p: prog(PVS, PFS) };
      var q = MESHES(), k; for (k in q) M[k] = vao(q[k], 110);
      M.post = vao(join(tube([[0, 0, 0], [0, 3.3, 0]], 0.16), tube([[-3.08, 3.33, 0], [3.08, 3.33, 0]], 0.08), tube([[-3.08, 3.3, 0], [-3.08, 14, 0]], 0.06), tube([[3.08, 3.3, 0], [3.08, 14, 0]], 0.06)), 4);
      M.pyl = vao(loft([[0.5, 0, 0], [0.5, 0.07, 0.07], [0, 0.07, 0.07], [0, 0, 0]], 8, 8), 12);
      field = vao(new Mesh().grid(8, 24, function (u, v) { return [lp(-40, 40, u), 0, lp(-20, 120, v)]; })); bowl = vao(stands());
      shTex = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, shTex); gl.texImage2D(gl.TEXTURE_2D, 0, gl.DEPTH_COMPONENT24, 1024, 1024, 0, gl.DEPTH_COMPONENT, gl.UNSIGNED_INT, null);
      [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE], [gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE], [gl.TEXTURE_COMPARE_FUNC, gl.LEQUAL]].forEach(function (p) { gl.texParameteri(gl.TEXTURE_2D, p[0], p[1]); });
      shFb = gl.createFramebuffer(); gl.bindFramebuffer(gl.FRAMEBUFFER, shFb); gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, shTex, 0); gl.drawBuffers([gl.NONE]); gl.readBuffer(gl.NONE); gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      quad = gl.createVertexArray(); gl.bindVertexArray(quad); k = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, k); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
      partBuf = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, partBuf); gl.bufferData(gl.ARRAY_BUFFER, partA.byteLength, gl.DYNAMIC_DRAW); for (k = 0; k < 3; k++) { gl.enableVertexAttribArray(1 + k); gl.vertexAttribPointer(1 + k, 4, gl.FLOAT, false, 48, k * 16); gl.vertexAttribDivisor(1 + k, 1); } gl.bindVertexArray(null);
      paint();
    }

    // -------------------------------------------------------------- state
    var E = null, EK = {}, S = { los: 5, fd: 15, num: 1, line: 1, t: 0, hype: 0, ay: 0.5, fade: 0, fadeTo: 0 }, P = null, after = null, BALL = { p: [0, 1, 0], r: null, hold: "qb" }, PT = [], TR = [], cam = null, W = 0, H = 0, dpr = 1, raf = 0, last = 0, acc = 0, on = false, dead = false, slow = 0, rnd = rng(7), stale = true;
    function players() { if (!E) { E = F.map(function (f, i) { return { k: f[0], o: f[1], x: f[2], z: f[3], n: f[4], st: f[5], s: f[6], i: i, skin: SKIN[(i * 3 + 1) % 5], pose: new Float32Array(NJ), tg: new Float32Array(NJ), ph: (i * 0.37) % 1 }; }); E.forEach(function (e) { EK[e.k] = e; }); } return E; }
    function lineup() {                                    // everybody to his spot
      players().forEach(function (e) { var f = F[e.i]; e.x = f[2]; e.z = cl(S.los + f[3], -8.5, 108.5); e.vx = e.vz = 0; e.sp = 0; e.yaw = e.o ? 0 : PI; e.act = null; e.pit = 0; e.rol = 0; e.hop = 0; e.dead = 0; e.lean = 0; e.pose.set(POSE[e.st]); });
      EK.qb.n = TM.nums.qb != null ? TM.nums.qb : S.num; BALL.hold = "c"; TR.length = 0; PT.length = 0; S.hype = 0.15; stale = true;
    }

    // -------------------------------------------------------------- skeleton -> instances
    function put(m, x, c1, w, c2, k) { var o = M[m], i = o.c * STR; if (o.c >= 110) return; o.d.set(x, i); o.d[i + 16] = c1[0]; o.d[i + 17] = c1[1]; o.d[i + 18] = c1[2]; o.d[i + 19] = w; o.d[i + 20] = c2[0]; o.d[i + 21] = c2[1]; o.d[i + 22] = c2[2]; o.d[i + 23] = k; o.c++; }
    var KC = null;
    function kits() { function q(k) { var o = {}; for (var a in k) o[a] = rgb(k[a]); o.g = rgb("#f4f6f8"); o.sh = rgb("#f2f4f6"); o.m = rgb(k.hs); return o; } KC = [q(TM.away), q(TM.home)]; }
    function body(e, draw) {
      if (!KC) kits();
      var q = e.pose, y = 1.0, R = ch(RY(e.yaw), RZ((e.rol + e.lean) * D), RX(e.pit * D)), pel = ch(R, RY(q[22] * D), RX(q[21] * D)), k = KC[e.o], s = e.s, wd = s > 1.06 ? 1.13 : 1;
      var tor = ch(pel, T(0, 0.08, 0), RY(q[9] * D), RZ(q[10] * D), RX(q[8] * D)), head = ch(tor, T(0, 0.87, 0.02), RY(q[12] * D), RX(q[11] * D)), pt = [], X = {}, side, m;
      function leg(L) { var i = L ? 0 : 1, sx = L ? -1 : 1, h = ch(pel, T(sx * 0.105 * wd, -0.06, 0), RZ(sx * q[6 + i] * D), RX(-q[i] * D)), kn = ch(h, T(0, -0.47, 0), RX(q[2 + i] * D)), an = ch(kn, T(0, -0.46, 0), RX(-q[4 + i] * D)); X["h" + i] = h; X["k" + i] = kn; X["f" + i] = an; pt.push(at(an, 0, -0.1, -0.07), at(an, 0, -0.1, 0.2), [at(kn, 0, 0, 0)[0], at(kn, 0, 0, 0)[1] - 0.1, 0]); }
      function arm(L) { var i = L ? 0 : 1, sx = L ? -1 : 1, h = ch(tor, T(sx * 0.29 * wd, 0.55, 0), RZ(sx * q[15 + i] * D), RX(-q[13 + i] * D), RY(-sx * q[19 + i] * D)), el = ch(h, T(0, -0.33, 0), RX(-q[17 + i] * D)), ha = ch(el, T(0, -0.31, 0)); X["s" + i] = h; X["e" + i] = el; X["g" + i] = ha; var a = at(ha, 0, -0.1, 0), b = at(el, 0, 0, 0); pt.push([a[0], a[1] - 0.05, a[2]], [b[0], b[1] - 0.07, b[2]]); }
      leg(1); leg(0); arm(1); arm(0); side = at(head, 0, 0, 0); pt.push([side[0], side[1] - 0.22, 0]); m = at(tor, 0, 0.4, 0); pt.push([m[0], m[1] - 0.2, 0]); m = at(pel, 0, 0, 0); pt.push([m[0], m[1] - 0.17, 0]);
      var lo = 9; pt.forEach(function (p) { if (p[1] < lo) lo = p[1]; }); y = -lo * s + e.hop;                       // the lowest point of the body always touches the grass
      var W0 = ch(T(e.x, y, e.z), Sc(s, s, s)); function w(a) { return mul(W0, a); }
      e.hand = at(w(X.g1), 0, -0.08, 0); e.hands = [0, 1, 2].map(function (i) { return (at(w(X.g1), 0, -0.08, 0)[i] + at(w(X.g0), 0, -0.08, 0)[i]) / 2; }); e.fore = w(X.e1); e.chest = at(w(tor), 0, 0.4, 0); e.head = at(w(head), 0, 0, 0);
      if (!draw) return;
      var tm = w(tor); if (wd > 1) tm = mul(tm, Sc(wd, 1, 1.12)); put("torso", tm, k.j, 0.86, k.j, 0); put("numB", tm, [e.i % 8, Math.floor(e.i / 8), 0], 0, k.j, 2); put("numF", tm, [e.i % 8, Math.floor(e.i / 8), 0], 0, k.j, 2);
      put("hips", mul(w(pel), Sc(wd, 1, wd)), k.p, 0.28, k.p, 0);
      var hc = SKIN[(e.i * 3 + 1) % 5], sk = [hc, hc * 0.7, hc * 0.52];
      put("helm", mul(w(head), Sc(1.08, 1.08, 1.08)), k.h, hc, k.hs, 1); put("mask", mul(w(head), Sc(1.08, 1.08, 1.08)), k.m, 2, k.m, 0);
      for (var i = 0; i < 2; i++) {
        put("pad", ch(tm, T((i ? 1 : -1) * 0.285, 0.575, 0), RZ((i ? -1 : 1) * 0.35)), k.j, 0.8, k.t, 0);
        put("arm", mul(w(X["s" + i]), Sc(wd, 0.33, wd)), k.j, 0.56, sk, 0); put("fore", mul(w(X["e" + i]), Sc(wd, 0.31, wd)), sk, 0.72, k.g, 0); put("hand", w(X["g" + i]), k.g, 2, k.g, 0);
        put("thigh", mul(w(X["h" + i]), Sc(wd, 0.47, wd)), k.p, 2, k.p, 0); put("shin", mul(w(X["k" + i]), Sc(wd, 0.46, wd)), k.p, 0.3, k.s, 0); put("shoe", w(X["f" + i]), k.sh, 2, k.sh, 0);
      }
    }

    // -------------------------------------------------------------- one simulation step
    function act(e, n, dur) { if (!e.act || e.act.n !== n) e.act = { n: n, t: 0, d: dur || 9 }; }
    function steer(e, tx, tz, max, ac, dt) {
      var dx = tx - e.x, dz = tz - e.z, d = Math.hypot(dx, dz) || 1, v = Math.min(max, d * 5), ax = dx / d * v - e.vx, az = dz / d * v - e.vz, a = Math.hypot(ax, az) || 1, k = Math.min(1, ac * dt / a);
      e.vx += ax * k; e.vz += az * k; e.x += e.vx * dt; e.z += e.vz * dt; e.sp = Math.hypot(e.vx, e.vz);
    }
    function face(e, a, r, dt) { e.yaw += angd(e.yaw, a) * (1 - Math.exp(-r * dt)); }
    function settle(e, tg, r, dt) { var k = 1 - Math.exp(-r * dt); for (var i = 0; i < NJ; i++) e.pose[i] += (tg[i] - e.pose[i]) * k; }
    function locomote(e, dt, ball) {                       // legs follow the ground actually covered, so feet do not skate
      var a0 = e.yaw; if (e.sp > 0.7) { face(e, Math.atan2(e.vx, e.vz), 13, dt); e.ph += e.sp * dt / (1.5 + 0.27 * e.sp); e.lean += (cl(-angd(a0, e.yaw) / dt * e.sp * 0.55, -24, 24) - e.lean) * 0.16; runPose(e.tg, e.ph, e.sp, ball); settle(e, e.tg, 26, dt); var f = (e.ph % 0.5) * 2; e.hop = f > 0.5 ? SN((f - 0.5) * TAU) * 0.075 * cl(e.sp / 9, 0, 1) : 0; }
      else { e.lean *= 0.85; e.hop = 0; settle(e, ball ? POSE.stand : POSE.stand, 8, dt); }
      e.pit *= 0.85; e.rol *= 0.85;
    }
    function fall(e, back, dt, yaw) { e.dead += dt; var u = ss(0, 0.42, e.dead); e.pit = lp(e.pit, back ? -84 : 84, 0.06 + u * 0.24); e.lean *= 0.8; e.hop *= 0.8; settle(e, back ? POSE.supine : POSE.prone, 9, dt); if (yaw != null) face(e, yaw, 6, dt); var v = Math.exp(-4.2 * dt); e.vx *= v; e.vz *= v; e.x += e.vx * dt; e.z += e.vz * dt; }
    function dust(x, z, n, up) { for (var i = 0; i < n; i++) PT.push({ x: x + (rnd() - 0.5) * 0.7, y: 0.08, z: z + (rnd() - 0.5) * 0.7, vx: (rnd() - 0.5) * 3.4, vy: 1 + rnd() * (up || 2.6), vz: (rnd() - 0.5) * 3.4, g: 9, s: 0.018 + rnd() * 0.03, l: 0.7, L: 0.7, c: i % 3 ? [0.05, 0.09, 0.05] : [0.3, 0.5, 0.25], a: 1, m: 1, r: rnd() * 6 }); for (i = 0; i < n / 5; i++) PT.push({ x: x, y: 0.12, z: z, vx: (rnd() - 0.5) * 1.6, vy: 0.5, vz: (rnd() - 0.5) * 1.6, g: 0, s: 0.3 + rnd() * 0.3, l: 0.6, L: 0.6, c: [0.55, 0.62, 0.55], a: 0.13, m: 0, r: 0 }); }
    function ring(x, y, z, c, m) { PT.push({ x: x, y: y, z: z, vx: 0, vy: 0, vz: 0, g: 0, s: 0.15, gr: 3.4, l: 0.24, L: 0.24, c: c, a: 0.7, m: m || 3, r: 0 }); }
    function confetti() { var C = [[1, 0.67, 0.1], [0.1, 0.88, 0.54], [1, 1, 1], rgb(TM.home.j)]; for (var i = 0; i < 150; i++) PT.push({ x: BALL.p[0] + (rnd() - 0.5) * 16, y: 5 + rnd() * 9, z: BALL.p[2] + (rnd() - 0.3) * 14, vx: (rnd() - 0.5) * 2, vy: -1 - rnd(), vz: (rnd() - 0.5) * 2, g: 0.15, s: 0.05 + rnd() * 0.05, l: 5, L: 5, c: C[i % 4], a: 1, m: 1, r: rnd() * 6, w: 4 + rnd() * 7, k: 0.55 }); }
    function pocket(t, dt, sack) {                         // linemen: fire out, lock up, work each other
      [["ol1", "dl1"], ["ol2", "dl2"], ["c", "dl2"], ["ol4", "dl3"], ["ol5", "dl4"]].forEach(function (q, i) {
        var a = EK[q[0]], b = EK[q[1]], set = ss(0, 0.5, t), sx = F[a.i][2] * (1 + 0.12 * set), sz = S.los - 0.2 - 1.15 * set - 0.35 * ss(0.6, 2.6, t) + 0.12 * SN(t * 5 + i * 2);
        a.vx = a.vz = 0; steer(a, sx + 0.12 * SN(t * 3.1 + i), sz, 3.4, 40, dt); a.vx = a.vz = 0; face(a, Math.atan2(b.x - a.x, b.z - a.z) * 0.8, 9, dt); a.pit *= 0.9;
        a.tg.set(POSE.block); var w = SN(t * 9 + i * 1.7) * 13; a.tg[0] += w; a.tg[1] -= w; a.tg[2] += w * 0.6; settle(a, a.tg, t < 0.12 ? 5 : 12, dt);
        if (i === 2) return; if (sack && q[1] === "dl4") return;
        b.vx = b.vz = 0; steer(b, a.x + (i === 1 ? 0.45 : 0.1), a.z + 0.98, 4.6, 40, dt); b.vx = b.vz = 0; face(b, PI + (a.x - b.x) * 0.4, 9, dt); b.pit = lp(b.pit, 7, 0.1); b.tg.set(POSE.block); b.tg[0] -= w; b.tg[1] += w; b.tg[8] += 9; settle(b, b.tg, 12, dt);
      });
      var te = EK.te; if (!te.act) { steer(te, 5.4 + t * 0.7, S.los + Math.min(9, t * 5), 6, 14, dt); locomote(te, dt); }
    }
    function qb(t, thr, dt) {
      var e = EK.qb, z0 = S.los - 5; if (t < thr - 0.28) { e.z = cl(z0 - 2.1 * ss(0.15, 0.85, t) + 0.35 * ss(thr - 0.6, thr - 0.28, t), -8.8, 110); e.x = 0; settle(e, t < 0.2 ? POSE.gun : POSE.set, 11, dt); if (t > 0.2) { var w = SN(t * 13) * 15 * (1 - ss(0.7, 1, t)); e.pose[0] += w * 0.3; e.pose[1] -= w * 0.3; e.pose[3] += Math.abs(w) * 0.4; } }
      else if (t < thr - 0.05) settle(e, POSE.cock, 20, dt); else if (t < thr + 0.09) { settle(e, POSE.rel, 34, dt); e.z += dt * 1.6; } else if (t < thr + 0.55) { settle(e, POSE.fol, 13, dt); e.z += dt * 0.9; } else settle(e, POSE.stand, 5, dt);
    }
    function near(e, x, z) { return Math.hypot(e.x - x, e.z - z); }
    function step(dt) {
      var p = P, t = p.t += dt, s = p.s, c = EK[s ? s.who : "qb"], i, e;
      if (p.sack) return stepSack(p, t, dt);
      pocket(t, dt); qb(t, s.thr, dt);
      // the receiver / runner: exactly on his path
      var q = path(s.path, t), L = S.los;
      if (t < s.te) { c.x = q[0]; c.z = L + q[1]; c.vx = q[2]; c.vz = q[3]; c.sp = Math.hypot(q[2], q[3]); }
      var caught = t >= s.tc, reach = t > s.tc - 0.3 && t < s.tc + 0.07;
      if (t < s.te) {
        locomote(c, dt, t > s.tc + 0.07);
        if (reach) { var P0 = s.fin === "one" ? POSE.hi : POSE[s.kind], w = ss(s.tc - 0.3, s.tc - 0.1, t); for (i = 8; i < 21; i++) c.pose[i] = lp(c.pose[i], s.fin === "one" && (i === 13 || i === 15 || i === 17) ? [30, 0, 60, 0, 40][i - 13] : P0[i], w * 0.55); if (s.kind === "hi") c.hop = Math.max(c.hop, (s.td && s.tier === 6 && s.fin !== "pylon" ? 0.75 : 0.28) * SN(cl((t - s.tc + 0.3) / 0.6, 0, 1) * PI)); }
        else if (s.kind === "hi" && t < s.tc + 0.3 && t > s.tc) c.hop = Math.max(c.hop, (s.tier === 6 && s.fin !== "pylon" ? 0.75 : 0.28) * SN(cl((t - s.tc + 0.3) / 0.6, 0, 1) * PI));
        s.cut.forEach(function (k) { var u = 1 - Math.abs(t - k[0]) / 0.2; if (u > 0) { c.lean = lp(c.lean, k[1] * 30, u * 0.5); c.pose[2] += 16 * u; c.pose[3] += 16 * u; } if (t >= k[0] && !k[2]) { k[2] = 1; dust(c.x, c.z, 16); } });
        if (s.spin && t > s.spin && t < s.spin + 0.42) c.yaw += TAU * dt / 0.42;
        if (s.stiff && t > s.stiff[0] && t < s.stiff[1]) { c.pose[13] = lp(c.pose[13], 78, 0.5); c.pose[15] = lp(c.pose[15], 52, 0.5); c.pose[17] = lp(c.pose[17], 8, 0.5); }
        if (s.fin === "pylon" && t > s.te - 0.3) { var u2 = ss(s.te - 0.3, s.te, t); c.pit = 70 * u2; c.hop = 0.55 * SN(u2 * PI * 0.75); for (i = 0; i < NJ; i++) c.pose[i] = lp(c.pose[i], POSE.dive[i], u2 * 0.4); }
        if (s.fin === "toe" && t > s.tc) { c.pose[4] = c.pose[5] = -46; c.pose[2] = c.pose[3] = 12; c.pose[0] = c.pose[1] = -6; c.lean = lp(c.lean, -26, 0.2); }
        if (caught && Math.floor(c.ph * 2) !== c.fs) { c.fs = Math.floor(c.ph * 2); if (c.sp > 6) dust(c.x, c.z, 4, 1.6); }
      } else finish(s, c, t, dt);
      if (caught && !p.hit) { p.hit = 1; ring(c.hands[0], c.hands[1], c.hands[2], rgb(Base.colors[s.tier]), 3); S.hype = s.tier >= 3 ? 0.9 : 0.5; p.shake = s.tier >= 4 ? 0.3 : 0.12; }
      if (s.td && t >= s.tl && !p.td) { p.td = 1; S.hype = 1.4; confetti(); }
      defence(s, c, t, dt);
      // blockers downfield and the other receiver
      ["wrL", "wrR", "rb"].forEach(function (k) { if (k === s.who) return; e = EK[k]; var f = F[e.i]; if (k === "rb") { steer(e, -2.4, L - 5.6 - 0.8 * ss(0, 0.8, t), 4, 14, dt); if (e.sp > 0.8) locomote(e, dt); else settle(e, POSE.block, 6, dt), face(e, 0, 5, dt); return; } var far = caught ? c.z + (s.td ? 1 : 3) : L + Math.min(9, t * 7); steer(e, caught ? c.x + (f[2] < 0 ? -5 : 5) : f[2], Math.max(e.z, Math.min(far, e.z + 9)), caught ? 11 : 8, 18, dt); if (s.td && t > s.te && near(e, c.x, c.z) < 5) { settle(e, POSE.up, 8, dt); face(e, Math.atan2(c.x - e.x, c.z - e.z), 8, dt); e.hop = Math.abs(SN(t * 7)) * 0.3; } else locomote(e, dt); });
      ball(s, c, t, dt);
    }
    function finish(s, c, t, dt) {
      var u = t - s.te, tk = s.tk && EK[s.tk];
      if (!c.end) { c.end = 1; var h = path(s.path, s.te - 0.02); c.vx = h[2] * 0.36; c.vz = h[3] * 0.3; c.x = h[0]; c.z = S.los + (s.td ? h[1] : s.g) - (s.td ? 0 : 0.35); if (!s.td) { dust(c.x, c.z, 34, 3.6); P.shake = s.fin === "hit" ? 0.55 : 0.4; S.hype = 1; } else if (s.fin === "pylon") dust(c.x, c.z, 26, 3); }
      if (!s.td) { var z1 = S.los + s.g; fall(c, s.fin === "hit", dt); if (c.z > z1) c.z = z1; if (s.tier === 3 && u > 0.75) { /* he stays down; the first-down signal is the HUD's job */ } return; }
      if (s.fin === "pylon" || s.fin === "one" || s.fin === "toe") { if (u < 0.75) { fall(c, s.fin === "one", dt); return; } }
      c.vx *= 0.9; c.vz *= 0.9; c.x += c.vx * dt; c.z += c.vz * dt; c.pit *= 0.86; c.lean *= 0.85; c.hop *= 0.8; face(c, PI + 0.35, 7, dt);
      var b = u - (s.fin === "walk" ? 0.1 : 0.75); if (b > 0.35 && b < 0.6) { settle(c, POSE.spike, 24, dt); if (!P.spk) { P.spk = 1; } } else if (b <= 0.35) settle(c, POSE.up, 13, dt); else { settle(c, POSE.flex, 9, dt); c.hop = Math.max(0, SN((b - 0.6) * 8)) * 0.12; }
    }
    function defence(s, c, t, dt) {
      var L = S.los, open = t < s.tc;
      E.forEach(function (e) {
        if (e.o || e.k.slice(0, 2) === "dl") return; var f = F[e.i], i, dv = null;
        for (i = 0; i < s.dive.length; i++) if (s.dive[i][0] === e.k) dv = s.dive[i];
        if (e.k === s.tk && t > s.tc - 0.1) {              // the man who makes the tackle arrives exactly on time, from the side or behind
          var h = path(s.path, s.te - 0.02), sd = s.fin === "hit" ? 1 : -0.55, tx = h[0] + (e.k === "sR" || e.k === "cbR" ? 0.45 : -0.45), tz = L + s.g - 0.35 + (sd > 0 ? 0.75 : -0.75);
          if (!e.h0) { e.h0 = [e.x, e.z, e.vx, e.vz, t]; }
          if (t < s.te) { var d = s.te - e.h0[4], u = (t - e.h0[4]) / d, u2 = u * u, u3 = u2 * u, ox = e.x, oz = e.z, ez = sd > 0 ? -5 : h[3] * 1.15, a = 2 * u3 - 3 * u2 + 1, b = u3 - 2 * u2 + u, k = 3 * u2 - 2 * u3, m = u3 - u2; e.x = a * e.h0[0] + b * e.h0[2] * d + k * tx + m * (h[2] + (h[0] - tx) * 2) * d; e.z = a * e.h0[1] + b * e.h0[3] * d + k * tz + m * ez * d; e.vx = (e.x - ox) / dt; e.vz = (e.z - oz) / dt; e.sp = Math.min(12, Math.hypot(e.vx, e.vz)); locomote(e, dt); var w = ss(s.te - 0.24, s.te, t); if (w > 0) { for (i = 0; i < NJ; i++) e.pose[i] = lp(e.pose[i], POSE.wrap[i], w * 0.6); e.pit = (sd > 0 ? 30 : 44) * w; face(e, Math.atan2(c.x - e.x, c.z - e.z), 20, dt); e.hop = 0.1 * w; } }
          else { if (!e.end) { e.end = 1; e.vx = c.vx; e.vz = c.vz; } e.dead += dt; e.pit = lp(e.pit, 82, 0.13); settle(e, POSE.down, 9, dt); e.hop = 0.2 * ss(0, 0.3, e.dead); var v = Math.exp(-4.2 * dt); e.vx *= v; e.vz *= v; e.x += e.vx * dt; e.z = Math.min(e.z + e.vz * dt, L + s.g + 0.8); }
          return;
        }
        if (dv && t > dv[1] - 0.95) {                      // a diving miss
          if (e.dead || t >= dv[1] - 0.16) { if (!e.fl) { e.fl = 1; var g = path(s.path, dv[1] + 0.05), dx = g[0] + dv[2] * 0.95 - e.x, dz = L + g[1] - 0.35 - e.z, dd = Math.hypot(dx, dz) || 1; e.vx = dx / dd * 8.5; e.vz = dz / dd * 8.5; e.yaw = Math.atan2(dx, dz); } e.dead += dt; e.pit = lp(e.pit, 84, 0.17); e.hop = 0.5 * SN(cl(e.dead / 0.42, 0, 1) * PI); settle(e, e.dead < 0.55 ? POSE.dive : POSE.prone, 15, dt); if (e.dead > 0.4 && !e.end) { e.end = 1; dust(e.x, e.z, 20); } var vv = Math.exp((e.dead > 0.4 ? -5 : -0.6) * dt); e.vx *= vv; e.vz *= vv; e.x += e.vx * dt; e.z += e.vz * dt; return; }
          var r = path(s.path, dv[1]), px = r[0] + dv[2] * 2.7, pz = L + r[1] + 1.5, left = Math.max(0.08, dv[1] - 0.16 - t); steer(e, px, pz, Math.min(13, near(e, px, pz) / left * 1.1), 60, dt); locomote(e, dt); return;
        }
        var cover = open && ((e.k === "cbR" && s.who === "wrR") || (e.k === "cbL" && s.who === "wrL"));
        if (cover) { var g2 = path(s.path, t - 0.1), lag = s.tier === 6 && s.fin !== "pylon" ? 0.75 : 1.5 + s.tier * 0.16, side = s.tk === 'cbR' || s.tk === 'sR' || s.tk == null && s.who === 'wrL' ? 1 : -1, ahead = t < 0.75; if (ahead) { steer(e, f[2] + (g2[0] - f[2]) * 0.6, L + Math.max(f[3], g2[1] + 2.2), 9, 26, dt); face(e, PI, 9, dt); e.ph -= e.sp * dt / 2.4; backPose(e.tg, e.ph); settle(e, e.tg, 16, dt); return; } steer(e, g2[0] + side * 0.85, L + g2[1] - lag * ss(0.75, 1.6, t) + 0.2, Math.max(17, c.sp * 1.12), 70, dt); locomote(e, dt); if (s.tier === 6 && t > s.tc - 0.3) { for (i = 13; i < 19; i++) e.pose[i] = lp(e.pose[i], POSE.hi[i], 0.4); e.hop = Math.max(e.hop, 0.42 * SN(cl((t - s.tc + 0.3) / 0.6, 0, 1) * PI)); } return; }
        if (open) { var deep = e.k[0] === "s" ? Math.min(s.air + 5, 12 + t * 7) : e.k === "lbL" || e.k === "lbR" ? 5 + 2.6 * ss(0.4, 1.4, t) : 6 + t * 4; var aim = t > s.thr + 0.15 ? 0.35 : 0.08; steer(e, lp(f[2], c.x, aim), L + Math.min(deep, 100 - L + 8), e.k[0] === "s" ? 8 : 5.5, 16, dt); if (t > s.thr + 0.1) locomote(e, dt); else { face(e, PI, 9, dt); e.ph -= e.sp * dt / 2.2; backPose(e.tg, e.ph); settle(e, e.tg, 14, dt); } return; }
        if (t > s.te) { steer(e, c.x + (e.i % 2 ? 2.6 : -2.8) * (1 + (e.i % 3) * 0.4), c.z + 1.8 + (e.i % 4) * 0.9, s.td ? 2 : 5, 16, dt); if (e.sp > 1.2) locomote(e, dt); else { settle(e, s.td ? POSE.stand : POSE.stand, 5, dt); if (s.td) e.pose[11] = lp(e.pose[11], 28, 0.1); face(e, Math.atan2(c.x - e.x, c.z - e.z), 5, dt); } return; }
        var n = s.chase.indexOf(e.k), mx = c.sp * (n >= 0 ? 0.97 : 0.8); var os = s.tk === 'cbR' || s.tk === 'sR' ? 1 : -1; steer(e, c.x + (n < 0 && (e.x - c.x) * os < 0 ? -7.5 * os : os * (n < 0 ? 5 : 1.9 + n * 1.1)), c.z - 1.2 - Math.max(0, n) * 1.1 + (e.z > c.z ? 3 : 0), Math.max(6, mx), 30, dt); locomote(e, dt);
      });
      if (cam && t > s.thr + 0.3) E.forEach(function (e) {
        if (e === c || e.k === s.tk || e.dead) return; var ax = cam.e[0], az = cam.e[2], bx = c.x - ax, bz = c.z - az, l2 = bx * bx + bz * bz || 1, u = cl(((e.x - ax) * bx + (e.z - az) * bz) / l2, -0.25, 0.94), px = ax + bx * u, d = e.x - px, w = 2.1 - 0.6 * u; if (Math.hypot(d, e.z - (az + bz * u)) < w) e.x += (d >= 0 ? 1 : -1) * Math.min(w - Math.abs(d), 20 * dt);
      });
      for (var i = 0; i < E.length; i++) for (var j = i + 1; j < E.length; j++) { var a = E[i], b = E[j]; if (a.dead || b.dead || a.k === s.tk || b.k === s.tk) continue; var dx = b.x - a.x, dz = b.z - a.z, d = Math.hypot(dx, dz); if (d < 0.8 && d > 0.001) { var k = (0.8 - d) / d * 0.5; if (a !== c) { a.x -= dx * k; a.z -= dz * k; } if (b !== c) { b.x += dx * k; b.z += dz * k; } } }
    }
    function ball(s, c, t, dt) {
      var B = BALL; if (t < 0.24) { B.hold = null; var q = EK.qb.hands || [0, 1, S.los - 5], u = cl(t / 0.24, 0, 1); B.p = [lp(0, q[0], u), lp(0.25, q[1], u) + 0.35 * SN(u * PI), lp(S.los - 0.1, q[2], u)]; B.dir = [0, 0.15, -1]; }
      else if (t < s.thr) B.hold = "qb2";
      else if (t < s.tc) { if (!B.from) B.from = EK.qb.hand.slice(); var v = (t - s.thr) / (s.tc - s.thr), tx = s.ct[0], tz = S.los + s.ct[1], ty = s.kind === "hi" ? (s.tier === 6 && s.fin !== "pylon" ? 3.0 : 2.5) : 1.45; if (v > 0.8) { var w = ss(0.8, 1, v), h = s.fin === "one" ? c.hand : c.hands; tx = lp(tx, h[0], w); ty = lp(ty, h[1], w); tz = lp(tz, h[2], w); } var o = B.p; B.p = [lp(B.from[0], tx, v), lp(B.from[1], ty, v) + s.arc * 4 * v * (1 - v), lp(B.from[2], tz, v)]; B.hold = null; if (v > 0.03) B.dir = nrm([B.p[0] - o[0], B.p[1] - o[1], B.p[2] - o[2]]); B.spin = t * 40; TR.push(B.p.slice()); if (TR.length > 26) TR.shift(); }
      else if (s.td && P.spk) { if (!B.sv) { B.sv = [0.6, -13, -1]; B.p = c.hand.slice(); } B.hold = null; B.p = [B.p[0] + B.sv[0] * dt, B.p[1] + B.sv[1] * dt, B.p[2] + B.sv[2] * dt]; B.sv[1] -= 11 * dt; if (B.p[1] < 0.13 && B.sv[1] < 0) { B.p[1] = 0.13; B.sv = [1.4, B.sv[1] < -9 ? 6.2 : -B.sv[1] * 0.45, -0.8]; dust(B.p[0], B.p[2], 12); P.shake = 0.25; } B.dir = [SN(t * 9), CS(t * 9), 0.3]; }
      else { B.hold = "run"; if (t < s.tc + 0.16) B.hold = s.fin === "one" ? "one" : "two"; TR.shift(); TR.shift(); }
    }
    function stepSack(p, t, dt) {
      var q = EK.qb, r = EK.dl4, L = S.los, T0 = 1.5; pocket(t, dt, true); defIdle(t, dt);
      if (t < T0) { q.z = cl(L - 5 - 2.4 * ss(0.15, 0.9, t), -8.8, 110); settle(q, t < 0.2 ? POSE.gun : POSE.set, 11, dt); if (t > 1.1) q.pose[12] = lp(q.pose[12], 60, 0.1); var u = t, px = u < 0.75 ? 5.6 : 0.5, pz = u < 0.75 ? L - 2.6 : q.z + 0.5; steer(r, px, pz, u < 0.75 ? 8.5 : Math.max(8, near(r, px, pz) / Math.max(0.08, T0 - t)), 38, dt); locomote(r, dt); if (t > T0 - 0.22) { var w = ss(T0 - 0.22, T0, t); for (var i = 0; i < NJ; i++) r.pose[i] = lp(r.pose[i], POSE.wrap[i], w * 0.6); r.pit = 34 * w; } BALL.hold = t < 0.24 ? null : "qb2"; if (t < 0.24) { var h = q.hands || [0, 1, L - 5]; BALL.p = [0, lp(0.3, h[1], t / 0.24), lp(L, h[2], t / 0.24)]; BALL.dir = [0, 0, -1]; } }
      else { if (!p.hit) { p.hit = 1; q.yaw = 0.35; q.vx = -3; q.vz = -5; r.vx = -3; r.vz = -5; dust(q.x, q.z, 36, 3.6); p.shake = 0.6; } fall(q, true, dt); r.dead += dt; r.pit = lp(r.pit, 82, 0.12); r.hop = 0.26 * ss(0, 0.3, r.dead); settle(r, POSE.down, 8, dt); var v = Math.exp(-4.2 * dt); r.vx *= v; r.vz *= v; r.x += r.vx * dt; r.z += r.vz * dt; BALL.hold = "run"; }
    }
    function defIdle(t, dt) { E.forEach(function (e) { var k = e.k, f = F[e.i]; if (k.slice(0, 2) === "dl" || k.slice(0, 2) === "ol" || k === "c" || k === "qb" || k === "te") return; if (e.o) steer(e, f[2] * (k === "rb" ? 1.6 : 1), S.los + (k === "rb" ? -3 : Math.min(9, t * 6)), 8, 18, dt); else steer(e, f[2], S.los + f[3] + t * 2.6, 6, 14, dt); locomote(e, dt); }); }

    // -------------------------------------------------------------- camera: behind the quarterback, with the ball, then chasing the runner
    function camGoal() {
      var L = S.los, t = P ? P.t : after ? after.t : 0, s = P ? P.s : after && after.s, as = W / Math.max(1, H), nar = cl((1.1 - as) / 0.65, 0, 1), b = BALL.p, o = { e: [0.0, lp(4.6, 6.6, nar), L - lp(13, 15.5, nar)], l: [0, 0.6, L + 3.5], f: lp(40, 56, nar), r: 3.2 };
      if (!P && !after) { o.e[0] = SN(S.t * 0.22) * 0.9; o.r = 2.2; return o; }
      if (P && P.sack || after && after.sack) { var q = EK.qb; if (t > 0.9) { o.e = [q.x + 4.4, 1.9, q.z - 5.6 - 1.2 * nar]; o.l = [q.x, 0.8, q.z]; o.r = 3.4; o.f = lp(38, 50, nar); } return o; }
      var c = EK[s.who], back = lp(5.2, 6.1, nar), cs = s.tk === 'cbR' || s.tk === 'sR' ? -1 : 1;
      if (t < s.thr + 0.05) { if (s.tier >= 3) { o.e[1] += 0.6 * ss(0.2, 1.2, t); } return o; }
      if (t < s.tc) { var v = ss(s.thr, s.tc, t); o.e = [lp(0, c.x * 0.86 + cs * 1.3 * ss(0.5, 1, v), v), lp(6, 3.6, v) + s.arc * 0.42 * SN(v * PI), lp(L - 12, c.z - back - 1.2, v)]; o.l = [lp(b[0], c.x, 0.55 + 0.4 * v), lp(b[1] * 0.45, 1.5, v), lp(b[2] + 6, c.z + 2.5, v)]; o.r = lp(4, 11, v); o.f = lp(52, 50, v); return o; }
      if (t < s.te) { var z = s.te - t, h = cl(-c.vx * 0.09, -0.9, 0.9); o.e = [c.x + cs * 1.7 + h, 2.0, c.z - back * 0.86]; o.l = [c.x + c.vx * 0.12 - cs * 0.15, 1.3, c.z + 3.2]; o.r = 10; o.f = lp(52, 58, cl(c.sp / 14, 0, 1)) * (z < 0.25 ? 0.97 : 1); return o; }
      var u = t - s.te; if (s.td) { o.e = [c.x - 2.6 + u * 0.5, 1.15 + u * 0.12, c.z - (5.4 + nar * 1.4)]; o.l = [c.x, 1.15, c.z]; o.f = lp(40, 48, nar); o.r = 3.6; return o; }
      o.e = [c.x + cs * (2.7 + SN(u * 0.35) * 1.5), 1.75 + u * 0.12, c.z - 5.2 - nar]; o.l = [c.x, 0.55, c.z + 0.3]; o.f = lp(38, 48, nar); o.r = 3.2; return o;
    }
    function camStep(dt, snap) { var g = camGoal(), k, i; if (!cam || snap) { cam = { e: g.e.slice(), l: g.l.slice(), f: g.f }; return; } k = 1 - Math.exp(-g.r * dt); for (i = 0; i < 3; i++) { cam.e[i] += (g.e[i] - cam.e[i]) * k; cam.l[i] += (g.l[i] - cam.l[i]) * k; } cam.f += (g.f - cam.f) * k; }

    // -------------------------------------------------------------- draw
    function resize() { var r = canvas.getBoundingClientRect(), w = r.width || canvas.clientWidth, h = r.height || canvas.clientHeight; if (!w || !h) return; var d = Math.min(window.devicePixelRatio || 1, slow ? 1.25 : 2); if (w === W && h === H && d === dpr) return; W = w; H = h; dpr = d; glc.width = Math.round(w * d); glc.height = Math.round(h * d); stale = true; }
    function tick3(t, a, b) { gl.activeTexture(gl.TEXTURE0 + t); gl.bindTexture(gl.TEXTURE_2D, a); }
    function render() {
      if (!W) resize(); if (!W) return; var k, i, e; for (k in M) M[k].c = 0;
      E.forEach(function (q) { body(q, Math.hypot(q.x - cam.e[0], q.z - cam.e[2]) > 1.7); });
      var B = BALL, h = B.hold, bm; if (h) { var c = h === "c" ? EK.c : h.slice(0, 2) === "qb" ? EK.qb : EK[P && P.s ? P.s.who : after && after.s ? after.s.who : "qb"]; if (h === "c") { B.p = [0, 0.13, S.los - 0.05]; bm = ch(T(0, 0.13, S.los - 0.05), RX(PI / 2)); } else if (h === "run") { bm = ch(c.fore, T(-0.09, -0.17, 0.075), RZ(0.12)); B.p = at(bm, 0, 0, 0); } else { var pt = h === "one" || h === "qb2" && P && P.s && P.t > P.s.thr - 0.26 ? c.hand : c.hands; B.p = pt.slice(); bm = ch(T(pt[0], pt[1], pt[2]), RY(c.yaw + 0.5), RX(1.15)); } } else { var d = B.dir || [0, 0, 1]; bm = ch(T(B.p[0], B.p[1], B.p[2]), RY(Math.atan2(d[0], d[2])), RX(PI / 2 - Math.asin(cl(d[1], -1, 1))), RY(B.spin || 0), Sc(1.5, 1.5, 1.5)); }
      put("ball", bm, [0.46, 0.22, 0.1], 0, [1, 1, 1], 3);
      var Y = [1, 0.8, 0.12], O = [1, 0.42, 0.05]; put("post", T(0, 0, -10.3), Y, 2, Y, 0); put("post", T(0, 0, 110.3), Y, 2, Y, 0); [-26.7, 26.7].forEach(function (x) { [-0.1, 100.1, -10, 110].forEach(function (z) { put("pyl", T(x, 0, z), O, 2, O, 0); }); });
      for (k in M) { e = M[k]; if (!e.c || !e.b) continue; gl.bindBuffer(gl.ARRAY_BUFFER, e.b); gl.bufferSubData(gl.ARRAY_BUFFER, 0, e.d.subarray(0, e.c * STR)); }
      function all(skip) { for (var n in M) { var o = M[n]; if (!o.c || skip && (n === "numB" || n === "numF" || n === "mask")) continue; gl.bindVertexArray(o.a); gl.drawElementsInstanced(gl.TRIANGLES, o.n, gl.UNSIGNED_SHORT, 0, o.c); } }
      // shadow map, centred on what the camera looks at
      var fx = cam.l[0], fz = lp(cam.l[2], cam.e[2], 0.12), R = 17, ey = [fx - 0.55 * 30, 0.95 * 30, fz - 0.42 * 30], lv = view(ey, [fx, 0, fz]), LM = mul(new Float32Array([1 / R, 0, 0, 0, 0, 1 / R, 0, 0, 0, 0, 1 / 30, 0, 0, 0, -1.15, 1]), lv);
      gl.enable(gl.DEPTH_TEST); gl.disable(gl.BLEND); gl.disable(gl.CULL_FACE); gl.depthMask(true); gl.bindFramebuffer(gl.FRAMEBUFFER, shFb); gl.viewport(0, 0, 1024, 1024); gl.clear(gl.DEPTH_BUFFER_BIT); gl.useProgram(PG.s.p); gl.uniformMatrix4fv(PG.s.u.uVP, false, LM); all(true);
      gl.bindFramebuffer(gl.FRAMEBUFFER, null); gl.viewport(0, 0, glc.width, glc.height); gl.clearColor(0.03, 0.043, 0.05, 1); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      var sh = (P && P.shk || 0), v = view([cam.e[0] + SN(S.t * 71) * sh * 0.13, cam.e[1] + SN(S.t * 83) * sh * 0.1, cam.e[2]], cam.l, SN(S.t * 64) * sh * 0.012), VP = mul(persp(cam.f * D, W / H, 0.4, 260, 1 - 2 * S.ay), v), T1 = S.t % 1000;
      function com(g) { gl.useProgram(g.p); gl.uniformMatrix4fv(g.u.uVP, false, VP); if (g.u.uEye) gl.uniform3fv(g.u.uEye, cam.e); if (g.u.uL) gl.uniformMatrix4fv(g.u.uL, false, LM); if (g.u.uSh) gl.uniform1i(g.u.uSh, 0); if (g.u.uT) gl.uniform1f(g.u.uT, T1); }
      tick3(0, shTex); tick3(1, numTex); tick3(2, paintTex); tick3(3, ledTex);
      com(PG.m); gl.uniform1i(PG.m.u.uNum, 1); all();
      com(PG.g); gl.uniform1i(PG.g.u.uPaint, 2); gl.uniform3fv(PG.g.u.uEZ, rgb(TM.ez)); gl.uniform3fv(PG.g.u.uEZ2, rgb(TM.ezt)); gl.uniform3fv(PG.g.u.uTurf, rgb(TM.turf)); gl.uniform3f(PG.g.u.uLine, S.lineAt == null ? S.los : S.lineAt, S.fd >= 100 ? -99 : S.fd, S.line); gl.bindVertexArray(field.a); gl.drawElements(gl.TRIANGLES, field.n, gl.UNSIGNED_SHORT, 0);
      com(PG.c); gl.uniform1i(PG.c.u.uLed, 3); gl.uniform1f(PG.c.u.uHype, S.hype); TM.crowd.forEach(function (x, n) { gl.uniform3fv(PG.c.u["uC" + (n + 1)], rgb(x)); }); gl.bindVertexArray(bowl.a); gl.drawElements(gl.TRIANGLES, bowl.n, gl.UNSIGNED_SHORT, 0);
      particles(VP, v);
    }
    var LAMPS = []; [[-70, -14], [70, -14], [-72, 50], [72, 50], [-70, 114], [70, 114], [-26, 136], [26, 136]].forEach(function (q) { for (var i = 0; i < 5; i++) LAMPS.push([q[0] + (Math.abs(q[0]) > 40 ? 0 : (i - 2) * 2.6), 44, q[1] + (Math.abs(q[0]) > 40 ? (i - 2) * 2.6 : 0)]); });
    function particles(VP, v) {
      var n = 0, a = partA; function add(x, y, z, s, c, al, r, m, k) { if (n >= PN) return; a.set([x, y, z, s, c[0], c[1], c[2], al, r || 0, m, k || 1, 0], n * 12); n++; }
      LAMPS.forEach(function (l, i) { add(l[0], l[1], l[2], 2.4, [1, 0.98, 0.92], 0.95, 0, 2); if (i % 5 === 2) add(l[0], l[1], l[2], 19, [0.8, 0.9, 1], 0.17, 0, 2); });
      var c = rgb(Base.colors[P && P.s ? P.s.tier : 1]), i; for (i = 1; i < TR.length; i++) { var u = i / TR.length, p = TR[i], q = TR[i - 1]; add(p[0], p[1], p[2], 0.05 + 0.13 * u, c, 0.6 * u * u, 0, 0); add((p[0] + q[0]) / 2, (p[1] + q[1]) / 2, (p[2] + q[2]) / 2, 0.05 + 0.13 * u, c, 0.6 * u * u, 0, 0); }
      PT.forEach(function (p) { var f = cl(p.l / p.L * 1.6, 0, 1); add(p.x, p.y, p.z, p.s, p.c, p.a * f, p.r, p.m, p.k ? Math.abs(CS(p.r * 1.3)) * 1.2 + 0.1 : 1); });
      gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); gl.depthMask(false); gl.useProgram(PG.p.p); gl.uniformMatrix4fv(PG.p.u.uVP, false, VP); gl.uniform3f(PG.p.u.uR, v[0], v[4], v[8]); gl.uniform3f(PG.p.u.uU, v[1], v[5], v[9]); gl.bindVertexArray(quad); gl.bindBuffer(gl.ARRAY_BUFFER, partBuf); gl.bufferSubData(gl.ARRAY_BUFFER, 0, a.subarray(0, n * 12)); gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, n); gl.depthMask(true); gl.disable(gl.BLEND); gl.bindVertexArray(null);
    }

    // -------------------------------------------------------------- the loop: fixed steps, drawn once per frame
    function idle(dt) { E.forEach(function (e) { var b = SN(S.t * 1.9 + e.i * 1.3), q = POSE[e.st]; e.tg.set(q); if (e.st !== "line") { e.tg[8] += b * 1.6; e.tg[0] += b * 1.5; e.tg[2] += b * 2.4; e.tg[13] += b * 3; e.tg[14] -= b * 2; } else e.tg[11] += b * 2; if (e.st === "cr" && !e.o) { var w = SN(S.t * 3.1 + e.i); e.tg[0] += w * 6; e.tg[1] -= w * 6; } settle(e, e.tg, 8, dt); }); }
    function one(dt) {
      S.t += dt; S.hype = Math.max(P || after ? 0.12 : 0.1, S.hype - dt * 0.22);
      if (P) { step(dt); if (P) { P.shk = Math.max(0, (P.shake ? (P.shk = P.shake, P.shake = 0, P.shk) : P.shk || 0) - dt * 1.3); } }
      else if (after) { after.t += dt; if (after.s) { P = after; try { finish(after.s, EK[after.s.who], after.t, dt); defence(after.s, EK[after.s.who], after.t, dt); ball(after.s, EK[after.s.who], after.t, dt); } finally { P = null; } } }
      else idle(dt);
      for (var i = PT.length - 1; i >= 0; i--) { var p = PT[i]; p.l -= dt; if (p.l <= 0) { PT.splice(i, 1); continue; } p.vy -= p.g * dt; p.x += p.vx * dt; p.y = Math.max(0.03, p.y + p.vy * dt); p.z += p.vz * dt; if (p.gr) p.s += p.gr * dt; if (p.w) p.r += p.w * dt; }
      E.forEach(function (e) { body(e, false); });
      camStep(dt);
      if (P && P.t >= P.tEnd) endPlay();
    }
    function endPlay() { var p = P; if (!p) return; P = null; after = p; S.next = p.next; if (p.done) { var d = p.done; p.done = null; d(); } }
    function frame(now) {
      raf = 0; if (!on || dead) return; var dt = Math.min(0.1, (now - last) / 1000 || 0); last = now; acc += dt;
      if (P || after) { if (dt > 0.034) slow0++; else slow0 = Math.max(0, slow0 - 1); if (slow0 > 40 && !slow) { slow = 1; resize(); } }
      var n = 0; while (acc >= DT - 1e-6 && n++ < 6) { acc -= DT; one(DT); if (!on) return; } if (n > 6) acc = 0;
      render(); need();
    }
    var slow0 = 0;
    function need() { if (!raf && on && !dead && !document.hidden) { last = performance.now(); raf = requestAnimationFrame(frame); } }
    function show(v) { if (v === on || v && !canvas.parentNode) return; if (v && glc.parentNode !== canvas.parentNode) canvas.parentNode.insertBefore(glc, canvas.nextSibling); on = v; glc.style.display = v ? "" : "none"; canvas.style.visibility = v ? "hidden" : ""; if (v) { if (!PG) { try { build(); } catch (e) { dead = true; on = false; glc.style.display = "none"; canvas.style.visibility = ""; if (window.console) console.warn(e.message); return; } } resize(); if (!P && !after) lineup(); camStep(0, true); need(); } else if (raf) { cancelAnimationFrame(raf); raf = 0; } }
    function scene(p, fd) { P = null; after = null; S.los = cl(p, 0, 100); S.lineAt = null; S.fd = fd == null ? S.los + 10 : fd; S.next = null; BALL.from = BALL.sv = null; players().forEach(function (e) { e.end = e.fl = e.h0 = 0; }); lineup(); if (on) { E.forEach(function (e) { body(e, false); }); camStep(0, true); need(); } }
    function advance() { if (after && S.next) { var n = S.next; scene(n[0], n[1]); } }
    glc.addEventListener("webglcontextlost", function (e) { e.preventDefault(); var d = P && P.done; P = null; show(false); dead = true; if (d) d(); });   // fall back to the 2D field for the rest of the visit
    document.addEventListener("visibilitychange", function () { if (document.hidden) { if (raf) { cancelAnimationFrame(raf); raf = 0; } } else need(); });
    window.addEventListener("resize", function () { resize(); need(); });

    // -------------------------------------------------------------- the same interface as play-field.js
    var api = {}; for (var key in base) api[key] = base[key];
    function start(o, sack) {
      base.skip(true); scene(o.p0, o.fd0); var s = sack ? null : book(o), g = sack ? 0 : o.gain, end = o.p0 + g; if (end >= 100) end = o.score ? 100 : end;
      P = { s: s, sack: sack, t: 0, tEnd: sack ? 2.35 : s.end, tc: sack ? 1.5 : s.tc, tier: o.tier || 0, next: [cl(end, 0, 100), o.fd1 == null ? end + 10 : o.fd1] }; if (s) s.cut = s.cut.map(function (c) { return c.slice(); });
      rnd = rng(Base.hash(String(o.seed || o.p0))); if (reduced()) { while (P.t < P.tEnd - 0.5) { S.t += DT; step(DT); E.forEach(function (e) { body(e, false); }); } PT.length = 0; P.shk = P.shake = 0; camStep(0, true); } need(); return P;
    }
    api.is3d = function () { return on; };
    api.resize = function () { base.resize(); resize(); need(); };
    api.setNumber = function (n) { base.setNumber(n); S.num = n; if (E && TM.nums.qb == null && EK.qb.n !== n) { EK.qb.n = n; if (PG) paint(); } if (on) advance(); };
    api.setView = function (y, play) { base.setView(y, play); if (dead) return; S.ay = play ? 0.54 : 0.42; show(!!play); };
    api.setScene = function (p, fd, o) { base.setScene(p, fd, o); scene(p, fd); };
    api.kick = function () { show(false); return base.kick(); };
    api.reset = function (p, fd) { base.reset(p, fd); if (on) scene(p, fd); };
    api.play = function (o, done) { if (!on) return base.play(o, done); base.setScene(Math.min(100, o.p0 + (o.score ? 0 : o.gain)), o.fd1); var p = start(o, false); p.done = done; return p; };
    api.sack = function (o, done) { if (!on) return base.sack(o, done); var p = start(o, true); p.done = done; return p; };
    api.skip = function (quiet) { if (!on) return base.skip(quiet); if (!P) return false; if (quiet) { scene(S.los, S.fd); return false; } while (P && P.t < P.tEnd - DT) { S.t += DT; step(DT); E.forEach(function (e) { body(e, false); }); } PT.length = Math.min(PT.length, 200); camStep(0, true); endPlay(); return true; };
    api.playing = function () { return on ? !!P : base.playing(); };
    api.caught = function () { return on ? !!P && P.t >= P.tc : base.caught(); };
    api.seek = function (t) { if (!on) return base.seek(t); if (!P) return; if (t == null) { need(); return; } while (P && P.t < t) one(DT); render(); if (raf) { cancelAnimationFrame(raf); raf = 0; } };
    api.ballPoint = function () { return on ? { x: W / 2, y: H * S.ay } : base.ballPoint(); };
    api.setTeam = function (sk) {
      base.setTeam(sk); var ok = sk && sk.home && sk.away && sk.home.uniform && sk.away.uniform, th = window.TEAM_THEMES || {};
      if (!ok) TM = KIT; else {
        var h = sk.home.uniform, a = sk.away.uniform, H0 = th[sk.home.code] || {}, w = "#f1f3f7", lum = function (x) { var c = rgb(x); return 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2]; };
        TM = { home: { j: h.jersey, t: h.trim, p: h.pants, s: h.jersey, h: h.helmet, hs: h.stripe || h.trim, n: h.num }, away: { j: w, t: a.jersey, p: lum(a.pants) > 0.8 ? a.jersey : a.pants, s: a.jersey, h: a.helmet, hs: a.stripe || a.trim, n: lum(a.jersey) > 0.8 ? a.trim : a.jersey }, ez: h.jersey, ezt: h.num, turf: KIT.turf, name: String(H0.name || sk.home.code).toUpperCase(), name2: String(sk.home.stadium || "THE DAILY DRIVE").toUpperCase(), crowd: [h.jersey, h.trim, a.jersey], nums: {} };
        var N = sk.home.numbers || {}; if (N.qb && N.qb[0] != null) TM.nums.qb = N.qb[0];
      }
      players().forEach(function (e) { var m = SLOT[e.o ? "o" : "d"][e.k], src = ok ? (e.o ? sk.home : sk.away).numbers || {} : {}, v = src[m[0]] && src[m[0]][m[1]]; e.n = v != null ? v : F[e.i][4]; }); EK.qb.n = TM.nums.qb != null ? TM.nums.qb : S.num; KC = null; if (PG) { paint(); need(); }
    };
    api.state = function () { return on ? { los: after && S.next ? S.next[0] : S.los, fd: S.fd, number: S.num, playing: !!P, tier: P ? P.tier : 0, t: P ? P.t : 0 } : base.state(); };
    players();
    return api;
  }
  var D3 = {}; for (var kk in Base) D3[kk] = Base[kk]; D3.create = create; D3.create2d = Base.create; window.DDField = D3;
})();
