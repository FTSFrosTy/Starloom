#version 460 core
#include <flutter/runtime_effect.glsl>

// Aurora: northern-light curtains over a frozen lake on a winter night.
// The clay mountains, the crisp stars and the shooting stars are painted
// on top in Dart (aurora_scene.dart); this draws the sky, the aurora and
// the black ice that reflects it.
//
// Round 3: on a drop the camera tilts up (the horizon uniform moves down)
// into a corona: rays converging on the magnetic zenith in a slowly
// spiralling crown. It replaced the old 4th curtain, so drops cost less
// than before. The stars and the Milky Way wheel round a pole above the
// screen; the moon's halo, the snow's haze and the lake's glowing cracks
// are cheap terms on top.
//
// Cost: each curtain is found with a short root search (6..10 steps, a
// constant bound with an early break), fine detail is skipped where it
// would alias (far curtains, the reflection), and the Milky Way's noise
// only runs inside its band, so the whole thing can render near window
// resolution.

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
uniform vec4 uLook2;   // glow (overall brightness), ray drift, quiet (1 when nothing plays), star wheel angle
uniform vec4 uLook3;   // crown (the drop's corona), lake glow, moon, snow
uniform vec4 uLook4;   // moon centre (q units), corona spin, lake glow reach
uniform vec4 uLook5;   // tilt (q units the horizon moved down), moon radius, beat (808 + kick thump), 0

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
  // hash12() of the four corners at once.
  vec4 x = fract((i.x + vec4(0.0, 1.0, 0.0, 1.0)) * 0.1031);
  vec4 y = fract((i.y + vec4(0.0, 0.0, 1.0, 1.0)) * 0.1031);
  vec4 xx = x + 33.33, yy = y + 33.33;
  vec4 s = vec4(dot(vec3(x.x, y.x, x.x), vec3(yy.x, xx.x, xx.x)), dot(vec3(x.y, y.y, x.y), vec3(yy.y, xx.y, xx.y)),
      dot(vec3(x.z, y.z, x.z), vec3(yy.z, xx.z, xx.z)), dot(vec3(x.w, y.w, x.w), vec3(yy.w, xx.w, xx.w)));
  vec4 h = fract(((x + s) + (y + s)) * (x + s));
  h.xy = mix(h.xz, h.yw, u.x);
  return mix(h.x, h.y, u.y);
}

float fbm3(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 3; i++) {
    s += a * vnoise(p);
    p = p * 2.03 + vec2(17.1, 9.3);
    a *= 0.5;
  }
  return s;
}

// The 8 bands laid along the curtain: deep bass on the left, air on the
// right (a smooth Catmull-Rom through the 8 levels).
float bandAt(float x) {
  float p = clamp(x, 0.0, 1.0) * 7.0;
  float i = min(floor(p), 6.0);
  float t = p - i;
  // Pick b[i-1..i+2] without dynamic indexing.
  vec4 lo = uBandsLo;
  vec4 hi = uBandsHi;
  float b0 = i < 0.5 ? lo.x : (i < 1.5 ? lo.x : (i < 2.5 ? lo.y : (i < 3.5 ? lo.z : (i < 4.5 ? lo.w : (i < 5.5 ? hi.x : hi.y)))));
  float b1 = i < 0.5 ? lo.x : (i < 1.5 ? lo.y : (i < 2.5 ? lo.z : (i < 3.5 ? lo.w : (i < 4.5 ? hi.x : (i < 5.5 ? hi.y : hi.z)))));
  float b2 = i < 0.5 ? lo.y : (i < 1.5 ? lo.z : (i < 2.5 ? lo.w : (i < 3.5 ? hi.x : (i < 4.5 ? hi.y : (i < 5.5 ? hi.z : hi.w)))));
  float b3 = i < 0.5 ? lo.z : (i < 1.5 ? lo.w : (i < 2.5 ? hi.x : (i < 3.5 ? hi.y : (i < 4.5 ? hi.z : hi.w))));
  float t2 = t * t, t3 = t2 * t;
  float b = 0.5 * ((2.0 * b1) + (-b0 + b2) * t + (2.0 * b0 - 5.0 * b1 + 4.0 * b2 - b3) * t2 + (-b0 + 3.0 * b1 - 3.0 * b2 + b3) * t3);
  b = clamp(b, 0.0, 1.0);
  // Silence: a gentle built-in shape instead of flat.
  return mix(b, 0.42 + 0.2 * sin(x * 5.0 + 1.3), uLook2.z);
}

// Kick waves travelling along the curtains, left to right.
float ripple(float x) {
  vec4 pos = -0.2 + uRipAge * 1.15;
  vec4 d = (x - pos) / 0.085;
  vec4 g = exp(-d * d) * uRipAmp;
  return g.x + g.y + g.z + g.w;
}

const vec3 cGreen = vec3(0.13, 1.0, 0.46);
const vec3 cHem = vec3(0.62, 1.0, 0.78);
const vec3 cTeal = vec3(0.05, 0.78, 0.74);
const vec3 cViolet = vec3(0.46, 0.2, 1.0);
const vec3 cPink = vec3(1.0, 0.16, 0.55);

// The aurora as real curtains: thin glowing sheets hanging over a wiggly
// line on the ground plane, z = z0 + a1 sin(f1 x) + a2 sin(f2 x), between
// two altitudes. Each view ray (X, Y, 1) crosses a curtain wherever its
// ground track meets that line; perspective then gives the swooping lower
// edges, the folds (where we look along the sheet it's brighter and the
// rays bunch up) and the rays converging overhead, for free.
//
// geo: z0 (distance), bottom altitude, height, a1. shape: f1, a2, f2, seed.
// look: brightness, violet bias, ray density, extra drop (lowering) on hits.
// n: search steps (<= 10). fine: 1 = the finest rays (near, in the sky),
// 0 = no fine rays, -1 = the soft reflection in the ice (no hem detail).
vec3 curtain(float X, float Y, vec4 geo, vec4 shape, vec4 look, float rip, float band, float n, float fine) {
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
  float Hmax = geo.z * 2.4 * (1.0 + 0.6 * hue);

  float lo = z0 - a1 - a2 - 0.01;
  float hi = z0 + a1 + a2 + 0.01;
  // Only where the ray is between the curtain's bottom and top.
  if (Y * hi < B - 0.1 || Y * lo > B + Hmax) return vec3(0.0);

  float fX1 = f1 * X, fX2 = f2 * X;
  float stp = (hi - lo) / n;
  float pt = lo;
  float pg = lo - (z0 + a1 * sin(fX1 * lo + ph1) + a2 * sin(fX2 * lo + ph2));
  vec3 acc = vec3(0.0);
  vec3 top = mix(cViolet, cPink, clamp(0.15 + hue * 0.85, 0.0, 1.0));
  float rlen = sqrt(X * X + Y * Y + 1.0);
  float hemK = fine < 0.0 ? 12.0 : 40.0 + 50.0 * fine;
  float bright = look.x * uLook2.x * (1.0 + 1.5 * rip);
  for (int i = 1; i <= 10; i++) {
    if (float(i) > n) break;
    float tc = lo + stp * float(i);
    float g = tc - (z0 + a1 * sin(fX1 * tc + ph1) + a2 * sin(fX2 * tc + ph2));
    if ((pg < 0.0) != (g < 0.0)) {
      float tau = pt + (tc - pt) * pg / (pg - g);
      float x = X * tau;
      float d = Y * tau - B;
      if (d > -0.1) {
        // Looking along the sheet: a longer path through it, brighter.
        float zp = a1 * f1 * cos(f1 * x + ph1) + a2 * f2 * cos(f2 * x + ph2);
        float cs = abs(1.0 - zp * X) / (sqrt(1.0 + zp * zp) * rlen);
        float dens = 1.3 / (cs + 0.38);

        // Each ray reaches its own height.
        float rl = 0.5 + 0.8 * vnoise(vec2(x * 3.2 * look.z + drift * 0.25 + seed * 7.0, t * 0.22));
        float H = geo.z * (0.5 + 0.85 * band) * (1.0 + 0.3 * surge + 0.55 * hue) * (1.0 + 0.5 * rip) * rl;
        float dd = max(d, 0.0);
        float below = exp(min(d, 0.0) * hemK);
        float h01 = clamp(dd / max(H, 0.02), 0.0, 2.0);
        // A bright core low down, a long faint tail of rays above.
        float prof = below * (0.72 * exp(-dd / (0.17 * H)) + 0.25 * exp(-dd / (0.62 * H)));
        // The thin, nearly white lower hem.
        float hem = below * exp(-dd / (0.012 + 0.03 * H));

        // Rays: crisp vertical streaks; finer ones up close.
        float r1 = vnoise(vec2(x * 15.0 * look.z + drift + seed * 11.0, dd * 0.55 - t * 0.28 + seed));
        float rays = smoothstep(0.2, 0.92, r1);
        rays *= rays;
        if (fine > 0.5) {
          float r2 = vnoise(vec2(x * 48.0 * look.z - drift * 1.7, dd * 1.3 - t * 0.5 - fl * 0.12 + seed * 2.0));
          rays = rays * 0.7 + 0.45 * smoothstep(0.35, 1.0, r2);
        }
        // Higher up the curtain is all rays and no sheet.
        rays = mix(0.42 + 1.1 * rays, 0.06 + 1.55 * rays, smoothstep(0.0, 0.8, h01));
        float blotch = 0.4 + 0.95 * vnoise(vec2(x * 0.7 - fl * 0.05 + seed * 4.0, t * 0.05));

        // Colour by real height: tall drop rays reach up into violet-pink.
        float hc = dd / (geo.z * (0.55 + 0.45 * band));
        vec3 col = mix(cGreen, cTeal, smoothstep(0.15, 0.55, hc));
        col = mix(col, top, smoothstep(0.3, 1.1, hc + look.y + hue * 0.15) * (0.75 + 0.25 * hue));
        // Tips fade out, so the sky stays dark between the curtains.
        float fade = 1.0 - smoothstep(0.9, 1.9, h01);

        float b = bright * (0.45 + 0.85 * band) * blotch;
        acc += col * prof * rays * dens * b * fade;
        if (fine >= 0.0) {
          acc += mix(cHem, vec3(1.0, 0.78, 0.92), hue * 0.4) * hem * (0.45 + 0.7 * rays) * dens * b * 0.5;
          // Strong displays (drops, 808s): a magenta fringe under the
          // brightest folds of the hem.
          float fr = (d + 0.04) / 0.032;
          acc += cPink * exp(-fr * fr) * (0.5 * hue + 0.3 * surge) * look.w * dens * b * rays * (0.3 + 0.7 * blotch);
        } else {
          acc += cGreen * hem * dens * b * 0.25;
        }
        // A faint glow around the sheet, leaking a little below the hem.
        acc += mix(cGreen, cTeal, 0.3) * (exp(-abs(d - 0.25) / 0.3) * smoothstep(-0.2, 0.08, d) * 0.014 + exp(min(d, 0.0) * 5.0) * 0.02) * b;
      }
    }
    pt = tc;
    pg = g;
  }
  // Haze swallows it toward the horizon.
  return acc * smoothstep(0.0, 0.1, Y);
}

vec3 aurora(vec2 q, float A, float ySign, float fine, float band, float rip) {
  float hz = uLook.x;
  // Narrow screens see a wider slice of sky (squeezed sideways).
  float m = clamp(1.0 + 1.25 * (1.0 / A - 0.65), 1.0, 3.0);
  float K = 1.3;
  float X = (q.x - 0.5 * A) * K * m;
  float Y = (q.y - hz) * K * ySign;
  float rd = 1.0 / m;
  float hue = uLook.z;
  // Search steps: fewer in the soft reflection.
  float hq = max(fine, 0.0);
  float nf = 6.0 + 2.0 * hq;
  float nm = fine < 0.0 ? 7.0 : 8.0 + 2.0 * hq;

  vec3 L = vec3(0.0);
  // Three curtains, one call in a loop (Direct3D's shader compiler pastes in
  // every call, and one per curtain froze the app for seconds on Windows):
  // far away, low over the mountains (its reflection is a thin line hidden
  // under the far shore: skipped), behind, and the main curtain.
  for (int i = 0; i < 3; i++) {
    if (i == 0 && fine < 0.0) continue;
    vec4 geo = i == 0 ? vec4(11.0, 1.05, 1.0, 2.6) : (i == 1 ? vec4(6.0, 1.15, 1.4, 1.8) : vec4(3.2, 1.15, 1.6, 1.3));
    vec4 shape = i == 0 ? vec4(0.33, 0.9, 0.9, 4.7) : (i == 1 ? vec4(0.5, 0.6, 1.35, 2.3) : vec4(0.75, 0.45, 1.9, 0.0));
    vec4 look = i == 0 ? vec4(0.42, 0.12, rd * 0.5, 0.5) : (i == 1 ? vec4(0.58, 0.06, rd * 0.75, 0.8) : vec4(1.05, 0.0, rd, 1.0));
    L += curtain(X, Y, geo, shape, look, rip * (i == 0 ? 0.5 : (i == 1 ? 0.7 : 1.0)), band,
        i == 0 ? nf : nm, i == 0 ? 0.0 : (i == 1 ? min(fine, 0.0) : fine));
  }
  // Under the corona the curtains step back a little.
  return L * (1.0 - 0.3 * uLook3.x * max(ySign, 0.0));
}

// The corona: looking straight up the field lines, the curtains become
// rays converging on one point overhead, hanging from a wavy ring (their
// lower hems seen from below). Log-spiral rays turn slowly with the music.
// band, rip: the curtains' own values at this x (shared, to save work).
vec3 corona(vec2 q, float A, float hz, float band, float rip) {
  float cr = uLook3.x;
  float hue = uLook.z;
  vec2 C = vec2(0.5 * A, hz + 0.9);
  float wide = mix(1.0, 1.3, clamp(A - 0.6, 0.0, 1.0));
  vec2 d = vec2((q.x - C.x) / wide, q.y - C.y);
  float r = max(length(d), 1e-3);
  float ang = atan(d.x, -d.y - 1e-5);
  float spin = uLook4.z;
  float beat = uLook5.z;
  // The crown stays in the upper sky and breathes: it swells on every
  // 808 / kick and settles between them.
  float ringR = (0.27 + 0.13 * cr + 0.05 * beat * cr) * (1.0 + 0.08 * sin(ang * 5.0 + spin * 1.3) + 0.045 * sin(ang * 11.0 - uTime * 0.35 - spin));
  float dd = ringR - r;
  // Outside the crown there is nothing left to see.
  if (dd < -0.13) return vec3(0.0);
  float inside = max(dd, 0.0);
  float below = exp(min(dd, 0.0) * 36.0);
  // Rays along log spirals.
  float sp = ang + 0.5 * log(r + 0.03) - spin;
  float r1 = vnoise(vec2(sp * 36.0, r * 1.4 - uTime * 0.2));
  float rays = smoothstep(0.22, 0.95, r1);
  rays *= rays;
  float r2 = vnoise(vec2(sp * 105.0 + 7.0, r * 2.5 - uTime * 0.35 - uMisc.y * 0.08));
  rays = rays * 0.72 + 0.42 * smoothstep(0.4, 1.0, r2);
  float len = ringR * (0.3 + 0.55 * band) * (1.0 + 0.5 * rip) * (0.8 + 0.35 * beat);
  float h01 = inside / max(len, 0.02);
  float prof = below * (0.7 * exp(-h01 * 2.2) + 0.3 * exp(-h01 * 0.7));
  float hem = below * exp(-inside / 0.014);
  vec3 top = mix(cViolet, cPink, clamp(0.2 + hue * 0.8, 0.0, 1.0));
  vec3 col = mix(cGreen, cTeal, smoothstep(0.1, 0.6, h01));
  col = mix(col, top, smoothstep(0.35, 1.1, h01) * 0.85);
  float b = (0.55 + 0.8 * band) * (1.0 + 1.3 * rip) * (0.6 + 0.45 * beat) * (0.85 + 0.3 * sin(ang * 3.0 + spin * 0.7 + 1.0) * sin(ang * 1.3 - uTime * 0.07));
  vec3 L = col * prof * rays * b * 1.3;
  L += mix(cHem, vec3(1.0, 0.8, 0.94), hue * 0.4) * hem * (0.4 + 0.8 * rays) * b * 0.9;
  // A magenta fringe under the crown's hem.
  float fr = (dd + 0.035) / 0.03;
  L += cPink * exp(-fr * fr) * (0.25 + 0.4 * hue) * b * rays;
  // The zenith glows softly where every ray meets.
  L += mix(cTeal, top, 0.6) * exp(-r / 0.16) * (0.05 + 0.08 * beat);
  return L * cr * uLook2.x * smoothstep(0.0, 0.15, q.y - hz);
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
  vec3 auroraAmb = mix(cGreen, mix(cViolet, cPink, 0.5), hue * 0.6);
  // The 8 bands and the kick waves along the curtains at this x (the
  // reflection's small wobble doesn't need its own).
  float x01 = clamp(q.x / A, 0.0, 1.0);
  float bandX = bandAt(x01);
  float ripX = ripple(x01);

  // The aurora, above the horizon or mirrored in polished ice: sharp at the
  // far shore, rougher and streaked toward us.
  bool sky = q.y >= hz;
  float ld = hz - q.y;
  float near = clamp(ld / max(hz, 0.05), 0.0, 1.0);
  // Ground-plane coordinates for perspective textures.
  float z = 0.22 / (max(ld, 0.0) + 0.012);
  vec2 pl = vec2((q.x - 0.5 * A) * z, z);
  float n1 = 0.0;
  vec2 rq = q;
  if (!sky) {
    n1 = vnoise(vec2(pl.x * 2.2, pl.y * 7.0));
    float wob = (n1 - 0.5) * (0.003 + 0.022 * near);
    float smear = (vnoise(vec2(q.x * 60.0, pl.y * 2.0)) - 0.5) * 0.03 * near;
    rq += vec2(wob, smear);
  }
  vec3 aur = aurora(rq, A, sky ? 1.0 : -1.0, sky ? 1.0 : -1.0, bandX, ripX);

  vec3 c;
  if (sky) {
    // ---- sky ----
    float k = clamp((q.y - hz) / S, 0.0, 1.0);
    vec3 horizon = vec3(0.03, 0.07, 0.11);
    vec3 mid = vec3(0.012, 0.028, 0.062);
    vec3 zen = vec3(0.004, 0.008, 0.024);
    c = mix(horizon, mid, smoothstep(0.0, 0.45, k));
    c = mix(c, zen, smoothstep(0.35, 1.0, k));
    // Airglow along the horizon, lit by the aurora.
    c += auroraAmb * (0.03 + 0.015 * uLook.y) * exp(-k * 7.0) * glow;

    // The sky wheels round a pole above the screen (a time-lapse); the
    // pattern is anchored to the untilted view.
    vec2 P = vec2(0.5 * A, hz + 0.6);
    float sr = sin(uLook2.w), cr0 = cos(uLook2.w);
    vec2 v = q - P;
    vec2 qs = P + vec2(cr0 * v.x - sr * v.y, sr * v.x + cr0 * v.y) + vec2(0.0, uLook5.x);
    float snowK = uLook3.w;
    float moonK = uLook3.z;
    float clear = 1.0 - 0.5 * snowK - 0.35 * moonK;

    // Milky Way: a faint dusty band across the sky (noise only inside it).
    vec2 p0 = vec2(A * 0.15, 1.0);
    vec2 dir = normalize(vec2(A * 0.75, -S * 0.9));
    vec2 nrm = vec2(-dir.y, dir.x);
    float dm = dot(qs - p0, nrm);
    float band = exp(-dm * dm / 0.012);
    if (abs(dm) < 0.26) {
      float along = dot(qs - p0, dir);
      float cloud = fbm3(vec2(along * 5.0, dm * 9.0) + 2.0);
      float dust = smoothstep(0.4, 0.66, fbm3(vec2(along * 9.0, dm * 22.0) + 11.0));
      float mw = band * (0.3 + cloud) * (1.0 - 0.8 * dust * exp(-dm * dm / 0.003));
      c += mix(vec3(0.4, 0.46, 0.68), vec3(0.62, 0.56, 0.52), exp(-dm * dm / 0.002)) * mw * 0.075 * clear;
    }

    // Faint far stars (the bright ones are painted crisp on top).
    vec2 g = qs * 170.0;
    vec2 id = floor(g);
    float h = hash12(id);
    float thresh = 0.87 - 0.12 * band;
    if (h > thresh) {
      vec2 off = vec2(hash12(id + 7.1), hash12(id + 3.7)) - 0.5;
      float dd = length(fract(g) - 0.5 - off * 0.6);
      float br = (h - thresh) / (1.0 - thresh);
      float tw = 0.75 + 0.25 * sin(t * (1.0 + 3.0 * hash12(id + 1.3)) + h * 40.0);
      tw += uHits.z * 0.6 * step(0.7, hash12(id + 9.9));
      c += vec3(0.75, 0.82, 1.0) * smoothstep(0.26, 0.0, dd) * br * tw * 0.6 * smoothstep(0.0, 0.08, k) * clear;
    }

    // Moonlight: a halo and a paler sky around the moon.
    if (moonK > 0.001) {
      float dmn = length(q - uLook4.xy);
      float mr = uLook5.y;
      // The halo breathes a little with the 808.
      c += vec3(0.62, 0.68, 0.86) * moonK * ((0.1 + 0.05 * uLook.y) * exp(-max(dmn - mr, 0.0) / (0.045 + 0.015 * uLook.y)) + 0.03 * exp(-dmn / 0.4) + 0.01);
    }
    // Snowfall: a soft overcast haze, lit faintly by the aurora.
    c = mix(c, vec3(0.04, 0.06, 0.09) + auroraAmb * 0.025 * glow, snowK * 0.22 * smoothstep(0.0, 0.6, k + 0.2));

    c += aur;
    if (uLook3.x > 0.01) c += corona(q, A, hz, bandX, ripX);
  } else {
    // ---- black ice ----
    float far = clamp(z / 18.0, 0.0, 1.0);

    // The sky mirrored in it.
    float k = clamp(ld / S, 0.0, 1.0);
    vec3 skyR = mix(vec3(0.028, 0.06, 0.098), vec3(0.01, 0.024, 0.055), smoothstep(0.0, 0.5, k));
    vec3 refl = skyR + aur * 0.62;
    if (uLook3.z > 0.001) {
      vec2 mq = vec2(uLook4.x, 2.0 * hz - uLook4.y);
      vec2 dq = (rq - mq) * vec2(1.0, 0.45);
      refl += vec3(0.62, 0.68, 0.86) * uLook3.z * (0.07 * exp(-length(dq) / 0.08) + 0.012);
    }
    float fres = mix(0.8, 0.34, smoothstep(0.0, 0.7, near));

    vec3 ice = vec3(0.008, 0.022, 0.04);
    c = ice + refl * fres;

    // Long pressure cracks in the ice, catching the aurora light.
    float cw = 0.03 + 0.05 * far;
    float cr1 = abs(vnoise(vec2(pl.x * 0.55, pl.y * 2.2) + vec2(n1 * 0.8, 5.0)) - 0.5);
    float cr2 = abs(vnoise(vec2(pl.x * 1.6, pl.y * 5.5) + vec2(19.0, n1)) - 0.5);
    float crack = (1.0 - smoothstep(0.0, cw, cr1)) * 0.9 + (1.0 - smoothstep(0.0, cw * 0.7, cr2)) * 0.35;
    crack *= (1.0 - far) * smoothstep(0.02, 0.2, near);
    c += (vec3(0.32, 0.45, 0.58) * 0.07 + auroraAmb * 0.04 * glow) * crack;
    // The lake wakes: light spreads through the cracks from the middle,
    // and every kick sends a pulse of it outward.
    float iceG = uLook3.y;
    if (iceG > 0.005) {
      vec2 ctr = vec2(0.5 * A, hz * 0.55);
      float dist = length((q - ctr) * vec2(0.55, 1.6));
      float reach = uLook4.w * 1.15;
      float m = smoothstep(reach, reach - 0.18, dist) * iceG;
      vec4 rr = (dist - uRipAge * 0.6) / 0.05;
      float pl = dot(exp(-rr * rr), uRipAmp);
      vec3 gc = mix(mix(cTeal, cGreen, 0.35), mix(cViolet, cPink, 0.5), hue * 0.55);
      float soft = (1.0 - smoothstep(0.0, cw * 3.5, cr1)) * (1.0 - far);
      c += gc * (crack * 0.55 + soft * 0.12) * m * (0.55 + 0.35 * uHits.w + 1.3 * pl);
      c += gc * 0.025 * m * (1.0 + 1.5 * pl) * smoothstep(0.02, 0.3, near);
    }
    // Long streaks of polish.
    float sheen = vnoise(vec2(pl.x * 0.3, pl.y * 4.5));
    c += auroraAmb * 0.022 * smoothstep(0.55, 0.95, sheen) * (1.0 - far) * glow;

    // Snow drifting onto the ice near us.
    float sn = fbm3(pl * vec2(0.9, 2.4) + vec2(3.0, 0.0));
    float e = 0.62 - 0.22 * near * near;
    float snow = smoothstep(e, e + 0.05, sn) * near;
    vec3 snowCol = vec3(0.15, 0.19, 0.29) + auroraAmb * (0.05 + 0.03 * uLook.y) * glow;
    snowCol *= 0.85 + 0.3 * smoothstep(e, e + 0.25, sn);
    c = mix(c, snowCol, snow * 0.85);
    // Glints in the snow; the hats make a few flare.
    vec2 sg = fc * 0.5;
    float sh = hash12(floor(sg));
    if (snow > 0.5 && sh > 0.985) {
      float sp = smoothstep(0.5, 0.0, length(fract(sg) - 0.5));
      c += vec3(0.7, 0.85, 1.0) * sp * (0.25 + 0.6 * uHits.z * step(0.993, sh)) * snow;
    }

    // A cold sheen along the far shore.
    c += auroraAmb * 0.05 * exp(-ld * 70.0) * glow;
  }

  // Tone: keep the aurora's core soft instead of clipping.
  // Mostly hue-preserving, so the greens and pinks stay saturated; a
  // little per-channel roll-off lets the brightest folds go pale.
  c = max(c, vec3(0.0));
  float mx = max(max(c.r, c.g), c.b);
  vec3 hp = c * ((1.0 - exp(-mx * 1.25)) / max(mx, 1e-4));
  c = mix(hp, 1.0 - exp(-c * 1.25), 0.3);

  // Dither against banding in the dark gradients.
  c += (hash12(fc + fract(t) * 61.0) - 0.5) / 255.0;

  // Keep every standard uniform live (unused ones must not be dropped).
  c += 1e-6 * (uHits.x + uHits.y + uHits.w + uLevels.x + uLevels.y + uLevels.z + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.x + uMisc.y + uMisc.z + uMisc.w
      + uLook5.z + uLook5.w);
  fragColor = vec4(max(c, vec3(0.0)), 1.0);
}
