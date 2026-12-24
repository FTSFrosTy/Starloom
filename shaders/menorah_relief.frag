#version 460 core
#include <flutter/runtime_effect.glsl>
#include "menorah_common.glsl"

// Festival of Lights, once per size: how the candles light the stone, with its shadows.

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 p = vec2(frag.x - uMap.x, uMap.y - frag.y) / uMap.z;
  fragColor = bakeRelief(p, frag) + live();
}
