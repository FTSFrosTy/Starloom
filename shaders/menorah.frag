#version 460 core
#include <flutter/runtime_effect.glsl>

// Festival of Lights: a silver and brass hanukkiah on a table of dark
// polished stone, in front of a stone archway that opens on the night.
//
// How it stays cheap enough to run sharp:
// * Everything that never moves is worked out once per size by this same
//   shader (uMode, see menorah_bake.dart). The stone wall: its colour, and
//   how much light and shadow each group of candles throws on it. The sky
//   and (on canvas) the town. The hanukkiah: modelled and ray marched in
//   the round, its mirror image of the room, normals and material kept.
// * So a frame only looks these up and relights them: the nine flames, their
//   images in the metal, the wall's shadows shifting as they flicker.
// * Only the dreidels are marched live, each inside its own small circle.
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
uniform vec4 uMode;  // 0 live, bakes: 1 colour, 2 relief, 3 coins, 4 the wall's height, 5 hanukkiah; light gain; star boost; breeze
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
uniform sampler2D uSilver; // baked hanukkiah, see SHEET

out vec4 fragColor;

const float SA = 0.28;  // the camera looks down this much (sine)
const float CA = 0.96;
const float YC = 3.05;  // where the arms end
const float K = 0.56;   // how flat the arms' curves are
const float ROW = 4.42; // where the eight flames sit
const float TOP = 5.3;  // where the shamash's flame sits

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
const float RING = 1.62;   // the carved band round the opening

// What the hanukkiah's picture covers: x from -4.75 to 4.75, y from the top
// down. Three pictures side by side (what the metal mirrors; which way it
// faces and how near it is; what it is made of), seen from above and, in
// the second row, from below as the table mirrors it.
const vec3 SHEET = vec3(4.75, 5.5, 6.2);

// Small weathered holes, in patches.
float pits(vec2 p) {
  vec2 c = floor(p * 9.0), f = fract(p * 9.0);
  vec2 at = 0.3 + 0.4 * vec2(hash1(c), hash1(c + 7.0));
  float r = 0.08 + 0.20 * hash1(c + 13.0);
  return smoothstep(1.0, 0.3, length((f - at) * vec2(1.0, 1.3)) / r) * step(0.78, hash1(c + 3.0)) * smoothstep(0.42, 0.62, noise(p * 0.9 + 5.0));
}

// One dressed block: a flat chiselled margin round a raised, rougher face,
// the way old Jerusalem walls are cut. e: distance to its edges.
float ashlar(vec2 q, vec2 size, vec2 id, vec2 p, float bossy) {
  vec2 e = min(q, 1.0 - q) * size;
  float wear = noise(p * 5.0 + id) * 0.05 + noise(p * 15.0) * 0.018;
  float d = min(e.x, e.y);
  // Corners round off, and a chip is gone here and there.
  vec2 c = 0.18 - e;
  if (c.x > 0.0 && c.y > 0.0) d = 0.18 - length(c);
  d -= wear * 0.55;
  float chip = fbm(p * 2.9 + id * 5.0);
  d -= 0.30 * smoothstep(0.62, 0.82, chip);
  float face = smoothstep(0.018, 0.062, d);
  float mw = 0.13 + 0.05 * hash1(id + 31.0);
  float boss = smoothstep(mw - 0.03, mw + 0.11, d + 0.05 * noise(p * 6.0 + 3.0));
  float rough = fbm(p * 2.1 + id * 3.7) - 0.5;
  float r = 0.5 + hash1(id + 1.0) * 1.6;
  vec2 dq = mat2(cos(r), sin(r), -sin(r), cos(r)) * p;
  float strokes = noise(vec2(dq.x * 13.0, dq.y * 2.3)) - 0.5;
  float comb = noise(vec2(e.x < e.y ? p.y * 21.0 : p.x * 21.0, 3.0 + id.x)) - 0.5;
  float h = 0.040 * face;
  h += boss * bossy * (0.050 + 0.110 * rough + 0.012 * strokes);
  h += (1.0 - boss) * face * 0.007 * comb;
  h -= 0.020 * face * pits(p);
  // Lime mortar, a little below the face and never quite even.
  h += (1.0 - face) * (0.006 + 0.012 * noise(p * 9.0));
  return h + 0.014 * (hash1(id + 2.0) - 0.5) * face;
}

// A soft bump: 1 in the middle, 0 at the edge (d is a signed distance).
float bump(float d, float w) {
  float x = clamp(-d / w, 0.0, 1.0);
  return sqrt(x * (2.0 - x));
}

// A running vine with leaves and pomegranates, carved in low relief on a
// band: u runs along it, v across it (-1..1).
float vine(vec2 q) {
  const float P = 1.9; // one swing of the stem
  float ph = q.x / P * 6.28318;
  float sy = 0.27 * sin(ph);
  float slope = 0.27 * cos(ph) * 6.28318 / P;
  float h = 0.75 * bump(abs(q.y - sy) / sqrt(1.0 + slope * slope) - 0.052, 0.052);
  // In each bend of the stem hangs a fruit, with a leaf on either side.
  float n = floor(q.x / P * 2.0);
  float up = mod(n, 2.0) < 0.5 ? -1.0 : 1.0;
  vec2 c = vec2(q.x - (n + 0.5) * P * 0.5, (q.y - up * 0.10) * up);
  float fruit = length(c * vec2(1.0, 0.95)) - 0.165;
  h = max(h, 1.15 * bump(fruit, 0.16) * (0.90 + 0.10 * cos(atan(c.x, -c.y) * 9.0)));
  vec2 k = c - vec2(0.0, 0.215);
  float crown = max(abs(k.x) - 0.045 - 0.35 * k.y, abs(k.y) - 0.055);
  h = max(h, 0.85 * bump(crown, 0.03) * (0.6 + 0.4 * abs(cos(k.x * 34.0))));
  // Its stalk.
  h = max(h, 0.6 * bump(max(abs(c.x) - 0.022, abs(c.y + 0.24) - 0.09), 0.022));
  for (int s = -1; s <= 1; s += 2) {
    float fs = float(s);
    vec2 l = c - vec2(fs * 0.34, 0.06);
    float a = fs * 0.75;
    l = mat2(cos(a), -sin(a), sin(a), cos(a)) * l;
    l.y = abs(l.y);
    float leaf = length(l + vec2(0.0, 0.20)) - 0.285;
    h = max(h, 0.9 * bump(leaf, 0.07) * (0.72 + 0.28 * smoothstep(0.0, 0.03, l.y)));
  }
  return h;
}

// The wall's height at p, and the block it belongs to.
float wallH(vec2 p, out vec2 id) {
  float d = archD(p);
  float y = p.y - uRoom.z;
  if (d < RING) {
    // How far along the arch: 0 where it springs, counted up to the crown.
    float sx = p.x < 0.0 ? -1.0 : 1.0;
    float L = uRoom.y * 1.5708;
    float along = y < 0.0 ? y : atan(y, abs(p.x) + 1e-4) * uRoom.y;
    // The keystone sits astride the crown.
    float stones = floor(L / 1.35);
    float len = y < 0.0 ? 1.62 : L / (stones + 0.5);
    float st = along / len;
    id = vec2(floor(st) + 40.0, sx * 3.0 + (d < 0.0 ? 50.0 : 0.0));
    if (y > 0.0 && st >= stones) id.y = d < 0.0 ? 50.0 : 0.0;
    float fr = fract(st);
    float joint = min(fr, (y > 0.0 && st >= stones) ? 1.0 : 1.0 - fr) * len;
    float seam = smoothstep(0.012, 0.045, joint - 0.012 * noise(p * 9.0));
    if (d < 0.0) {
      float e = d + REVEAL;
      float h = (0.05 * smoothstep(0.0, 0.07, e - 0.02 * noise(p * 4.0)) + 0.045 * smoothstep(-0.12, 0.0, d)) * seam;
      h += 0.030 * (fbm(p * 2.4 + id) - 0.5) - 0.007 * pits(p);
      return h;
    }
    float w = 0.012 * (noise(p * 6.0) - 0.5);
    float h = 0.09;
    // From the opening out: a roll, a groove, the carved band, a row of
    // beads, and a bold hood over it all.
    h += 0.085 * bump(abs(d - 0.115) - 0.105 + w, 0.105);
    h -= 0.034 * bump(abs(d - 0.270) - 0.050, 0.050);
    float band = smoothstep(0.32, 0.345, d) * smoothstep(1.105, 1.08, d);
    h -= 0.030 * band;
    if (band > 0.0) {
      // A fruit hangs at the crown.
      float per = y < 0.0 ? 1.0 : (floor(L / 0.95) + 0.5) * 0.95 / L;
      float r = noise(p * 7.0);
      h += band * 0.082 * vine(vec2(along * per, d - 0.712)) * (0.86 + 0.14 * r);
      h += band * 0.010 * (noise(p * 16.0) - 0.5);
    }
    float bu = along / 0.158;
    vec2 bq = vec2((fract(bu) - 0.5) * 0.158, d - 1.185);
    h += 0.060 * bump(length(bq) - 0.066, 0.066) - 0.020 * bump(abs(d - 1.185) - 0.085, 0.02);
    h += 0.120 * bump(abs(d - 1.425) - 0.155 + w, 0.150);
    h -= 0.05 * bump(abs(d - 1.36) - 0.014, 0.014);
    h *= smoothstep(RING, RING - 0.035, d);
    h -= (1.0 - seam) * 0.045;
    h += 0.018 * (fbm(p * 3.4 + id * 2.0) - 0.5) - 0.014 * pits(p + 3.0);
    return h;
  }
  // Courses of different heights, five to a round.
  vec2 q = p / 1.45 + vec2(noise(p * 0.9), noise(p * 0.9 + 9.0)) * 0.05;
  float ty = q.y + 40.0;
  float k = floor(ty / 6.4), f = ty - k * 6.4;
  float y0 = 0.0, hh = 1.55, row = 0.0;
  if (f > 1.55) { y0 = 1.55; hh = 1.10; row = 1.0; }
  if (f > 2.65) { y0 = 2.65; hh = 1.45; row = 2.0; }
  if (f > 4.10) { y0 = 4.10; hh = 0.95; row = 3.0; }
  if (f > 5.05) { y0 = 5.05; hh = 1.35; row = 4.0; }
  row += k * 5.0;
  float fy = (f - y0) / hh;
  float cw = 2.35 + 1.0 * hash1(vec2(row, 3.0)) + 0.5 * (hh - 1.2);
  float x = q.x / cw + hash1(vec2(row, 7.0)) * 5.0;
  id = vec2(floor(x), row);
  // Every joint is somewhere else.
  float fx = fract(x);
  float bw = cw;
  float cut = 0.30 + 0.40 * hash1(id + 9.0);
  if (hash1(id + 5.0) > 0.45) {
    if (fx < cut) { fx = fx / cut; bw = cw * cut; }
    else { fx = (fx - cut) / (1.0 - cut); bw = cw * (1.0 - cut); id.x += 0.5; }
  }
  return ashlar(vec2(fx, fy), vec2(bw, hh) * 1.45, id, p, 0.75 + 0.5 * hash1(id + 17.0));
}

vec3 nightSky(vec2 p) {
  float y = clamp((p.y - uRoom.x) / (uRoom.z + uRoom.y - uRoom.x), 0.0, 1.0);
  vec3 c = mix(vec3(0.095, 0.170, 0.43), vec3(0.030, 0.074, 0.255), smoothstep(0.05, 0.45, y));
  c = mix(c, vec3(0.010, 0.022, 0.095), smoothstep(0.30, 1.0, y));
  // The Milky Way, faint: a slanting band with dark lanes in it.
  vec2 g = mat2(0.80, 0.60, -0.60, 0.80) * (p - vec2(-0.12 * uRoom.y, uRoom.z + 0.15 * uRoom.y));
  float lane = fbm(g * vec2(0.45, 1.3) + 4.0);
  float band = exp(-g.x * g.x * 0.20) * smoothstep(0.12, 0.6, y);
  float dust = fbm(g * vec2(1.5, 0.8) + 21.0);
  c += vec3(0.060, 0.074, 0.130) * band * smoothstep(0.25, 0.75, lane) * (0.4 + 1.1 * dust);
  c += vec3(0.055, 0.040, 0.060) * exp(-g.x * g.x * 0.9) * smoothstep(0.45, 0.8, dust) * smoothstep(0.12, 0.6, y);
  // The town's own glow on the air above it.
  c += vec3(0.20, 0.115, 0.055) * exp(-max(p.y - uRoom.x - 1.8, 0.0) * 0.80) * 0.40;
  // Shown as it will look; the live pass turns it back into light.
  return 1.0 - exp(-1.35 * c);
}

// Dark polished stone: near-black blue, smoky clouds, fine veins.
vec3 marble(vec2 g) {
  vec2 q = g * 0.30;
  vec2 w = vec2(fbm(q + 2.0), fbm(q + 8.0));
  float cloud = fbm(q * 1.7 + w * 2.0);
  float v = abs(fbm(q * 1.1 + w * 1.5 + 4.0) - 0.47);
  float v2 = abs(fbm(q * 2.6 + w * 2.2 + 14.0) - 0.5);
  vec3 c = mix(vec3(0.030, 0.036, 0.062), vec3(0.085, 0.100, 0.150), smoothstep(0.25, 0.75, cloud));
  c += vec3(0.42, 0.46, 0.56) * ((1.0 - smoothstep(0.0, 0.012, v)) * 0.16 + (1.0 - smoothstep(0.0, 0.07, v)) * 0.05) * smoothstep(0.35, 0.7, w.x + 0.15);
  c += vec3(0.62, 0.46, 0.24) * (1.0 - smoothstep(0.0, 0.012, v2)) * 0.14 * smoothstep(0.4, 0.65, w.y);
  c *= 0.90 + 0.20 * noise(g * 9.0);
  return c;
}

float dither(vec2 p) { return (hash1(p * uMap.z + 0.5) - 0.5) / 255.0; }

// The wall's height, in two bytes, and a number for each block.
vec4 bakeHeight(vec2 p) {
  if (p.y < uRoom.x - 0.1 || archD(p) < -REVEAL - 0.2) return vec4(0.2, 0.0, 0.0, 1.0);
  vec2 id;
  float h = clamp((wallH(p, id) + 0.1) * 2.0, 0.0, 0.999) * 255.0;
  return vec4(floor(h) / 255.0, fract(h), hash1(id + 4.0), 1.0);
}

float seenH(vec2 px) {
  vec2 v = texture(uRelief, (floor(px) + 0.5) / uSize).rg;
  return (floor(v.x * 255.0 + 0.5) + v.y) / 510.0 - 0.1;
}

// The stone itself: honey, cream and a few rosy blocks.
vec3 limestone(vec2 p, vec2 frag) {
  float r = texture(uRelief, (floor(frag) + 0.5) / uSize).b;
  float r2 = fract(r * 7.31), r3 = fract(r * 19.7);
  vec3 c = mix(vec3(0.80, 0.66, 0.46), vec3(0.93, 0.83, 0.66), r);
  c = mix(c, vec3(0.86, 0.66, 0.50), 0.75 * step(0.74, r2));
  c *= 0.86 + 0.26 * r3;
  float stain = fbm(p * 0.8 + 3.0);
  c *= 0.62 + 0.76 * stain;
  c = mix(c, c * vec3(0.86, 0.80, 0.70), smoothstep(0.52, 0.75, fbm(p * 2.3 + 11.0)));
  c *= 0.90 + 0.20 * noise(p * 13.0);
  return c;
}

// Colour. The wall: its stone under the night's cool light (square root);
// sky: as it will look; table: the stone itself.
vec4 bakeColour(vec2 p, vec2 frag) {
  if (p.y < uRoom.x) return vec4(marble(vec2(p.x, -p.y / SA)) + dither(p), 1.0);
  float d = archD(p);
  if (d < -REVEAL) return vec4(nightSky(p) + dither(p), 1.0);
  vec3 c = limestone(p, frag);
  float h = seenH(frag);
  float up = h - seenH(frag + vec2(0.0, 2.0)), rt = seenH(frag + vec2(2.0, 0.0)) - h;
  float k = uMap.z * 0.5;
  // The night's cool light: from the opening, and a breath of it all over.
  float m;
  if (d < 0.0) {
    m = 0.16 + 0.95 * exp(-(d + REVEAL) * 3.4) * (p.x < 0.0 ? 1.0 : 0.55);
  } else {
    m = 0.15 + 0.12 * exp(-d * 1.2);
  }
  m *= clamp(1.0 + 0.9 * k * (up * 0.7 - rt * 0.5), 0.25, 1.8);
  return vec4(sqrt(clamp(c * m, 0.0, 1.0)) + dither(p), 1.0);
}

// One candle group's light on the wall at P, with the shadows its raking
// light throws from every edge (square root, times the stone's own shade).
float raking(vec2 frag, vec3 P, vec3 n, vec3 from, float h) {
  vec3 L = from - P;
  float d2 = dot(L, L);
  float flat_ = length(L.xy);
  vec2 dir = L.xy / max(flat_, 1e-3);
  float rise = L.z / max(flat_, 1e-3) * 0.85;
  float sh = 1.0;
  float s = 1.2 / uMap.z;
  float j = 0.9 + 0.2 * hash1(frag);
  for (int k = 0; k < 13; k++) {
    float a = s * j;
    float over_ = seenH(frag + vec2(dir.x, -dir.y) * a * uMap.z) - (h + rise * a);
    sh = min(sh, 1.0 - over_ / (0.012 + 0.22 * a));
    s *= 1.36;
  }
  float lam = max(dot(n, L) * inversesqrt(d2) + 0.05, 0.0);
  return lam * (0.16 + 0.84 * smoothstep(0.0, 1.0, sh)) * 58.0 / (20.0 + d2 * 0.85 + 0.0035 * d2 * d2);
}

// Wall: light from the left candles, the right ones and the shamash.
// Table: how dull the polish is. Sky: stars, drawn over this on canvas.
vec4 bakeRelief(vec2 p, vec2 frag) {
  if (p.y < uRoom.x) {
    vec2 g = vec2(p.x, -p.y / SA);
    float r = smoothstep(0.35, 0.75, fbm(g * vec2(0.9, 0.7) + 31.0));
    float scr = noise(vec2(g.x * 1.2 + g.y * 0.4, g.y * 24.0 - g.x * 7.0));
    return vec4(r, noise(g * 5.0), scr, 1.0);
  }
  float d = archD(p);
  if (d < -REVEAL) return vec4(0.0, 0.0, 0.0, 1.0);
  float e = 1.0 / uMap.z;
  float h = seenH(frag);
  float gx = (seenH(frag + vec2(1.0, 0.0)) - seenH(frag - vec2(1.0, 0.0))) / (2.0 * e);
  float gy = (seenH(frag - vec2(0.0, 1.0)) - seenH(frag + vec2(0.0, 1.0))) / (2.0 * e);
  vec3 n = vec3(-gx, -gy, 1.0);
  float ao = 0.0;
  for (int k = 0; k < 8; k++) {
    float a = float(k) * 0.785 + 0.4;
    float rad = (k == 0 || k == 2 || k == 4 || k == 6) ? 0.05 : 0.13;
    ao += max(seenH(frag + vec2(cos(a), sin(a)) * rad * uMap.z) - h, 0.0) / rad;
  }
  ao = 1.0 / (1.0 + 0.42 * ao);
  vec3 P = vec3(p, -2.7 + h);
  if (d < 0.0) {
    // The wall's thickness turns to face the opening, and lies deeper in.
    vec2 in_ = p.y < uRoom.z ? vec2(-sign(p.x), 0.0) : -normalize(vec2(p.x, p.y - uRoom.z));
    n = vec3(in_ * 1.5, 0.45) + vec3(n.xy, 0.0) * 0.8;
    P.z = -3.0 + d * 1.3;
    ao *= 0.42 + 0.58 * smoothstep(-REVEAL, -REVEAL * 0.15, d);
  }
  n = normalize(n);
  // The corner where the table meets the wall is dim.
  ao *= 0.35 + 0.65 * smoothstep(0.0, 0.7, p.y - uRoom.x);
  vec3 a = vec3(raking(frag, P, n, vec3(-2.5, ROW + 0.5, 0.0), h),
                raking(frag, P, n, vec3(2.5, ROW + 0.5, 0.0), h),
                raking(frag, P, n, vec3(0.0, TOP + 0.5, 0.0), h));
  a *= ao * dot(limestone(p, frag), vec3(0.30, 0.55, 0.15)) * 1.5;
  return vec4(sqrt(clamp(a * 0.5, 0.0, 1.0)) + dither(p), 1.0);
}
// ---- light ----------------------------------------------------------------

// Four candles' light on a point: x is diffuse, y the flames' own mirror
// images (each a tall little shape, so the mirrored ray meets it at the
// height where it passes nearest).
vec2 lamps4(vec3 P, vec3 n, vec3 r, vec4 xs, vec4 h, vec4 power, float y0) {
  vec4 dx = xs - P.x;
  vec4 dh = sqrt(dx * dx + P.z * P.z + 0.01);
  vec4 aim = P.y + dh * r.y * inversesqrt(max(dot(r.xz, r.xz), 0.006));
  vec4 dy = clamp(aim, vec4(y0 + 0.06), y0 + 0.10 + h * 0.85) - P.y;
  vec4 d2 = dx * dx + dy * dy + P.z * P.z + 1e-3;
  vec4 i = inversesqrt(d2);
  vec4 s = max(1.0 - (r.x * dx + r.y * dy - r.z * P.z) * i, 0.0);
  vec4 dif = max((n.x * dx + n.y * dy - n.z * P.z) * i * 0.8 + 0.2, 0.0) / (0.7 + 0.45 * d2);
  vec4 spec = 1.9 * exp(-s * d2 * 26.0) + 0.40 * exp(-s * 13.0) + 0.55 * exp(-s * 60.0);
  return vec2(dot(dif, power), dot(spec, power));
}

vec2 lamps(vec3 P, vec3 n, vec3 r) {
  vec4 h1 = vec4(uF1.x, uF2.x, uF3.x, uF4.x), h2 = vec4(uF5.x, uF6.x, uF7.x, uF8.x);
  vec2 s = lamps4(P, n, r, vec4(-4.0, -3.0, -2.0, -1.0) + 0.4 * vec4(uF1.y, uF2.y, uF3.y, uF4.y), h1, h1 * vec4(uF1.z, uF2.z, uF3.z, uF4.z), ROW);
  s += lamps4(P, n, r, vec4(1.0, 2.0, 3.0, 4.0) + 0.4 * vec4(uF5.y, uF6.y, uF7.y, uF8.y), h2, h2 * vec4(uF5.z, uF6.z, uF7.z, uF8.z), ROW);
  return s + lamps4(P, n, r, vec4(0.4 * uF0.y), vec4(uF0.x), vec4(uF0.x * uF0.z, 0.0, 0.0, 0.0), TOP);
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

const vec3 SILVER = vec3(0.95, 0.93, 0.92);
const vec3 BRASS = vec3(1.0, 0.70, 0.33);

// ---- the hanukkiah --------------------------------------------------------
// Modelled in the round and drawn once per size into uSilver (uMode 5); the
// live picture only relights it.

vec2 pick(vec2 a, float d, float m) { return d < a.x ? vec2(d, m) : a; }

float box2(vec2 p, vec2 b, float r) {
  vec2 k = abs(p) - b + r;
  return length(max(k, 0.0)) + min(max(k.x, k.y), 0.0) - r;
}

float smin(float a, float b, float k) {
  float h = max(k - abs(a - b), 0.0) / k;
  return min(a, b) - h * h * k * 0.25;
}

// A cup and its drip pan. s: distance from its axis, height over the arm's
// end; a: angle round it. Kinds: 0 silver, 1 brass, 2 wax.
vec2 cup(vec2 s, float a) {
  vec2 r = vec2(max(s.x - 0.080, abs(s.y - 0.02) - 0.20), 0.0);
  r = pick(r, length((s - vec2(0.0, 0.01)) * vec2(1.0, 1.15)) - 0.158 - 0.014 * cos(a * 10.0) * smoothstep(0.04, 0.13, s.x), 1.0);
  float y = s.y - 0.165 - 0.90 * s.x * s.x;
  r = pick(r, max(abs(y) * 0.80 - 0.019, s.x - 0.400), 0.0);
  r = pick(r, length(s - vec2(0.400, 0.312)) - 0.034 - 0.007 * cos(a * 30.0), 1.0);
  float wall = 0.212 + 0.035 * smoothstep(0.30, 0.54, s.y);
  r = pick(r, max(box2(s - vec2(0.0, 0.39), vec2(wall, 0.150), 0.02) - 0.008 * cos(a * 14.0) * smoothstep(0.52, 0.46, s.y), 0.0 - s.y), 0.0);
  return pick(r, length(s - vec2(0.236, 0.545)) - 0.036, 1.0);
}

float tri(vec2 p, float r) { return max(-p.y, 0.8660254 * abs(p.x) + 0.5 * p.y) - r; }

vec2 stem(vec3 p) {
  float x = length(p.xz), a = atan(p.x, p.z);
  // The rod, open where the star is set.
  vec2 r = vec2(max(x - 0.105, max(max(0.55 - p.y, p.y - 3.95), 0.36 - abs(p.y - 3.22))), 0.0);
  // A gadrooned knop where each pair of arms leaves it, between collars.
  float k = clamp(floor((YC - p.y) / K + 0.5), 1.0, 4.0);
  float y = p.y - (YC - k * K);
  float kn = (length(vec2(x, y * 1.36)) - 0.262 - 0.020 * cos(a * 12.0) * smoothstep(0.08, 0.2, x)) * 0.72;
  r = pick(r, kn, 1.0);
  r = pick(r, length(vec2(x - 0.128, abs(y) - 0.225)) - 0.036, 0.0);
  // Up to the shamash: a collar, the star, a small knop.
  r = pick(r, length(vec2(x - 0.105, p.y - 2.775)) - 0.042, 1.0);
  r = pick(r, length(vec2(x, (p.y - 3.76) * 1.2)) - 0.125, 1.0);
  vec2 q = p.xy - vec2(0.0, 3.22);
  float c = length(q);
  r = pick(r, length(vec2(c - 0.405, p.z)) - 0.042 - 0.006 * cos(atan(q.x, q.y) * 40.0), 0.0);
  if (c < 0.46) {
    float s1 = abs(tri(q, 0.186)) - 0.024, s2 = abs(tri(vec2(q.x, -q.y), 0.186)) - 0.024;
    // Over and under, like two woven bands.
    float s = min(s1, s2);
    float d = length(max(vec2(s, abs(p.z) - 0.030), 0.0)) + min(max(s, abs(p.z) - 0.030), 0.0) - 0.012;
    r = pick(r, d, 1.0);
  }
  return r;
}

vec2 foot(vec3 p) {
  float x = length(p.xz), a = atan(p.x, p.z);
  vec2 s = vec2(x, p.y);
  vec2 r = vec2(box2(s - vec2(0.0, 0.045), vec2(1.55, 0.055), 0.035), 0.0);
  r = pick(r, (length(s - vec2(1.455, 0.115)) - 0.050 - 0.014 * cos(a * 64.0)) * 0.8, 1.0);
  r = pick(r, box2(s - vec2(0.0, 0.13), vec2(1.345, 0.085), 0.045), 0.0);
  r = pick(r, length(s - vec2(1.215, 0.215)) - 0.026, 1.0);
  // A cushion, lobed, that sweeps up into the stem.
  float u = clamp((x - 0.13) / 1.05, 0.0, 1.0);
  float up = 0.185 + 0.150 * sqrt(max(1.0 - u * u, 0.0)) + 0.40 * pow(1.0 - u, 3.4);
  float lobe = abs(cos(a * 9.0));
  up -= 0.050 * (1.0 - lobe) * (1.0 - lobe) * smoothstep(0.98, 0.80, u) * smoothstep(0.22, 0.42, u);
  r = pick(r, max((p.y - up) * 0.50, x - 1.18), 0.0);
  return pick(r, length(s - vec2(0.150, 0.665)) - 0.060, 1.0);
}

vec2 candle(vec3 p, float i) {
  // p from the middle of the cup's top; the wax is ROW - YC tall over it.
  float x = length(p.xz), a = atan(p.x, p.z);
  float hi = ROW - YC - 0.05;
  float tw = 0.0085 * cos(a * 3.0 + p.y * 17.0) * smoothstep(hi - 0.05, hi - 0.28, p.y);
  float lip = 0.022 * sin(a * 2.0 + i * 2.1) + 0.014 * sin(a * 5.0 + i);
  float d = max(max(x - 0.168 - tw, p.y - hi - lip), 0.40 - p.y);
  // Melted hollow at the top.
  d = max(d, -(length(vec2(x, (p.y - hi - 0.05) * 0.9)) - 0.140));
  // Runs of wax down the side.
  for (int k = 0; k < 3; k++) {
    float fk = float(k);
    float g = -1.15 + 1.05 * fk + 0.7 * sin(i * 3.7 + fk * 5.1);
    float len = 0.14 + 0.34 * fract(sin(i * 12.9 + fk * 4.7) * 43.7);
    vec3 q = p - vec3(sin(g) * 0.166, 0.0, cos(g) * 0.166);
    q.y -= clamp(q.y, hi - 0.02 - len, hi - 0.03);
    float w = 0.026 + 0.018 * smoothstep(hi - len * 0.5, hi - len, p.y);
    d = smin(d, length(q) - w, 0.045);
  }
  return vec2(d * 0.85, 2.0);
}

vec2 whole(vec3 p) {
  float ax = abs(p.x);
  vec2 r = foot(p);
  if (p.y > 0.4) r = pick(vec2(r.x, r.y), 9.0, 0.0);
  // The nearest of the four arms.
  float yy = min(p.y - YC, 0.0);
  float rho = length(vec2(ax, yy / K));
  float i = clamp(floor(rho + 0.5), 1.0, 4.0);
  vec2 g = vec2(ax, yy / (K * K)) / (i * i);
  float d = rho / i * (rho / i - 1.0) / max(length(g), 1e-3);
  float along = atan(ax, -yy / K) * i;
  float ang = atan(p.z, d);
  float tw = 0.009 * cos(ang * 4.0 + along * 9.5);
  float arm = max(length(vec2(d, p.z)) - 0.128 + 0.004 * i - tw, p.y - YC - 0.02);
  r = pick(r, arm * 0.8, 0.0);
  // A pomegranate half way up each, between silver collars.
  const float th = 0.84;
  vec2 at = i * vec2(sin(th), -K * cos(th));
  vec2 tg = normalize(vec2(cos(th), K * sin(th)));
  vec2 b = vec2(ax, p.y - YC) - at;
  vec3 l = vec3(dot(b, tg), dot(b, vec2(tg.y, -tg.x)), p.z);
  float ac = atan(l.y, l.z), rc = length(l.yz);
  r = pick(r, (length(vec2(l.x * 1.12, rc)) - 0.212 - 0.016 * cos(ac * 10.0) * smoothstep(0.06, 0.16, rc)) * 0.8, 1.0);
  r = pick(r, length(vec2(abs(l.x) - 0.215, rc - 0.112)) - 0.040, 0.0);
  // Cups and candles; the shamash's stand higher.
  float c = clamp(floor(ax + 0.5), 0.0, 4.0);
  float lift = c < 0.5 ? TOP - ROW : 0.0;
  vec3 q = vec3(ax - c, p.y - YC - lift, p.z);
  if (q.y > -0.4) {
    vec2 k = cup(vec2(length(q.xz), q.y), atan(q.x, q.z));
    r = pick(r, k.x, k.y);
    float side = p.x < 0.0 ? -c : c;
    k = candle(vec3(p.x - side, q.yz), side + 4.0);
    r = pick(r, k.x, k.y);
  }
  if (ax < 0.55) { vec2 k = stem(p); r = pick(r, k.x, k.y); }
  return r;
}

// What the old silver mirrors, apart from the flames themselves (those move,
// so they are added live): a dark room with tall cool windows behind the
// viewer, the candlelit table, the wall and the blue night in its arch.
vec3 mirrored(vec3 P, vec3 r) {
  float tt = -P.y / min(r.y, -1e-3);
  if (r.y < -0.015 && P.z + r.z * tt < 7.0) {
    vec2 g = P.xz + r.xz * tt;
    float rr = dot(g, g);
    vec3 c = vec3(0.95, 0.62, 0.34) * (0.34 / (1.0 + 0.055 * rr)) * (0.55 + 0.45 * smoothstep(1.0, 3.4, rr));
    // Streaks of candlelight on the polish.
    c += vec3(1.0, 0.62, 0.26) * 0.35 * exp(-rr * 0.03) * sq(sq(0.5 + 0.5 * cos(g.x * 6.28318)));
    c += vec3(0.075, 0.105, 0.21);
    return mix(vec3(0.030, 0.036, 0.070), c, smoothstep(-0.015, -0.10, r.y));
  }
  if (r.z < -0.02) {
    vec2 w = P.xy + r.xy * (-4.2 - P.z) / r.z;
    float d = archD(w) + REVEAL;
    float y = clamp((w.y - 2.0) / 10.0, 0.0, 1.0);
    vec3 sky = mix(vec3(0.16, 0.24, 0.58), vec3(0.030, 0.055, 0.20), y);
    vec3 wall = vec3(0.62, 0.42, 0.24) * 0.9 / (1.0 + 0.02 * dot(w - vec2(0.0, 5.0), w - vec2(0.0, 5.0)));
    return mix(sky, wall, smoothstep(-0.25, 0.25, d));
  }
  // Two tall arched windows high on the left, one low lamp-lit doorway to
  // the right, and a beamed ceiling.
  vec2 v = r.xy / max(r.z, 0.12);
  vec3 c = mix(vec3(0.095, 0.100, 0.140), vec3(0.018, 0.022, 0.046), smoothstep(0.0, 0.9, r.y));
  for (int k = 0; k < 2; k++) {
    vec2 q = v - vec2(-0.55 - 0.74 * float(k), 0.62);
    float top = q.y > 0.18 ? length(vec2(q.x, q.y - 0.18)) - 0.27 : max(abs(q.x) - 0.27, -q.y - 1.35);
    float pane = smoothstep(0.05, -0.03, top) * (1.0 - 0.75 * smoothstep(0.045, 0.02, abs(q.x))) * (1.0 - 0.75 * smoothstep(0.045, 0.02, abs(fract(q.y * 1.6 + 0.4) - 0.5) / 1.6));
    c += vec3(0.62, 0.80, 1.15) * pane * (1.15 - 0.3 * float(k));
  }
  // Their light across the floor.
  c += vec3(0.30, 0.34, 0.45) * smoothstep(0.02, -0.26, v.y) * (0.62 + 0.38 * cos(v.x * 3.4 + 0.9)) * smoothstep(-1.6, -0.5, v.y);
  float door = max(abs(v.x - 0.95) - 0.30, abs(v.y - 0.05) - 0.75);
  c += vec3(1.0, 0.56, 0.22) * 0.55 * smoothstep(0.08, -0.10, door);
  c += vec3(0.30, 0.15, 0.06) * smoothstep(0.35, 0.0, r.y) * 0.8;
  // A long cool strip, high up: it draws the crisp light line of polish.
  c += vec3(0.50, 0.60, 0.85) * smoothstep(0.80, 0.84, r.y) * smoothstep(0.93, 0.89, r.y) * 0.8;
  c += vec3(0.60, 0.34, 0.14) * smoothstep(0.55, 1.0, r.y) * 0.8;
  return c;
}

vec4 bakeSilver(vec2 frag) {
  vec2 c = frag / uSize * vec2(3.0, 2.0);
  vec2 ij = floor(c);
  c -= ij;
  vec2 q = vec2((c.x * 2.0 - 1.0) * SHEET.x, SHEET.y - c.y * SHEET.z);
  float px = uSize.x / (6.0 * SHEET.x);
  float sg = ij.y < 0.5 ? 1.0 : -1.0;
  vec3 rd = normalize(vec3(0.0, -0.2917 * sg, -1.0));
  float deep = q.y < 0.95 ? 1.75 : 0.50;
  vec3 ro = vec3(q, 0.0) - rd * deep;
  float t = 0.0, near = 1e3, tn = 0.0;
  for (int k = 0; k < 90; k++) {
    vec3 P = ro + rd * t;
    float d = whole(P).x;
    if (P.y < -0.012) d = max(d, 0.02);
    if (d < near) { near = d; tn = t; }
    if (d < 0.0012 || t > deep * 2.0) break;
    t += max(d * 0.85, 0.002);
  }
  float cov = clamp(1.0 - (near - 0.0012) * px, 0.0, 1.0);
  if (cov < 0.004) return vec4(0.0);
  vec3 P = ro + rd * tn;
  float kind = whole(P).y;
  vec3 n = vec3(0.0);
  for (int k = 0; k < 4; k++) {
    vec3 e = k == 0 ? vec3(1.0, -1.0, -1.0) : (k == 1 ? vec3(-1.0, -1.0, 1.0) : (k == 2 ? vec3(-1.0, 1.0, -1.0) : vec3(1.0)));
    n += e * whole(P + e * max(0.006, 0.35 / px)).x;
  }
  n = normalize(n);
  if (dot(n, rd) > -0.03) n = normalize(n - rd * (dot(n, rd) + 0.03));
  float ao = 0.0;
  for (int k = 1; k < 6; k++) {
    float a = 0.045 * float(k) * float(k) * 0.6;
    ao += clamp(1.0 - whole(P + n * a).x / a, 0.0, 1.0) * (1.0 - 0.14 * float(k));
  }
  ao = clamp(1.0 - 0.36 * ao, 0.0, 1.0);
  ao *= 0.35 + 0.65 * smoothstep(-0.02, 0.10, P.y);
  float wax = step(1.5, kind), brass = step(0.5, kind) * (1.0 - wax);
  vec3 o;
  if (ij.x > 1.5) {
    o = vec3(brass, wax, ao);
  } else if (ij.x > 0.5) {
    o = vec3(n.xy * 0.5 + 0.5, (P.z + 0.5) / 2.25);
  } else if (wax > 0.5) {
    float i = floor(abs(P.x) + 0.5);
    o = i < 0.5 ? vec3(0.95, 0.88, 0.76) : (mod(i, 2.0) < 0.5 ? vec3(0.93, 0.91, 0.87) : vec3(0.10, 0.25, 0.92));
  } else {
    vec3 r = reflect(rd, n);
    vec3 env = mirrored(P, r);
    // The piece mirrors itself, too.
    float s = 0.05, hit = 1.0;
    for (int k = 0; k < 22; k++) {
      float d = whole(P + n * 0.012 + r * s).x;
      hit = min(hit, 0.35 + 9.0 * d / s);
      if (d < 0.004 || s > 2.6) break;
      s += max(d, 0.02);
    }
    vec3 self_ = mix(vec3(0.17, 0.18, 0.25), vec3(0.72, 0.64, 0.55), smoothstep(-0.3, 0.6, r.y)) * 0.8;
    env = mix(self_, env, clamp(hit, 0.0, 1.0));
    float f = pow(1.0 - clamp(-dot(n, rd), 0.0, 1.0), 4.0);
    // Old metal: a hint of tarnish in the hollows, wear on the heights.
    float tar = noise(P.xy * 5.0 + P.z * 3.0) * 0.5 + noise(P.xy * 17.0) * 0.5;
    env *= 0.86 + 0.24 * tar;
    env = mix(env * mix(vec3(0.60, 0.54, 0.50), vec3(1.0), smoothstep(0.15, 0.60, ao)), env, f);
    vec3 tint = brass > 0.5 ? vec3(1.0, 0.72, 0.34) : vec3(0.95, 0.93, 0.92);
    env *= mix(tint, vec3(1.0), f * 0.7) * (0.46 + 0.54 * ao);
    o = sqrt(clamp(env * 0.62, 0.0, 1.0));
  }
  o += (hash1(frag + ij.x * 3.0) - 0.5) / 255.0;
  return vec4(clamp(o, 0.0, 1.0) * cov, cov);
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

// The hanukkiah at q (its own picture plane); sg is -1 in the reflection,
// which is blurred over soft (candle gaps) up and down.
vec4 hanukkiah(vec2 q, float sg, float soft) {
  vec2 a = vec2(q.x / SHEET.x * 0.5 + 0.5, (SHEET.y - q.y) / SHEET.z);
  float in_ = step(abs(a.x - 0.5), 0.497) * step(abs(a.y - 0.5), 0.497);
  a = clamp(a, 0.003, 0.997);
  if (sg < 0.0) a.y += 1.0;
  a *= vec2(1.0 / 3.0, 0.5);
  vec4 M = texture(uSilver, a);
  vec4 N = texture(uSilver, a + vec2(1.0 / 3.0, 0.0));
  vec4 T = texture(uSilver, a + vec2(2.0 / 3.0, 0.0));
  vec2 b = vec2(0.0, soft / SHEET.z * 0.5);
  float row = sg < 0.0 ? 0.5 : 0.0;
  M += texture(uSilver, vec2(a.x, clamp(a.y + b.y, row + 0.002, row + 0.498)));
  M += texture(uSilver, vec2(a.x, clamp(a.y - b.y, row + 0.002, row + 0.498)));
  float cov = M.a * in_ / 3.0;
  vec4 c = vec4(0.0);
  float px = uMap.z;
  if (cov > 0.004) {
    vec3 m = M.rgb / max(M.a, 0.004);
    vec3 t = T.rgb / max(T.a, 0.004);
    vec3 nz = N.rgb / max(N.a, 0.004);
    vec3 n = vec3(nz.xy * 2.0 - 1.0, 0.0);
    n.z = sqrt(max(1.0 - dot(n.xy, n.xy), 0.0));
    vec3 P = vec3(q.x, q.y, nz.z * 2.25 - 0.5);
    P.y += 0.2917 * sg * P.z;
    vec3 r = reflect(vec3(0.0, -0.280 * sg, -0.960), n);
    vec2 l = lamps(P, n, r);
    // Metal: what it mirrors, warmed as the flames rise, and the flames.
    float gain = uMode.y;
    vec3 tint = mix(SILVER, BRASS, t.r);
    vec3 e = m * m / 0.62 * mix(vec3(1.0), vec3(gain), vec3(0.75, 0.62, 0.22));
    e += WARM * vec3(1.0, 1.10, 1.30) * tint * (l.x * 0.055 * t.b + l.y * (0.25 + 0.75 * t.b));
    // Snares send a glint along it.
    float g = P.x + 0.35 * P.y - uPond.w;
    e += tint * vec3(1.0, 0.95, 0.86) * uGlint.x * exp(-g * g * 3.0) * (0.10 + 1.6 * sq(max(n.y * 0.5 + n.z * 0.75 - n.x * 0.35, 0.0))) * t.b;
    // Wax: skin lit by the others, and its own flame's light soaking down.
    float ci = clamp(floor(abs(q.x) + 0.5), 0.0, 4.0);
    float base = ci < 0.5 ? TOP : ROW;
    vec4 F = flameOf(ci < 0.5 ? 0.0 : (q.x < 0.0 ? 5.0 - ci : 4.0 + ci));
    float lit = F.x * F.z;
    float down = max(base - 0.05 - P.y, 0.0);
    vec3 w = m * (WARM * vec3(1.0, 1.32, 2.0) * l.x * 0.46 + vec3(0.075, 0.095, 0.155) * (0.5 + 0.5 * n.z)) * (0.35 + 0.65 * t.b);
    float blue = smoothstep(0.2, 0.6, m.b - m.r);
    vec3 deep = mix(vec3(1.0, 0.60, 0.28), vec3(0.16, 0.30, 1.30), blue);
    vec3 hot = mix(vec3(1.0, 0.68, 0.32), vec3(0.85, 0.62, 0.95), blue);
    float skin = 0.42 + 0.58 * n.z;
    w += lit * skin * (0.55 + 0.45 * t.b) * (hot * 1.25 * exp(-down * 11.0) + deep * (0.92 * exp(-down * 3.0) + 0.17));
    // Wet wax shines.
    w += vec3(1.0, 0.86, 0.66) * l.y * 0.10;
    c = vec4(mix(e, w, smoothstep(0.35, 0.65, t.g)), cov);
  }
  // The wick curls over a little, its end glowing.
  float ax = abs(q.x);
  float ci = clamp(floor(ax + 0.5), 0.0, 4.0);
  float base = ci < 0.5 ? TOP : ROW;
  if (abs(ax - ci) < 0.12 && q.y > base - 0.20 && q.y < base + 0.12) {
    vec4 F = flameOf(ci < 0.5 ? 0.0 : (q.x < 0.0 ? 5.0 - ci : 4.0 + ci));
    float xs = q.x - (q.x < 0.0 ? -ci : ci);
    float wt = clamp((q.y - (base - 0.14)) / 0.21, 0.0, 1.0);
    float bend = (mod(ci, 2.0) < 0.5 ? 0.035 : -0.03) * wt * wt + F.y * 0.03 * wt;
    float wc = clamp(0.5 - (abs(xs - bend) - 0.017) * px, 0.0, 1.0) * step(base - 0.14, q.y) * clamp((base + 0.07 - q.y) * px + 0.5, 0.0, 1.0);
    float lit = F.x * F.z;
    over(c, mix(vec3(0.030, 0.020, 0.020), vec3(1.9, 0.50, 0.09), wt * wt * wt * clamp(max(F.w, 0.0) + 0.5 * lit, 0.0, 1.0)), wc);
  }
  return c;
}

// ---- flames ---------------------------------------------------------------

// Light added by one flame near it.
vec3 flame(vec2 p, float x, float y, vec4 F, float blur) {
  vec2 q = p - vec2(x, y);
  float h = F.x;
  float lo = min(F.y, 0.0) - 0.42, hi = max(F.y, 0.0) + 0.42;
  if (h * F.z < 0.004 || q.x < lo || q.x > hi || q.y < -0.25 || q.y > h * 1.15 + 0.15) return vec3(0.0);
  float t = (q.y + 0.045) / (h + 0.045);
  float up = clamp(t, 0.0, 1.0);
  // Leans with the breeze, more towards the tip; the air tears at its edges.
  float a = uTime * 6.3 + x * 2.7 + y;
  float sway = F.y * up * up * 0.9 + (0.040 * sin(a - up * 4.5) + 0.016 * sin(a * 2.3 - up * 9.0 + x)) * up * up * h;
  float dx = q.x - sway;
  float w = (0.100 + 0.082 * h) * (1.0 + 0.4 * blur);
  // Full a quarter of the way up, drawn out to a fine tip.
  float body = pow(clamp(t, 0.0, 1.0), 0.56) * pow(clamp(1.0 - t, 0.0, 1.0), 1.12) * 2.02;
  body *= 1.0 + 0.10 * up * sin(dx * 9.0 + a * 1.7 - up * 11.0);
  float e = abs(dx) / max(w * body, 1e-3);
  float in_ = smoothstep(0.0, 0.03, t) * smoothstep(1.0, 0.97, t);
  float soft = 0.16 + 0.5 * blur + 0.20 * up;
  float shape = smoothstep(1.0 + 0.22 * soft, 1.0 - soft, e) * in_;
  // The mantle: brightest in the upper middle, thin and clear below.
  float rise = smoothstep(0.03, 0.36, t);
  float heart = max(1.0 - e * e, 0.0) * in_;
  float glow = heart * rise * (1.0 - 0.45 * smoothstep(0.62, 1.0, t));
  vec3 fl = mix(vec3(1.0, 0.26, 0.025), vec3(1.0, 0.58, 0.13), clamp(glow * 1.6, 0.0, 1.0)) * shape * (0.10 + 1.25 * rise);
  fl += vec3(1.0, 0.72, 0.30) * glow * 1.05 + vec3(1.0, 0.92, 0.72) * glow * glow * glow * 1.25;
  // The dark, brownish cone of unburnt vapour round the wick.
  float cone = exp(-sq(dx / (w * 0.46)) - sq((t - 0.13) / 0.13));
  fl *= 1.0 - 0.86 * cone * vec3(0.78, 0.94, 1.0);
  // A clear blue cup holds it from below.
  float cupb = smoothstep(1.22, 0.86, e) * smoothstep(0.34, 0.05, t) * smoothstep(-0.01, 0.05, t);
  fl += vec3(0.045, 0.17, 0.95) * cupb * (0.22 + 0.78 * smoothstep(0.30, 0.98, e));
  // And a thin bright veil of heat outside.
  float veil = exp(-sq(max(abs(dx) - w * body * 0.9, 0.0) * 12.0)) * smoothstep(0.10, 0.45, t) * smoothstep(1.08, 0.86, t);
  fl += vec3(1.0, 0.36, 0.08) * veil * 0.20;
  return fl * F.z;
}

vec4 sq4(vec4 x) { return x * x; }

vec3 flames(vec2 p, float blur) {
  // Halos, four at a time: a tight bloom and a wide, faint one.
  vec4 h1 = vec4(uF1.x, uF2.x, uF3.x, uF4.x), h2 = vec4(uF5.x, uF6.x, uF7.x, uF8.x);
  vec4 l1 = vec4(uF1.y, uF2.y, uF3.y, uF4.y), l2 = vec4(uF5.y, uF6.y, uF7.y, uF8.y);
  vec4 b1 = vec4(uF1.z, uF2.z, uF3.z, uF4.z) * h1, b2 = vec4(uF5.z, uF6.z, uF7.z, uF8.z) * h2;
  const vec4 X = vec4(1.0, 2.0, 3.0, 4.0);
  vec4 d1 = sq4(vec4(p.x) + X.wzyx - l1 * 0.35) + sq4(vec4(p.y - ROW) - h1 * 0.45);
  vec4 d2 = sq4(vec4(p.x) - X - l2 * 0.35) + sq4(vec4(p.y - ROW) - h2 * 0.45);
  float d0 = sq(p.x - uF0.y * 0.35) + sq(p.y - TOP - uF0.x * 0.45);
  float s = dot(b1, 0.17 / (1.0 + 7.0 * d1) + 0.019 / (1.0 + 0.6 * d1)) + dot(b2, 0.17 / (1.0 + 7.0 * d2) + 0.019 / (1.0 + 0.6 * d2));
  s += uF0.x * uF0.z * (0.17 / (1.0 + 7.0 * d0) + 0.019 / (1.0 + 0.6 * d0));
  s *= smoothstep(70.0, 6.0, d0);
  vec3 c = vec3(1.0, 0.50, 0.18) * s;
  if (p.y < ROW - 0.3 || p.y > TOP + 2.4 || abs(p.x) > 5.6) return c;
  c += flame(p, 0.0, TOP, uF0, blur);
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

// How loud the band b (0..1 for the eight of them) is.
float bandOf(float b) {
  vec4 k = max(1.0 - abs(b * 7.0 - vec4(0.0, 1.0, 2.0, 3.0)), 0.0);
  vec4 l = max(1.0 - abs(b * 7.0 - vec4(4.0, 5.0, 6.0, 7.0)), 0.0);
  return dot(uBandsLo, k) + dot(uBandsHi, l);
}

// The wall, or the night outside it, at bg. haze: how softly the table
// mirrors it (0 when seen directly).
vec3 scenery(vec2 bg, float haze) {
  float px = uMap.z;
  float d = archD(bg) + REVEAL;
  // Keep clear of the picture's own seam between stone and sky.
  vec2 away = bg.y < uRoom.z ? vec2(sign(bg.x), 0.0) : normalize(vec2(bg.x, bg.y - uRoom.z));
  vec2 at = bg + away * (d > 0.0 ? max(1.6 / px - d, 0.0) : min(-0.8 / px - d, 0.0));
  vec2 uv = vec2(at.x * px + uMap.x, uMap.y - at.y * px) / uSize;
  vec3 col = texture(uWall, uv).rgb;
  vec3 rel = texture(uRelief, uv).rgb;
  vec2 sm = vec2(0.07, 0.34) * haze * px / uSize;
  vec3 more = texture(uWall, uv + sm).rgb + texture(uWall, uv + vec2(sm.x, -sm.y)).rgb + texture(uWall, uv - sm).rgb;
  col = mix(col, (col + more) * 0.25, clamp(haze * 3.0, 0.0, 1.0));

  // Outside. (Thin cloud drifts over the stars.)
  vec3 sky = -log(1.0 - 0.985 * col) * 0.7407;
  float isWin = step(0.5, rel.b);
  if (d < 0.1) {
    float high = smoothstep(uRoom.x + 1.8, uRoom.x + 5.5, bg.y);
    vec2 c = bg * vec2(0.20, 0.52) + vec2(uTime * 0.018, 0.0);
    float cl = noise(c * 1.3 + 3.0) * 0.55 + noise(c * 3.1 + vec2(uTime * 0.010, 7.0)) * 0.30 + noise(c * 6.7 + 13.0) * 0.15;
    cl = smoothstep(0.44, 0.82, cl) * high;
    float tw = 0.70 + 0.30 * sin(uTime * (1.1 + 2.6 * rel.g) + rel.g * 40.0);
    float star = rel.r * (1.0 - isWin) * tw * (1.0 - 0.8 * cl);
    sky = mix(sky, sky * 0.86 + vec3(0.034, 0.048, 0.098), cl * 0.60);
    sky += vec3(0.80, 0.90, 1.12) * star * (1.1 + 1.6 * uMode.z) + vec3(0.6, 0.7, 1.0) * star * star * uMode.z;
    // Windows glow a little with their own band of the music.
    sky += vec3(1.0, 0.56, 0.20) * rel.r * isWin * (0.30 + 1.10 * sq(bandOf(rel.g)) * uMisc.x);
  }

  // Story: the night's mood, a drop's ring of gold, the hand's warmth.
  sky *= mix(vec3(1.0), vec3(0.62, 0.82, 1.10), uStory.z);
  float gold = uStory.y * exp(-sq((length(bg - vec2(0.0, TOP + 0.5)) - uStory.x) * 0.62));
  vec2 hd = uHand.xy - bg;
  float hl = uHand.z / (1.0 + 0.22 * dot(hd, hd));
  sky += vec3(1.0, 0.70, 0.34) * (gold * (0.045 + rel.r * (1.0 - isWin) * 2.2) + hl * 0.035);

  // (Past the edge the picture holds stone: blend with plain night there.)
  if (d > 0.0) sky = vec3(0.045, 0.072, 0.20);

  // The stone: its hue from the picture, its light from the flames.
  vec3 w = col * col;
  float lum = dot(w, vec3(0.30, 0.55, 0.15));
  vec3 hue = w / max(lum, 0.004);
  vec3 e = rel * rel;
  // Each group's light moves on its own, so the shadows sway between them.
  vec3 pw = vec3(uLeft.z, uRight.z, uF0.x * uF0.z);
  pw *= 0.62 + 0.38 * pw * vec3(0.29, 0.29, 1.1);
  float l = dot(e, pw) * 0.60;
  // Never so bright that words over it are lost.
  l = 0.85 * (1.0 - exp(-l * 1.18));
  // Deeper and redder where the light is failing.
  vec3 fire = mix(vec3(1.0, 0.60, 0.31), vec3(1.0, 0.75, 0.48), smoothstep(0.0, 0.40, l));
  vec3 stone = hue * fire * l + w * vec3(0.100, 0.155, 0.340);
  stone += hue * vec3(1.0, 0.66, 0.36) * (gold * 0.34 + hl * 0.30) * (0.35 + 0.65 * smoothstep(0.0, 0.5, max(e.x, e.y)));
  // The arris, where moonlight and candlelight meet.
  float line = abs(d - 0.012) * px;
  stone += (vec3(0.10, 0.16, 0.34) * smoothstep(0.35, -0.2, bg.x / uRoom.y) + vec3(0.9, 0.52, 0.22) * l * 0.45) * exp(-line * line * 0.35);
  return mix(sky, stone, clamp(d * px + 0.5, 0.0, 1.0));
}

vec3 picture(vec2 frag, vec2 p) {
  float px = uMap.z;
  float edge = uRoom.x;
  float gain = uMode.y;
  bool table = p.y < edge;
  // On the table, look up what stands on it from underneath.
  float sg = 1.0;
  vec2 q = p, bg = p;
  float fres = 0.0, haze = 0.0, soft = 0.0, dull = 0.0;
  vec3 slab = texture(uWall, frag / uSize).rgb;
  vec3 polish = texture(uRelief, frag / uSize).rgb;
  if (table) {
    float z = -p.y / SA;
    // Kicks send a ring out from the foot; an 808 makes the mirror tremble.
    vec2 fromFoot = vec2(p.x, z);
    float r = length(fromFoot);
    float front = r - uPond.x;
    float ring = uPond.y * sin(front * 5.0) * exp(-front * front * 1.1);
    float hum = uPond.z * (sin(p.x * 5.0 + p.y * 23.0 + uTime * 9.0) + sin(p.x * -3.7 + p.y * 31.0 - uTime * 11.0));
    vec2 wob = vec2(ring * p.x / max(r, 0.4), ring) + hum * vec2(0.6, 1.0);
    // Where the polish has dulled, the mirror goes soft.
    dull = polish.r;
    wob += (polish.gb - 0.5) * vec2(0.020, 0.050) * (0.4 + dull);
    bg = vec2(p.x, 2.0 * edge - p.y) + wob;
    bg.y = max(bg.y, edge + 0.02);
    float rim = -SA * 1.55 * sqrt(max(1.0 - sq(p.x / 1.55), 0.0));
    if (p.y < rim) {
      sg = -1.0;
      q = vec2(p.x, -rim + (rim - p.y) / uRoom.w) + wob;
      soft = (0.02 + 0.055 * q.y) * (0.45 + dull);
    }
    haze = smoothstep(edge - 0.05, edge - 2.6, p.y) * (0.55 + 0.75 * dull);
    fres = (0.34 + 0.30 * smoothstep(-3.0, edge, p.y)) * (1.06 - 0.34 * dull);
  }

  // Hot air over the flames bends what is behind it.
  if (bg.y > ROW && abs(p.x) < 5.0 && !table) {
    float hot = smoothstep(ROW, ROW + 1.2, p.y) * smoothstep(ROW + 5.5, ROW + 1.6, p.y) * smoothstep(5.0, 3.5, abs(p.x)) * smoothstep(0.1, 1.2, uRoom.y - REVEAL - abs(p.x)) * gain;
    bg += 0.022 * hot * vec2(sin(p.y * 7.0 - uTime * 6.0 + p.x * 2.0), 0.6 * sin(p.y * 5.0 - uTime * 7.3 + p.x * 3.0));
  }
  vec3 col = scenery(bg, haze);

  if (table) {
    vec2 g = vec2(p.x, -p.y / SA);
    float dark = shade(g, uD0, uB0) * shade(g, uD1, uB1) * shade(g, uD2, uB2) * shade(g, uD3, uB3);
    float rf = length(g);
    dark *= 1.0 - 0.90 * smoothstep(2.5, 1.45, rf);
    float e = pool(vec3(g.x, 0.0, g.y), vec3(0.0, 1.0, 0.0));
    vec3 stone = slab * (WARM * vec3(1.0, 1.1, 1.3) * e * 9.0 * dark + vec3(0.10, 0.15, 0.27));
    vec2 hp = p - uHand.xy;
    stone += stone * WARM * 5.0 * uHand.z / (1.0 + 0.5 * dot(hp, hp));
    // The sheen the light leaves on the polish, more where it is dull.
    stone += WARM * e * e * (0.30 + 0.75 * dull) * dark;
    // Each flame's light drawn out over the polish towards us, broken by
    // the finest scratches.
    vec4 sx = vec4(-4.0, -3.0, -2.0, -1.0), s2 = -sx.wzyx;
    float at = 2.0 * p.x - bg.x;
    vec4 dl = at - sx - vec4(uF1.y, uF2.y, uF3.y, uF4.y) * 0.5;
    vec4 dr = at - s2 - vec4(uF5.y, uF6.y, uF7.y, uF8.y) * 0.5;
    vec4 bl = vec4(uF1.x * uF1.z, uF2.x * uF2.z, uF3.x * uF3.z, uF4.x * uF4.z);
    vec4 br = vec4(uF5.x * uF5.z, uF6.x * uF6.z, uF7.x * uF7.z, uF8.x * uF8.z);
    float wide = 34.0 / (1.0 + 0.9 * max(edge - p.y, 0.0) + 1.5 * dull);
    float str = dot(exp(-dl * dl * wide), bl) + dot(exp(-dr * dr * wide), br) + exp(-sq(p.x - uF0.y * 0.5) * wide) * uF0.x * uF0.z;
    stone += vec3(1.0, 0.56, 0.20) * str * (0.030 + 0.055 * polish.b) * smoothstep(edge, edge - 1.4, p.y) * smoothstep(-5.0, -1.0, p.y) * dark;
    col = stone + col * fres;
    // A bright worn lip along the far edge.
    float lip = edge - p.y;
    col += (WARM * 0.32 * e * 6.0 + vec3(0.02, 0.035, 0.08)) * exp(-lip * lip * 900.0);
  } else {
    // Where the table meets the wall.
    col *= 0.45 + 0.55 * smoothstep(0.0, 0.45, p.y - edge);
  }

  vec4 m = hanukkiah(q, sg, soft);
  float k = sg > 0.0 ? 1.0 : fres * smoothstep(-9.0, -1.0, p.y);
  if (sg > 0.0) col = mix(col, m.rgb, m.a);
  else col = mix(col, col * (1.0 - fres) + m.rgb * fres, m.a);
  col += flames(q, sg > 0.0 ? 0.0 : 0.5 + 0.5 * dull) * k;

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
  col *= 1.0 - 0.50 * dot(vig, vig);
  vec2 gr = frag + fract(uTime) * 61.0;
  col += (hash1(gr) + hash1(gr + 17.3) - 1.0) / 255.0;
  return max(col, 0.0);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  // Every standard uniform stays in use, or the later ones would shift.
  float live = 1e-6 * (uTime + dot(uHits + uLevels + uBandsLo + uBandsHi + uMisc, vec4(1.0)));
  float px = uMap.z;
  vec2 p = vec2(frag.x - uMap.x, uMap.y - frag.y) / px;
  if (uMode.x > 4.5) {
    fragColor = bakeSilver(frag);
  } else if (uMode.x > 3.5) {
    fragColor = bakeHeight(p);
  } else if (uMode.x > 2.5) {
    fragColor = coins(frag);
  } else if (uMode.x > 1.5) {
    fragColor = bakeRelief(p, frag);
  } else if (uMode.x > 0.5) {
    fragColor = bakeColour(p, frag);
  } else {
    fragColor = vec4(picture(frag, p) + live, 1.0);
  }
}
