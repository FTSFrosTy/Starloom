#version 460 core
#include <flutter/runtime_effect.glsl>
#include "sleigh_common.glsl"

// Sleigh Ride, once per size: the sky with the moon and stars.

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

void main() {
  vec2 frag = FlutterFragCoord().xy;
  fragColor = vec4(sky(frag / uSize.y) + dither(frag) * 1.6, 1.0) + live();
}
