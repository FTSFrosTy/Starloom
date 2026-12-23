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
//   arm and the one cup nearest to it. Only the foot is marched, inside its own
//   small circle. The toys have small sheets of their own.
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
uniform vec4 uMode;  // 0 live, 1 bake colour, 2 bake relief, 3 bake coins, 4 the dreidels' sheet, 5 bake jug and plate, 6 bake cut-out; light gain; star boost; breeze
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
uniform vec4 uToy;   // the toys' own sheets: cell in pixels, pixels per unit, 0, 0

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

// ---- toys -----------------------------------------------------------------
//
// The dreidels are not part of the room's picture: they are drawn into a
// small sheet of their own (uMode 4), sharper than the room and only as
// big as they are, which the canvas lays over it in the right order with
// the coins. The oil jug and the plate are drawn once for each size.

const float SD = 0.36;  // they stand nearer, so we look down on them more
const float CD = 0.933;

float bump(float y, float at, float w) { y = (y - at) / w; return exp(-y * y); }

// The turned handles, each its own.
float handleR(float y, float kind) {
  float r;
  if (kind < 0.5) r = 0.056 + 0.080 * bump(y, 1.95, 0.078) + 0.085 * bump(y, 1.46, 0.050) + 0.034 * bump(y, 1.70, 0.032);
  else if (kind < 1.5) r = 0.052 + 0.064 * bump(y, 1.70, 0.090) + 0.090 * bump(y, 1.455, 0.045) + 0.052 * bump(y, 1.96, 0.055) + 0.022 * bump(y, 1.855, 0.018);
  else if (kind < 2.5) r = 0.066 + 0.056 * smoothstep(1.50, 1.98, y) + 0.055 * bump(y, 1.45, 0.045);
  else r = 0.052 + 0.100 * bump(y, 1.92, 0.090) + 0.080 * bump(y, 1.46, 0.045);
  return r * sqrt(clamp((2.06 - y) * 13.0, 0.0, 1.0));
}

// The top's own shape: a square body with softened edges, a pyramid down
// to its point, a turned handle.
float topD(vec3 q, float blur, float kind) {
  vec2 a = abs(q.xz);
  float rad = length(a);
  float t = clamp(q.y / 0.60, 0.0, 1.0);
  float w = 0.50 * t * (1.30 - 0.30 * t);
  float cr = min(kind > 1.5 && kind < 2.5 ? 0.085 : 0.060, w * 0.6);
  vec2 k = a - (w - cr);
  float s = length(max(k, 0.0)) + min(max(k.x, k.y), 0.0) - cr;
  // Turning into a circle as it spins too fast to see.
  s = mix(s, (rad - w * 1.17) * 0.92, blur);
  s *= mix(0.72, 0.94, step(0.60, q.y));
  vec2 m = vec2(s, q.y - 1.42) + 0.045;
  float body = max(min(max(m.x, m.y), 0.0) + length(max(m, 0.0)) - 0.045, -q.y);
  float handle = max((rad - handleR(q.y, kind)) * 0.75, max(1.38 - q.y, q.y - 2.06));
  return min(body, handle);
}

// Finds the dreidel seen at p (from the middle of its body, on the
// picture): where on it, and how much of the pixel it covers.
vec4 findTop(vec2 p, vec4 D, vec4 A, vec4 B, float kind, float sg, float px) {
  float S = D.w;
  if (S < 0.01 || dot(p, p) > sq(1.22 * S)) return vec4(0.0);
  vec3 U = vec3(0.0, CD * sg, -SD), rd = vec3(0.0, -SD * sg, -CD);
  vec3 o = B.xyz * 1.02 * S + vec3(p.x, 0.0, 0.0) + U * p.y - rd * 1.25 * S;
  vec3 C = cross(A.xyz, B.xyz);
  vec3 ro = vec3(dot(o, A.xyz), dot(o, B.xyz), dot(o, C)) / S;
  vec3 rb = vec3(dot(rd, A.xyz), dot(rd, B.xyz), dot(rd, C));
  float t = 0.0, near = 1e3, tn = 0.0;
  for (int k = 0; k < 38; k++) {
    float d = topD(ro + rb * t, A.w, kind);
    if (d < near) { near = d; tn = t; }
    if (d < 0.002 || t > 2.6) break;
    t += d * 0.95;
  }
  // A body too fast to see has a soft outline.
  vec3 q = ro + rb * tn;
  float soft = 1.0 / (px * S) + 0.040 * A.w * smoothstep(0.12, 0.3, length(q.xz));
  return vec4(q, clamp(1.0 - (near - 0.003) / soft, 0.0, 1.0));
}

float seen(vec3 P, vec3 r, float x, float y, vec4 F, float k) {
  vec3 L = vec3(x + F.y * 0.4, y + F.x * 0.45, 0.0) - P;
  return F.x * F.z * exp(k * (dot(r, L) * inversesqrt(dot(L, L)) - 1.0));
}

// The nine flames as a polished thing at P shows them along r. What comes
// from below is their mirror image in the table.
vec3 row9(vec3 P, vec3 r, float k) {
  float w = r.y < 0.0 ? 0.35 : 1.0;
  r.y = abs(r.y);
  float s = seen(P, r, 0.0, TOP, uF0, k);
  s += seen(P, r, -4.0, ROW, uF1, k) + seen(P, r, -3.0, ROW, uF2, k) + seen(P, r, -2.0, ROW, uF3, k) + seen(P, r, -1.0, ROW, uF4, k);
  s += seen(P, r, 1.0, ROW, uF5, k) + seen(P, r, 2.0, ROW, uF6, k) + seen(P, r, 3.0, ROW, uF7, k) + seen(P, r, 4.0, ROW, uF8, k);
  return vec3(1.0, 0.71, 0.36) * s * w;
}

// Light on a dull thing: the flames, their glow off the table and the wall
// behind the viewer, a cool window behind the viewer's left shoulder.
vec3 toyLight(vec3 P, vec3 n) {
  float far_ = 11.0 / (11.0 + 0.026 * dot(P.xz, P.xz));
  vec3 c = WARM * vec3(1.0, 1.1, 1.3) * (pool(P, n) * 6.0 + uMode.y * far_ * (0.34 + 0.30 * n.z - 0.10 * n.y - 0.10 * sign(P.x) * n.x));
  c += vec3(0.10, 0.145, 0.27) * (0.55 + 0.45 * max(dot(n, vec3(-0.45, 0.45, 0.77)), 0.0));
  return c;
}

// The blue of the night catching the edges turned to the arch.
vec3 toyRim(vec3 P, vec3 n, float nv) {
  vec3 L = normalize(vec3(-P.x * 0.6, 4.5, -5.0));
  float f = 1.0 - nv;
  return vec3(0.20, 0.36, 0.95) * f * f * (0.25 + 0.75 * smoothstep(-0.2, 0.7, dot(n, L)));
}

// Which side of the body an angle looks at, and where across it: the
// letters follow each other to the left.
vec2 sideAt(float a) {
  float k = floor(a / 1.5707963 + 0.5);
  float f = a - k * 1.5707963;
  return vec2(mod(8.0 - k, 4.0), tan(clamp(f, -0.785, 0.785)) * 0.5);
}

const float LETTER = 0.80; // how much of the side the letter fills

vec2 letterUv(float face, vec2 g) {
  g = clamp((g - 0.5) / LETTER + 0.5, 0.012, 0.988);
  return vec2((g.x + face) * 0.25, g.y / 3.0);
}
vec2 workUv(float kind, vec2 g) {
  g = clamp(g, 0.008, 0.992);
  return vec2((g.x + kind) * 0.25, (g.y + 1.0) / 3.0);
}

// Its colour there. (Looks at a texture, so it has no early way out:
// Windows' shader compiler minds.)
vec3 paintTop(vec3 q, vec4 D, vec4 A, vec4 B, float kind, float sg, float px) {
  float S = D.w, blur = A.w;
  vec3 rd = vec3(0.0, -SD * sg, -CD);
  vec3 C = cross(A.xyz, B.xyz);
  const vec2 h = vec2(0.010, -0.010);
  vec3 nb = normalize(h.xyy * topD(q + h.xyy, blur, kind) + h.yyx * topD(q + h.yyx, blur, kind)
                    + h.yxy * topD(q + h.yxy, blur, kind) + h.xxx * topD(q + h.xxx, blur, kind));

  // Where on a side: u across, v up, both 0 in the middle.
  float ang = atan(q.x, q.z);
  vec2 sd = sideAt(ang);
  float wide = max(abs(q.x), abs(q.z));
  float u = sd.y * 2.0 * wide;
  vec3 Ud = sd.x < 0.5 ? vec3(1.0, 0.0, 0.0) : (sd.x < 1.5 ? vec3(0.0, 0.0, 1.0) : (sd.x < 2.5 ? vec3(-1.0, 0.0, 0.0) : vec3(0.0, 0.0, -1.0)));
  float v = (q.y - 1.005) / 0.83;
  vec2 g = vec2(u, -v) + 0.5;
  float onSide = smoothstep(0.500, 0.485, abs(v));
  float tip = step(q.y, 0.59), top_ = step(1.418, q.y), stick = step(1.425, q.y) * step(length(q.xz), handleR(q.y, kind) + 0.03);

  // The letters and the ornament. Spinning, they smear as on film.
  float ink = 0.0, work = 0.0;
  for (int i = 0; i < 6; i++) {
    float o = (float(i) - 2.5) * 0.26 * blur;
    vec2 s2 = sideAt(ang + o);
    vec2 g2 = vec2(mix(u, s2.y, blur) + 0.5, g.y);
    ink += texture(uGlyph, letterUv(s2.x, g2)).r;
    work += texture(uGlyph, workUv(kind, g2)).r;
  }
  ink = smoothstep(0.30, 0.70, ink / 6.0 + 0.10 * blur) * onSide;
  work = work / 6.0 * onSide;
  // Its shoulder: a line round the edge and a flower about the handle.
  float tr = length(q.xz), pw = 0.9 / (px * S);
  float petal = abs(tr - 0.17 - 0.20 * sqrt(abs(cos(ang * 4.0))));
  float crown = max(smoothstep(0.012 + pw, 0.006, abs(wide - 0.405)), smoothstep(0.014 + pw, 0.004, petal) * step(0.16, tr)) * top_ * (1.0 - blur);
  work = max(work, crown);
  float still = (1.0 - blur) * onSide;
  vec2 lu = letterUv(sd.x, g), wu = workUv(kind, g);
  const vec2 e = vec2(1.6 / 1024.0, 1.6 / 768.0);
  vec2 dl = vec2(texture(uGlyph, lu + vec2(e.x, 0.0)).g - texture(uGlyph, lu - vec2(e.x, 0.0)).g,
                 texture(uGlyph, lu - vec2(0.0, e.y)).g - texture(uGlyph, lu + vec2(0.0, e.y)).g) * still;
  vec2 dw = vec2(texture(uGlyph, wu + vec2(e.x, 0.0)).g - texture(uGlyph, wu - vec2(e.x, 0.0)).g,
                 texture(uGlyph, wu - vec2(0.0, e.y)).g - texture(uGlyph, wu + vec2(0.0, e.y)).g) * still;

  // The point's four ribs and the bands where the parts meet.
  float lw = max(0.018, 0.9 / (px * S));
  float ww = 0.50 * clamp(q.y / 0.60, 0.0, 1.0) * (1.30 - 0.30 * clamp(q.y / 0.60, 0.0, 1.0));
  float rib = smoothstep(lw * 2.6, lw * 1.2, wide - abs(sd.y) * 2.0 * wide) * tip * (1.0 - blur);
  float band = smoothstep(lw * 1.5, lw * 0.6, abs(q.y - 0.565)) + smoothstep(0.13, 0.115, q.y);
  // Each face of the point has a line inside its edges and a drop in it.
  vec2 lf = vec2(sd.y * 2.0 * wide / max(ww, 0.03), (q.y - 0.36) / 0.17);
  float leaf = smoothstep(lw * 1.1, lw * 0.5, abs(abs(lf.x) * ww - max(ww - 0.075, 0.0))) * step(q.y, 0.505) * step(0.17, q.y);
  leaf += smoothstep(lw * 1.1, lw * 0.5, abs(q.y - 0.505)) * step(abs(lf.x) * ww, ww - 0.075);
  leaf += smoothstep(0.050 + lw * 0.5, 0.050 - lw * 0.5, length(vec2(lf.x * ww * 1.5, (q.y - 0.395) * (q.y > 0.395 ? 1.0 : 0.55))));
  leaf = clamp(leaf, 0.0, 1.0) * tip * (1.0 - blur);

  vec3 base = vec3(0.0), f0 = vec3(0.045);
  float sharp = 260.0, coat = 1.0, cut, raised, dark = 1.0, glass = 0.0;
  if (kind < 0.5) {
    // Enamel over engine-turned silver, silver filigree, gold letters.
    float rr = length(g - 0.5);
    float turned = 0.5 + 0.5 * sin(rr * 95.0 + 5.0 * sin(atan(g.y - 0.5, g.x - 0.5) * 12.0));
    base = mix(vec3(0.012, 0.055, 0.40), vec3(0.045, 0.24, 0.98), smoothstep(0.62, 0.05, rr) * 0.8 + 0.2 * tip) * (0.74 + 0.42 * turned * (1.0 - tip * 0.6) * (1.0 - top_));
    float metalA = clamp(max(work, max(rib, max(band, leaf * 0.8))) , 0.0, 1.0);
    vec3 mt = mix(vec3(0.90, 0.89, 0.88), vec3(1.0, 0.72, 0.33), max(max(ink, stick * smoothstep(1.80, 1.86, q.y)), stick * step(q.y, 1.53)));
    metalA = max(max(metalA, ink), stick);
    f0 = mix(f0, mt, metalA);
    base *= 1.0 - metalA;
    sharp = mix(300.0, 70.0, metalA);
    coat = 1.0 - metalA;
    cut = 0.0; raised = 1.0;
    dark = 1.0 - 0.35 * smoothstep(0.05, 0.5, work) * smoothstep(0.95, 0.5, work);
  } else if (kind < 1.5) {
    // Sterling: engraved, the cuts gone dark with age.
    f0 = vec3(0.93, 0.915, 0.89);
    float cuts = max(work * 0.85, max(leaf * 0.8, max(rib, band) * 0.35));
    dark = 1.0 - 0.80 * max(cuts, ink * 0.97);
    f0 = mix(f0, vec3(0.70, 0.50, 0.24), ink * 0.5);
    sharp = 80.0;
    // Brushed very lightly.
    nb += Ud * 0.05 * (noise(vec2(u * 90.0, q.y * 7.0)) - 0.5);
    coat = 0.0; cut = 1.0; raised = -0.8;
  } else if (kind < 2.5) {
    // Olive wood: honey, with dark figure running along it.
    float wob = noise(vec2(q.y * 2.3, q.x * 1.6 + 3.0)) + 0.5 * noise(vec2(q.y * 5.1 + 7.0, q.z * 3.0));
    float ring = length(q.xz * vec2(1.0, 0.85) + vec2(0.66, 0.42)) + 0.17 * wob;
    float fig = noise(vec2(ring * 13.0, q.y * 0.55 + 2.0));
    float fine = noise(vec2(ring * 60.0, q.y * 1.7));
    float pores = noise(vec2(ang * 34.0 + ring * 40.0, q.y * 9.0));
    base = mix(vec3(0.46, 0.215, 0.070), vec3(1.05, 0.64, 0.27), smoothstep(0.16, 0.60, fig));
    base = mix(base, vec3(0.095, 0.036, 0.014), smoothstep(0.64, 0.80, fig) * 0.88);
    base *= 0.76 + 0.30 * fine + 0.12 * pores;
    float burn = max(ink, max(work * 0.85, max(leaf * 0.65, band * 0.6 * tip)));
    base = mix(base, vec3(0.040, 0.016, 0.008), burn * 0.90);
    f0 = vec3(0.030); sharp = 26.0; coat = 0.30 * (1.0 - burn);
    cut = 1.0; raised = -0.7;
  } else {
    // Sea-green cut glass with gold letters.
    float metalA = clamp(max(max(ink, stick), max(band, work * 0.9)), 0.0, 1.0);
    f0 = mix(vec3(0.055), vec3(1.0, 0.73, 0.34), metalA);
    coat = 1.0 - metalA; glass = 1.0 - metalA;
    sharp = mix(420.0, 80.0, metalA);
    cut = 0.0; raised = 0.8;
  }
  nb = normalize(nb - (Ud * dl.x + vec3(0.0, dl.y, 0.0)) * mix(1.1, -1.5, cut) - (Ud * dw.x + vec3(0.0, dw.y, 0.0)) * raised * 1.0);

  vec3 n = normalize(A.xyz * nb.x + B.xyz * nb.y + C * nb.z);
  vec3 P = vec3(D.x, D.z, -D.y / SA) + (A.xyz * q.x + B.xyz * q.y + C * q.z) * S;
  float nv = clamp(dot(n, -rd), 0.0, 1.0);
  vec3 r = reflect(rd, n);
  float f5 = 1.0 - nv; f5 *= f5 * f5 * f5;
  // The outline of a body too fast to see is no edge that could shine.
  f5 *= 1.0 - 0.92 * blur;
  float ao = 0.40 + 0.60 * smoothstep(-0.05, 0.75 * S, P.y);
  vec3 F = f0 + (1.0 - f0) * f5 * mix(0.45, 0.85, coat);

  vec3 env = roomSeen(r, uMode.y) * 1.25 + row9(P, r, sharp) * (0.9 + sharp * 0.011) * uMode.y;
  vec3 lit = toyLight(P, n);
  vec3 c = base * lit * ao * dark;
  c += F * env * mix(ao, 1.0, 0.35) * dark;
  // Metal is a little dull too, or it would vanish against the dark.
  c += f0 * step(0.2, f0.r) * lit * 0.44 * dark * ao;
  c += toyRim(P, n, nv) * (0.18 + 0.62 * coat) * ao * (1.0 - 0.90 * blur);

  // Glass: what lies behind it, bent twice, coloured by the way through.
  if (glass > 0.01) {
    vec3 t1 = refract(rd, n, 0.68);
    vec3 tb = vec3(dot(t1, A.xyz), dot(t1, B.xyz), dot(t1, C));
    vec3 inv = 1.0 / (tb + (step(0.0, tb) * 2.0 - 1.0) * 1e-4);
    vec3 mid = vec3(0.0, 0.94, 0.0);
    vec3 tm = (sign(inv) * vec3(0.47, 0.48, 0.47) - (q - mid)) * inv;
    float len = max(min(tm.x, min(tm.y, tm.z)), 0.02);
    vec3 x = q + tb * len - mid;
    vec3 ne = step(tm, vec3(len + 1e-4)) * sign(tb);
    // The far side is cut in diamonds.
    vec2 cu = vec2(x.x + x.z + x.y, x.x + x.z - x.y) * 4.6;
    vec2 tri = abs(fract(cu) - 0.5) * 4.0 - 1.0;
    vec2 facet = clamp(tri * 3.0, -1.0, 1.0) * 0.42;
    ne = normalize(ne + vec3(facet.x + facet.y, facet.x - facet.y, facet.x + facet.y) * 0.5 * (1.0 - abs(ne)));
    vec3 nw = normalize(A.xyz * ne.x + B.xyz * ne.y + C * ne.z);
    vec3 t2 = refract(t1, -nw, 1.47);
    if (dot(t2, t2) < 0.1) t2 = reflect(t1, -nw);
    vec3 thru = roomSeen(t2, uMode.y) * 1.9 + row9(P, t2, 30.0) * 1.3 * uMode.y + row9(P, t2, 160.0) * 5.0 * uMode.y;
    // Light gathered inside from the candles above.
    thru += vec3(0.8, 0.75, 0.55) * uMode.y * 0.10 * (1.0 + 1.5 * smoothstep(0.55, 1.0, abs(facet.x + facet.y)));
    vec3 tint = exp(-vec3(2.1, 0.46, 0.38) * (0.25 + len * 1.1));
    c += glass * (thru * tint + vec3(0.008, 0.060, 0.060) * lit * 1.4) * (1.0 - f5);
    vec2 star = abs(fract(cu * 0.5) - 0.5);
    c += glass * vec3(0.7, 0.95, 0.85) * smoothstep(0.10, 0.0, min(star.x, star.y)) * 0.06 * uMode.y;
  }
  // The letter it lands on lights up.
  c += vec3(1.0, 0.70, 0.28) * ink * B.w * 1.7 * smoothstep(0.55, 0.85, n.y);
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

vec3 film(vec3 c) { return 1.0 - exp(-max(c, 0.0) * 1.35); }

// The sheet: four dreidels in a row of squares uToy.x wide, and below,
// half as big, the four as the table mirrors them.
vec4 dreidelSheet(vec2 frag) {
  float cell = uToy.x, sg = 1.0, px = uToy.y;
  vec2 f = frag;
  if (f.y > cell) { f.y -= cell; cell *= 0.5; px *= 0.5; sg = -1.0; }
  float kind = floor(f.x / cell);
  vec2 p = (vec2(f.x - kind * cell, f.y) - cell * 0.5) * vec2(1.0, -1.0) / px;
  vec4 D = uD0, A = uA0, B = uB0;
  if (kind > 0.5) { D = uD1; A = uA1; B = uB1; }
  if (kind > 1.5) { D = uD2; A = uA2; B = uB2; }
  if (kind > 2.5) { D = uD3; A = uA3; B = uB3; }
  if (kind > 3.5) D.w = 0.0;
  // The mirror trembles with the table.
  if (sg < 0.0) p.x += uPond.z * 1.5 * sin(p.y * 13.0 + uTime * 9.0);
  vec4 h = findTop(p, D, A, B, kind, sg, px);
  vec3 c = film(paintTop(h.xyz, D, A, B, kind, sg, px));
  return vec4(c, 1.0) * h.w;
}

// ---- gelt -----------------------------------------------------------------

// Creases in foil: the slope of a crumpled sheet at p.
vec2 crumple(vec2 p) {
  vec2 s = vec2(0.0);
  float a = 1.0;
  for (int i = 0; i < 4; i++) {
    // Each fold is a ridge between two flat planes.
    float an = float(i) * 2.1 + 0.7;
    vec2 d = vec2(cos(an), sin(an));
    float w = dot(p, d) * (1.7 + float(i) * 1.3) + 1.6 * noise(p * 1.3 + float(i) * 9.0);
    s += d * (step(0.5, fract(w)) * 2.0 - 1.0) * a * (0.35 + 0.65 * noise(p * 2.0 + float(i) * 5.0));
    a *= 0.75;
  }
  return s;
}

// What gold sees when the candles stand in direction +y (r.z is up).
vec3 goldSees(vec3 r) {
  float el = r.z;
  float to = r.y / max(length(r.xy), 1e-3);
  vec3 c = vec3(0.10, 0.075, 0.060);
  // The flames, and the glow round them.
  c += vec3(1.0, 0.86, 0.60) * 2.1 * exp(-sq((el - 0.46) / 0.17)) * smoothstep(0.25, 0.95, to);
  c += vec3(0.95, 0.62, 0.30) * 0.75 * smoothstep(-0.4, 0.8, to) * smoothstep(0.0, 0.5, el);
  // The night over the table's far edge, and the dark room behind us.
  c += vec3(0.10, 0.17, 0.40) * exp(-sq((el - 0.10) / 0.14)) * smoothstep(0.0, 0.8, to);
  c += vec3(0.22, 0.24, 0.30) * exp(-sq((el - 0.62) / 0.16) - sq((r.x + 0.45) / 0.22)) * smoothstep(0.1, -0.6, to);
  c += vec3(0.42, 0.26, 0.13) * smoothstep(0.7, 1.0, el);
  return c;
}

// The coins' sheet, 8 x 8 cells of [-1.1, 1.1]. Columns: which way the
// light comes from. Rows: four gold faces, chocolate, half unwrapped, the
// opened foil, and a row of odds and ends (see MenorahGelt).
vec4 coins(vec2 frag) {
  vec2 cell = uSize / 8.0;
  vec2 ij = floor(frag / cell);
  vec2 f = (fract(frag / cell) - 0.5) * vec2(2.2, -2.2);
  float e = 2.2 / cell.x;
  float r = length(f), row = ij.y;
  float an = atan(f.y, f.x);

  // Height of the embossing, read from the drawn sheet.
  float design = min(row, 3.0);
  if (row > 4.5) design = 0.0;
  if (row > 3.5 && row < 4.5) design = 1.0;
  vec2 g = clamp(f * vec2(0.5, -0.5) / 0.84 + 0.5, 0.01, 0.99);
  vec2 uv = vec2((g.x + design) * 0.25, (g.y + 2.0) / 3.0);
  const vec2 d = vec2(1.5 / 1024.0, 1.5 / 768.0);
  vec2 s = vec2(texture(uGlyph, uv + vec2(d.x, 0.0)).g - texture(uGlyph, uv - vec2(d.x, 0.0)).g,
                texture(uGlyph, uv - vec2(0.0, d.y)).g - texture(uGlyph, uv + vec2(0.0, d.y)).g) * 3.4 * step(r, 0.80);
  float relief = texture(uGlyph, uv).g * step(r, 0.80);

  vec2 rd_ = f / max(r, 1e-3), tg = vec2(-rd_.y, rd_.x);
  // Raised rim with pleats where the foil is folded round the edge.
  float pleat = sin(an * 46.0 + 3.0 * noise(rd_ * 4.0)) * smoothstep(0.84, 0.98, r);
  vec2 rim = rd_ * (smoothstep(0.80, 0.86, r) * smoothstep(0.92, 0.86, r) * -1.0 + smoothstep(0.93, 1.0, r) * 1.6);
  vec2 foil = -s * 1.0 + rim + tg * pleat * 0.30 + crumple(f * 1.6 + design * 4.0) * 0.022;
  vec2 choc = -s * 0.85 + rim * 0.9 + (vec2(noise(f * 9.0), noise(f * 9.0 + 5.0)) - 0.5) * 0.10;

  // Turn the light: the candles stand at azimuth k * 45 degrees.
  float az = ij.x * 0.78539816;
  vec2 ax = vec2(cos(az), sin(az));
  vec3 V = normalize(vec3(0.0, -0.90, 0.52));
  float a = clamp((1.0 - r) / e + 0.5, 0.0, 1.0);
  // Half unwrapped: a ragged tear, the foil's lip curling up along it.
  float tear = f.y * 0.80 + f.x * 0.60 + 0.02 + 0.16 * (noise(f.xy * vec2(3.1, 3.7) + 2.0) - 0.5) + 0.07 * (noise(f * 11.0) - 0.5);
  float bare = row > 4.5 && row < 5.5 ? smoothstep(e, -e, -tear) : 0.0;
  if (row > 3.5 && row < 4.5) bare = 1.0;
  float lip = row > 4.5 && row < 5.5 ? exp(-sq((tear + 0.07) / 0.06)) : 0.0;
  foil += vec2(0.60, 0.80) * lip * 1.3 * sin(tear * 60.0 + f.x * 9.0);
  vec2 sl = mix(foil, choc, bare);
  if (row > 5.5 && row < 6.5) {
    // The opened foil: a crumpled sheet with a ragged, pointed edge.
    float edge = 0.86 + 0.13 * cos(an * 7.0 + 1.0) + 0.09 * noise(rd_ * 5.0) + 0.05 * noise(rd_ * 17.0);
    a = clamp((edge - r) / e, 0.0, 1.0);
    sl = crumple(f * 2.6) * 0.42 + crumple(f * 5.3 + 3.0) * 0.20 + rd_ * 0.35 * smoothstep(0.5, 1.0, r);
    bare = 0.0; relief = 0.0;
  }
  vec3 n = normalize(vec3(sl, 1.0));
  // Into the light's frame (candles at +y).
  n = vec3(dot(n.xy, vec2(ax.y, -ax.x)), dot(n.xy, ax), n.z);
  vec3 R = reflect(-V, n);
  R.z = abs(R.z);
  float lam = max(dot(n, normalize(vec3(0.0, 0.62, 0.78))), 0.0);
  float ao = 0.72 + 0.28 * smoothstep(0.0, 0.5, relief + smoothstep(0.62, 0.86, r));
  vec3 gold = vec3(1.0, 0.66, 0.235);
  vec3 col = gold * (goldSees(R) * 0.92 + 0.20 * lam) * ao;
  vec3 ch = vec3(0.150, 0.062, 0.028) * (0.35 + 1.5 * lam) + goldSees(R) * vec3(0.10, 0.080, 0.065);
  // Foil shadows the chocolate beside the tear.
  ch *= 1.0 - 0.55 * exp(-sq((tear - 0.03) / 0.05)) * step(4.6, row);
  // Gold goes redder as it darkens, never green.
  col *= mix(vec3(1.10, 0.80, 0.62), vec3(1.0), smoothstep(0.05, 0.55, col.r));
  col = mix(col, ch * (0.8 + 0.2 * ao), bare);
  col = film(col * 1.15);

  if (row > 6.5) {
    // Odds and ends: 0..3 soft coins that fall close to the eye, 4 the
    // rim's foil, 5 the rim's chocolate, 6 a soft spot, 7 a star glint.
    float k = ij.x;
    if (k < 3.5) {
      a = smoothstep(1.06, 0.74, r);
      float hi = 0.5 + 0.5 * f.y;
      col = film(gold * (0.20 + 0.95 * hi * hi + 0.55 * smoothstep(0.60, 0.80, r) * smoothstep(0.98, 0.84, r) * hi + 0.10 * relief));
      col *= vec3(1.12, 0.92, 0.80);
    } else if (k < 5.5) {
      vec2 t = fract(frag / cell);
      float w = 0.5 + 0.5 * sin(t.x * 6.2831853 * 6.0 + 2.0 * noise(vec2(t.x * 24.0, 1.0)));
      float roll = sqrt(clamp(1.0 - sq(t.y * 2.0 - 1.0), 0.0, 1.0));
      a = 1.0;
      col = k < 4.5 ? film(gold * vec3(1.05, 0.88, 0.75) * (0.16 + 0.95 * w * w * roll + 0.42 * roll)) : film(vec3(0.17, 0.070, 0.032) * (0.7 + 1.6 * roll));
    } else if (k < 6.5) {
      a = sq(smoothstep(1.0, 0.0, r));
      col = vec3(1.0);
    } else {
      float s4 = exp(-abs(f.x) * 26.0) * exp(-abs(f.y) * 3.6) + exp(-abs(f.y) * 26.0) * exp(-abs(f.x) * 3.6);
      a = clamp((s4 + 0.9 * exp(-r * r * 60.0)) * smoothstep(1.0, 0.6, r), 0.0, 1.0);
      col = vec3(1.0);
    }
  }
  return vec4(col, 1.0) * a;
}

// ---- the oil jug, its lamp and the plate of sufganiyot --------------------

float oval(vec3 p, vec3 r) {
  float a = length(p / r), b = length(p / (r * r));
  return a * (a - 1.0) / max(b, 1e-3);
}

const vec3 WICK = vec3(1.66, 0.40, 0.62);

float jugR(float y) {
  float r = 0.145 + 0.40 * exp(-sq((y - 0.60) / 0.36));
  r += 0.085 * exp(-sq((y - 1.46) / 0.06)) + 0.10 * exp(-sq(y / 0.055));
  return r;
}

// Distance, and what it is: 1 clay jug, 2 stopper, 3 lamp, 4 wick.
vec2 jugD(vec3 q) {
  float rad = length(q.xz);
  float jug = max((rad - jugR(q.y)) * 0.70, max(-q.y, q.y - 1.50));
  // Two small handles from shoulder to neck.
  vec3 hp = vec3(abs(q.x) - 0.235, q.y - 1.12, q.z);
  float ring = length(vec2(length(hp.xy * vec2(1.0, 0.82)) - 0.215, hp.z * 0.8)) - 0.048;
  jug = min(jug, max(ring, 0.10 - hp.x - 0.10) * 0.85);
  vec2 d = vec2(jug, 1.0);
  float stop_ = max(rad - 0.125 + 0.02 * (q.y - 1.5), abs(q.y - 1.53) - 0.10) - 0.02;
  if (stop_ < d.x) d = vec2(stop_, 2.0);
  // The lamp: a round, flattened body with a spout.
  vec3 l = q - vec3(1.12, 0.0, 0.42);
  float body = oval(l - vec3(0.0, 0.17, 0.0), vec3(0.42, 0.20, 0.38));
  float along = clamp(dot(l.xz, vec2(0.92, 0.33)), 0.0, 0.56);
  vec3 sp = l - vec3(along * 0.94, 0.17 + 0.17 * along, along * 0.34);
  float spout = (length(sp * vec3(1.0, 1.15, 1.0)) - mix(0.17, 0.085, along / 0.56)) * 0.85;
  float k = clamp(0.5 + 0.5 * (spout - body) / 0.09, 0.0, 1.0);
  float lamp_ = mix(spout, body, k) - 0.09 * k * (1.0 - k);
  // Its filling hole, with a raised ring.
  float lr = length(l.xz);
  lamp_ = min(lamp_, length(vec2(lr - 0.19, l.y - 0.345)) - 0.024);
  lamp_ = max(lamp_, 0.15 - length(l - vec3(0.0, 0.40, 0.0)));
  lamp_ = max(lamp_, -l.y);
  if (lamp_ < d.x) d = vec2(lamp_, 3.0);
  float wick = length(q - (WICK - vec3(0.02, 0.09, 0.0))) - 0.040;
  if (wick < d.x) d = vec2(wick, 4.0);
  return d;
}

vec3 bunAt(float i) {
  if (i < 0.5) return vec3(-0.66, 0.42, 0.20);
  if (i < 1.5) return vec3(0.02, 0.42, 0.50);
  if (i < 2.5) return vec3(0.68, 0.42, 0.16);
  if (i < 3.5) return vec3(0.36, 0.42, -0.52);
  if (i < 4.5) return vec3(-0.40, 0.42, -0.50);
  if (i < 5.5) return vec3(-0.30, 0.86, 0.02);
  return vec3(0.38, 0.85, -0.04);
}

// 1 dish, 2 dough, 3 jelly; z is which bun.
vec3 plateD(vec3 q) {
  float rad = length(q.xz);
  // A footed silver dish with a turned-up lip.
  float dishY = 0.13 + 0.12 * smoothstep(0.55, 1.18, rad) + 0.02 * smoothstep(1.10, 1.16, rad);
  float dish = max((abs(q.y - dishY) - 0.026) * 0.85, rad - 1.20 - 0.018 * cos(atan(q.z, q.x) * 24.0));
  dish = min(dish, max(rad - 0.42 - 0.12 * smoothstep(0.07, 0.0, q.y), max(-q.y, q.y - 0.14)));
  vec3 d = vec3(dish, 1.0, 0.0);
  for (int i = 0; i < 7; i++) {
    vec3 at = bunAt(float(i));
    vec3 p = q - at;
    float tilt = (hash1(vec2(float(i), 3.0)) - 0.5) * 0.45;
    p.xy = mat2(cos(tilt), sin(tilt), -sin(tilt), cos(tilt)) * p.xy;
    float b = oval(p, vec3(0.385, 0.265, 0.385));
    if (b < d.x) d = vec3(b, 2.0, float(i));
    // Jelly welling out of the top, one drop running down.
    vec3 j = p - vec3(0.03, 0.262, 0.05);
    float je = oval(j, vec3(0.115, 0.062, 0.115));
    vec3 dr = p - vec3(0.10, 0.205, 0.205);
    je = min(je, oval(dr, vec3(0.045, 0.060, 0.055)));
    if (je < d.x) d = vec3(je, 3.0, float(i));
  }
  return d;
}

float toyD(vec3 q, float which) { return which < 0.5 ? jugD(q).x : plateD(q).x; }

vec3 dull(vec3 P, vec3 n, vec3 light) {
  vec3 L = light - P;
  float d2 = dot(L, L);
  return vec3(1.0, 0.58, 0.24) * max(dot(n, L) * inversesqrt(d2) * 0.85 + 0.15, 0.0) / (0.30 + d2);
}

// Cells of the sheet, uToy.x x uToy.x * 0.8: across, the jug and the plate;
// down, as the candles light them and what the jug's own lamp adds.
vec4 stillLife(vec2 frag) {
  vec2 cell = vec2(uToy.x, uToy.x * 0.8);
  vec2 ij = floor(frag / cell);
  float px = uToy.y;
  vec2 p = (frag - ij * cell - vec2(cell.x * 0.5, cell.y * 0.80)) * vec2(1.0, -1.0) / px;
  float which = ij.x;
  vec4 spot = which < 0.5 ? uD0 : uD1;
  vec2 mid = vec2(which < 0.5 ? 0.62 : 0.0, 0.0);
  vec3 rd = vec3(0.0, -SD, -CD), U = vec3(0.0, CD, -SD);
  vec3 ro = vec3(p.x + mid.x, 0.0, 0.0) + U * p.y - rd * 2.6;
  float t = 0.0, near = 1e3, tn = 0.0;
  for (int k = 0; k < 90; k++) {
    float d = toyD(ro + rd * t, which);
    if (d < near) { near = d; tn = t; }
    if (d < 0.0015 || t > 5.0) break;
    t += d * 0.8;
  }
  float cov = clamp(1.0 - (near - 0.002) * px, 0.0, 1.0);
  vec3 q = ro + rd * tn;
  const vec2 h = vec2(0.006, -0.006);
  vec3 n = normalize(h.xyy * toyD(q + h.xyy, which) + h.yyx * toyD(q + h.yyx, which) + h.yxy * toyD(q + h.yxy, which) + h.xxx * toyD(q + h.xxx, which));
  vec3 P = vec3(spot.x, 0.0, -spot.y / SA) + (q - vec3(mid.x, 0.0, 0.0)) * spot.w;
  vec3 id = which < 0.5 ? vec3(jugD(q), 0.0) : plateD(q);

  vec3 base, f0 = vec3(0.045);
  float sharp = 40.0, gloss = 0.5;
  if (which < 0.5) {
    // Fired clay with a painted band, and wheel marks.
    float a = atan(q.x, q.z);
    base = mix(vec3(0.38, 0.185, 0.100), vec3(0.54, 0.31, 0.18), fbm(vec2(a * 3.0, q.y * 7.0) + id.y * 7.0));
    base *= 0.86 + 0.14 * sin(q.y * 95.0 + 2.0 * noise(vec2(a * 4.0, q.y * 3.0)));
    if (id.y < 1.5) {
      float bandY = abs(q.y - 0.74);
      float line = smoothstep(0.016, 0.008, abs(bandY - 0.125)) + smoothstep(0.010, 0.004, abs(bandY - 0.160));
      // Olive leaves along the band.
      float s = a * 3.0;
      float k = floor(s / 0.42);
      vec2 lf = vec2(s - (k + 0.5) * 0.42, q.y - 0.74);
      lf = mat2(0.80, 0.60, -0.60, 0.80) * (lf * vec2(0.45, 1.0) - vec2(0.0, (mod(k, 2.0) - 0.5) * 0.085));
      line += smoothstep(1.1, 0.8, length(lf / vec2(0.075, 0.024))) + smoothstep(0.010, 0.005, abs(q.y - 0.74));
      base = mix(base, vec3(0.045, 0.090, 0.30), clamp(line, 0.0, 1.0) * 0.88 * step(length(q.xz) - jugR(q.y), 0.02));
      // Oil has run down from the lip and left a glaze.
      gloss = 0.5 + 0.5 * smoothstep(1.0, 1.45, q.y);
    }
    if (id.y > 1.5 && id.y < 2.5) base = vec3(0.52, 0.36, 0.20) * (0.7 + 0.5 * noise(q.xy * 40.0));
    if (id.y > 3.5) base = vec3(0.03, 0.02, 0.015);
  } else if (id.y < 1.5) {
    f0 = vec3(0.92, 0.90, 0.87); base = vec3(0.05); sharp = 90.0; gloss = 1.0;
  } else if (id.y < 2.5) {
    vec3 at = q - bunAt(id.z);
    // Fried gold, with the pale belt where it floated in the oil.
    base = mix(vec3(0.60, 0.285, 0.085), vec3(0.80, 0.46, 0.17), noise(q.xz * 7.0 + q.y * 5.0));
    base = mix(base, vec3(0.93, 0.76, 0.48), exp(-sq((at.y + 0.02 * sin(atan(at.x, at.z) * 5.0)) / 0.055)) * 0.85);
    // Icing sugar, settled on top and dusted down the sides.
    float dust = noise(q.xz * 26.0) * 0.5 + noise(q.xz * 71.0 + q.y * 40.0) * 0.5;
    float sug = smoothstep(0.50, 0.95, n.y + (dust - 0.5) * 1.1);
    base = mix(base, vec3(0.97, 0.95, 0.93), sug);
    f0 = vec3(0.030) * (1.0 - sug); sharp = 14.0; gloss = 0.5;
  } else {
    base = vec3(0.42, 0.012, 0.030); f0 = vec3(0.06); sharp = 200.0; gloss = 2.0;
  }

  float ao = 1.0;
  for (int k = 1; k < 5; k++) {
    float s = 0.07 * float(k);
    ao -= max(s - toyD(q + n * s, which), 0.0) * 1.7 / float(k);
  }
  ao = clamp(ao, 0.15, 1.0) * (0.55 + 0.45 * smoothstep(0.0, 0.35, q.y));
  vec3 lampAt = which < 0.5 ? WICK + vec3(0.0, 0.16, 0.0) : vec3((uD0.x - spot.x) / spot.w + WICK.x, 0.5, 0.6 + (spot.y - uD0.y) / SA / spot.w);
  vec3 c;
  if (ij.y < 0.5) {
    // Shadow towards the candles.
    vec3 L = normalize(vec3(-P.x * 0.7, 5.6, -P.z));
    float sh = 1.0, s = 0.06;
    for (int k = 0; k < 18; k++) {
      sh = min(sh, 0.5 + 0.5 * toyD(q + L * s, which) / (0.09 * s));
      s += 0.075;
    }
    sh = 0.25 + 0.75 * smoothstep(0.0, 1.0, clamp(sh, 0.0, 1.0));
    float nv = clamp(dot(n, -rd), 0.0, 1.0);
    vec3 r = reflect(rd, n);
    float f5 = 1.0 - nv; f5 *= f5 * f5 * f5;
    vec3 lit = toyLight(P, n);
    lit += WARM * vec3(1.0, 1.1, 1.3) * pool(P, n) * 5.0 * (sh - 0.6);
    c = base * lit * ao;
    c += (f0 + (1.0 - f0) * f5 * 0.35) * gloss * (roomSeen(r, uMode.y) * 1.2 + row9(P, r, sharp) * (0.35 + sharp * 0.008)) * ao;
    c += toyRim(P, n, nv) * 0.45 * ao;
    if (which > 0.5 && id.y > 2.5) c += vec3(0.30, 0.010, 0.015) * pool(P, vec3(0.0, 1.0, 0.0)) * 3.0;
  } else {
    float into = which < 0.5 ? 1.0 : 0.8;
    c = (base + f0 * 0.5) * dull(q, n, lampAt) * 0.95 * ao * into;
    vec3 L = normalize(lampAt - q), r = reflect(rd, n);
    c += f0 * gloss * vec3(1.0, 0.62, 0.28) * pow(max(dot(r, L), 0.0), sharp) * 6.0;
    // Clay by the flame glows through.
    if (which < 0.5) c += vec3(0.9, 0.30, 0.06) * exp(-dot(q - WICK, q - WICK) * 16.0) * 0.7;
  }
  c = film(c);
  return vec4(c, 1.0) * cov;
}

// Where the hanukkiah hides what falls behind it.
vec4 cutout(vec2 p) {
  float a = hanukkiah(p, 1.0).a;
  for (int i = 0; i < 9; i++) {
    float x = float(i) - 4.0;
    vec2 q = p - vec2(x, (i == 4 ? TOP : ROW) + 0.42);
    a = max(a, smoothstep(1.15, 0.55, length(q / vec2(0.17, 0.52))));
  }
  return vec4(clamp(a, 0.0, 1.0));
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
  if (uMode.x > 5.5) {
    fragColor = cutout(p);
  } else if (uMode.x > 4.5) {
    fragColor = stillLife(frag);
  } else if (uMode.x > 3.5) {
    fragColor = dreidelSheet(frag) + live;
  } else if (uMode.x > 2.5) {
    fragColor = coins(frag);
  } else if (uMode.x > 1.5) {
    fragColor = bakeRelief(p);
  } else if (uMode.x > 0.5) {
    fragColor = bakeColour(p);
  } else {
    fragColor = vec4(picture(frag, p) + live, 1.0);
  }
}
