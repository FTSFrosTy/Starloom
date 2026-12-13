#version 460 core
#include <flutter/runtime_effect.glsl>

// Velvet Smoke: a dark room full of slow violet smoke, lit from below by a
// clay ember bowl (the bowl itself is painted crisp in HazeScene.paintFront).
//
// Space: p is in "height units": x = 0 at the centre, y = 0 at the bottom,
// 1 at the top. The smoke is three domain-warped fbm layers with parallax
// (far, main, near). Each layer scatters the embers' light by how much
// smoke lies between it and the bowl (a few taps marched toward the light:
// soft self-shadowing), plus a dim violet room light from above. The thin
// incense ribbons, the dust and the bowl are drawn crisp on top in Dart.
//
// Cost per pixel: ~38 value-noise lookups, no nested loops (one warp
// field is shared by every layer; shading taps use 2 octaves).

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo;
uniform vec4 uBandsHi;
uniform vec4 uMisc;    // play, flow, aspect, 0

uniform vec4 uLight;   // light x, y (height units), flare, swell (808)
uniform vec4 uWave;    // kick wave 1: age, strength; wave 2: age, strength
uniform vec4 uFlash;   // snare heat lightning: x, y, intensity, radius
uniform vec4 uMood;    // warmth (lift), breath (phase), rays, floor y
uniform vec4 uDrift;   // smoke clock, 0, bass sway, 0

out vec4 fragColor;

float hash(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  float a = hash(i);
  float b = hash(i + vec2(1.0, 0.0));
  float c = hash(i + vec2(0.0, 1.0));
  float d = hash(i + vec2(1.0, 1.0));
  return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

const mat2 ROT = mat2(0.80, 0.60, -0.60, 0.80);

float fbm4(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 4; i++) {
    s += a * noise(p);
    p = ROT * p * 2.03 + vec2(1.7, 9.2);
    a *= 0.5;
  }
  return s / 0.9375;
}

float fbm3(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 3; i++) {
    s += a * noise(p);
    p = ROT * p * 2.03 + vec2(1.7, 9.2);
    a *= 0.5;
  }
  return s / 0.875;
}

float fbm2(vec2 p) {
  return (noise(p) * 0.5 + noise(ROT * p * 2.03 + vec2(1.7, 9.2)) * 0.25) / 0.75;
}

float fbm5(vec2 p) {
  float s = 0.0;
  float a = 0.5;
  for (int i = 0; i < 5; i++) {
    s += a * noise(p);
    p = ROT * p * 2.03 + vec2(1.7, 9.2);
    a *= 0.5;
  }
  return s / 0.96875;
}

void main() {
  vec2 fc = FlutterFragCoord().xy;
  float H = max(uSize.y, 1.0);
  vec2 p = vec2((fc.x - 0.5 * uSize.x) / H, (uSize.y - fc.y) / H);

  float play = uMisc.x;
  vec2 L = uLight.xy;
  float flare = uLight.z;
  float sw = uLight.w;
  float warm = uMood.x;
  float breath = uMood.y;
  float rays = uMood.z;
  float floorY = uMood.w;
  float t = uDrift.x;
  float sway = uDrift.z;

  // ---- kick waves: a soft ring that runs out from the bowl -----------
  vec2 dv = p - L;
  float dl = length(dv);
  vec2 dir = dv / max(dl, 0.001);
  float ring = 0.0;
  {
    float a1 = uWave.x;
    float r1 = 0.04 + a1 * 0.85;
    float e1 = (dl - r1) / (0.08 + 0.12 * a1);
    ring += uWave.y * exp(-a1 * 2.0) * smoothstep(0.0, 0.12, a1) * exp(-e1 * e1);
    float a2 = uWave.z;
    float r2 = 0.04 + a2 * 0.85;
    float e2 = (dl - r2) / (0.08 + 0.12 * a2);
    ring += uWave.w * exp(-a2 * 2.0) * smoothstep(0.0, 0.12, a2) * exp(-e2 * e2);
  }
  vec2 ps = p - dir * ring * 0.06;
  // The 808 sways the whole body of smoke a little.
  ps.x += sway * 0.02 * sin(p.y * 3.0 + t * 0.7);

  // ---- light ------------------------------------------------------------
  float glow = 1.0 + 0.5 * flare + 0.10 * breath;
  float near = 1.0 / (1.0 + 34.0 * dl * dl);
  float I = (glow * 1.0 * near + (0.20 + 0.04 * flare + 0.10 * warm) * exp(-1.4 * dl)) * (1.0 + 0.25 * warm);

  // The light changes colour with distance: amber by the coals, rose
  // further out, violet in the far corners. Drops push the warmth out.
  vec3 amber = mix(vec3(1.00, 0.46, 0.22), vec3(1.00, 0.56, 0.28), warm);
  vec3 rose = mix(vec3(0.78, 0.24, 0.58), vec3(0.92, 0.30, 0.50), warm);
  vec3 vio = vec3(0.50, 0.28, 0.85);
  float reach = 1.0 + 0.35 * warm + 0.25 * flare;
  vec3 warmCol = mix(amber, rose, smoothstep(0.01 * reach, 0.17 * reach, dl));
  warmCol = mix(warmCol, vio, smoothstep(0.30 * reach, 0.95 * reach, dl));
  vec3 shadowCol = vec3(0.028, 0.012, 0.046);
  vec3 ambCol = mix(vec3(0.21, 0.11, 0.36), vec3(0.25, 0.11, 0.31), warm);
  vec3 flashCol = vec3(0.80, 0.66, 1.00);

  // ---- the room behind the smoke --------------------------------------
  vec3 col = mix(vec3(0.010, 0.006, 0.018), vec3(0.026, 0.012, 0.042), smoothstep(0.0, 1.0, p.y));
  col += warmCol * I * 0.28;

  // The floor the bowl stands on, with a pool of light around it.
  float fdep = max(floorY - p.y, 0.0);
  float fz = fdep * 5.0 + 0.04;
  float pool = glow / (1.0 + 22.0 * (dv.x * dv.x + fz * fz));
  vec3 floorCol = vec3(0.012, 0.006, 0.020) + mix(rose, amber, pool * pool * 0.7) * pool * 0.30;
  col = mix(col, floorCol, smoothstep(floorY + 0.003, floorY - 0.010, p.y));

  // ---- smoke layers, back to front -------------------------------------
  float thresh = 0.43 - 0.075 * sw - 0.03 * breath * play;
  float warpAmt = 1.3 + 1.0 * sw;
  float bil = 1.0 - 0.16 * sw;  // the 808 makes the billows bigger
  float upper = smoothstep(0.0, 0.9, p.y);
  float lowD = (p.y - floorY - 0.05) / 0.07;
  float low = exp(-lowD * lowD);
  float aboveL = p.y - L.y;
  vec2 toL = (L - ps) / max(dl, 0.001) * min(1.0, dl / 0.3);

  // One slow warp field shared by every layer (each reads it its own
  // way), so the layers curl together like one body of air.
  vec2 wp = ps * 1.25 + vec2(0.0, -t * 0.045);
  vec2 W = vec2(fbm3(wp + vec2(0.0, t * 0.10)), fbm3(wp + vec2(4.7, 2.3) - vec2(t * 0.08, 0.0))) - 0.5;

  // Far layer: wide, slow, dim, mostly lit by the room.
  float scF = 1.3 * bil;
  vec2 qF = ps * scF + vec2(3.1, 4.25) - vec2(0.0, t * 0.03 * scF) + W.yx * warpAmt * 0.9;
  float nF = fbm4(qF);
  float dF = smoothstep(thresh - 0.06, thresh + 0.22, nF) * (0.5 + 0.5 * upper);
  float oF = smoothstep(thresh - 0.06, thresh + 0.22, fbm2(qF + toL * 0.16));
  vec3 cF = shadowCol + ambCol * (0.25 + 0.6 * p.y) * (1.0 - 0.5 * dF) + warmCol * I * exp(-oF * 1.2) * 0.9;
  col = mix(col, cF, dF * 0.85);

  // Mid layer: the main body of smoke and the plume over the bowl, with
  // a fine fifth octave so its edges stay crisp at full resolution.
  float sc = 2.1 * bil;
  vec2 qM = ps * sc + vec2(11.7, 16.0) - vec2(0.0, t * 0.055 * sc) + W * warpAmt;
  float nM = fbm5(qM);
  // Erode the cloud edges with fine, upward-stretched noise: the torn,
  // fibrous look real smoke has where it thins out.
  float ero = noise(vec2(qM.x * 4.2, qM.y * 1.9) + W * 2.0);
  nM -= 0.07 * (ero - 0.5) * smoothstep(thresh + 0.25, thresh - 0.05, nM) + 0.0;
  float px = ps.x - L.x - 0.05 * sin(aboveL * 6.0 - t * 1.1) * clamp(aboveL * 3.0, 0.0, 1.0);
  float pw = 0.02 + 0.28 * max(aboveL, 0.0) * (1.0 + 0.5 * sw);
  float plume = exp(-px * px / (pw * pw)) * smoothstep(-0.01, 0.05, aboveL) * (1.0 - 0.5 * smoothstep(0.25, 0.9, aboveL));
  float dM = smoothstep(thresh, thresh + 0.11, nM) * (0.35 + 0.65 * upper + 0.5 * low);
  dM = clamp(max(dM, plume * smoothstep(0.3, 0.7, nM) * (0.85 + 0.3 * sw)), 0.0, 1.0);
  // Light reaching this bit of smoke: march a few taps toward the
  // embers (thick smoke in between shades it) and one up toward the
  // dim room light.
  vec2 tq = toL * sc;
  float occ = smoothstep(thresh, thresh + 0.2, fbm2(qM + tq * 0.05)) * 0.6
            + smoothstep(thresh, thresh + 0.2, fbm2(qM + tq * 0.12)) * 0.8
            + smoothstep(thresh, thresh + 0.2, fbm2(qM + tq * 0.24)) * 0.9;
  float trans = exp(-occ * (1.0 - 0.3 * sw));
  float occU = smoothstep(thresh, thresh + 0.2, fbm2(qM + vec2(0.0, 0.18)));
  // A silver lining: the thin edge of a cloud that faces the light.
  float edge = smoothstep(thresh - 0.015, thresh + 0.03, nM) * (1.0 - smoothstep(thresh + 0.03, thresh + 0.10, nM));
  vec3 cM = shadowCol + ambCol * exp(-occU * 1.6) * (0.25 + 0.95 * p.y)
          + warmCol * I * trans * 2.0
          + mix(amber, rose, 0.4) * near * glow * 0.32;
  col = mix(col, cM, dM * 0.94);
  col += mix(warmCol, vec3(1.0, 0.86, 0.78), 0.35) * edge * trans * I * 0.28 * (0.4 + 0.6 * upper);
  col += vec3(0.62, 0.52, 0.95) * edge * (1.0 - occU) * 0.03 * (0.3 + p.y);

  // Fine threads: thin wisps that wind along the warped flow, brightest
  // where the light reaches them. Stretched up, like rising smoke.
  {
    vec2 qt = vec2(qM.x * 1.5, qM.y * 0.62) + W * 0.8 + vec2(0.0, -t * 0.04);
    float th = fbm3(qt * 1.6);
    float line = abs(th - 0.5);
    float wdt = 0.008 + 0.008 * sw;
    float thread = exp(-line * line / (wdt * wdt));
    float th2 = abs(fbm2(qt * 2.7 + vec2(7.3, 1.1)) - 0.5);
    thread += 0.6 * exp(-th2 * th2 / (wdt * wdt * 0.6));
    float where = smoothstep(0.02, 0.4, dM + 0.5 * dF) * (1.0 - 0.5 * dM) * (0.35 + 0.65 * upper);
    vec3 tc = warmCol * I * (0.35 + 0.65 * trans) * 1.2 + ambCol * 0.55 * (0.3 + p.y);
    col += tc * thread * where * 0.32;
  }

  // Heat lightning from a snare: lights a cloud from inside, with a
  // faint glow through the clear air around it.
  {
    vec2 pf = p - uFlash.xy;
    float r = max(uFlash.w, 0.02);
    float F = uFlash.z * exp(-dot(pf, pf) / (r * r));
    float inside = max(max(dF * 0.8, dM), 0.3);
    float core = smoothstep(0.35, 0.75, max(nM, nF));
    col += flashCol * F * (0.08 + 1.2 * inside * (0.3 + 0.7 * core) + 0.6 * edge);
  }

  // God rays from the bowl, opening up on drops and hooks: crisp
  // shafts through the smoke, shadowed where thick smoke blocks them.
  {
    float ang = atan(dv.x, max(dv.y, 0.0) + 0.05);
    float sh = noise(vec2(ang * 7.0 + t * 0.05, t * 0.06)) * 0.6 + noise(vec2(ang * 17.0 - t * 0.07, 3.0)) * 0.4;
    sh = smoothstep(0.5, 0.85, sh);
    float cone = smoothstep(1.15, 0.25, abs(ang)) * smoothstep(-0.03, 0.08, dv.y);
    float fall = exp(-dl * 2.0) * smoothstep(1.0, 0.25, dl);
    float haze = 0.35 + 0.65 * max(dM, dF);
    float pulse = 1.0 + 0.3 * flare;
    col += mix(amber, rose, 0.25) * sh * cone * fall * haze * rays * glow * pulse * (0.35 + 0.65 * trans) * 0.5;
  }

  // Near layer: big soft shapes drifting past in front, barely lit.
  vec2 qN = ps * 0.8 * bil + vec2(23.3, 32.0) - vec2(0.0, t * 0.085 * 0.8) + W.yx * warpAmt * 0.7;
  float nN = fbm3(qN);
  float dN = smoothstep(thresh + 0.1, thresh + 0.4, nN) * (0.35 + 0.65 * upper);
  float oN = smoothstep(thresh + 0.1, thresh + 0.4, fbm2(qN + toL * 0.12));
  vec3 cN = shadowCol * 0.7 + ambCol * 0.15 + warmCol * I * exp(-oN * 1.5) * 0.45;
  col = mix(col, cN, dN * 0.45);

  // Kick ring: a faint warm edge where the wave passes.
  col += warmCol * ring * 0.03 * dM;

  // ---- finish ------------------------------------------------------------
  vec2 vq = fc / uSize - 0.5;
  col *= 1.0 - 0.5 * dot(vq * vec2(1.15, 0.7), vq * vec2(1.15, 0.7));
  col = 1.0 - exp(-col * 0.95);
  col = pow(max(col, vec3(0.0)), vec3(1.12));
  col += (hash(fc + fract(uTime) * 17.0) - 0.5) / 255.0;

  // Keep every standard uniform live (unused ones must not be dropped).
  col += 1e-6 * (uTime + uHits.x + uHits.y + uHits.z + uHits.w + uLevels.x + uLevels.y + uLevels.z + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.x + uMisc.y + uMisc.z + uMisc.w + uDrift.y + uDrift.w);
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
