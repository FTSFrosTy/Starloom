#version 460 core
#include <flutter/runtime_effect.glsl>

// Warp Drive: flying through a deep-space nebula.
//
// The gas is drawn here at a reduced size (it's soft); the stars, the
// bright embedded suns and the clay planet are painted crisp on the canvas
// by WarpScene, using the same camera (vanishing point, zoom, sky turn).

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

// Billowy turbulence (cauliflower-like gas).
float billow3(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 3; i++) {
    s += a * abs(2.0 * vnoise(p) - 1.0);
    p = ROT * p * 2.13 + vec2(7.3, 1.9);
    a *= 0.5;
  }
  return s / 0.875;
}

// One expanding snare ring: lens displacement and a soft rim.
vec2 ring(float r, float age, float str) {
  if (str <= 0.001 || age > 1.6) return vec2(0.0);
  float rr = 0.04 + age * 0.85;
  float w = 0.035 + age * 0.07;
  float x = (r - rr) / w;
  float g = exp(-x * x);
  float fade = str * (1.0 - smoothstep(0.15, 1.5, age));
  return vec2(x * g * fade, g * fade);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float play = uMisc.x;
  float S = sqrt(max(uSize.x * uSize.y, 1.0));
  vec2 vp = uCam.xy * uSize;
  vec2 p = (frag - vp) / S / max(uCam.z, 0.5);

  float warp = uDrive.y;
  float breath = uDrive.z;
  float boost = uDrive.w;
  float pulse = uCore.x;
  float punch = uCore.y;

  // Snare shock rings ripple space outward from the vanishing point.
  float r0 = length(p);
  vec2 dir = p / max(r0, 1e-4);
  vec2 ra = ring(r0, uRing.x, uRing.y);
  vec2 rb = ring(r0, uRing.z, uRing.w);
  p -= dir * (ra.x + rb.x) * 0.03;
  float rim = ra.y + rb.y;
  float r = length(p);

  // The sky turns slowly (a gentle bank).
  float cs = cos(uCam.w);
  float sn = sin(uCam.w);
  vec2 sp = mat2(cs, sn, -sn, cs) * p;

  // ---- the far nebula (at infinity: it only drifts and turns) ----------
  float tdrift = uTime * 0.006;
  vec2 uv = sp * 2.0 + vec2(3.1, 1.7);
  vec2 q = vec2(fbm4(uv + vec2(0.0, tdrift * 1.3)), fbm4(uv + vec2(5.2, 1.3) - vec2(tdrift, 0.0)));
  vec2 wv = uv + 2.4 * (q - 0.5) + vec2(tdrift * 0.7, -tdrift * 0.4);
  // Two emission layers with their own structure (like a narrowband
  // photo): magenta (H-alpha) and teal (OIII), plus a billowy breakup,
  // filaments and dust.
  float nA = fbm5(wv);
  float nB = fbm4(wv * 1.25 + vec2(13.1, 4.2) + 1.2 * (q.yx - 0.5));
  float ridge = 1.0 - abs(2.0 * nB - 1.0);
  float dust = fbm4(uv * 1.3 + 2.6 * (q - 0.5) + vec2(8.3, 2.8));
  float detail = billow3(wv * 3.6 + vec2(1.3, 7.7));

  // A broad river of gas crossing through the vanishing point, brightest
  // around it.
  vec2 bandN = normalize(vec2(0.45, 1.0));
  float across = dot(sp, bandN) + 0.16 * (q.x - 0.5);
  float band = exp(-across * across / 0.05);
  float near = exp(-dot(sp, sp) / 0.12);
  float mask = clamp(0.06 + 0.85 * band + 0.6 * near, 0.0, 1.3);

  // Magenta leans to one side, teal to the other; they meet at the heart.
  float side = smoothstep(-0.45, 0.45, 0.9 * sp.x - 0.45 * sp.y + 0.8 * (q.x - 0.5));
  float ha = smoothstep(0.42, 0.80, nA) * mask * (0.30 + 1.2 * detail) * (0.25 + 0.75 * side);
  float o3 = smoothstep(0.42, 0.74, nB) * mask * (0.40 + 1.0 * detail) * (1.0 - 0.85 * side);
  float haze = smoothstep(0.25, 0.75, nA) * mask;
  float fil = pow(ridge, 6.0) * smoothstep(0.34, 0.62, nA) * mask;

  vec3 blue = vec3(0.16, 0.18, 0.80);
  vec3 violet = vec3(0.45, 0.14, 0.88);
  vec3 magenta = vec3(1.0, 0.13, 0.56);
  vec3 cyan = vec3(0.03, 0.72, 0.95);
  vec3 hot = vec3(1.0, 0.82, 0.92);

  // Lit by the young stars at the heart.
  float illum = 0.5 + 0.95 * exp(-r / 0.32);
  float emit = (0.85 + 0.2 * breath + 0.12 * boost) * illum;
  vec3 col = (magenta * ha * 1.2 + cyan * o3 * 1.45 + mix(blue, violet, side) * haze * 0.20) * emit;
  col += mix(mix(cyan, magenta, side), vec3(1.0), 0.35) * fil * (0.45 + 0.25 * boost) * emit;
  col += hot * (pow(ha, 3.0) * 0.35 + ha * o3 * 0.7) * (1.0 + 0.25 * breath + 0.1 * boost) * illum;

  float sat = 0.95 + 0.45 * boost;
  float lum = dot(col, vec3(0.3, 0.5, 0.2));
  col = max(mix(vec3(lum), col, sat), vec3(0.0));

  // Dark dust lanes absorb the glow behind them (not over the very core).
  float dl = pow(1.0 - abs(2.0 * dust - 1.0), 3.0) * (0.55 + 0.7 * detail);
  float lane = clamp(max(dl * 0.8, 0.7 * smoothstep(0.56, 0.72, dust)), 0.0, 1.0) * (1.0 - 0.75 * exp(-r * r / 0.006));
  col *= 1.0 - 0.88 * lane;

  // Deep navy to indigo base.
  vec3 base = mix(vec3(0.008, 0.010, 0.032), vec3(0.045, 0.028, 0.115), clamp(nA * mask * 1.2 + 0.3 * near, 0.0, 1.0));
  col = base * (1.0 - 0.6 * lane) + col;

  // ---- the core: a bright star-forming heart at the vanishing point ----
  float coreK = 0.85 + 0.22 * pulse + 0.15 * breath;
  float core = exp(-r * r / 0.0012) * 0.95 + exp(-r * r / 0.010) * 0.32;
  float halo = exp(-r / 0.16) * 0.22;
  col += (vec3(1.0, 0.88, 0.96) * core + mix(magenta, vec3(0.55, 0.45, 1.0), 0.5) * halo) * coreK;

  // ---- near gas: thin wisps flying past toward the viewer ---------------
  vec3 wisps = vec3(0.0);
  for (int i = 0; i < 2; i++) {
    float fi = float(i);
    float t = fract(uDrive.x + fi * 0.5);
    float seed = fi < 0.5 ? uCore.z : uCore.w;
    float d = mix(1.8, 0.12, t);
    float a = smoothstep(0.0, 0.35, t) * (1.0 - smoothstep(0.72, 1.0, t));
    vec2 off = vec2(hash12(vec2(seed, 1.7)), hash12(vec2(seed, 7.3))) * 40.0;
    float acc = 0.0;
    // Radial motion blur: on the drop the gas streaks past.
    for (int k = 0; k < 3; k++) {
      float s = 1.0 - float(k) * 0.12 * warp;
      vec2 w = sp * s / d * 1.4 + off;
      acc += fbm3(w);
    }
    acc *= 0.3333;
    float wd = smoothstep(0.46, 0.78, acc) * a;
    vec3 wc = mix(magenta, cyan, hash12(vec2(seed, 3.1)));
    wisps += wc * wd * (0.22 + 0.12 * boost);
  }
  // Keep the wisps out of the very centre (they'd smear the core).
  col += wisps * smoothstep(0.02, 0.2, r);

  // Snare ring rim: a thin magenta/cyan glow.
  col *= 1.0 + 0.45 * rim;
  col += mix(cyan, magenta, 0.5 + 0.5 * sin(r * 40.0)) * rim * 0.34;

  // Kick: a touch of extra light around the core only (the lens punch is the zoom).
  col += magenta * exp(-r / 0.25) * punch * 0.08;

  // Calmer at the edges and toward the bottom (UI lives there).
  float vig = smoothstep(1.05, 0.2, length(frag - vp) / S);
  col *= mix(0.42, 1.0, vig);

  // Soft tone curve, then dither.
  col = vec3(1.0) - exp(-col * 1.25);
  col += (hash12(frag + fract(uTime) * 61.0) - 0.5) / 255.0;

  // Keep every standard uniform live.
  col += 1e-6 * (uHits.x + uHits.y + uHits.z + uHits.w + uLevels.x + uLevels.y + uLevels.z + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + play + uMisc.y + uMisc.z + uMisc.w);
  fragColor = vec4(max(col, vec3(0.0)), 1.0);
}
