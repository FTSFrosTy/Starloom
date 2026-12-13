#version 460 core
#include <flutter/runtime_effect.glsl>

// Aurora: northern-light curtains over a frozen lake on a winter night.
// The clay mountains, the crisp stars and the shooting stars are painted
// on top in Dart (aurora_scene.dart); this draws the sky, the aurora and
// the ice that reflects it.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo; // bands 0..3 (deep bass first)
uniform vec4 uBandsHi; // bands 4..7
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uRipAge;  // 4 kick ripples running along the curtains: age (s)
uniform vec4 uRipAmp;  // ... and their strength
uniform vec4 uLook;    // horizon (0..1 from the bottom), surge (eased 808), hue (eased lift), sway
uniform vec4 uLook2;   // glow (overall brightness), ray drift, quiet (1 when nothing plays), 0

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

float fbm4(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 4; i++) {
    s += a * vnoise(p);
    p = p * 2.03 + vec2(17.1, 9.3);
    a *= 0.5;
  }
  return s;
}

float gk(float x, float c) {
  float d = (x - c) * 6.5;
  return exp(-d * d);
}

// The 8 bands laid along the curtain: deep bass on the left, air on the right.
float bandAt(float x) {
  float g0 = gk(x, 0.0), g1 = gk(x, 0.142857), g2 = gk(x, 0.285714), g3 = gk(x, 0.428571);
  float g4 = gk(x, 0.571429), g5 = gk(x, 0.714286), g6 = gk(x, 0.857143), g7 = gk(x, 1.0);
  float s = dot(uBandsLo, vec4(g0, g1, g2, g3)) + dot(uBandsHi, vec4(g4, g5, g6, g7));
  float w = g0 + g1 + g2 + g3 + g4 + g5 + g6 + g7;
  float b = s / max(w, 1e-3);
  // Silence: a gentle built-in shape instead of flat.
  float quiet = uLook2.z;
  return mix(b, 0.42 + 0.2 * sin(x * 5.0 + 1.3), quiet);
}

// Kick waves travelling along the curtains, left to right.
float ripple(float x) {
  vec4 pos = -0.2 + uRipAge * 1.15;
  vec4 d = (x - pos) / 0.085;
  vec4 g = exp(-d * d) * uRipAmp;
  return g.x + g.y + g.z + g.w;
}

const vec3 cGreen = vec3(0.16, 1.0, 0.50);
const vec3 cTeal = vec3(0.08, 0.82, 0.78);
const vec3 cViolet = vec3(0.50, 0.22, 0.95);
const vec3 cPink = vec3(1.0, 0.18, 0.58);

// The aurora as real curtains: thin glowing sheets hanging over a wiggly
// line on the ground plane, z = z0 + a1 sin(f1 x) + a2 sin(f2 x), between
// two altitudes. Each view ray (X, Y, 1) crosses a curtain wherever its
// ground track meets that line; perspective then gives the swooping lower
// edges, the folds (where we look along the sheet it's brighter and the
// rays bunch up) and the rays converging overhead, for free.
//
// geo: z0 (distance), bottom altitude, height, a1. shape: f1, a2, f2, seed.
// look: brightness, violet bias, ray density, extra drop (lowering) on hits.
vec3 curtain(float X, float Y, float x01, vec4 geo, vec4 shape, vec4 look, float rip, float band) {
  float t = uTime;
  float fl = uMisc.y;
  float surge = uLook.y;
  float hue = uLook.z;
  float drift = uLook2.y;
  float seed = shape.w;
  float f1 = shape.x, f2 = shape.z;
  float a1 = geo.w, a2 = shape.y;
  float ph1 = seed * 3.1 + t * 0.03 + fl * 0.028 + uLook.w;
  float ph2 = -seed * 1.7 - t * 0.045 + fl * 0.02 - uLook.w * 0.6;
  float z0 = geo.x;
  float B = geo.y - look.w * (0.1 * rip + 0.12 * surge);
  float Hmax = geo.z * 2.6 * (1.0 + 0.8 * hue);

  float lo = z0 - a1 - a2 - 0.01;
  float hi = z0 + a1 + a2 + 0.01;
  // Only where the ray is between the curtain's bottom and top.
  if (Y * hi < B - 0.12 || Y * lo > B + Hmax) return vec3(0.0);

  float stp = (hi - lo) / 14.0;
  float pt = lo;
  float pg = lo - (z0 + a1 * sin(f1 * X * lo + ph1) + a2 * sin(f2 * X * lo + ph2));
  vec3 acc = vec3(0.0);
  vec3 top = mix(cViolet, cPink, clamp(0.2 + hue * 0.8, 0.0, 1.0));
  float rlen = sqrt(X * X + Y * Y + 1.0);
  for (int i = 1; i <= 14; i++) {
    float tc = lo + stp * float(i);
    float g = tc - (z0 + a1 * sin(f1 * X * tc + ph1) + a2 * sin(f2 * X * tc + ph2));
    if ((pg < 0.0) != (g < 0.0)) {
      float tau = pt + (tc - pt) * pg / (pg - g);
      float x = X * tau;
      float alt = Y * tau;
      float d = alt - B;
      if (d > -0.12) {
        // Looking along the sheet: a longer path through it, brighter.
        float zp = a1 * f1 * cos(f1 * x + ph1) + a2 * f2 * cos(f2 * x + ph2);
        float cs = abs(1.0 - zp * X) / (sqrt(1.0 + zp * zp) * rlen);
        float dens = 1.4 / (cs + 0.4);

        // Each ray reaches its own height.
        float rl = 0.45 + 0.9 * vnoise(vec2(x * 3.2 * look.z + drift * 0.25 + seed * 7.0, t * 0.22));
        float H = geo.z * (0.5 + 0.85 * band) * (1.0 + 0.3 * surge + 0.8 * hue) * (1.0 + 0.5 * rip) * rl;
        float dd = max(d, 0.0);
        float below = exp(min(d, 0.0) * 26.0);
        float prof = below * (0.85 * exp(-dd / (0.2 * H)) + 0.3 * exp(-dd / (0.7 * H)));

        float r1 = vnoise(vec2(x * 13.0 * look.z + drift + seed * 11.0, dd * 0.6 - t * 0.3 + seed));
        float r2 = vnoise(vec2(x * 34.0 * look.z - drift * 1.7, dd * 1.2 - t * 0.5 - fl * 0.12 + seed * 2.0));
        float rays = r1 * 0.62 + r2 * 0.38;
        rays = 0.3 + 1.35 * rays * rays;
        float blotch = 0.35 + 1.0 * vnoise(vec2(x * 0.7 - fl * 0.05 + seed * 4.0, t * 0.05));

        float h01 = clamp(dd / max(H, 0.02), 0.0, 2.0);
        vec3 col = mix(cGreen, cTeal, smoothstep(0.1, 0.5, h01));
        col = mix(col, top, smoothstep(0.3, 1.0, h01 + look.y + hue * 0.25));
        col = mix(col, cPink, hue * 0.75 * exp(-dd * 22.0) * look.w);
        col = mix(col, mix(cViolet, cPink, 0.4), hue * 0.28);

        float b = look.x * (0.45 + 0.85 * band) * (1.0 + 1.5 * rip) * uLook2.x * blotch;
        acc += col * prof * rays * dens * b;
        acc += mix(cGreen, top, 0.3 + 0.3 * hue) * exp(-abs(d - 0.35) / 0.35) * 0.025 * b * smoothstep(-0.25, 0.1, d);
      }
    }
    pt = tc;
    pg = g;
  }
  // Haze swallows it toward the horizon.
  return acc * smoothstep(0.0, 0.12, Y);
}

vec3 aurora(vec2 q, float A, float ySign) {
  float hz = uLook.x;
  float x01 = clamp(q.x / A, 0.0, 1.0);
  // Narrow screens see a wider slice of sky (squeezed sideways).
  float m = clamp(1.0 + 1.25 * (1.0 / A - 0.65), 1.0, 3.0);
  float K = 1.3;
  float X = (q.x - 0.5 * A) * K * m;
  float Y = (q.y - hz) * K * ySign;
  float rd = 1.0 / m;
  float rip = ripple(x01);
  float hue = uLook.z;
  float band = bandAt(x01);

  vec3 L = vec3(0.0);
  // Far away, low over the mountains.
  L += curtain(X, Y, x01, vec4(11.0, 1.05, 1.0, 2.6), vec4(0.33, 0.9, 0.9, 4.7), vec4(0.45, 0.12, rd * 0.5, 0.5), rip * 0.5, band);
  // Behind.
  L += curtain(X, Y, x01, vec4(6.0, 1.15, 1.4, 1.8), vec4(0.5, 0.6, 1.35, 2.3), vec4(0.6, 0.06, rd * 0.75, 0.8), rip * 0.7, band);
  // The main curtain.
  L += curtain(X, Y, x01, vec4(3.2, 1.15, 1.6, 1.3), vec4(0.75, 0.45, 1.9, 0.0), vec4(1.1, 0.0, rd, 1.0), rip, band);
  // Drops: a huge violet corona opens overhead.
  if (hue > 0.02) {
    L += curtain(X, Y, x01, vec4(1.5, 1.2, 2.4, 0.6), vec4(1.3, 0.25, 3.1, 8.1), vec4(0.7 * hue, 0.3, rd * 1.4, 0.6), rip * 0.6, band);
  }
  return L;
}

void main() {
  vec2 fc = FlutterFragCoord().xy;
  float A = uSize.x / max(uSize.y, 1.0);
  vec2 q = vec2(fc.x / max(uSize.y, 1.0), 1.0 - fc.y / max(uSize.y, 1.0));
  float hz = uLook.x;
  float S = max(1.0 - hz, 0.05);
  float t = uTime;
  float hue = uLook.z;
  float glow = uLook2.x;
  vec3 auroraAmb = mix(cGreen, mix(cViolet, cPink, 0.5), hue * 0.7);

  vec3 c;
  if (q.y >= hz) {
    // ---- sky ----
    float k = clamp((q.y - hz) / S, 0.0, 1.0);
    vec3 horizon = vec3(0.035, 0.065, 0.11);
    vec3 mid = vec3(0.014, 0.03, 0.068);
    vec3 zen = vec3(0.006, 0.01, 0.03);
    c = mix(horizon, mid, smoothstep(0.0, 0.45, k));
    c = mix(c, zen, smoothstep(0.35, 1.0, k));
    // Airglow along the horizon.
    c += auroraAmb * 0.035 * exp(-k * 6.0) * glow;

    // Milky Way: a faint dusty band across the sky.
    vec2 p0 = vec2(A * 0.15, 1.0);
    vec2 dir = normalize(vec2(A * 0.75, -S * 0.9));
    vec2 nrm = vec2(-dir.y, dir.x);
    float dm = dot(q - p0, nrm);
    float along = dot(q - p0, dir);
    float band = exp(-dm * dm / 0.012);
    float cloud = fbm4(vec2(along * 5.0, dm * 9.0) + 2.0);
    float dust = smoothstep(0.42, 0.68, fbm4(vec2(along * 9.0, dm * 22.0) + 11.0));
    float mw = band * (0.35 + cloud) * (1.0 - 0.75 * dust * exp(-dm * dm / 0.003));
    c += mix(vec3(0.42, 0.48, 0.7), vec3(0.62, 0.55, 0.52), exp(-dm * dm / 0.002)) * mw * 0.075;

    // Faint far stars (the bright ones are painted crisp on top).
    vec2 g = q * 150.0;
    vec2 id = floor(g);
    float h = hash12(id);
    float thresh = 0.86 - 0.12 * band;
    if (h > thresh) {
      vec2 off = vec2(hash12(id + 7.1), hash12(id + 3.7)) - 0.5;
      float dd = length(fract(g) - 0.5 - off * 0.6);
      float br = (h - thresh) / (1.0 - thresh);
      float tw = 0.75 + 0.25 * sin(t * (1.0 + 3.0 * hash12(id + 1.3)) + h * 40.0);
      tw += uHits.z * 0.6 * step(0.7, hash12(id + 9.9));
      c += vec3(0.75, 0.82, 1.0) * smoothstep(0.32, 0.0, dd) * br * tw * 0.55 * smoothstep(0.0, 0.08, k);
    }

    c += aurora(q, A, 1.0);
  } else {
    // ---- frozen lake / snowfield ----
    float ld = hz - q.y;
    // Ground-plane coordinates for perspective textures.
    float z = 0.22 / (ld + 0.012);
    vec2 pl = vec2((q.x - 0.5 * A) * z, z);
    float far = clamp(z / 18.0, 0.0, 1.0);

    // Reflection of the sky, frosted by the ice.
    float wob = (vnoise(vec2(pl.x * 3.0, pl.y * 9.0)) - 0.5) * 0.012;
    vec2 rq = vec2(q.x + wob, q.y);
    float k = clamp(ld / S, 0.0, 1.0);
    vec3 skyR = mix(vec3(0.03, 0.055, 0.095), vec3(0.012, 0.026, 0.06), smoothstep(0.0, 0.5, k));
    vec3 refl = skyR + aurora(rq, A, -1.0) * 0.95;
    float fres = mix(0.72, 0.38, smoothstep(0.0, 0.6, ld / max(hz, 0.05)));

    vec3 ice = vec3(0.012, 0.03, 0.05);
    c = ice + refl * fres;

    // Black ice: faint streaks of sheen and fine cracks.
    float sheen = vnoise(vec2(pl.x * 0.35, pl.y * 5.0));
    c += auroraAmb * 0.025 * smoothstep(0.55, 0.9, sheen) * (1.0 - far) * glow;
    float cr = 1.0 - abs(2.0 * vnoise(pl * vec2(1.4, 1.1) + 5.0) - 1.0);
    float crack = smoothstep(0.95, 0.995, cr) * (1.0 - far);
    c += vec3(0.35, 0.5, 0.6) * crack * 0.1;
    // Snow drifting onto the ice near us.
    float near = smoothstep(0.0, 1.0, ld / max(hz, 0.05));
    float sn = fbm4(pl * vec2(0.9, 2.4) + vec2(3.0, 0.0));
    float snow = smoothstep(0.62 - 0.22 * near * near, 0.68 - 0.22 * near * near, sn);
    vec3 snowCol = vec3(0.16, 0.2, 0.3) + auroraAmb * (0.06 + 0.03 * uLook.y) * glow;
    c = mix(c, snowCol, snow * 0.85 * near);

    // A cold sheen along the far shore.
    c += auroraAmb * 0.05 * exp(-ld * 60.0) * glow;
  }

  // Tone: keep the aurora's core soft instead of clipping.
  // Mostly hue-preserving, so the greens and pinks stay saturated; a
  // little per-channel roll-off lets the brightest folds go pale.
  c = max(c, vec3(0.0));
  float mx = max(max(c.r, c.g), c.b);
  vec3 hp = c * ((1.0 - exp(-mx * 1.2)) / max(mx, 1e-4));
  c = mix(hp, 1.0 - exp(-c * 1.2), 0.3);

  // Dither against banding in the dark gradients.
  c += (hash12(fc + fract(t) * 61.0) - 0.5) / 255.0;

  // Keep every standard uniform live (unused ones must not be dropped).
  c += 1e-6 * (uHits.x + uHits.y + uHits.w + uLevels.x + uLevels.y + uLevels.z + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.x + uMisc.y + uMisc.z + uMisc.w
      + uLook2.w);
  fragColor = vec4(max(c, vec3(0.0)), 1.0);
}
