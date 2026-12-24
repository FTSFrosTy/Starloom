#version 460 core
#include <flutter/runtime_effect.glsl>

// Snow Globe: a glass globe with a village inside, on a carved stand, in a
// dark room with a fire going.
//
// The village and the stand are pictures rendered once (village_bake.dart);
// here they are lit house by house with the music, moved with depth, bent
// by the glass, and the glass itself, its reflections and the room are
// drawn. No long loops: a dozen soft lights in the room, two thin curtains
// of light on a drop, nine texture reads inside the globe.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo; // bands 0..3 (deep bass first)
uniform vec4 uBandsHi; // bands 4..7
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uGlobe;   // centre x, y, radius (pixels), rock angle
uniform vec4 uView;    // parallax x, y, pointer x, y (globe radii, y up)
uniform vec4 uLitA;    // light of houses 0..3
uniform vec4 uLitB;    // houses 4..7
uniform vec4 uLitC;    // tree, lamps, aurora, blizzard glow
uniform vec4 uGlint;   // rim glint: angle, strength; tap glint: x, y
uniform vec4 uFx;      // tap glint age, its strength, pointer presence, fire
uniform vec4 uBake;    // village picture's top; the stand's half width, top, bottom

uniform vec4 uDust;    // drift x, y of the finest snow, how much, streaking
uniform float uHere;   // 0 ... 1: the village and the stand fade in

uniform sampler2D uBase;  // moonlit colours
uniform sampler2D uLa;    // light amounts of houses 0..2
uniform sampler2D uLb;    // 3..5
uniform sampler2D uLc;    // 6, 7, tree
uniform sampler2D uExtra; // depth, lamps, snow
uniform sampler2D uFoot;  // the stand

out vec4 fragColor;

float sq(float x) { return x * x; }

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
             mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

vec3 toLin(vec3 c) { return c * c * (0.75 + 0.25 * c); }

// One out-of-focus light: a soft disc, a touch brighter at its edge.
float disc(vec2 d, float r) {
  float x = length(d) / r;
  return (0.50 + 0.50 * x * x) * smoothstep(1.0, 0.80, x);
}

const vec3 GOLD = vec3(1.0, 0.56, 0.20);

// The room behind: p in globe radii (y up).
vec3 room(vec2 p, vec2 uv) {
  float t = uTime;
  // Night walls, plum in the shadows, the fire's light from the right.
  vec3 c = mix(vec3(0.0045, 0.0060, 0.0190), vec3(0.0130, 0.0070, 0.0200), uv.y);
  float fire = uFx.w;
  vec2 f = p - vec2(1.75, -0.75);
  c += vec3(0.17, 0.042, 0.010) * fire * exp(-dot(f, f) * 0.85);
  c += vec3(0.75, 0.24, 0.045) * fire * exp(-dot(f, f) * 4.2) * 0.40;
  // A tall window on the left, far out of focus, moonlight on frost.
  vec2 w = p - (uMisc.z < 0.8 ? vec2(-0.56, 1.55) : vec2(-1.62, 0.36));
  float pane = smoothstep(0.42, 0.24, abs(w.x)) * smoothstep(0.75, 0.52, abs(w.y));
  pane *= 1.0 - 0.45 * smoothstep(0.09, 0.0, abs(w.x)) - 0.45 * smoothstep(0.09, 0.0, abs(w.y));
  c += vec3(0.020, 0.042, 0.105) * pane;
  // A garland of lights across the back and a lit tree, all bokeh.
  for (int i = 0; i < 13; i++) {
    float k = float(i);
    float h = fract(k * 0.618 + 0.13), h2 = fract(k * 0.377 + 0.41);
    vec2 q;
    float r;
    if (i < 8) {
      float x = -1.9 + k * 0.545 + 0.10 * sin(k * 5.0);
      q = vec2(x, (uMisc.z < 0.8 ? 1.36 : 0.98) - 0.13 * cos(x * 2.9) + 0.05 * h);
      r = 0.075 + 0.045 * h2;
      // On a phone only the middle of the wall shows.
      if (uMisc.z < 0.8) {
        q.x *= 0.44;
        r *= 0.62;
      }
    } else {
      q = vec2(1.32 + 0.42 * h, 0.55 - 0.75 * h2);
      r = 0.07 + 0.05 * h;
    }
    vec3 col = i == 2 || i == 7 || i == 10 ? vec3(0.75, 0.10, 0.07) : i == 5 || i == 12 ? vec3(0.10, 0.42, 0.24) : GOLD;
    float tw = 0.65 + 0.35 * sin(t * (0.5 + h) + k * 2.4);
    c += col * disc(p - q, r) * tw * (0.105 + 0.10 * h2);
  }
  // The table the stand is on: polished, catching the fire.
  float ty = -1.36;
  float below = smoothstep(ty + 0.01, ty - 0.01, p.y);
  if (below > 0.0) {
    float grain = noise(vec2(p.x * 2.0 + 3.0, p.y * 42.0));
    vec3 tab = vec3(0.050, 0.022, 0.014) * (0.7 + 0.6 * grain);
    tab += vec3(0.55, 0.19, 0.04) * fire * exp(-sq((p.x - 1.5) * 1.1) - sq((p.y - ty) * 1.4)) * 0.45;
    tab += vec3(0.05, 0.09, 0.18) * exp(-sq((p.x + 1.6) * 1.5)) * 0.5;
    c = mix(c, tab, below);
  }
  return c;
}

// A window with four panes, as the glass mirrors it. d: direction.
float windowIn(vec3 d, vec3 to, vec3 tx, vec3 ty, vec2 size) {
  float z = dot(d, to);
  if (z < 0.2) return 0.0;
  vec2 q = vec2(dot(d, tx), dot(d, ty)) / z / size;
  vec2 a = abs(q);
  float m = smoothstep(1.0, 0.90, a.x) * smoothstep(1.0, 0.93, a.y);
  m *= smoothstep(0.045, 0.085, a.x) * smoothstep(0.03, 0.06, abs(a.y - 0.02));
  // Clouded lower corner, brighter towards the top.
  return m * (0.72 + 0.28 * q.y);
}

// The finest snow, hundreds of specks to a layer, glittering as it turns.
float dust(vec2 q, float cells, vec2 off, float seed) {
  vec2 g = q * cells + off * cells;
  vec2 i = floor(g), f = fract(g) - 0.5;
  float h = hash21(i + seed), h2 = fract(h * 57.31);
  vec2 c = (vec2(h, h2) - 0.5) * 0.62;
  vec2 d = f - c;
  // Fast flow draws them out along their way.
  d.x /= 1.0 + 1.5 * uDust.w;
  float tw = 0.35 + 0.65 * sq(sin(uTime * (0.6 + 1.7 * h2) + h * 40.0));
  float big = 0.07 + 0.12 * h2 * h2;
  return smoothstep(big, big * 0.3, length(d)) * tw * step(h, uDust.z);
}

vec3 warmRamp(float l) {
  // Embers to candle to nearly white, as real lamps do.
  vec3 c = vec3(1.0, 0.40, 0.095) * l * 1.25;
  float hot = max(0.0, l - 0.55);
  return c + vec3(0.10, 0.34, 0.26) * hot * hot / (0.4 + hot) * 1.25;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float live = 1e-6 * (uTime + dot(uHits + uLevels + uBandsLo + uBandsHi + uMisc, vec4(1.0)));
  vec2 uv = frag / uSize;
  float R = max(uGlobe.z, 1.0);
  vec2 s = (frag - uGlobe.xy) / R;
  s.y = -s.y;
  float ca = cos(uGlobe.w), sa = sin(uGlobe.w);
  // Rocks on its foot, not its middle.
  vec2 piv = vec2(0.0, -1.45);
  vec2 p = s - piv;
  p = vec2(ca * p.x + sa * p.y, -sa * p.x + ca * p.y) + piv;
  float px = 1.4 / R;
  float r = length(p);

  float village = dot(uLitA + uLitB, vec4(0.125));
  vec3 c = vec3(0.0);
  float inside = smoothstep(1.0 + px * 0.5, 1.0 - px * 0.5, r);

  if (inside < 1.0) {
    c = room(s, uv);
    // The globe's own light on the air round it.
    float d = max(0.0, r - 1.0);
    c += (GOLD * village * 0.045 + vec3(0.08, 0.14, 0.32) * (0.07 + uLitC.w * 0.08) + vec3(0.03, 0.15, 0.13) * uLitC.z * 0.10) * exp(-d * 4.5);
  }

  if (inside > 0.0) {
    float r2 = r * r, nz = sqrt(max(0.0, 1.0 - r2));
    vec2 dir = p / max(r, 1e-4);
    // The liquid is a lens: the middle a little larger, and near the rim
    // the view folds back on itself, as in thick glass.
    float lens = 0.94 + 0.06 * r2 * r2;
    float fold = smoothstep(0.90, 1.0, r) * (1.0 - 0.9 * smoothstep(-0.50, -0.68, p.y));
    vec2 q = p * lens - dir * fold * fold * 0.42;

    // Night in the liquid: moonlit mist low down, deep blue above.
    float up = q.y;
    vec3 sky = mix(vec3(0.020, 0.043, 0.125), vec3(0.0035, 0.0080, 0.034), smoothstep(-0.35, 0.95, up));
    sky += vec3(0.022, 0.044, 0.105) * exp(-sq((q.x + 0.42) * 1.5) - sq((up - 0.62) * 1.7));
    float mistN = noise(q * vec2(2.2, 4.0) + vec2(uTime * 0.05, 0.0));
    sky += (vec3(0.010, 0.022, 0.055) + GOLD * (0.012 + 0.055 * village)) * exp(-sq((up + 0.10 - 0.10 * mistN) * 3.0));
    // The room's lights far behind, upside down and tiny.
    vec2 b = -q * 1.45;
    sky += GOLD * 0.05 * (disc(b - vec2(-0.55, -0.62), 0.07) + disc(b - vec2(0.10, -0.78), 0.055) + disc(b - vec2(0.62, -0.60), 0.08));

    // The drop: curtains of light hang in the liquid.
    if (uLitC.z > 0.01) {
      float a = 0.0, hue = 0.0;
      for (int i = 0; i < 2; i++) {
        float k = float(i);
        float x = q.x * (1.7 + k * 0.8) + k * 3.7 + uTime * (0.10 + 0.05 * k);
        float base = 0.10 + 0.20 * k + 0.22 * (noise(vec2(x, uTime * 0.13 + k)) - 0.5) + 0.07 * sin(q.x * 6.0 + uTime * 0.6 + k * 2.0);
        float h = up - base;
        float rays = 0.45 + 0.55 * noise(vec2(x * 9.0 + sin(up * 2.0 + k) * 0.6, uTime * 0.35 + k * 5.0));
        float v = smoothstep(-0.035, 0.05, h) * exp(-max(h, 0.0) * (3.4 - k)) * rays;
        a += v;
        hue += v * clamp(h * 2.4, 0.0, 1.0);
      }
      hue /= max(a, 1e-3);
      sky += mix(vec3(0.05, 0.62, 0.38), vec3(0.42, 0.18, 0.72), hue) * a * uLitC.z * 0.85;
    }

    // Behind the village.
    sky += vec3(0.42, 0.56, 0.86) * dust(q, 46.0, uDust.xy * 0.6, 3.0) * (1.0 - fold) * 0.34 * (1.0 + 1.5 * uLitC.w);

    // The village, shifted by its depth: two steps find the place.
    vec2 e = vec2(0.5, 1.0 / (uBake.x + 1.0));
    vec2 sh = uView.xy;
    vec2 t0 = vec2((q.x + 1.0) * e.x, (uBake.x - q.y) * e.y);
    float d0 = texture(uExtra, t0).r * 2.0 - 0.82;
    vec2 q1 = q - sh * d0;
    float d1 = texture(uExtra, vec2((q1.x + 1.0) * e.x, (uBake.x - q1.y) * e.y)).r * 2.0 - 0.82;
    q1 = q - sh * mix(d0, d1, 0.7);
    vec2 tc = vec2((q1.x + 1.0) * e.x, (uBake.x - q1.y) * e.y);
    c = mix(c, sky, inside);
    if (tc.y > 0.0 && tc.y < 1.0) {
      vec4 bs = texture(uBase, tc);
      bs *= uHere;
      vec4 ex = texture(uExtra, tc);
      vec3 la = texture(uLa, tc).rgb, lb = texture(uLb, tc).rgb, lc = texture(uLc, tc).rgb;
      la *= la * 4.0;
      lb *= lb * 4.0;
      lc *= lc * 4.0;
      float lamp = ex.g * ex.g * 4.0;
      float l = dot(la, uLitA.xyz) + dot(lb, vec3(uLitA.w, uLitB.xy)) + dot(lc.rg, uLitB.zw) + lamp * uLitC.y;
      float tree = lc.b * uLitC.x;
      vec3 a = toLin(bs.rgb / max(bs.a, 0.02));
      // The paint's own hue, without the moon's blue.
      vec3 hue = a / vec3(0.48, 0.70, 1.0) + 0.004;
      hue /= max(hue.r, max(hue.g, hue.b));
      float lit = smoothstep(1.6, 0.4, l);
      vec3 v = a * (0.60 + 0.35 * uLitC.w);
      v += warmRamp(l) * mix(vec3(1.0), hue, 0.55 * lit);
      v += vec3(1.0, 0.60, 0.24) * tree * mix(vec3(1.0), hue * 1.25, 0.72) * 0.85;
      // The aurora on the snow.
      v += a * (vec3(0.1, 1.5, 0.9) + vec3(0.7, 0.2, 1.1) * (0.5 + 0.5 * sin(q.x * 4.0 + uTime))) * uLitC.z * 0.26;
      // Liquid in between: the far houses sink into it.
      float far = clamp(0.62 - (ex.r * 2.0 - 1.0), 0.0, 1.4);
      v = mix(v, sky * 1.1 + vec3(0.012, 0.020, 0.045), 0.20 * far);
      c = mix(c, v, bs.a * inside);
    }

    // And in front of it.
    float near = dust(q + 0.013, 27.0, uDust.xy, 11.0) * (1.0 - smoothstep(0.80, 0.95, r)) * smoothstep(-0.80, -0.45, q.y);
    c += (vec3(0.50, 0.64, 0.92) + GOLD * village * 0.4) * near * inside * 0.34 * (1.0 + 1.2 * uLitC.w);

    // ---- the glass ----
    vec3 n = vec3(p, nz);
    vec3 rd = vec3(2.0 * nz * n.xy, 2.0 * nz * nz - 1.0);
    float fres = 0.045 + 0.955 * pow(1.0 - nz, 4.0);
    vec3 g = vec3(0.0);
    // The room, mirrored: the window curves round the upper left, the fire
    // glows low on the right, the garland runs along the top.
    vec3 to = vec3(-0.741, 0.601, 0.300), tx = vec3(0.3753, 0.0, 0.9269), ty = vec3(0.5573, 0.7993, -0.2256);
    float win = windowIn(rd, to, tx, ty, vec2(0.36, 0.52));
    g += vec3(0.40, 0.62, 1.0) * win * (0.17 + 0.9 * fres);
    float ember = max(0.0, dot(rd, vec3(0.80, -0.30, 0.52)));
    float e4 = ember * ember;
    e4 *= e4;
    g += vec3(1.0, 0.34, 0.075) * uFx.w * (e4 * e4 * e4 * 0.16 + e4 * 0.03) * (0.6 + 6.0 * fres);
    // (The garland, as a string of small lights bent along the top.)
    float ga = atan(p.x, p.y) * 9.5, gk = floor(ga);
    float gr = 0.872 + 0.012 * cos(ga * 1.26);
    float bulb = length(vec2((fract(ga) - 0.5) * 0.92, (r - gr) * 11.0));
    if (abs(ga) < 9.0) {
      vec3 gc = mod(gk, 4.0) < 0.5 ? vec3(1.0, 0.16, 0.10) : mod(gk, 4.0) < 1.5 ? GOLD : mod(gk, 4.0) < 2.5 ? vec3(0.20, 0.75, 0.42) : GOLD;
      g += gc * (0.55 * smoothstep(0.20, 0.06, bulb) + 0.10 * exp(-bulb * bulb * 9.0)) * (0.6 + 0.4 * sin(uTime * 0.7 + gk * 1.9));
    }
    // The back of the globe mirrors the window once more, small and upside
    // down, on the far side.
    vec2 p2 = -p * 1.42;
    float r22 = dot(p2, p2);
    if (r22 < 1.0) {
      vec3 n2 = vec3(p2, sqrt(1.0 - r22));
      vec3 rd2 = vec3(2.0 * n2.z * n2.xy, 2.0 * n2.z * n2.z - 1.0);
      g += vec3(0.42, 0.58, 0.95) * windowIn(rd2, to, tx, ty, vec2(0.36, 0.52)) * 0.075;
    }
    // Rim: the wall of the glass seen edge on. Dark, then two bright lines.
    float wall = smoothstep(0.93, 0.985, r);
    c *= 1.0 - 0.55 * wall * inside;
    float left = 0.5 + 0.5 * dot(dir, vec2(-0.80, 0.60));
    float right = 0.5 + 0.5 * dot(dir, vec2(0.86, -0.51));
    vec3 rimC = vec3(0.36, 0.56, 1.0) * left * left * left + vec3(1.0, 0.42, 0.13) * right * right * right * uFx.w * 0.85 + vec3(0.035, 0.05, 0.10);
    float line1 = smoothstep(0.012, 0.0, abs(r - 0.989)), line2 = smoothstep(0.016, 0.0, abs(r - 0.945));
    g += rimC * (0.55 * line1 + 0.16 * line2 + 0.30 * fres);
    // Moonlight gathered by the globe: a bright bow inside the far wall.
    float bow = smoothstep(0.055, 0.0, abs(length(p - vec2(-0.10, 0.075)) - 0.985 + 0.05 * right));
    g += vec3(0.30, 0.46, 0.85) * bow * smoothstep(0.80, 1.0, right) * 0.32;
    // A snare rings the glass: a glint runs round the rim, tail behind.
    if (uGlint.y > 0.004) {
      for (int i = 0; i < 2; i++) {
        float da = atan(dir.y, dir.x) - uGlint.x - float(i) * 3.14159;
        da = mod(da + 3.14159, 6.28318) - 3.14159;
        float tail = da < 0.0 ? exp(da * 2.6) : exp(-da * 26.0);
        g += vec3(0.80, 0.92, 1.0) * uGlint.y * tail * (1.5 * line1 + 0.40 * smoothstep(0.86, 1.0, r) + 0.6 * line2);
      }
    }
    // A tap on the glass: a soft ring opens where it was touched.
    if (uFx.y > 0.004) {
      float dt = length(p - uGlint.zw), rr = uFx.x * 0.95;
      g += vec3(0.62, 0.82, 1.0) * uFx.y * (0.30 * exp(-sq((dt - rr) * (24.0 - 9.0 * min(uFx.x, 1.0)))) + 0.55 * exp(-dt * dt * 90.0) * exp(-uFx.x * 5.0));
    }
    // The finger's or mouse's own light, sliding over the curve.
    if (uFx.z > 0.004) {
      vec2 dp = p - uView.zw;
      g += vec3(0.30, 0.42, 0.72) * uFx.z * (0.10 * exp(-dot(dp, dp) * 9.0));
    }
    c += g * inside;
    // Where it sits in the brass.
    c *= 1.0 - 0.55 * smoothstep(0.10, 0.0, p.y + 0.90 - 0.19 * (1.0 - sqrt(max(0.0, 1.0 - p.x * p.x * 1.7)))) * inside;
  }

  // The stand in front, its foot on the table, the globe resting in it.
  vec2 ft = vec2((p.x + uBake.y) / (2.0 * uBake.y), (uBake.z - p.y) / (uBake.z - uBake.w));
  if (ft.x > 0.0 && ft.x < 1.0 && ft.y > 0.0 && ft.y < 1.0) {
    vec4 f = texture(uFoot, ft) * uHere;
    if (f.a > 0.0) {
      vec3 w = toLin(f.rgb / max(f.a, 0.02));
      // Firelight breathes on it; the village glows on the collar.
      w *= 0.80 + 0.25 * uFx.w * smoothstep(-0.8, 0.8, p.x);
      w *= vec3(1.0) + GOLD * village * 0.9 * smoothstep(-1.05, -0.80, p.y);
      c = mix(c, w, f.a);
    }
  }
  c = max(c, vec3(0.0));
  c = c / (1.0 + c * 0.24);
  c = pow(c, vec3(0.4545));
  // Fine grain against banding.
  c += (hash21(frag * 0.317) - 0.5) / 190.0;
  fragColor = vec4(c + live, 1.0);
}
