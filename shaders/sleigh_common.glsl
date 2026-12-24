// Shared by the shaders of Sleigh Ride: uniforms, noise. One shader for each
// kind of picture, because Windows compiles a shader when it is first drawn
// and the app waits for it (Microsoft's HLSL compiler is slow, and gets slower
// faster than a shader grows).

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo; // bands 0..3 (deep bass first)
uniform vec4 uBandsHi; // bands 4..7
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uMode;    // fog or stardust, seed, mountains: width of the range, left edge
uniform vec4 uMoon;    // x, y, radius (all in heights), flare
uniform vec4 uPtr;     // x, y (heights), presence, stir
uniform vec4 uSled;    // x, y (heights), warmth, sweep
uniform vec4 uAir;     // high scroll, low scroll, horizon y, town glow
uniform vec4 uBurst;   // x, y (heights), strength, veil

out vec4 fragColor;

float hash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

vec2 hash2(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  q += dot(q, q.yzx + 33.33);
  return fract((q.xx + q.yz) * q.zy);
}

float noise(vec2 p) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm3(vec2 p) {
  float v = 0.5 * noise(p);
  p = vec2(1.6 * p.x + 1.2 * p.y, -1.2 * p.x + 1.6 * p.y) + 7.3;
  v += 0.25 * noise(p);
  p = vec2(1.6 * p.x + 1.2 * p.y, -1.2 * p.x + 1.6 * p.y) + 3.1;
  return (v + 0.125 * noise(p)) * 1.143;
}

float fbm5(vec2 p) {
  float v = 0.0, a = 0.5;
  for (int i = 0; i < 5; i++) {
    v += a * noise(p);
    p = vec2(1.6 * p.x + 1.2 * p.y, -1.2 * p.x + 1.6 * p.y) + 5.7;
    a *= 0.5;
  }
  return v * 1.032;
}

// Noise that repeats every [per] cells sideways.
float pnoise(vec2 p, float per) {
  vec2 i = floor(p), f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  float x0 = mod(i.x, per), x1 = mod(i.x + 1.0, per);
  return mix(mix(hash(vec2(x0, i.y)), hash(vec2(x1, i.y)), f.x), mix(hash(vec2(x0, i.y + 1.0)), hash(vec2(x1, i.y + 1.0)), f.x), f.y);
}

float pfbm(vec2 p, float per) {
  float v = 0.0, a = 0.5;
  for (int i = 0; i < 5; i++) {
    v += a * pnoise(p, per);
    p = vec2(p.x + p.y, p.y) * 2.0 + vec2(0.0, 9.7);
    per *= 2.0;
    a *= 0.5;
  }
  return v * 1.032;
}

// Every uniform has to stay in use in every shader: unused ones are left out,
// and then the numbers of those after them are wrong.
float live() {
  vec4 own = uMode + uMoon + uPtr + uSled + uAir + uBurst;
  return 1e-6 * (uTime + dot(uHits + uLevels + uBandsLo + uBandsHi + uMisc, vec4(1.0)) + clamp(uSize.x + dot(own, vec4(1.0)), 0.0, 1.0));
}

float dither(vec2 frag) { return (hash(frag + 0.5) - 0.5) / 255.0; }
