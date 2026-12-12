#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo;
uniform vec4 uBandsHi;
uniform vec4 uMisc;    // play, flow, aspect, 0

out vec4 fragColor;

// Placeholder: a slow gradient that brightens on the kick.
void main() {
  vec2 p = FlutterFragCoord().xy / uSize;
  vec3 a = vec3(0.05, 0.04, 0.09);
  vec3 b = vec3(0.22, 0.12, 0.35);
  float k = uHits.x * 0.3 + uHits.w * 0.2 + 0.05 * sin(uTime + p.x * 3.0);
  vec3 c = mix(b, a, p.y) * (1.0 + k);
  // Keep every standard uniform live (unused ones must not be dropped).
  c += 1e-6 * (uHits.y + uHits.z + uLevels.x + uLevels.y + uLevels.z + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.x + uMisc.y + uMisc.z + uMisc.w);
  fragColor = vec4(c, 1.0);
}
