#version 460 core
#include <flutter/runtime_effect.glsl>

// Sleigh Ride. Mode 0 runs every frame and only draws the soft moving air
// (clouds, moon glow, haze, lantern light) with alpha. The other modes run
// once per size and are kept as images: 1 the sky with the moon and stars,
// 2 a range of snowy mountains, 3 a bank of fog, 4 a ribbon of stardust.
// Images 2, 3 and 4 repeat sideways.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo; // bands 0..3 (deep bass first)
uniform vec4 uBandsHi; // bands 4..7
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uMode;    // mode, seed, mountains: width of the range, left edge
uniform vec4 uMoon;    // x, y, radius (all in heights), flare
uniform vec4 uPtr;     // x, y (heights), presence, stir
uniform vec4 uSled;    // x, y (heights), warmth, sweep
uniform vec4 uAir;     // high scroll, low scroll, horizon y, town glow
uniform vec4 uBurst;   // x, y (heights), strength, veil

out vec4 fragColor;

float hash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

vec2 hash2(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  q += dot(q, q.yzx + 33.33);
  return fract((q.xx + q.yz) * q.zy);
}

float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm3(vec2 p) {
  float v = 0.5 * noise(p);
  p = vec2(1.6 * p.x + 1.2 * p.y, -1.2 * p.x + 1.6 * p.y) + 7.3;
  v += 0.25 * noise(p);
  p = vec2(1.6 * p.x + 1.2 * p.y, -1.2 * p.x + 1.6 * p.y) + 3.1;
  return (v + 0.125 * noise(p)) * 1.143;
}

float fbm5(vec2 p) {
  float v = 0.0, a = 0.5;
  for (int i = 0; i < 5; i++) {
    v += a * noise(p);
    p = vec2(1.6 * p.x + 1.2 * p.y, -1.2 * p.x + 1.6 * p.y) + 5.7;
    a *= 0.5;
  }
  return v * 1.032;
}

// Noise that repeats every [per] cells sideways.
float pnoise(vec2 p, float per) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  float x0 = mod(i.x, per), x1 = mod(i.x + 1.0, per);
  return mix(mix(hash(vec2(x0, i.y)), hash(vec2(x1, i.y)), f.x), mix(hash(vec2(x0, i.y + 1.0)), hash(vec2(x1, i.y + 1.0)), f.x), f.y);
}

float pfbm(vec2 p, float per) {
  float v = 0.0, a = 0.5;
  for (int i = 0; i < 5; i++) {
    v += a * pnoise(p, per);
    p = vec2(p.x + p.y, p.y) * 2.0 + vec2(0.0, 9.7);
    per *= 2.0;
    a *= 0.5;
  }
  return v * 1.032;
}

// ---- mode 1: sky, stars and moon ------------------------------------------

// Craters: depth in x, bright ejecta in y.
vec2 craters(vec2 p, float seed, float keep) {
  vec2 c = floor(p), f = p - c;
  vec2 o = vec2(0.0);
  for (int j = -1; j <= 1; j++) {
    for (int i = -1; i <= 1; i++) {
      vec2 g = vec2(float(i), float(j));
      vec2 h = hash2(c + g + seed);
      float w = hash(c + g + seed + 31.0);
      if (w > keep) continue;
      float r = 0.07 + 0.33 * h.x * h.x * h.y;
      vec2 v = g + 0.2 + 0.6 * h - f;
      float d = length(v) / r;
      if (d < 3.0) {
        // Old craters are worn nearly flat.
        float fresh = 0.25 + 0.75 * hash(c + g + seed + 77.0);
        float bowl = min(d * d, 1.0) - 1.0;
        o.x += (bowl * 0.55 + 0.34 * exp(-(d - 1.0) * (d - 1.0) * (d > 1.0 ? 9.0 : 60.0))) * r * fresh;
        o.y += exp(-d * 1.2) * fresh * fresh * fresh;
      }
    }
  }
  return o;
}

float moonHeight(vec2 n, float maria) {
  float keep = mix(0.62, 0.16, maria);
  float v = 0.0, f = 2.6;
  for (int i = 0; i < 4; i++) {
    float k = float(i);
    v += craters(n * f + k * 3.0, 1.0 + k * 4.0, k < 0.5 ? keep * 0.8 : keep).x / f;
    f *= 2.2;
  }
  return v + fbm5(n * 8.0) * 0.045 * (1.0 - 0.7 * maria);
}

vec3 moonDisk(vec2 q) {
  float r2 = dot(q, q);
  float z = sqrt(max(0.0, 1.0 - r2));
  // Spread the surface so features squeeze towards the edge.
  vec2 n = q * (1.0 + 0.28 * r2);
  float ang = 0.5;
  n = vec2(n.x * cos(ang) - n.y * sin(ang), n.x * sin(ang) + n.y * cos(ang));
  vec2 w = vec2(fbm3(n * 2.4 + 3.0), fbm3(n * 2.4 + 11.0)) - 0.5;
  float sea = fbm5(n * 1.25 + w * 1.1 + vec2(4.6, 1.3));
  float maria = smoothstep(0.52, 0.63, sea + 0.10 * (n.x * -0.5 - n.y * 0.55));
  float high = fbm5(n * 7.0 + 20.0);
  float e = 0.006;
  // Three samples in a loop, so the code is only compiled once.
  vec3 hs = vec3(0.0);
  for (int i = 0; i < 3; i++) {
    float v = moonHeight(n + vec2(i == 1 ? e : 0.0, i == 2 ? e : 0.0), maria);
    hs = vec3(i == 0 ? v : hs.x, i == 1 ? v : hs.y, i == 2 ? v : hs.z);
  }
  vec2 slope = (hs.yz - hs.x) / e;
  slope *= mix(1.0, 0.6, maria) * (0.55 + 0.75 * r2);
  float shade = 1.0 + clamp(dot(slope, vec2(-0.62, 0.55)) * 0.42, -0.40, 0.28);
  vec3 land = mix(vec3(0.88, 0.84, 0.75), vec3(1.05, 1.01, 0.91), high);
  vec3 dark = mix(vec3(0.50, 0.53, 0.60), vec3(0.66, 0.67, 0.69), high);
  vec3 col = mix(land, dark, maria * 0.86);
  // One young crater with long bright rays, and a smaller one.
  vec2 k = n - vec2(0.17, 0.60);
  float kd = length(k), ka = atan(k.y, k.x);
  float ray = pow(noise(vec2(ka * 5.0 + 9.0, 3.0)) * 0.65 + noise(vec2(ka * 15.0 + 9.0, kd * 3.0)) * 0.45, 3.0);
  col += vec3(0.30, 0.29, 0.27) * (ray * exp(-kd * 2.4) * 0.95 + exp(-kd * kd * 240.0));
  k = n - vec2(-0.48, -0.12);
  kd = length(k);
  ka = atan(k.y, k.x);
  col += vec3(0.22) * (pow(noise(vec2(ka * 6.0 + 30.0, kd * 4.0)), 2.0) * exp(-kd * 5.5) + exp(-kd * kd * 500.0));
  col += 0.06 * craters(n * 12.6 + 6.0, 9.0, 0.6).y;
  col *= shade;
  float limb = 0.62 + 0.38 * pow(z, 0.45);
  col *= limb * mix(1.0, 0.86 + 0.2 * dot(vec3(q, z), vec3(0.45, -0.45, 0.6)), 0.9);
  return col;
}

vec3 stars(vec2 p, float cell, float keep, float size) {
  vec2 g = p * cell;
  vec2 c = floor(g);
  vec2 h = hash2(c + cell);
  if (hash(c * 1.7 + cell) > keep) return vec3(0.0);
  float px = cell / uSize.y;
  float d = length(g - c - 0.15 - 0.7 * h);
  float r = max(size * (0.35 + 0.65 * h.x * h.y), px * 0.62);
  float b = 0.25 + 0.75 * h.y * h.y;
  float s = exp(-d * d / (r * r)) + 0.10 * exp(-d / (r * 3.4));
  return mix(vec3(0.72, 0.84, 1.0), vec3(1.0, 0.86, 0.68), smoothstep(0.62, 0.9, h.x)) * s * b;
}

vec3 sky(vec2 p) {
  float hz = uAir.z;
  float y = clamp(p.y / hz, 0.0, 1.3);
  vec3 top = vec3(0.012, 0.025, 0.080), mid = vec3(0.028, 0.075, 0.205), low = vec3(0.115, 0.235, 0.415);
  vec3 col = mix(top, mid, smoothstep(0.0, 0.62, y));
  col = mix(col, low, smoothstep(0.42, 1.08, y));
  // The milky way: a soft band leaning across the dark side of the sky.
  float a = p.x * 0.55 + p.y * 0.83 - 0.36;
  float band = exp(-a * a * 16.0);
  float dust = fbm5(p * 3.6 + 2.0);
  float lane = smoothstep(0.35, 0.75, fbm5(p * vec2(4.0, 5.0) + 14.0));
  float night = 1.0 - smoothstep(0.55, 1.0, y);
  vec2 md = p - uMoon.xy;
  float away = smoothstep(uMoon.z * 0.9, uMoon.z * 3.2, length(md));
  col += vec3(0.055, 0.075, 0.150) * band * (0.35 + dust) * (1.0 - 0.75 * lane) * night * (0.35 + 0.65 * away);
  float sf = night * (0.25 + 0.75 * away);
  col += stars(p, 26.0, 0.42, 0.045) * sf * 1.15;
  col += stars(p + 3.7, 47.0, 0.26 + 0.35 * band, 0.05) * sf * 0.62;
  col += stars(p + 9.1, 97.0, 0.10 + 0.42 * band, 0.06) * sf * 0.40;
  // The moon and its glow in the air.
  float d = length(md) / uMoon.z;
  float px = 1.0 / (uSize.y * uMoon.z);
  col += vec3(0.20, 0.31, 0.50) * exp(-max(0.0, d - 1.0) * 2.1) * 0.46 + vec3(0.42, 0.38, 0.30) * exp(-max(0.0, d - 1.0) * 9.0) * 0.40;
  if (d < 1.0 + px) col = mix(col, moonDisk(md / uMoon.z), smoothstep(1.0 + px, 1.0 - px, d));
  return col;
}

// ---- mode 2: mountains ----------------------------------------------------

// Pointed peaks standing in rows, worn into spurs and gullies by noise.
float land(vec2 p, float period) {
  vec2 w = vec2(pnoise(p * 3.0 + 5.0, period * 3.0), pnoise(p * 3.0 + 40.0, period * 3.0)) - 0.5;
  vec2 q = p + w * 0.22;
  float top = 0.0;
  float cell = floor(q.x * 9.0 / period);
  for (int i = -1; i <= 1; i++) {
    float k = mod(cell + float(i), 9.0);
    vec2 h = hash2(vec2(k * 3.7 + 1.0, uMode.y));
    float px = (k + 0.15 + 0.7 * h.x) * period / 9.0;
    float dx = abs(q.x - px);
    dx = min(dx, period - dx);
    float pz = 1.0 + 1.35 * h.y;
    float tall = 0.36 + 0.34 * hash(vec2(k, uMode.y + 4.0));
    float d = length(vec2(dx, (q.y - pz) * 0.85));
    float c = tall - d * (0.80 + 0.35 * h.x);
    c += 0.05 * exp(-d * 9.0);
    float m = max(0.0, 0.07 - abs(top - c)) / 0.07;
    top = max(top, c) + m * m * 0.0175;
  }
  float v = 0.0, a = 0.5, per = period * 2.0;
  vec2 g = p * 2.0;
  for (int i = 0; i < 6; i++) {
    float n = pnoise(g + uMode.y, per);
    float r = 1.0 - abs(n * 2.0 - 1.0);
    v += a * r * r;
    g = (i == 0 || i == 2 || i == 4) ? vec2(g.x + g.y, g.y) : vec2(g.x - g.y, g.y);
    g = g * 2.0 + vec2(0.0, 3.3);
    per *= 2.0;
    a *= 0.48;
  }
  float back = smoothstep(0.05, 0.9, p.y);
  return top * (0.80 + 0.50 * v) + (0.03 + 0.10 * back) * v + 0.02;
}

vec4 mountains(vec2 uv) {
  float period = uMode.z;
  float X = uMode.w + uv.x * uSize.x / uSize.y, Y = max(0.075, (1.0 - uv.y) * 1.04 + 0.02);
  const float tilt = 0.10;
  // March back until the ray meets the land, then halve the last step to
  // find the exact place. One loop, so the land is only compiled once here.
  float z = 0.0, h = 0.0, prev = 0.0, lo = 0.0, hi = 0.0, miss = 1.0;
  int close = 0;
  for (int i = 0; i < 60; i++) {
    float at = close == 0 ? z : (lo + hi) * 0.5;
    float y = Y - at * tilt;
    h = land(vec2(X, at), period);
    if (close == 0) {
      if (y < h) {
        close = 1;
        lo = prev;
        hi = z;
      } else {
        miss = min(miss, y - h);
        prev = z;
        z += clamp((y - h) * 0.8, 0.014, 0.15);
        if (z > 2.9) break;
      }
    } else {
      if (y < h) hi = at; else lo = at;
      close++;
      if (close > 7) break;
    }
  }
  // A ray that only just misses: a soft edge along the ridge.
  if (close == 0) {
    float a = clamp(1.0 - miss * uSize.y * 0.7, 0.0, 1.0);
    return vec4(vec3(0.22, 0.27, 0.36) * a, a);
  }
  z = hi;
  vec2 g = vec2(X, z);
  const float e = 0.0045;
  h = Y - z * tilt;
  vec3 L = normalize(vec3(0.72, 0.42, -0.30));
  // Slope (first two samples), then the shadow of what stands to the right.
  float shadow = 1.0, hx = h, hz = h;
  for (int i = 0; i < 13; i++) {
    float t = 0.022 * float(i - 1) * (1.0 + 0.12 * float(i - 1));
    vec2 o = i == 0 ? vec2(e, 0.0) : (i == 1 ? vec2(0.0, e) : L.xz * t);
    float v = land(g + o, period);
    if (i == 0) hx = v;
    else if (i == 1) hz = v;
    else shadow = min(shadow, 0.6 + (h + L.y * t - v) * 34.0);
  }
  vec3 n = normalize(vec3(h - hx, e, h - hz));
  float lit = max(0.0, dot(n, L));
  lit *= clamp(shadow, 0.0, 1.0);
  // Rock shows where it is too steep for snow.
  float rock = smoothstep(0.52, 0.34, n.y + 0.22 * (pfbm(vec2(X, z) * 24.0, period * 24.0) - 0.5));
  vec3 snow = vec3(0.66, 0.77, 0.94), stone = vec3(0.17, 0.20, 0.27);
  vec3 alb = mix(snow, stone, rock);
  vec3 col = alb * (lit * vec3(1.06, 1.08, 1.06) + vec3(0.10, 0.15, 0.27) * (0.55 + 0.6 * n.y));
  // Blue air between the ridges, thicker low down and far away.
  float haze = 1.0 - exp(-(0.16 + z * 0.30) * (0.25 + 1.5 * exp(-h * 6.0)));
  vec3 air = mix(vec3(0.10, 0.205, 0.385), vec3(0.17, 0.31, 0.50), exp(-h * 4.0));
  col = mix(col, air, clamp(haze, 0.0, 1.0));
  // Night takes the colour out of the snow.
  col = mix(vec3(dot(col, vec3(0.25, 0.55, 0.20))) * vec3(0.90, 1.02, 1.22), col, 0.42);
  return vec4(col, 1.0);
}

// ---- mode 0: the air ------------------------------------------------------

vec4 air(vec2 p) {
  float hz = uAir.z;
  vec2 md = p - uMoon.xy;
  float d = length(md) / uMoon.z;
  // The pointer pushes the clouds aside.
  vec2 pd = p - uPtr.xy;
  float near = exp(-dot(pd, pd) * 42.0) * uPtr.z;
  vec2 q = p - pd * near * 0.62;
  float open = 1.0 - 0.72 * near;

  float moonNear = exp(-max(0.0, d - 0.6) * 0.95);
  vec3 lit = mix(vec3(0.34, 0.47, 0.70), vec3(0.93, 0.93, 0.90), moonNear);
  vec3 shade = mix(vec3(0.055, 0.105, 0.225), vec3(0.17, 0.235, 0.375), moonNear);
  vec2 toMoon = normalize(uMoon.xy - p + 1e-4);

  // High, thin veils that cross the moon.
  vec2 hp = q * vec2(1.25, 4.2) + vec2(uAir.x, 0.0);
  float veil = fbm3(hp + vec2(0.0, 0.5 * noise(hp * 0.7 + 4.0)));
  float hi = smoothstep(0.42, 0.78, veil) * smoothstep(1.02, 0.55, p.y / hz) * open * (0.86 + uBurst.w);
  vec3 hiCol = mix(shade, lit, 0.35 + 0.5 * moonNear);

  // Lower, fuller banks with a silver edge.
  vec4 acc = vec4(0.0);
  float bandY = p.y / hz;
  float mask = smoothstep(0.22, 0.58, bandY) * smoothstep(1.35, 0.92, bandY);
  if (mask > 0.01) {
    vec2 lp = q * vec2(1.75, 3.5) + vec2(uAir.y, 0.0);
    float warp = noise(lp * 1.3 + vec2(0.0, uTime * 0.02));
    lp.y += 0.38 * warp;
    float n = fbm5(lp);
    float edge = 0.56 - 0.17 * smoothstep(0.45, 0.95, bandY);
    float den = smoothstep(edge, edge + 0.16, n) * mask * open;
    if (den > 0.004) {
      float ahead = fbm3(lp + toMoon * vec2(0.17, 0.34));
      float light = clamp(0.38 + (n - ahead) * 4.6, 0.0, 1.0);
      float rim = smoothstep(0.75, 0.1, den) * (0.35 + 0.65 * moonNear);
      vec3 c = mix(shade, lit, clamp(light * (0.40 + 0.46 * moonNear) + rim * 0.55, 0.0, 1.0));
      acc = vec4(c * den, den) * 0.88;
    }
  }
  hi *= 0.74;
  vec4 col = vec4(hiCol * hi, hi);
  col = acc + col * (1.0 - acc.a);

  float body = 0.25 + 0.75 * clamp(col.a * 1.6, 0.0, 1.0);
  // Moonlight in the air, flaring on a drop.
  col.rgb += vec3(0.34, 0.44, 0.62) * exp(-d * 1.05) * (0.13 * body + 0.40 * uMoon.w);
  col.rgb += vec3(1.0, 0.86, 0.60) * exp(-max(0.0, d - 0.9) * 3.0) * uMoon.w * 0.24;
  // The lantern and the gold trail light the clouds they pass.
  vec2 sd = (p - uSled.xy) * vec2(0.8, 1.0);
  float s2 = dot(sd, sd);
  col.rgb += vec3(1.0, 0.62, 0.26) * uSled.z * (exp(-s2 * 95.0) * 0.20 + exp(-s2 * 26.0) * 0.12) * body;
  // Fireworks.
  vec2 bd = p - uBurst.xy;
  col.rgb += vec3(1.0, 0.70, 0.32) * uBurst.z * exp(-dot(bd, bd) * 14.0) * 0.40 * body;
  // The town warms the air over it.
  float over = exp(-abs(p.y - hz - 0.03) * 8.0);
  col.rgb += vec3(0.95, 0.52, 0.24) * uAir.w * over * (0.10 + 0.08 * noise(vec2(p.x * 2.2 + uAir.y, 2.0)));
  col.rgb += vec3(0.6, 0.72, 0.95) * near * 0.035;
  return clamp(col, 0.0, 1.0);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float live = 1e-6 * (uTime + dot(uHits + uLevels + uBandsLo + uBandsHi + uMisc, vec4(1.0)));
  float dither = (hash(frag + 0.5) - 0.5) / 255.0;
  vec4 o;
  if (uMode.x < 0.5) {
    o = air(frag / uSize.y);
    o.rgb += dither * step(0.004, o.a);
  } else if (uMode.x < 1.5) {
    o = vec4(sky(frag / uSize.y) + dither * 1.6, 1.0);
  } else if (uMode.x < 2.5) {
    o = mountains(frag / uSize);
    o.rgb += dither * o.a;
  } else if (uMode.x < 3.5) {
    vec2 uv = frag / uSize;
    float n = pfbm(vec2(uv.x * 5.0, uv.y * 2.6 + 0.35 * pnoise(vec2(uv.x * 10.0, uv.y * 4.0), 10.0)), 5.0);
    float prof = smoothstep(0.0, 0.58, uv.y) * smoothstep(1.0, 0.42, uv.y) * 1.25;
    float a = smoothstep(0.30, 0.86, n * 1.15 + 0.16 * prof - 0.10) * prof;
    o = vec4(vec3(a), a);
  } else {
    vec2 uv = frag / uSize;
    float v = uv.y * 2.0 - 1.0;
    float n = pfbm(vec2(uv.x * 7.0, uv.y * 3.0), 7.0);
    float silk = pow(1.0 - abs(pnoise(vec2(uv.x * 6.0, uv.y * 5.0 + 1.6 * n), 6.0) * 2.0 - 1.0), 5.0);
    float prof = exp(-v * v * 5.5) * (1.0 - v * v);
    vec2 c = floor(frag / 4.0);
    vec2 h = hash2(c);
    vec2 gd = frag - c * 4.0 - 0.8 - 2.4 * hash2(c + 50.0);
    float gl = step(0.80, h.x) * (0.3 + 0.7 * h.y) * exp(-dot(gd, gd) * 0.9);
    float a = clamp(prof * (0.30 * n + 0.55 * silk) + gl * (prof * 0.9 + 0.05), 0.0, 1.0);
    o = vec4(vec3(a), a);
  }
  fragColor = o + live;
}
