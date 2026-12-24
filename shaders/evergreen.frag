#version 460 core
#include <flutter/runtime_effect.glsl>

// Under the Tree: close up inside a big Christmas tree at night.
//
// The branches are pictures made once per size (evergreen_tree.dart): what
// every needle catches of each family of fairy lights, which way it points
// and how deep it lies. This shader lights them live, bends them round the
// finger, and draws the glass ornaments and the star in front of them as
// real curved surfaces that mirror the room and the lights.
//
// Cost: five image reads a pixel, plus the glass where there is some (at
// most two ornaments deep; everything else leaves after a distance check).
//
// Windows compiles this with Microsoft's HLSL compiler while the app waits,
// and that pastes a function in wherever it is called. So the big ones, room()
// and ornament(), are called from one place each, in a loop that first picks
// whose turn it is; images are read outside loops (inside, the compiler
// unrolls them again).
//
// p is in tree units: 1 = sqrt(width * height), y down.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo; // bands 0..3 (deep bass first)
uniform vec4 uBandsHi; // bands 4..7
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uFamLo;   // how bright the 8 families of lights are now
uniform vec4 uFamHi;
uniform vec4 uTouch;   // the finger's lantern: place, strength, reach
uniform vec4 uPush;    // branches bent round the finger: place, by how much
uniform vec4 uShake;   // and shaken by a tap: place, by how much
uniform vec4 uWaveR;   // rings of light: 3 kicks', and an ornament's: radius
uniform vec4 uWaveA;   // their strength
uniform vec4 uRing;    // the ornament's ring: centre, 1 / width, -
uniform vec4 uRingC;   // its colour
uniform vec4 uStar;    // the star: place, size, turn
uniform vec4 uStar2;   // ignited, glow, ray turn, glitter
uniform vec4 uSpiral;  // the drop's golden spiral: head (rows), strength, row height, slope
uniform vec4 uFx;      // sway clock, sway, glint across the glass (place, strength)
uniform vec4 uFx2;     // fire flicker, 1 while the tree is still being made, -, -
uniform vec4 uP0; uniform vec4 uC0; uniform vec4 uK0; // 8 ornaments, far to near:
uniform vec4 uP1; uniform vec4 uC1; uniform vec4 uK1; // P: centre, radius, sin(tilt)
uniform vec4 uP2; uniform vec4 uC2; uniform vec4 uK2; // C: glass colour, inner light
uniform vec4 uP3; uniform vec4 uC3; uniform vec4 uK3; // K: kind, twist, thread, seed
uniform vec4 uP4; uniform vec4 uC4; uniform vec4 uK4;
uniform vec4 uP5; uniform vec4 uC5; uniform vec4 uK5;
uniform vec4 uP6; uniform vec4 uC6; uniform vec4 uK6;
uniform vec4 uP7; uniform vec4 uC7; uniform vec4 uK7;

uniform sampler2D uBase;   // room light, needle angle, whiteness
uniform sampler2D uLightA; // families 0 1 2
uniform sampler2D uLightB; // families 3 4 5
uniform sampler2D uLightC; // families 6 7, depth
uniform sampler2D uGlow;   // the lights, small and soft, in colour

out vec4 fragColor;

const vec3 F0 = vec3(1.00, 0.56, 0.22);
const vec3 F1 = vec3(1.00, 0.07, 0.04);
const vec3 F2 = vec3(1.00, 0.40, 0.05);
const vec3 F3 = vec3(0.06, 0.85, 0.20);
const vec3 F4 = vec3(1.00, 0.64, 0.32);
const vec3 F5 = vec3(0.09, 0.24, 1.00);
const vec3 F6 = vec3(1.00, 0.24, 0.04);
const vec3 F7 = vec3(1.00, 0.14, 0.36);
const vec3 GOLD = vec3(1.0, 0.62, 0.20);
const float PI = 3.14159265;

float sq(float x) { return x * x; }

float hash31(vec3 p) {
  p = fract(p * vec3(0.1031, 0.1130, 0.0973));
  p += dot(p, p.yzx + 33.33);
  return fract((p.x + p.y) * p.z);
}

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

vec2 extent() { return uSize / sqrt(uSize.x * uSize.y); }

// A light family's colour times its level now, by number.
vec3 family(float k) {
  vec4 a = max(vec4(0.0), 1.0 - abs(k - vec4(0.0, 1.0, 2.0, 3.0))) * uFamLo;
  vec4 b = max(vec4(0.0), 1.0 - abs(k - vec4(4.0, 5.0, 6.0, 7.0))) * uFamHi;
  return F0 * a.x + F1 * a.y + F2 * a.z + F3 * a.w + F4 * b.x + F5 * b.y + F6 * b.z + F7 * b.w;
}

// Rings of light running out through the tree at p.
float waves(vec2 p, vec2 e) {
  float d = length((p - e * vec2(0.5, 0.56)) * vec2(1.0, 1.15));
  vec3 x = (d - uWaveR.xyz) * 9.0;
  return dot(exp(-x * x), uWaveA.xyz);
}

float ring(vec2 p) {
  float d = length(p - uRing.xy) - uWaveR.w;
  return uWaveA.w * exp(-sq(d * uRing.z));
}

// The golden spiral at p: how brightly its trail glows there.
// x: on the needles round it, y: the ribbon of light itself.
vec2 spiral(vec2 p, vec2 e) {
  if (uSpiral.y < 0.004) return vec2(0.0);
  float x = p.x / e.x;
  float row = p.y / uSpiral.z - uSpiral.w * (x - 0.5);
  float k = floor(row);
  vec2 trail = vec2(0.0);
  // This turn of the spiral and the next (its glow reaches over).
  for (int i = 0; i < 2; i++) {
    float c = k + float(i);
    float behind = uSpiral.x - (c + x);
    float on = smoothstep(-0.02, 0.05, behind) * exp(-max(behind, 0.0) * 0.55);
    // It waves a little, like a ribbon in the air.
    float d = (row - c) * uSpiral.z + 0.010 * sin(x * 9.0 + c * 2.0 - uTime * 1.6);
    float fine = d + 0.006 * sin(x * 31.0 + c + uTime * 2.3);
    trail += on * vec2(exp(-sq(d * 20.0)), exp(-sq(fine * 190.0)) + 0.40 * exp(-sq(fine * 62.0)) + 1.5 * exp(-sq(behind * 14.0) - sq(d * 34.0)));
  }
  return trail * uSpiral.y;
}

// ---- the room, as the glass sees it -------------------------------------

// A string of lights hung round the room: loops, dots along them.
vec3 lightString(float az, float el, float cosEl, float tilt, float n, float seed, float size) {
  float c = tilt + 0.16 * sin(az * 3.0 + seed) + 0.07 * sin(az * 5.0 + seed * 2.3);
  float u = az / (2.0 * PI) * n;
  float id = floor(u);
  float du = (fract(u) - 0.5) * 2.0 * PI / n * cosEl;
  float d2 = (du * du + sq(el - c)) / (size * size);
  float k = mod(id * 3.0 + seed, 8.0);
  return family(floor(k)) * (exp(-d2 * 1.6) * 2.6 + 0.16 / (1.0 + d2));
}

// How much a reflection that looks along z sees of the tree it hangs in.
float backwards(float z) {
  float back = 1.0 - smoothstep(-0.75, 0.25, z);
  return back > 0.001 ? back : 0.0;
}

// r: the way the reflection looks (y up, z towards us, out of the tree).
// p: where on the tree the glass hangs. b: blur (0 polished ... 1 satin).
// The tree itself is still missing: treeBehind() adds it.
vec3 room(vec3 r, vec2 p, float b) {
  // Dark, warm walls; a little firelight on the floor side.
  vec3 c = mix(vec3(0.050, 0.022, 0.012), vec3(0.016, 0.013, 0.022), smoothstep(-0.7, 0.6, r.y));
  float front = smoothstep(-0.55, 0.35, r.z);
  vec2 s = r.xy / max(1.0 + r.z, 0.08);
  float w = 0.012 + 0.22 * b;
  // The window: cold moonlight on snow, four panes.
  vec2 q = s - vec2(-0.40, 0.40);
  q.x += 0.10 * q.y;
  vec2 a = abs(q) - vec2(0.185, 0.25);
  float pane = 1.0 - smoothstep(-w, w, max(a.x, a.y));
  if (pane > 0.001) {
    float bar = smoothstep(0.012 - w * 0.5, 0.012 + w, abs(q.x)) * smoothstep(0.012 - w * 0.5, 0.012 + w, abs(q.y - 0.02));
    vec3 sky = mix(vec3(0.50, 0.66, 1.0), vec3(0.16, 0.27, 0.66), smoothstep(-0.22, 0.25, q.y));
    c += sky * pane * mix(bar, 0.8, b) * 1.9;
  }
  c += vec3(0.05, 0.075, 0.15) * exp(-dot(q, q) * 9.0) * front;
  // The fire, low on the other side, and its glow on the floor.
  vec2 h = s - vec2(0.44, -0.40);
  float fw = 0.13 + 0.12 * b;
  float fire = exp(-(h.x * h.x + 1.5 * h.y * h.y) / (fw * fw));
  c += (vec3(1.0, 0.40, 0.09) * fire * 1.5 + vec3(1.0, 0.75, 0.42) * fire * fire * fire * 1.1) * uFx2.x;
  c += vec3(0.24, 0.080, 0.020) * exp(-dot(h, h) * 3.6) * front * uFx2.x;
  // A small lamp.
  vec2 l = s - vec2(0.36, 0.52);
  float lw = 0.045 + 0.13 * b;
  c += vec3(1.0, 0.80, 0.52) * exp(-dot(l, l) / (lw * lw)) * (2.6 / (1.0 + 5.0 * b));
  // Snares: a band of light sliding over the glass.
  c += vec3(1.0, 0.94, 0.85) * uFx.w * exp(-sq((s.x + 0.6 * s.y - uFx.z) * (13.0 - 7.0 * b))) * front;
  // Turned away from us it sees the tree it hangs in.
  c *= 1.0 - backwards(r.z);
  // Strings of lights all round.
  if (b < 0.6) {
    float el = asin(clamp(r.y, -1.0, 1.0));
    float ce = sqrt(max(1.0 - r.y * r.y, 0.0));
    float az = atan(r.x, -r.z);
    float size = 0.028 + 0.10 * b;
    c += (lightString(az, el, ce, 0.10, 30.0, 1.0, size) + lightString(az, el, ce, -0.42, 26.0, 4.0, size) + lightString(az, el, ce, 0.62, 22.0, 2.0, size)) * (1.0 - b);
  }
  // The finger's lantern.
  vec2 td = vec2(uTouch.x - p.x, p.y - uTouch.y);
  vec3 tl = normalize(vec3(td, 0.12));
  float tk = max(dot(tl, r), 0.0);
  float near = uTouch.z / (1.0 + 9.0 * dot(td, td));
  float tp = pow(tk, mix(90.0, 14.0, b));
  c += vec3(1.0, 0.78, 0.48) * near * (tp * mix(4.5, 1.2, b) + 0.12 * tk * tk);
  // The star and the golden spiral when they blaze.
  vec2 sd = vec2(uStar.x - p.x, p.y - uStar.y);
  float sk = max(dot(normalize(vec3(sd, 0.05)), r), 0.0);
  c += GOLD * uStar2.x * (pow(sk, 24.0) * 1.6 + 0.10 * sk);
  return c;
}

// The tree in a reflection, for room(). m: which way it looks, and its blur;
// below 0 there is none.
vec3 treeBehind(vec4 m, vec2 p, vec2 e) {
  float back = backwards(m.z);
  if (m.w < 0.0 || back <= 0.0) return vec3(0.0);
  vec2 at = clamp((p + vec2(m.x, -m.y) * (0.05 + 0.11 * (1.0 + m.z))) / e, 0.0, 1.0);
  vec3 g = texture(uGlow, at).rgb;
  return (vec3(0.006, 0.022, 0.010) + g * g * (0.5 + 0.9 * uLevels.y) * 0.9) * back;
}

// ---- the ornaments --------------------------------------------------------

// Fine glitter: flakes set at random angles in the skin. q: a point on the
// unit ball (turning with it), rl: where its mirror image looks.
float flakes(vec3 q, vec3 rl, float n, float t) {
  vec3 c = floor(q * n);
  float h = hash31(c);
  float g = hash31(c + 17.3);
  // Each flake flashes when its own angle meets a light.
  float a = dot(rl, normalize(vec3(h - 0.5, g - 0.3, 0.35)));
  float f = pow(max(a, 0.0), 26.0) * 2.2;
  return f + 0.35 * h * h * (0.6 + 0.4 * sin(t * (1.0 + 3.0 * g) + 40.0 * h));
}

// The painted pattern on a patterned ball: how much gold (x) and white (y).
vec2 pattern(vec3 q, float seed, float pw) {
  float lat = asin(clamp(q.y, -1.0, 1.0));
  float lon = atan(q.x, q.z);
  float ab = abs(lat);
  float aa = max(pw, 0.004) * 1.2;
  float gold = 0.0;
  float white = 0.0;
  if (seed < 0.5) {
    // Two rails with a zigzag between them, dots in its bays.
    gold += 1.0 - smoothstep(0.022, 0.022 + aa, abs(ab - 0.40));
    gold += 1.0 - smoothstep(0.010, 0.010 + aa, abs(ab - 0.47));
    float z = abs(fract(lon * 10.0 / (2.0 * PI)) - 0.5) * 2.0;
    white += 1.0 - smoothstep(0.028, 0.028 + aa * 1.6, abs(lat - (z - 0.5) * 0.44));
    float u = fract(lon * 10.0 / (2.0 * PI) + 0.0) - 0.5;
    float u2 = fract(lon * 10.0 / (2.0 * PI) + 0.5) - 0.5;
    float d1 = length(vec2(u * 0.628 * cos(lat), lat - 0.13));
    float d2 = length(vec2(u2 * 0.628 * cos(lat), lat + 0.13));
    gold += 1.0 - smoothstep(0.045, 0.045 + aa, min(d1, d2));
  } else if (seed < 1.5) {
    // A ring of snowflakes.
    float n = 5.0;
    float u = (fract(lon * n / (2.0 * PI)) - 0.5) * 2.0 * PI / n;
    vec2 d = vec2(u * cos(lat), lat + 0.02);
    float rr = length(d);
    if (rr < 0.46) {
      float an = atan(d.y, d.x);
      float w = 2.0 * PI / 6.0;
      an = abs(mod(an + 0.5 * w, w) - 0.5 * w);
      vec2 f = rr * vec2(cos(an), sin(an));
      float arm = f.y - 0.015 + 0.02 * step(0.40, f.x);
      vec2 g1 = f - vec2(0.17, 0.0);
      vec2 g2 = f - vec2(0.27, 0.0);
      float b1 = max(abs(g1.x - g1.y) * 0.7071 - 0.013, g1.y - 0.085);
      float b2 = max(abs(g2.x - g2.y) * 0.7071 - 0.013, g2.y - 0.062);
      float flake = min(max(arm, f.x - 0.39), min(b1, b2));
      white += 1.0 - smoothstep(0.0, aa, flake);
    }
    gold += 1.0 - smoothstep(0.012, 0.012 + aa, abs(ab - 0.56));
    gold += (1.0 - smoothstep(0.022, 0.022 + aa, length(vec2((fract(lon * 24.0 / (2.0 * PI)) - 0.5) * 0.262 * cos(lat), ab - 0.64))));
  } else {
    // Candy swirls from pole to pole.
    float s = fract((lon + 1.6 * lat) * 6.0 / (2.0 * PI)) - 0.5;
    float wd = 6.0 / (2.0 * PI) / max(cos(lat), 0.12);
    white += 1.0 - smoothstep(0.15, 0.15 + aa * wd, abs(s));
    gold += 1.0 - smoothstep(0.018, 0.018 + aa * wd, abs(abs(s) - 0.215));
  }
  return clamp(vec2(gold, white), 0.0, 1.0);
}

// The tree behind a point, plain and cheap (for looking through glass).
vec3 through(vec2 p, vec2 e) {
  vec2 uv = clamp(p / e, 0.002, 0.998);
  vec3 a = texture(uLightA, uv).rgb;
  vec3 b = texture(uLightB, uv).rgb;
  vec3 g = texture(uGlow, uv).rgb;
  a *= a;
  b *= b;
  vec3 l = (1.0 - uFx2.y) * (F0 * a.x * uFamLo.x + F1 * a.y * uFamLo.y + F2 * a.z * uFamLo.z + F3 * b.x * uFamLo.w + F4 * b.y * uFamHi.x + F5 * b.z * uFamHi.y);
  return l * 2.6 + g * g * 0.30 + vec3(0.003, 0.010, 0.006);
}

// Where p is on an ornament, in its own frame: x across, y up the thread,
// 1 = its radius.
vec2 onOrnament(vec4 P, vec2 p) {
  vec2 d = p - P.xy;
  float ct = sqrt(1.0 - P.w * P.w);
  return vec2(d.x * ct - d.y * P.w, -d.x * P.w - d.y * ct) / P.z;
}

// The glass's normal there (y up).
vec3 glassNormal(vec4 P, vec2 p, float rho) {
  vec2 d = p - P.xy;
  return vec3(vec2(d.x, -d.y) / (P.z * max(rho, 1.0)), sqrt(max(1.0 - min(rho * rho, 0.9985), 0.0)));
}

// The ring on the cap: how far from its wire (x), where on it (yz).
vec3 capRing(vec2 q, float turn) {
  vec2 lp = q - vec2(0.0, 1.27);
  lp.x *= 1.0 + 0.55 * abs(sin(turn));
  return vec3(abs(length(lp) - 0.095) - 0.024, lp);
}

float capWidth(float y) { return 0.215 - 0.02 * smoothstep(0.95, 1.16, y); }

// What of an ornament covers p: glass, cap, ring, thread (-1: no thread at
// this height).
// m0, m1, m2: the reflections its colour needs, see treeBehind().
vec4 outline(vec4 P, vec4 K, vec2 p, float px, out vec4 m0, out vec4 m1, out vec4 m2) {
  m0 = m1 = m2 = vec4(0.0, 0.0, 1.0, -1.0);
  float r = P.z;
  vec2 q = onOrnament(P, p);
  float w = px / r;
  float rho = length(q);
  float cov = clamp((1.0 - rho) / w + 0.5, 0.0, 1.0);
  if (cov > 0.0) {
    vec3 n = glassNormal(P, p, rho);
    vec3 rf = vec3(2.0 * n.z * n.xy, 2.0 * n.z * n.z - 1.0);
    float kind = K.x;
    m0 = vec4(rf, kind > 1.5 && kind < 3.5 ? 1.0 : 0.0);
    // Paint is satin on polished glass.
    if (kind > 3.5) m1 = vec4(rf, 1.0);
    // The far wall of a clear ball mirrors the room once more, upside down.
    if (kind > 0.5 && kind < 1.5) m1 = vec4(normalize(vec3(-rf.x * 0.8, -rf.y * 0.8, rf.z)), 0.15);
  }
  // The brass cap: a crimped cup, a ring and the thread.
  float cc = 0.0, lc = 0.0, tc = -1.0;
  float ax = abs(q.x);
  if (q.y > 0.86 && ax < 0.30) {
    float hw = capWidth(q.y);
    float crimp = 0.012 * sin(q.x / hw * 26.0);
    float cup = max(ax - hw, max(q.y - 1.155, 0.925 + crimp + 0.09 * sq(q.x / 0.215) * -1.0 - q.y + 0.02));
    cc = clamp(0.5 - cup / w, 0.0, 1.0);
    if (cc > 0.0) {
      float nx = sin(clamp(q.x / hw, -1.0, 1.0) * 1.45);
      m2 = vec4(normalize(vec3(2.0 * nx * sqrt(1.0 - nx * nx * 0.98), 0.25, 1.0 - 2.0 * nx * nx)), 0.35);
    }
    lc = clamp(0.5 - capRing(q, K.y).x / w, 0.0, 1.0) * step(1.14, q.y);
  }
  float up = q.y * r;
  if (up > r * 1.34 && up < K.z + 0.004) {
    float hw = max(0.00105, 0.6 * px);
    tc = clamp(0.5 + (hw - abs(q.x * r)) / px, 0.0, 1.0) * 0.85;
    // Looped over its twig.
    vec2 kn = vec2(q.x * r, up - K.z + 0.0045);
    float lk = abs(length(kn * vec2(1.0, 0.8)) - 0.0040) - 0.0006;
    tc = max(tc * step(up, K.z - 0.008), clamp(0.5 - lk / px, 0.0, 1.0));
  }
  return vec4(cov, cc, lc, tc);
}

// The images an ornament's colour needs: the light of the bulbs round it, and
// what a clear one shows through.
void readAround(vec4 P, vec4 K, vec4 cover, vec2 p, vec2 e, out vec3 around, out vec3 inside) {
  around = inside = vec3(0.0);
  if (cover.x <= 0.0) return;
  float rho = length(onOrnament(P, p));
  vec3 n = glassNormal(P, p, rho);
  around = texture(uGlow, clamp((p + vec2(n.x, -n.y) * 0.05) / e, 0.0, 1.0)).rgb;
  // The tree upside down inside it.
  if (K.x > 0.5 && K.x < 1.5) inside = through(P.xy - (p - P.xy) * (0.55 + 0.9 * rho * rho) * 1.25, e);
}

// The colour of an ornament at p. cover: from outline(). r0, r1, r2: its
// reflections. around, inside: from readAround(). here: the lights at p.
vec3 ornament(vec4 P, vec4 C, vec4 K, vec4 cover, vec3 r0, vec3 r1, vec3 r2, vec3 around, vec3 inside, vec3 here, vec2 p, float px) {
  float w = px / P.z;
  vec2 q = onOrnament(P, p);
  float rho = length(q);
  vec3 tint = C.rgb;
  float glow = C.a;
  float cov = cover.x;
  vec3 col = vec3(0.0);
  if (cov > 0.0) {
    vec3 n = glassNormal(P, p, rho);
    float nz = n.z;
    vec3 rf = vec3(2.0 * n.z * n.xy, 2.0 * n.z * n.z - 1.0);
    // The skin, turning with the thread.
    float cw = cos(K.y);
    float sw = sin(K.y);
    vec3 o = vec3(q.x * cw - nz * sw, q.y, q.x * sw + nz * cw);
    float fres = 0.05 + 0.95 * pow(1.0 - nz, 4.0);
    // Soft light from the bulbs round it.
    around = around * around * (0.5 + 0.8 * uLevels.y);
    vec3 soft = around * (1.1 - 0.7 * nz) + vec3(0.10, 0.045, 0.02) * (0.5 - 0.5 * n.y) + vec3(0.03, 0.045, 0.09) * max(0.0, 0.4 * n.y - 0.6 * n.x + 0.2);
    // The finger's lantern on it.
    vec3 tl = vec3(uTouch.x - p.x, p.y - uTouch.y, 0.10);
    float tl2 = dot(tl, tl);
    float touch = uTouch.z * max(dot(tl, n) * inversesqrt(tl2), 0.0) / (1.0 + 26.0 * tl2);
    vec3 lamp = vec3(1.0, 0.74, 0.44) * touch;
    float kind = K.x;
    bool clear = kind > 0.5 && kind < 1.5;
    bool glitter = kind > 2.5 && kind < 3.5;
    // A little drift of snow and gold inside a clear one.
    float sn = 0.0;
    if (clear) {
      float drift = -0.46 + 0.05 * sin(o.x * 5.0 + 1.0) + 0.03 * sin(o.x * 11.0) + 0.16 * P.w * q.x;
      sn = (1.0 - smoothstep(-0.03, 0.03, q.y - drift)) * (1.0 - smoothstep(0.86, 0.93, rho));
    }
    float fl = 0.0;
    if (sn > 0.0 || kind > 2.5) fl = flakes(clear ? o * 0.9 : o, rf, clear ? 34.0 : (glitter ? 40.0 : 46.0), uTime);
    if (kind < 0.5 || kind > 3.5) {
      // Blown glass, silvered inside: the room in the colour of the glass,
      // and once more, faint and white, on its outer skin.
      col = r0 * tint * 1.25 + r0 * fres * 0.8 + tint * (soft * 0.40 + lamp * 0.35 + 0.006);
      // Highlights burn out to white.
      col += sq(max(max(r0.r, r0.g), r0.b)) * 0.05;
      if (kind > 3.5) {
        vec2 pt = pattern(o, K.w, w / max(nz, 0.15));
        vec3 lit = soft * 1.5 + lamp * 1.3 + vec3(0.05, 0.04, 0.035) + r1 * 0.55;
        vec3 gd = vec3(1.0, 0.66, 0.25) * lit * (0.55 + 2.2 * fl);
        vec3 wh = vec3(0.98, 0.95, 0.92) * lit * (0.75 + 0.8 * fl);
        col = mix(col, wh, pt.y * 0.93);
        col = mix(col, gd, pt.x * 0.95);
      }
    } else if (clear) {
      // Clear glass.
      float edge = smoothstep(0.62, 1.0, rho);
      col = inside * mix(vec3(1.0), tint, 0.35) * (1.0 - 0.72 * edge) + r0 * (fres * 0.9 + 0.16);
      col += tint * edge * (soft * 0.5 + 0.018);
      col += r1 * 0.05 * (1.0 - edge);
      vec3 sc = vec3(0.86, 0.90, 1.0) * (soft * 1.5 + lamp + vec3(0.10, 0.105, 0.13) * (0.45 + 0.9 * smoothstep(-0.9, -0.4, q.y))) * (0.75 + 0.9 * fl);
      col = mix(col, sc + r0 * fres * 0.6, sn * 0.94);
    } else if (!glitter) {
      // Satin: the same room, breathed on.
      col = tint * (r0 * 0.85 + soft * 1.5 + lamp * 1.2 + 0.015) + r0 * fres * 0.35;
    } else {
      // Glitter all over.
      float fl2 = flakes(o * 1.7 + 3.0, rf, 40.0, uTime * 1.3);
      vec3 lit = soft * 1.6 + lamp * 1.6 + r0 * 0.75 + 0.02;
      col = tint * lit * (0.35 + 1.9 * fl + 1.0 * fl2) + lit * vec3(1.0, 0.92, 0.8) * sq(fl) * 0.5;
    }
    // Light from within: the 808, a tap.
    float core = 0.30 + 0.70 * nz * nz;
    vec3 pure = tint * tint / max(max(max(tint.r, tint.g), tint.b), 0.05);
    col += mix(pure, tint, 0.45) * glow * core * 1.25;
    // A hot filament low in the middle.
    float fil = exp(-dot(q - vec2(0.0, -0.10), q - vec2(0.0, -0.10)) * 9.0);
    col += mix(tint, vec3(1.0, 0.80, 0.50), 0.4) * glow * glow * fil * 0.9;
    // Under the cap.
    col *= 1.0 - 0.45 * (1.0 - smoothstep(0.18, 0.42, length(q - vec2(0.0, 1.0))));
  }
  float cc = cover.y;
  if (cc > 0.0) {
    float x = clamp(q.x / capWidth(q.y), -1.0, 1.0);
    vec3 b = vec3(1.0, 0.70, 0.32) * (r2 * 1.3 + 0.05 + 0.10 * (0.5 - 0.5 * x));
    // Ribs round the skirt, a bright lip on top.
    b *= 0.70 + 0.45 * smoothstep(-0.4, 0.8, sin(x * 24.0)) * (1.0 - smoothstep(1.02, 1.08, q.y)) + 0.25 * smoothstep(1.08, 1.09, q.y);
    b += vec3(1.0, 0.74, 0.38) * (0.22 * exp(-sq((q.y - 1.135) * 60.0)) + 0.35 * glow * (1.0 - smoothstep(0.95, 1.1, q.y)));
    col = mix(col * cov, b, cc);
    cov = max(cov, cc);
  }
  float lc = cover.z;
  if (lc > 0.0) {
    vec3 lo = capRing(q, K.y);
    vec3 b = vec3(1.0, 0.70, 0.32) * (0.16 + 0.55 * (1.0 - smoothstep(-0.02, 0.02, lo.x + 0.012)) * smoothstep(-0.12, 0.10, lo.z - lo.y) + 0.10 * uTouch.z);
    col = mix(col, b, lc);
    cov = max(cov, lc);
  }
  if (cover.w >= 0.0) col = mix(vec3(0.42, 0.30, 0.15) * (0.35 + 0.9 * here), col, cov);
  return col;
}

// Keeps the two nearest ornaments that may cover p.
void pick(vec4 P, vec4 C, vec4 K, vec2 p, float px, inout vec4 aP, inout vec4 aC, inout vec4 aK, inout vec4 bP, inout vec4 bC, inout vec4 bK) {
  vec2 d = p - P.xy;
  float st = P.w;
  float ct = sqrt(1.0 - st * st);
  float x = abs(d.x * ct - d.y * st);
  float y = -d.x * st - d.y * ct;
  bool ball = dot(d, d) < sq(P.z + px);
  bool top = y > 0.0 && ((x < P.z * 0.32 && y < P.z * 1.42) || (x < 0.006 + px && y < K.z + 0.004));
  if (!ball && !top) return;
  bP = aP; bC = aC; bK = aK;
  aP = P; aC = C; aK = K;
}

// An ornament's shade on the branches behind it (x) and its light (yzw).
vec4 thrown(vec4 P, vec4 C, vec2 p) {
  vec2 d = p - P.xy;
  vec2 s = d - vec2(0.012, 0.030);
  float q = dot(s, s) / (P.z * P.z);
  float g = dot(d, d) / (P.z * P.z);
  return vec4(1.0 - smoothstep(0.7, 2.3, q), C.rgb * C.a / (1.0 + 0.55 * g * g));
}

// ---- the star -------------------------------------------------------------

// The star's shape at p. Returns where on its folded half-tip (xy), how far
// outside the edge (z), how much it covers (w). ns: its normal, k: which tip,
// m: the reflection it needs, see treeBehind().
vec4 starShape(vec2 p, float px, out vec3 ns, out float k, out vec4 m) {
  ns = vec3(0.0, 0.0, 1.0);
  k = 0.0;
  m = vec4(0.0, 0.0, 1.0, -1.0);
  vec2 d = p - uStar.xy;
  float R = uStar.z;
  float r = length(d);
  if (r > R * 1.08) return vec4(0.0);
  float a = atan(d.x, -d.y) - uStar.w;
  const float W = 2.0 * PI / 5.0;
  k = floor(a / W + 0.5);
  float f = a - k * W;
  float side = f < 0.0 ? -1.0 : 1.0;
  f = abs(f);
  // Point in the folded half-tip: x along the tip, y across.
  vec2 q = r / R * vec2(cos(f), sin(f));
  vec2 tip = vec2(1.0, 0.0);
  vec2 val = 0.43 * vec2(0.80901699, 0.58778525);
  vec2 ed = normalize(val - tip);
  float dist = dot(q - tip, vec2(ed.y, -ed.x));
  float cov = clamp(0.5 - dist * R / px, 0.0, 1.0);
  if (cov <= 0.0) return vec4(0.0);
  // Folded metal: every tip has a ridge, every facet its own angle.
  vec3 u1 = vec3(tip, -0.34);
  vec3 u2 = vec3(val, -0.34);
  vec3 n = normalize(cross(u1, u2));
  n.y *= side;
  float an = k * W + uStar.w;
  float ca = cos(an);
  float sa = sin(an);
  // Folded (x along, y across) to screen (y up).
  vec2 along = vec2(sa, ca);
  vec2 across = vec2(ca, -sa);
  ns = vec3(n.x * along + n.y * across, n.z);
  ns.xy += 0.05 * vec2(sin(q.x * 17.0 + k), sin(q.y * 23.0 + 2.0 * k));
  ns = normalize(ns);
  vec3 rf = vec3(2.0 * ns.z * ns.xy, 2.0 * ns.z * ns.z - 1.0);
  m = vec4(rf, 0.45);
  return vec4(q, dist, cov);
}

// Its colour. s, ns, k, rf: from starShape(), m: the reflection.
vec3 starColour(vec4 s, vec3 ns, float k, vec3 rf, vec3 m, float r) {
  vec2 q = s.xy;
  float dist = s.z;
  float ridge = exp(-sq(q.y * 40.0)) * 0.5;
  float rim = smoothstep(-0.05, 0.0, dist);
  float lam = max(dot(ns, normalize(vec3(-0.5, 0.7, 0.6))), 0.0);
  vec3 col = vec3(1.0, 0.66, 0.26) * (m * 1.6 + 0.05 + 0.24 * lam + 0.20 * ridge + 0.28 * rim);
  float gl = flakes(vec3(q * 0.9, 0.13 * k), rf, 46.0, uTime);
  col += vec3(1.0, 0.72, 0.34) * gl * (0.10 + 0.22 * lam);
  float on = uStar2.x;
  float hot = uStar2.y + on;
  col += vec3(1.0, 0.66, 0.26) * hot * (0.22 + 0.7 * lam + 0.8 * exp(-r * 2.6));
  col += vec3(1.0, 0.92, 0.74) * on * (0.6 * exp(-r * 2.6) + 0.5 * ridge + 0.3 * rim);
  return col;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 e = extent();
  float S = sqrt(uSize.x * uSize.y);
  vec2 p = frag / S;
  float px = 1.0 / S;
  float live = 1e-6 * (uTime + dot(uHits + uLevels + uBandsLo + uBandsHi + uMisc, vec4(1.0)));

  // ---- the branches, bent by the air, the music and the finger -----------
  vec2 uv = p / e;
  float deep = texture(uLightC, uv).b;
  float t = uFx.x;
  vec2 bend = vec2(sin(t * 0.9 + p.y * 4.0 + p.x * 2.0) + 0.5 * sin(t * 1.7 + p.x * 7.0), 0.6 * sin(t * 1.1 + p.x * 5.0 + p.y * 1.5)) * 0.0016 * uFx.y;
  vec2 td = p - uPush.xy;
  bend += uPush.zw * exp(-dot(td, td) * 42.0);
  vec2 sd = p - uShake.xy;
  bend += uShake.zw * exp(-dot(sd, sd) * 26.0);
  uv = (p - bend * (0.25 + deep)) / e;
  vec3 base = texture(uBase, uv).rgb;
  vec3 la = texture(uLightA, uv).rgb;
  vec3 lb = texture(uLightB, uv).rgb;
  vec3 lc = texture(uLightC, uv).rgb;
  vec3 glow = texture(uGlow, uv).rgb;
  float depth = lc.b;
  // The tree fades in once it is made.
  float grown = 1.0 - uFx2.y;
  float needle = smoothstep(0.03, 0.10, depth) * grown;
  base.rb *= grown;
  la *= sqrt(grown);
  lb *= sqrt(grown);
  lc.rg *= sqrt(grown);
  float white = base.b;
  la *= la;
  lb *= lb;
  lc *= lc;

  float wv = waves(p, e);
  float rg = ring(p);
  float up = 1.0 + 1.9 * wv + 3.6 * rg;

  // Every family's light, on the needles and in the bulbs themselves.
  vec4 lo = vec4(la, lb.x) * uFamLo;
  vec4 hi = vec4(lb.yz, lc.xy) * uFamHi;
  vec3 light = F0 * lo.x + F1 * lo.y + F2 * lo.z + F3 * lo.w + F4 * hi.x + F5 * hi.y + F6 * hi.z + F7 * hi.w;
  light *= up;
  // Bulbs: bright glass, burning to white.
  float bulb = max(max(max(lo.x, lo.y), max(lo.z, lo.w)), max(max(hi.x, hi.y), max(hi.z, hi.w))) * up;
  float hot = smoothstep(0.62, 1.0, white) * smoothstep(0.28, 0.75, bulb);

  vec3 fir = mix(vec3(0.21, 0.46, 0.20), vec3(0.42, 0.54, 0.25), base.r);
  vec3 skin = mix(fir, vec3(0.92, 0.95, 1.0), white);
  // Colour stays readable on green needles: they are waxy and mirror a bit.
  skin = mix(skin, vec3(0.55), 0.10);
  vec3 col = light * mix(vec3(0.6), skin * 2.3, needle);
  col += (light * 1.6 + vec3(1.0, 0.8, 0.55) * bulb) * hot * 0.9;

  // Room light: a cold breath from the window, firelight from below.
  float shade = base.r;
  float lean = abs(base.g - 0.5) * 2.0; // 1: lies flat, 0: stands upright
  vec3 amb = vec3(0.10, 0.17, 0.26) * (0.5 + 0.5 * lean) * (1.15 - 0.5 * p.y / e.y) + vec3(0.13, 0.055, 0.02) * (p.y / e.y) * uFx2.x;
  col += skin * amb * shade * (0.45 + 0.8 * depth);
  // Between the branches: the dark room, a warm haze.
  col += mix(vec3(0.010, 0.007, 0.008), vec3(0.022, 0.010, 0.005), p.y / e.y) * (1.0 - 0.9 * needle);
  // The air glows.
  col += glow * glow * (0.13 + 0.17 * uLevels.y) * (1.0 + wv + 2.0 * rg);

  // ---- lights that move: the finger, a ringing ornament, spiral, star ------
  float ang = base.g * PI;
  vec2 dir = vec2(cos(ang), sin(ang));
  float gloss = shade * needle * (0.5 + 0.8 * depth);
  if (uTouch.z > 0.002) {
    vec2 l = uTouch.xy - p;
    float l2 = dot(l, l);
    float cy = 1.0 - sq(dot(l, dir)) / (l2 + 0.004);
    float f = uTouch.z / (1.0 + l2 * uTouch.w);
    col += skin * vec3(1.0, 0.70, 0.38) * gloss * f * (0.25 + 1.15 * cy) * 2.1;
    col += vec3(1.0, 0.62, 0.30) * uTouch.z * 0.05 / (1.0 + l2 * uTouch.w * 1.6);
  }
  col += skin * uRingC.rgb * rg * gloss * 2.6 + uRingC.rgb * rg * 0.05;
  vec2 sp = spiral(p, e);
  col += (skin * gloss * 2.2 + 0.035 + 0.3 * white) * vec3(1.0, 0.52, 0.13) * sp.x;
  col += vec3(1.0, 0.60, 0.20) * sp.y * (0.45 + 0.55 * gloss);
  {
    vec2 l = uStar.xy - p;
    float l2 = dot(l, l);
    float cy = 1.0 - sq(dot(l, dir)) / (l2 + 0.004);
    float f = (0.16 + uStar2.y + 2.0 * uStar2.x) / (1.0 + l2 * 42.0);
    col += skin * vec3(1.0, 0.62, 0.24) * gloss * f * (0.35 + cy);
  }

  // ---- shade and colour the ornaments throw on the needles ---------------
  vec4 c0 = thrown(uP0, uC0, p);
  vec4 c1 = thrown(uP1, uC1, p);
  vec4 c2 = thrown(uP2, uC2, p);
  vec4 c3 = thrown(uP3, uC3, p);
  vec4 c4 = thrown(uP4, uC4, p);
  vec4 c5 = thrown(uP5, uC5, p);
  vec4 c6 = thrown(uP6, uC6, p);
  vec4 c7 = thrown(uP7, uC7, p);
  float dark = (1.0 - 0.62 * c0.x) * (1.0 - 0.62 * c1.x) * (1.0 - 0.62 * c2.x) * (1.0 - 0.62 * c3.x) * (1.0 - 0.62 * c4.x) * (1.0 - 0.62 * c5.x) * (1.0 - 0.62 * c6.x) * (1.0 - 0.62 * c7.x);
  col *= mix(dark, 1.0, 0.6 * hot);
  vec3 spill = c0.yzw + c1.yzw + c2.yzw + c3.yzw + c4.yzw + c5.yzw + c6.yzw + c7.yzw;
  col += spill * (skin * gloss * 1.5 + 0.02);

  // ---- the star, its rays, then the glass ---------------------------------
  // First what is where, then all reflections, then their colours.
  float r = length(p - uStar.xy) / uStar.z;
  vec3 starN;
  float starTip;
  vec4 starM;
  vec4 star = starShape(p, px, starN, starTip, starM);

  vec4 aP = vec4(0.0), aC = vec4(0.0), aK = vec4(0.0);
  vec4 bP = vec4(0.0), bC = vec4(0.0), bK = vec4(0.0);
  pick(uP0, uC0, uK0, p, px, aP, aC, aK, bP, bC, bK);
  pick(uP1, uC1, uK1, p, px, aP, aC, aK, bP, bC, bK);
  pick(uP2, uC2, uK2, p, px, aP, aC, aK, bP, bC, bK);
  pick(uP3, uC3, uK3, p, px, aP, aC, aK, bP, bC, bK);
  pick(uP4, uC4, uK4, p, px, aP, aC, aK, bP, bC, bK);
  pick(uP5, uC5, uK5, p, px, aP, aC, aK, bP, bC, bK);
  pick(uP6, uC6, uK6, p, px, aP, aC, aK, bP, bC, bK);
  pick(uP7, uC7, uK7, p, px, aP, aC, aK, bP, bC, bK);
  const vec4 NONE = vec4(0.0, 0.0, 1.0, -1.0);
  vec4 aIn = vec4(0.0, 0.0, 0.0, -1.0), a0 = NONE, a1 = NONE, a2 = NONE;
  vec4 bIn = aIn, b0 = NONE, b1 = NONE, b2 = NONE;
  float aA = 0.0, bA = 0.0;
  if (aP.z > 0.0) {
    aIn = outline(aP, aK, p, px, a0, a1, a2);
    aA = max(max(aIn.x, aIn.y), max(aIn.z, aIn.w));
    if (aA < 0.999 && bP.z > 0.0) {
      bIn = outline(bP, bK, p, px, b0, b1, b2);
      bA = max(max(bIn.x, bIn.y), max(bIn.z, bIn.w));
    }
  }

  vec3 starR = vec3(0.0);
  vec3 ra0 = vec3(0.0), ra1 = vec3(0.0), ra2 = vec3(0.0);
  vec3 rb0 = vec3(0.0), rb1 = vec3(0.0), rb2 = vec3(0.0);
  if (aP.z > 0.0 || star.w > 0.0) {
    // How many are needed: mostly just the first one.
    float left = step(0.0, starM.w) + dot(step(0.0, vec3(a0.w, a1.w, a2.w)) + step(0.0, vec3(b0.w, b1.w, b2.w)), vec3(1.0));
    for (int i = 0; i < 7; i++) {
      vec4 m = i == 0 ? a0 : (i == 1 ? a1 : (i == 2 ? a2 : (i == 3 ? b0 : (i == 4 ? b1 : (i == 5 ? b2 : starM)))));
      if (m.w >= 0.0) {
        vec3 c = room(m.xyz, i < 3 ? aP.xy : (i < 6 ? bP.xy : uStar.xy), m.w);
        if (i == 0) ra0 = c;
        if (i == 1) ra1 = c;
        if (i == 2) ra2 = c;
        if (i == 3) rb0 = c;
        if (i == 4) rb1 = c;
        if (i == 5) rb2 = c;
        if (i == 6) starR = c;
        left -= 1.0;
        if (left < 0.5) break;
      }
    }
  }

  if (star.w > 0.0) col = mix(col, starColour(star, starN, starTip, starM.xyz, starR + treeBehind(starM, uStar.xy, e), r), star.w);
  float blaze = uStar2.x + 0.35 * uStar2.y;
  if (blaze > 0.004 && r < 3.0 + 9.0 * uStar2.x) {
    vec2 d = p - uStar.xy;
    float a = atan(d.y, d.x) + uStar2.z;
    float rays = 0.45 + 0.35 * sin(a * 7.0) * sin(a * 3.0 + 1.0) + 0.25 * sin(a * 17.0 + 2.0 * sin(a * 2.0));
    col += vec3(1.0, 0.62, 0.24) * blaze * (0.45 * exp(-r * 1.25) + 0.26 * max(rays, 0.0) * exp(-r * 0.42) * smoothstep(0.2, 1.2, r)) * (1.0 - smoothstep(0.5, 1.0, r / (3.0 + 9.0 * uStar2.x)));
  }

  if (max(aA, bA) > 0.0) {
    vec3 aRound, aInside, bRound, bInside;
    readAround(aP, aK, aIn, p, e, aRound, aInside);
    readAround(bP, bK, bIn, p, e, bRound, bInside);
    // Paint looks the same way as the glass under it.
    vec3 ta = treeBehind(a0, aP.xy, e);
    vec3 tb = treeBehind(b0, bP.xy, e);
    ra0 += ta;
    rb0 += tb;
    if (aK.x < 3.5) ta = treeBehind(a1, aP.xy, e);
    if (bK.x < 3.5) tb = treeBehind(b1, bP.xy, e);
    ra1 += ta;
    rb1 += tb;
    ra2 += treeBehind(a2, aP.xy, e);
    rb2 += treeBehind(b2, bP.xy, e);
    vec3 here = vec3(0.0); // only threads need it
    if (max(aIn.w, bIn.w) >= 0.0) here = texture(uGlow, clamp(p / e, 0.0, 1.0)).rgb;
    // The one behind, then the one in front.
    for (int i = 0; i < 2; i++) {
      bool front = i == 1;
      float cover = front ? aA : bA;
      if (cover > 0.0) {
        vec3 c = ornament(front ? aP : bP, front ? aC : bC, front ? aK : bK, front ? aIn : bIn, front ? ra0 : rb0, front ? ra1 : rb1, front ? ra2 : rb2, front ? aRound : bRound, front ? aInside : bInside, here, p, px);
        col = mix(col, c, cover);
      }
    }
  }

  // Film: soft shoulder, a vignette, a touch of dither against banding.
  vec2 vg = p / e - vec2(0.5, 0.52);
  col *= 1.0 - 0.55 * dot(vg, vg);
  col = 1.0 - exp(-max(col, 0.0) * 1.9);
  col = pow(col, vec3(0.4545 * 1.36));
  col += (hash21(frag + fract(uTime) * 7.0) - 0.5) / 255.0 + live;
  fragColor = vec4(col, 1.0);
}
