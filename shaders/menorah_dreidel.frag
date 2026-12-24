#version 460 core
#include <flutter/runtime_effect.glsl>
#include "menorah_common.glsl"

// Festival of Lights, the dreidels' sheet.

void main() {
  vec2 frag = FlutterFragCoord().xy;
  fragColor = dreidelSheet(frag) + live();
}
