#version 460 core
#include <flutter/runtime_effect.glsl>

// Festival of Lights: a silver and brass hanukkiah on a table of dark
// polished stone, in front of a stone archway that opens on the night.
//
// How it stays cheap enough to run sharp:
// * Everything that never moves (stone blocks, sky, city, table veins) is
//   drawn once per size by this same shader (uMode 1 and 2) into two
//   pictures: colour, and relief (normals; in the sky: stars).
// * The hanukkiah is not marched. Its arms are tubes along concentric
//   ellipses and its stem and cups are turned on a lathe, so the surface
//   normal of every pixel is a formula, and each pixel meets only the one
//   arm and the one cup nearest to it. Only the foot and the dreidels are
//   marched, each inside its own small circle.
// * The table mirrors by looking the same things up from below: a pixel is
//   either the thing or its reflection, so nothing is worked out twice.
//
// Lengths are in candle gaps: the distance between two neighbouring
// candles is 1. The origin is where the foot stands; y goes up.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo; // bands 0..3 (deep bass first)
uniform vec4 uBandsHi; // bands 4..7
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uMap;   // foot x, foot y (pixels), pixels per unit, 0
uniform vec4 uRoom;  // table's far edge, arch half width, arch spring height, how tall the mirror shows things
uniform vec4 uMode;  // 0 live, 1 bake colour, 2 bake relief, 3 bake coins; light gain; star boost; breeze
uniform vec4 uPond;  // ring front, ring height, 808 ripple, glint sweep x
uniform vec4 uGlint; // glint strength, 0, 0, 0
uniform vec4 uF0;    // flames: height, lean, brightness, ember. 0 is the shamash,
uniform vec4 uF1;    // 1..8 run from left to right.
uniform vec4 uF2;
uniform vec4 uF3;
uniform vec4 uF4;
uniform vec4 uF5;
uniform vec4 uF6;
uniform vec4 uF7;
uniform vec4 uF8;
uniform vec4 uLeft;  // light of the four left candles: x, y, power
uniform vec4 uRight; // and of the four right ones
uniform vec4 uD0;    // dreidels: x, y of the point under it, lift, size
uniform vec4 uA0;    // body's x axis, spin blur
uniform vec4 uB0;    // body's long axis, glow
uniform vec4 uD1;
uniform vec4 uA1;
uniform vec4 uB1;
uniform vec4 uD2;
uniform vec4 uA2;
uniform vec4 uB2;
uniform vec4 uD3;
uniform vec4 uA3;
uniform vec4 uB3;
uniform vec4 uStory; // ring of light: radius, strength; how blue the night; glow
uniform vec4 uHand;  // warm light round the hand: x, y, strength, 0

uniform sampler2D uWall;   // baked colour
uniform sampler2D uRelief; // baked normals / stars
uniform sampler2D uGlyph;  // nun, gimel, hei, shin

out vec4 fragColor;

const float SA = 0.28;  // the camera looks down this much (sine)
const float CA = 0.96;
const float YC = 3.6;   // where the arms end
const float K = 0.62;   // how flat the arms' curves are
const float ROW = 5.02;  // where the eight flames sit
const float TOP = 6.0;  // where the shamash's flame sits

const vec3 WARM = vec3(1.0, 0.60, 0.24);

float hash1(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash1(i), hash1(i + vec2(1.0, 0.0)), f.x),
             mix(hash1(i + vec2(0.0, 1.0)), hash1(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
  float s = 0.0, a = 0.5;
  for (int i = 0; i < 5; i++) {
    s += a * noise(p);
    p = mat2(1.6, 1.2, -1.2, 1.6) * p + 7.3;
    a *= 0.5;
  }
  return s;
}

float sq(float x) { return x * x; }

// ---- the parts that are baked -------------------------------------------

// Signed distance to the arch's opening (negative inside).
float archD(vec2 p) {
  float y = p.y - uRoom.z;
  return y < 0.0 ? abs(p.x) - uRoom.y : length(vec2(p.x, y)) - uRoom.y;
}

const float REVEAL = 0.85; // how much of the wall's thickness shows
const float RING = 1.55;   // the ring of wedge stones round the opening

// A block with pillowed edges: q in the block (0..1), size in units.
float pillow(vec2 q, vec2 size, float r) {
  vec2 e = min(q, 1.0 - q) * size;
  float d = min(e.x, e.y);
  vec2 c = clamp(1.0 - e / r, 0.0, 1.0);
  float round_ = clamp(1.0 - length(c), 0.0, 1.0);
  return d < 0.0 ? 0.0 : mix(round_, sqrt(round_ * (2.0 - round_)), 0.75) * smoothstep(0.0, 0.22, round_);
}

// The wall's height at p, and the block it belongs to.
float wallH(vec2 p, out vec2 id) {
  float d = archD(p);
  float y = p.y - uRoom.z;
  float h;
  vec2 warp = vec2(noise(p * 1.3), noise(p * 1.3 + 9.0)) * 0.05;
  if (d < RING) {
    // Wedge stones over the arch, quoins down its sides.
    float along, len;
    if (y < 0.0) {
      along = -y / 1.45;
      len = 1.45;
      id = vec2(floor(along) + 40.0, sign(p.x) * 3.0 + (d < 0.0 ? 50.0 : 0.0));
    } else {
      float n = floor(uRoom.y * 1.5708 / 1.3) + 0.5;
      float a = atan(abs(p.x), max(y, 1e-3)) / 1.5708 * n + 0.5;
      along = a;
      len = 1.3;
      id = vec2(floor(a), floor(a) < 0.5 ? 0.0 : sign(p.x) * 3.0 + (d < 0.0 ? 50.0 : 0.0));
    }
    float across = d < 0.0 ? (d + REVEAL) / REVEAL : d / RING;
    float wide = d < 0.0 ? REVEAL : RING;
    h = pillow(vec2(fract(along + (warp.x - 0.025) * 0.25), clamp(across, 0.0, 1.0)), vec2(len, wide), 0.13);
    h = h * 0.085 + 0.08 * smoothstep(0.0, 0.10, d);
  } else {
    // Coursed blocks.
    vec2 q = p + warp;
    float row = floor(q.y / 1.25);
    float w = 2.3 + 0.7 * hash1(vec2(row, 3.0));
    float x = q.x / w + hash1(vec2(row, 7.0)) * 3.0;
    id = vec2(floor(x), row);
    // Some blocks are split in two.
    float fx = fract(x);
    float bw = w;
    if (hash1(id + 5.0) > 0.62) {
      float c = 0.35 + 0.3 * hash1(id + 9.0);
      if (fx < c) { fx = fx / c; bw = w * c; }
      else { fx = (fx - c) / (1.0 - c); bw = w * (1.0 - c); id.x += 0.5; }
    }
    h = pillow(vec2(fx, fract(q.y / 1.25)), vec2(bw, 1.25), 0.12) * 0.070;
    h += 0.03 * (hash1(id + 2.0) - 0.5);
    // The ring stands a little proud of the wall.
    h *= smoothstep(RING, RING + 0.10, d);
  }
  // Hand-dressed limestone: chisel marks and pits.
  float r = hash1(id + 1.0) * 6.28;
  vec2 dq = mat2(cos(r), sin(r), -sin(r), cos(r)) * p;
  h += 0.030 * (fbm(p * 2.6 + id * 3.0) - 0.5) + 0.016 * (noise(vec2(dq.x * 11.0, dq.y * 3.0)) - 0.5);
  float pit = noise(p * 9.0 + id);
  h -= 0.012 * pit * pit;
  return h;
}

vec3 nightSky(vec2 p) {
  float y = clamp((p.y - uRoom.x) / (uRoom.z + uRoom.y - uRoom.x), 0.0, 1.0);
  vec3 c = mix(vec3(0.105, 0.175, 0.42), vec3(0.030, 0.062, 0.215), smoothstep(0.0, 0.5, y));
  c = mix(c, vec3(0.012, 0.024, 0.105), smoothstep(0.35, 1.0, y));
  // Thin high cloud.
  float cl = fbm(p * vec2(0.22, 0.55) + 3.0) * fbm(p * vec2(0.5, 0.9) + 11.0);
  c += vec3(0.05, 0.075, 0.16) * smoothstep(0.16, 0.5, cl) * (1.0 - 0.6 * y);
  // The town's own glow on the air above it.
  c += vec3(0.20, 0.115, 0.055) * exp(-max(p.y - uRoom.x - 1.4, 0.0) * 0.75) * 0.55;
  return c;
}

// Flat roofs and a few domes stacked up a hill, a little out of focus.
vec3 town(vec2 p, vec3 c) {
  for (int l = 0; l < 5; l++) {
    float fl = float(l);
    float w = 1.05 + 0.17 * fl;
    float x = p.x / w + fl * 7.31;
    float ci = floor(x);
    float hill = uRoom.x + 2.55 - fl * 0.50 + 0.42 * sin(p.x * 0.31 + fl * 1.3 + 0.6) + 0.16 * sin(p.x * 0.77 + fl * 2.0);
    float best = hill - 0.25 - p.y;
    float mine = 0.5;
    for (int n = -1; n <= 1; n++) {
      float cc = ci + float(n);
      float r = hash1(vec2(cc, fl + 11.0));
      float half_ = 0.34 + 0.24 * hash1(vec2(cc, fl + 21.0));
      float top = hill + (r - 0.45) * 0.62;
      float hx = half_ - abs(x - cc - 0.5);
      float d = min(top - p.y, hx * w);
      if (hash1(vec2(cc, fl + 31.0)) > 0.74) {
        d = max(d, 0.62 * half_ * w - length(vec2((x - cc - 0.5) * w, (p.y - top) * 0.92)));
      }
      if (d > best) { best = d; mine = r; }
    }
    float soft = 0.035 + 0.016 * fl;
    float m = smoothstep(-soft, soft, best);
    // Far roofs melt into the sky; near ones are dark, their walls washed
    // by the lamps in the lanes between.
    vec3 house = mix(vec3(0.075, 0.095, 0.21), vec3(0.018, 0.024, 0.062), fl / 4.0) * (0.75 + 0.5 * mine);
    float lane = noise(vec2(p.x * 0.9 + fl * 5.0, fl * 3.0));
    house += vec3(0.46, 0.230, 0.075) * exp(-max(p.y - hill + 0.75, 0.0) * 2.6) * lane * lane * (0.75 - 0.08 * fl);
    // Moonless sky on the roofs' edges.
    house += vec3(0.016, 0.022, 0.045) * smoothstep(0.16, 0.0, best) * (1.0 - 0.15 * fl);
    c = mix(c, house, m);
    // Windows and lamps, as soft discs.
    float gs = 0.36 + 0.055 * fl;
    vec2 g = floor(p / gs);
    vec3 glow = vec3(0.0);
    for (int gy = -1; gy <= 1; gy++) {
      for (int gx = -1; gx <= 1; gx++) {
        vec2 k = g + vec2(float(gx), float(gy)) + fl * 17.0;
        float r = hash1(k);
        if (r < 0.42) continue;
        vec2 at = (g + vec2(float(gx), float(gy)) + 0.25 + 0.5 * vec2(hash1(k + 3.0), hash1(k + 6.0))) * gs;
        if (at.y > hill - 0.14 || at.y < hill - 1.05) continue;
        float rad = 0.045 + 0.030 * fl * hash1(k + 8.0) + 0.012 * fl;
        float dd = length(p - at);
        float disc = smoothstep(rad + 0.012, rad - 0.022, dd) * (0.60 + 0.40 * smoothstep(rad * 0.3, rad, dd));
        float t = hash1(k + 12.0);
        vec3 tint = t < 0.74 ? vec3(1.0, 0.62, 0.25) : (t < 0.9 ? vec3(1.0, 0.86, 0.64) : vec3(0.42, 0.64, 1.0));
        float amp = 0.20 + 1.15 * sq(sq(hash1(k + 21.0)));
        glow += tint * (disc * amp + 0.10 * amp * exp(-dd * dd / (rad * rad * 5.0)));
      }
    }
    c += glow * (1.0 - 0.10 * fl);
  }
  return c;
}

// Dark marble: near-black blue with smoky clouds and fine silver veins.
vec3 marble(vec2 g) {
  vec2 q = g * 0.32;
  vec2 w = vec2(fbm(q + 2.0), fbm(q + 8.0));
  float cloud = fbm(q * 1.7 + w * 2.0);
  float v = abs(fbm(q * 1.1 + w * 1.5 + 4.0) - 0.47);
  float v2 = abs(fbm(q * 2.6 + w * 2.2 + 14.0) - 0.5);
  vec3 c = mix(vec3(0.030, 0.036, 0.062), vec3(0.085, 0.100, 0.150), smoothstep(0.25, 0.75, cloud));
  c += vec3(0.42, 0.46, 0.56) * (1.0 - smoothstep(0.0, 0.030, v)) * 0.22 * smoothstep(0.35, 0.7, w.x + 0.15);
  c += vec3(0.50, 0.40, 0.26) * (1.0 - smoothstep(0.0, 0.024, v2)) * 0.12 * smoothstep(0.4, 0.65, w.y);
  return c;
}

vec4 bakeColour(vec2 p) {
  if (p.y < uRoom.x) {
    return vec4(marble(vec2(p.x, -p.y / SA)), 1.0);
  }
  float d = archD(p);
  vec2 id;
  if (d < -REVEAL) {
    return vec4(town(p, nightSky(p)), 1.0);
  }
  wallH(p, id);
  float r = hash1(id + 4.0), r2 = hash1(id + 14.0);
  vec3 c = mix(vec3(0.60, 0.52, 0.42), vec3(0.76, 0.69, 0.58), r);
  c = mix(c, vec3(0.72, 0.60, 0.48), 0.6 * step(0.72, r2));
  c *= 0.78 + 0.44 * fbm(p * 1.7 + id * 2.0);
  c *= 0.88 + 0.24 * noise(p * 14.0);
  return vec4(c, 1.0);
}

// Wall: normal x, normal y, ambient occlusion. Sky (blue below 0.2):
// star brightness, star phase.
vec4 bakeRelief(vec2 p) {
  if (p.y < uRoom.x) return vec4(0.5, 0.5, 1.0, 1.0);
  float d = archD(p);
  if (d < -REVEAL) {
    float s = 0.0, ph = 0.0;
    float hi = smoothstep(uRoom.x + 3.2, uRoom.x + 6.0, p.y);
    float px = 1.0 / uMap.z;
    for (int l = 0; l < 3; l++) {
      float fl = float(l);
      float gs = 0.62 + 0.75 * fl;
      vec2 g = floor(p / gs);
      float r = hash1(g + fl * 41.0);
      if (r > 0.55 + 0.08 * fl) {
        vec2 at = (g + 0.2 + 0.6 * vec2(hash1(g + 5.0 + fl), hash1(g + 15.0 + fl))) * gs;
        float dd = length(p - at);
        float rad = max(px * 0.75, 0.014 + 0.012 * fl);
        float mag = 0.25 + 0.25 * fl + 0.35 * hash1(g + 25.0);
        float b = mag * exp(-sq(dd / rad)) + 0.12 * fl * exp(-dd / (rad * 3.0));
        if (b > s) { s = b; ph = hash1(g + 35.0); }
      }
    }
    return vec4(min(s * hi, 1.0), ph, 0.0, 1.0);
  }
  vec2 id, id2;
  float e = max(0.014, 1.0 / uMap.z);
  float h = wallH(p, id);
  float hx = wallH(p + vec2(e, 0.0), id2), hy = wallH(p + vec2(0.0, e), id2);
  vec3 n = vec3(-(hx - h) / e, -(hy - h) / e, 1.0);
  if (d < 0.0) {
    // The wall's thickness faces the middle of the opening.
    vec2 in_ = p.y < uRoom.z ? vec2(-sign(p.x), 0.0) : -normalize(vec2(p.x, p.y - uRoom.z));
    n = vec3(in_ * 1.6, 0.0) + n * 0.75;
  }
  n = normalize(n);
  float ao = smoothstep(-0.01, 0.055, h) * 0.65 + 0.35;
  ao *= 0.6 + 0.4 * smoothstep(0.0, 1.2, p.y - uRoom.x);
  if (d < 0.0) ao *= 0.55 + 0.45 * smoothstep(-REVEAL, -REVEAL * 0.2, d);
  return vec4(n.xy * 0.5 + 0.5, 0.3 + 0.7 * ao, 1.0);
}

// ---- light ----------------------------------------------------------------

// One candle's light on a point: x is diffuse, y is the mirror glint.
vec2 lamp(vec3 P, vec3 n, vec3 r, float x, float y, vec4 F) {
  vec3 L = vec3(x + F.y * 0.5, y + F.x * 0.45, 0.0) - P;
  float d2 = dot(L, L) + 1e-3;
  L *= inversesqrt(d2);
  float a = F.x * F.z / (0.7 + 0.45 * d2);
  float s = max(dot(r, L), 0.0);
  s *= s; s *= s; s *= s;
  return a * vec2(max(dot(n, L) * 0.8 + 0.2, 0.0), s * 0.35 + s * s * s * s * 3.2);
}

vec2 lamps(vec3 P, vec3 n, vec3 r) {
  vec2 s = lamp(P, n, r, 0.0, TOP, uF0);
  s += lamp(P, n, r, -4.0, ROW, uF1) + lamp(P, n, r, -3.0, ROW, uF2);
  s += lamp(P, n, r, -2.0, ROW, uF3) + lamp(P, n, r, -1.0, ROW, uF4);
  s += lamp(P, n, r, 1.0, ROW, uF5) + lamp(P, n, r, 2.0, ROW, uF6);
  s += lamp(P, n, r, 3.0, ROW, uF7) + lamp(P, n, r, 4.0, ROW, uF8);
  return s;
}

// The same with the eight gathered into two, for bigger, duller things.
float pool(vec3 P, vec3 n) {
  vec3 a = vec3(uLeft.xy, 0.0) - P, b = vec3(uRight.xy, 0.0) - P, c = vec3(uF0.y * 0.5, TOP + 0.4, 0.0) - P;
  float da = dot(a, a), db = dot(b, b), dc = dot(c, c);
  float s = uLeft.z * max(dot(n, a), 0.0) * inversesqrt(da) / (3.0 + da);
  s += uRight.z * max(dot(n, b), 0.0) * inversesqrt(db) / (3.0 + db);
  s += uF0.x * uF0.z * max(dot(n, c), 0.0) * inversesqrt(dc) / (3.0 + dc);
  return s;
}

// On the walls: a softer fall-off, as the light fills the room.
float roomLight(vec3 P, vec3 n) {
  vec3 a = vec3(uLeft.xy, 0.0) - P, b = vec3(uRight.xy, 0.0) - P;
  float da = dot(a, a), db = dot(b, b);
  float s = uLeft.z * max(dot(n, a) * inversesqrt(da) + 0.06, 0.0) / (16.0 + da);
  s += uRight.z * max(dot(n, b) * inversesqrt(db) + 0.06, 0.0) / (16.0 + db);
  return s * 11.0;
}

// What polished things see of the room, looking along r.
vec3 roomSeen(vec3 r, float gain) {
  // The viewer's side: a dark room with a tall, cool window high to the left.
  vec3 c = mix(vec3(0.020, 0.024, 0.045), vec3(0.055, 0.080, 0.16), smoothstep(-0.2, 0.9, r.y));
  float win = smoothstep(0.10, 0.16, r.y) * smoothstep(0.78, 0.70, r.y) * smoothstep(0.50, 0.42, abs(r.x + 0.42 + 0.2 * r.y) * 1.6);
  c += vec3(0.42, 0.56, 0.86) * win * smoothstep(0.0, 0.3, r.z) * 0.50;
  // The table below, lit by the candles, with a dark line at its edge.
  c += vec3(0.50, 0.27, 0.10) * gain * smoothstep(0.02, -0.35, r.y) * (0.45 + 0.55 * smoothstep(-1.0, -0.2, r.y)) * (0.30 + 0.70 * exp(-2.6 * sq(r.x + 0.12)));
  // Overhead: the glow of the flames themselves.
  c += vec3(0.42, 0.24, 0.095) * gain * smoothstep(0.62, 0.98, r.y);
  // Behind: the blue night through the arch.
  c += vec3(0.10, 0.19, 0.46) * smoothstep(0.1, -0.6, r.z) * smoothstep(-0.5, 0.2, r.y) * 1.2;
  return c;
}

const vec3 SILVER = vec3(0.93, 0.91, 0.90);
const vec3 BRASS = vec3(1.0, 0.70, 0.33);

vec3 metal(vec3 P, vec3 n, vec3 tint, float ao) {
  vec3 r = vec3(2.0 * n.z * n.x, 2.0 * n.z * n.y, 2.0 * n.z * n.z - 1.0);
  vec2 l = lamps(P, n, r);
  float gain = uMode.y;
  float f = sq(sq(1.0 - max(n.z, 0.0)));
  vec3 t = mix(tint, vec3(1.0), f * 0.6);
  // Old metal: the polish has worn cloudy in places.
  float worn = 0.72 + 0.28 * sin(P.x * 5.3 + 2.0 * sin(P.y * 4.1)) * sin(P.y * 6.7 + P.x * 1.7);
  vec3 c = roomSeen(r, gain) * (0.8 + 0.2 * worn) * 1.5;
  c += WARM * vec3(1.0, 1.08, 1.25) * (l.x * 0.42 + l.y * 1.15 * worn);
  // Snares send a glint along the metal.
  float g = P.x + 0.35 * P.y - uPond.w;
  c += vec3(1.0, 0.93, 0.80) * uGlint.x * exp(-g * g * 3.0) * (0.12 + 1.6 * sq(max(n.y * 0.5 + n.z * 0.75 - n.x * 0.35, 0.0)));
  return c * t * ao;
}

// ---- the hanukkiah --------------------------------------------------------

// Radius of a cup at height t over its foot.
float cupR(float t) {
  return 0.075 + 0.20 * smoothstep(0.02, 0.36, t) * smoothstep(-0.2, 0.36, t) + 0.075 * exp(-sq((t - 0.02) / 0.055))
       + 0.060 * exp(-sq((t - 0.405) / 0.050));
}

// Radius of the stem at height y: a knop where each pair of arms leaves it.
float stemR(float y) {
  float k = (YC - y) / K;           // 1..4 at the joints
  float d = (k - clamp(floor(k + 0.5), 1.0, 4.0)) * K;
  float r = 0.105 + 0.03 * smoothstep(3.4, 1.0, y);
  r = max(r, sqrt(max(0.0676 - d * d * 1.6, 0.0)));
  r += 0.075 * exp(-sq((abs(d) - 0.245) / 0.030));
  // A longer turned piece between the last arms and the shamash.
  float u = y - 3.86;
  r = max(r, 0.105 + 0.13 * exp(-sq(u / 0.20)) + 0.05 * exp(-sq((u - 0.34) / 0.035)) + 0.05 * exp(-sq((u + 0.34) / 0.035)));
  return y > 4.58 ? cupR(y - 4.60) : r;
}

float lathe(float y, float column) { return column > 0.5 ? stemR(y) : cupR(y - YC); }

float footR(float y) {
  float r = 0.135 + 1.02 * exp(-max(y - 0.20, 0.0) * 4.6);
  r += 0.10 * exp(-sq((y - 0.70) / 0.05));
  r = max(r, 1.30 * step(y, 0.20) - 0.09 * smoothstep(0.13, 0.20, y));
  r = max(r, (1.46 - 0.10 * sq(clamp((y - 0.05) / 0.05, -1.0, 1.0))) * step(y, 0.10));
  return r;
}

void over(inout vec4 c, vec3 top, float a) {
  c.rgb = mix(c.rgb, top, a);
  c.a = c.a + a * (1.0 - c.a);
}

vec4 flameOf(float i) {
  vec4 a = i < 1.5 ? (i < 0.5 ? uF0 : uF1) : (i < 2.5 ? uF2 : uF3);
  vec4 b = i < 5.5 ? (i < 4.5 ? uF4 : uF5) : (i < 6.5 ? uF6 : (i < 7.5 ? uF7 : uF8));
  return i < 3.5 ? a : b;
}

// The hanukkiah at q (its own picture plane); sg is -1 in the reflection.
vec4 hanukkiah(vec2 q, float sg) {
  vec4 c = vec4(0.0);
  float px = uMap.z;
  float ax = abs(q.x), sx = q.x < 0.0 ? -1.0 : 1.0;
  if (ax > 4.6 || q.y < -0.6 || q.y > TOP + 0.1) return c;
  float detail = smoothstep(14.0, 30.0, px);

  // Arms: the nearest of the four curves.
  if (q.y < YC + 0.1) {
    float yy = min(q.y - YC, 0.0);
    float rho = length(vec2(ax, yy / K));
    float i = clamp(floor(rho + 0.5), 1.0, 4.0);
    vec2 e = vec2(ax, yy);
    vec2 g = vec2(e.x, e.y / (K * K)) / (i * i);
    float k0 = rho / i, k1 = max(length(g), 1e-4);
    float d = k0 * (k0 - 1.0) / k1;
    vec2 out2 = g / k1;
    float rt = 0.098 - 0.006 * i;
    float cov = clamp((rt - abs(d)) * px + 0.5, 0.0, 1.0);
    if (cov > 0.0) {
      float u = clamp(d / rt, -1.0, 1.0);
      float nz = sqrt(max(1.0 - u * u, 0.0));
      vec3 n = vec3(out2 * u, nz);
      // A twisted rope: the wire winds round as it runs along the arm.
      float along = atan(e.x, -e.y / K) * i * 0.86;
      float tw = along * 17.0 + asin(u) * 1.15;
      vec2 tang = vec2(-out2.y, out2.x);
      float groove = 0.5 + 0.5 * cos(tw);
      n.xy += tang * sin(tw) * 0.55 * detail * nz;
      n = normalize(n);
      n.x *= sx;
      float ao = (0.62 + 0.38 * mix(1.0, groove, detail)) * smoothstep(0.05, 0.30, ax);
      over(c, metal(vec3(q, nz * rt), n, SILVER, ao), cov);
    }
    // A brass bead half way up each arm, between two thin collars.
    float th = 0.86;
    vec2 at = i * vec2(sin(th), -K * cos(th));
    vec2 bd = e - at;
    vec2 tg = normalize(vec2(cos(th), K * sin(th)));
    vec2 lb = vec2(dot(bd, tg), dot(bd, vec2(tg.y, -tg.x)));
    float br = 0.185;
    float col = length(max(abs(vec2(abs(lb.x) - 0.215, lb.y)) - vec2(0.004, 0.085), 0.0)) - 0.030;
    float cc = clamp(-col * px + 0.5, 0.0, 1.0);
    if (cc > 0.0) {
      float u = clamp(lb.y / 0.135, -1.0, 1.0);
      vec3 n = normalize(vec3(vec2(tg.y, -tg.x) * u, sqrt(max(1.0 - u * u, 0.05))));
      n.x *= sx;
      over(c, metal(vec3(q, 0.1), n, BRASS, 0.9), cc);
    }
    float bl = length(lb * vec2(1.12, 1.0));
    float ba = clamp((br - bl) * px + 0.5, 0.0, 1.0);
    if (ba > 0.0) {
      vec2 u = bd / br;
      float z2 = max(1.0 - dot(u, u), 0.0);
      vec3 n = vec3(u, sqrt(z2));
      // Lobed like a pomegranate.
      float lobe = atan(lb.y, n.z * br) * 6.0;
      n.xy += vec2(tg.y, -tg.x) * sin(lobe) * 0.20 * detail;
      n = normalize(n);
      n.x *= sx;
      over(c, metal(vec3(q, n.z * br), n, BRASS, 0.8 + 0.2 * cos(lobe) * detail), ba);
    }
  }

  // Candles stand behind their cup's rim.
  float ci = clamp(floor(ax + 0.5), 0.0, 4.0);
  float cx = ax - ci;
  float base = ci < 0.5 ? TOP : ROW;
  vec4 F = flameOf(ci < 0.5 ? 0.0 : (sx < 0.0 ? 5.0 - ci : 4.0 + ci));
  float lit = F.x * F.z;
  const float WR = 0.152;
  float wy = base - 0.09 - q.y;
  if (abs(cx) < 0.3 && q.y < base + 0.06 && q.y > base - 1.12) {
    float xs = cx * sx;
    float z = sqrt(max(WR * WR - cx * cx, 0.0));
    float u = clamp(xs / WR, -1.0, 1.0);
    // The rim is seen from a little above, melted to a shallow bowl.
    float rimTop = wy + SA * sg * z * 0.55 + 0.018 * sin(u * 4.0 + ci * 2.3);
    float cov = clamp((WR - abs(cx)) * px + 0.5, 0.0, 1.0) * clamp(rimTop * px + 0.5, 0.0, 1.0);
    if (cov > 0.0) {
      float nz = sqrt(max(1.0 - u * u, 0.0));
      float down = max(wy, 0.0);
      float tw = q.y * 34.0 + asin(u) * 1.9;
      float gr = 0.5 + 0.5 * cos(tw);
      float grooves = detail * smoothstep(0.10, 0.24, down);
      vec3 n = normalize(vec3(u, 0.42 * sin(tw) * grooves, nz + 0.05));
      vec3 wax = ci < 0.5 ? vec3(0.95, 0.90, 0.80) : (mod(ci, 2.0) < 0.5 ? vec3(0.90, 0.89, 0.86) : vec3(0.10, 0.27, 0.95));
      vec2 l = lamps(vec3(q, z), n, vec3(2.0 * n.z * n.xy, 2.0 * n.z * n.z - 1.0));
      vec3 w = wax * (mix(WARM, vec3(1.0, 0.78, 0.62), 0.6) * l.x * 0.46 + vec3(0.050, 0.072, 0.13) * (0.5 + 0.5 * nz));
      w *= 0.74 + 0.26 * mix(1.0, gr, grooves);
      w += vec3(1.0, 0.8, 0.55) * l.y * 0.05;
      // Light soaking down through the wax under the flame.
      bool blue = ci > 0.5 && mod(ci, 2.0) > 0.5;
      vec3 deep = blue ? vec3(0.22, 0.40, 1.25) : vec3(1.0, 0.56, 0.22);
      vec3 hot = blue ? vec3(0.95, 0.62, 0.85) : vec3(1.0, 0.70, 0.34);
      w += lit * (hot * 1.7 * exp(-down * 9.0) + deep * (0.95 * exp(-down * 3.6) + 0.20)) * (0.50 + 0.50 * nz) * (0.86 + 0.14 * mix(1.0, gr, grooves));
      // The pool of melted wax.
      float bowl = smoothstep(0.03, -0.01, rimTop - 2.0 * SA * z * 0.55);
      w = mix(w, vec3(1.0, 0.72, 0.36) * (0.12 + 1.0 * lit), bowl * 0.7 * step(0.0, sg));
      over(c, w, cov);
    }
    // The wick curls over a little, its end glowing.
    float wt = clamp((q.y - (base - 0.12)) / 0.17, 0.0, 1.0);
    float wx = abs(xs - 0.03 * wt * wt * (ci - 1.5) - F.y * 0.03 * wt) - 0.016;
    float wc = clamp(-wx * px + 0.5, 0.0, 1.0) * step(base - 0.12, q.y) * clamp((base + 0.05 - q.y) * px + 0.5, 0.0, 1.0);
    float ember = max(F.w, 0.0);
    over(c, mix(vec3(0.03, 0.02, 0.02), vec3(1.6, 0.42, 0.08), wt * wt * clamp(ember + 0.5 * lit, 0.0, 1.0)), wc);
  }

  // The cup nearest, or the stem: turned on a lathe.
  float column = step(ax, 0.5);
  float lx = column > 0.5 ? ax : ax - clamp(floor(ax + 0.5), 1.0, 4.0);
  float side = lx * sx < 0.0 ? -1.0 : 1.0;
  lx = abs(lx);
  bool inCup = column < 0.5 && q.y > YC - 0.14 && q.y < YC + 0.56;
  bool inStem = column > 0.5 && q.y > 0.75 && q.y < 5.2;
  if ((inCup || inStem) && lx < 0.40) {
    float h = q.y;
    for (int k = 0; k < 2; k++) {
      float R = lathe(h, column);
      h = q.y + SA * sg * sqrt(max(R * R - lx * lx, 0.0));
    }
    float R = lathe(h, column);
    float cov = clamp((R - lx) * px + 0.5, 0.0, 1.0);
    float topH = column > 0.5 ? 5.07 : YC + 0.47;
    float botH = column > 0.5 ? 0.80 : YC - 0.09;
    cov *= clamp((topH - h) * px + 0.5, 0.0, 1.0) * clamp((h - botH) * px + 0.5, 0.0, 1.0);
    if (cov > 0.0) {
      float e = max(0.012, 0.5 / px);
      float slope = clamp((lathe(h + e, column) - lathe(h - e, column)) / (2.0 * e), -3.0, 3.0);
      float u = clamp(lx / max(R, 1e-3), 0.0, 1.0);
      float z = sqrt(max(1.0 - u * u, 0.0));
      vec3 n = normalize(vec3(u * side, -slope, z));
      // Fluted cups and gadrooned knops.
      float a = asin(u) * side;
      float fl = sin(a * 7.0) * detail * smoothstep(0.16, 0.24, R);
      n = normalize(n + vec3(cos(a), 0.0, -sin(a)) * fl * 0.22);
      float brass = smoothstep(0.150, 0.175, R);
      if (inCup) brass = smoothstep(0.31, 0.33, R) + smoothstep(YC + 0.12, YC + 0.06, h);
      float ao = 0.72 + 0.28 * smoothstep(0.09, 0.2, R);
      over(c, metal(vec3(q.x, h, z * R), n, mix(SILVER, BRASS, clamp(brass, 0.0, 1.0)), ao), cov);
    }
  }

  // The foot: marched, only here.
  if (ax < 1.55 && q.y < 1.1) {
    vec3 ro = vec3(q.x, q.y * CA, -q.y * SA * sg) + vec3(0.0, SA * sg, CA) * 1.7;
    vec3 rd = vec3(0.0, -SA * sg, -CA);
    float t = 0.15, near = 1e3, tn = 0.0;
    for (int k = 0; k < 26; k++) {
      vec3 P = ro + rd * t;
      float dr = length(P.xz) - footR(P.y);
      float d = max(dr * 0.42, max(-P.y, P.y - 1.0));
      if (d < near) { near = d; tn = t; }
      if (d < 0.003 || t > 3.4) break;
      t += max(d, 0.004);
    }
    float cov = clamp(1.0 - (near - 0.004) * px * 0.9, 0.0, 1.0);
    if (cov > 0.0) {
      vec3 P = ro + rd * tn;
      float slope = clamp((footR(P.y + 0.012) - footR(P.y - 0.012)) / 0.024, -6.0, 3.0);
      vec2 rad = normalize(P.xz);
      vec3 n = normalize(vec3(rad.x, -slope, rad.y));
      float a = atan(P.x, P.z);
      float band = smoothstep(0.30, 0.38, P.y) * smoothstep(0.66, 0.58, P.y);
      n = normalize(n + vec3(rad.y, 0.0, -rad.x) * sin(a * 16.0) * 0.30 * band * detail);
      // Turn it so the camera looks straight down the z axis.
      vec3 nv = vec3(n.x, CA * n.y - SA * sg * n.z, CA * n.z + SA * sg * n.y);
      float brass = step(P.y, 0.105) + smoothstep(0.62, 0.66, P.y) * smoothstep(0.80, 0.76, P.y);
      float ao = (0.55 + 0.45 * smoothstep(0.0, 0.10, abs(P.y - 0.11))) * (0.6 + 0.4 * smoothstep(-0.02, 0.06, P.y));
      // Two engraved lines round the dome.
      float rr = length(P.xz);
      ao *= 1.0 - 0.40 * detail * (exp(-sq((rr - 1.12) * 34.0)) + exp(-sq((rr - 1.02) * 34.0)));
      over(c, metal(P, normalize(vec3(nv.x, mix(nv.y, n.y, 0.5), max(nv.z, 0.02))), mix(SILVER, BRASS, clamp(brass, 0.0, 1.0)), ao), cov);
    }
  }
  return c;
}

// ---- flames ---------------------------------------------------------------

// Light added by one flame: its soft halo, and the flame itself when near.
vec3 flame(vec2 p, float x, float y, vec4 F, float blur) {
  vec2 q = p - vec2(x, y);
  float b = F.z * F.x;
  if (b < 0.004) return vec3(0.0);
  vec2 hq = q - vec2(F.y * 0.35, F.x * 0.42);
  float d2 = dot(hq, hq);
  // Halo: a tight bloom and a wide, faint one.
  vec3 c = vec3(1.0, 0.50, 0.17) * b * (0.21 / (1.0 + 9.0 * d2) + 0.050 / (1.0 + 0.9 * d2)) * smoothstep(40.0, 8.0, d2);
  if (abs(q.x) > 1.5 || q.y < -0.3 || q.y > F.x * 1.2 + 0.2) return c;
  float h = F.x;
  float t = q.y / h;
  float up = max(t, 0.0);
  // Leans with the breeze, more towards the tip, with a slow snake in it.
  float sway = F.y * up * up * 0.9 + 0.045 * sin(uTime * 7.0 + x * 2.7 + y - up * 4.5) * up * h;
  float dx = q.x - sway;
  float w = (0.105 + 0.085 * h) * (1.0 + 0.5 * blur);
  float body = sqrt(clamp(t + 0.055, 0.0, 1.0)) * pow(clamp(1.0 - t, 0.0, 1.0), 0.82) * 1.85;
  float e = abs(dx) / max(w * body, 1e-3);
  float in_ = step(-0.05, t) * step(t, 1.0);
  float soft = 0.22 + 0.5 * blur + 0.25 * up;
  float shape = smoothstep(1.0 + 0.15 * soft, 1.0 - soft, e) * in_;
  float core = exp(-e * e * 3.1) * smoothstep(0.02, 0.30, t) * smoothstep(1.02, 0.45, t) * in_;
  // Clear and blue where the wax burns, gold above, white in the heart.
  vec3 fl = mix(vec3(1.0, 0.34, 0.05), vec3(1.0, 0.70, 0.25), clamp(core * 1.5, 0.0, 1.0)) * shape * (0.25 + 1.5 * smoothstep(0.0, 0.32, t));
  fl += vec3(1.0, 0.86, 0.58) * core * 2.3;
  // The dark cone round the wick.
  fl *= 1.0 - 0.62 * exp(-sq(dx / (w * 0.42)) - sq((t - 0.06) / 0.11));
  float blue = smoothstep(1.25, 0.72, e) * smoothstep(0.30, 0.02, t) * smoothstep(-0.05, 0.0, t);
  fl += vec3(0.07, 0.22, 1.0) * blue * (0.35 + 0.65 * smoothstep(0.35, 1.0, e)) * 0.95;
  return c + fl * F.z;
}

vec3 flames(vec2 p, float blur) {
  vec3 c = flame(p, 0.0, TOP, uF0, blur);
  c += flame(p, -4.0, ROW, uF1, blur) + flame(p, -3.0, ROW, uF2, blur);
  c += flame(p, -2.0, ROW, uF3, blur) + flame(p, -1.0, ROW, uF4, blur);
  c += flame(p, 1.0, ROW, uF5, blur) + flame(p, 2.0, ROW, uF6, blur);
  c += flame(p, 3.0, ROW, uF7, blur) + flame(p, 4.0, ROW, uF8, blur);
  return c;
}

// ---- dreidels -------------------------------------------------------------

const float SD = 0.42;  // they stand nearer, so we look down on them more
const float CD = 0.9075;

// The top's own shape: a square body, a curved point, a turned handle.
float topD(vec3 q, float blur) {
  vec2 a = abs(q.xz);
  float rd_ = length(a);
  float w = q.y < 0.62 ? 0.50 * pow(clamp(q.y / 0.62, 0.0, 1.0), 0.62) : 0.50;
  w -= 0.05 * sq(clamp((q.y - 1.34) / 0.10, 0.0, 1.0));
  // Rounded square, turning into a circle as it spins too fast to see.
  float cr = min(0.075, w);
  vec2 k = a - (w - cr);
  float s = length(max(k, 0.0)) + min(max(k.x, k.y), 0.0) - cr;
  s = mix(s, rd_ * 0.86 - w, blur);
  float body = max(s * (q.y < 0.62 ? 0.62 : 0.95), q.y - 1.44);
  float hr = 0.085 + 0.045 * smoothstep(1.86, 1.96, q.y) - 0.09 * smoothstep(2.0, 2.06, q.y) + 0.07 * smoothstep(1.52, 1.42, q.y);
  float handle = max((rd_ - hr) * 0.8, max(1.40 - q.y, q.y - 2.05));
  return min(body, handle);
}

// Finds the dreidel seen through p: where on its body, and how much of the
// pixel it covers.
vec4 findTop(vec2 p, vec4 D, vec4 A, vec4 B, float sg) {
  float S = D.w;
  if (S < 0.01) return vec4(0.0);
  vec2 rel = p - D.xy;
  vec3 mid = B.xyz * 1.02 * S + vec3(0.0, D.z, 0.0);
  vec2 cs = vec2(mid.x, sg * CD * mid.y - SD * mid.z);
  if (dot(rel - cs, rel - cs) > sq(1.2 * S)) return vec4(0.0);
  vec3 U = vec3(0.0, CD * sg, -SD), rd = vec3(0.0, -SD * sg, -CD);
  vec3 o = vec3(rel.x, 0.0, 0.0) + U * rel.y - vec3(0.0, D.z, 0.0);
  o += rd * (dot(mid - vec3(0.0, D.z, 0.0) - o, rd) - 1.25 * S);
  vec3 C = cross(A.xyz, B.xyz);
  vec3 ro = vec3(dot(o, A.xyz), dot(o, B.xyz), dot(o, C)) / S;
  vec3 rb = vec3(dot(rd, A.xyz), dot(rd, B.xyz), dot(rd, C));
  float t = 0.0, near = 1e3, tn = 0.0;
  for (int k = 0; k < 34; k++) {
    float d = topD(ro + rb * t, A.w);
    if (d < near) { near = d; tn = t; }
    if (d < 0.003 || t > 2.6) break;
    t += d * 0.92;
  }
  float cov = clamp(1.0 - (near - 0.004) * uMap.z * S * 0.9, 0.0, 1.0);
  return vec4(ro + rb * tn, cov);
}

// Its colour there. (Looks at a texture, so it has no early way out:
// Windows' shader compiler minds.)
vec3 paintTop(vec3 q, vec4 D, vec4 A, vec4 B, float kind, float sg) {
  float S = D.w;
  vec3 rd = vec3(0.0, -SD * sg, -CD);
  vec3 C = cross(A.xyz, B.xyz);
  const vec2 h = vec2(0.012, -0.012);
  vec3 nb = normalize(h.xyy * topD(q + h.xyy, A.w) + h.yyx * topD(q + h.yyx, A.w)
                    + h.yxy * topD(q + h.yxy, A.w) + h.xxx * topD(q + h.xxx, A.w));
  // The letter on this side, reading the right way from outside.
  float face, u;
  if (abs(q.x) > abs(q.z)) { face = q.x > 0.0 ? 3.0 : 1.0; u = q.x > 0.0 ? -q.z : q.z; }
  else { face = q.z > 0.0 ? 0.0 : 2.0; u = q.z > 0.0 ? q.x : -q.x; }
  vec2 g = vec2(u / 0.84 + 0.5, 0.5 - (q.y - 0.985) / 0.84);
  float onSide = step(abs(g.x - 0.5), 0.49) * step(abs(g.y - 0.5), 0.49) * step(q.y, 1.42) * (1.0 - A.w);
  vec2 guv = vec2((clamp(g.x, 0.01, 0.99) + face) * 0.25, clamp(g.y, 0.01, 0.99));
  vec4 gl = texture(uGlyph, guv);
  float ink = smoothstep(0.35, 0.65, gl.r) * onSide;
  // Spinning, the letters smear into a band.
  ink = max(ink, A.w * 0.30 * smoothstep(0.34, 0.18, abs(q.y - 0.985)) * (0.8 + 0.2 * sin(q.y * 60.0)));
  // A thin line round each side.
  vec2 fr = abs(vec2(u, q.y - 0.985));
  float edge = max(fr.x - 0.41, fr.y - 0.375);
  float lw = max(0.016, 1.2 / (uMap.z * S));
  float line = smoothstep(lw * 1.5, lw * 0.5, abs(edge)) * (1.0 - A.w) * step(q.y, 1.42) * step(0.52, q.y);
  vec3 n = normalize(A.xyz * nb.x + B.xyz * nb.y + C * nb.z);
  vec3 P = vec3(D.x, 0.0, -D.y / SA) + (A.xyz * q.x + B.xyz * q.y + C * q.z) * S + vec3(0.0, D.z, 0.0);

  vec3 base, trim_;
  float shine, trimShine = 0.8;
  float grain = noise(vec2(q.x * 9.0 + q.z * 7.0, q.y * 1.7) * vec2(2.2, 1.0) + kind * 5.0);
  if (kind < 0.5) { base = vec3(0.030, 0.10, 0.44); trim_ = vec3(0.98, 0.66, 0.26); shine = 0.55; }
  else if (kind < 1.5) { base = vec3(0.60, 0.60, 0.62); trim_ = vec3(0.10, 0.12, 0.20); shine = 1.0; trimShine = 0.15; }
  else if (kind < 2.5) {
    base = mix(vec3(0.62, 0.34, 0.14), vec3(0.86, 0.55, 0.26), grain) * (0.85 + 0.15 * sin(grain * 30.0));
    trim_ = vec3(0.075, 0.032, 0.012); shine = 0.10; trimShine = 0.03;
  } else { base = vec3(0.78, 0.78, 0.76); trim_ = vec3(0.04, 0.13, 0.52); shine = 0.35; trimShine = 0.35; }
  float tr = max(ink, line * 0.85);
  if (q.y > 1.46 && kind < 0.5) tr = 1.0;
  base = mix(base, trim_, tr);
  shine = mix(shine, trimShine, tr);
  // The letters are cut in: their edges catch the light.
  vec2 dg = (vec2(texture(uGlyph, guv + vec2(0.006, 0.0)).g, texture(uGlyph, guv + vec2(0.0, 0.024)).g) - gl.g) * onSide;
  n = normalize(n + (vec3(0.0, 1.0, 0.0) * dg.y - vec3(1.0, 0.0, 0.0) * dg.x) * 1.6);

  vec3 v = -rd;
  vec3 r = 2.0 * dot(n, v) * n - v;
  float fr2 = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 4.0);
  float ao = 0.45 + 0.55 * smoothstep(0.0, 0.7 * S, P.y);
  // Candles from above, their light back off the table and the wall behind
  // the viewer, and the cool night.
  vec3 lit = WARM * vec3(1.0, 1.1, 1.3) * (pool(P, n) * 6.5 + uMode.y * 9.0 / (9.0 + 0.075 * dot(P.xz, P.xz)) * (0.30 + 0.22 * n.z - 0.12 * n.y));
  lit += vec3(0.060, 0.090, 0.18) * (0.6 + 0.4 * n.y);
  vec3 c = base * lit * ao;
  float metalK = smoothstep(0.55, 0.9, shine);
  vec3 seen = roomSeen(r, uMode.y) * 1.2;
  vec3 L1 = normalize(vec3(uLeft.xy, 0.0) - P), L2 = normalize(vec3(uRight.xy, 0.0) - P), L3 = normalize(vec3(0.0, TOP + 0.4, 0.0) - P);
  vec3 sp = vec3(1.0, 0.70, 0.36) * (uLeft.z * 0.30 * pow(max(dot(r, L1), 0.0), 40.0) + uRight.z * 0.30 * pow(max(dot(r, L2), 0.0), 40.0)
      + uF0.x * uF0.z * 1.5 * pow(max(dot(r, L3), 0.0), 60.0)) * uMode.y;
  vec3 coat = mix(vec3(1.0), base * 1.3, metalK);
  c += seen * coat * mix(shine * (0.07 + 0.75 * fr2), 0.8, metalK) * ao;
  c += sp * coat * mix(shine * 0.8, 0.9, metalK) * ao;
  // The letter lights up when it lands.
  c += vec3(1.0, 0.72, 0.30) * ink * B.w * 1.6;
  return c;
}

// How much of the candles' light a dreidel keeps from the table at g.
float shade(vec2 g, vec4 D, vec4 B) {
  if (D.w < 0.01) return 1.0;
  vec2 f = vec2(D.x, -D.y / SA);
  vec2 top = f + B.xz * 1.5 * D.w;
  float hgt = max(B.y * 1.7, 0.75) * D.w + D.z;
  vec2 away = top - vec2((uLeft.x * uLeft.z + uRight.x * uRight.z) / max(uLeft.z + uRight.z, 0.05) * 1.6, 0.0);
  vec2 tip = top + away * hgt / (5.6 - min(hgt, 3.0));
  vec2 ab = tip - f, ap = g - f;
  float t = clamp(dot(ap, ab) / max(dot(ab, ab), 1e-3), 0.0, 1.0);
  float d = length(ap - ab * t);
  float r = (0.24 + 0.36 * smoothstep(0.0, 0.5, t)) * D.w;
  return 1.0 - 0.80 * smoothstep(r + 0.12 + 0.5 * t, r - 0.18, d) * (1.0 - 0.45 * t);
}

vec4 anyDreidel(vec2 p, float sg) {
  vec4 h = findTop(p, uD0, uA0, uB0, sg);
  vec4 D = uD0, A = uA0, B = uB0;
  float kind = 0.0;
  vec4 k = findTop(p, uD1, uA1, uB1, sg);
  if (k.w > h.w) { h = k; D = uD1; A = uA1; B = uB1; kind = 1.0; }
  k = findTop(p, uD2, uA2, uB2, sg);
  if (k.w > h.w) { h = k; D = uD2; A = uA2; B = uB2; kind = 2.0; }
  k = findTop(p, uD3, uA3, uB3, sg);
  if (k.w > h.w) { h = k; D = uD3; A = uA3; B = uB3; kind = 3.0; }
  vec4 c = vec4(0.0);
  if (h.w > 0.0) c = vec4(paintTop(h.xyz, D, A, B, kind, sg), h.w);
  return c;
}

// ---- gelt -----------------------------------------------------------------

// A gold coin, tilted: cell i of a row of 8 x 3 pictures.
vec4 coins(vec2 frag) {
  vec2 cell = uSize / vec2(8.0, 3.0);
  vec2 ij = floor(frag / cell);
  vec2 q = (fract(frag / cell) - 0.5) * vec2(2.3, -2.3);
  float ang = (ij.x + ij.y * 8.0) / 24.0 * 3.14159265;
  // Disc of radius 1, thickness 2 * 0.075, normal turning about x.
  vec3 N = vec3(0.0, sin(ang), cos(ang));
  vec3 V = vec3(0.0, cos(ang), -sin(ang));
  vec3 ro = vec3(q, 0.0);
  const vec3 rd = vec3(0.0, 0.0, -1.0);
  vec4 acc = vec4(0.0);
  for (int sy = 0; sy < 3; sy++) {
    for (int sx = 0; sx < 3; sx++) {
      vec3 o = vec3(q + (vec2(float(sx), float(sy)) - 1.0) * 2.3 / (cell * 3.0), 1.5);
      vec3 lo = vec3(o.x, dot(o, V), dot(o, N));
      vec3 ld = vec3(0.0, dot(rd, V), dot(rd, N));
      float best = 1e3;
      vec3 n = vec3(0.0);
      vec3 hit = vec3(0.0);
      // Faces.
      float s = ld.z < 0.0 ? 1.0 : -1.0;
      float t = (s * 0.075 - lo.z) / (abs(ld.z) < 1e-4 ? 1e-4 : ld.z);
      vec3 h = lo + ld * t;
      if (length(h.xy) < 1.0 && t > 0.0) { best = t; n = vec3(0.0, 0.0, s); hit = h; }
      // Rim.
      float a = ld.y * ld.y, b = lo.y * ld.y, c2 = lo.x * lo.x + lo.y * lo.y - 1.0;
      float disc = b * b - a * c2;
      if (a > 1e-5 && disc > 0.0) {
        float t2 = (-b - sqrt(disc)) / a;
        vec3 h2 = lo + ld * t2;
        if (abs(h2.z) < 0.075 && t2 > 0.0 && t2 < best) {
          best = t2; hit = h2; n = vec3(h2.xy, 0.0);
          n = normalize(n + vec3(-h2.y, h2.x, 0.0) * 0.5 * sin(atan(h2.y, h2.x) * 60.0));
        }
      }
      if (best > 1e2) continue;
      float emb = 0.0;
      if (abs(n.z) > 0.5) {
        vec2 f = vec2(hit.x * s, hit.y);
        float r = length(f);
        vec2 e = vec2(0.0);
        // Raised rim, a ring of beads.
        e += normalize(f + 1e-4) * (smoothstep(0.80, 0.85, r) * smoothstep(0.90, 0.85, r) * -0.9 + smoothstep(0.93, 1.0, r) * 1.1);
        float an = atan(f.y, f.x) / 6.28318 * 28.0;
        vec2 bd = vec2((fract(an) - 0.5) * 6.28318 * 0.73 / 28.0, r - 0.73) / 0.055;
        float bl = dot(bd, bd);
        vec2 rr = normalize(f + 1e-4);
        if (bl < 1.0) e += (rr * bd.y + vec2(-rr.y, rr.x) * bd.x) * 0.9;
        // A little hanukkiah in the middle.
        vec2 m = vec2(abs(f.x), f.y - 0.14);
        float am = m.y < 0.0 ? length(m) : m.x;
        float k = clamp(floor(am / 0.115 + 0.5), 0.0, 4.0);
        float dl = abs(am - k * 0.115);
        float topY = k < 0.5 ? 0.26 : 0.13;
        bool on = m.y < topY && (k > 0.5 || m.y < 0.0) || (k < 0.5 && m.x < 0.06 && m.y < topY && m.y > -0.62);
        if (k < 0.5) dl = m.x;
        if (abs(m.y + 0.62) < 0.04 && m.x < 0.24) { on = true; dl = abs(m.y + 0.62); }
        if (on && dl < 0.036) { emb = 1.0; e += vec2(sign(f.x) * (m.x - k * 0.115), 0.0) * 14.0 + vec2(0.0, 0.25); }
        n = normalize(vec3(e * vec2(s, 1.0) * 0.75, n.z));
      }
      vec3 nw = vec3(n.x, n.y * V.y + n.z * N.y, n.y * V.z + n.z * N.z);
      vec3 r3 = 2.0 * nw.z * nw - vec3(0.0, 0.0, 1.0);
      vec3 col = vec3(0.40, 0.215, 0.050) + vec3(0.30, 0.17, 0.045) * nw.y + vec3(0.12, 0.07, 0.02) * nw.z;
      vec3 L = normalize(vec3(-0.35, 0.8, 0.55));
      col += vec3(1.0, 0.62, 0.18) * 0.55 * max(dot(nw, L), 0.0);
      col += vec3(1.0, 0.80, 0.42) * (1.3 * pow(max(dot(r3, L), 0.0), 14.0) + 0.35 * smoothstep(0.1, 0.5, r3.y) * smoothstep(0.9, 0.55, r3.y));
      col += vec3(0.10, 0.16, 0.34) * smoothstep(0.1, -0.7, r3.y) * 0.35;
      acc += vec4(col, 1.0) / 9.0;
    }
  }
  acc.rgb = acc.a * (1.0 - exp(-acc.rgb / max(acc.a, 1e-3) * 1.5));
  return acc;
}

// ---- the picture ----------------------------------------------------------

vec3 picture(vec2 frag, vec2 p) {
  float px = uMap.z;
  float edge = uRoom.x;
  float gain = uMode.y;
  bool table = p.y < edge;
  // On the table, look up what stands on it from underneath.
  float sg = 1.0;
  vec2 q = p, bg = p;
  float fres = 0.0;
  if (table) {
    float z = -p.y / SA;
    // Kicks send a ring out from the foot; an 808 makes the mirror tremble.
    vec2 fromFoot = vec2(p.x, z);
    float r = length(fromFoot);
    float front = r - uPond.x;
    float ring = uPond.y * sin(front * 5.0) * exp(-front * front * 1.1);
    float hum = uPond.z * (sin(p.x * 5.0 + p.y * 23.0 + uTime * 9.0) + sin(p.x * -3.7 + p.y * 31.0 - uTime * 11.0));
    vec2 wob = vec2(ring * p.x / max(r, 0.4), ring) + hum * vec2(0.6, 1.0);
    bg = vec2(p.x, 2.0 * edge - p.y) + wob;
    bg.y = max(bg.y, edge + 0.02);
    float rim = -SA * 1.46 * sqrt(max(1.0 - sq(p.x / 1.46), 0.0));
    if (p.y < rim) { sg = -1.0; q = vec2(p.x, -rim + (rim - p.y) / uRoom.w) + wob; }
    fres = 0.36 + 0.30 * smoothstep(-3.0, edge, p.y);
  }

  // Hot air over the flames bends what is behind it.
  if (bg.y > ROW && abs(p.x) < 5.0 && !table) {
    float hot = smoothstep(ROW, ROW + 1.2, p.y) * smoothstep(ROW + 5.5, ROW + 1.6, p.y) * smoothstep(5.0, 3.5, abs(p.x)) * gain;
    bg += 0.022 * hot * vec2(sin(p.y * 7.0 - uTime * 6.0 + p.x * 2.0), 0.6 * sin(p.y * 5.0 - uTime * 7.3 + p.x * 3.0));
  }
  vec2 uv = vec2(bg.x * px + uMap.x, uMap.y - bg.y * px) / uSize;
  vec3 col = texture(uWall, uv).rgb;
  vec3 rel = texture(uRelief, uv).rgb;
  // The polish is not perfect: what stands far off is mirrored softly.
  float haze = table ? smoothstep(edge - 0.1, edge - 2.4, p.y) : 0.0;
  vec2 sm = vec2(0.10, 0.30) * haze * px / uSize;
  vec3 more = texture(uWall, uv + sm).rgb + texture(uWall, uv + vec2(sm.x, -sm.y)).rgb + texture(uWall, uv - sm).rgb;
  col = mix(col, (col + more) * 0.25, haze);
  float wall = smoothstep(0.06, 0.30, rel.b);
  {
    float tw = 0.72 + 0.28 * sin(uTime * (1.2 + 2.5 * rel.g) + rel.g * 40.0);
    float s = rel.r * tw * step(rel.b, 0.02);
    vec3 sky = col + vec3(0.80, 0.90, 1.12) * s * (1.0 + 1.6 * uMode.z) + vec3(0.6, 0.7, 1.0) * s * s * uMode.z;
    vec3 n = vec3(rel.rg * 2.0 - 1.0, 0.0);
    n.z = sqrt(max(1.0 - dot(n.xy, n.xy), 0.0));
    n = normalize(mix(n, vec3(n.xy * 0.3, 1.0), haze * 0.8));
    float ao = mix(max((rel.b - 0.3) / 0.7, 0.0), 0.72, haze * 0.75);
    float e = roomLight(vec3(bg, -4.2), n);
    vec3 moon = vec3(0.050, 0.078, 0.16) * (0.35 + 0.65 * max(dot(n, vec3(-0.4, 0.65, 0.64)), 0.0));
    vec3 lit = col * (WARM * vec3(1.0, 1.02, 1.12) * e * (0.35 + 0.65 * ao) + moon * ao);
    // Story: the night's mood, a drop's ring of gold, the hand's warmth.
    sky *= mix(vec3(1.0), vec3(0.62, 0.82, 1.10), uStory.z);
    float gold = uStory.y * exp(-sq((length(bg - vec2(0.0, TOP + 0.5)) - uStory.x) * 0.62));
    vec2 hd = uHand.xy - bg;
    float hl = uHand.z / (1.0 + 0.22 * dot(hd, hd));
    sky += vec3(1.0, 0.70, 0.34) * (gold * (0.045 + s * 2.2) + hl * 0.035);
    lit += col * WARM * (gold * 2.4 + hl * 2.2 * max(dot(n, normalize(vec3(hd, 1.8))), 0.0)) * (0.3 + 0.7 * ao);
    col = mix(sky, lit, wall);
  }

  if (table) {
    vec3 stone = texture(uWall, vec2(frag.x, frag.y) / uSize).rgb;
    vec2 g = vec2(p.x, -p.y / SA);
    float dark = shade(g, uD0, uB0) * shade(g, uD1, uB1) * shade(g, uD2, uB2) * shade(g, uD3, uB3);
    float rf = length(g);
    dark *= 1.0 - 0.85 * smoothstep(2.3, 1.35, rf);
    float e = pool(vec3(g.x, 0.0, g.y), vec3(0.0, 1.0, 0.0));
    stone *= WARM * vec3(1.0, 1.1, 1.3) * e * 9.0 * dark + vec3(0.10, 0.15, 0.27);
    vec2 hp = p - uHand.xy;
    stone += stone * WARM * 5.0 * uHand.z / (1.0 + 0.5 * dot(hp, hp));
    // The sheen the light leaves on the polish.
    stone += WARM * e * e * 0.55 * dark;
    // Each flame's light drawn out over the polish towards us.
    vec4 sx = vec4(-4.0, -3.0, -2.0, -1.0), s2 = -sx.wzyx;
    vec4 dl = p.xxxx - sx - vec4(uF1.y, uF2.y, uF3.y, uF4.y) * 0.5 - bg.xxxx + p.xxxx;
    vec4 dr = p.xxxx - s2 - vec4(uF5.y, uF6.y, uF7.y, uF8.y) * 0.5 - bg.xxxx + p.xxxx;
    vec4 bl = vec4(uF1.x * uF1.z, uF2.x * uF2.z, uF3.x * uF3.z, uF4.x * uF4.z);
    vec4 br = vec4(uF5.x * uF5.z, uF6.x * uF6.z, uF7.x * uF7.z, uF8.x * uF8.z);
    float wide = 40.0 / (1.0 + 0.8 * max(edge - p.y, 0.0));
    float str = dot(exp(-dl * dl * wide), bl) + dot(exp(-dr * dr * wide), br) + exp(-sq(p.x - uF0.y * 0.5) * wide) * uF0.x * uF0.z;
    stone += vec3(1.0, 0.56, 0.20) * str * 0.060 * smoothstep(edge, edge - 1.4, p.y) * smoothstep(-5.0, -1.0, p.y) * dark;
    col = stone + col * fres;
    // A bright worn lip along the far edge.
    float lip = edge - p.y;
    col += (WARM * 0.32 * e * 6.0 + vec3(0.02, 0.035, 0.08)) * exp(-lip * lip * 900.0);
  } else {
    // Where the table meets the wall.
    col *= 0.5 + 0.5 * smoothstep(0.0, 0.5, p.y - edge);
  }

  vec4 m = hanukkiah(q, sg);
  float k = sg > 0.0 ? 1.0 : fres * smoothstep(-9.0, -1.0, p.y);
  if (sg > 0.0) col = mix(col, m.rgb, m.a);
  else col = mix(col, col * (1.0 - fres) + m.rgb * fres, m.a);
  col += flames(q, sg > 0.0 ? 0.0 : 0.5) * k;

  if (table || p.y < edge + 1.5) {
    vec4 d = vec4(0.0);
    if (table) {
      d = anyDreidel(p, -1.0);
      col = mix(col, col * (1.0 - fres) + d.rgb * fres, d.a);
    }
    d = anyDreidel(p, 1.0);
    col = mix(col, d.rgb, d.a);
  }

  // Film: soft shoulder, corners held down, and a grain of dither so the
  // dark blues never band.
  col = 1.0 - exp(-col * 1.35);
  vec2 vig = frag / uSize - 0.5;
  col *= 1.0 - 0.55 * dot(vig, vig);
  col += (hash1(frag + fract(uTime) * 61.0) - 0.5) / 190.0;
  return max(col, 0.0);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  // Every standard uniform stays in use, or the later ones would shift.
  float live = 1e-6 * (uTime + dot(uHits + uLevels + uBandsLo + uBandsHi + uMisc, vec4(1.0)));
  float px = uMap.z;
  vec2 p = vec2(frag.x - uMap.x, uMap.y - frag.y) / px;
  if (uMode.x > 2.5) {
    fragColor = coins(frag);
  } else if (uMode.x > 1.5) {
    fragColor = bakeRelief(p);
  } else if (uMode.x > 0.5) {
    fragColor = bakeColour(p);
  } else {
    fragColor = vec4(picture(frag, p) + live, 1.0);
  }
}
