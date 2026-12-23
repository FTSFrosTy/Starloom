#version 460 core
#include <flutter/runtime_effect.glsl>

// Frosted Window: a snowy street seen through one frozen pane.
//
// Everything costly is prepared as pictures (lib/scenes/frostpane/): the
// street with its lights (sharp and blurred), the frost's relief (grown
// once per size), the wipes and the water drops. This pass only bends and
// lights them: ten or so texture reads and no loops.
//
// With uFrost.w = 1 it does the one-time job instead: turning the painted
// fern heights (uFern) into the relief map that uRelief reads later.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo; // bands 0..3 (deep bass first)
uniform vec4 uBandsHi; // bands 4..7
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uFrost;   // how far the ferns have grown 0..1, glints, tremble, bake
uniform vec4 uLight;   // the hand's light: x, y (0..1), strength; brightness outside
uniform vec4 uTexel;   // one pixel of the fern map (xy) and of the wipe map (zw)
uniform vec4 uTree;    // the tree's place xy, the scene's short side / size xy

uniform sampler2D uOut;    // the street
uniform sampler2D uHaze;   // the street, blurred
uniform sampler2D uFern;   // r height, g when it freezes
uniform sampler2D uRelief; // rg slope, b height
uniform sampler2D uWipe;   // r wiped, g wet, b breath
uniform sampler2D uWater;  // drops: rg lean, b depth (premultiplied)

out vec4 fragColor;

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float vnoise(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
             mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// Height of the frost at a pixel, with ice grain between the needles.
float relief(vec2 px) {
  vec2 uv = px * uTexel.xy;
  float h = texture(uFern, uv).r;
  float grain = vnoise(px * 0.55) * 0.55 + vnoise(px * 0.23 + 7.0) * 0.45;
  return h + (0.10 + 0.10 * (1.0 - h)) * grain;
}

vec4 bake(vec2 px) {
  float l = relief(px - vec2(1.0, 0.0)), r = relief(px + vec2(1.0, 0.0));
  float u = relief(px - vec2(0.0, 1.0)), d = relief(px + vec2(0.0, 1.0));
  // A wider slope too: the plumes themselves are rounded.
  float l3 = relief(px - vec2(3.0, 0.0)), r3 = relief(px + vec2(3.0, 0.0));
  float u3 = relief(px - vec2(0.0, 3.0)), d3 = relief(px + vec2(0.0, 3.0));
  vec2 g = vec2(l - r, u - d) * 0.9 + vec2(l3 - r3, u3 - d3) * 0.45;
  g = g / sqrt(1.0 + dot(g, g));
  float h = relief(px);
  // Hollows between needles stay darker.
  float around = 0.25 * (l3 + r3 + u3 + d3);
  return vec4(0.5 + 0.5 * g, clamp(h * 0.82 + (h - around) * 0.5, 0.0, 1.0), 1.0);
}

vec4 pane(vec2 frag) {
  vec2 uv = frag / uSize;
  float live = 1e-6 * (uTime + dot(uHits + uLevels + uBandsLo + uBandsHi + uMisc, vec4(1.0)));
  vec2 tall = uTree.zw; // turns lengths in short sides into uv

  // An 808 makes the pane shiver: the view trembles, the frost stays put.
  float tr = uFrost.z;
  vec2 shiver = tall * tr * 0.0032 * vec2(sin(uv.y * 23.0 + uTime * 41.0), sin(uv.x * 19.0 - uTime * 37.0));

  // The wipe: how clear, how wet, and which way its edge faces.
  vec4 w0 = texture(uWipe, uv);
  float wx = texture(uWipe, uv + vec2(uTexel.z * 1.5, 0.0)).r - texture(uWipe, uv - vec2(uTexel.z * 1.5, 0.0)).r;
  float wy = texture(uWipe, uv + vec2(0.0, uTexel.w * 1.5)).r - texture(uWipe, uv - vec2(0.0, uTexel.w * 1.5)).r;
  float w = w0.r;
  vec2 edge = 0.5 * vec2(wx, wy);

  vec4 fern = texture(uFern, uv);
  vec4 rel = texture(uRelief, uv);
  vec2 n = rel.rg * 2.0 - 1.0;
  float h = rel.b;

  // Ferns stand where they have had time to grow. A wiped place is clear;
  // as it cools a fringe of fresh ferns creeps in from its rim.
  float fringe = smoothstep(0.03, 0.2, w);
  float grown = mix(uFrost.x, max(uFrost.x, 1.02), fringe) * (1.0 - smoothstep(0.22, 0.6, w));
  float ice = smoothstep(0.0, 0.07, grown - fern.g + 0.05 * (h - 0.5));
  // The needles' roots hold on a moment longer than the flesh between.
  ice *= smoothstep(-0.25, 0.25, h + 0.35 - w * 1.4);
  float mist = 1.0 - smoothstep(0.06, 0.5, w + 0.12 * (h - 0.4));
  float fogN = 0.5 + 0.5 * sin(uv.x * 5.0 + 1.7 * sin(uv.y * 4.0 + 1.0)) * sin(uv.y * 6.0 - uv.x * 2.0);
  // Fog thins in the middle of the pane, so the lights always come through.
  vec2 mid = (uv - vec2(0.5, 0.62)) / vec2(0.62, 0.5);
  float open = exp(-dot(mid, mid) * 1.4);
  float fog = mist * (0.95 - 0.3 * open - 0.12 * fogN);
  fog = max(fog, w0.b * 0.9);

  // Only as solid as it is thick, so no feather ends in a hard shadow.
  float body = ice * smoothstep(0.08, 0.42, h);

  // Through clean glass: sharp, a hair smeared where it is still wet.
  vec2 wet = edge * w0.g;
  vec2 bend = shiver + tall * wet * 0.07;
  vec3 clear = texture(uOut, uv + bend).rgb;
  // Through ice: every facet throws the lights somewhere else.
  float thick = max(smoothstep(0.0, 0.42, fog), body);
  vec3 soft = texture(uHaze, uv + shiver + tall * n * (0.003 + 0.075 * body)).rgb;
  vec3 col = mix(clear, soft, thick);

  // Brighten the lamps: the pictures hold them squeezed.
  float lum = dot(col, vec3(0.3, 0.55, 0.15));
  col *= uLight.w * (1.0 + 0.35 * lum * lum);
  float glow = dot(soft, vec3(0.3, 0.55, 0.15));

  // Milky breath of fog, lit by what is behind it.
  vec3 milk = vec3(0.10, 0.145, 0.235) + soft * 0.62;
  // Not smooth: a skin of tiny crystals, with ferns only half formed in it.
  float skin = max(0.0, dot(n, vec2(-0.55, -0.83)));
  milk = milk * (0.84 + 0.62 * h) + vec3(0.16, 0.20, 0.27) * skin * skin + vec3(0.09, 0.12, 0.16) * w0.b;
  col = mix(col, milk, fog * (0.62 + 0.1 * h));

  // The ferns: cold skylight from the top left, warm glow from the tree.
  vec2 toTree = (uTree.xy - uv) / tall;
  vec2 warmDir = toTree / (length(toTree) + 0.05);
  float warm = exp(-dot(toTree, toTree) * 1.6);
  float cold = skin;
  float back = max(0.0, dot(n, warmDir));
  // Ice scatters: it passes the light's strength more than its colour.
  vec3 pass = mix(vec3(glow), soft, 0.62);
  vec3 crystal = pass * (0.45 + 0.85 * h) + vec3(0.20, 0.26, 0.375) * (0.42 + 1.75 * h * h);
  crystal += vec3(0.62, 0.76, 0.98) * cold * cold * (0.25 + 0.9 * h);
  crystal += vec3(1.0, 0.66, 0.36) * back * back * warm * (0.35 + 0.65 * glow) * 0.9;
  // A candle in the hand: the ice near it lights up.
  vec2 toHand = (uLight.xy - uv) / tall;
  float near = uLight.z * exp(-dot(toHand, toHand) * 22.0);
  float hand = max(0.0, dot(n, toHand / (length(toHand) + 0.03)));
  crystal += vec3(1.0, 0.74, 0.46) * near * (0.10 * h + 0.9 * hand * hand);
  col = mix(col, crystal, body * clamp(0.55 + 0.7 * h, 0.0, 1.0));

  // Glints: single facets that catch a light just right, more on a hat.
  vec2 cell = floor(frag / 2.0);
  float g = hash(cell + 0.5);
  float tw = sin(uTime * (1.2 + 2.0 * fract(g * 57.0)) + g * 400.0);
  float spark = step(0.988 - 0.008 * uFrost.y, g) * smoothstep(0.55 - 0.5 * uFrost.y, 1.0, tw) * smoothstep(0.35, 0.8, h) * ice;
  col += vec3(0.85, 0.93, 1.0) * spark * (0.35 + 0.9 * uFrost.y) * (0.5 + glow);

  // The rim of a fresh wipe: a bead of meltwater, bright on one side.
  float rim = clamp(length(edge) * 2.6, 0.0, 1.0) * smoothstep(0.15, 0.5, w0.g) * smoothstep(0.1, 0.4, w) * (1.0 - smoothstep(0.75, 0.98, w));
  col += rim * (soft * 0.5 + vec3(0.12, 0.17, 0.25)) * (0.5 + 0.5 * dot(normalize(edge + 1e-5), vec2(0.5, 0.85)));

  // Drops: tiny lenses that hold the street upside down.
  vec4 water = texture(uWater, uv);
  vec3 q = water.rgb / max(water.a, 0.02);
  vec2 lean = q.rg * 2.0 - 1.0;
  vec2 at = clamp(uv - lean * tall * 0.30 + vec2(0.0, 0.02), 0.0, 1.0);
  vec3 inside = mix(texture(uHaze, at).rgb, texture(uOut, at).rgb, 0.45);
  float rimD = 1.0 - q.b;
  inside = inside * (1.25 - 0.95 * rimD * rimD) * uLight.w + vec3(0.02, 0.035, 0.06);
  // Light pools at the bottom, a small hot spot sits near the top.
  inside += soft * 0.55 * smoothstep(0.1, 0.8, lean.y) * q.b;
  vec2 hs = lean - vec2(-0.34, -0.46);
  inside += vec3(0.80, 0.90, 1.0) * exp(-dot(hs, hs) * 34.0) * 0.85;
  col = mix(col, inside, smoothstep(0.15, 0.85, water.a));

  // The room's shade gathers at the frame.
  vec2 v = abs(uv - 0.5) * 2.0;
  float vig = 1.0 - 0.34 * smoothstep(0.55, 1.05, max(v.x, v.y)) - 0.10 * dot(v, v) * 0.5;
  col *= vig;
  col = col / (1.0 + 0.22 * max(col.r, max(col.g, col.b)));
  col += (hash(frag + fract(uTime)) - 0.5) / 255.0;
  return vec4(clamp(col, 0.0, 1.0) + live, 1.0);
}

// One way out of main only: Windows' shader compiler trips over more.
void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec4 made;
  if (uFrost.w > 0.5) {
    made = bake(frag);
  } else {
    made = pane(frag);
  }
  fragColor = made;
}
