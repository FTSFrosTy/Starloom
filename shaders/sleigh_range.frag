#version 460 core
#include <flutter/runtime_effect.glsl>
#include "sleigh_common.glsl"

// Sleigh Ride, once per size: a range of snowy mountains, repeating sideways.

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

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec4 o = mountains(frag / uSize);
  o.rgb += dither(frag) * o.a;
  fragColor = o + live();
}
