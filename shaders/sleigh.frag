#version 460 core
#include <flutter/runtime_effect.glsl>
#include "sleigh_common.glsl"

// Sleigh Ride, every frame: only the soft moving air (clouds, moon glow, haze,
// lantern light), with alpha. What never changes is drawn once per size and
// kept as images by the other shaders: sleigh_sky, sleigh_range, sleigh_mist.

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
  vec4 o = air(frag / uSize.y);
  o.rgb += dither(frag) * step(0.004, o.a);
  fragColor = o + live();
}
