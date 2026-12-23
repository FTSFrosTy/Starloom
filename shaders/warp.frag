#version 460 core
#include <flutter/runtime_effect.glsl>

// Warp Drive: a journey through deep space.
//
// The soft things are drawn here at a reduced size: the nebula gas, and per
// act a black hole (accretion disk + lensing) or a binary star's glow and
// gas stream; on a drop, a hyperspace tunnel opens from the vanishing point
// (an iris) and closes again into the next act. The stars, suns, ice rocks,
// crisp star cores and the clay planet are painted on the canvas by
// WarpScene with the same camera (vanishing point, zoom, sky turn, roll).

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo;
uniform vec4 uBandsHi;
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uCam;     // vanishing point x, y (0..1), zoom, sky turn
uniform vec4 uDrive;   // travel (wraps), warp 0..1, breath (808) 0..1, colour boost 0..1
uniform vec4 uRing;    // snare ring A: age, strength; ring B: age, strength
uniform vec4 uCore;    // core pulse 0..1, kick punch 0..1, wisp seed A, wisp seed B
uniform vec4 uAct;     // ice field, black hole, binary star (0..1 each), disk spin
uniform vec4 uObj;     // black hole centre x, y (sky frame, S units), its size (Rs), disk tilt
uniform vec4 uBin;     // binary: star A x, y, star B x, y (sky frame, S units)
uniform vec4 uBin2;    // binary: giant radius, companion disk radius, companion in front (0/1); black hole lens strength
uniform vec4 uTun;     // tunnel iris radius, exit iris radius (<0 off), tunnel travel, tunnel spin
uniform vec4 uTun2;    // kick ring age, snare flash, hat sparkle, 808 swell
uniform vec4 uFx;      // exposure (dips after hyperspace), 0, 0, 0

out vec4 fragColor;

float hash12(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  float a = hash12(i);
  float b = hash12(i + vec2(1.0, 0.0));
  float c = hash12(i + vec2(0.0, 1.0));
  float d = hash12(i + vec2(1.0, 1.0));
  return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

const mat2 ROT = mat2(0.8, 0.6, -0.6, 0.8);

float fbm5(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 5; i++) {
    s += a * vnoise(p);
    p = ROT * p * 2.03 + vec2(17.1, 9.3);
    a *= 0.5;
  }
  return s / 0.96875;
}

float fbm4(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 4; i++) {
    s += a * vnoise(p);
    p = ROT * p * 2.07 + vec2(3.7, 21.4);
    a *= 0.5;
  }
  return s / 0.9375;
}

float fbm3(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 3; i++) {
    s += a * vnoise(p);
    p = ROT * p * 2.11 + vec2(11.3, 5.9);
    a *= 0.5;
  }
  return s / 0.875;
}

float fbm2(vec2 p) {
  return (0.5 * vnoise(p) + 0.25 * vnoise(ROT * p * 2.11 + vec2(11.3, 5.9))) / 0.75;
}

// Ridged turbulence: thin bright filaments where the noise crosses 0.5.
// Each octave is sharpened and weighted by the one before, so the fine
// threads follow the big strands instead of covering everything.
float ridge4(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  float w = 1.0;
  for (int i = 0; i < 4; i++) {
    float n = 1.0 - abs(2.0 * vnoise(p) - 1.0);
    n *= n;
    s += a * n * w;
    w = clamp(n * 1.6, 0.0, 1.0);
    p = ROT * p * 2.17 + vec2(7.3, 1.9);
    a *= 0.5;
  }
  return s / 0.9375;
}


// Value noise that wraps every [per] cells along x (for angles: no seam).
float vnoiseP(vec2 p, float per) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  float x0 = mod(i.x, per);
  float x1 = mod(i.x + 1.0, per);
  float a = hash12(vec2(x0, i.y));
  float b = hash12(vec2(x1, i.y));
  float c = hash12(vec2(x0, i.y + 1.0));
  float d = hash12(vec2(x1, i.y + 1.0));
  return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// One expanding snare ring: lens displacement and a soft rim.
vec2 ring(float r, float age, float str) {
  if (str <= 0.001 || age > 1.6) return vec2(0.0);
  float rr = 0.04 + age * 0.85;
  float w = 0.025 + age * 0.05;
  float x = (r - rr) / w;
  float g = exp(-x * x);
  float fade = str * (1.0 - smoothstep(0.15, 1.5, age));
  return vec2(x * g * fade, g * fade);
}

const vec3 BLUE = vec3(0.12, 0.16, 0.75);
const vec3 VIOLET = vec3(0.40, 0.12, 0.85);
const vec3 MAGENTA = vec3(1.0, 0.12, 0.55);
const vec3 CYAN = vec3(0.02, 0.70, 0.95);
const vec3 HOT = vec3(1.0, 0.80, 0.92);

// ---- open space: the nebula and this act's landmark ------------------------
vec3 space(vec2 p) {
  float warp = uDrive.y;
  float breath = uDrive.z;
  float boost = uDrive.w;
  float pulse = uCore.x;
  float punch = uCore.y;
  float ice = uAct.x;
  float hole = uAct.y;
  float bin = uAct.z;

  // The sky turns slowly (a gentle bank, plus the camera's roll).
  float cs = cos(uCam.w);
  float sn = sin(uCam.w);
  vec2 sky = mat2(cs, sn, -sn, cs) * p;

  // Black hole: bend the light of everything behind it (a point lens:
  // each pixel sees the sky at theta - Re^2 / theta).
  vec2 hd = sky - uObj.xy;
  float Rs = max(uObj.z, 1e-3);
  vec2 sp = sky;
  if (hole > 0.001) {
    float re = 3.3 * Rs;
    sp -= uBin2.w * re * re * hd / max(dot(hd, hd), 0.25 * Rs * Rs);
  }
  float r = length(sp);

  // ---- the far nebula (at infinity: it only drifts and turns) ----------
  float tdrift = uTime * 0.006;
  vec2 uv = sp * 2.0 + vec2(3.1, 1.7);
  vec2 q = vec2(fbm3(uv + vec2(0.0, tdrift * 1.3)), fbm3(uv + vec2(5.2, 1.3) - vec2(tdrift, 0.0)));
  vec2 wv = uv + 2.4 * (q - 0.5) + vec2(tdrift * 0.7, -tdrift * 0.4);
  float nA = fbm5(wv);
  float nB = fbm4(wv * 1.25 + vec2(13.1, 4.2) + 1.2 * (q.yx - 0.5));
  float fine = ridge4(wv * 3.2 + 1.5 * (q - 0.5) + vec2(1.3, 7.7));
  float dust = fbm4(uv * 1.3 + 2.6 * (q - 0.5) + vec2(8.3, 2.8));

  vec2 bandN = normalize(vec2(0.45, 1.0));
  float across = dot(sp, bandN) + 0.16 * (q.x - 0.5);
  float band = exp(-across * across / 0.05);
  float near = exp(-dot(sp, sp) / 0.12);
  float mask = clamp(0.04 + 0.85 * band + 0.6 * near, 0.0, 1.3);

  // Per act: the ice field is colder (lilac and ice blue), the black hole
  // darker, the binary warmer around its stars.
  vec3 magenta = mix(MAGENTA, vec3(0.62, 0.36, 1.0), 0.55 * ice);
  vec3 cyan = mix(CYAN, vec3(0.45, 0.88, 1.0), 0.45 * ice);

  float side = smoothstep(-0.45, 0.45, 0.9 * sp.x - 0.45 * sp.y + 0.8 * (q.x - 0.5));
  float tex = 0.45 + 0.9 * fine;
  float ha = smoothstep(0.44, 0.84, nA) * mask * tex * (0.25 + 0.75 * side);
  float o3 = smoothstep(0.44, 0.78, nB) * mask * tex * (1.0 - 0.85 * side);
  float haze = smoothstep(0.30, 0.80, nA) * mask;
  float fil = smoothstep(0.42, 0.82, fine) * smoothstep(0.36, 0.62, nA) * mask;

  float illum = 0.45 + 1.0 * exp(-r / 0.30);
  float emit = (0.85 + 0.2 * breath + 0.12 * boost) * illum * (1.0 - 0.38 * hole - 0.4 * bin - 0.16 * ice);
  vec3 col = (magenta * ha * 1.15 + cyan * o3 * 1.35 + mix(BLUE, VIOLET, side) * haze * 0.12) * emit;
  col += mix(mix(cyan, magenta, side), vec3(1.0), 0.3) * fil * (0.30 + 0.2 * boost) * emit;
  col += HOT * (pow(ha, 3.0) * 0.3 + ha * o3 * 0.55) * (1.0 + 0.25 * breath + 0.1 * boost) * illum * (1.0 - 0.4 * hole - 0.3 * ice);

  float sat = 1.0 + 0.4 * boost;
  float lum = dot(col, vec3(0.3, 0.5, 0.2));
  col = max(mix(vec3(lum), col, sat), vec3(0.0));

  // Dust lanes: soft, translucent, wispy-edged clouds in front of the gas.
  // The edge is broken up by the fine ridges (wisps) and ramps over a wide
  // band; dense middles absorb most, thin edges barely; and lanes far from
  // the bright heart, out where there is little gas behind them, thin out
  // (so they never cut hard black holes into empty sky).
  float dd = dust + 0.07 * (fine - 0.45) + 0.04 * (nA - 0.5);
  float lane = smoothstep(0.54, 0.70, dd);
  lane *= lane * (3.0 - 2.0 * lane);
  float thread = pow(1.0 - abs(2.0 * dust - 1.0), 8.0) * smoothstep(0.35, 0.75, fine);
  lane = max(lane, 0.3 * thread);
  float depthK = (0.35 + 0.65 * clamp(mask, 0.0, 1.0)) * (0.55 + 0.45 * exp(-r / 0.55));
  float clear = 1.0 - 0.8 * exp(-r * r / 0.006);
  lane *= clear * depthK;
  // Forward-scattered light on the lit (thin) edge of each lane.
  float front = smoothstep(0.48, 0.57, dd) * (1.0 - smoothstep(0.57, 0.66, dd));
  float absorb = 0.84 * lane;
  vec3 dustTint = vec3(0.86, 0.62, 0.78);
  col *= mix(vec3(1.0), dustTint * (1.0 - absorb), smoothstep(0.0, 0.15, lane));
  col += mix(magenta, HOT, 0.35) * front * clear * (0.25 + 0.75 * mask) * illum * (0.07 + 0.05 * boost);

  vec3 base = mix(vec3(0.006, 0.008, 0.028), vec3(0.040, 0.024, 0.105), clamp(nA * mask * 1.2 + 0.3 * near, 0.0, 1.0));
  col = base * (1.0 - 0.35 * lane) + col;

  // ---- the core: a bright star-forming heart at the vanishing point ----
  // (the binary's stars and the black hole take its place in their acts)
  float coreK = (0.8 + 0.2 * pulse + 0.12 * breath) * (1.0 - 0.3 * warp) * (1.0 - 0.75 * max(hole, bin));
  float core = exp(-r * r / 0.0008) * 0.85 + exp(-r * r / 0.008) * 0.26;
  float halo = exp(-r / 0.15) * 0.18;
  col += (vec3(1.0, 0.84, 0.95) * core + mix(magenta, vec3(0.55, 0.45, 1.0), 0.5) * halo) * coreK;

  // ---- near gas: thin wisps flying past toward the viewer ---------------
  // (not in the black hole and binary acts: their landmarks cost about
  // the same, so the budget stays where it was)
  float noWisp = max(hole, bin);
  if (noWisp < 0.6) {
    vec3 wisps = vec3(0.0);
    vec2 wp = sky;
    float wr = length(sky);
    for (int i = 0; i < 2; i++) {
      float fi = float(i);
      float t = fract(uDrive.x + fi * 0.5);
      float seed = fi < 0.5 ? uCore.z : uCore.w;
      float d = mix(1.8, 0.12, t);
      float a = smoothstep(0.0, 0.35, t) * (1.0 - smoothstep(0.72, 1.0, t));
      vec2 off = vec2(hash12(vec2(seed, 1.7)), hash12(vec2(seed, 7.3))) * 40.0;
      if (a > 0.002) {
        float acc = fbm2(wp / d * 1.4 + off);
        if (warp > 0.03) {
          acc = 0.5 * (acc + fbm2(wp * (1.0 - 0.16 * warp) / d * 1.4 + off));
        }
        float wd = smoothstep(0.46, 0.78, acc) * a;
        vec3 wc = mix(magenta, cyan, hash12(vec2(seed, 3.1)));
        wisps += wc * wd * (0.22 + 0.12 * boost);
      }
    }
    col += wisps * smoothstep(0.02, 0.2, wr) * (1.0 - noWisp / 0.6);
  }

  // Kick: a touch of extra light around the core.
  col += magenta * exp(-r / 0.25) * punch * 0.08 * (1.0 - hole);

  // ---- act: the black hole ----------------------------------------------
  if (hole > 0.001) {
    float ct = cos(uObj.w);
    float st = sin(uObj.w);
    vec2 h = mat2(ct, st, -st, ct) * hd / Rs;  // disk frame, in Rs
    float hr = length(h);
    float spin = uAct.w;
    float flare = 1.0 + 0.4 * punch + 0.25 * breath;
    // The shadow swallows everything behind it.
    float shadow = smoothstep(2.45, 2.85, hr);
    col *= mix(1.0, shadow, hole);
    // The lensed far side of the disk: a bright halo arching over the top
    // of the shadow (and a thinner one under it).
    float hy = h.y * 1.08;
    float hl = length(vec2(h.x, hy));
    float hang = atan(hy, h.x) / 6.2831853;
    float top = smoothstep(0.8, -1.6, h.y);
    float hw = mix(0.5, 1.7, top);
    float hx = (hl - 2.9 - 0.5 * hw) / (0.5 * hw);
    float hn = vnoiseP(vec2(hang * 10.0 - spin * 0.9, hl * 4.0), 10.0);
    float hot = exp(-max(hl - 2.9, 0.0) / (0.35 + 0.6 * top));
    float arch = exp(-hx * hx * 1.3) * (0.3 + 0.7 * top) * (0.6 + 0.55 * hn);
    // Photon ring.
    float pr = (hr - 2.72) / 0.07;
    float photon = exp(-pr * pr);
    // The near side: a tilted disk across the front of the shadow. Its
    // streaks run along the orbit (slow in angle, fine in radius) and
    // shear as the inner gas laps the outer.
    vec2 u = vec2(h.x, h.y / 0.24);
    float ur = length(u);
    float ang = atan(u.y, u.x) / 6.2831853;
    float kep = spin * 1.2 * pow(3.0 / max(ur, 3.0), 1.5);
    float n1 = vnoiseP(vec2((ang + kep) * 10.0, ur * 3.2), 10.0);
    float n2 = vnoiseP(vec2((ang + kep) * 20.0 + 5.0, ur * 7.5), 20.0);
    float streak = 0.4 + 0.8 * (0.6 * n1 + 0.4 * n2);
    float inner = smoothstep(2.9, 3.6, ur);
    float outer = 1.0 - smoothstep(5.5, 11.0, ur);
    float disk = inner * outer * streak;
    float infront = max(smoothstep(-0.1, 0.35, h.y), smoothstep(2.6, 2.9, hr));
    // Doppler: the side coming at us is brighter and bluer.
    float beam = clamp(1.0 - 0.45 * u.x / max(ur, 1e-3), 0.5, 1.5);
    float heat = smoothstep(3.0, 7.5, ur);
    vec3 dcol = mix(vec3(1.0, 0.86, 0.95), mix(MAGENTA, VIOLET, heat), smoothstep(0.0, 0.55, heat));
    dcol = mix(dcol, vec3(0.75, 0.92, 1.0), 0.3 * smoothstep(0.1, 0.5, beam - 1.0));
    vec3 hcol = mix(vec3(1.0, 0.86, 0.95), MAGENTA, 0.35 + 0.4 * (1.0 - hot));
    vec3 lit = hcol * arch * (1.3 + 1.3 * hot) + vec3(1.0, 0.92, 0.98) * photon * 0.8;
    float dA = clamp(disk * infront * 1.4, 0.0, 1.0);
    lit *= 1.0 - 0.85 * dA;
    lit += dcol * disk * infront * beam * (1.1 - 0.5 * heat);
    // A wide soft glow from the hot inner disk.
    lit += mix(MAGENTA, VIOLET, 0.4) * exp(-hr / 4.0) * 0.12 * shadow;
    col += lit * flare * hole;
  }

  // ---- act: the binary star ---------------------------------------------
  // A big rose giant (B), stretched into a teardrop by a small white-hot
  // companion (A); gas streams off the giant's tip and spirals into a
  // bright little disk around A.
  if (bin > 0.001) {
    vec2 a = sky - uBin.xy;
    vec2 b = sky - uBin.zw;
    vec2 ab = uBin.xy - uBin.zw;
    float L = max(length(ab), 1e-4);
    vec2 dir = ab / L;
    vec2 nrm = vec2(-dir.y, dir.x);
    float Rb = max(uBin2.x, 1e-3);
    float Ra = max(uBin2.y, 1e-3);
    float aFront = uBin2.z;
    vec3 ca = vec3(0.78, 0.92, 1.0);
    vec3 cb = vec3(1.0, 0.42, 0.62);
    float kA = 1.0 + 0.5 * punch + 0.2 * breath;
    float flareB = uRing.y * exp(-uRing.x * 3.0);
    float kB = 1.0 + 0.3 * flareB + 0.15 * breath;

    // A: the hot core, its glow, and its tilted accretion disk (a tight
    // bright inner ring, spiral arms where the stream winds in).
    vec2 au = vec2(a.x, a.y / 0.38);
    float ar = length(au) / Ra;
    float aAng = atan(au.y, au.x) / 6.2831853;
    float swirl = aAng * 8.0 + uAct.w * 1.5 / max(ar, 0.4);
    float an = vnoiseP(vec2(swirl, ar * 2.5), 8.0);
    float arm = pow(0.5 + 0.5 * cos(6.2831853 * (aAng * 2.0 + 1.6 * log(max(ar, 0.05)) - uAct.w * 0.6)), 3.0);
    float adisk = smoothstep(0.12, 0.3, ar) * (1.0 - smoothstep(0.55, 1.0, ar)) * (0.4 + 0.6 * an + 0.6 * arm);
    float aring = exp(-pow((ar - 0.24) / 0.06, 2.0));
    vec3 gA = mix(vec3(1.0, 0.92, 0.98), mix(MAGENTA, VIOLET, 0.3), smoothstep(0.3, 0.9, ar)) * adisk * 1.25 * kA;
    gA += vec3(0.85, 0.95, 1.0) * aring * 1.1 * kA;
    float da = dot(a, a);
    gA += ca * (exp(-da / (0.02 * Ra * Ra)) * 1.2 + exp(-sqrt(da) / (0.8 * Ra)) * 0.32) * kA;

    // The stream, from the giant's tip (the inner Lagrange point) round
    // into A's disk: a hot bright core thread inside a wider glowing sheath,
    // knots of gas flowing along it, and a hot spot where it hits the disk.
    vec2 from = uBin.zw + dir * Rb * 1.35;
    vec2 to = uBin.xy - nrm * Ra * 0.55;
    vec2 seg = to - from;
    float SL2 = max(dot(seg, seg), 1e-6);
    float t = clamp(dot(sky - from, seg) / SL2, 0.0, 1.0);
    vec2 snrm = vec2(-seg.y, seg.x) / sqrt(SL2);
    vec2 on = from + seg * t + snrm * sin(3.14159 * t) * 0.22 * sqrt(SL2);
    float w = mix(0.42, 0.13, t) * Rb;
    vec2 dv = sky - on;
    float sd = length(dv) / w;
    float flowT = t * 6.0 - uAct.w * 3.5;
    float sn2 = fbm2(vec2(flowT, dot(dv, snrm) / w * 1.5));
    float knots = 0.6 + 0.4 * sin(6.2831853 * (t * 4.0 - uAct.w * 1.2));
    float ends = smoothstep(0.0, 0.06, t);
    float stream = exp(-sd * sd) * (0.4 + 1.0 * sn2) * ends;
    float coreT = exp(-sd * sd * 9.0) * knots * ends;
    float sk = (1.0 + 0.4 * breath + 0.35 * punch);
    vec3 gS = mix(vec3(1.0, 0.45, 0.70), vec3(0.70, 0.92, 1.0), smoothstep(0.2, 1.0, t)) * stream * 2.0 * sk;
    gS += vec3(1.0, 0.9, 0.97) * coreT * 1.1 * sk;
    gS += mix(cb, VIOLET, t) * exp(-sd * sd * 0.08) * 0.16 * ends * sk;
    vec2 hs = sky - to;
    gS += vec3(1.0, 0.85, 0.95) * (exp(-dot(hs, hs) / (0.05 * Ra * Ra)) * 1.2 + exp(-length(hs) / (0.6 * Ra)) * 0.25) * (0.8 + 0.6 * punch);

    // B: a teardrop disc pulled toward A, limb-darkened, with slow boiling
    // cells and a hot glowing tip.
    float along = dot(b, dir);
    float acr = dot(b, nrm);
    float tip = smoothstep(0.0, Rb, along);
    float stretch = 1.0 + 0.5 * tip * tip;
    vec2 bq = vec2(along / stretch, acr / (1.0 - 0.12 * tip)) / Rb;
    float rb = length(bq);
    float disc = 1.0 - smoothstep(0.95, 1.0, rb);
    float limb = sqrt(max(1.0 - rb * rb, 0.0));
    float cells = fbm2(bq * 5.0 + vec2(uTime * 0.05, -uTime * 0.03));
    vec3 surf = (mix(vec3(0.55, 0.02, 0.20), vec3(1.15, 0.30, 0.55), pow(limb, 0.7)) * (0.65 + 0.6 * cells)
        + vec3(0.45, 0.3, 0.38) * pow(limb, 6.0) + vec3(1.0, 0.6, 0.8) * tip * tip * 0.7) * kB;
    float rr1 = max(rb - 1.0, 0.0);
    vec3 corona = (mix(vec3(1.0, 0.7, 0.85), cb, smoothstep(0.0, 0.25, rr1)) * exp(-rr1 * 3.0) * 1.0
        + cb * exp(-rr1 * 0.8) * 0.34 + MAGENTA * exp(-rr1 * 0.3) * 0.10) * kB * (1.0 - 0.6 * disc);

    vec3 c2 = col;
    if (aFront < 0.5) c2 += gA;  // A behind: the giant covers it
    c2 = mix(c2, surf, disc) + corona;
    c2 += gS;
    if (aFront >= 0.5) c2 += gA;
    // A shared warm halo.
    vec2 mid = 0.5 * (uBin.xy + uBin.zw);
    c2 += mix(MAGENTA, VIOLET, 0.5) * exp(-length(sky - mid) / 0.28) * (0.12 + 0.06 * breath);
    col = mix(col, c2, bin);
  }
  return col;
}

// ---- hyperspace: a tunnel of light streaks rushing past -----------------
// One layer of streaks: [n] thin lines round the tube, each a dash of light
// of its own length and speed flying at the viewer. [px] is one pixel in
// tube-angle cells at this radius, so the lines stay crisp but never
// shimmer into the far end (they widen and dim instead).
vec3 streaks(float a, float zt, float r, float n, float seed, float px) {
  float ca = a * n;
  float id = floor(ca);
  float f = fract(ca) - 0.5;
  float h1 = hash12(vec2(id, seed));
  float h2 = hash12(vec2(id, seed + 7.1));
  float h3 = hash12(vec2(id, seed + 3.7));
  float w = max(0.07, 0.9 * px);
  float line = exp(-f * f / (w * w)) * (0.07 / w);
  float seg = fract(zt * (0.12 + 0.18 * h2) + h1);
  float len = 0.25 + 0.5 * h3;
  float dash = smoothstep(0.0, 0.06, seg) * (1.0 - smoothstep(len, len + 0.12, seg));
  // A white-hot head on the near end of each dash.
  float head = smoothstep(len - 0.12, len, seg) * (1.0 - smoothstep(len, len + 0.04, seg));
  vec3 c = mix(CYAN, mix(MAGENTA, VIOLET, 0.3), step(0.33, h3));
  c = mix(c, vec3(0.62, 0.48, 1.0), step(0.66, h3));
  float bright = (0.35 + 0.65 * h2 * h2) * step(0.22, h1);
  return (mix(c, vec3(1.0), 0.35) * dash + vec3(1.0, 0.95, 1.0) * head * 0.8) * line * bright;
}

vec3 tunnel(vec2 p, float Spx) {
  float r = max(length(p), 1e-3);
  float swell = uTun2.w;
  float a = atan(p.y, p.x) / 6.2831853 + uTun.w;
  float z = (0.32 + 0.05 * swell) / r;
  float zt = z + uTun.z;
  float px = 1.0 / (6.2831853 * r * Spx);
  // The tube's body: soft lanes of colour, dim, so the streaks carry it.
  float n1 = vnoiseP(vec2(a * 14.0, zt * 0.22), 14.0);
  float n3 = vnoiseP(vec2(a * 6.0 + 7.7, zt * 0.1), 6.0);
  vec3 body = mix(mix(VIOLET, MAGENTA, smoothstep(0.35, 0.8, n3)), CYAN, smoothstep(0.55, 0.9, n1) * 0.7);
  float depth = smoothstep(0.015, 0.2, r);  // far end fades into the light
  float glowK = 0.85 + 0.3 * uDrive.z + 0.25 * uTun2.y;
  vec3 col = body * (0.05 + 0.13 * smoothstep(0.3, 0.9, n1)) * depth * glowK;
  col += vec3(0.02, 0.025, 0.11) * depth;
  // Two layers of streaks; the kick throws a burst of light down them.
  float kick = exp(-uTun2.x * 7.0);
  vec3 st = streaks(a, zt, r, 110.0, 1.3, 110.0 * px) + streaks(a + 0.37, zt * 1.3, r, 230.0, 5.9, 230.0 * px) * 0.8;
  col += st * depth * (0.9 + 0.35 * uDrive.z + 0.5 * kick);
  // Ribs: faint rings of light flying out at us, for a sense of speed.
  float rib = pow(0.5 + 0.5 * cos(zt * 3.14159), 16.0);
  col += body * rib * 0.06 * depth;
  // Hats: sparks along the walls (soft dots in a sparse grid).
  vec2 sc = vec2(a * 120.0, zt * 4.0);
  vec2 sid = floor(sc);
  float cell = hash12(sid);
  vec2 sf = fract(sc) - 0.5;
  float dot2 = exp(-dot(sf, sf) * 30.0) * step(0.94, cell);
  col += vec3(0.8, 0.95, 1.0) * dot2 * uTun2.z * 0.6 * depth;
  // Kick: a ring of light thrown out from the far end.
  float age = uTun2.x;
  if (age < 0.9) {
    float rk = 0.03 * exp(age * 5.0);
    float x = (r - rk) / (0.008 + 0.06 * rk);
    col += mix(CYAN, vec3(1.0), 0.4) * exp(-x * x) * (1.0 - smoothstep(0.2, 0.8, age)) * 0.4;
  }
  // The destination: a small bright point at the end.
  col += vec3(1.0, 0.88, 0.97) * (exp(-r * r / 0.0005) * 0.9 + exp(-r / 0.045) * 0.22);
  col += VIOLET * exp(-r / 0.3) * 0.08;
  // Calmer out at the edges, where the UI sits.
  return col * (0.9 - 0.3 * smoothstep(0.35, 1.1, r));
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float play = uMisc.x;
  float S = sqrt(max(uSize.x * uSize.y, 1.0));
  vec2 vp = uCam.xy * uSize;
  vec2 p = (frag - vp) / S / max(uCam.z, 0.5);

  // Snare shock rings ripple space outward from the vanishing point.
  float r0 = length(p);
  vec2 dir = p / max(r0, 1e-4);
  vec2 ra = ring(r0, uRing.x, uRing.y);
  vec2 rb = ring(r0, uRing.z, uRing.w);
  p -= dir * (ra.x + rb.x) * 0.03;
  float rim = ra.y + rb.y;
  float r = length(p);

  // The hyperspace iris: inside radius uTun.x is the tunnel; while leaving
  // it (uTun.y >= 0), open space shows again inside radius uTun.y.
  float R = uTun.x;
  float Q = uTun.y;
  float e = 0.008 + 0.02 * max(R, 0.0);
  float tun = 1.0 - smoothstep(R - e, R + e, r);
  float eq = 0.008 + 0.02 * max(Q, 0.0);
  if (Q >= 0.0) tun *= smoothstep(Q - eq, Q + eq, r);
  vec3 col = vec3(0.0);
  if (tun < 0.999) col = space(p) * uFx.x;
  if (tun > 0.001) col = mix(col, tunnel(p, S * max(uCam.z, 0.5)), tun);
  // The iris edge glows.
  if (R > 0.0 && R < 2.0) {
    float x = (r - R) / (0.006 + 0.012 * R);
    float x2 = (r - R - 0.02 - 0.03 * R) / (0.02 + 0.03 * R);
    col += (mix(CYAN, vec3(1.0), 0.6) * exp(-x * x) * 0.5 + MAGENTA * exp(-x2 * x2) * 0.12) * (1.0 - smoothstep(1.0, 1.8, R));
  }
  if (Q > 0.0 && Q < 2.0) {
    float x = (r - Q) / (0.006 + 0.012 * Q);
    col += mix(MAGENTA, vec3(1.0), 0.6) * exp(-x * x) * 0.3 * (1.0 - smoothstep(1.0, 1.8, Q));
  }

  // Snare ring rim: a thin magenta/cyan glow.
  col *= 1.0 + 0.3 * rim;
  col += mix(CYAN, MAGENTA, 0.5 + 0.5 * sin(r * 40.0)) * rim * 0.16;

  // Calmer at the edges and toward the bottom (UI lives there).
  float vig = smoothstep(1.05, 0.2, length(frag - vp) / S);
  col *= mix(0.42, 1.0, vig);

  // Soft tone curve, then dither.
  col = vec3(1.0) - exp(-col * 1.25);
  col += (hash12(frag + fract(uTime) * 61.0) - 0.5) / 255.0;

  // Keep every standard uniform live.
  col += 1e-6 * (uHits.x + uHits.y + uHits.z + uHits.w + uLevels.x + uLevels.y + uLevels.z + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + play + uMisc.y + uMisc.z + uMisc.w + uFx.y + uFx.z + uFx.w);
  fragColor = vec4(max(col, vec3(0.0)), 1.0);
}
