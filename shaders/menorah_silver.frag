#version 460 core
#include <flutter/runtime_effect.glsl>
#include "menorah_common.glsl"

// Festival of Lights, once per size: the hanukkiah, ray marched.

void main() {
  vec2 frag = FlutterFragCoord().xy;
  fragColor = bakeSilver(frag) + live();
}
