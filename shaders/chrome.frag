#version 460 core
#include <flutter/runtime_effect.glsl>

// Liquid Chrome: a pool of mirror-finish liquid metal in a dark studio.
// A ferrofluid crown of spikes rises out of it with the 808, kicks send
// rings across it, snares a quick shimmer, hats a sprinkle of glints.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo;
uniform vec4 uBandsHi;
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uRingAge; // seconds since the last 4 kicks (large = none)
uniform vec4 uRingAmp; // how hard each of those kicks was
uniform vec4 uFx;      // spikes (eased 808), wild (eased lift), snare age, sparkle
uniform vec4 uFx2;     // light hue drift, crown turn, snare strength, calm undulation

out vec4 fragColor;

const float CELL = 0.25;

float pow2(float x) { return x * x; }

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

// Nearest hex-cell centre (in cell units) and the distance to it.
vec3 hexCell(vec2 p) {
  vec2 s = vec2(1.0, 1.7320508);
  vec2 a = (floor(p / s) + 0.5) * s;
  vec2 b = (floor((p - vec2(0.5, 0.8660254)) / s) + 0.5) * s + vec2(0.5, 0.8660254);
  vec2 da = p - a;
  vec2 db = p - b;
  float la = dot(da, da);
  float lb = dot(db, db);
  return la < lb ? vec3(a, sqrt(la)) : vec3(b, sqrt(lb));
}

// The band a spike listens to, from its ring (0 centre = deep bass).
float bandAt(float k) {
  vec4 lo = max(vec4(0.0), 1.0 - abs(k - vec4(0.0, 1.0, 2.0, 3.0)));
  vec4 hi = max(vec4(0.0), 1.0 - abs(k - vec4(4.0, 5.0, 6.0, 7.0)));
  return dot(uBandsLo, lo) + dot(uBandsHi, hi);
}

float crownRadius() { return 0.62 + 0.5 * uFx.x + 0.12 * uFx.y; }

// The ferrofluid crown: a soft mound studded with sharp spikes.
float crown(vec2 p, out float slope) {
  slope = 0.0;
  float spike = uFx.x;
  float R = crownRadius();
  float r2 = dot(p, p);
  float env = exp(-r2 / (R * R));
  float h = (0.05 + 0.3 * spike) * env;
  if (spike < 0.004 || r2 > 6.0 * R * R) return h;
  float a = uFx2.y;
  float ca = cos(a), sa = sin(a);
  vec2 q = mat2(ca, -sa, sa, ca) * p / CELL;
  vec3 hc = hexCell(q);
  vec2 cw = hc.xy * CELL;
  float rc = length(cw);
  float envc = exp(-rc * rc / (0.62 * R * R));
  float b = bandAt(clamp(rc / R * 3.2, 0.0, 7.0));
  float rnd = hash21(hc.xy + 7.0);
  // Rings outside the crown stay small bumps.
  envc *= smoothstep(1.8 * R, 0.8 * R, rc);
  float tall = spike * envc * (0.5 + 0.75 * b) * (0.8 + 0.4 * rnd);
  float cone = max(0.0, 1.0 - sqrt(hc.z * hc.z + 0.0012) / 0.56);
  float sharp = mix(1.5, 2.6, clamp(spike + 0.3 * uFx.y, 0.0, 1.0));
  slope = sharp * tall;
  return h + 0.8 * tall * pow(cone, sharp);
}

// Everything that moves the surface besides the crown.
float waves(vec2 p, float far) {
  float T = uMisc.y * 0.55 + uTime * 0.25;
  float calm = uFx2.w;
  float wild = uFx.y;
  float h = 0.0;
  // A slow, glassy swell (also there when paused).
  float fade = 0.3 + 0.7 * far;
  h += 0.030 * calm * fade * sin(dot(p, vec2(0.55, 0.83)) * 1.3 + T * 0.9 + 0.6 * sin(p.x * 0.7 + T * 0.3));
  h += 0.020 * calm * fade * sin(dot(p, vec2(-0.86, 0.5)) * 1.9 - T * 1.1 + 0.8 * sin(p.y * 0.9 - T * 0.2));
  h += 0.010 * calm * fade * sin(dot(p, vec2(0.97, -0.24)) * 2.9 + T * 1.4);
  h += 0.012 * (calm + wild) * sin(dot(p, vec2(0.2, -0.98)) * 3.7 + T * 1.7) * far;
  h += 0.010 * wild * sin(dot(p, vec2(0.95, 0.3)) * 6.1 - T * 2.3) * far;
  // Kick rings from the centre.
  float r = length(p);
  float fr = 7.0 + 4.0 * uBandsLo.y;
  vec4 front = 0.35 + uRingAge * (2.4 + 0.8 * uLevels.x);
  vec4 rr = r - front;
  vec4 amp = uRingAmp * exp(-uRingAge * 1.25) * (0.07 + 0.03 * wild) * smoothstep(0.0, 0.08, uRingAge);
  vec4 shape = sin(rr * fr) * exp(-rr * rr * 6.0);
  h += dot(amp, shape) / (1.0 + 0.35 * r);
  // Snare: a fast shimmer sweeping across.
  float sa = uFx.z;
  if (sa < 1.2) {
    float x = dot(p, vec2(0.8, 0.6));
    float d = x - (-4.0 + sa * 11.0);
    h += 0.007 * uFx2.z * exp(-sa * 3.0) * exp(-d * d * 1.5) * sin(p.x * 11.0 + p.y * 8.0 - sa * 24.0) * far;
  }
  return h;
}

float height(vec2 p, float far) {
  float s;
  return crown(p, s) + waves(p, far);
}

float heightS(vec2 p, float far, out float slope) {
  return crown(p, slope) + waves(p, far);
}

// The electric palette, round and round: cyan, blue, violet, magenta.
vec3 hue(float t) {
  float a = 6.28318 * t;
  vec3 cyan = vec3(0.25, 0.85, 1.0);
  vec3 blue = vec3(0.30, 0.42, 1.0);
  vec3 violet = vec3(0.62, 0.36, 1.0);
  vec3 magenta = vec3(1.0, 0.36, 0.86);
  vec3 c = mix(cyan, blue, 0.5 + 0.5 * sin(a));
  c = mix(c, violet, 0.5 + 0.5 * sin(a + 2.1));
  return mix(c, magenta, 0.35 * (0.5 + 0.5 * sin(a + 4.2)));
}

// A dark studio: a thin light line on the horizon, tall strip lights
// standing round the pool, a softbox overhead, all on black so the chrome
// gets crisp highlights. The colours drift and swing on drops.
vec3 studio(vec3 r) {
  float lift = uFx.y;
  float drift = uFx2.x;
  vec3 cyan = mix(vec3(0.16, 0.82, 1.0), hue(0.1 + drift), 0.5 * lift);
  vec3 violet = mix(vec3(0.55, 0.28, 1.0), hue(0.6 + drift), 0.5 * lift);
  vec3 silver = vec3(0.88, 0.92, 1.0);
  float el = r.y;
  float az = atan(r.x, r.z);
  vec3 c = mix(vec3(0.004, 0.005, 0.008), vec3(0.012, 0.014, 0.022), smoothstep(-0.4, 0.5, el));
  // A faint wash from above so the near pool still shows its ripples.
  c += vec3(0.08, 0.09, 0.13) * smoothstep(0.2, 0.95, el);
  // The horizon: a thin bright line with a soft coloured glow.
  vec3 line = mix(cyan, violet, smoothstep(0.15, 1.1, abs(az + 0.5 * sin(drift * 5.0))));
  float ad = max(0.0, abs(az) - 0.7);
  float ahead = exp(-ad * ad * 3.0);
  c += mix(line, silver, 0.45) * exp(-abs(el - 0.012) * 70.0) * 1.6 * ahead;
  c += mix(line, silver, 0.3) * exp(-abs(el) * 13.0) * (0.11 + 0.12 * lift) * (0.4 + 0.6 * ahead);
  // Long horizontal light bars ahead: in the rippling pool they become
  // the flowing chrome lines.
  vec3 bars = silver * exp(-pow2((el - 0.085) * 60.0)) * 1.1
      + mix(silver, cyan, 0.65) * exp(-pow2((el - 0.19) * 40.0)) * 0.95
      + silver * exp(-pow2((el - 0.34) * 30.0)) * 0.55
      + mix(silver, violet, 0.7) * exp(-pow2((el - 0.56) * 22.0)) * 0.2;
  c += bars * exp(-ad * ad * 1.5) * (0.85 + 0.3 * lift);
  // Strip lights standing round the pool.
  float vert = smoothstep(-0.1, 0.06, el) * (1.0 - smoothstep(0.4, 0.7, el));
  float s1 = az - 0.95;
  float s2 = az + 0.9;
  float s3 = az - 2.0;
  float s4 = az + 2.05;
  float s5 = abs(az) - 3.14159;
  vec3 strips = violet * exp(-s1 * s1 * 60.0) * 2.2
      + cyan * exp(-s2 * s2 * 60.0) * 2.2
      + cyan * exp(-s3 * s3 * 18.0) * 2.4
      + violet * exp(-s4 * s4 * 18.0) * 2.4
      + silver * exp(-s5 * s5 * 7.0) * 2.2;
  c += strips * vert;
  // Overhead softbox.
  if (el > 0.4) {
    vec2 cp = r.xz / el;
    vec2 d = abs(cp - vec2(0.0, -0.45)) - vec2(0.8, 0.28);
    float box = 1.0 - smoothstep(-0.15, 0.15, max(d.x, d.y));
    c += silver * box * 1.7;
  }
  return c;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float aspect = uSize.x / max(uSize.y, 1.0);
  float portrait = 1.0 - smoothstep(0.7, 1.3, aspect);
  // Screen to camera: the crown sits in the upper third on a phone.
  float scale = mix(uSize.y, uSize.x * 1.0, portrait);
  vec2 centre = vec2(0.5 * uSize.x, uSize.y * mix(0.47, 0.33, portrait));
  vec2 uv = (frag - centre) / scale;
  uv.y = -uv.y;

  float play = uMisc.x;
  vec3 ro = vec3(0.0, 1.55, -5.0);
  vec3 ta = vec3(0.0, 0.3, 0.0);
  vec3 fw = normalize(ta - ro);
  vec3 rt = normalize(cross(vec3(0.0, 1.0, 0.0), fw));
  vec3 up = cross(fw, rt);
  float focal = mix(1.75, 2.15, portrait);
  vec3 rd = normalize(uv.x * rt + uv.y * up + focal * fw);

  float spike = uFx.x;
  float top = 0.25 + 1.55 * spike + 0.05 * uFx.y;
  float bottom = -0.2;
  vec3 col;
  float hitT = -1.0;
  vec3 pos = vec3(0.0);
  if (rd.y < -0.0005) {
    float t0 = max(0.0, (ro.y - top) / -rd.y);
    float t1 = (ro.y - bottom) / -rd.y;
    // Outside a cylinder round the crown the pool stays below slabTop,
    // so the march jumps straight down to it there.
    const float slabTop = 0.18;
    float tSlab = (ro.y - slabTop) / -rd.y;
    float Rb = crownRadius() * 2.2;
    float ca = dot(rd.xz, rd.xz);
    float cb = dot(ro.xz, rd.xz);
    float cc = dot(ro.xz, ro.xz) - Rb * Rb;
    float disc = cb * cb - ca * cc;
    float tc0 = 1e9, tc1 = -1.0;
    if (disc > 0.0 && ca > 1e-6) {
      float sq = sqrt(disc);
      tc0 = (-cb - sq) / ca;
      tc1 = (-cb + sq) / ca;
    }
    float t = t0;
    float lastT = t0;
    float lastD = 1.0;
    bool hit = false;
    for (int i = 0; i < 60; i++) {
      bool inC = t >= tc0 && t < tc1;
      if (!inC && t < tSlab) {
        // Nothing to hit up here: drop to the slab (or the crown).
        float tj = t < tc0 ? min(tSlab, tc0) : tSlab;
        t = max(t, tj) + 1e-4;
        lastT = t;
      } else {
        vec3 p = ro + rd * t;
        float far = 1.0 / (1.0 + 0.04 * t * t);
        float slope;
        float d = p.y - heightS(p.xz, far, slope);
        if (d < 0.0) {
          // Refine between the last two samples.
          float a = lastT, b = t;
          for (int j = 0; j < 5; j++) {
            float m = 0.5 * (a + b);
            vec3 pm = ro + rd * m;
            if (pm.y - height(pm.xz, far) < 0.0) { b = m; } else { a = m; }
          }
          t = 0.5 * (a + b);
          hit = true;
          break;
        }
        lastT = t;
        lastD = d;
        // Needle-sharp spikes need small steps; the open pool doesn't.
        float k = inC ? 0.7 / (1.0 + 3.2 * slope) : 0.7;
        t += max(0.006 + 0.0015 * t, d * k);
      }
      if (t > t1) {
        t = t1;
        hit = true;
        break;
      }
    }
    if (!hit) t = min(t, t1);
    hitT = t + 1e-6 * lastD;
    pos = ro + rd * t;
  }

  if (hitT > 0.0) {
    float t = hitT;
    float far = 1.0 / (1.0 + 0.04 * t * t);
    float e = 0.0025 + 0.0012 * t;
    float h0 = height(pos.xz, far);
    float hx = height(pos.xz + vec2(e, 0.0), far);
    float hz = height(pos.xz + vec2(0.0, e), far);
    vec3 n = normalize(vec3(h0 - hx, e, h0 - hz));
    vec3 v = -rd;
    vec3 r = reflect(rd, n);
    float ndv = clamp(dot(n, v), 0.0, 1.0);
    vec3 env = studio(r);
    // Polished chrome: bright everywhere, a touch brighter at grazing angles.
    float fres = 0.62 + 0.38 * pow(1.0 - ndv, 4.0);
    vec3 tint = vec3(0.86, 0.9, 0.98);
    col = env * tint * fres;
    // Valleys between spikes catch less of the studio.
    float mound = (0.05 + 0.3 * spike) * exp(-dot(pos.xz, pos.xz) / pow(crownRadius(), 2.0));
    float rise = clamp((pos.y - mound) / max(0.05, 0.6 * spike), 0.0, 1.0);
    float inCrown = exp(-dot(pos.xz, pos.xz) / pow(crownRadius() * 1.4, 2.0)) * smoothstep(0.02, 0.2, spike);
    col *= mix(1.0, 0.45 + 0.75 * rise, inCrown);
    // Thin-film iridescence in the highlights.
    float lum = dot(env, vec3(0.3, 0.5, 0.2));
    vec3 film = hue(ndv * 1.3 + 0.25 * pos.y + uFx2.x);
    col += film * smoothstep(0.1, 1.2, lum) * (0.3 + 0.3 * uFx.y) * (0.5 + 0.7 * inCrown);
    col = mix(col, col * film * 1.7, (0.12 + 0.2 * inCrown) * (1.0 - ndv));
    // Snare: a sheen of light racing across the surface.
    if (uFx.z < 1.2) {
      float sx = dot(pos.xz, vec2(0.8, 0.6)) - (-4.0 + uFx.z * 11.0);
      float sheen = uFx2.z * exp(-uFx.z * 3.5) * exp(-sx * sx * 0.9);
      col += (col * 1.4 + film * 0.12) * sheen;
    }
    // Hat glints sprinkled on the bright parts of the surface.
    vec2 gp = pos.xz * 16.0;
    vec2 gi = floor(gp);
    float g = hash21(gi + floor(uTime * 9.0) * 0.37);
    vec2 gf = fract(gp) - 0.5;
    float star = max(0.0, 1.0 - length(gf) * 3.0);
    star = star * star + 0.5 * max(0.0, 1.0 - abs(gf.x) * 14.0) * max(0.0, 1.0 - abs(gf.y) * 2.2) + 0.5 * max(0.0, 1.0 - abs(gf.y) * 14.0) * max(0.0, 1.0 - abs(gf.x) * 2.2);
    col += vec3(0.9, 0.97, 1.0) * star * step(0.93, g) * uFx.w * smoothstep(0.25, 1.0, lum) * 1.6 * far;
    // Distance haze into the horizon.
    float fog = 1.0 - exp(-max(0.0, t - 6.0) * 0.045);
    col = mix(col, studio(normalize(vec3(rd.x, 0.02, rd.z))) * 0.7, fog);
  } else {
    // Above the horizon: the dark studio itself, softened.
    col = studio(rd);
  }

  // The kick lifts the whole room only a little.
  col *= 1.0 + 0.1 * uHits.x * play + 0.06 * uHits.y * play;
  // Gentle filmic curve, vignette, dither.
  col = col / (1.0 + 0.55 * col);
  col = pow(max(col, vec3(0.0)), vec3(0.95));
  vec2 vq = frag / uSize - 0.5;
  col *= 1.0 - 0.55 * dot(vq, vq);
  col += (hash21(frag + fract(uTime) * 17.0) - 0.5) / 255.0;

  // Keep every standard uniform live (unused ones must not be dropped).
  col += 1e-6 * (uHits.z + uHits.w + uLevels.y + uLevels.z + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.z + uMisc.w + aspect);
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
