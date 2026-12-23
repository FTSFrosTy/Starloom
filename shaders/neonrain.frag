#version 460 core
#include <flutter/runtime_effect.glsl>

// Neon Rain: a rain-streaked car window, riding through a city at night.
// The camera is focused on the glass, so the city behind it melts into
// bokeh (with cat-eye shapes and chromatic fringes toward the edges, like a
// real fast lens) and slides past in layers, while every drop on the glass
// is a tiny inverted lens that shows that same city sharp. Now and then the
// car goes through a tunnel lit by sodium lamps (one per beat), a train
// passes on the viaduct, and on a drop the wiper clears the glass, the rain
// pours and the city's blocks surge one by one with the kicks.
//
// Everything is sized in pixels where it matters (edges, highlights), so it
// stays crisp at any render resolution.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo;
uniform vec4 uBandsHi;
uniform vec4 uMisc;    // play, flow, aspect, 0
uniform vec4 uRain;    // rain amount, rain clock, lightning, sign level
uniform vec4 uFx;      // bokeh bloom, warm 808 glow, sign glitch, lightning x
uniform vec4 uDrive;   // travel, beats (mod 64), drop, seconds since the surge kick
uniform vec4 uAct;     // tunnel span a, b (screen x), train progress (<0 none), wipe time
uniform vec4 uAct2;    // surge block (0..7), car speed, heart split, 0
uniform vec4 uEcgX;    // the heartbeat's last four spikes: where on the line
uniform vec4 uEcgA;    // ... and how tall (0: gone)

out vec4 fragColor;

const float TAU = 6.2831853;
const float PI = 3.1415927;
// The wiper: one stroke's seconds, resting angle either side of up.
const float WIPE_T = 0.42;
const float WIPE_A = 1.66;

float h12(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

vec3 h32(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yxz + 33.33);
  return fract((p3.xxy + p3.yzz) * p3.zyx);
}

float vnoise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  float a = h12(i);
  float b = h12(i + vec2(1.0, 0.0));
  float c = h12(i + vec2(0.0, 1.0));
  float d = h12(i + vec2(1.0, 1.0));
  return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// A cheap smooth 0..1 field (a few crossed sines) for big, slow patterns.
float snoise(vec2 p) {
  float v = sin(p.x * 1.7 + sin(p.y * 1.3) * 1.4) + sin(p.y * 2.3 - p.x * 0.9 + 1.7) + sin((p.x + p.y) * 3.1 + 4.2) * 0.5;
  return clamp(0.5 + v * 0.2, 0.0, 1.0);
}

// One of the 8 song bands, picked smoothly by a float index 0..7.
float band(float k) {
  vec4 wl = max(vec4(0.0), 1.0 - abs(vec4(k) - vec4(0.0, 1.0, 2.0, 3.0)));
  vec4 wh = max(vec4(0.0), 1.0 - abs(vec4(k) - vec4(4.0, 5.0, 6.0, 7.0)));
  return dot(wl, uBandsLo) + dot(wh, uBandsHi);
}

// City light colours: neon magenta, cyan, sodium amber, violet, cool white.
vec3 lightColor(float h) {
  if (h < 0.27) return vec3(1.0, 0.16, 0.58);
  if (h < 0.50) return vec3(0.10, 0.72, 1.0);
  if (h < 0.74) return vec3(1.0, 0.50, 0.14);
  if (h < 0.85) return vec3(0.56, 0.32, 1.0);
  return vec3(0.86, 0.90, 1.0);
}

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float sdSeg(vec2 p, vec2 a, vec2 b) {
  vec2 pa = p - a;
  vec2 ba = b - a;
  float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
  return length(pa - ba * h);
}

// A heart, tip at (0,0), lobes up to y ~1.1, x within +-0.6 (y up).
float sdHeart(vec2 p) {
  p.x = abs(p.x);
  if (p.y + p.x > 1.0) {
    vec2 a = p - vec2(0.25, 0.75);
    return sqrt(dot(a, a)) - 0.35355;
  }
  vec2 a = p - vec2(0.0, 1.0);
  vec2 b = p - 0.5 * max(p.x + p.y, 0.0);
  return sqrt(min(dot(a, a), dot(b, b))) * sign(p.x - p.y);
}

// The heart's crack: a zigzag from the notch (0, 1) down to the tip.
float crackD(vec2 p) {
  float d = sdSeg(p, vec2(0.0, 1.0), vec2(-0.10, 0.74));
  d = min(d, sdSeg(p, vec2(-0.10, 0.74), vec2(0.08, 0.50)));
  d = min(d, sdSeg(p, vec2(0.08, 0.50), vec2(-0.06, 0.27)));
  return min(d, sdSeg(p, vec2(-0.06, 0.27), vec2(0.0, 0.0)));
}

// Where the crack crosses height y (for cutting the heart in two).
float crackX(float y) {
  if (y > 0.74) return mix(-0.10, 0.0, min((y - 0.74) / 0.26, 1.0));
  if (y > 0.50) return mix(0.08, -0.10, (y - 0.50) / 0.24);
  if (y > 0.27) return mix(-0.06, 0.08, (y - 0.27) / 0.23);
  return mix(0.0, -0.06, max(y, 0.0) / 0.27);
}

vec2 rot(vec2 p, float a) {
  float c = cos(a), s = sin(a);
  return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// A neon tube at distance d (out of focus by blur): white-hot core,
// coloured body, soft halo.
vec3 tube(float d, vec3 c, float blur, float halo) {
  float body = smoothstep(0.003 + blur, 0.0, d);
  float glow = exp(-max(d, 0.0) / halo);
  return c * (body * 1.05 + glow * 0.42) + vec3(1.0, 0.95, 1.0) * body * body * 0.22;
}

// The block surge at screen column x01 (0..1): a flare on the block the
// last kick lit, and an afterglow on the few before it. 0 outside drops.
// Callers check uDrive.z > 0.01 first (an early return here would still
// cost the whole function on Skia's CPU pipeline).
float surgeAt(float x01) {
  float dropA = uDrive.z;
  float col = floor(clamp(x01, 0.0, 0.999) * 8.0);
  float k = mod(uAct2.x - col, 8.0);
  float age = uDrive.w;
  // A quick swell (a few frames) rather than a jump, then a slow fade.
  float fl = (k < 0.5 ? (1.0 - exp(-age * 12.0)) * exp(-age * 2.2) : 0.0) + 0.32 * exp(-k * 0.6 - age * 0.25);
  return fl * dropA;
}

// Everything behind the glass. q: x 0..aspect, y 0..1 (top down).
// sharp: 0 seen through fogged glass, 1 through a clear drop.
vec3 city(vec2 q, float sharp, float fog, float px) {
  float asp = uMisc.z;
  float play = uMisc.x;
  float lift = uLevels.z * play;
  float bloom = uFx.x;
  float travel = uDrive.x;
  float beats = uDrive.y;
  float dropA = uDrive.z;
  float y = q.y;
  float wide = smoothstep(0.5, 1.4, asp);

  // Night sky: deep navy, a magenta city-glow band at the horizon.
  vec3 col = mix(vec3(0.006, 0.009, 0.026), vec3(0.026, 0.020, 0.064), smoothstep(0.0, 0.62, y));
  float hz = exp(-(y - 0.6) * (y - 0.6) * 16.0);
  col += vec3(0.11, 0.028, 0.12) * hz * (0.85 + 0.5 * lift);
  // Low clouds, lit from below by the city.
  vec2 cq = q + vec2(travel * 0.006, 0.0);
  float cl = vnoise(cq * vec2(1.7, 4.2) + vec2(uTime * 0.012, 0.0)) * 0.65
      + vnoise(cq * vec2(4.1, 9.0) - vec2(uTime * 0.02, 0.0)) * 0.35;
  float cloudBand = smoothstep(0.02, 0.42, y) * smoothstep(0.66, 0.4, y);
  col += vec3(0.030, 0.016, 0.050) * cl * cl * cloudBand * 1.6;

  // Distant lightning: a soft glow inside the clouds, never a strobe.
  float lt = uRain.z;
  if (lt > 0.001) {
    float lx = (q.x - uFx.w * asp) / max(asp * 0.4, 0.22);
    float reach = exp(-lx * lx * 1.8) * smoothstep(0.66, 0.05, y);
    col += vec3(0.32, 0.36, 0.70) * lt * reach * (0.15 + 0.85 * cl * cl) * 0.16;
  }

  // Towers: three depths sliding past at their own speeds. Far ones are
  // pale with haze, near ones dark silhouettes; windows are soft through
  // the fog, crisp through a drop. In a drop the blocks surge in turn.
  float blur = mix(0.022, 0.003, sharp) + 0.004 * fog + px;
  for (int L = 0; L < 3; L++) {
    float fl = float(L);
    float n = 15.0 - fl * 5.0;
    float slide = travel * (0.025 + 0.035 * fl);
    float x = (q.x + slide) * n + fl * 13.7 + 3.0;
    float i = floor(x);
    float fx = fract(x);
    vec3 hb = h32(vec2(i, 4.0 + fl * 11.0));
    float top = mix(0.52, 0.60, hb.x) - fl * mix(0.03, 0.12, hb.y) - fl * fl * 0.035 * hb.z;
    float crown = step(0.7, hb.z);
    float ctop = top - 0.05;
    float roof = crown > 0.5 ? ctop : top;
    // A red aviation light on some taller roofs, blinking slowly.
    if (fl > 0.5 && hb.x > 0.55 && abs(y - roof) < 0.05) {
      vec2 ap = vec2((fx - 0.5) / n, y - roof + 0.012);
      float ar = length(ap);
      float bl = 0.5 + 0.5 * sin(uTime * 1.7 + hb.x * TAU);
      bl *= bl * bl;
      col += vec3(1.0, 0.10, 0.06) * (smoothstep(0.006 + blur * 0.4, 0.0, ar) * 0.9 + exp(-ar * 60.0) * 0.12) * bl * bl;
    }
    if (y > roof - blur - 0.004) {
      float gap = mix(0.015, 0.04, fl / 2.0) + mix(0.04, 0.10, fl / 2.0) * hb.y;
      float bw = blur * n;
      float mx = smoothstep(gap - bw, gap + bw, fx) * smoothstep(1.0 - gap + bw, 1.0 - gap - bw, fx);
      // Some towers step back into a narrower crown.
      float cx = smoothstep(0.30 + bw, 0.30 - bw, abs(fx - 0.5)) * smoothstep(ctop - blur, ctop + blur, y);
      float my = smoothstep(top - blur, top + blur, y);
      float m = max(mx * my, crown * cx);
      vec3 body = mix(vec3(0.034, 0.026, 0.070), vec3(0.006, 0.006, 0.016), fl / 2.0);
      body += vec3(0.05, 0.016, 0.06) * hz * (1.0 - fl / 2.0);
      // This block's surge (the two nearer layers).
      float sg = 0.0;
      if (fl > 0.5 && dropA > 0.01) sg = surgeAt(((i + 0.5 - fl * 13.7 - 3.0) / n - slide) / asp);
      // Windows: a grid of lit panes; blurred ones are soft blobs that fade
      // out before the cell edge.
      vec2 wg = vec2((fx - gap) / (1.0 - 2.0 * gap) * (5.0 + fl), (y - top) * (70.0 - fl * 14.0));
      vec2 wid = floor(wg);
      float wh = h12(wid + vec2(i * 31.0, fl * 7.0));
      float lit = step(0.72 - 0.12 * lift - 0.75 * sg, wh);
      vec2 wf = abs(fract(wg) - 0.5);
      float wm = max(wf.x, wf.y * 0.85);
      float pane = mix(smoothstep(0.5, 0.0, wm) * 0.8, smoothstep(0.36, 0.30, wm), sharp);
      vec3 wc = mix(vec3(1.0, 0.60, 0.28), vec3(0.55, 0.80, 1.0), step(0.5, fract(wh * 13.7)));
      wc = mix(wc, vec3(1.0, 0.35, 0.75), sg * 0.5 * step(0.5, hb.y));
      body += wc * lit * pane * (0.14 - fl * 0.03) * mix(0.55, 1.0, sharp) * (0.8 + 0.5 * lift + 1.2 * sg) * smoothstep(top + 0.008, top + 0.03, y) * mx;
      // A neon trim along the roof that flares with the surge.
      if (sg > 0.01) {
        vec3 tc = hb.y > 0.5 ? vec3(1.0, 0.2, 0.62) : vec3(0.2, 0.82, 1.0);
        body += tc * sg * 0.55 * exp(-max(y - roof, 0.0) / (0.004 + blur)) * mx;
      }
      col = mix(col, body, m * 0.94);
    }
  }

  // Now and then a train of lit windows rushes along an elevated line in
  // the middle distance (its dark viaduct only shows against its light).
  float ty = 0.612;
  float tp = uAct.z;
  if (tp >= 0.0) {
    if (abs(y - ty) < 0.07) {
      float vb = blur * 0.8;
      float LT = 2.6;
      float head = asp + 0.1 - tp * (asp + 0.3 + LT);
      float tx = q.x - head;
      if (tx > -0.25 && tx < LT + 0.05) {
        float CL = 0.42;
        float ci = floor(tx / CL);
        float fc = fract(tx / CL) * CL;
        float hb = 0.005 + blur * 0.5; // also a little motion blur
        float alongT = smoothstep(-hb, hb, tx) * smoothstep(LT + hb, LT - hb, tx);
        float deck = smoothstep(ty - vb, ty + vb, y) * smoothstep(ty + 0.016 + vb, ty + 0.016 - vb, y);
        col = mix(col, vec3(0.008, 0.007, 0.018), deck * 0.85 * smoothstep(-0.25, 0.1, tx) * smoothstep(LT + 0.05, LT - 0.2, tx));
        float car = alongT * smoothstep(0.0, hb, fc) * smoothstep(CL, CL - 0.014 - hb, fc);
        float bodyY = smoothstep(ty - 0.042 - vb, ty - 0.042 + vb, y) * smoothstep(ty + vb, ty - vb, y);
        col = mix(col, vec3(0.012, 0.012, 0.026), car * bodyY * 0.92);
        // The windows: a lit band with dark pillars.
        float wx = fract((fc - 0.03) / 0.052);
        float soft = 0.12 + hb * 9.0;
        float pane = smoothstep(0.08, 0.08 + soft, wx) * smoothstep(0.92, 0.92 - soft, wx) * step(0.03, fc) * step(fc, CL - 0.04);
        float band = smoothstep(ty - 0.034 - vb * 0.6, ty - 0.032 + vb * 0.6, y) * smoothstep(ty - 0.013 + vb * 0.6, ty - 0.015 - vb * 0.6, y);
        float warm = step(0.7, h12(vec2(ci, 7.0)));
        vec3 wc = mix(vec3(0.70, 0.92, 1.0), vec3(1.0, 0.78, 0.52), warm);
        col += wc * car * band * mix(0.25, 1.0, pane) * mix(0.55, 0.8, sharp);
        // Their light spilling into the rain around the train.
        float dyb = abs(y - (ty - 0.024));
        col += wc * alongT * exp(-dyb * 32.0) * 0.07;
        // The headlight.
        vec2 hd = vec2(tx + 0.004, y - (ty - 0.012));
        col += vec3(1.0, 0.95, 0.85) * (exp(-dot(hd, hd) * 9000.0) * 1.2 + exp(-length(hd) * 30.0) * 0.12);
      }
    }
  }

  // The street below the skyline: dark mass with a hazy glow.
  col = mix(col, vec3(0.014, 0.010, 0.030) + vec3(0.04, 0.012, 0.045) * hz, smoothstep(0.64, 0.82, y) * 0.85);

  // A low warm glow that swells with the 808 (street lights through rain).
  vec2 gq = (q - vec2(asp * 0.5, 1.08)) / vec2(max(asp, 0.6) * 0.6, 0.32);
  float gl = exp(-dot(gq, gq));
  col += mix(vec3(1.0, 0.36, 0.16), vec3(1.0, 0.20, 0.46), 0.4 + 0.3 * lift) * gl * (0.045 + 0.13 * uFx.y);

  float sblur = mix(0.014, 0.0015, sharp) + fog * 0.003 + px * 0.7;
  float lvl = uRain.w;
  // The giant sign: a neon heart with a heartbeat monitor line through it.
  // The trace sweeps the line once a bar and every kick writes a
  // spike right under the trace head, so the spikes land on the kicks; the
  // heart itself beats with the kick (it dims between them, so through a
  // loud song it breathes rather than glares). The snare makes it stutter;
  // a drop breaks it in two for a few seconds, then it mends.
  {
    vec2 c = vec2(asp * mix(0.5, 0.64, wide) + 0.012 * asp * sin(travel * 0.05), mix(0.17, 0.19, wide));
    float s = mix(0.128, 0.112, wide);
    vec2 dq = q - c;
    vec2 box = vec2(s * 1.6 + 0.07, s * 0.78 + 0.08);
    if (abs(dq.x) < box.x && abs(dq.y) < box.y) {
      float win = smoothstep(box.x, box.x - 0.05, abs(dq.x)) * smoothstep(box.y, box.y - 0.05, abs(dq.y));
      vec2 p = dq / s;
      vec2 hp = vec2(p.x, 0.56 - p.y);
      float splitA = uAct2.z;
      // The heart swells a little on each kick (about its middle).
      float pump = bloom * play;
      vec2 hq = (hp - vec2(0.0, 0.55)) / (1.0 + 0.05 * pump) + vec2(0.0, 0.55);
      // Broken, the two halves fall apart: each slides out and tips away
      // about the heart's point, the right one sagging a little lower.
      float split = splitA * 0.115;
      vec2 hl = rot(hq + vec2(split, 0.0), -1.6 * split);
      vec2 hr = rot(hq - vec2(split, -split * 0.6), 1.9 * split);
      vec3 sign = vec3(0.0);
      // The heart (its own box: the halo fades out well inside it).
      float hm = 0.16 / s;
      if (abs(hq.x) < 0.62 + split + hm && hq.y > -hm && hq.y < 1.12 + hm) {
        float beat = 0.9;
        vec3 hcol = mix(vec3(1.0, 0.13, 0.50), vec3(1.0, 0.18, 0.32), splitA * 0.6);
        vec3 heart;
        float hh = 0.032 * (1.0 + 0.8 * fog);
        if (split < 1e-4) {
          // Whole: one heart (the glitch drops its right half).
          float dh = abs(sdHeart(hq)) - 0.012;
          heart = tube(dh * s, hcol, sblur, hh) * (1.0 - uFx.z * smoothstep(-0.05, 0.05, hq.x));
        } else {
          // Each half: its outline up to the crack, and the jagged edge.
          float hdl = sdHeart(hl), hdr = sdHeart(hr);
          float sl = abs(hdl) - 0.012, sr = abs(hdr) - 0.012;
          float jl = max(crackD(hl) - 0.012, hdl);
          float jr = max(crackD(hr) - 0.012, hdr);
          float dl = max(sl, hl.x - crackX(hl.y));
          float dr = max(sr, crackX(hr.y) - hr.x);
          // The jagged edges are dimmer than the outline (bent glass).
          vec3 jc = hcol * vec3(1.0, 0.85, 0.95);
          heart = tube(dl * s, hcol, sblur, hh) + tube(jl * s, jc, sblur, hh) * 0.55 * splitA
              + (tube(dr * s, hcol, sblur, hh) + tube(jr * s, jc, sblur, hh) * 0.55 * splitA) * (1.0 - uFx.z);
        }
        float hw = smoothstep(0.62 + split + hm, 0.62 + split + hm * 0.35, abs(hq.x))
            * smoothstep(-hm, -hm * 0.35, hq.y) * smoothstep(1.12 + hm, 1.12 + hm * 0.35, hq.y);
        sign += heart * beat * lvl * 0.7 * hw;
        // The crack: a zigzag from the notch to the tip (gone while broken;
        // back as a scar once it mends).
        float crackOn = 1.0 - smoothstep(0.0, 0.3, splitA);
        if (crackOn > 0.0 && abs(hq.x) < 0.1 + hm) {
          float dz = crackD(hq) - 0.008;
          sign += tube(dz * s, vec3(1.0, 0.62, 0.86), sblur, 0.02) * crackOn * 0.5 * (1.0 - 0.7 * uFx.z) * lvl * beat * 0.7;
        }
      }
      // The heartbeat line: flat, with the spike nearest this pixel drawn
      // on it (a spike is one QRS shape, its height the kick's).
      float de = length(vec2(max(abs(hp.x) - 1.55, 0.0), hp.y - 0.5));
      vec4 sd = abs(vec4(hp.x) - uEcgX);
      float m01 = min(sd.x, sd.y), m23 = min(sd.z, sd.w);
      float nx = sd.x <= sd.y ? uEcgX.x : uEcgX.y;
      float na = sd.x <= sd.y ? uEcgA.x : uEcgA.y;
      float nx2 = sd.z <= sd.w ? uEcgX.z : uEcgX.w;
      float na2 = sd.z <= sd.w ? uEcgA.z : uEcgA.w;
      if (m23 < m01) {
        nx = nx2;
        na = na2;
      }
      float sx = hp.x - nx;
      if (abs(sx) < 0.36 + hm && na > 0.01) {
        vec2 v = vec2(sx, hp.y - 0.5);
        float a = na;
        float ds = sdSeg(v, vec2(-0.36, 0.0), vec2(-0.25, 0.10 * a));
        ds = min(ds, sdSeg(v, vec2(-0.25, 0.10 * a), vec2(-0.16, 0.0)));
        ds = min(ds, sdSeg(v, vec2(-0.16, 0.0), vec2(-0.09, 0.0)));
        ds = min(ds, sdSeg(v, vec2(-0.09, 0.0), vec2(-0.04, -0.18 * a)));
        ds = min(ds, sdSeg(v, vec2(-0.04, -0.18 * a), vec2(0.03, 0.52 * a)));
        ds = min(ds, sdSeg(v, vec2(0.03, 0.52 * a), vec2(0.10, -0.40 * a)));
        ds = min(ds, sdSeg(v, vec2(0.10, -0.40 * a), vec2(0.16, 0.0)));
        ds = min(ds, sdSeg(v, vec2(0.16, 0.0), vec2(0.27, 0.10 * a)));
        ds = min(ds, sdSeg(v, vec2(0.27, 0.10 * a), vec2(0.36, 0.0)));
        // Outside the spike's span the flat line carries on as usual.
        de = abs(sx) < 0.36 ? ds : min(de, ds);
      }
      de -= 0.009;
      // The trace: lit behind its head, fading (wrapped, so the lit length
      // and the sign's brightness stay even); the head is white hot.
      float hx = -1.75 + 3.5 * fract(beats * 0.25);
      float e = hx - hp.x;
      float ew = mod(e + 0.45, 3.5) - 0.45;
      float trail = smoothstep(-0.45, 0.05, ew) * exp(-max(ew, 0.0) * 0.75);
      // A spike is a lot of tube in a little width: keep its swell gentle.
      trail *= 1.0 - 0.85 * na * exp(-sx * sx * 24.0);
      float headGlow = exp(-e * e * 120.0);
      float ends = smoothstep(1.58, 1.3, abs(hp.x));
      vec3 ecol = mix(vec3(0.16, 0.86, 1.0), vec3(0.8, 0.95, 1.0), headGlow * 0.5);
      sign += tube(de * s, ecol, sblur, 0.014 * (1.0 + 0.6 * fog)) * (0.24 + 0.62 * trail) * ends * 0.72;
      col += sign * win;
    }
  }
  // The blade sign: a tall amber frame with violet rings that chase down
  // it once per beat. It's nearer, so it slides past and comes round again.
  {
    float bx = mod(asp * mix(0.17, 0.44, wide) - travel * 0.07 + 0.3, asp + 0.6) - 0.3;
    vec2 c = vec2(bx, mix(0.46, 0.43, wide));
    float sc = mix(0.8, 0.75, wide);
    vec2 dq = q - c;
    vec2 box = vec2(0.04 * sc + 0.1, 0.16 * sc + 0.1);
    if (abs(dq.x) < box.x && abs(dq.y) < box.y) {
      float win = smoothstep(box.x, box.x - 0.05, abs(dq.x)) * smoothstep(box.y, box.y - 0.05, abs(dq.y));
      vec2 p = dq / sc;
      float breathe = 0.8 + 0.1 * sin(uTime * 0.9) + 0.3 * band(5.0) * play;
      float d = abs(sdRoundBox(p, vec2(0.032, 0.14), 0.02)) - 0.0022;
      vec3 sb = tube(d, vec3(1.0, 0.48, 0.13), sblur, 0.035) * 0.5 * breathe;
      for (int k = 0; k < 4; k++) {
        float yk = -0.10 + float(k) * 0.066;
        float dr = abs(length(p - vec2(0.0, yk)) - 0.017) - 0.0018;
        float chase = 0.45 + 0.85 * exp(-mod(beats - float(k), 4.0) * 1.8) * (0.4 + 0.6 * play);
        sb += tube(dr, vec3(0.62, 0.34, 1.0), sblur, 0.028) * 0.5 * chase * breathe;
      }
      col += sb * win;
    }
  }

  // Bokeh: five depths of out-of-focus lights sliding past (near ones
  // faster). Near layers are big, soft and follow the bass; far ones are
  // small points that follow the air.
  vec3 bok = vec3(0.0);
  vec3 halo = vec3(0.0);
  // Narrow (phone) screens see a wider slice of the city: smaller, more lights.
  float zoom = mix(1.2, 1.0, wide);
  vec2 qb = vec2(q.x * zoom, 0.55 + (q.y - 0.55) * zoom);
  vec2 mid = vec2(asp * 0.5, 0.5);
  float halfDiag = length(vec2(asp * 0.5, 0.5));
  for (int L = 0; L < 5; L++) {
    float fl = float(L);
    float sc = 2.2 + fl * 1.5 + fl * fl * 0.85;
    vec2 off0 = vec2(fl * 7.31 + uTime * 0.010 * (fl - 2.0), fl * 3.17);
    float slide = travel * 0.16 / (1.0 + fl * 0.9);
    vec2 off = off0 + vec2(slide * sc * zoom, sin(uTime * 0.06 + fl) * 0.04);
    vec2 g = qb * sc + off;
    vec2 id = floor(g);
    vec2 f = fract(g) - 0.5;
    vec3 s3 = h32(id * 1.7 + 11.0 + fl * 5.0);
    float near = 1.0 - fl / 4.0;
    // The cell's place in the city (its centre, unzoomed) and on screen.
    vec2 cw = (id + 0.5 - off0) / sc;
    cw.y = 0.55 + (cw.y - 0.55) / zoom;
    cw.x /= zoom;
    vec2 cs = (id + 0.5 - off) / sc;
    cs.x /= zoom;
    cs.y = 0.55 + (cs.y - 0.55) / zoom;
    float cy = cw.y;
    // Lights gather in clusters with dark gaps, mostly below the skyline.
    float dens;
    if (L == 0) {
      dens = 0.42 * smoothstep(0.50, 0.85, cy);
    } else if (L == 1) {
      dens = 0.5 * smoothstep(0.42, 0.7, cy) + 0.04;
    } else if (L == 2) {
      dens = 0.5 * exp(-(cy - 0.68) * (cy - 0.68) * 30.0) + 0.04 * step(0.45, cy);
    } else if (L == 3) {
      dens = 0.55 * exp(-(cy - 0.63) * (cy - 0.63) * 60.0) + 0.03 * step(0.4, cy);
    } else {
      dens = 0.65 * exp(-(cy - 0.6) * (cy - 0.6) * 140.0) + 0.02 * step(0.5, cy);
    }
    // Cells that can't light even in the densest cluster skip the noise.
    float liftD = 0.12 * lift * step(0.36, cy);
    if (dens * 1.5 + liftD <= s3.x) continue;
    float clump = snoise(cw * 4.2 + fl * 2.7);
    dens = dens * smoothstep(0.3, 0.75, clump) * 1.5 + liftD;
    float on = smoothstep(s3.x, s3.x + 0.08, dens);
    if (on > 0.0) {
      vec3 r3 = h32(id + fl * 31.0);
      float rad = (0.13 + 0.15 * r3.z) * mix(1.0, 0.8, fl / 4.0);
      vec2 c = (r3.xy - 0.5) * (0.96 - 2.0 * rad) * 0.5;
      float bk = min(fl * 1.75 + step(0.5, s3.z), 7.0);
      float bv = band(bk);
      rad *= 1.0 + bloom * 0.12 * near * near + 0.05 * bv * play;
      // Through a clear drop the light is smaller and sharper.
      rad *= mix(1.0, 0.55, sharp);
      vec2 dp = f - c;
      float d = length(dp);
      // Edge softness: at least ~1 pixel, more through the fog.
      float pxc = px * sc * zoom;
      float e = max(rad * mix(mix(0.10, 0.05, fl / 4.0) + 0.08 * fog, 0.25, sharp), pxc * 1.3);
      // Cat-eye: toward the frame edges a second pupil clips the disc.
      vec2 v = cs - mid;
      float vl = length(v);
      vec2 vd = v / max(vl, 1e-4);
      float k = smoothstep(0.25, 1.0, vl / halfDiag) * (1.0 - sharp);
      float cat = smoothstep(rad * 1.04, rad * 1.04 - e, length(dp + vd * rad * 0.62 * k));
      // Chromatic fringe: the channels' discs are shifted along the radius.
      float ca = rad * (0.02 + 0.05 * k);
      float shift = ca * dot(dp, vd) / max(d, 1e-4);
      vec3 disc = smoothstep(vec3(rad), vec3(rad - e), vec3(d - shift, d, d + shift));
      // A real lens: a brighter rim, faint onion rings, a darker centre.
      float rim = smoothstep(rad * 0.45, rad * 0.97, d);
      float tex = (0.68 + 0.32 * rim * rim) * (1.0 + 0.04 * near * sin(d / rad * 22.0 + r3.x * 6.0) * (1.0 - sharp));
      float tw = 0.84 + 0.16 * sin(uTime * (0.5 + s3.y) + s3.z * TAU);
      float sg = 0.0;
      if (dropA > 0.01) sg = surgeAt(cs.x / asp);
      float react = mix(1.0, 0.65 + 0.7 * bv, play) * (1.0 + bloom * (0.05 + 0.22 * near * near)) * (1.0 + 0.35 * lift + 0.3 * sg);
      // Big near discs are dimmer (their light is spread out); a few are bright.
      float hb = fract((r3.x + s3.z) * 23.17 + r3.y * 5.3);
      float br = mix(0.2, 0.62, fl / 4.0) * (0.3 + 2.6 * hb * hb * hb) * tw * react * on * smoothstep(0.15, 0.3, hb);
      br *= mix(1.0, 1.6, sharp);
      // Neighbouring lights share a hue family, so colour comes in pools.
      float pool = snoise(cw * vec2(1.4, 2.4) + 4.0);
      vec3 lc = lightColor(fract(mix(s3.y, pool * 1.25 - 0.1, 0.8)));
      // Far lights lose some colour in the haze (warm white streetlights).
      lc = mix(lc, vec3(1.0, 0.82, 0.62) * dot(lc, vec3(0.3, 0.5, 0.2)) * 1.3, 0.35 * fl / 4.0);
      bok += lc * disc * cat * tex * br;
      // A soft halo, kept inside the cell so no edges show.
      float hd = max(0.0, 1.0 - d / 0.48);
      halo += lc * hd * hd * br * 0.16;
    }
  }
  // Street level traffic: two lanes of cars, each a pair of tail (or
  // head) lights smeared a little along the road by the speed.
  for (int k = 0; k < 2; k++) {
    float fk = float(k);
    float sc = 9.0;
    float lane = 0.87 + fk * 0.05;
    float dir = fk * 2.0 - 1.0;
    vec2 g = vec2(q.x * sc + dir * uTime * 0.5 * (1.0 + 0.5 * uLevels.y * play) + travel * 0.22 * sc + fk * 3.3, (q.y - lane) * sc);
    vec2 id = floor(g);
    vec2 f = fract(g) - 0.5;
    if (id.y == 0.0) {
      vec3 r3 = h32(vec2(id.x, 91.0 + fk));
      if (r3.x < 0.42) {
        vec3 lc = fk < 0.5 ? vec3(1.0, 0.16, 0.10) : vec3(1.0, 0.86, 0.68);
        float rad = (0.06 + 0.02 * r3.y) * mix(1.0, 0.6, sharp);
        vec2 cp = f - vec2((r3.z - 0.5) * 0.2, 0.0);
        cp.x = abs(cp.x) - 0.21;
        float d = length(cp * vec2(0.6, 1.0));
        float disc = smoothstep(rad, rad - max(rad * mix(0.15, 0.3, sharp), px * sc * 1.3), d);
        bok += lc * disc * (0.22 + 0.08 * r3.y);
        float hd = max(0.0, 1.0 - length(cp) / 0.4);
        halo += lc * hd * hd * 0.045;
      }
    }
  }
  col += bok + halo * (0.55 + 1.3 * fog);

  // Drop surge: saturate and lift the whole city a little (slowly).
  float l = dot(col, vec3(0.299, 0.587, 0.114));
  col = mix(vec3(l), col, 1.0 + 0.3 * lift);
  return max(col, 0.0) * (1.0 + 0.1 * lift);
}

// How much of the window the tunnel covers at screen x (0..1), soft edged.
float tunnelCover(float xs) {
  return smoothstep(uAct.x - 0.025, uAct.x + 0.025, xs) * smoothstep(uAct.y + 0.025, uAct.y - 0.025, xs);
}

// The tunnel, in perspective: the car drives down a tiled tube toward a
// vanishing point ahead-right of the window. World units, camera at the
// origin looking down +z (y up); the near wall is close on the left.
const float TN_F = 0.9;    // focal length (screen heights)
const float TN_XL = -0.62; // near wall
const float TN_XR = 1.55;  // far wall
const float TN_YF = -0.42; // road
const float TN_YC = 0.80;  // ceiling
const float TN_S = 2.4;    // lamp spacing: one lamp passes per beat

vec2 tunnelVP() {
  // Ahead-right of the window on a wide screen; nearer the middle on a
  // phone, so the tube (not just the near wall) fills the frame.
  float wide = smoothstep(0.5, 1.4, uMisc.z);
  return vec2(uMisc.z * 0.5 + mix(0.06, 0.3, wide) * min(uMisc.z, 1.0), mix(0.45, 0.42, wide));
}

// A row of sodium lamps along z at L (x, y), seen at screen offset s from
// the vanishing point: the glowing tubes, smeared by speed, plus a halo.
// run: how far the car has gone; mb: motion smear; w: screen blur;
// stretch: extra smear along the row (wet-road reflections).
vec2 lampRow(vec2 s, vec2 L, float run, float mb, float w, float stretch) {
  float ll = length(L);
  float sL = dot(s, L) / (ll * ll);
  float z = TN_F / max(sL, 1e-3);
  float ok = step(1e-3, sL) * step(z, 300.0);
  float acr = length(s - sL * L) * z / TN_F;
  float along = z + run;
  float da = along - TN_S * floor(along / TN_S + 0.5);
  float wz = w * z * z / (TN_F * ll) * stretch;
  float wa = w * z / TN_F;
  // Close by, the lamps rush past fastest on screen: smear them into
  // streaks (spreading, not adding, their light) so the light stays even.
  float base = 0.3 + mb;
  float halfLen = min(base + 0.9 * max(0.0, 3.0 - z), TN_S * 0.5);
  float ca = smoothstep(halfLen + wz + 0.03, halfLen - min(wz, halfLen) * 0.5, abs(da)) * mix(base / halfLen, 1.0, 0.35);
  // Far away the lamps run together into one line (average them).
  ca = mix(ca, 2.0 * halfLen / TN_S, clamp(wz / TN_S - 0.2, 0.0, 1.0));
  float r = 0.045;
  float cb = exp(-acr * acr / (r * r + wa * wa)) * r / sqrt(r * r + wa * wa);
  float nearL = exp(-max(abs(da) - halfLen, 0.0) * 2.2 / stretch);
  nearL = mix(nearL, min(1.0, (2.0 * halfLen + 0.9 * stretch) / TN_S), clamp(wz / TN_S - 0.1, 0.0, 1.0));
  float halo = nearL * exp(-acr / (0.03 * z + 0.06)) * 0.25 + nearL * exp(-acr / (0.12 * z + 0.25)) * 0.06;
  return vec2(ca * cb, halo) * ok;
}

// Light on a surface point P from a lamp row at L (nearest three lamps).
float lampLight(vec3 P, vec2 L, float along) {
  float da = along - TN_S * floor(along / TN_S + 0.5);
  vec2 dxy = P.xy - L;
  float r2 = dot(dxy, dxy);
  float s = 0.0;
  for (int k = -1; k < 2; k++) {
    float a = da + float(k) * TN_S;
    s += 1.0 / (1.0 + (a * a * 0.3 + r2) * 3.0);
  }
  return s;
}

// A car ahead: a dark rounded silhouette (body and cabin, its roof
// catching the lamps), two tail-light bars and their red streaks on the
// wet road. Returns (glow, body cover, roof light).
float rbox(vec2 p, vec2 c, vec2 h, float r) {
  vec2 q = abs(p - c) - h + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec3 tailCar(vec2 s, float x, float z) {
  float sc = TN_F / z;
  vec2 p = s / sc;  // back to world units on the car's plane
  float aa = 0.004 / sc + 0.01;
  float dBody = rbox(p, vec2(x, TN_YF + 0.21), vec2(0.42, 0.13), 0.06);
  float dCab = rbox(p, vec2(x, TN_YF + 0.42), vec2(0.31, 0.12), 0.08);
  float body = smoothstep(aa, -aa, min(dBody, dCab));
  float roof = smoothstep(aa * 2.0, -aa, dCab) * smoothstep(TN_YF + 0.42, TN_YF + 0.54, p.y);
  // Tail-light bars at the body's upper corners.
  vec2 l1 = p - vec2(x - 0.33, TN_YF + 0.27);
  vec2 l2 = p - vec2(x + 0.33, TN_YF + 0.27);
  vec2 hb = vec2(0.075, 0.028);
  float g = smoothstep(aa, -aa, rbox(l1, vec2(0.0), hb, 0.02)) + smoothstep(aa, -aa, rbox(l2, vec2(0.0), hb, 0.02));
  float a1 = length(l1 * vec2(0.6, 1.0)), a2 = length(l2 * vec2(0.6, 1.0));
  g += 0.25 * (exp(-a1 / 0.06) + exp(-a2 / 0.06)) + 0.05 * (exp(-a1 / 0.3) + exp(-a2 / 0.3));
  // Reflections: soft streaks down the road below each light.
  float below = clamp((TN_YF - p.y) / 0.9, 0.0, 1.0);
  float ry = step(p.y, TN_YF) * (1.0 - below);
  vec2 rq = vec2(l1.x, l2.x) / 0.07;
  g += 0.3 * ry * (exp(-rq.x * rq.x) + exp(-rq.y * rq.y));
  return vec3(g, body, roof);
}

// Inside a tunnel: tiled walls, a concrete ceiling and a wet road all
// converging ahead, rows of sodium lamps streaking past (one per beat,
// so the light stays even), tail lights of the traffic ahead.
vec3 tunnelView(vec2 q, float sharp, float fog, float px) {
  vec2 s = vec2(q.x, 0.0) - vec2(tunnelVP().x, 0.0);
  s.y = tunnelVP().y - q.y;
  vec3 d = vec3(s, TN_F);
  float tx = d.x < 0.0 ? TN_XL / min(d.x, -1e-4) : TN_XR / max(d.x, 1e-4);
  float ty = d.y > 0.0 ? TN_YC / max(d.y, 1e-4) : TN_YF / min(d.y, -1e-4);
  float t = min(min(tx, ty), 300.0);
  vec3 P = d * t;
  float z = P.z;
  float spd = clamp(uAct2.y, 0.0, 1.5);
  float run = uDrive.y * TN_S;
  float along = z + run;
  float w = mix(0.006, 0.001, sharp) + 0.003 * fog + px;
  float mb = 0.08 + 0.3 * spd;

  float onWall = step(tx, ty);
  float nearWall = onWall * step(d.x, 0.0);
  float onFloor = (1.0 - onWall) * step(d.y, 0.0);
  float onCeil = (1.0 - onWall) * step(0.0, d.y);
  // Screen-space footprint of one blur step on the surface.
  float sn = onWall > 0.5 ? abs(s.x) : abs(s.y);
  float wz = w * z / max(sn, 1e-3) + mb * 0.6;
  float wa = w * z / TN_F;

  // Lamp rows: wall-mounted high on the near wall, and one down the
  // middle of the ceiling.
  vec2 LA = vec2(TN_XL + 0.03, 0.60);
  vec2 LB = vec2(0.55, TN_YC - 0.01);
  vec2 LC = vec2(TN_XR - 0.03, 0.60);
  float light = lampLight(P, LA, along) + 0.8 * lampLight(P, LB, along) + 0.9 * lampLight(P, LC, along);

  vec3 sod = vec3(1.0, 0.52, 0.16);
  vec3 col;
  if (onWall > 0.5) {
    // Glazed tiles: cream, a little uneven; seams along the wall stay
    // crisp, the ones across it smear into speed lines.
    float a = P.y;
    float ti = h12(vec2(floor(along / 0.3), floor(a / 0.1) + 40.0 * nearWall));
    ti = mix(ti, 0.5, clamp(max(wz / 0.3, wa / 0.1), 0.0, 1.0));
    vec3 alb = vec3(0.52, 0.45, 0.37) * (0.85 + 0.3 * ti);
    float hs = (0.5 - abs(fract(a / 0.1) - 0.5)) * 0.1;
    float seamH = exp(-hs * hs / (0.00004 + wa * wa)) * 0.008 / (0.008 + wa);
    float vs = (0.5 - abs(fract(along / 0.3) - 0.5)) * 0.3;
    float seamV = exp(-vs * vs / (0.0001 + wz * wz)) * 0.012 / (0.012 + wz);
    alb *= 1.0 - 0.4 * clamp(seamH + seamV, 0.0, 1.0);
    // A grimy dark skirting band near the road.
    alb *= mix(0.35, 1.0, smoothstep(TN_YF + 0.12, TN_YF + 0.3, a));
    col = alb * (vec3(0.012, 0.014, 0.022) + vec3(0.5, 0.33, 0.17) * light);
    // Glossy glaze: each lamp leaves a bright smeared sheen on the tiles.
    float da = along - TN_S * floor(along / TN_S + 0.5);
    float sh = exp(-da * da / (0.6 + mb * mb)) * exp(-(a - 0.25) * (a - 0.25) / 0.1225);
    col += sod * sh * 0.05 * (0.6 + 0.4 * nearWall);
    // Blue safety lights low on the walls, every half spacing.
    float ea = along - TN_S * 0.5 * floor(along / (TN_S * 0.5) + 0.5);
    vec2 ep = vec2(max(abs(ea) - 0.03 - mb * 0.3, 0.0) / (0.02 + wz), (a - (TN_YF + 0.2)) / (0.015 + wa));
    col += vec3(0.30, 0.65, 1.0) * exp(-dot(ep, ep)) * 0.4 * 0.015 / (0.015 + wa);
  } else if (onCeil > 0.5) {
    // Raw concrete with soot; the lit patches around each lamp.
    float cn = mix(vnoise(vec2(P.x * 6.0, along * 0.8)), 0.5, clamp(wa * 12.0, 0.0, 1.0));
    col = vec3(0.2, 0.18, 0.17) * (0.7 + 0.4 * cn) * (vec3(0.008, 0.009, 0.014) + vec3(0.45, 0.3, 0.15) * light);
    // Ventilation ribs across the ceiling (blurred by speed).
    float rv = abs(fract(along / 1.2) - 0.5) * 1.2;
    col *= 1.0 - 0.4 * exp(-rv * rv / (0.004 + wz * wz)) * 0.06 / (0.06 + wz);
  } else {
    // Wet asphalt: dark, with lane markings and mirror streaks of lamps.
    float an = mix(vnoise(vec2(P.x * 9.0, along * 1.5)), 0.5, clamp(wa * 16.0, 0.0, 1.0));
    col = vec3(0.05, 0.048, 0.052) * (0.8 + 0.3 * an) * (vec3(0.03, 0.03, 0.04) + vec3(0.28, 0.18, 0.1) * light);
    float xm = P.x - 0.55;
    float dash = smoothstep(0.32 + wz, 0.32 - wz * 0.5, abs(fract(along / 1.2) - 0.5) * 1.2);
    dash = mix(dash, 0.55, clamp(wz / 1.2, 0.0, 1.0));
    col += vec3(0.9, 0.85, 0.75) * 0.25 * dash * exp(-xm * xm / (0.004 + wa * wa)) * 0.06 / (0.06 + wa) * (0.2 + light);
    float xe = P.x - (TN_XL + 0.18);
    col += vec3(1.0, 0.75, 0.3) * 0.05 * exp(-xe * xe / (0.002 + wa * wa)) * 0.05 / (0.05 + wa) * (0.2 + light);
  }
  // The lamps themselves (in front of whatever they hang on).
  vec2 la = lampRow(s, LA, run, mb, w, 1.0);
  vec2 lb = lampRow(s, LB, run, mb, w, 1.0) + lampRow(s, LC, run, mb, w, 1.0);
  col += sod * ((la.x + lb.x) * 1.6 + (la.y + lb.y) * (0.7 + 0.8 * fog));
  // Their mirror images in the wet road, stretched into streaks.
  if (onFloor > 0.5) {
    vec2 ra = lampRow(s, vec2(LA.x, 2.0 * TN_YF - LA.y), run, mb, w + 0.004, 3.0);
    vec2 rb = lampRow(s, vec2(LB.x, 2.0 * TN_YF - LB.y), run, mb, w + 0.004, 3.0);
    col += sod * ((ra.x + rb.x) * 0.35 + (ra.y + rb.y) * 0.2);
  }
  // Depth: the far end sinks into a warm, smoky dark.
  float haze = 1.0 - exp(-z * 0.045);
  col = mix(col, sod * 0.025, haze);
  // Traffic ahead: one car in our lane, one in the next, drifting.
  vec3 c1 = tailCar(s, 0.05, 9.0 + 2.0 * sin(uTime * 0.11));
  vec3 c2 = tailCar(s, 0.98, 15.0 + 4.0 * sin(uTime * 0.07 + 1.3));
  float hz1 = exp(-0.045 * (9.0 + 2.0 * sin(uTime * 0.11)));
  col = mix(col, vec3(0.006, 0.005, 0.006) + sod * 0.05 * c1.z, c1.y * hz1);
  col = mix(col, vec3(0.006, 0.005, 0.006) + sod * 0.04 * c2.z, c2.y * (1.0 - c1.y) * 0.8);
  vec3 red = vec3(1.0, 0.09, 0.05);
  col += red * (c1.x * 0.7 + c2.x * 0.5 * (1.0 - c1.y));
  return col;
}

// The view behind the glass: the city, or a tunnel where it covers.
vec3 outside(vec2 q, float sharp, float fog, float px) {
  float xs = q.x / max(uMisc.z, 1e-3);
  vec3 col = vec3(0.0);
  if (uAct.x > 1.5) {
    col = city(q, sharp, fog, px);
  } else {
    float cov = tunnelCover(xs);
    if (cov < 0.999) col = city(q, sharp, fog, px);
    if (cov > 0.001) col = mix(col, tunnelView(q, sharp, fog, px), cov);
    // The mouth's concrete edges, dark and out of focus.
    float ea = (xs - uAct.x) / 0.05;
    float eb = (xs - uAct.y) / 0.05;
    col *= 1.0 - 0.45 * (exp(-ea * ea) + exp(-eb * eb));
  }
  return col;
}

// Seconds since the wiper last passed point p (99: not recently).
// Callers check uAct.w < 7 first (no early returns: see surgeAt).
float wipeSince(vec2 p) {
  float w = uAct.w;
  vec2 piv = vec2(uMisc.z * 0.5, 1.12);
  vec2 v = p - piv;
  float r = length(v);
  float reach = length(piv) * 0.99;
  float ang = atan(v.x, -v.y);
  float u = clamp((ang + WIPE_A) / (2.0 * WIPE_A), 0.0, 1.0);
  float t1 = WIPE_T * acos(clamp(1.0 - 2.0 * u, -1.0, 1.0)) / PI;
  float t2 = 2.0 * WIPE_T - t1;
  float since = w < t2 ? w - t1 : w - t2;
  return (w < t1 || r > reach || r < reach * 0.22) ? 99.0 : since;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float px = 1.0 / max(uSize.y, 1.0);
  vec2 uv = frag * px;
  float rain = clamp(uRain.x, 0.0, 1.0);
  float t = uRain.y;
  float dropA = uDrive.z;

  // The wiper: how long since it passed here, and how far the rain has
  // come back since (0 just wiped .. 1 as before).
  float wiped = 99.0;
  if (uAct.w < 7.0) wiped = wipeSince(uv);
  float regrowT = mix(2.6, 1.5, dropA);
  float back = clamp((wiped - 0.12) / regrowT, 0.0, 1.0);

  // The drop under this pixel: mask, local position (-1..1 across the
  // drop), radius in uv.
  float dM = 0.0;
  vec2 dL = vec2(0.0);
  float dR = 0.0;
  float clear = 0.0;
  float tedge = 0.0;

  // Running drops with trails, two sizes.
  for (int L = 0; L < 2; L++) {
    float fl = float(L);
    float cols = mix(5.5, 10.0, fl);
    float ch = mix(1.25, 0.8, fl);
    float cx = floor(uv.x * cols);
    vec3 hc = h32(vec2(cx, 17.0 + fl * 9.0));
    float act = smoothstep(hc.x - 0.12, hc.x + 0.12, 0.1 + rain * mix(0.95, 0.8, fl));
    float x0 = (cx + 0.5 + (hc.y - 0.5) * 0.3) / cols;
    float wob = 0.17 / cols;
    // Everything this column's drop touches stays near its path.
    if (act <= 0.0 || abs(uv.x - x0) > wob * 0.9 + mix(0.03, 0.018, fl)) continue;
    float yy = uv.y / ch + hc.z;
    float cy = floor(yy);
    float top = (cy - hc.z) * ch;
    vec3 hh = h32(vec2(cx, cy) + fl * 5.3);
    float tt = fract(t * (0.16 + 0.12 * hh.x) * mix(1.0, 1.3, fl) + hh.y);
    float n = 2.0 + floor(hh.z * 3.0);
    // Stick-slip: a drop hangs, then lurches down.
    float prog = tt - 0.85 / (TAU * n) * sin(TAU * n * tt);
    float dy = top + mix(0.06, 0.94, prog) * ch;
    float dx = x0 + wob * (0.6 * sin(dy * 9.0 + hh.x * 6.0) + 0.3 * sin(dy * 23.0 + hh.y * 4.0));
    float life = smoothstep(0.0, 0.06, tt) * smoothstep(1.0, 0.86, tt) * act;
    float r = (0.014 + 0.010 * hh.z) * mix(1.0, 0.6, fl) * life;
    if (r > 0.0008) {
      vec2 dp = uv - vec2(dx, dy);
      // Fat at the bottom, drawn out at the top.
      dp.y *= dp.y < 0.0 ? 0.62 : 1.05;
      dp.x *= 1.0 + 0.15 * smoothstep(-r, r, dp.y);
      float dist = length(dp) / r;
      float m = smoothstep(1.0, 1.0 - 1.6 * px / r, dist) * smoothstep(0.55, 0.9, back);
      if (m > dM) {
        dM = m;
        dL = dp / r;
        dR = r;
      }
    }
    // The trail it wiped through the fog, and the beads it left behind.
    float behind = dy - uv.y;
    if (behind > 0.0 && uv.y > top) {
      float px0 = x0 + wob * (0.6 * sin(uv.y * 9.0 + hh.x * 6.0) + 0.3 * sin(uv.y * 23.0 + hh.y * 4.0));
      float rr = (0.014 + 0.010 * hh.z) * mix(1.0, 0.6, fl) * act;
      float fade = smoothstep(1.0, 0.8, tt) * smoothstep(0.0, 0.02, tt);
      float tw = rr * mix(0.7, 0.32, smoothstep(0.0, 0.5, behind));
      float ex = abs(uv.x - px0);
      float tr = smoothstep(tw + px, tw - px, ex) * exp(-behind * 1.3) * fade * smoothstep(top, top + 0.25 * ch, uv.y) * back;
      clear = max(clear, tr);
      tedge = max(tedge, smoothstep(tw - 2.0 * px, tw, ex) * smoothstep(tw + 2.0 * px, tw, ex) * exp(-behind * 3.0) * fade * back);
      float sp = rr * 2.2;
      float k = floor(uv.y / sp);
      float yc = (k + 0.5) * sp;
      vec3 hk = h32(vec2(k, cx * 3.1 + fl));
      if (yc < dy - rr * 1.6 && yc > top && hk.x < 0.75) {
        float xc = x0 + wob * (0.6 * sin(yc * 9.0 + hh.x * 6.0) + 0.3 * sin(yc * 23.0 + hh.y * 4.0)) + (hk.y - 0.5) * rr * 0.5;
        float r2 = rr * (0.25 + 0.3 * hk.z) * smoothstep(0.8, 0.05, behind) * fade * smoothstep(top, top + 0.2 * ch, yc);
        if (r2 > 0.0006) {
          vec2 dp = uv - vec2(xc, yc);
          float dist = length(dp) / r2;
          float m = smoothstep(1.0, 1.0 - 1.6 * px / r2, dist) * back;
          if (m > dM) {
            dM = m;
            dL = dp / r2;
            dR = r2;
          }
        }
      }
    }
  }

  // Beads sitting on the glass: three sizes, landing and drying slowly.
  for (int L = 0; L < 3; L++) {
    float fl = float(L);
    float gs = 20.0 + fl * 22.0 + fl * fl * 18.0;
    vec2 g = uv * gs + fl * 0.37;
    vec2 id = floor(g);
    vec2 f = fract(g) - 0.5;
    vec3 h = h32(id + fl * 19.0);
    float amt = mix(0.34, 0.36, fl / 2.0) + 0.3 * rain + 0.08 * dropA;
    float hon = h12(id * 1.37 + fl);
    if (hon > amt + 0.06) continue;
    float on = smoothstep(hon - 0.06, hon + 0.06, amt);
    // New drops land suddenly, then shrink away as they evaporate.
    float life = fract(t * 0.05 * (0.5 + h.z) + h.x * 7.0);
    float sz = h12(id * 2.9 + 3.0 + fl);
    float land = 1.0 + 0.3 * exp(-life * 120.0);
    float r = (0.07 + 0.24 * sz * sz) * land * step(0.002, life) * smoothstep(1.0, 0.55, life) * on;
    vec2 c = (h.xy - 0.5) * (0.84 - 2.0 * r);
    vec2 dp = f - c;
    dp.y *= 1.0 + 0.12 * (h.y - 0.5);
    float rr = max(r, 1e-3);
    float dist = length(dp) / rr;
    float m = smoothstep(1.0, 1.0 - 1.6 * px * gs / rr, dist) * step(0.02, r) * (1.0 - clear);
    // After a wipe the beads come back one by one (judged at their centre,
    // so none is cut in half), each landing with a little swell.
    if (uAct.w < 7.0 && m > 0.0) {
      float bw = wipeSince((id + 0.5 + c - fl * 0.37) / gs);
      float bb = clamp((bw - 0.12) / regrowT, 0.0, 1.0);
      m *= step(h.z * 0.92 + 0.04, bb);
    }
    if (m > dM) {
      dM = m;
      dL = dp / rr;
      dR = r / gs;
    }
  }

  // Look through the glass. A drop is a tiny fisheye: it shows the whole
  // street around it, upside down and sharp.
  float dl = length(dL);
  vec2 center = uv - dL * dR;
  float fov = min(0.16, dR * 9.0);
  vec2 through = center - dL * fov * (1.0 + 0.35 * dl * dl) + vec2(0.0, fov * 0.4);
  vec2 sp = mix(uv, through, smoothstep(0.0, 0.5, dM));
  // A downpour: water sheets down the glass and ripples the view.
  float pour = dropA * smoothstep(0.5, 0.95, rain) * back;
  float sheen = 0.0;
  if (pour > 0.01) {
    // Meandering rivulets running down (vertical, never bands).
    float sh = sin(uv.x * 140.0 + sin(uv.y * 9.0 - t * 2.2 + uv.x * 31.0) * 2.2 + sin(uv.y * 23.0 - t * 4.0) * 0.7);
    sp.x += pour * 0.0018 * sh * (1.0 - dM);
    sheen = pour * smoothstep(0.75, 1.0, sh) * (1.0 - dM) * (0.6 + 0.4 * sin(uv.y * 31.0 - t * 5.0));
  }
  // Fog on the glass: denser at the bottom and in drifting patches.
  float fogN = vnoise(uv * vec2(3.0, 2.2) + vec2(0.0, uTime * 0.008)) * 0.6 + vnoise(uv * 8.0 + 1.3) * 0.4;
  float fog = clamp(0.5 + 0.38 * smoothstep(0.35, 1.0, uv.y) + 0.4 * (fogN - 0.5), 0.0, 1.0);
  fog *= 1.0 - max(clear, dM);
  // A wipe clears the mist too; it creeps back over a few seconds.
  fog *= mix(0.2, 1.0, smoothstep(0.0, 6.0, wiped));
  // Big drops show the city sharp; tiny beads only nudge what's behind.
  float dBig = smoothstep(0.0015, 0.010, dR);
  float sharp = max(clear * 0.65, dM * dBig);
  vec3 col = outside(sp, sharp, fog, px);

  // Condensation veil: lifts and softens what's behind the fogged glass,
  // with a fine, mottled grain of micro-droplets.
  float grain = vnoise(uv * 150.0);
  float veil = fog * (0.7 + 0.6 * grain);
  col = col * (1.0 - 0.24 * veil) + (vec3(0.018, 0.018, 0.040) + col * 0.28) * veil;

  // Drop shading.
  if (dM > 0.0) {
    float dpx = px / max(dR, 1e-4);
    float z = sqrt(max(0.0, 1.0 - dl * dl));
    // The refracted view is a touch brighter (the lens gathers light) ...
    col *= 1.0 + 0.3 * dM;
    // ... and the drop picks up the street's glow so it never reads black.
    col += vec3(0.045, 0.026, 0.075) * dM * (0.4 + 0.6 * z);
    // A thin dark outline where the light bends away (heavier on top).
    float ring = smoothstep(0.78, 0.98, dl);
    col *= 1.0 - ring * (0.35 + 0.25 * smoothstep(0.2, -0.6, dL.y)) * dM;
    // Light focused into a bright crescent along the bottom inside edge.
    float caus = smoothstep(0.45, 0.82, dl) * smoothstep(1.0, 0.84, dl) * smoothstep(0.05, 0.75, dL.y);
    col += (col * 1.3 + vec3(0.07, 0.05, 0.11)) * caus * dM;
    // A crisp specular highlight up-left, a faint second one low-right.
    vec2 sd = (dL - vec2(-0.34, -0.42)) * vec2(1.0, 1.35);
    float spec = smoothstep(0.22 + dpx, 0.22 - dpx, length(sd)) * 0.75 + exp(-dot(sd, sd) * 30.0) * 0.25;
    vec2 sd2 = dL - vec2(0.3, 0.5);
    float spec2 = exp(-dot(sd2, sd2) * 40.0) * 0.12;
    float sparkle = 0.55 + 0.3 * uHits.z * uMisc.x;
    // In a tunnel each drop catches the sodium lamp as it sweeps past.
    float lampNear = 0.0;
    if (uAct.x < 1.2) {
      // Strongest near the lamp rows high on the near wall and ceiling.
      lampNear = tunnelCover(uv.x / max(uMisc.z, 1e-3)) * 0.75 * smoothstep(0.75, 0.15, uv.y);
    }
    vec3 specC = mix(vec3(0.95, 0.93, 1.0), vec3(1.0, 0.62, 0.25) * 1.6, lampNear);
    col += specC * (spec + spec2) * sparkle * dM * (0.5 + 0.5 * z);
  }
  // Wiped trails: clearer glass, a faint glint along their edges.
  col *= 1.0 - 0.1 * clear;
  col += (vec3(0.03, 0.03, 0.06) + col * 0.6) * tedge * 0.45;
  // The sheet of water catching the light.
  col += (col * 0.6 + vec3(0.012, 0.014, 0.026)) * sheen * 0.35;
  // Fine arcs of water the blade left behind, drying off.
  if (wiped < 1.6) {
    float wr = length(uv - vec2(uMisc.z * 0.5, 1.12));
    // Only some arcs carry water, so it reads as streaks, not lines.
    float arc = wr * 240.0;
    float res = smoothstep(0.7, 0.95, h12(vec2(floor(arc), 3.0))) * smoothstep(0.5, 0.0, abs(fract(arc) - 0.5) - 0.1);
    res *= exp(-wiped * 2.0) * smoothstep(0.0, 0.08, wiped);
    col += (col * 0.5 + vec3(0.01, 0.012, 0.022)) * res * 0.22;
  }

  // Vignette (gentle; the app adds its own reading scrim on top).
  vec2 vc = frag / uSize - 0.5;
  col *= 1.0 - 0.38 * dot(vc, vc);

  // Soft filmic shoulder, then dither against banding.
  col = 1.0 - exp(-col * 1.15);
  col += (h12(frag + fract(uTime) * 61.0) - 0.5) / 255.0 * 1.5;

  // Keep every standard uniform live (unused ones must not be dropped).
  col += 1e-6 * (uHits.x + uHits.y + uHits.w + uLevels.x + uLevels.y + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.y + uMisc.w
      + uAct2.y + uAct2.z + uAct2.w);
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
