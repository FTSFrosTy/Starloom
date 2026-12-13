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

// Beyond this distance (lamp units) a blob no longer shapes, tints or
// lights a pixel, so it is skipped (see acc).
const float CUT = 0.36;

// One blob as (signed distance, outward gradient): an egg stretched along
// its velocity and squashed by its wobble. The gradient is analytic (the
// transform's transpose applied to the stretched direction), so shading
// needs no extra field samples.
vec3 blobSd(vec2 p, vec4 b, vec4 v) {
  vec2 q = p - b.xy;
  float w = v.z;
  vec2 W = vec2(1.0 / (1.0 + w), 1.0 + w);
  vec2 q1 = q * W;
  vec2 vel = v.xy;
  float sp = length(vel);
  vec2 dir = sp > 1e-4 ? vel / sp : vec2(0.0, 1.0);
  float s = clamp(sp * 2.2, 0.0, 0.32);
  float a = dot(q1, dir);
  vec2 qe = a * dir / (1.0 + s) + (q1 - a * dir) * (1.0 + s * 0.45);
  float L = length(qe);
  vec2 n = L > 1e-5 ? qe / L : vec2(0.0, 1.0);
  float an = dot(n, dir);
  float egg = an * clamp(sp * 5.0, 0.0, 1.0);
  vec2 g = (an * dir / (1.0 + s) + (n - an * dir) * (1.0 + s * 0.45)) * W;
  g /= max(length(g), 1e-4);
  return vec3(L - b.z * (1.0 + 0.13 * egg), g);
}

// Wax pooled on the bottom (melted over the bulb) and a thin cool cap
// stuck to the top, each as (distance, gradient).
vec3 poolBottom(vec2 p) {
  float t = uTime;
  float a1 = p.x * 8.3 + t * 0.45, a2 = p.x * 15.1 - t * 0.7 + 1.3, a3 = p.x * 23.0 + t * 9.0;
  float h = -0.5 + 0.05 + uG.z + 0.011 * sin(a1) + 0.007 * sin(a2) + uH.x * 0.016 * sin(a3);
  float dh = 0.011 * 8.3 * cos(a1) + 0.007 * 15.1 * cos(a2) + uH.x * 0.016 * 23.0 * cos(a3);
  vec2 g = vec2(-dh, 1.0);
  return vec3((p.y - h) * inversesqrt(1.0 + dh * dh), g * inversesqrt(1.0 + dh * dh));
}

vec3 poolTop(vec2 p) {
  float t = uTime;
  float a1 = p.x * 10.7 + t * 0.31, a2 = p.x * 23.0 - t * 0.5;
  float h = 0.5 - 0.018 - 0.008 * sin(a1) - 0.005 * sin(a2);
  float dh = -0.008 * 10.7 * cos(a1) - 0.005 * 23.0 * cos(a2);
  vec2 g = vec2(dh, -1.0);
  return vec3((h - p.y) * inversesqrt(1.0 + dh * dh), g * inversesqrt(1.0 + dh * dh));
}

// A slow, low warp so outlines breathe instead of staying perfect ellipses
// (low frequencies only: it stays graceful and the gradient stays honest).
vec2 warp(vec2 p) {
  float t = uTime;
  return p + 0.008 * vec2(sin(p.y * 9.0 + t * 0.6) + 0.45 * sin(p.y * 17.0 - t * 0.9 + p.x * 5.0),
                          sin(p.x * 8.0 - t * 0.5) + 0.45 * sin(p.x * 19.0 + t * 0.8 - p.y * 4.0));
}

// Smooth union carrying its gradient.
vec3 smin3(vec3 a, vec3 b, float k) {
  // Cubic smooth-min (C2, so joins and near-misses stay round, no cusps).
  float h = max(k - abs(a.x - b.x), 0.0) / k;
  float m = 0.5 * h * h;
  float d = min(a.x, b.x) - h * h * h * k / 6.0;
  vec2 g = a.x < b.x ? mix(a.yz, b.yz, m) : mix(b.yz, a.yz, m);
  return vec3(d, g);
}

// Heat (and texture coords) blend weight: falls off with distance and
// reaches exactly 0 at CUT, so skipping far blobs changes nothing.
float hwt(float s) {
  float x = clamp(s, -0.15, CUT);
  return exp(-x * 9.0) * smoothstep(CUT, CUT * 0.55, x);
}

// Soft-min weight for the shading gradient: the blended gradient is smooth
// across the middle of a join (no ridge where the nearest edge flips).
float gwt(float s) {
  float x = clamp(s, -0.15, CUT);
  return exp(-x * 16.0) * smoothstep(CUT, CUT * 0.55, x);
}

// Adds one blob to the field: distance + gradient, blended heat and
// blob-local coords (for the marbling) and the plain min (for creases).
void acc(vec2 p, vec4 b, vec4 v, float k, inout vec3 d, inout float dmin, inout vec4 hw, inout vec3 sg, inout float rw) {
  // Lower bound of blobSd (the stretch never shrinks space below 0.54x
  // and the egg grows the radius at most 13%): far blobs cost one length.
  if (0.54 * length(p - b.xy) - 1.13 * b.z > CUT) return;
  vec3 s = blobSd(p, b, v);
  d = smin3(d, s, k);
  dmin = min(dmin, s.x);
  float w = hwt(s.x) * step(1e-4, b.z);
  hw += vec4(b.w, (p - b.xy) + vec2(v.w * 7.3, v.w * 3.1), 1.0) * w;
  rw += b.z * w;
  sg += vec3(s.yz, 1.0) * gwt(s.x) * step(1e-4, b.z);
}

vec3 field(vec2 p, out float heat, out vec2 lq, out float crease, out vec2 sgrad, out float rad) {
  p = warp(p);
  float k = uG.w * 1.35;
  vec3 pb = poolBottom(p);
  vec3 pt = poolTop(p);
  vec3 d = pb.x < pt.x ? pb : pt;
  // Clamp far away: any blob skipped is further than CUT.
  if (d.x > CUT) d.x = CUT;
  float dmin = d.x;
  float wb = hwt(pb.x);
  float wt = hwt(pt.x);
  // The pool is hottest right over the bulb.
  float poolHeat = 0.98 - 0.4 * smoothstep(0.1, 0.9, abs(p.x) / max(uMisc.z * 0.5, 0.1));
  vec4 hw = vec4(poolHeat * wb + 0.08 * wt, (p + vec2(3.0, 0.0)) * (wb + wt), wb + wt);
  vec3 sg = vec3(pb.yz, 1.0) * gwt(pb.x) + vec3(pt.yz, 1.0) * gwt(pt.x);
  float rw = (wb + wt) * 0.1;
  acc(p, uB0, uV0, k, d, dmin, hw, sg, rw);
  acc(p, uB1, uV1, k, d, dmin, hw, sg, rw);
  acc(p, uB2, uV2, k, d, dmin, hw, sg, rw);
  acc(p, uB3, uV3, k, d, dmin, hw, sg, rw);
  acc(p, uB4, uV4, k, d, dmin, hw, sg, rw);
  acc(p, uB5, uV5, k, d, dmin, hw, sg, rw);
  acc(p, uB6, uV6, k, d, dmin, hw, sg, rw);
  acc(p, uB7, uV7, k, d, dmin, hw, sg, rw);
  acc(p, uB8, uV8, k, d, dmin, hw, sg, rw);
  acc(p, uB9, uV9, k, d, dmin, hw, sg, rw);
  float wsum = max(hw.w, 1e-5);
  heat = hw.w > 1e-5 ? hw.x / wsum : 0.3;
  lq = hw.yz / wsum;
  crease = clamp((dmin - d.x) / max(k, 1e-4) * 3.0, 0.0, 1.0);
  sgrad = sg.z > 1e-6 ? sg.xy / sg.z : d.yz;
  rad = hw.w > 1e-5 ? rw / wsum : 1.0;
  return d;
}

// Wax colour by heat: cool plum, hot magenta-pink, molten orange, white-gold.
vec3 waxColor(float h) {
  vec3 c0 = vec3(0.34, 0.035, 0.26);
  vec3 c1 = vec3(0.86, 0.10, 0.40);
  vec3 c2 = vec3(1.00, 0.36, 0.17);
  vec3 c3 = vec3(1.00, 0.60, 0.36);
  h = clamp(h, 0.0, 1.6);
  vec3 c = mix(c0, c1, smoothstep(0.0, 0.45, h));
  c = mix(c, c2, smoothstep(0.5, 0.98, h));
  c = mix(c, c3, smoothstep(1.02, 1.4, h));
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
  float scale = clamp(uH.w, 1.0, 2.0);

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
  // A few broad, soft beams fanning up from the bulb.
  float ang = atan(p.x, yb + 0.35);
  float beams = vnoise(vec2(ang * 4.0, t * 0.08)) * 0.65 + vnoise(vec2(ang * 9.0 + 4.0, -t * 0.12)) * 0.35;
  liquid += bulbCol * beams * beams * exp(-yb * 2.4) * 0.10 * bulb;
  // Caustics: strongest low down, warped by the flow.
  float ca = caustic(vec2(p.x, p.y * 0.8), flow * 0.35 + t * 0.15);
  liquid += vec3(1.0, 0.45, 0.55) * ca * (0.045 + 0.075 * exp(-yb * 2.0)) * (0.7 + 0.3 * bulb);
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
  vec2 sgrad;
  float rad;
  vec3 fd = field(p, heat, lq, crease, sgrad, rad);
  float d = fd.x;
  vec2 g = fd.yz;
  heat = clamp(heat + heatShift, 0.0, 1.35);
  vec3 wc = waxColor(heat);

  // Glow of the wax in the liquid around it.
  float od = max(d, 0.0);
  float hotness = 0.35 + 0.65 * smoothstep(0.2, 1.0, heat);
  // (capped short of gold: a dim gold glow reads olive under the scrim)
  vec3 gc = waxColor(min(heat, 0.95));
  liquid += gc * exp(-od * 16.0) * 0.30 * hotness;
  liquid += gc * exp(-od * 60.0) * 0.20 * hotness;

  vec3 col = liquid;
  float px = 1.0 / H;
  if (d < 2.0 * px) {
    // A dome over the outline: steep at the rim, flat inside. Its slope
    // comes straight from the field's gradient.
    // The dome reaches its flat top before the middle of even a small
    // blob, so its slope (and highlight) is smooth through the centre.
    float R = min(0.09 * scale, 0.9 * rad);
    float depth = clamp(-d / R, 0.0, 1.0);
    float u = 1.0 - depth;
    float slope = u * inversesqrt(max(1.0 - u * u, 0.035));
    // Shade with the soft gradient (shorter than 1 in the middle of a
    // join, where the surface is a smooth saddle).
    vec2 sgv = sgrad;
    float gl = length(sgv);
    vec2 gn = gl > 1e-4 ? sgv / gl : vec2(0.0, 1.0);
    vec3 n = normalize(vec3(sgv * slope * 0.9, 1.0));


    // Lights: the bulb from below (wrapped, warm), a soft key from the
    // upper left, the viewer.
    vec3 Lb = normalize(vec3(0.0, -1.0, 0.45));
    vec3 Lk = normalize(vec3(-0.5, 0.6, 0.65));
    float wrapB = clamp((dot(n, Lb) + 0.6) / 1.6, 0.0, 1.0);
    float diffK = max(dot(n, Lk), 0.0);
    float bulbAt = mix(1.25, 0.35, smoothstep(-0.5, 0.45, p.y)) * bulb;
    vec3 Hk = normalize(Lk + vec3(0.0, 0.0, 1.0));
    float nh = max(dot(n, Hk), 0.0);
    float spec = pow(nh, 48.0);
    float sheen = pow(nh, 7.0);
    float fres = pow(1.0 - clamp(n.z, 0.0, 1.0), 2.4);
    float under = clamp(-gn.y * 0.5 + 0.5, 0.0, 1.0);

    // Translucent wax: the body is rich and a little dense in the middle;
    // light from the bulb comes through the thin rim, hotter and brighter,
    // most on the side facing the bulb.
    vec3 hotC = waxColor(min(heat + 0.3, 1.12));
    vec3 wax = wc * (0.20 + 0.30 * diffK);
    wax += wc * wrapB * bulbAt * 0.62;
    wax += wc * (0.16 + 0.50 * heat) * (0.30 + 0.70 * depth) * 0.55;
    float thin = exp(-depth * 3.2);
    wax += hotC * thin * (0.18 + 0.55 * under * bulbAt) * hotness;
    // The liquid's caustic web plays over the wax too.
    wax += hotC * ca * (0.10 + 0.12 * heat) * (0.4 + 0.6 * depth);
    // Rim light and a cool fresnel edge.
    wax += mix(vec3(1.0, 0.32, 0.58), vec3(1.0, 0.58, 0.26), under) * fres * (0.22 + 0.45 * under * bulbAt);
    // Creases where blobs join hold a little shadow.
    wax *= 1.0 - 0.14 * crease * (1.0 - depth * 0.6);

    // Hue-preserving roll-off: hot rims stay orange instead of clipping
    // to yellow (which reads olive once the UI's scrim darkens it).
    float mx = max(wax.r, max(wax.g, wax.b));
    if (mx > 0.9) wax *= (0.9 + 0.1 * (1.0 - exp(-(mx - 0.9) * 6.0))) / mx;
    // Satin sheen and a crisp highlight on top.
    wax += vec3(1.0, 0.82, 0.88) * (sheen * 0.08 + spec * 0.55);
    float cover = smoothstep(1.0 * px, -1.0 * px, d);
    col = mix(col, wax, cover);
  }

  // ---- glass ------------------------------------------------------------
  float hx = abs(p.x) / (0.5 * aspect);
  // Curved-glass falloff toward the sides, and the lamp's glass catching
  // the room: a broad soft band with a crisp line on the left, fainter on
  // the right.
  col *= mix(1.0, 0.6, smoothstep(0.5, 1.0, hx));
  float sx = p.x / (0.5 * aspect);
  float band = smoothstep(-0.97, -0.90, sx) * smoothstep(-0.70, -0.82, sx);
  float lx = (sx + 0.93) * 140.0 * min(aspect, 1.0);
  float line = exp(-lx * lx);
  float bandR = smoothstep(0.80, 0.86, sx) * smoothstep(0.95, 0.88, sx);
  float vfade = 0.55 + 0.45 * smoothstep(-0.5, 0.35, p.y);
  col += vec3(0.85, 0.68, 0.98) * (band * 0.035 + line * 0.02 + bandR * 0.02) * vfade;

  // Hat glitter is drawn crisply in Dart; a faint shimmer here.
  col += vec3(1.0, 0.8, 0.7) * uHits.z * 0.010 * vnoise(p * 140.0 + t);

  // Keep every standard uniform live (unused ones must not be dropped).
  col += 1e-6 * (uHits.y + uHits.z + uLevels.x + uLevels.y + uLevels.w + kick + sub + lift + play
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.w + uH.z);

  // Dither against banding in the dark liquid.
  col += (hash(frag + fract(t) * 17.0) + hash(frag.yx + 3.1 + fract(t * 1.3) * 11.0) - 1.0) / 255.0;
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
