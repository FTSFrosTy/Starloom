#version 460 core
#include <flutter/runtime_effect.glsl>
#include "menorah_common.glsl"

// Festival of Lights, once per size: the hanukkiah's outline.

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 p = vec2(frag.x - uMap.x, uMap.y - frag.y) / uMap.z;
  fragColor = cutout(p) + live();
}
