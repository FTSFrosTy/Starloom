#version 460 core
#include <flutter/runtime_effect.glsl>
#include "sleigh_common.glsl"

// Sleigh Ride, once: a bank of fog (uMode.x 0) or a ribbon of stardust (1).
// Both repeat sideways.

float fog(vec2 frag) {
  vec2 uv = frag / uSize;
  float n = pfbm(vec2(uv.x * 5.0, uv.y * 2.6 + 0.35 * pnoise(vec2(uv.x * 10.0, uv.y * 4.0), 10.0)), 5.0);
  float prof = smoothstep(0.0, 0.58, uv.y) * smoothstep(1.0, 0.42, uv.y) * 1.25;
  float a = smoothstep(0.30, 0.86, n * 1.15 + 0.16 * prof - 0.10) * prof;
  return a;
}

float stardust(vec2 frag) {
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
  return a;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float a = uMode.x < 0.5 ? fog(frag) : stardust(frag);
  fragColor = vec4(a) + live();
}
