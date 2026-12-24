#version 460 core
#include <flutter/runtime_effect.glsl>
#include "menorah_common.glsl"

// Festival of Lights, once: the gelt, turning.

void main() {
  vec2 frag = FlutterFragCoord().xy;
  fragColor = coins(frag) + live();
}
