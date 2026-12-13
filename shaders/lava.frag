#version 460 core
#include <flutter/runtime_effect.glsl>

// Lava Lamp: the whole screen is the inside of a giant lava lamp. Molten
// clay-like wax blobs (a smooth-min SDF field) float in tinted liquid,
// lit by the bulb underneath. The blobs move in Dart (LavaSim) and come in
// as uniforms: uB* = (x, y, radius, heat), uV* = (vx, vy, wobble, seed),
// in "lamp units" (the screen height is 1, y up, origin at the centre).

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo;
uniform vec4 uBandsHi;
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uB0;
uniform vec4 uB1;
uniform vec4 uB2;
uniform vec4 uB3;
uniform vec4 uB4;
uniform vec4 uB5;
uniform vec4 uB6;
uniform vec4 uB7;
uniform vec4 uB8;
uniform vec4 uB9;
uniform vec4 uV0;
uniform vec4 uV1;
uniform vec4 uV2;
uniform vec4 uV3;
uniform vec4 uV4;
uniform vec4 uV5;
uniform vec4 uV6;
uniform vec4 uV7;
uniform vec4 uV8;
uniform vec4 uV9;
uniform vec4 uG;  // bulb glow, heat shift, pool swell, gooeyness
uniform vec4 uH;  // pool wobble, liquid warmth, swell, blob scale

out vec4 fragColor;

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float vnoise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  float a = hash(i);
  float b = hash(i + vec2(1.0, 0.0));
  float c = hash(i + vec2(0.0, 1.0));
  float d = hash(i + vec2(1.0, 1.0));
  return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float smin(float a, float b, float k) {
  float h = max(k - abs(a - b), 0.0) / k;
  return min(a, b) - h * h * k * 0.25;
}

// One blob: an egg stretched along its velocity, squashed by its wobble.
float blobSd(vec2 p, vec4 b, vec4 v) {
  vec2 q = p - b.xy;
  float w = v.z;
  q *= vec2(1.0 / (1.0 + w), 1.0 + w);
  vec2 vel = v.xy;
  float sp = length(vel);
  float egg = 0.0;
  if (sp > 1e-4) {
    vec2 dir = vel / sp;
    float s = clamp(sp * 2.2, 0.0, 0.32);
    float a = dot(q, dir);
    vec2 perp = q - a * dir;
    q = a * dir / (1.0 + s) + perp * (1.0 + s * 0.45);
    egg = dot(q, dir) / max(length(q), 1e-4) * clamp(sp * 5.0, 0.0, 1.0);
  }
  return length(q) - b.z * (1.0 + 0.13 * egg);
}

// Wax pooled on the bottom (melted over the bulb) and a thin cool cap
// stuck to the top.
float poolBottom(vec2 p) {
  float t = uTime;
  float h = -0.5 + 0.05 + uG.z
      + 0.011 * sin(p.x * 8.3 + t * 0.45)
      + 0.007 * sin(p.x * 15.1 - t * 0.7 + 1.3)
      + uH.x * 0.016 * sin(p.x * 23.0 + t * 9.0);
  return p.y - h;
}

float poolTop(vec2 p) {
  float t = uTime;
  float h = 0.5 - 0.018 - 0.008 * sin(p.x * 10.7 + t * 0.31) - 0.005 * sin(p.x * 23.0 - t * 0.5);
  return h - p.y;
}

// A slow, low warp so blob outlines breathe instead of staying round.
vec2 warp(vec2 p) {
  float t = uTime;
  return p + 0.010 * vec2(sin(p.y * 13.0 + t * 0.7) + 0.6 * sin(p.y * 29.0 - t * 1.1 + p.x * 7.0),
                          sin(p.x * 11.0 - t * 0.6) + 0.6 * sin(p.x * 31.0 + t * 0.9 - p.y * 5.0));
}

float field(vec2 p) {
  p = warp(p);
  float k = uG.w;
  float d = min(poolBottom(p), poolTop(p));
  d = smin(d, blobSd(p, uB0, uV0), k);
  d = smin(d, blobSd(p, uB1, uV1), k);
  d = smin(d, blobSd(p, uB2, uV2), k);
  d = smin(d, blobSd(p, uB3, uV3), k);
  d = smin(d, blobSd(p, uB4, uV4), k);
  d = smin(d, blobSd(p, uB5, uV5), k);
  d = smin(d, blobSd(p, uB6, uV6), k);
  d = smin(d, blobSd(p, uB7, uV7), k);
  d = smin(d, blobSd(p, uB8, uV8), k);
  d = smin(d, blobSd(p, uB9, uV9), k);
  return d;
}

// Field plus what the shading needs: blended heat, blob-local coords (for
// the thumbprint texture) and how much of a crease (smooth-min join) we're in.
void acc(vec2 p, vec4 b, vec4 v, float k, inout float d, inout float dmin, inout vec4 hw, inout float wmax) {
  float s = blobSd(p, b, v);
  d = smin(d, s, k);
  dmin = min(dmin, s);
  float w = exp(-clamp(s, -0.12, 0.3) * 14.0) * step(1e-4, b.z);
  hw += vec4(b.w, (p - b.xy) + vec2(v.w * 7.3, v.w * 3.1), 1.0) * w;
  wmax = max(wmax, w);
}

float fieldFull(vec2 p, out float heat, out vec2 lq, out float crease, out float dom) {
  p = warp(p);
  float k = uG.w;
  float pb = poolBottom(p);
  float pt = poolTop(p);
  float d = min(pb, pt);
  float dmin = d;
  float wb = exp(-clamp(pb, -0.12, 0.3) * 14.0);
  float wt = exp(-clamp(pt, -0.12, 0.3) * 14.0);
  // The pool is hottest right over the bulb.
  float poolHeat = 0.98 - 0.4 * smoothstep(0.1, 0.9, abs(p.x) / max(uMisc.z * 0.5, 0.1));
  vec4 hw = vec4(poolHeat * wb + 0.08 * wt, (p + vec2(3.0, 0.0)) * (wb + wt), wb + wt);
  float wmax = 0.0;
  acc(p, uB0, uV0, k, d, dmin, hw, wmax);
  acc(p, uB1, uV1, k, d, dmin, hw, wmax);
  acc(p, uB2, uV2, k, d, dmin, hw, wmax);
  acc(p, uB3, uV3, k, d, dmin, hw, wmax);
  acc(p, uB4, uV4, k, d, dmin, hw, wmax);
  acc(p, uB5, uV5, k, d, dmin, hw, wmax);
  acc(p, uB6, uV6, k, d, dmin, hw, wmax);
  acc(p, uB7, uV7, k, d, dmin, hw, wmax);
  acc(p, uB8, uV8, k, d, dmin, hw, wmax);
  acc(p, uB9, uV9, k, d, dmin, hw, wmax);
  float wsum = max(hw.w, 1e-5);
  heat = hw.x / wsum;
  lq = hw.yz / wsum;
  crease = clamp((dmin - d) / max(k, 1e-4) * 3.0, 0.0, 1.0);
  dom = wmax / wsum;
  return d;
}

// Height of the wax dome at signed distance d (0 outside, 1 deep inside).
float domeH(float d, float R) {
  float t = clamp(-d / R, 0.0, 1.0);
  return sqrt(max(1.0 - (1.0 - t) * (1.0 - t), 0.0)) + clamp(-d, 0.0, 0.2) * 0.4;
}

// Wax colour by heat: cool plum, hot magenta-pink, molten orange, white-gold.
vec3 waxColor(float h) {
  vec3 c0 = vec3(0.34, 0.035, 0.26);
  vec3 c1 = vec3(0.86, 0.10, 0.40);
  vec3 c2 = vec3(1.00, 0.36, 0.17);
  vec3 c3 = vec3(1.00, 0.72, 0.38);
  h = clamp(h, 0.0, 1.3);
  vec3 c = mix(c0, c1, smoothstep(0.0, 0.45, h));
  c = mix(c, c2, smoothstep(0.5, 0.98, h));
  c = mix(c, c3, smoothstep(1.02, 1.32, h));
  return c;
}

// Soft caustic web (light bent by the warm, wobbling liquid).
float caustic(vec2 p, float t) {
  vec2 q = p * 5.0;
  q += 0.55 * vec2(sin(q.y * 0.9 + t * 0.7), cos(q.x * 0.8 - t * 0.6));
  float n1 = vnoise(q + vec2(t * 0.25, -t * 0.4));
  float n2 = vnoise(q * 1.35 + vec2(-t * 0.3, t * 0.2) + 11.0);
  float r1 = max(1.0 - abs(n1 - 0.5) * 2.0, 0.0);
  float r2 = max(1.0 - abs(n2 - 0.5) * 2.0, 0.0);
  return pow(r1, 6.0) * 0.6 + pow(r2, 7.0) * 0.4;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float H = max(uSize.y, 1.0);
  vec2 p = vec2((frag.x - 0.5 * uSize.x) / H, 0.5 - frag.y / H);
  float aspect = max(uMisc.z, 0.1);
  float t = uTime;
  float flow = uMisc.y;
  float play = uMisc.x;
  float kick = uHits.x;
  float sub = uHits.w;
  float lift = uLevels.z;
  float bulb = uG.x;        // bulb brightness (pulses on the kick)
  float heatShift = uG.y;   // drops: everything runs hotter
  float warm = uH.y;        // liquid warmth

  // ---- liquid -----------------------------------------------------------
  float yb = p.y + 0.5; // 0 at the bottom
  vec3 deep = vec3(0.030, 0.012, 0.062);
  vec3 mid = vec3(0.105, 0.028, 0.150);
  vec3 low = vec3(0.235, 0.040, 0.200);
  vec3 liquid = mix(low, mid, smoothstep(0.0, 0.45, yb));
  liquid = mix(liquid, deep, smoothstep(0.35, 1.0, yb));
  // The bulb's glow, rising from below the bottom edge.
  vec2 bq = vec2(p.x / (0.55 + 0.35 * aspect), yb + 0.18);
  float bl = exp(-length(bq) * 3.1);
  vec3 bulbCol = mix(vec3(0.95, 0.20, 0.30), vec3(1.0, 0.48, 0.18), 0.35 + 0.35 * warm);
  liquid += bulbCol * bl * 0.42 * bulb;
  // Light shafts fanning up from the bulb.
  float ang = atan(p.x, yb + 0.35);
  float shafts = vnoise(vec2(ang * 9.0, t * 0.12)) * 0.6 + vnoise(vec2(ang * 23.0 + 4.0, -t * 0.2)) * 0.4;
  liquid += bulbCol * pow(shafts, 3.0) * exp(-yb * 2.2) * 0.12 * bulb;
  // Caustics: strongest low down, warped by the flow.
  float ca = caustic(vec2(p.x, p.y * 0.8), flow * 0.35 + t * 0.15);
  liquid += vec3(1.0, 0.45, 0.55) * ca * (0.05 + 0.08 * exp(-yb * 2.0)) * (0.7 + 0.3 * bulb);
  // Out-of-focus wax further back in the lamp: soft, dim, slow.
  for (int j = 0; j < 4; j++) {
    float fj = float(j);
    vec2 c = vec2(sin(t * (0.031 + 0.011 * fj) + fj * 2.3) * aspect * 0.38,
                  sin(t * (0.023 + 0.009 * fj) + fj * 1.7 + 0.6) * 0.33);
    float r = 0.10 + 0.035 * fj;
    float bd = length((p - c) * vec2(1.0, 0.85 + 0.1 * sin(t * 0.2 + fj)));
    float soft = smoothstep(r, r * 0.15, bd);
    vec3 bc = mix(vec3(0.42, 0.06, 0.30), vec3(0.65, 0.16, 0.22), 0.5 + 0.5 * sin(fj * 1.9));
    liquid += bc * soft * soft * 0.22 * (0.6 + 0.4 * bulb);
  }

  // Warmer tint on drops.
  liquid = mix(liquid, liquid * vec3(1.18, 0.92, 0.80), warm * 0.5);

  // ---- wax --------------------------------------------------------------
  float heat;
  vec2 lq;
  float crease;
  float dom;
  float d = fieldFull(p, heat, lq, crease, dom);
  heat = clamp(heat + heatShift, 0.0, 1.35);
  vec3 wc = waxColor(heat);

  // Glow of the wax in the liquid around it.
  float od = max(d, 0.0);
  float hotness = 0.35 + 0.65 * smoothstep(0.2, 1.0, heat);
  liquid += wc * exp(-od * 16.0) * 0.30 * hotness;
  liquid += wc * exp(-od * 55.0) * 0.18 * hotness;

  vec3 col = liquid;
  float px = 1.0 / H;
  if (d < 3.0 * px + 0.004) {
    // Dome height from the distance (thick in the middle, curving away
    // at the rim); its normal comes from a slightly wide central
    // difference so the joins between blobs stay soft instead of creased.
    float R = 0.055 * clamp(uH.w, 1.0, 2.0);
    float depth = clamp(-d / R, 0.0, 1.0);
    float e = 0.0055;
    float hx1 = domeH(field(p + vec2(e, 0.0)), R);
    float hx0 = domeH(field(p - vec2(e, 0.0)), R);
    float hy1 = domeH(field(p + vec2(0.0, e)), R);
    float hy0 = domeH(field(p - vec2(0.0, e)), R);
    vec2 g = -vec2(hx1 - hx0, hy1 - hy0) / (2.0 * e) * R;
    vec3 n = normalize(vec3(g * 0.9, 1.0));
    float gl = length(g);
    g = gl > 1e-4 ? g / gl : vec2(0.0, 1.0);

    // Claymation: a faint thumbprint whorl and smudges pressed in.
    vec2 tq = lq / clamp(uH.w, 1.0, 2.0);
    float rr = length(tq * vec2(1.0, 1.25) + vec2(0.012, -0.018));
    float ridge = cos(rr * 420.0 + vnoise(tq * 55.0) * 4.0);
    float printMask = smoothstep(0.055, 0.01, rr) * smoothstep(0.7, 0.95, dom);
    vec2 smudge = vec2(vnoise(tq * 22.0), vnoise(tq * 22.0 + 17.0)) - 0.5;
    vec2 tdir = rr > 1e-4 ? (tq * vec2(1.0, 1.25)) / rr : vec2(0.0);
    vec3 nb = normalize(n + vec3(tdir * ridge * 0.035 * printMask + smudge * 0.16, 0.0) * (0.3 + 0.7 * depth));

    // Lights: the bulb from below (wrapped, warm), a soft key from the
    // upper left and the viewer.
    vec3 Lb = normalize(vec3(0.0, -1.0, 0.45));
    vec3 Lk = normalize(vec3(-0.5, 0.6, 0.65));
    float wrapB = clamp((dot(nb, Lb) + 0.6) / 1.6, 0.0, 1.0);
    float diffK = max(dot(nb, Lk), 0.0);
    float bulbAt = mix(1.25, 0.35, smoothstep(-0.5, 0.45, p.y)) * bulb;
    vec3 Hk = normalize(Lk + vec3(0.0, 0.0, 1.0));
    float spec = pow(max(dot(nb, Hk), 0.0), 34.0);
    float sheen = pow(max(dot(nb, Hk), 0.0), 6.0);
    float fres = pow(1.0 - clamp(n.z, 0.0, 1.0), 2.2);

    vec3 base = wc;
    vec3 wax = base * (0.16 + 0.34 * diffK);
    wax += base * wrapB * bulbAt * 0.75;
    // Subsurface: the wax glows from within, most where it's hot and thick
    // enough to hold the light, and shines through at the thin rim.
    wax += base * (0.20 + 0.55 * heat) * (0.25 + 0.75 * depth) * 0.55;
    wax += mix(base, vec3(1.0, 0.55, 0.3), 0.4) * exp(-depth * 4.0) * 0.35 * hotness;
    // Rim light from the bulb, warmer underneath.
    float under = clamp(-g.y * 0.5 + 0.5, 0.0, 1.0);
    wax += mix(vec3(1.0, 0.30, 0.55), vec3(1.0, 0.55, 0.22), under) * fres * (0.35 + 0.55 * under * bulbAt);
    // Satin sheen and a soft specular.
    wax += vec3(1.0, 0.80, 0.85) * (sheen * 0.07 + spec * 0.42) * (0.6 + 0.4 * printMask);
    // Creases where blobs join hold a little shadow.
    wax *= 1.0 - 0.30 * crease * (1.0 - depth * 0.5);

    float cover = smoothstep(1.5 * px, -1.5 * px, d);
    col = mix(col, wax, cover);
  }

  // ---- glass ------------------------------------------------------------
  float hx = abs(p.x) / (0.5 * aspect);
  // Curved-glass falloff toward the sides and a pair of tall highlights.
  col *= mix(1.0, 0.62, smoothstep(0.55, 1.0, hx));
  float s1 = (hx - 0.86) * 26.0;
  float s2 = (hx - 0.93) * 60.0;
  float streak = exp(-s1 * s1) * 0.6 + exp(-s2 * s2) * 0.5;
  float streakSide = p.x < 0.0 ? 1.0 : 0.55;
  col += vec3(0.85, 0.65, 0.95) * streak * streakSide * 0.07 * (0.6 + 0.4 * smoothstep(-0.5, 0.3, p.y));

  // Hat glitter is drawn crisply in Dart; a faint shimmer here.
  col += vec3(1.0, 0.8, 0.7) * uHits.z * 0.012 * vnoise(p * 140.0 + t);

  // Keep every standard uniform live (unused ones must not be dropped).
  col += 1e-6 * (uHits.y + uHits.z + uLevels.x + uLevels.y + uLevels.w + kick + sub + lift + play
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.w + uH.z);

  // Dither against banding in the dark liquid.
  col += (hash(frag + fract(t) * 17.0) - 0.5) / 255.0;
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
