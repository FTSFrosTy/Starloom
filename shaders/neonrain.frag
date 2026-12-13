#version 460 core
#include <flutter/runtime_effect.glsl>

// Neon Rain: a rain-streaked window at night. Behind the glass, an
// out-of-focus city (bokeh lights, hazy towers, two neon signs); on the
// glass, beads and running drops that refract the city like little lenses.

uniform vec2 uSize;
uniform float uTime;
uniform vec4 uHits;    // kick, snare, hat, sub
uniform vec4 uLevels;  // drive, energy, lift, phase
uniform vec4 uBandsLo;
uniform vec4 uBandsHi;
uniform vec4 uMisc;    // play, flow, aspect, 0
uniform vec4 uRain;    // rain amount, rain clock, lightning, sign level
uniform vec4 uFx;      // bokeh bloom, warm 808 glow, sign glitch, lightning x

out vec4 fragColor;

const float TAU = 6.2831853;

float h12(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

vec3 h32(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
  p3 += dot(p3, p3.yxz + 33.33);
  return fract((p3.xxy + p3.yzz) * p3.zyx);
}

float vnoise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  float a = h12(i);
  float b = h12(i + vec2(1.0, 0.0));
  float c = h12(i + vec2(0.0, 1.0));
  float d = h12(i + vec2(1.0, 1.0));
  return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// One of the 8 song bands, picked smoothly by a float index 0..7.
float band(float k) {
  vec4 wl = max(vec4(0.0), 1.0 - abs(vec4(k) - vec4(0.0, 1.0, 2.0, 3.0)));
  vec4 wh = max(vec4(0.0), 1.0 - abs(vec4(k) - vec4(4.0, 5.0, 6.0, 7.0)));
  return dot(wl, uBandsLo) + dot(wh, uBandsHi);
}

// City light colours: neon magenta, cyan, sodium amber, violet, warm white.
vec3 lightColor(float h) {
  if (h < 0.30) return vec3(1.0, 0.14, 0.60);
  if (h < 0.55) return vec3(0.08, 0.76, 1.0);
  if (h < 0.76) return vec3(1.0, 0.52, 0.12);
  if (h < 0.86) return vec3(0.58, 0.30, 1.0);
  return vec3(1.0, 0.84, 0.70);
}

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float sdSegment(vec2 p, vec2 a, vec2 b) {
  vec2 pa = p - a;
  vec2 ba = b - a;
  float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
  return length(pa - ba * h);
}

// A neon tube at distance d, out of focus by blur.
vec3 tube(float d, vec3 c, float blur, float halo) {
  float core = smoothstep(0.004 + blur, 0.0, d);
  float glow = exp(-max(d, 0.0) / halo);
  return c * (core * 1.1 + glow * 0.45) + vec3(1.0) * core * 0.18;
}

// Everything behind the glass. q: x 0..aspect, y 0..1 (top down).
// sharp: 0 seen through fogged glass, 1 through a clear drop.
vec3 city(vec2 q, float sharp, float fog) {
  float asp = uMisc.z;
  float play = uMisc.x;
  float lift = uLevels.z * play;
  float bloom = uFx.x;
  float y = q.y;

  // Night sky: deep blue-black, a city-glow band near the horizon.
  vec3 col = mix(vec3(0.008, 0.010, 0.028), vec3(0.030, 0.022, 0.070), smoothstep(0.0, 0.6, y));
  float hz = exp(-(y - 0.58) * (y - 0.58) * 14.0);
  col += vec3(0.10, 0.026, 0.11) * hz * (0.8 + 0.6 * lift);
  col += vec3(0.010, 0.030, 0.060) * exp(-(y - 0.42) * (y - 0.42) * 6.0);

  // Distant lightning: a soft glow inside the clouds, never a strobe.
  float lt = uRain.z;
  if (lt > 0.001) {
    float cl = vnoise(q * vec2(2.6, 4.0) + vec2(uTime * 0.03, 0.0)) * 0.65
        + vnoise(q * vec2(6.0, 9.0) - vec2(uTime * 0.05, 0.0)) * 0.35;
    float lx = (q.x - uFx.w * asp) / max(asp * 0.45, 0.25);
    float reach = exp(-lx * lx * 1.6) * smoothstep(0.72, 0.0, y);
    col += vec3(0.36, 0.40, 0.75) * lt * reach * (0.3 + 1.0 * cl * cl) * 0.2;
  }

  // Towers: two hazy layers with soft (defocused) edges and lit windows.
  float blur = mix(0.030, 0.012, sharp);
  for (int L = 0; L < 2; L++) {
    float fl = float(L);
    float n = 7.5 - fl * 3.2;
    float x = q.x * n + fl * 13.7 + 3.0;
    float i = floor(x);
    float fx = fract(x);
    vec3 hb = h32(vec2(i, 4.0 + fl * 11.0));
    float top = mix(0.40, 0.62, hb.x) - fl * mix(0.02, 0.24, hb.y);
    // A few towers get a narrower crown.
    float crown = step(0.72, hb.z);
    float cw = mix(0.5, 0.18, crown);
    float inCrown = smoothstep(cw + blur * n, cw - blur * n, abs(fx - 0.5)) * smoothstep(top - 0.06 - blur, top - 0.06 + blur, y);
    float gap = 0.03 + 0.08 * hb.y;
    float bw = blur * n;
    float mx = smoothstep(gap - bw, gap + bw, fx) * smoothstep(1.0 - gap + bw, 1.0 - gap - bw, fx);
    float my = smoothstep(top - blur, top + blur, y);
    float m = max(mx * my, inCrown * crown * mx);
    vec3 body = mix(vec3(0.016, 0.013, 0.036), vec3(0.004, 0.004, 0.011), fl);
    // Haze in front of the far layer.
    body += vec3(0.034, 0.012, 0.044) * hz * (1.0 - fl);
    // Windows: a grid of soft lit squares, blurred toward their average.
    vec2 wg = vec2((fx - gap) * 9.0, (y - top) * 34.0);
    vec2 wid = floor(wg);
    float lit = step(0.70 - 0.12 * lift, h12(wid + vec2(i * 31.0, fl * 7.0)));
    vec2 wf = sin(fract(wg) * 3.14159);
    float win = lit * pow(max(wf.x * wf.y, 0.0), mix(1.2, 3.0, sharp));
    vec3 wc = mix(vec3(1.0, 0.62, 0.30), vec3(0.55, 0.80, 1.0), step(0.6, h12(wid * 1.3 + i)));
    body += wc * win * (0.075 - fl * 0.025) * (0.8 + 0.6 * lift) * smoothstep(top, top + 0.04, y);
    col = mix(col, body, m * 0.92);
  }

  // The far city's mass below the horizon (so gaps show city, not sky).
  col = mix(col, vec3(0.022, 0.014, 0.034) + vec3(0.03, 0.012, 0.035) * hz, smoothstep(0.62, 0.8, y) * 0.85);

  // A low warm glow when the 808 swells (street lights through the rain).
  float asx = max(asp, 0.6);
  vec2 gq = (q - vec2(asp * 0.5, 1.06)) / vec2(asx * 0.62, 0.34);
  float gl = exp(-dot(gq, gq));
  col += mix(vec3(1.0, 0.42, 0.14), vec3(1.0, 0.22, 0.42), 0.35 + 0.3 * lift) * gl * (0.05 + 0.30 * uFx.y);

  // Neon sign A: a magenta frame with a cyan script squiggle (snare flicker).
  float sblur = (mix(0.016, 0.006, sharp) + fog * 0.004) * mix(0.7, 1.0, smoothstep(0.5, 1.4, asp));
  {
    float wide = smoothstep(0.5, 1.4, asp);
    vec2 c = vec2(asp * mix(0.64, 0.72, wide), mix(0.22, 0.27, wide));
    vec2 hs = vec2(min(0.20, asp * mix(0.24, 0.26, wide)), mix(0.042, 0.055, wide));
    vec2 p = q - c;
    float lvl = uRain.w;
    float d = abs(sdRoundBox(p, hs, 0.03)) - 0.003;
    col += tube(d, vec3(1.0, 0.14, 0.58), sblur, 0.045 * (1.0 + 0.8 * fog)) * lvl * 0.75;
    // Script: a looping wave written in tube.
    float sx = p.x / hs.x;
    float wave = (sin(sx * 7.5 + 0.6) * 0.022 + sin(sx * 15.0) * 0.008) * hs.y / 0.055;
    float ds = length(vec2(max(abs(p.x) - hs.x * 0.78, 0.0), abs(p.y - wave) * 0.8)) - 0.0025;
    float glitch = 1.0 - uFx.z;
    col += tube(ds, vec3(0.20, 0.85, 1.0), sblur, 0.035 * (1.0 + 0.8 * fog)) * lvl * glitch * 0.7;
  }
  // Neon sign B: a tall amber/violet blade sign with stacked rings.
  {
    float wide = smoothstep(0.5, 1.4, asp);
    vec2 c = vec2(asp * mix(0.17, 0.16, wide), mix(0.36, 0.33, wide));
    vec2 p = (q - c) / mix(0.8, 1.0, wide);
    float breathe = 0.78 + 0.12 * sin(uTime * 0.9) + 0.35 * band(5.0) * play;
    float d = abs(sdRoundBox(p, vec2(0.032, 0.14), 0.02)) - 0.0025;
    col += tube(d, vec3(1.0, 0.50, 0.15), sblur, 0.04) * 0.55 * breathe;
    float rings = 9.0;
    for (int k = 0; k < 4; k++) {
      float yk = -0.10 + float(k) * 0.066;
      float dr = abs(length(p - vec2(0.0, yk)) - 0.017) - 0.002;
      rings = min(rings, dr);
    }
    col += tube(rings, vec3(0.62, 0.34, 1.0), sblur, 0.03) * 0.6 * breathe;
  }

  // Bokeh: four depths of out-of-focus lights. Near layers are big and
  // soft and follow the bass bands; far ones are small and follow the air.
  vec3 bok = vec3(0.0);
  vec3 halo = vec3(0.0);
  // Narrow (phone) screens see a wider slice of the city: smaller, more lights.
  float zoom = mix(1.4, 1.0, smoothstep(0.5, 1.4, asp));
  vec2 qb = vec2(q.x * zoom, 0.55 + (q.y - 0.55) * zoom);
  for (int L = 0; L < 4; L++) {
    float fl = float(L);
    float sc = 2.4 + fl * 1.9 + fl * fl * 0.9;
    vec2 off0 = vec2(fl * 7.31 + uTime * 0.012 * (fl - 1.5), fl * 3.17);
    vec2 off = off0 + vec2(0.0, sin(uTime * 0.07 + fl) * 0.05);
    vec2 g = qb * sc + off;
    vec2 id = floor(g);
    vec2 f = fract(g) - 0.5;
    vec3 r3 = h32(id + fl * 31.0);
    vec3 s3 = h32(id * 1.7 + 11.0 + fl * 5.0);
    vec2 c = (r3.xy - 0.5) * 0.2;
    vec2 cw = (id + 0.5 + c - off0) / sc;
    cw.y = 0.55 + (cw.y - 0.55) / zoom;
    float cy = cw.y;
    // Lights gather in clusters with dark gaps, mostly below the skyline.
    float clump = vnoise(cw * 2.2 + fl * 1.7);
    float dens;
    if (L == 0) {
      dens = 0.5 * smoothstep(0.42, 0.72, cy);
    } else if (L == 1) {
      dens = 0.55 * smoothstep(0.36, 0.62, cy) + 0.05;
    } else if (L == 2) {
      dens = 0.75 * exp(-(cy - 0.62) * (cy - 0.62) * 40.0) + 0.12 * step(0.38, cy) + 0.04;
    } else {
      dens = 0.85 * exp(-(cy - 0.58) * (cy - 0.58) * 90.0) + 0.06 * step(0.3, cy) + 0.03;
    }
    dens *= smoothstep(0.25, 0.7, clump) * 1.7;
    dens += 0.12 * lift * step(0.3, cy);
    float on = smoothstep(s3.x, s3.x + 0.08, dens);
    if (on > 0.0) {
      float bk = fl * 2.0 + step(0.5, s3.z);
      float bv = band(bk);
      float near = 1.0 - fl / 3.0;
      float rad = (0.14 + 0.13 * r3.z) * (1.0 + bloom * (0.1 + 0.16 * near) + 0.06 * bv * play);
      float d = length(f - c);
      float e = rad * mix(0.20, 0.07, sharp);
      float disc = smoothstep(rad, rad - e, d);
      // Real bokeh: a slightly brighter rim, a darker core.
      float rim = smoothstep(rad * 0.5, rad * 0.97, d);
      float shape = disc * (0.6 + 0.4 * rim * rim) * (1.0 + 0.05 * near * sin(d / rad * 19.0));
      float tw = 0.82 + 0.18 * sin(uTime * (0.6 + s3.y) + s3.z * TAU);
      float react = mix(1.0, 0.62 + 0.85 * bv, play) * (1.0 + bloom * (0.35 + 0.65 * near)) * (1.0 + 0.45 * lift);
      // Big near discs are dimmer (their light is spread out), some lights are faint.
      float hb = h12(id + 7.7 + fl);
      float br = mix(0.24, 0.52, fl / 3.0) * (0.2 + 2.0 * hb * hb * hb * hb) * tw * react * on;
      vec3 lc = lightColor(s3.y);
      // A faint chromatic fringe at the rim, like a real lens.
      vec3 fringe = mix(lc, lc.zxy * 0.6 + 0.4 * lc, smoothstep(rad * 0.8, rad, d) * 0.5);
      bok += fringe * shape * br;
      // A halo, kept inside the cell so no edges show.
      float hd = max(0.0, 1.0 - d / 0.32);
      halo += lc * hd * hd * hd * br * 0.25;
    }
  }
  // Street level traffic: two lanes of drifting tail and head lights.
  for (int k = 0; k < 2; k++) {
    float fk = float(k);
    float sc = 11.0;
    float lane = 0.86 + fk * 0.055;
    float dir = fk * 2.0 - 1.0;
    vec2 g = vec2(q.x * sc + dir * uTime * 0.55 * (1.0 + 0.6 * uLevels.y * play) + fk * 3.3, (q.y - lane) * sc);
    vec2 id = floor(g);
    vec2 f = fract(g) - 0.5;
    if (id.y == 0.0) {
      vec3 r3 = h32(vec2(id.x, 91.0 + fk));
      if (r3.x < 0.55) {
        vec3 lc = fk < 0.5 ? vec3(1.0, 0.18, 0.12) : vec3(1.0, 0.85, 0.65);
        float rad = 0.16 + 0.06 * r3.y;
        float d = length(f - vec2((r3.z - 0.5) * 0.3, 0.0));
        float disc = smoothstep(rad, rad * mix(0.75, 0.9, sharp), d);
        bok += lc * disc * 0.22;
        float hd = max(0.0, 1.0 - d / 0.33);
        halo += lc * hd * hd * 0.06;
      }
    }
  }
  col += bok + halo * (0.6 + 1.4 * fog);

  // Drop surge: saturate and lift the whole city a little.
  float l = dot(col, vec3(0.299, 0.587, 0.114));
  col = mix(vec3(l), col, 1.0 + 0.35 * lift);
  return max(col, 0.0) * (1.0 + 0.12 * lift);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / max(uSize.y, 1.0);
  float asp = uMisc.z;
  float rain = clamp(uRain.x, 0.0, 1.0);
  float t = uRain.y;
  float px = 1.0 / max(uSize.y, 1.0);

  // The strongest drop under this pixel: mask, local position (-1..1
  // across the drop), radius in uv, lens strength.
  float dM = 0.0;
  vec2 dL = vec2(0.0);
  float dR = 0.0;
  float clear = 0.0;
  float tedge = 0.0;

  // Running drops with trails, two sizes.
  for (int L = 0; L < 2; L++) {
    float fl = float(L);
    float cols = mix(5.5, 10.0, fl);
    float ch = mix(1.25, 0.8, fl);
    float cx = floor(uv.x * cols);
    vec3 hc = h32(vec2(cx, 17.0 + fl * 9.0));
    float act = smoothstep(hc.x - 0.12, hc.x + 0.12, 0.12 + rain * mix(1.0, 0.8, fl));
    float yy = uv.y / ch + hc.z;
    float cy = floor(yy);
    float top = (cy - hc.z) * ch;
    vec3 hh = h32(vec2(cx, cy) + fl * 5.3);
    float tt = fract(t * (0.16 + 0.12 * hh.x) * mix(1.0, 1.3, fl) + hh.y);
    float n = 2.0 + floor(hh.z * 3.0);
    float prog = tt - 0.85 / (TAU * n) * sin(TAU * n * tt);
    float dy = top + mix(0.06, 0.94, prog) * ch;
    float x0 = (cx + 0.5 + (hc.y - 0.5) * 0.3) / cols;
    float wob = 0.17 / cols;
    float dx = x0 + wob * (0.6 * sin(dy * 9.0 + hh.x * 6.0) + 0.3 * sin(dy * 23.0 + hh.y * 4.0));
    float life = smoothstep(0.0, 0.06, tt) * smoothstep(1.0, 0.86, tt) * act;
    float r = (0.015 + 0.011 * hh.z) * mix(1.0, 0.6, fl) * life;
    if (r > 0.0005) {
      vec2 dp = uv - vec2(dx, dy);
      // Fat at the bottom, drawn out at the top.
      dp.y *= dp.y < 0.0 ? 0.62 : 1.05;
      dp.x *= 1.0 + 0.15 * smoothstep(-r, r, dp.y);
      float dist = length(dp) / r;
      float m = smoothstep(1.0, 0.8, dist);
      if (m > dM) {
        dM = m;
        dL = dp / r;
        dR = r;
      }
    }
    // The trail it wiped through the fog, and the beads it left behind.
    float behind = dy - uv.y;
    if (act > 0.0 && behind > 0.0 && uv.y > top) {
      float px0 = x0 + wob * (0.6 * sin(uv.y * 9.0 + hh.x * 6.0) + 0.3 * sin(uv.y * 23.0 + hh.y * 4.0));
      float rr = (0.015 + 0.011 * hh.z) * mix(1.0, 0.6, fl) * act;
      float fade = smoothstep(1.0, 0.8, tt) * smoothstep(0.0, 0.02, tt);
      float tw = rr * mix(0.75, 0.35, smoothstep(0.0, 0.5, behind));
      float tr = smoothstep(tw, tw * 0.4, abs(uv.x - px0)) * exp(-behind * 1.4) * fade * smoothstep(top, top + 0.25 * ch, uv.y);
      clear = max(clear, tr);
      float ex = abs(uv.x - px0);
      tedge = max(tedge, smoothstep(tw * 0.55, tw, ex) * smoothstep(tw * 1.5, tw, ex) * exp(-behind * 4.0) * fade);
      float sp = rr * 2.2;
      float k = floor(uv.y / sp);
      float yc = (k + 0.5) * sp;
      vec3 hk = h32(vec2(k, cx * 3.1 + fl));
      if (yc < dy - rr * 1.6 && yc > top && hk.x < 0.75) {
        float xc = x0 + wob * (0.6 * sin(yc * 9.0 + hh.x * 6.0) + 0.3 * sin(yc * 23.0 + hh.y * 4.0)) + (hk.y - 0.5) * rr * 0.5;
        float r2 = rr * (0.25 + 0.3 * hk.z) * smoothstep(0.8, 0.05, behind) * fade * smoothstep(top, top + 0.2 * ch, yc);
        if (r2 > 0.0004) {
          vec2 dp = uv - vec2(xc, yc);
          float dist = length(dp) / r2;
          float m = smoothstep(1.0, 0.75, dist);
          if (m > dM) {
            dM = m;
            dL = dp / r2;
            dR = r2;
          }
        }
      }
    }
  }

  // Beads sitting on the glass: two sizes, growing and drying slowly.
  for (int L = 0; L < 2; L++) {
    float fl = float(L);
    float gs = mix(26.0, 58.0, fl);
    vec2 g = uv * gs + fl * 0.37;
    vec2 id = floor(g);
    vec2 f = fract(g) - 0.5;
    vec3 h = h32(id + fl * 19.0);
    float amt = mix(0.40, 0.28, fl) + 0.3 * rain;
    float hon = h12(id * 1.37 + fl);
    float on = smoothstep(hon - 0.06, hon + 0.06, amt);
    // New drops land suddenly (faster the harder it rains), then slowly
    // shrink away as they evaporate or get swept up.
    float life = fract(t * 0.05 * (0.5 + h.z) + h.x * 7.0);
    float sz = h12(id * 2.9 + 3.0 + fl);
    float land = 1.0 + 0.35 * exp(-life * 120.0);
    float r = (0.08 + 0.26 * sz * sz) * land * step(0.002, life) * smoothstep(1.0, 0.55, life) * on;
    vec2 c = (h.xy - 0.5) * (0.84 - 2.0 * r);
    vec2 dp = f - c;
    dp.y *= 1.0 + 0.12 * (h.y - 0.5);
    float dist = length(dp) / max(r, 1e-3);
    float m = smoothstep(1.0, 0.78, dist) * step(0.02, r) * (1.0 - clear);
    if (m > dM) {
      dM = m;
      dL = dp / max(r, 1e-3);
      dR = r / gs;
    }
  }

  // Look through the glass: through a drop it's a tiny inverted lens.
  vec2 center = uv - dL * dR;
  float lens = dR * 6.5;
  vec2 through = center - dL * lens + vec2(0.0, -dR * 1.5);
  vec2 sp = mix(uv, through, smoothstep(0.0, 0.6, dM));
  // Fog on the glass: denser at the bottom and in drifting patches.
  float fogN = vnoise(uv * vec2(3.0, 2.2) + vec2(0.0, uTime * 0.01)) * 0.6 + vnoise(uv * 9.0) * 0.4;
  float fog = clamp(0.55 + 0.35 * smoothstep(0.35, 1.0, uv.y) + 0.35 * (fogN - 0.5), 0.0, 1.0);
  fog *= 1.0 - max(clear, dM);
  float sharp = max(clear * 0.6, dM);
  vec3 col = city(sp, sharp, fog);

  // Condensation veil: lifts and softens what's behind the fogged glass.
  float grain = vnoise(uv * 170.0) * 0.6 + vnoise(uv * 61.0 + 3.1) * 0.4;
  float veil = fog * (0.75 + 0.5 * grain);
  col = col * (1.0 - 0.22 * veil) + (vec3(0.020, 0.018, 0.042) + col * 0.25) * veil;

  // Drop shading: dark rim, a bright refracted crescent, a specular dot.
  if (dM > 0.0) {
    float dist = length(dL);
    float rim = smoothstep(0.7, 1.0, dist);
    float big = smoothstep(0.002, 0.009, dR);
    col *= (1.0 + 0.3 * dM) * (1.0 - (0.15 + 0.35 * big) * rim * dM);
    vec3 env = col * 1.6 + vec3(0.05, 0.03, 0.09);
    col += env * smoothstep(0.6, 0.95, dist) * smoothstep(0.1, 0.8, dL.y) * 0.9 * dM;
    vec2 sd = dL - vec2(-0.32, -0.38);
    float spec = exp(-dot(sd, sd) * 22.0);
    col += vec3(0.95, 0.9, 1.0) * spec * dM * (0.30 + 0.25 * uHits.z * uMisc.x);
  }
  // Wet trails read as a clearer, slightly darker path.
  col *= 1.0 - 0.18 * clear;
  col += (vec3(0.05, 0.04, 0.09) + col * 0.7) * tedge * 0.6;

  // Vignette (gentle; the app adds its own reading scrim on top).
  vec2 vc = frag / uSize - 0.5;
  col *= 1.0 - 0.35 * dot(vc, vc);

  // Soft filmic shoulder, then dither against banding.
  col = 1.0 - exp(-col * 1.15);
  col += (h12(frag + fract(uTime) * 61.0) - 0.5) / 255.0 * 1.5;

  // Keep every standard uniform live (unused ones must not be dropped).
  col += 1e-6 * (uHits.x + uHits.y + uHits.w + uLevels.x + uLevels.y + uLevels.w
      + dot(uBandsLo, vec4(1.0)) + dot(uBandsHi, vec4(1.0)) + uMisc.y + uMisc.w + px);
  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
