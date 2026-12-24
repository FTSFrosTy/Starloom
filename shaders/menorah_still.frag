#version 460 core
#include <flutter/runtime_effect.glsl>
#include "menorah_common.glsl"

// Festival of Lights, once per size: the jug and the plate.

void main() {
  vec2 frag = FlutterFragCoord().xy;
  fragColor = stillLife(frag) + live();
}
