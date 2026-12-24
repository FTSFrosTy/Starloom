#version 460 core
#include <flutter/runtime_effect.glsl>

// Velvet Smoke: a dark room full of slow violet smoke, lit from below by a
// clay ember bowl (the bowl itself is painted crisp in HazeScene.paintFront).
//
// Space: p is in "height units": x = 0 at the centre, y = 0 at the bottom,
// 1 at the top. The smoke is three domain-warped fbm layers with parallax
// (far, main, near). Each layer scatters the embers' light by how much
// smoke lies between it and the bowl (a few taps marched toward the light:
// soft self-shadowing), plus a dim violet room light from above. The thin
// incense ribbons, the dust and the bowl are drawn crisp on top in Dart.
//
// Cost per pixel: ~38 value-noise lookups, no nested loops (one warp
// field is shared by every layer; shading taps use 2 octaves).

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo;
uniform vec4 uBandsHi;
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uLight;   // light x, y (height units), flare, swell (808)
uniform vec4 uWave;    // kick wave 1: age, strength; wave 2: age, strength
uniform vec4 uFlash;   // snare heat lightning: x, y, intensity, radius
uniform vec4 uMood;    // warmth (lift), breath (phase), rays, floor y
uniform vec4 uDrift;   // smoke clock, gust offset, bass sway, gust strength
uniform vec4 uAct;     // act weights: candlelit plum, red velvet, moonlight; moon strength
uniform vec4 uVort;    // drop vortex: centre x, y, winding (rad), strength
uniform vec4 uRing0;   // smoke rings: centre x, y, radius, alpha
uniform vec4 uRing1;
uniform vec4 uRing2;
uniform vec4 uRing3;
uniform vec4 uShape;   // smoke shape: centre x, y, size, envelope
uniform vec4 uShape2;  // kind, turn, erosion, drop eruption
uniform vec4 uRingT;   // each smoke ring's lean (radians)
uniform vec4 uRingS;   // each ring's flatness (minor / major axis)
uniform vec4 uRingE;   // how torn each ring is, 0..1

out vec4 fragColor;

float hash(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  // hash() of the four corners at once.
  vec4 x = fract((i.x + vec4(0.0, 1.0, 0.0, 1.0)) * 0.1031);
  vec4 y = fract((i.y + vec4(0.0, 0.0, 1.0, 1.0)) * 0.1031);
  vec4 xx = x + 33.33, yy = y + 33.33;
  vec4 s = vec4(dot(vec3(x.x, y.x, x.x), vec3(yy.x, xx.x, xx.x)), dot(vec3(x.y, y.y, x.y), vec3(yy.y, xx.y, xx.y)),
      dot(vec3(x.z, y.z, x.z), vec3(yy.z, xx.z, xx.z)), dot(vec3(x.w, y.w, x.w), vec3(yy.w, xx.w, xx.w)));
  vec4 h = fract(((x + s) + (y + s)) * (x + s));
  h.xy = mix(h.xz, h.yw, u.x);
  return mix(h.x, h.y, u.y);
}

const mat2 ROT = mat2(0.80, 0.60, -0.60, 0.80);

float fbm4(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 4; i++) {
    s += a * noise(p);
    p = ROT * p * 2.03 + vec2(1.7, 9.2);
    a *= 0.5;
  }
  return s / 0.9375;
}

float fbm3(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 3; i++) {
    s += a * noise(p);
    p = ROT * p * 2.03 + vec2(1.7, 9.2);
    a *= 0.5;
  }
  return s / 0.875;
}

float fbm2(vec2 p) {
  return (noise(p) * 0.5 + noise(ROT * p * 2.03 + vec2(1.7, 9.2)) * 0.25) / 0.75;
}

float fbm5(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 5; i++) {
    s += a * noise(p);
    p = ROT * p * 2.03 + vec2(1.7, 9.2);
    a *= 0.5;
  }
  return s / 0.96875;
}

// Three act palettes, mixed by the act weights.
vec3 act3(vec3 plum, vec3 red, vec3 moon) {
  return plum * uAct.x + red * uAct.y + moon * uAct.z;
}

// A smoke ring: a torus seen from just below, lit from the bowl under it.
// Returns (density, lit density).
// tilt leans it, squash is how flat it looks, er tears it apart with age.
vec2 smokeRing(vec2 p, vec4 R, float tilt, float squash, float er, float t) {
  if (R.w < 0.004) return vec2(0.0);
  vec2 d = p - R.xy;
  float ct = cos(tilt), st = sin(tilt);
  d = vec2(ct * d.x + st * d.y, -st * d.x + ct * d.y);
  vec2 e = vec2(d.x, d.y / max(squash, 0.15));
  float rr = length(e);
  float th = (0.30 + 0.08 * er) * R.z + 0.008;
  float dr = rr - R.z;
  if (abs(dr) > th * 3.0) return vec2(0.0);
  vec2 dir = e / max(rr, 1e-4);
  // Rolling billows round the torus, and a soft, torn outline that frays
  // into gaps as the ring ages.
  float n = noise(dir * 2.6 + R.xy * 9.0 + vec2(t * 0.6, -t * 0.4) + dr * 30.0);
  float k = dr / (th * (0.75 + 0.5 * n));
  float tear = noise(dir * 3.2 + vec2(dr * 14.0, R.x * 5.0) + vec2(t * 0.3, 0.0));
  float keep = mix(1.0, smoothstep(0.15, 0.75, tear), er);
  float dens = exp(-k * k * 1.4) * (0.65 + 0.6 * n) * R.w * keep;
  // Front (lower) half nearer the coals: lit; back half in its own shadow.
  float lit = 0.55 + 0.45 * smoothstep(0.4, -0.9, dir.y) + 0.35 * smoothstep(0.0, -1.0, k);
  return vec2(dens, dens * lit);
}

// Distance (in shape units) to the loose figure the smoke drifts into.
float shapeDist(vec2 q, float kind) {
  if (kind < 0.5) {
    // A lazy figure-eight (lemniscate).
    q *= 1.15;
    float r2 = dot(q, q);
    float F = r2 * r2 - (q.x * q.x - q.y * q.y);
    vec2 g = vec2(4.0 * q.x * r2 - 2.0 * q.x, 4.0 * q.y * r2 + 2.0 * q.y);
    return abs(F) / max(length(g), 0.35) / 1.15;
  } else if (kind < 1.5) {
    // One long swell, like a ribbon caught in a draught.
    float s = 0.30 * sin(q.x * 2.2 + 0.6) * (1.0 - 0.3 * q.x);
    return abs(q.y - s) + max(abs(q.x) - 1.15, 0.0);
  }
  // Two strands loosely twisting round each other.
  float s = 0.38 * sin(q.x * 3.4);
  return min(abs(q.y - s), abs(q.y + s)) + max(abs(q.x) - 1.05, 0.0);
}

void main() {
  vec2 fc = FlutterFragCoord().xy;
  float H = max(uSize.y, 1.0);
  vec2 p = vec2((fc.x - 0.5 * uSize.x) / H, (uSize.y - fc.y) / H);

  float play = uMisc.x;
  vec2 L = uLight.xy;
  float flare = uLight.z;
  float sw = uLight.w;
  float warm = uMood.x;
  float breath = uMood.y;
  float rays = uMood.z;
  float floorY = uMood.w;
  float t = uDrift.x;
  float sway = uDrift.z;
  float gustX = uDrift.y;   // how far gusts have carried the smoke
  float gust = uDrift.w;    // a gust blowing now, 0..1

  // ---- kick waves: a soft ring that runs out from the bowl -----------
  vec2 dv = p - L;
  float dl = length(dv);
  vec2 dir = dv / max(dl, 0.001);
  float ring = 0.0;
  {
    float a1 = uWave.x;
    float r1 = 0.04 + a1 * 0.85;
    float e1 = (dl - r1) / (0.08 + 0.12 * a1);
    ring += uWave.y * exp(-a1 * 2.0) * smoothstep(0.0, 0.12, a1) * exp(-e1 * e1);
    float a2 = uWave.z;
    float r2 = 0.04 + a2 * 0.85;
    float e2 = (dl - r2) / (0.08 + 0.12 * a2);
    ring += uWave.w * exp(-a2 * 2.0) * smoothstep(0.0, 0.12, a2) * exp(-e2 * e2);
  }
  vec2 ps = p - dir * ring * 0.06;
  // Smoke rings are carried round by the vortex in Dart; warping them here
  // too would twist a ring into a figure-eight.
  vec2 pr = ps;
  // The drop's vortex: the smoke winds round the bowl, tightest close in.
  if (uVort.z > 0.01) {
    vec2 vq = ps - uVort.xy;
    vq.y *= 1.6;
    float vr = length(vq);
    float ang = uVort.z * exp(-vr * 3.2) * min(1.0, vr / 0.03);
    float ca = cos(ang), sa = sin(ang);
    vq = vec2(ca * vq.x - sa * vq.y, sa * vq.x + ca * vq.y) * (1.0 + 0.10 * uVort.w * exp(-vr * 2.0));
    vq.y /= 1.6;
    ps = uVort.xy + vq;
  }
  // The 808 sways the whole body of smoke a little.
  ps.x += sway * 0.02 * sin(p.y * 3.0 + t * 0.7);

  // ---- light ------------------------------------------------------------
  float glow = 1.0 + 0.5 * flare + 0.10 * breath;
  float near = 1.0 / (1.0 + 34.0 * dl * dl);
  float I = (glow * 1.0 * near + (0.20 + 0.04 * flare + 0.10 * warm) * exp(-1.4 * dl)) * (1.0 + 0.25 * warm);

  // The light changes colour with distance: amber by the coals, rose
  // further out, violet in the far corners. Drops push the warmth out.
  vec3 amber = mix(act3(vec3(1.00, 0.46, 0.22), vec3(1.00, 0.30, 0.13), vec3(1.00, 0.50, 0.26)),
                   act3(vec3(1.00, 0.56, 0.28), vec3(1.00, 0.40, 0.16), vec3(1.00, 0.58, 0.32)), warm);
  vec3 rose = mix(act3(vec3(0.78, 0.24, 0.58), vec3(0.86, 0.10, 0.20), vec3(0.50, 0.34, 0.70)),
                  act3(vec3(0.92, 0.30, 0.50), vec3(0.95, 0.16, 0.22), vec3(0.62, 0.40, 0.70)), warm);
  vec3 vio = act3(vec3(0.50, 0.28, 0.85), vec3(0.60, 0.08, 0.24), vec3(0.24, 0.38, 0.80));
  float reach = 1.0 + 0.35 * warm + 0.25 * flare;
  vec3 warmCol = mix(amber, rose, smoothstep(0.01 * reach, 0.17 * reach, dl));
  warmCol = mix(warmCol, vio, smoothstep(0.30 * reach, 0.95 * reach, dl));
  vec3 shadowCol = act3(vec3(0.028, 0.012, 0.046), vec3(0.040, 0.007, 0.014), vec3(0.008, 0.016, 0.040));
  vec3 ambCol = mix(act3(vec3(0.21, 0.11, 0.36), vec3(0.50, 0.11, 0.15), vec3(0.09, 0.15, 0.32)),
                    act3(vec3(0.25, 0.11, 0.31), vec3(0.56, 0.13, 0.13), vec3(0.12, 0.15, 0.32)), warm);
  vec3 flashCol = act3(vec3(0.80, 0.66, 1.00), vec3(1.00, 0.60, 0.55), vec3(0.70, 0.84, 1.00));
  vec3 moonCol = vec3(0.62, 0.78, 1.00);
  float erupt = uShape2.w;

  // ---- the room behind the smoke --------------------------------------
  vec3 col = mix(act3(vec3(0.010, 0.006, 0.018), vec3(0.016, 0.004, 0.006), vec3(0.004, 0.008, 0.020)),
                 act3(vec3(0.026, 0.012, 0.042), vec3(0.036, 0.008, 0.014), vec3(0.012, 0.022, 0.050)), smoothstep(0.0, 1.0, p.y));
  col += warmCol * I * 0.28;
  float halfW = 0.5 * uMisc.z;

  // Candlelit plum: far-off candles, out of focus, behind the smoke.
  if (uAct.x > 0.01) {
    vec3 bk = vec3(0.0);
    for (int i = 0; i < 7; i++) {
      float fi = float(i);
      float hx = fract(sin(fi * 12.9898 + 3.7) * 43758.547);
      float hy = fract(hx * 17.13), hr = fract(hx * 31.71);
      vec2 c = vec2((fi / 6.0 - 0.5 + (hx - 0.5) * 0.12) * 2.0 * halfW * 0.92, 0.10 + 0.34 * hy);
      if (abs(c.x - L.x) < 0.12) c.y += 0.30;
      float r = 0.010 + 0.022 * hr;
      float dd = length(p - c) / r;
      float disc = smoothstep(1.0, 0.82, dd) * (0.55 + 0.45 * smoothstep(0.55, 0.95, dd));
      float fl = 0.75 + 0.25 * sin(uTime * (1.3 + hx * 1.7) + fi * 2.1);
      bk += vec3(1.0, 0.62, 0.30) * (disc * 0.22 + 0.06 * exp(-dd * 1.1)) * fl;
    }
    col += bk * uAct.x;
  }


  // The floor the bowl stands on, with a pool of light around it.
  float fdep = max(floorY - p.y, 0.0);
  float fz = fdep * 5.0 + 0.04;
  float pool = glow / (1.0 + 22.0 * (dv.x * dv.x + fz * fz));
  vec3 floorCol = vec3(0.012, 0.006, 0.020) + mix(rose, amber, pool * pool * 0.7) * pool * 0.30;
  col = mix(col, floorCol, smoothstep(floorY + 0.003, floorY - 0.010, p.y));

  // ---- smoke layers, back to front -------------------------------------
  float thresh = 0.43 - 0.075 * sw - 0.045 * breath * play;
  float warpAmt = 1.3 + 1.0 * sw + 0.5 * gust;
  float bil = 1.0 - 0.16 * sw;  // the 808 makes the billows bigger
  float upper = smoothstep(0.0, 0.9, p.y);
  float lowD = (p.y - floorY - 0.05) / 0.07;
  float low = exp(-lowD * lowD);
  float aboveL = p.y - L.y;
  vec2 toL = (L - ps) / max(dl, 0.001) * min(1.0, dl / 0.3);

  // One slow warp field shared by every layer (each reads it its own
  // way), so the layers curl together like one body of air.
  vec2 wp = ps * 1.25 + vec2(0.0, -t * 0.045);
  vec2 W = vec2(fbm3(wp + vec2(0.0, t * 0.10)), fbm3(wp + vec2(4.7, 2.3) - vec2(t * 0.08, 0.0))) - 0.5;

  // Far layer: wide, slow, dim, mostly lit by the room.
  float scF = 1.3 * bil;
  vec2 qF = ps * scF + vec2(3.1 - gustX * 0.6 * scF, 4.25) - vec2(0.0, t * 0.03 * scF) + W.yx * warpAmt * 0.9;
  float nF = fbm4(qF);
  // (Fuller in big sections, so the room never clears out while the
  // song is loud: its gaps don't line up with the main layer's.)
  float dF = clamp(smoothstep(thresh - 0.10 - 0.06 * warm, thresh + 0.22, nF) * (0.55 + 0.5 * upper) * (1.0 + 0.3 * warm), 0.0, 1.0);
  float oF = smoothstep(thresh - 0.06, thresh + 0.22, fbm2(qF + toL * 0.16));
  vec3 cF = shadowCol + ambCol * (0.30 + 0.75 * p.y) * (1.0 - 0.4 * dF) + warmCol * I * exp(-oF * 1.2) * 0.9;
  col = mix(col, cF, dF * 0.85);

  // Mid layer: the main body of smoke and the plume over the bowl, with
  // a fine fifth octave so its edges stay crisp at full resolution.
  float sc = 2.1 * bil;
  vec2 qM = ps * sc + vec2(11.7 - gustX * sc, 16.0) - vec2(0.0, t * 0.055 * sc) + W * warpAmt;
  float nM = fbm5(qM);
  // Erode the cloud edges with fine, upward-stretched noise: the torn,
  // fibrous look real smoke has where it thins out.
  float ero = noise(vec2(qM.x * 4.2, qM.y * 1.9) + W * 2.0);
  nM -= 0.07 * (ero - 0.5) * smoothstep(thresh + 0.25, thresh - 0.05, nM) + 0.0;
  float px = ps.x - L.x - 0.05 * sin(aboveL * 6.0 - t * 1.1) * clamp(aboveL * 3.0, 0.0, 1.0);
  float pw = 0.02 + 0.28 * max(aboveL, 0.0) * (1.0 + 0.5 * sw);
  float plume = exp(-px * px / (pw * pw)) * smoothstep(-0.01, 0.05, aboveL) * (1.0 - 0.5 * smoothstep(0.25, 0.9, aboveL));
  float dM = smoothstep(thresh, thresh + 0.11, nM) * (0.35 + 0.65 * upper + 0.5 * low);
  dM = clamp(max(dM, plume * smoothstep(0.3, 0.7, nM) * (0.85 + 0.3 * sw)), 0.0, 1.0);
  // Now and then the smoke drifts into a loose figure for a moment, then
  // tears apart. It is carved out of the smoke's own body (strongest where
  // the cloud already has substance), heavily warped and wide, so it reads
  // as a suggestion in the smoke, never a line drawn on top of it.
  float shD = 0.0;
  if (uShape.w > 0.01) {
    vec2 sq = (ps - uShape.xy) / max(uShape.z, 0.01);
    if (dot(sq, sq) < 3.5) {
      float er = uShape2.z;
      sq += W * (0.55 + 1.6 * er) + (vec2(ero, nM) - 0.5) * 0.18;
      float ca = cos(uShape2.y), sa = sin(uShape2.y);
      sq = vec2(ca * sq.x - sa * sq.y, sa * sq.x + ca * sq.y) * (1.0 - 0.18 * er);
      float sd = shapeDist(sq, uShape2.x);
      float wd = 0.12 + 0.16 * er;
      shD = exp(-sd * sd / (wd * wd)) * uShape.w;
      float body = smoothstep(0.30, 0.62, nM + 0.3 * (ero - 0.5));
      shD *= (0.45 + 0.55 * body) * clamp(1.0 - 0.95 * er, 0.0, 1.0);
      dM = max(dM, shD);
    }
  }
  // Light reaching this bit of smoke: march a few taps toward the
  // embers (thick smoke in between shades it) and one up toward the
  // dim room light.
  vec2 tq = toL * sc;
  float occ = smoothstep(thresh, thresh + 0.2, fbm2(qM + tq * 0.05)) * 0.6
            + smoothstep(thresh, thresh + 0.2, fbm2(qM + tq * 0.12)) * 0.8
            + smoothstep(thresh, thresh + 0.2, fbm2(qM + tq * 0.24)) * 0.9;
  float trans = exp(-occ * (1.0 - 0.3 * sw));
  float occU = smoothstep(thresh, thresh + 0.2, fbm2(qM + vec2(0.0, 0.18)));
  // A silver lining: the thin edge of a cloud that faces the light.
  float edge = smoothstep(thresh - 0.015, thresh + 0.03, nM) * (1.0 - smoothstep(thresh + 0.03, thresh + 0.10, nM));
  vec3 cM = shadowCol + ambCol * exp(-occU * 1.6) * (0.25 + 0.95 * p.y)
          + warmCol * I * trans * 2.0
          + mix(amber, rose, 0.4) * near * glow * 0.32;
  col = mix(col, cM, dM * 0.94);
  col += mix(warmCol, vec3(1.0, 0.86, 0.78), 0.35) * edge * trans * I * 0.28 * (0.4 + 0.6 * upper);
  col += act3(vec3(0.62, 0.52, 0.95), vec3(0.95, 0.45, 0.50), vec3(0.55, 0.70, 1.0)) * edge * (1.0 - occU) * 0.03 * (0.3 + p.y);
  // The figure catches a little extra room light.
  col += mix(ambCol * 1.8, flashCol * 0.5, 0.4) * shD * 0.26;

  // Smoke rings from the kicks.
  // (One call in a loop: Direct3D's shader compiler pastes in every call.)
  vec2 rg = vec2(0.0);
  for (int i = 0; i < 4; i++) {
    vec4 R = i < 2 ? (i == 0 ? uRing0 : uRing1) : (i == 2 ? uRing2 : uRing3);
    vec4 pick = vec4(i == 0 ? 1.0 : 0.0, i == 1 ? 1.0 : 0.0, i == 2 ? 1.0 : 0.0, i == 3 ? 1.0 : 0.0);
    rg += smokeRing(pr, R, dot(uRingT, pick), dot(uRingS, pick), dot(uRingE, pick), t);
  }
  float rD = clamp(rg.x, 0.0, 1.0);
  if (rD > 0.002) {
    float rl = rg.y / max(rg.x, 1e-3);
    float Ir = glow * (0.30 + 0.70 / (1.0 + 8.0 * dl * dl));
    vec3 cR = shadowCol + ambCol * (0.9 + 0.9 * p.y) * (0.6 + 0.4 * rl) + mix(rose, amber, 0.55) * Ir * rl * 1.5
            + flashCol * 0.10 * rl * rl;
    // Never darker than the smoke behind it: an old ring must not read
    // as a dark slit across lit smoke.
    col = mix(col, max(cR, col * 0.95), rD * 0.92);
    dM = max(dM, rD);
  }

  // Fine threads: thin wisps that wind along the warped flow, brightest
  // where the light reaches them. Stretched up, like rising smoke.
  {
    vec2 qt = vec2(qM.x * 1.5, qM.y * 0.62) + W * 0.8 + vec2(0.0, -t * 0.04);
    float th = fbm3(qt * 1.6);
    float line = abs(th - 0.5);
    float wdt = 0.008 + 0.008 * sw;
    float thread = exp(-line * line / (wdt * wdt));
    float th2 = abs(fbm2(qt * 2.7 + vec2(7.3, 1.1)) - 0.5);
    thread += 0.6 * exp(-th2 * th2 / (wdt * wdt * 0.6));
    float where = smoothstep(0.02, 0.4, dM + 0.5 * dF) * (1.0 - 0.5 * dM) * (0.35 + 0.65 * upper);
    vec3 tc = warmCol * I * (0.35 + 0.65 * trans) * 1.2 + ambCol * 0.55 * (0.3 + p.y);
    col += tc * thread * where * 0.32;
  }

  // Heat lightning from a snare: lights a cloud from inside, with a
  // faint glow through the clear air around it.
  {
    vec2 pf = p - uFlash.xy;
    float r = max(uFlash.w, 0.02);
    float F = uFlash.z * exp(-dot(pf, pf) / (r * r));
    float inside = max(max(dF * 0.8, dM), 0.3);
    float core = smoothstep(0.35, 0.75, max(nM, nF));
    col += flashCol * F * (0.08 + 1.2 * inside * (0.3 + 0.7 * core) + 0.6 * edge);
  }

  // God rays from the bowl, opening up on drops and hooks: crisp
  // shafts through the smoke, shadowed where thick smoke blocks them.
  {
    float ang = atan(dv.x, max(dv.y, 0.0) + 0.05);
    float sh = noise(vec2(ang * 7.0 + t * 0.05, t * 0.06)) * 0.6 + noise(vec2(ang * 17.0 - t * 0.07, 3.0)) * 0.4;
    sh = smoothstep(0.5, 0.85, sh);
    float cone = smoothstep(1.15, 0.25, abs(ang)) * smoothstep(-0.03, 0.08, dv.y);
    float fall = exp(-dl * 2.0) * smoothstep(1.0, 0.25, dl);
    float haze = 0.35 + 0.65 * max(dM, dF);
    float pulse = 0.85 + 0.45 * flare;
    col += mix(amber, rose, 0.25) * sh * cone * fall * haze * rays * glow * pulse * (0.35 + 0.65 * trans) * 0.5;
  }

  // Red velvet: heavy theatre curtains at both sides of the room, wide
  // enough to read on a phone. Deep folds (a few per curtain, uneven),
  // each catching a velvet sheen on its crest from a warm light above and
  // the bowl's glow; gathered in toward the wall at mid height by a
  // tie-back; the hem edge lit, with a soft shadow cast into the room.
  // The 808 sends a slow sway through the cloth.
  if (uAct.y > 0.01) {
    float cw = 0.075 + 0.07 * clamp(uMisc.z - 0.5, 0.0, 1.0);
    float ax = abs(p.x);
    float sgn = sign(p.x + 1e-5);
    // The inner edge: hanging straight, swept toward the wall by the
    // tie-back at ~42% height, flaring a little below it.
    float tieY = 0.42;
    float gy = (p.y - tieY) / 0.16;
    float gather = exp(-gy * gy);
    float hemFlare = (1.0 - smoothstep(0.0, tieY, p.y)) * 0.25;
    float swing = (0.010 + 0.012 * sway) * sin(p.y * 4.0 + t * 0.35 + sgn * 1.7) * smoothstep(tieY - 0.05, 1.0, p.y)
                + 0.006 * sin(p.y * 9.0 - t * 0.6 + sgn);
    float wid = cw * (1.0 - 0.38 * gather + hemFlare) + swing;
    float edgeX = halfW - wid;
    float on = smoothstep(edgeX - 0.0025, edgeX + 0.0025, ax);
    // Across the cloth: 0 at its inner edge, 1 at the wall. Folds bunch
    // up where it is gathered.
    float u = clamp((ax - edgeX) / max(wid, 0.01), 0.0, 1.0);
    float fx = u * (2.3 + 1.0 * gather) + 0.22 * sin(p.y * 2.6 + sgn * 2.0 + t * 0.05) + 0.12 * sin(p.y * 7.3 + sgn);
    float ph = fx * 6.2831;
    float fold = sin(ph + 0.6 * sin(ph * 0.5 + 1.3));
    float slope = cos(ph + 0.6 * sin(ph * 0.5 + 1.3));
    float crest = 0.5 + 0.5 * fold;
    // Velvet: dark in the valleys, a soft sheen on the crests, brightest
    // where the cloth turns away (grazing light).
    float sheen = crest * crest * (0.6 + 0.4 * abs(slope));
    float key = 0.35 + 0.65 * smoothstep(0.05, 0.95, p.y);   // warm light from above
    float bowl = 0.25 + 1.4 * I;
    vec3 vel = vec3(0.070, 0.005, 0.014) * (0.30 + 0.70 * crest)
             + vec3(0.78, 0.07, 0.11) * sheen * (0.14 + 0.22 * key + 0.35 * I) * (1.0 + 0.25 * flare)
             + vec3(1.00, 0.42, 0.34) * pow(crest, 10.0) * 0.08 * key * bowl;
    // The lit hem along the inner edge, and the cloth darker deep in the
    // folds toward the wall.
    float hx = (ax - edgeX) / 0.006;
    float hem = exp(-hx * hx);
    vel += vec3(0.85, 0.20, 0.18) * hem * (0.10 + 0.25 * I) * (0.5 + 0.5 * key);
    vel *= 0.55 + 0.45 * (1.0 - 0.5 * u);
    // The tie-back: a dark cord across the gather.
    float cy = (p.y - tieY - 0.012 * sin(u * 3.0)) / 0.006;
    float cord = exp(-cy * cy);
    vel = mix(vel, vec3(0.20, 0.10, 0.03) * (0.4 + 0.6 * I) + vec3(0.6, 0.38, 0.12) * 0.12 * key, cord * 0.85);
    vel *= 0.65 + 0.35 * smoothstep(0.0, 0.4, p.y);
    // Shadow cast into the room just inside the edge.
    float shade = (1.0 - on) * exp(-max(edgeX - ax, 0.0) / 0.03);
    col *= 1.0 - 0.45 * shade * uAct.y;
    col = mix(col, vel, on * uAct.y);
  }

  // Moonlight: soft volumetric shafts from an unseen window high on the
  // left. Only smoke shows them: clear air stays almost dark. The window
  // casts a faint frame (one mullion, two thinner bars) whose shadows blur
  // with distance, and dirty glass makes the shafts uneven.
  if (uAct.z > 0.01) {
    vec2 bd = vec2(0.418, -0.908);
    vec2 bv = p - vec2(-halfW - 0.06, 1.10);
    float along = dot(bv, bd);
    float across = dot(bv, vec2(-bd.y, bd.x));
    float u = across / (1.0 + 0.35 * along);
    float ww = 0.14 + 0.07 * min(uMisc.z, 1.6);
    float pen = 0.012 + 0.05 * max(along, 0.0);  // penumbra grows with distance
    float un = u / ww;
    float win = smoothstep(0.0, pen * 2.0 / ww + 0.04, un) * smoothstep(1.0, 1.0 - pen * 2.0 / ww - 0.06, un);
    float bw = (0.035 + 0.12 * max(along, 0.0)) ;
    float m0 = (un - 0.5) / bw, m1 = (un - 0.22) / (bw * 0.7), m2 = (un - 0.78) / (bw * 0.7);
    float frame = 1.0 - 0.55 * exp(-m0 * m0) - 0.30 * exp(-m1 * m1) - 0.30 * exp(-m2 * m2);
    // Uneven glass: soft streaks along the shaft, drifting very slowly.
    float gl = noise(vec2(un * 9.0 + t * 0.02, along * 0.6 - t * 0.03)) * 0.65
             + noise(vec2(un * 23.0 - t * 0.03, along * 1.5 + 4.0)) * 0.35;
    float glass = 0.35 + 0.95 * smoothstep(0.25, 0.8, gl);
    float fall = smoothstep(0.0, 0.30, along) * exp(-along * 0.6);
    float beam = win * frame * glass * fall * uAct.w;
    // Scattering follows the smoke; the fine erosion noise breaks it up so
    // the light looks like it lies inside the volume, not on top of it.
    float dens = max(dM, 0.7 * dF) * (0.75 + 0.5 * ero);
    col += moonCol * beam * (0.005 + 0.70 * dens * dens + 0.16 * dens + 0.18 * edge) * uAct.z;
    // A soft pale patch where it lands on the floor.
    col += moonCol * win * frame * smoothstep(floorY + 0.01, floorY - 0.03, p.y) * 0.035 * uAct.w * uAct.z;
  }

  // Near layer: big soft shapes drifting past in front, barely lit.
  vec2 qN = ps * 0.8 * bil + vec2(23.3 - gustX * 1.5 * 0.8, 32.0) - vec2(0.0, t * 0.085 * 0.8) + W.yx * warpAmt * 0.7;
  float nN = fbm3(qN);
  float dN = smoothstep(thresh + 0.1, thresh + 0.4, nN) * (0.35 + 0.65 * upper);
  // (Its shading reads its own density: the near layer is too soft to
  // need a separate tap toward the light.)
  float oN = smoothstep(thresh + 0.1, thresh + 0.4, nN + 0.08);
  vec3 cN = shadowCol * 0.7 + ambCol * 0.15 + warmCol * I * exp(-oN * 1.5) * 0.45;
  col = mix(col, cN, dN * 0.45);

  // The drop's eruption: a hot bloom low over the coals (local).
  col += amber * erupt * (0.55 / (1.0 + 60.0 * dl * dl)) * (0.4 + 0.6 * max(dM, 0.3));

  // Kick ring: a faint warm edge where the wave passes.
  col += warmCol * ring * 0.03 * dM;

  // ---- finish ------------------------------------------------------------
  vec2 vq = fc / uSize - 0.5;
  col *= 1.0 - 0.5 * dot(vq * vec2(1.15, 0.7), vq * vec2(1.15, 0.7));
  col = 1.0 - exp(-col * 0.95);
  col = pow(max(col, vec3(0.0)), vec3(1.12));
  col += (hash(fc + fract(uTime) * 17.0) - 0.5) / 255.0;

  // Keep every standard uniform live (unused ones must not be dropped).
  col += 1e-6 * (uTime + uHits.x + uHits.y + uHits.z + uHits.w + uLevels.x + uLevels.y + uLevels.z + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.x + uMisc.y + uMisc.z + uMisc.w);
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
