#version 460 core
#include <flutter/runtime_effect.glsl>

// Frosted Window: a snowy street seen through one frozen pane.
//
// Everything costly is prepared as pictures (lib/scenes/frostpane/): the
// street with its lights (in focus, out of focus, and a blur), the frost's
// relief (grown once per size), the wipes and the water. This pass only
// bends and lights them: about ten texture reads and no loops.
//
// With uFrost.w = 1 it does the one-time job instead: turning the painted
// fern heights (handed in as uMid) into the relief map uRelief reads later.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo; // bands 0..3 (deep bass first)
uniform vec4 uBandsHi; // bands 4..7
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uFrost;   // how far the ferns have grown 0..1, glints, tremble, bake
uniform vec4 uLight;   // the hand's light: x, y (0..1), strength; brightness outside
uniform vec4 uTexel;   // x how misted a hand has made the pane (baking: xy one fern pixel); zw one pixel of the wipe map
uniform vec4 uTree;    // the tree's place xy, the scene's short side / size xy
uniform vec4 uPuffA;   // breath on the glass: x, y (0..1), radius in short sides, strength
uniform vec4 uPuffB;

uniform sampler2D uOut;    // the street
uniform sampler2D uMid;    // the street out of focus; when baking, the painted ferns
uniform sampler2D uHaze;   // the street's light, blurred away
uniform sampler2D uRelief; // rg slope, b height, a when it freezes (premultiplied)
uniform sampler2D uWipe;   // r wiped, g wet, b ice shavings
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
  float h = texture(uMid, px * uTexel.xy).r;
  float grain = vnoise(px * 0.55) * 0.55 + vnoise(px * 0.23 + 7.0) * 0.45;
  return h + (0.07 + 0.08 * (1.0 - h)) * grain;
}

vec4 bake(vec2 px) {
  float l = relief(px - vec2(1.0, 0.0)), r = relief(px + vec2(1.0, 0.0));
  float u = relief(px - vec2(0.0, 1.0)), d = relief(px + vec2(0.0, 1.0));
  // A wider slope too: the plumes themselves are rounded.
  float l3 = relief(px - vec2(4.0, 0.0)), r3 = relief(px + vec2(4.0, 0.0));
  float u3 = relief(px - vec2(0.0, 4.0)), d3 = relief(px + vec2(0.0, 4.0));
  vec2 g = vec2(l - r, u - d) * 1.0 + vec2(l3 - r3, u3 - d3) * 0.7;
  g = g / sqrt(1.0 + dot(g, g));
  float h = relief(px);
  // Hollows between needles stay darker.
  float around = 0.25 * (l3 + r3 + u3 + d3);
  float born = 0.5 + 0.5 * texture(uMid, px * uTexel.xy).g;
  return vec4(vec3(0.5 + 0.5 * g, clamp(h * 0.82 + (h - around) * 0.6, 0.0, 1.0)) * born, born);
}

// How much of a breath still lies here.
float puff(vec4 b, vec2 uv, float ragged) {
  float d = length((uv - b.xy) / uTree.zw) / max(b.z, 0.001);
  return b.w * (1.0 - smoothstep(0.62, 1.06, d + ragged));
}

vec4 pane(vec2 frag) {
  vec2 uv = frag / uSize;
  float live = 1e-6 * (uTime + dot(uHits + uLevels + uBandsLo + uBandsHi + uMisc, vec4(1.0)));
  vec2 tall = uTree.zw; // turns lengths in short sides into uv

  // An 808 makes the pane shiver: the view trembles, the frost stays put.
  vec2 shiver = tall * uFrost.z * 0.0032 * vec2(sin(uv.y * 23.0 + uTime * 41.0), sin(uv.x * 19.0 - uTime * 37.0));

  // The wipe: how clear, how wet, the shavings, and which way they slope.
  vec3 w0 = texture(uWipe, uv).rgb;
  vec2 px = uTexel.zw * 1.2;
  vec3 wx = texture(uWipe, uv + vec2(px.x, 0.0)).rgb - texture(uWipe, uv - vec2(px.x, 0.0)).rgb;
  vec3 wy = texture(uWipe, uv + vec2(0.0, px.y)).rgb - texture(uWipe, uv - vec2(0.0, px.y)).rgb;
  vec2 edge = 0.5 * vec2(wx.r, wy.r);
  vec2 heap = vec2(wx.b, wy.b);

  vec4 rel = texture(uRelief, uv);
  rel.rgb /= max(rel.a, 0.5);
  vec2 n = rel.rg * 2.0 - 1.0;
  float h = rel.b;
  float born = rel.a * 2.0 - 1.0;

  // Clean glass, its edge as ragged as the crystals it cuts through.
  float w = w0.r;
  float clean = smoothstep(0.30, 0.40, w + (h - 0.35) * 0.10);
  float slow = 0.5 + 0.5 * sin(uv.x / tall.x * 5.0 + 1.7 * sin(uv.y / tall.y * 4.0 + 1.0)) * sin(uv.y / tall.y * 6.0 - uv.x / tall.x * 2.0);
  float breath = max(puff(uPuffA, uv, 0.10 * slow - 0.10 * h), puff(uPuffB, uv, 0.10 * slow - 0.10 * h));

  // Ferns stand where they have had time to grow. As a wiped place cools,
  // fresh ones creep in from its rim, then thin out to mist again.
  float fresh = 1.12 * (1.0 - smoothstep(0.12, 0.44, w));
  float grown = mix(uFrost.x, max(uFrost.x, fresh), smoothstep(0.02, 0.16, w)) - breath * 1.2;
  float age = grown - born + 0.05 * (h - 0.5);
  float ice = smoothstep(0.0, 0.06, age) * (1.0 - clean);
  // Young tips are thin and clear, old ice by the frame is thick and white.
  float old = smoothstep(0.02, 0.36, age);
  float body = ice * smoothstep(0.10, 0.46, h) * (0.62 + 0.38 * old);
  float tip = ice * (1.0 - smoothstep(0.0, 0.11, age)) * smoothstep(0.25, 0.6, h);

  // Mist: a veil in the middle of the pane, thick towards the frame.
  vec2 mid = (uv - vec2(0.5, 0.56)) / vec2(0.56, 0.60);
  float ring = dot(mid * mid, mid * mid) * 0.75 + dot(mid, mid) * 0.35;
  float mist = 0.24 + 0.10 * slow + 0.52 * smoothstep(0.12, 0.85, ring + 0.22 * (slow - 0.5));
  // A hand near the glass mists it, so what it draws can be read.
  mist = max(mist, uTexel.x * (0.66 + 0.10 * slow));
  // Around old ferns the glass is colder still.
  mist = max(mist, 0.8 * old * ice);
  mist = max(mist, breath * 0.97);
  mist *= 1.0 - clean;

  // Clean glass: sharp, and where water still lies on it, bent.
  vec2 bend = shiver + tall * edge * (0.02 + 0.07 * w0.g);
  vec3 sharp = texture(uOut, uv + bend).rgb;
  vec3 blur = texture(uMid, uv + shiver + tall * n * 0.0012).rgb;
  // Every facet of the ice throws the lights somewhere else.
  vec3 soft = texture(uHaze, uv + shiver + tall * n * 0.03).rgb;
  vec3 col = mix(sharp, blur, smoothstep(0.0, 0.26, mist));
  col = mix(col, soft, smoothstep(0.30, 1.0, mist) * 0.92);

  // Brighten the lamps: the pictures hold them squeezed.
  float lum = dot(col, vec3(0.3, 0.55, 0.15));
  col *= uLight.w * (1.0 + 0.42 * lum * lum);
  float glow = dot(soft, vec3(0.3, 0.55, 0.15));

  // Milky breath of fog, lit by what is behind it, with a skin of tiny
  // crystals.
  float skin = max(0.0, dot(n, vec2(-0.55, -0.83)));
  vec3 milk = (vec3(0.085, 0.135, 0.245) + soft * 0.74) * (0.86 + 0.5 * h) + vec3(0.13, 0.17, 0.24) * skin * skin;
  milk += vec3(0.07, 0.085, 0.10) * breath;
  col = mix(col, milk, mist * mist * 0.78);

  // The ferns: cold skylight from the top left, warm light from the tree,
  // and the street's colours caught in the crystals.
  vec2 toTree = (uTree.xy - uv) / tall;
  float far = length(toTree);
  float back = max(0.0, dot(n, toTree / (far + 0.05)));
  float warm = exp(-far * far * 1.3);
  if (ice > 0.003) {
    vec3 caught = texture(uMid, uv + shiver + tall * n * 0.13).rgb;
    vec3 pass = mix(soft, caught, 0.62);
    float white = h * h * (0.45 + 0.75 * old);
    vec3 crystal = pass * (0.42 + 0.95 * h) + vec3(0.245, 0.295, 0.395) * (0.20 + 1.7 * white + 1.15 * h * old * old);
    crystal += vec3(0.68, 0.80, 1.0) * skin * skin * (0.18 + 0.95 * h) * (0.55 + 0.45 * old);
    crystal += vec3(1.0, 0.64, 0.33) * back * back * (0.08 + warm) * (0.30 + 0.8 * glow) * 1.05;
    crystal += caught * caught * back * 0.9;
    // A candle in the hand: the ice near it lights up.
    vec2 toHand = (uLight.xy - uv) / tall;
    float near = uLight.z * exp(-dot(toHand, toHand) * 22.0);
    float hand = max(0.0, dot(n, toHand / (length(toHand) + 0.03)));
    crystal += vec3(1.0, 0.74, 0.46) * near * (0.10 * h + 0.9 * hand * hand);
    col = mix(col, crystal, body * clamp(0.36 + 0.75 * h + 0.22 * old, 0.0, 1.0));
    // The growing tips shine.
    col += (vec3(0.30, 0.42, 0.60) + soft * 0.5) * tip * 0.55;
    // Glints: single facets that catch a light just right, more on a hat.
    float g = hash(floor(frag * 0.5) + 0.5);
    float tw = sin(uTime * (1.2 + 2.0 * fract(g * 57.0)) + g * 400.0);
    float spark = step(0.985 - 0.010 * uFrost.y, g) * smoothstep(0.45 - 0.5 * uFrost.y, 1.0, tw) * smoothstep(0.35, 0.8, h) * ice;
    col += (vec3(0.62, 0.72, 0.85) + caught) * spark * (0.45 + 0.9 * uFrost.y);
  }

  // Wet glass has a sheen: the room's window light, faint, in the wipe, and
  // a bright line of water along its lower rim.
  float slab = smoothstep(0.35, 0.5, fract((uv.x / tall.x + uv.y / tall.y * 0.55) * 0.9)) * (1.0 - smoothstep(0.5, 0.95, fract((uv.x / tall.x + uv.y / tall.y * 0.55) * 0.9)));
  col += vec3(0.035, 0.050, 0.075) * clean * w0.g * (0.35 + slab);
  float rim = clamp(length(edge) * 3.2, 0.0, 1.0) * w0.g * clean * smoothstep(0.55, 0.8, w);
  col += rim * (soft * 0.75 + vec3(0.10, 0.15, 0.22)) * (0.45 + 0.55 * dot(normalize(edge + 1e-5), vec2(-0.5, -0.85)));

  // Ice shavings pushed up along the stroke: a grainy little snow bank.
  if (w0.b > 0.02) {
    vec2 gp = frag * (1500.0 / max(uSize.x, uSize.y));
    float a = vnoise(gp * 0.42), b = vnoise(gp * 0.42 + vec2(0.9, 1.2)), c = hash(floor(gp * 0.8));
    float pile = w0.b * (0.50 + 0.70 * a + 0.22 * c);
    float on = smoothstep(0.14, 0.42, pile);
    vec2 sl = heap * 1.3 + (b - a) * vec2(0.40, 0.55);
    float lit = clamp(0.62 + dot(sl, vec2(0.42, 0.80)), 0.0, 1.2);
    vec3 slush = mix(vec3(0.27, 0.35, 0.53), vec3(0.80, 0.88, 1.0), lit) * (0.80 + 0.2 * c) + soft * 0.30;
    slush += vec3(1.0, 0.66, 0.36) * warm * clamp(dot(sl, -toTree) * 0.5, 0.0, 0.3);
    // It throws a small shadow on the glass below.
    col *= 1.0 - 0.22 * smoothstep(0.04, 0.2, pile) * (1.0 - on);
    col = mix(col, slush, on * 0.90);
    col += vec3(0.8, 0.9, 1.0) * on * step(0.93, c) * (0.18 + 0.5 * uFrost.y);
  }

  // Drops: tiny lenses that hold the street upside down.
  vec4 water = texture(uWater, uv);
  if (water.a > 0.02) {
    vec3 q = water.rgb / water.a;
    vec2 lean = q.rg * 2.0 - 1.0;
    vec3 inside = texture(uMid, clamp(uv - lean * tall * 0.26 + vec2(0.0, 0.03), 0.0, 1.0)).rgb;
    float shell = 1.0 - q.b;
    inside = inside * 1.35 * uLight.w + soft * 0.25;
    // Darker where the glass above shades it, light pooled at the bottom.
    inside *= 1.0 - 0.55 * shell * smoothstep(0.35, -0.6, lean.y);
    inside += (soft * 0.8 + vec3(0.10, 0.14, 0.20)) * smoothstep(0.15, 0.85, lean.y) * (0.4 + 0.6 * shell);
    vec2 hs = lean - vec2(-0.30, -0.44);
    inside += vec3(0.80, 0.90, 1.0) * exp(-dot(hs, hs) * 30.0) * 0.8;
    col = mix(col, inside, smoothstep(0.10, 0.90, water.a) * 0.94);
  }

  // The room's shade gathers at the frame.
  vec2 v = abs(uv - 0.5) * 2.0;
  col *= 1.0 - 0.22 * smoothstep(0.62, 1.05, max(v.x, v.y)) - 0.04 * dot(v, v);
  col = col / (1.0 + 0.20 * max(col.r, max(col.g, col.b)));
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
