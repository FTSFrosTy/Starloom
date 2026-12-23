#version 460 core
#include <flutter/runtime_effect.glsl>

// Lava Lamp: the whole screen is the inside of a giant lava lamp. Molten
// clay-like wax blobs (a smooth-min SDF field) float in tinted liquid,
// lit by the bulb underneath. The blobs move in Dart (LavaSim) and come in
// as uniforms: uB* = (x, y, radius, heat), uV* = (vx, vy, wobble, seed),
// in "lamp units" (the screen height is 1, y up, origin at the centre).
//
// Round 3: the colours come from the current act (LavaDirector) and a
// camera (zoom, height) can pull back on a drop to show the lamp itself
// (glass, metal cap and base, the dark room) while the liquid swirls.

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
uniform vec4 uBA;
uniform vec4 uBB;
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
uniform vec4 uVA;
uniform vec4 uVB;
uniform vec4 uG;  // bulb glow, heat shift, pool swell, gooeyness
uniform vec4 uH;  // pool wobble, liquid warmth, swell, blob scale
// The act's palette (xyz) with the camera and effects in w.
uniform vec4 uP0; // wax cool;    w: vortex strength
uniform vec4 uP1; // wax hot;     w: camera zoom (1 = the screen is the lamp)
uniform vec4 uP2; // wax molten;  w: camera height
uniform vec4 uP3; // wax white;   w: lamp reveal 0..1
uniform vec4 uQ0; // liquid top;  w: heat shimmer
uniform vec4 uQ1; // liquid mid
uniform vec4 uQ2; // liquid low
uniform vec4 uQ3; // bulb (cool side)
uniform vec4 uQ4; // bulb (hot side)
uniform vec4 uQ5; // rim (cool)
uniform vec4 uQ6; // rim (hot)
uniform vec4 uQ7; // caustics
uniform vec4 uQ8; // far wax A
uniform vec4 uQ9; // far wax B
uniform vec4 uQA; // drop tint (a multiplier)
uniform vec4 uQB; // glass
uniform vec4 uF0; // far wax 0 and 1 centres (x, y, x, y)
uniform vec4 uF1; // far wax 2 and 3 centres
uniform vec4 uF2; // far wax 0..3 vertical squash

out vec4 fragColor;

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

// 1D value noise (half the hashes of vnoise, for the bulb's beams).
float vnoise1(float x, float seed) {
  float i = floor(x);
  float f = fract(x);
  f = f * f * (3.0 - 2.0 * f);
  return mix(hash(vec2(i, seed)), hash(vec2(i + 1.0, seed)), f);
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
  acc(p, uBA, uVA, k, d, dmin, hw, sg, rw);
  acc(p, uBB, uVB, k, d, dmin, hw, sg, rw);
  float wsum = max(hw.w, 1e-5);
  heat = hw.w > 1e-5 ? hw.x / wsum : 0.3;
  lq = hw.yz / wsum;
  crease = clamp((dmin - d.x) / max(k, 1e-4) * 3.0, 0.0, 1.0);
  sgrad = sg.z > 1e-6 ? sg.xy / sg.z : d.yz;
  rad = hw.w > 1e-5 ? rw / wsum : 1.0;
  return d;
}

// Wax colour by heat: the act's cool, hot, molten and white-hot colours.
vec3 waxColor(float h) {
  h = clamp(h, 0.0, 1.6);
  vec3 c = mix(uP0.xyz, uP1.xyz, smoothstep(0.0, 0.45, h));
  c = mix(c, uP2.xyz, smoothstep(0.5, 0.98, h));
  c = mix(c, uP3.xyz, smoothstep(1.02, 1.4, h));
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

// ---- the lamp seen from outside (only while the camera pulls back) --------

// The lamp seen from outside. While the camera pulls back its glass walls,
// cap and base slide in from just off screen (rv = reveal 0..1), so at
// rv = 0 the glass is exactly the screen and nothing outside shows.
float glassBot(float rv) { return -0.5 - 0.25 * (1.0 - rv); }
float glassTop(float rv) { return 0.5 + 0.25 * (1.0 - rv); }

// Half-width of the glass at height y: widest low down, tapering toward
// the cap, a little in at the base.
float glassHW(float y, float A, float rv) {
  float yb = glassBot(rv), yt = glassTop(rv);
  float s = clamp((y - yb) / (yt - yb), 0.0, 1.0);
  float shape = 1.03 - 0.28 * smoothstep(0.3, 1.0, s) - 0.09 * smoothstep(0.3, 0.0, s);
  return A * mix(1.3, shape, rv);
}

// The dark room, the table and the lamp's metal cap and base. Returns the
// colour; `glass` is how much of the pixel is the glass (the inside).
vec3 lampOutside(vec2 p, float A, float rv, float px, vec3 bulbCol, out float glass) {
  float yb = glassBot(rv), yt = glassTop(rv);
  float foot = yb - 0.28, capTop = yt + 0.115;
  float ax = abs(p.x);
  float hw = glassHW(p.y, A, rv);
  glass = smoothstep(px, -px, ax - hw) * smoothstep(yt + px, yt - px, p.y) * smoothstep(yb - px, yb + px, p.y);
  vec3 deep = uQ0.xyz;
  // The wall: near black, lit by the lamp around the glass.
  float gd = max(ax - hw, 0.0) + max(p.y - yt, 0.0) + max(yb - p.y, 0.0) * 0.6;
  vec3 c = deep * 0.5 + bulbCol * (0.16 * exp(-gd * 7.0) + 0.085 * exp(-gd * 1.6));
  // The table the lamp stands on, with the lamp's light pooled on it.
  if (p.y < foot) {
    float dy = foot - p.y;
    float pool = exp(-ax / (A * 1.25) * 1.6) * exp(-dy * 6.0);
    c = deep * 0.3 + bulbCol * 0.20 * pool + vec3(1.0) * 0.03 * exp(-dy / max(px * 2.5, 1e-4)) * exp(-ax / A);
  }
  // Base: a cone widening to the foot.
  float tb = clamp((p.y - foot) / (yb - foot), 0.0, 1.0);
  float bhw = A * mix(1.15, 0.97, tb);
  float mb = smoothstep(px, -px, ax - bhw) * smoothstep(foot - px, foot + px, p.y) * smoothstep(yb + px, yb - px, p.y);
  // Cap: a short cone narrowing up, rounded on top.
  float tc = clamp((p.y - yt) / (capTop - yt), 0.0, 1.0);
  float chw = A * mix(0.77, 0.50, tc) * sqrt(max(1.0 - pow(max(tc - 0.6, 0.0) / 0.4, 2.0) * 0.6, 0.0));
  float mc = smoothstep(px, -px, ax - chw) * smoothstep(yt - px, yt + px, p.y) * smoothstep(capTop + px, capTop - px, p.y);
  float m = max(mb, mc);
  if (m > 0.0) {
    // Brushed metal, shaded as a cylinder, with the room and the bulb in it.
    float nx = p.x / max(p.y < 0.0 ? bhw : chw, 1e-3);
    float cyl = sqrt(max(1.0 - nx * nx, 0.0));
    // Dark polished metal: mostly the dark room, with a crisp window of
    // light on the left, the lamp's own glow on the right, dark edges.
    vec3 metal = mix(vec3(0.012, 0.010, 0.014), vec3(0.075, 0.060, 0.070), cyl);
    float h1 = (nx + 0.46) / 0.075, h2 = (nx + 0.18) / 0.22, h3 = (nx - 0.52) / 0.12;
    metal += vec3(1.0, 0.95, 0.97) * 0.50 * exp(-h1 * h1);
    metal += vec3(0.9, 0.85, 0.9) * 0.05 * exp(-h2 * h2);
    metal += bulbCol * 0.22 * exp(-h3 * h3);
    // The bulb's light leaks onto the base's lip and the cap's underside.
    float lip = p.y < 0.0 ? exp(-(yb - p.y) * 28.0) : exp(-(p.y - yt) * 40.0) * 0.4;
    metal += bulbCol * lip * 0.55;
    c = mix(c, metal, m);
  }
  return c;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float H = max(uSize.y, 1.0);
  float aspect = max(uMisc.z, 0.1);
  float A = 0.5 * aspect;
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
  float zoom = clamp(uP1.w, 0.7, 2.0);
  float reveal = clamp(uP3.w, 0.0, 1.0);

  // Camera: screen -> lamp units.
  vec2 s = vec2((frag.x - 0.5 * uSize.x) / H, 0.5 - frag.y / H);
  vec2 p = s * zoom + vec2(0.0, uP2.w);
  float px = zoom / H;

  vec3 bulbCol = mix(uQ3.xyz, uQ4.xyz, 0.35 + 0.35 * warm);

  // Seen from outside, a wide view's lamp is drawn as a tall, slim lamp
  // (at most 0.27 wide each side of the middle): its glass bends the light
  // like a cylinder, barely squeezing the middle and hard at the sides
  // (LavaDirector.glassX is the inverse).
  float kx = 1.0 + (max(1.0, A / 0.27) - 1.0) * reveal;
  float Ag = A / kx;
  float kc = min(kx, 1.3), ke = kx - kc;

  float inGlass = 1.0;
  vec3 room = vec3(0.0);
  if (reveal > 0.001) {
    float g;
    room = lampOutside(p, Ag, reveal, px, bulbCol * (0.6 + 0.4 * bulb), g);
    inGlass = g;
  }

  vec3 col = room;
  if (inGlass > 0.0) {
    // The liquid swirls into a vortex (on drops): content turns about the
    // middle, most near it. q is where in the lamp this pixel looks.
    float gu = p.x / Ag;
    vec2 q = vec2(Ag * (kc * gu + ke * gu * gu * gu * abs(gu)), p.y);
    float rc = 1.0, rs = 0.0;
    float sw = uP0.w;
    float spiral = 0.0;
    if (sw > 0.001) {
      vec2 d = q - vec2(0.0, -0.02);
      float r2 = dot(d, d);
      float th = sw * 1.6 * exp(-r2 / 0.09);
      // Faint glowing arms winding into the eye of the vortex.
      float arms = 0.5 + 0.5 * cos(3.0 * atan(d.y, d.x) - 16.0 * sqrt(r2) + t * 2.5);
      arms *= arms;
      spiral = arms * arms * sw * exp(-r2 / 0.1) * smoothstep(0.0, 0.05, r2);
      rc = cos(th);
      rs = sin(th);
      q = vec2(0.0, -0.02) + vec2(rc * d.x + rs * d.y, -rs * d.x + rc * d.y);
    }
    // Heat shimmer: the hot liquid over the bulb bends the light.
    float shim = uQ0.w;
    q.x += shim * 0.0032 * sin(q.y * 62.0 - t * 7.0 + q.x * 11.0) * smoothstep(0.4, -0.45, q.y);

    // ---- liquid -----------------------------------------------------------
    float yb = q.y + 0.5; // 0 at the bottom
    vec3 liquid = mix(uQ2.xyz, uQ1.xyz, smoothstep(0.0, 0.45, yb));
    liquid = mix(liquid, uQ0.xyz, smoothstep(0.35, 1.0, yb));
    // The bulb's glow, rising from below the bottom edge.
    vec2 bq = vec2(q.x / (0.55 + 0.35 * aspect), yb + 0.18);
    float bl = exp(-length(bq) * 3.1);
    liquid += bulbCol * bl * 0.42 * bulb;
    // A few broad, soft beams fanning up from the bulb.
    float ang = atan(q.x, yb + 0.35);
    // (The beams sway slowly sideways.)
    float beams = vnoise1(ang * 4.0 + 0.6 * sin(t * 0.05), 3.0) * 0.65 + vnoise1(ang * 9.0 + 4.0 - t * 0.04, 7.0) * 0.35;
    liquid += bulbCol * beams * beams * exp(-yb * 2.4) * 0.10 * bulb;
    // Caustics: strongest low down, warped by the flow.
    float ca = caustic(vec2(q.x, q.y * 0.8), flow * 0.35 + t * 0.15);
    liquid += uQ7.xyz * ca * (0.045 + 0.075 * exp(-yb * 2.0)) * (0.7 + 0.3 * bulb);
    // Out-of-focus wax further back in the lamp: soft, dim, slow.
    // (Their paths are worked out once a frame in Dart: see farWax.)
    vec4 farSoft = vec4(
        smoothstep(0.10, 0.015, length((q - uF0.xy) * vec2(1.0, uF2.x))),
        smoothstep(0.135, 0.02025, length((q - uF0.zw) * vec2(1.0, uF2.y))),
        smoothstep(0.17, 0.0255, length((q - uF1.xy) * vec2(1.0, uF2.z))),
        smoothstep(0.205, 0.03075, length((q - uF1.zw) * vec2(1.0, uF2.w))));
    farSoft *= farSoft;
    // Colour mix per blob (0.5 + 0.5 sin(j * 1.9)) between far wax A and B.
    vec4 farM = vec4(0.5, 0.97315, 0.19407, 0.22466);
    liquid += (uQ8.xyz * dot(farSoft, 1.0 - farM) + uQ9.xyz * dot(farSoft, farM)) * 0.22 * (0.6 + 0.4 * bulb);

    liquid += bulbCol * spiral * 0.10;
    // Warmer tint on drops.
    liquid = mix(liquid, liquid * uQA.xyz, warm * 0.5);

    // ---- wax --------------------------------------------------------------
    float heat;
    vec2 lq;
    float crease;
    vec2 sgrad;
    float rad;
    vec3 fd = field(q, heat, lq, crease, sgrad, rad);
    float d = fd.x;
    heat = clamp(heat + heatShift, 0.0, 1.35);
    vec3 wc = waxColor(heat);

    // Glow of the wax in the liquid around it.
    float od = max(d, 0.0);
    float hotness = 0.35 + 0.65 * smoothstep(0.2, 1.0, heat);
    // (capped short of white-hot: a dim pale glow reads muddy under the scrim)
    vec3 gc = waxColor(min(heat, 0.95));
    liquid += gc * exp(-od * 16.0) * 0.30 * hotness;
    liquid += gc * exp(-od * 60.0) * 0.20 * hotness;

    vec3 ic = liquid;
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
      // join, where the surface is a smooth saddle), turned back by the
      // vortex so the light stays put.
      vec2 sgv = vec2(rc * sgrad.x - rs * sgrad.y, rs * sgrad.x + rc * sgrad.y);
      float gl = length(sgv);
      vec2 gn = gl > 1e-4 ? sgv / gl : vec2(0.0, 1.0);
      vec3 n = normalize(vec3(sgv * slope * 0.9, 1.0));

      // Lights: the bulb from below (wrapped, warm), a soft key from the
      // upper left, the viewer.
      vec3 Lb = normalize(vec3(0.0, -1.0, 0.45));
      vec3 Lk = normalize(vec3(-0.5, 0.6, 0.65));
      float wrapB = clamp((dot(n, Lb) + 0.6) / 1.6, 0.0, 1.0);
      float diffK = max(dot(n, Lk), 0.0);
      float bulbAt = mix(1.25, 0.35, smoothstep(-0.5, 0.45, q.y)) * bulb;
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
      wax += mix(uQ5.xyz, uQ6.xyz, under) * fres * (0.22 + 0.45 * under * bulbAt);
      // Creases where blobs join hold a little shadow.
      wax *= 1.0 - 0.14 * crease * (1.0 - depth * 0.6);

      // Hue-preserving roll-off: hot rims keep their hue instead of
      // clipping toward white-yellow (muddy once the UI's scrim darkens it).
      float mx = max(wax.r, max(wax.g, wax.b));
      if (mx > 0.9) wax *= (0.9 + 0.1 * (1.0 - exp(-(mx - 0.9) * 6.0))) / mx;
      // Satin sheen and a crisp highlight on top.
      wax += mix(vec3(1.0), uQ5.xyz, 0.18) * (sheen * 0.08 + spec * 0.55);
      float cover = smoothstep(1.0 * px, -1.0 * px, d);
      ic = mix(ic, wax, cover);
    }

    // ---- glass ------------------------------------------------------------
    // The walls: the screen's sides, or the glass's curve once the camera
    // has pulled back far enough to see it.
    float wall = A;
    if (reveal > 0.001) {
      wall = mix(A, glassHW(p.y, Ag, reveal), smoothstep(0.0, 0.5, reveal));
      // Seen from outside, the glass's edge catches a thin bright line.
      float edge = max(wall - abs(p.x), 0.0) / max(px, 1e-5);
      ic += uQB.xyz * reveal * (0.22 * exp(-edge * 0.35) + 0.05 * exp(-edge * 0.04));
    }
    float hx = abs(p.x) / wall;
    // Curved-glass falloff toward the sides, and the lamp's glass catching
    // the room: a broad soft band with a crisp line on the left, fainter on
    // the right.
    ic *= mix(1.0, 0.6, smoothstep(0.5, 1.0, hx));
    float sx = p.x / wall;
    float band = smoothstep(-0.97, -0.90, sx) * smoothstep(-0.70, -0.82, sx);
    float lx = (sx + 0.93) * 140.0 * min(aspect, 1.0) / zoom;
    float line = exp(-lx * lx);
    float bandR = smoothstep(0.80, 0.86, sx) * smoothstep(0.95, 0.88, sx);
    float vfade = 0.55 + 0.45 * smoothstep(-0.5, 0.35, p.y);
    ic += uQB.xyz * (band * (0.035 + 0.05 * reveal) + line * (0.02 + 0.10 * reveal) + bandR * (0.02 + 0.03 * reveal)) * vfade;

    // Hat glitter is drawn crisply in Dart; a faint shimmer here.
    ic += uQ7.xyz * uHits.z * 0.010 * vnoise(q * 140.0 + t);
    col = mix(room, ic, inGlass);
  }

  // Keep every standard uniform live (unused ones must not be dropped).
  col += 1e-6 * (uHits.y + uHits.z + uLevels.x + uLevels.y + uLevels.w + kick + sub + lift + play
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.w + uH.z + uQ1.w + uQ2.w);

  // Dither against banding in the dark liquid.
  col += (hash(frag + fract(t) * 17.0) + hash(frag.yx + 3.1 + fract(t * 1.3) * 11.0) - 1.0) / 255.0;
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
