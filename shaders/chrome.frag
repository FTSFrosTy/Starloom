#version 460 core
#include <flutter/runtime_effect.glsl>

// Liquid Chrome: a pool of mirror-finish liquid metal in a dark studio.
// A ferrofluid crown of spikes rises out of it with the 808, kicks send
// rings across it, snares a quick shimmer, hats a sprinkle of glints.
//
// Built to run at full window resolution:
// * The pool is found by bracketing between two planes (its wave bound)
//   and a few secant steps, not a long march; normals are analytic.
// * The crown is traced cell by cell through its hex grid: each spike is
//   tested exactly where the ray passes closest to it, so tips and
//   silhouettes are never missed, and rays above every tip skip the cell.
// * Waves finer than a pixel fade out and turn into blur of the studio
//   reflection instead, so the far pool and the light bars never shimmer.
// * Spike silhouettes get a cheap one-sided antialias from the closest
//   near miss.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo;
uniform vec4 uBandsHi;
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uRingFront; // radius of the last 4 kicks' ring fronts
uniform vec4 uRingAmp;   // their height now (already faded in and out)
uniform vec4 uFx;        // spikes (eased 808), wild (eased lift), snare age, sparkle
uniform vec4 uFx2;       // light hue drift, crown turn, snare strength, calm undulation
uniform vec4 uCam;       // camera orbit angle, distance, height, look-at height
uniform vec4 uFx3;       // erupt (the drop's sculpture), shatter, sculpture spin, rig brightness
uniform vec4 uRig;       // rig sweep phase, rig kick, 808, the pool's clock
uniform vec4 uDrop0;     // floating droplets: centre xyz, radius (0 = none)
uniform vec4 uDrop1;
uniform vec4 uDrop2;
uniform vec4 uDrop3;
uniform vec4 uDrop4;
uniform vec4 uBeamA;     // the rig's 4 beams: azimuth at the horizon
uniform vec4 uBeamL;     // and how far each leans per unit of elevation
uniform vec4 uCyan;      // the studio's two colours this frame (they drift and
uniform vec4 uViolet;    // swing on drops; worked out once a frame), w: horizon sway

out vec4 fragColor;

const float CELL = 0.25;     // spike spacing (world)
const float FOOT = 0.5;      // spike foot radius, in cells: the hex's inner circle
const float SINK = 0.015;    // spikes stand on a plane a touch under the liquid

float pow2(float x) { return x * x; }
vec4 pow2v(vec4 x) { return x * x; }

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

// Nearest hex-cell centre (in cell units) and the distance to it.
vec3 hexCell(vec2 p) {
  vec2 s = vec2(1.0, 1.7320508);
  vec2 a = (floor(p / s) + 0.5) * s;
  vec2 b = (floor((p - vec2(0.5, 0.8660254)) / s) + 0.5) * s + vec2(0.5, 0.8660254);
  vec2 da = p - a;
  vec2 db = p - b;
  float la = dot(da, da);
  float lb = dot(db, db);
  return la < lb ? vec3(a, sqrt(la)) : vec3(b, sqrt(lb));
}

// The band a spike listens to, from its ring (0 centre = deep bass).
float bandAt(float k) {
  vec4 lo = max(vec4(0.0), 1.0 - abs(k - vec4(0.0, 1.0, 2.0, 3.0)));
  vec4 hi = max(vec4(0.0), 1.0 - abs(k - vec4(4.0, 5.0, 6.0, 7.0)));
  return dot(uBandsLo, lo) + dot(uBandsHi, hi);
}

float crownRadius() { return 0.62 + 0.5 * uFx.x + 0.12 * uFx.y; }

// A gaussian line of width 1/k, widened by blur b with its energy kept.
float gline(float x, float k, float b) {
  float s = inversesqrt(1.0 + pow2(k * b));
  return exp(-pow2(x * k * s)) * s;
}

// The pool's height without the spikes (the crown's soft mound plus the
// swell, the kick rings and the snare shimmer) and its gradient g.
// lo, hi: how much of each wave survives at this pixel size (1 = all,
// 0 = finer than a pixel).
float pool(vec2 p, float far, vec4 lo, vec4 hi, out vec2 g) {
  float T = uRig.w;
  float calm = uFx2.w;
  float wild = uFx.y;
  float fade = 0.3 + 0.7 * far;
  // The mound under the crown.
  float R = crownRadius();
  float iR2 = 1.0 / (R * R);
  float h = (0.05 + 0.3 * uFx.x) * exp(-dot(p, p) * iR2);
  g = -2.0 * iR2 * h * p;
  // A slow, glassy swell (also there when paused).
  float m1 = p.x * 0.7 + T * 0.3;
  float ph = dot(p, vec2(0.715, 1.079)) + T * 0.9 + 0.6 * sin(m1);
  float a = 0.030 * calm * fade * lo.x;
  h += a * sin(ph);
  g += a * cos(ph) * vec2(0.715 + 0.42 * cos(m1), 1.079);
  float m2 = p.y * 0.9 - T * 0.2;
  ph = dot(p, vec2(-1.634, 0.95)) - T * 1.1 + 0.8 * sin(m2);
  a = 0.020 * calm * fade * lo.y;
  h += a * sin(ph);
  g += a * cos(ph) * vec2(-1.634, 0.95 + 0.72 * cos(m2));
  ph = dot(p, vec2(2.813, -0.696)) + T * 1.4;
  a = 0.010 * calm * fade * lo.z;
  h += a * sin(ph);
  g += a * cos(ph) * vec2(2.813, -0.696);
  ph = dot(p, vec2(0.74, -3.626)) + T * 1.7;
  a = 0.012 * (calm + wild) * far * lo.w;
  h += a * sin(ph);
  g += a * cos(ph) * vec2(0.74, -3.626);
  if (wild > 0.001) {
    ph = dot(p, vec2(5.795, 1.83)) - T * 2.3;
    a = 0.010 * wild * far * hi.x;
    h += a * sin(ph);
    g += a * cos(ph) * vec2(5.795, 1.83);
  }
  // The mirror shattering: a burst of crossing chop.
  float shat = uFx3.y;
  if (shat > 0.001) {
    a = 0.010 * shat * far * hi.w;
    ph = dot(p, vec2(4.3, -5.1)) + T * 5.0;
    h += a * sin(ph);
    g += a * cos(ph) * vec2(4.3, -5.1);
    ph = dot(p, vec2(-6.2, 2.4)) - T * 4.0;
    h += a * sin(ph);
    g += a * cos(ph) * vec2(-6.2, 2.4);
  }
  // Kick rings from the centre.
  if (dot(uRingAmp, vec4(1.0)) > 1e-5) {
    float r = length(p);
    float fr = 7.0 + 4.0 * uBandsLo.y;
    vec4 rr = r - uRingFront;
    vec4 env = exp(-rr * rr * 6.0);
    vec4 sn = sin(rr * fr);
    vec4 cs = cos(rr * fr);
    float damp = hi.y / (1.0 + 0.35 * r);
    float hr = dot(uRingAmp, sn * env) * damp;
    float dr = dot(uRingAmp, (cs * fr - 12.0 * rr * sn) * env) * damp - hr * 0.35 / (1.0 + 0.35 * r);
    h += hr;
    g += dr * p / max(r, 1e-4);
  }
  // Snare: a fast shimmer sweeping across.
  float sa = uFx.z;
  if (sa < 1.2) {
    float d = dot(p, vec2(0.8, 0.6)) - (-4.0 + sa * 11.0);
    float e = 0.007 * uFx2.z * exp(-sa * 3.0) * exp(-d * d * 1.5) * far * hi.z;
    float sp = p.x * 11.0 + p.y * 8.0 - sa * 24.0;
    float hs = e * sin(sp);
    h += hs;
    g += e * cos(sp) * vec2(11.0, 8.0) - hs * 3.0 * d * vec2(0.8, 0.6);
  }
  return h;
}

// pool() without the gradient, for the search (keep the two in step).
float poolH(vec2 p, float far, vec4 lo, vec4 hi) {
  float T = uRig.w;
  float calm = uFx2.w;
  float wild = uFx.y;
  float fade = 0.3 + 0.7 * far;
  float R = crownRadius();
  float h = (0.05 + 0.3 * uFx.x) * exp(-dot(p, p) / (R * R));
  h += 0.030 * calm * fade * lo.x * sin(dot(p, vec2(0.715, 1.079)) + T * 0.9 + 0.6 * sin(p.x * 0.7 + T * 0.3));
  h += 0.020 * calm * fade * lo.y * sin(dot(p, vec2(-1.634, 0.95)) - T * 1.1 + 0.8 * sin(p.y * 0.9 - T * 0.2));
  h += 0.010 * calm * fade * lo.z * sin(dot(p, vec2(2.813, -0.696)) + T * 1.4);
  h += 0.012 * (calm + wild) * far * lo.w * sin(dot(p, vec2(0.74, -3.626)) + T * 1.7);
  if (wild > 0.001) {
    h += 0.010 * wild * far * hi.x * sin(dot(p, vec2(5.795, 1.83)) - T * 2.3);
  }
  if (uFx3.y > 0.001) {
    float a = 0.010 * uFx3.y * far * hi.w;
    h += a * (sin(dot(p, vec2(4.3, -5.1)) + T * 5.0) + sin(dot(p, vec2(-6.2, 2.4)) - T * 4.0));
  }
  if (dot(uRingAmp, vec4(1.0)) > 1e-5) {
    float r = length(p);
    vec4 rr = r - uRingFront;
    h += dot(uRingAmp, sin(rr * (7.0 + 4.0 * uBandsLo.y)) * exp(-rr * rr * 6.0)) * hi.y / (1.0 + 0.35 * r);
  }
  float sa = uFx.z;
  if (sa < 1.2) {
    float d = dot(p, vec2(0.8, 0.6)) - (-4.0 + sa * 11.0);
    h += 0.007 * uFx2.z * exp(-sa * 3.0) * exp(-d * d * 1.5) * far * hi.z * sin(p.x * 11.0 + p.y * 8.0 - sa * 24.0);
  }
  return h;
}

// A spike: its shape (0 at the foot … 1 at the tip) at r cells out, and
// that shape's slope per cell.
float spikeShape(float rr2, float sharp, float tipr, out float slope) {
  float rho = sqrt(rr2 + tipr);
  float u = max(0.0, 1.0 - rho / FOOT);
  float pu = pow(u, sharp - 1.0);
  slope = sharp / FOOT * pu * sqrt(rr2) / rho;
  return pu * u;
}

// A spike's height above its cell's tangent plane at dv (world, from the
// cell centre), and how fast that falls outwards (per world unit). The
// paraboloid D keeps the plane, where the spike has faded, under the real
// liquid however the waves curve (D comes from their curvature), so the
// spike always rises out of the pool and never leaves a flat shard.
float spikeRel(vec2 dv, float A, float D, float sharp, float tipr, out float fall) {
  float rr2 = dot(dv, dv) / (CELL * CELL);
  float sl;
  float sh = spikeShape(rr2, sharp, tipr, sl);
  fall = (A * sl + 2.0 * D * sqrt(rr2) / (FOOT * FOOT)) / CELL;
  return A * sh - D * rr2 / (FOOT * FOOT);
}

// The electric palette, round and round: cyan, blue, violet, magenta.
vec3 hue(float t) {
  float a = 6.28318 * t;
  vec3 cyan = vec3(0.25, 0.85, 1.0);
  vec3 blue = vec3(0.30, 0.42, 1.0);
  vec3 violet = vec3(0.62, 0.36, 1.0);
  vec3 magenta = vec3(1.0, 0.36, 0.86);
  vec3 c = mix(cyan, blue, 0.5 + 0.5 * sin(a));
  c = mix(c, violet, 0.5 + 0.5 * sin(a + 2.1));
  return mix(c, magenta, 0.35 * (0.5 + 0.5 * sin(a + 4.2)));
}

// A dark studio: a thin light line on the horizon, tall strip lights
// standing round the pool, a softbox overhead, all on black so the chrome
// gets crisp highlights. The colours drift and swing on drops. b blurs
// every light by that angle (rough or sub-pixel ripples). direct: 1 when
// the room is seen straight on (the drop's low camera), where the broad
// lights made for reflections stay dim and the rig's beams take over.
vec3 studio(vec3 r, float b, float direct) {
  float lift = uFx.y;
  vec3 cyan = uCyan.rgb;
  vec3 violet = uViolet.rgb;
  vec3 silver = vec3(0.88, 0.92, 1.0);
  float el = r.y;
  float az = atan(r.x, r.z);
  vec3 c = mix(vec3(0.004, 0.005, 0.008), vec3(0.012, 0.014, 0.022), smoothstep(-0.4, 0.5, el));
  // A faint wash from above so the near pool still shows its ripples.
  c += vec3(0.08, 0.09, 0.13) * smoothstep(0.2, 0.95, el);
  // The horizon: a thin bright line with a soft coloured glow.
  vec3 line = mix(cyan, violet, smoothstep(0.15, 1.1, abs(az + uCyan.w)));
  float ad = max(0.0, abs(az) - 0.7);
  float ahead = exp(-ad * ad * 3.0);
  float kl = 70.0 / (1.0 + 70.0 * b);
  c += mix(line, silver, 0.45) * exp(-abs(el - 0.012) * kl) * (kl / 70.0) * 1.6 * ahead;
  c += mix(line, silver, 0.3) * exp(-abs(el) * 13.0) * (0.11 + 0.12 * lift) * (0.4 + 0.6 * ahead);
  // Long horizontal light bars ahead: in the rippling pool they become
  // the flowing chrome lines.
  vec3 bars = silver * gline(el - 0.085, 60.0, b) * 1.1
      + mix(silver, cyan, 0.65) * gline(el - 0.19, 40.0, b) * 0.95
      + silver * gline(el - 0.34, 30.0, b) * 0.55
      + mix(silver, violet, 0.7) * gline(el - 0.56, 22.0, b) * 0.2;
  float dim = 1.0 - 0.88 * direct;
  c += bars * exp(-ad * ad * 1.5) * (0.85 + 0.3 * lift) * dim;
  // Strip lights standing round the pool (blur in azimuth grows near the pole).
  float vert = smoothstep(-0.1, 0.06, el) * (1.0 - smoothstep(0.4, 0.7, el));
  float ba = b * inversesqrt(max(1.0 - el * el, 0.1));
  vec3 strips = violet * gline(az - 0.95, 7.746, ba) * 2.2
      + cyan * gline(az + 0.9, 7.746, ba) * 2.2
      + cyan * gline(az - 2.0, 4.243, ba) * 2.4
      + violet * gline(az + 2.05, 4.243, ba) * 2.4
      + silver * gline(abs(az) - 3.14159, 2.646, ba) * 2.2;
  c += strips * vert * dim;
  // A thin ring light high overhead: crisp rims on the domes and spike
  // shoulders, a faint wandering line in the near pool.
  c += mix(silver, cyan, 0.25) * gline(el - 0.8, 26.0, b) * 0.4;
  // Overhead softbox.
  if (el > 0.4) {
    vec2 cp = r.xz / el;
    vec2 d = abs(cp - vec2(0.0, -0.45)) - vec2(0.8, 0.28);
    float w = 0.15 + 2.0 * b / el;
    float box = 1.0 - smoothstep(-w, w, max(d.x, d.y));
    c += silver * box * 1.7;
  }
  // The concert rig: four beams fanning up from behind the horizon,
  // sweeping and leaning in time, in the act's colours. In the pool they
  // become bright streaks sliding across the chrome.
  float rig = uFx3.w;
  if (rig > 0.01 && el > -0.03) {
    float rise = smoothstep(-0.03, 0.04, el) * exp(-el * (1.6 + 1.4 * direct));
    float kick = 1.0 + 0.7 * uRig.y;
    vec4 x = az - uBeamA - uBeamL * el;
    // A crisp core (blurred like every light) in a soft haze.
    float s = inversesqrt(1.0 + pow2(26.0 * ba));
    vec4 core = exp(-pow2v(x * 26.0 * s)) * s * 1.3 + (0.06 + 0.1 * direct) / (1.0 + pow2v(x * 6.0));
    vec3 beams = (mix(cyan, silver, 0.25) * core.x + mix(violet, silver, 0.25) * core.y
        + mix(violet, cyan, 0.3) * core.z + mix(cyan, violet, 0.5) * core.w);
    c += beams * rig * rise * kick;
  }
  return c;
}

// The colour of the chrome at pos (normal n, seen along rd from t away,
// its reflection blurred by blur).
vec3 shade(vec3 pos, vec3 n, vec3 rd, float t, float blur, float fw) {
  float spike = uFx.x;
  float R = crownRadius();
  vec3 v = -rd;
  vec3 r = reflect(rd, n);
  // Reflections from just under the horizon would look into the pool
  // itself: keep them on the horizon line.
  r.y = max(r.y, -0.02);
  float ndv = clamp(dot(n, v), 0.0, 1.0);
  vec3 env = studio(r, blur, 0.85 * clamp((1.0 - uFx2.w) * 1.08, 0.0, 1.0));
  // Polished chrome: bright everywhere, a touch brighter at grazing angles.
  float fres = 0.62 + 0.38 * pow(1.0 - ndv, 4.0);
  vec3 col = env * vec3(0.86, 0.9, 0.98) * fres;
  // Valleys between spikes catch less of the studio.
  float r2 = dot(pos.xz, pos.xz);
  float mound = (0.05 + 0.3 * spike) * exp(-r2 / (R * R));
  float rise = clamp((pos.y - mound) / max(0.05, 0.6 * spike), 0.0, 1.0);
  float inCrown = exp(-r2 / pow2(R * 1.4)) * smoothstep(0.02, 0.2, spike);
  // (Low round domes stay bright: only a tall crown shades its valleys.)
  float valley = inCrown * smoothstep(0.15, 0.5, spike);
  col *= mix(1.0, 0.45 + 0.75 * rise, valley);
  // Thin-film iridescence in the highlights.
  float lum = dot(env, vec3(0.3, 0.5, 0.2));
  vec3 film = hue(ndv * 1.3 + 0.25 * pos.y + uFx2.x);
  col += film * smoothstep(0.1, 1.2, lum) * (0.3 + 0.3 * uFx.y) * (0.5 + 0.7 * inCrown);
  col = mix(col, col * film * 1.7, (0.12 + 0.2 * inCrown) * (1.0 - ndv));
  // Snare: a sheen of light racing across the surface.
  if (uFx.z < 1.2) {
    float sx = dot(pos.xz, vec2(0.8, 0.6)) - (-4.0 + uFx.z * 11.0);
    float sheen = uFx2.z * exp(-uFx.z * 3.5) * exp(-sx * sx * 0.9);
    col += (col * 1.4 + film * 0.12) * sheen;
  }
  // Hat glints sprinkled on the bright parts of the surface (gone where
  // they would be smaller than a few pixels, so they never fizz).
  float gVis = uFx.w * (1.0 - smoothstep(0.004, 0.011, fw));
  if (gVis > 0.002) {
    vec2 gp = pos.xz * 16.0;
    vec2 gi = floor(gp);
    float g = hash21(gi + floor(uTime * 9.0) * 0.37);
    vec2 gf = fract(gp) - 0.5;
    float star = max(0.0, 1.0 - length(gf) * 3.0);
    star = star * star + 0.5 * max(0.0, 1.0 - abs(gf.x) * 14.0) * max(0.0, 1.0 - abs(gf.y) * 2.2) + 0.5 * max(0.0, 1.0 - abs(gf.y) * 14.0) * max(0.0, 1.0 - abs(gf.x) * 2.2);
    col += vec3(0.9, 0.97, 1.0) * star * step(0.93, g) * gVis * smoothstep(0.25, 1.0, lum) * 1.6;
  }
  // Distance haze into the horizon.
  float fog = 1.0 - exp(-max(0.0, t - 6.0) * 0.045);
  if (fog > 0.001) {
    col = mix(col, studio(normalize(vec3(rd.x, 0.02, rd.z)), blur, 0.0) * 0.7, fog);
  }
  return col;
}

// ---- the drop: a twisting ferrofluid spire and floating droplets -------

const float SR = 0.42;   // the spire's foot radius

// Its height, and its foot (under the liquid): it rises out of the pool
// as it grows and sinks back into it as the drop fades.
// As the drop fades it melts: lower, wider, rounder, the flutes smoothing
// out, until it is a bead of chrome settling back into the crown.
float spireMelt() { return 1.0 - smoothstep(0.5, 0.9, uFx3.x); }
// Breathes with the 808 (uFx.x): tall on a hit, sinking between them.
float spireH() { return (0.5 + 0.7 * uFx.x) * (0.55 + 0.45 * uFx3.x) * (0.93 + 0.07 * uRig.z) * (1.0 - 0.45 * spireMelt()); }
float spireY(float H) { return -0.12 - (1.0 - uFx3.x) * 0.62 * H; }

// The spire's twisting ridges at p (1 on a ridge, 0 in a groove).
float spireRidge(vec3 p) {
  float ax = abs(p.x) < 1e-6 ? 1e-6 : p.x;
  return 0.5 + 0.5 * cos(3.0 * atan(p.z, ax) + 4.5 * p.y - 2.0 * uFx3.z);
}

// A (conservative) distance to the spire: a cone with a gentle belly and
// three flutes twisting tightly up it to a needle tip, like a drill.
float spire(vec3 p, float H) {
  float m = spireMelt();
  float y = p.y - spireY(H);
  float yn = clamp(y / H, 0.0, 1.0);
  float r0 = SR * pow(1.0 - yn, 1.5) * (1.0 + 0.05 * uHits.x);
  float rg = spireRidge(p);
  float rho = length(p.xz);
  float dc = y > H ? length(vec2(rho, y - H)) : (rho - r0 * (0.78 + 0.26 * mix(rg * rg, 0.6, m))) * 0.5;
  if (m < 0.001) return dc;
  // The melted bead: a squat ellipsoid on the same foot.
  vec3 er = vec3(SR * 1.25, H, SR * 1.25);
  vec3 q = vec3(p.x, y, p.z) / er;
  float de = (length(q) - 1.0) * SR * 1.25 * 0.8;
  return mix(dc, de, m);
}

vec3 spireN(vec3 p, float H, float e) {
  vec2 k = vec2(1.0, -1.0);
  vec3 v = k.xyy * spire(p + k.xyy * e, H) + k.yyx * spire(p + k.yyx * e, H)
      + k.yxy * spire(p + k.yxy * e, H) + k.xxx * spire(p + k.xxx * e, H);
  return v * inversesqrt(max(dot(v, v), 1e-12));
}

// Sphere-traces the spire inside its bounding cylinder. Returns the hit t
// (or -1) and, in miss, the closest near miss (t, gap in pixels).
float traceSpire(vec3 ro, vec3 rd, float H, float tMax, float pa, int n, out vec2 miss) {
  miss = vec2(0.0, 1e3);
  float rb = (1.2 + 0.1 * spireMelt()) * SR;
  vec2 o = ro.xz;
  vec2 d = rd.xz;
  float a = dot(d, d);
  if (a < 1e-8) return -1.0;
  float b = dot(o, d);
  float disc = b * b - a * (dot(o, o) - rb * rb);
  if (disc <= 0.0) return -1.0;
  float sq = sqrt(disc);
  float t0 = (-b - sq) / a;
  float t1 = (-b + sq) / a;
  float y0 = max(spireY(H), -0.2);
  float yTop = spireY(H) + H + 0.01;
  if (yTop < -0.05) return -1.0;
  if (abs(rd.y) > 1e-6) {
    float ya = (y0 - ro.y) / rd.y;
    float yb = (yTop - ro.y) / rd.y;
    t0 = max(t0, min(ya, yb));
    t1 = min(t1, max(ya, yb));
  }
  t0 = max(t0, 0.0);
  t1 = min(t1, tMax);
  if (t0 >= t1) return -1.0;
  float t = t0;
  for (int i = 0; i < 48; i++) {
    if (i >= n || t > t1) break;
    float dd = spire(ro + rd * t, H);
    float gap = dd / max(t * pa, 1e-5);
    if (gap < miss.y) miss = vec2(t, gap);
    if (gap < 0.2) return t;
    t += dd;
  }
  return -1.0;
}

// Chrome that hangs in the air: below the horizon it sees the pool, which
// is itself a mirror of the studio.
vec3 shadeObj(vec3 pos, vec3 n, vec3 rd, float blur) {
  vec3 r = reflect(rd, n);
  float under = smoothstep(0.0, 0.08, -r.y);
  vec3 env = studio(vec3(r.x, abs(r.y), r.z), blur + 0.03 * under, 0.0) * mix(1.0, 0.45, under);
  float ndv = clamp(-dot(n, rd), 0.0, 1.0);
  float fres = 0.62 + 0.38 * pow(1.0 - ndv, 4.0);
  vec3 col = env * vec3(0.86, 0.9, 0.98) * fres;
  float lum = dot(env, vec3(0.3, 0.5, 0.2));
  vec3 film = hue(ndv * 1.3 + 0.25 * pos.y + uFx2.x);
  col += film * smoothstep(0.1, 1.2, lum) * (0.35 + 0.3 * uFx.y);
  return mix(col, col * film * 1.7, 0.3 * (1.0 - ndv));
}

vec3 shadeSpire(vec3 pos, vec3 rd, float H, float t, float pa) {
  vec3 n = spireN(pos, H, 0.0015 + t * pa);
  vec3 col = shadeObj(pos, n, rd, 0.5 * pa + 0.01);
  // The grooves between the ridges catch less of the studio.
  return col * mix(0.78 + 0.22 * spireRidge(pos), 1.0, spireMelt());
}

// A droplet's wobbling, slightly oblate radii: liquid, not a bearing.
// It squashes and stretches on its own clock, a little more with the 808.
vec3 dropRad(vec4 s, float k) {
  float w = (0.07 + 0.06 * uHits.w * uMisc.x) * sin(uTime * (6.1 + 0.9 * k) + k * 2.3);
  float w2 = 0.04 * sin(uTime * (4.3 + 0.7 * k) + k * 1.1);
  return s.w * vec3(1.06 + 0.5 * w + w2, 0.9 - w, 1.06 + 0.5 * w - w2);
}

// One droplet against a ray: keeps the nearest, with how much of this
// pixel it covers (a soft, exact edge) and the t of that.
void drop(vec4 s, float k, vec3 ro, vec3 rd, float pa, inout vec4 best, inout vec3 bt, inout vec3 brad) {
  if (s.w < 0.003) return;
  vec3 rad = dropRad(s, k);
  vec3 oc = (ro - s.xyz) / rad;
  vec3 dq = rd / rad;
  float a = dot(dq, dq);
  float b = dot(oc, dq);
  float tc = -b / a;
  if (tc < 0.05) return;
  float c2 = dot(oc, oc) - b * b / a;
  float gap = (sqrt(max(c2, 0.0)) - 1.0) * s.w / (tc * pa);
  float cov = clamp(0.5 - gap, 0.0, 1.0);
  if (cov <= 0.0 || tc >= bt.x) return;
  float h = (1.0 - c2) / a;
  bt = vec3(h > 0.0 ? tc - sqrt(h) : tc, cov, k);
  best = s;
  brad = rad;
}

// Liquid chrome hanging in the air: the studio, the rig's two colours
// wrapped round it, a bright coloured rim, and the pool's glow underneath.
vec3 shadeDrop(vec3 pos, vec3 n, vec3 rd, float blur, float k) {
  // The skin is never quite still: a slow, soft ripple over the normal.
  vec3 wq = pos * 38.0 + vec3(uTime * 1.7, k * 3.1, -uTime * 1.3);
  n = normalize(n + 0.06 * vec3(sin(wq.y + wq.z), sin(wq.z * 1.3 - wq.x), sin(wq.x * 0.9 + wq.y)));
  vec3 r = reflect(rd, n);
  float ndv = clamp(-dot(n, rd), 0.0, 1.0);
  // Its lower half mirrors the bright, rippling pool (softly), not a void.
  float under = smoothstep(0.0, 0.1, -r.y);
  vec3 env = studio(vec3(r.x, abs(r.y), r.z), blur + 0.035 + 0.06 * under + 0.06 * smoothstep(0.0, -0.8, r.z), 0.0) * mix(1.0, 0.7, under);
  float fres = 0.66 + 0.34 * pow(1.0 - ndv, 4.0);
  vec3 col = env * vec3(0.88, 0.92, 0.98) * fres;
  float lum = dot(env, vec3(0.3, 0.5, 0.2));
  vec3 film = hue(ndv * 1.1 + 0.3 * pos.y + uFx2.x);
  col += film * smoothstep(0.1, 1.2, lum) * 0.22;
  vec3 rig = mix(uCyan.rgb, uViolet.rgb, 0.5 + 0.5 * sin(atan(r.x, r.z) * 1.5 + uFx2.x * 6.0));
  // The coloured room, wrapped softly round the bead.
  vec3 silver = vec3(0.85, 0.9, 1.0);
  col += mix(rig, silver, 0.35) * (0.3 + 0.15 * uFx3.w) * smoothstep(-0.05, 0.75, r.y);
  // Underneath it sees the lit pool, not black.
  col += mix(uViolet.rgb, uCyan.rgb, 0.4) * 0.16 * smoothstep(0.05, -0.6, r.y);
  // A thin, bright rim where the liquid turns away.
  col += rig * pow(1.0 - ndv, 3.0) * 0.35;
  return col;
}

// The droplets along a ray: returns the colour, with coverage in w.
vec4 drops(vec3 ro, vec3 rd, float pa, float tMax, float blur) {
  vec4 best = vec4(0.0);
  vec3 bt = vec3(tMax, 0.0, 0.0);
  vec3 brad = vec3(1.0);
  drop(uDrop0, 0.0, ro, rd, pa, best, bt, brad);
  drop(uDrop1, 1.0, ro, rd, pa, best, bt, brad);
  drop(uDrop2, 2.0, ro, rd, pa, best, bt, brad);
  drop(uDrop3, 3.0, ro, rd, pa, best, bt, brad);
  drop(uDrop4, 4.0, ro, rd, pa, best, bt, brad);
  if (bt.y <= 0.0) return vec4(0.0);
  vec3 pos = ro + rd * bt.x;
  vec3 n = (pos - best.xyz) / (brad * brad);
  n *= inversesqrt(max(dot(n, n), 1e-10));
  return vec4(shadeDrop(pos, n, rd, blur, bt.z), bt.y);
}

// The droplets' soft glow on the pool right under them (their contact
// reflection): wide and faint when high, tight and brighter when low.
vec3 dropGlow1(vec4 s, vec2 p) {
  if (s.w < 0.003) return vec3(0.0);
  float hgt = max(s.y, 0.0);
  float sig = s.w * (1.2 + 1.6 * hgt);
  vec2 d = p - s.xz;
  return mix(uCyan.rgb, uViolet.rgb, 0.5) * exp(-dot(d, d) / (sig * sig)) / (1.0 + 3.0 * hgt);
}

vec3 dropGlow(vec2 p) {
  return dropGlow1(uDrop0, p) + dropGlow1(uDrop1, p) + dropGlow1(uDrop2, p) + dropGlow1(uDrop3, p) + dropGlow1(uDrop4, p);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float aspect = uSize.x / max(uSize.y, 1.0);
  float portrait = 1.0 - smoothstep(0.7, 1.3, aspect);
  // Screen to camera: the crown sits in the upper third on a phone.
  float scale = mix(uSize.y, uSize.x * 1.0, portrait);
  vec2 centre = vec2(0.5 * uSize.x, uSize.y * mix(0.47, 0.33, portrait));
  vec2 uv = (frag - centre) / scale;
  uv.y = -uv.y;

  float play = uMisc.x;
  // The camera: swoops lower and swings round the pool on a drop.
  vec3 ro = vec3(sin(uCam.x) * uCam.y, uCam.z, -cos(uCam.x) * uCam.y);
  vec3 ta = vec3(0.0, uCam.w, 0.0);
  vec3 fw = normalize(ta - ro);
  vec3 rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
  vec3 up = cross(fw, rt);
  float focal = mix(1.75, 2.15, portrait);
  vec3 rd = normalize(uv.x * rt + uv.y * up + focal * fw);
  // One pixel's angle.
  float pa = 1.0 / max(scale * focal, 1.0);

  float spike = uFx.x;
  float wild = uFx.y;
  float R = crownRadius();
  float moundA = 0.05 + 0.3 * spike;
  // Low fields raise soft round domes, strong ones needles.
  float sharp = mix(1.15, 2.6, clamp(spike + 0.3 * wild, 0.0, 1.0));
  float tipr = mix(0.03, 0.0012, smoothstep(0.1, 0.55, spike));
  // Scale so every tip still reaches its full height, round or sharp.
  float tipN = 1.0 / max(pow(1.0 - sqrt(tipr) / FOOT, sharp), 0.1);
  float fr = 7.0 + 4.0 * uBandsLo.y;
  vec3 col;
  float tScene = 1e9;

  // The drop's spire first: where it stands clear of the pool, nothing
  // behind it needs tracing.
  float H = spireH();
  float tS = -1.0;
  vec2 sMiss = vec2(0.0, 1e3);
  if (uFx3.x > 0.01) tS = traceSpire(ro, rd, H, 60.0, pa, 48, sMiss);
  bool clear = tS > 0.0 && ro.y + rd.y * tS > moundA + 0.14;

  if (clear) {
    col = shadeSpire(ro + rd * tS, rd, H, tS, pa);
    tScene = tS;
  } else if (rd.y < -0.0005) {
    float down = -rd.y;
    vec2 o = ro.xz;
    vec2 dxz = rd.xz;
    float dd = max(dot(dxz, dxz), 1e-6);
    // How far the pool can reach above / below 0 along this ray.
    float snareA = uFx.z < 1.2 ? 0.007 * uFx2.z * exp(-uFx.z * 3.0) : 0.0;
    float wmax = 0.06 * uFx2.w + 0.012 * (uFx2.w + wild) + 0.01 * wild + dot(uRingAmp, vec4(1.0)) + snareA + 0.02 * uFx3.y;
    vec2 cl = o + dxz * max(0.0, -dot(o, dxz) / dd);
    float hiB = wmax + moundA * exp(-dot(cl, cl) / (R * R));
    float tLo = min((ro.y + wmax) / down, 90.0);
    float tHi = min((ro.y - hiB) / down, tLo);

    // Waves finer than a pixel at this distance fade out (the pixel's
    // footprint on the pool stretches as the view grazes it).
    float stretch = inversesqrt(max(down, 0.03));
    float fwB = 0.5 * (tHi + tLo) * pa * stretch;
    vec4 k1 = vec4(1.3, 1.9, 2.9, 3.7);
    vec4 k2 = vec4(6.1, fr, 13.6, 6.7);
    vec4 lo = exp(-0.5 * pow2(fwB) * k1 * k1);
    vec4 hi = exp(-0.5 * pow2(fwB) * k2 * k2);

    // ---- the pool: bracket between the planes, then secant steps -----
    vec2 g;
    float ta0 = tHi;
    float ga = ro.y + rd.y * ta0 - poolH(o + dxz * ta0, 1.0 / (1.0 + 0.04 * ta0 * ta0), lo, hi);
    float tb0 = tLo;
    float gb = -1.0;
    for (int i = 1; i <= 6; i++) {
      float tt = mix(tHi, tLo, float(i) / 6.0);
      float gg = ro.y + rd.y * tt - poolH(o + dxz * tt, 1.0 / (1.0 + 0.04 * tt * tt), lo, hi);
      if (gg < 0.0) {
        tb0 = tt;
        gb = gg;
        break;
      }
      ta0 = tt;
      ga = gg;
    }
    for (int j = 0; j < 3; j++) {
      float tm = ta0 + (tb0 - ta0) * clamp(ga / max(ga - gb, 1e-6), 0.02, 0.98);
      float gm = ro.y + rd.y * tm - poolH(o + dxz * tm, 1.0 / (1.0 + 0.04 * tm * tm), lo, hi);
      if (gm < 0.0) { tb0 = tm; gb = gm; } else { ta0 = tm; ga = gm; }
    }
    float tBase = ta0 + (tb0 - ta0) * clamp(ga / max(ga - gb, 1e-6), 0.0, 1.0);
    float tHit = tBase;

    // ---- the crown: walk the hex cells the ray crosses -------------------
    bool onSpike = false;
    vec2 hitC = vec2(0.0);   // the hit spike's centre (world xz)
    vec4 hitP = vec4(0.0);   // its plane (height, slope x, slope z) and height
    float edgeCov = 0.0;     // closest near miss: coverage, t, spike
    float edgeT = 0.0;
    vec2 edgeC = vec2(0.0);
    vec4 edgeP = vec4(0.0);
    float hitD = 0.0, edgeD = 0.0;
    // The liquid's curvature bound, all but the kick rings (per cell).
    float kapS = 0.31 * uFx2.w + 0.164 * (uFx2.w + wild) + 0.372 * wild + 185.0 * snareA + 0.9 * uFx3.y + 2.0 * moundA / (R * R);
    float Rc = 1.8 * R + 0.6 * CELL;
    float cb = dot(o, dxz);
    float disc = cb * cb - dd * (dot(o, o) - Rc * Rc);
    if (spike > 0.004 && disc > 0.0) {
      float sq = sqrt(disc);
      float topC = moundA + 1.2 * spike * tipN + wmax + 0.02;
      float t = max(max((-cb - sq) / dd, (ro.y - topC) / down), 0.0);
      float tEnd = min((-cb + sq) / dd, tBase);
      if (tS > 0.0) tEnd = min(tEnd, tS);
      float ca = cos(uFx2.y), sa = sin(uFx2.y);
      // Ray in (rotated) cell units.
      vec2 qo = vec2(ca * o.x + sa * o.y, -sa * o.x + ca * o.y) / CELL;
      vec2 qd = vec2(ca * dxz.x + sa * dxz.y, -sa * dxz.x + ca * dxz.y) / CELL;
      vec3 vn = vec3(qd.x, 0.5 * qd.x + 0.8660254 * qd.y, -0.5 * qd.x + 0.8660254 * qd.y);
      vec3 vinv = 1.0 / max(abs(vn), vec3(1e-5));
      vec3 vsg = sign(vn) + vec3(1e-6);
      for (int i = 0; i < 26; i++) {
        if (t >= tEnd) break;
        float tq = t + 1e-4;
        vec2 q = qo + qd * tq;
        vec3 hc = hexCell(q);
        vec2 dq = q - hc.xy;
        // Where the ray leaves this hexagon (three pairs of sides).
        vec3 u = vec3(dq.x, 0.5 * dq.x + 0.8660254 * dq.y, -0.5 * dq.x + 0.8660254 * dq.y);
        vec3 te = (0.5 - u * vsg) * vinv;
        float tOut = min(tq + min(te.x, min(te.y, te.z)), tEnd);
        // This cell's spike.
        vec2 cq = hc.xy * CELL;
        float rc = length(cq);
        float envc = exp(-rc * rc / (0.62 * R * R)) * (1.0 - smoothstep(0.8 * R, 1.8 * R, rc));
        float yOut = ro.y + rd.y * tOut;
        float floorC = moundA * exp(-rc * rc / (R * R)) + wmax + 0.02;
        float A = 0.0;
        // Skip the cell at once when the ray stays above the tallest spike
        // it could hold.
        if (yOut < floorC + 1.2 * spike * envc * tipN) {
          A = 0.8 * spike * envc * (0.5 + 0.75 * bandAt(clamp(rc / R * 3.2, 0.0, 7.0))) * (0.8 + 0.4 * hash21(hc.xy + 7.0));
          // Tiny spikes would only be specks breaking the mirror: let them
          // sink right in.
          A *= smoothstep(0.012, 0.05, A) * tipN;
          // The spire takes the middle of the crown.
          // (As it melts into a wide bead, its hole in the crown widens.)
          float sm = spireMelt() * smoothstep(0.2, 0.45, uFx3.x);
          A *= 1.0 - 0.9 * max(uFx3.x, sm) * exp(-rc * rc * (10.0 - 6.0 * sm));
        }
        if (A > 0.002 && yOut < floorC + A) {
          vec2 cw = vec2(ca * cq.x - sa * cq.y, sa * cq.x + ca * cq.y);
          vec2 gc;
          float tc = clamp(dot(cw - o, dxz) / dd, t, tOut);
          float b0 = pool(cw, 1.0 / (1.0 + 0.04 * tc * tc), lo, hi, gc) - SINK;
          vec4 P = vec4(b0, gc, A);
          // How sharply the liquid can curve across this cell.
          vec4 rr = abs(rc - uRingFront);
          float kap = kapS + fr * fr * 1.3 * dot(uRingAmp, exp(-6.0 * pow2v(max(rr - 0.2, 0.0)))) / (1.0 + 0.35 * rc);
          float D = 0.5 * kap * pow2(FOOT * CELL) + 0.004;
          // Gap between the ray and the spike at a few points: closest
          // approach first, then on towards the cell's far side.
          float sl;
          vec2 dv = o + dxz * tc - cw;
          float gS = ro.y + rd.y * tc - (b0 + dot(gc, dv) + spikeRel(dv, A, D, sharp, tipr, sl));
          float ta = t, tb = tc;
          bool hit = gS < 0.0;
          if (!hit) {
            // A near miss: how much of this pixel the silhouette covers.
            float slope = sl + length(gc);
            float dist = gS * inversesqrt(1.0 + slope * slope);
            float cov = 0.5 * clamp(1.0 - dist / (tc * pa), 0.0, 1.0);
            if (cov > edgeCov) {
              edgeCov = cov;
              edgeT = tc;
              edgeC = cw;
              edgeP = P;
              edgeD = D;
            }
            ta = tc;
            for (int k = 1; k <= 3; k++) {
              float tt = mix(tc, tOut, float(k) / 3.0);
              dv = o + dxz * tt - cw;
              float gg = ro.y + rd.y * tt - (b0 + dot(gc, dv) + spikeRel(dv, A, D, sharp, tipr, sl));
              if (gg < 0.0) {
                tb = tt;
                hit = true;
                break;
              }
              ta = tt;
            }
          }
          if (hit) {
            for (int k = 0; k < 7; k++) {
              float tm = 0.5 * (ta + tb);
              dv = o + dxz * tm - cw;
              float gm = ro.y + rd.y * tm - (b0 + dot(gc, dv) + spikeRel(dv, A, D, sharp, tipr, sl));
              if (gm < 0.0) { tb = tm; } else { ta = tm; }
            }
            tHit = 0.5 * (ta + tb);
            onSpike = true;
            hitC = cw;
            hitP = P;
            hitD = D;
            break;
          }
        }
        t = tOut + 1e-4;
      }
    }

    // ---- shading -------------------------------------------------------
    vec3 pos = ro + rd * tHit;
    float far = 1.0 / (1.0 + 0.04 * tHit * tHit);
    float fwP = tHit * pa * stretch;
    vec3 n;
    float blur;
    float wl = 1.0;
    if (onSpike) {
      vec2 dv = pos.xz - hitC;
      float rr2 = dot(dv, dv) / (CELL * CELL);
      float sl;
      // Height above the liquid around it (for the meniscus below).
      wl = spikeRel(dv, hitP.w, hitD, sharp, tipr, sl) - SINK;
      vec2 grad = hitP.yz - sl * dv / max(length(dv), 1e-5);
      n = normalize(vec3(-grad.x, 1.0, -grad.y));
      // Curvature round the spike: normals turn fast near thin tips.
      float tilt = length(grad) * inversesqrt(1.0 + dot(grad, grad));
      blur = min(0.6, 2.0 * tHit * pa * tilt / max(sqrt(rr2 + tipr) * CELL, 1e-3)) + 0.5 * pa;
    } else {
      // Exact normals at the hit, with the filter for this distance.
      lo = exp(-0.5 * pow2(fwP) * k1 * k1);
      hi = exp(-0.5 * pow2(fwP) * k2 * k2);
      pool(pos.xz, far, lo, hi, g);
      n = normalize(vec3(-g.x, 1.0, -g.y));
      // The ripples that faded out still roughen the reflection.
      float calm = uFx2.w;
      float fade = 0.3 + 0.7 * far;
      vec4 s1 = vec4(0.039 * fade, 0.038 * fade, 0.029 * fade, 0.0444 * (1.0 + wild) * far) * calm;
      float rp = length(pos.xz);
      vec4 rr = rp - uRingFront;
      float ringA = dot(uRingAmp, exp(-rr * rr * 6.0)) / (1.0 + 0.35 * rp);
      vec4 s2 = vec4(0.061 * wild * far, ringA * fr, snareA * 13.6 * far, 0.095 * uFx3.y * far);
      float lost = sqrt(max(0.0, dot(s1 * s1, max(vec4(0.0), 1.0 - lo * lo)) + dot(s2 * s2, max(vec4(0.0), 1.0 - hi * hi))));
      float curv = fwP * (dot(s1 * k1, lo) + dot(s2 * k2, hi));
      blur = 2.0 * (lost + curv) + 0.5 * pa;
    }
    col = shade(pos, n, rd, tHit, blur, fwP);
    tScene = tHit;
    // The spire and the droplets, mirrored in the pool.
    if (!onSpike && (uFx3.x > 0.01 || uDrop0.w + uDrop1.w + uDrop2.w + uDrop3.w + uDrop4.w > 0.0)) {
      // A clean mirror: the crown's broad mound would bend the image into
      // a blob, so the reflection sees the pool as flat with only its
      // ripples (softened) left to break it up.
      float rp2 = dot(pos.xz, pos.xz);
      vec2 gm = -2.0 * pos.xz / (R * R) * moundA * exp(-rp2 / (R * R));
      vec3 nr = normalize(vec3(-0.14 * (g.x - gm.x), 1.0, -0.14 * (g.y - gm.y)));
      vec3 rr = reflect(rd, nr);
      rr.y = max(rr.y, 0.002);
      float tR = 40.0;
      // Clear near the spire's foot and in a still pool; further out the
      // ripples break the image up, so it fades into the studio's.
      float clearR = (1.0 - smoothstep(0.05, 0.3, blur)) * exp(-max(0.0, length(pos.xz) - 0.9) * 0.6);
      if (uFx3.x > 0.01 && clearR > 0.01) {
        vec2 m2;
        float tr = traceSpire(pos, rr, H, 40.0, 2.0 * pa, 24, m2);
        if (tr > 0.0) {
          vec3 sp = pos + rr * tr;
          // The image fades away from the foot towards the mirrored tip.
          float up = clamp((sp.y - spireY(H)) / H, 0.0, 1.0);
          float k = clearR * 0.8 * pow2(1.0 - up);
          // Shaded as the camera sees it, so it reads as the spire's own
          // image rather than its dark underside.
          col = mix(col, shadeSpire(sp, normalize(vec3(rr.x, -rr.y, rr.z)), H, tr, 2.0 * pa + 0.01) * 0.8, k);
          tR = tr;
        }
      }
      vec4 rdc = drops(pos, rr, pa + 2.0 * blur, tR, blur + 0.01);
      if (rdc.w > 0.0) col = mix(col, rdc.rgb * 0.7, rdc.w * mix(0.35, 0.85, 1.0 - uFx2.w) * (1.0 - smoothstep(0.02, 0.25, blur)));
      col += dropGlow(pos.xz) * 0.5;
    }
    // Where a spike meets the liquid it melts into the pool's own
    // reflection (a soft meniscus, not a hard, stair-stepped crease); far
    // off or tiny, more of the spike melts so it never turns to specks.
    float melt = 1.0 - smoothstep(-0.005, 0.04 + 3.0 * fwP, wl);
    if (melt > 0.003) {
      vec3 np = normalize(vec3(-hitP.y, 1.0, -hitP.z));
      col = mix(col, shade(pos, np, rd, tHit, 0.5 * pa + 0.03, fwP), melt);
    }

    // Antialias the nearest spike silhouette this ray just missed.
    if (edgeCov > 0.0 && edgeT < tHit) {
      vec3 ep = ro + rd * edgeT;
      vec2 dv = ep.xz - edgeC;
      float sl;
      ep.y = edgeP.x + dot(edgeP.yz, dv) + spikeRel(dv, edgeP.w, edgeD, sharp, tipr, sl);
      vec2 grad = edgeP.yz - sl * dv / max(length(dv), 1e-5);
      vec3 en = normalize(vec3(-grad.x, 1.0, -grad.y));
      vec3 ec = shade(ep, en, rd, edgeT, 0.5 * pa + 0.05, edgeT * pa);
      col = mix(col, ec, edgeCov);
    }
  } else {
    // Above the horizon: the dark studio itself.
    col = studio(rd, 0.5 * pa, 1.0);
  }

  if (!clear && uFx3.x > 0.01) {
    if (tS > 0.0 && tS < tScene) {
      col = shadeSpire(ro + rd * tS, rd, H, tS, pa);
      tScene = tS;
    } else if (tS < 0.0 && sMiss.y < 1.5 && sMiss.x < tScene) {
      // Antialias the spire's silhouette from its closest near miss.
      float cov = 0.5 * clamp(1.0 - (sMiss.y - 0.2) / 1.3, 0.0, 1.0);
      col = mix(col, shadeSpire(ro + rd * sMiss.x, rd, H, sMiss.x, pa), cov);
    }
  }
  vec4 dc = drops(ro, rd, pa, tScene, 0.5 * pa + 0.004);
  col = mix(col, dc.rgb, dc.w);

  // The kick lifts the whole room only a little.
  col *= 1.0 + 0.1 * uHits.x * play + 0.06 * uHits.y * play;
  // Gentle filmic curve, vignette, dither.
  col = col / (1.0 + 0.55 * col);
  col = pow(max(col, vec3(0.0)), vec3(0.95));
  vec2 vq = frag / uSize - 0.5;
  col *= 1.0 - 0.55 * dot(vq, vq);
  float tnoise = hash21(frag + fract(uTime) * 17.0) + hash21(frag.yx + 3.7 + fract(uTime * 1.3) * 11.0) - 1.0;
  col += tnoise / 255.0;

  // Keep every standard uniform live (unused ones must not be dropped).
  col += 1e-6 * (uHits.z + uHits.w + uLevels.x + uLevels.y + uLevels.z + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.y + uMisc.z + uMisc.w + uTime + aspect + uRig.x + uViolet.w);
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
