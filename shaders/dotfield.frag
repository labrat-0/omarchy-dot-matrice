#version 440

// Dot field: the background of mickdonahue.io, the author's own site (js/fx.js,
// the dots-gl grid; same author, MIT like this repository),
// ported to a fragment shader for Omarchy panels. A regular grid of soft
// monochrome dots, 7 px apart (in logical px), very dim, with three slow waves
// crossing it from different directions: where they meet the dots brighten,
// every dot sways a few px, and each one breathes slightly. Like the site, the
// pointer brightens the dots near it and pushes them out of its way (scaled
// down for a panel). The site's ripples and card frames are left out.
// Output is premultiplied alpha.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
  mat4 qt_Matrix;
  float qt_Opacity;
  float time;       // seconds
  float intensity;  // overall strength, 1 = the site's level
  float dpr;        // device pixels per logical px
  float mouseK;     // 0..1, how present the pointer is (eases in on move, out after)
  float sway;       // 0..1, how far the waves move the dots (0 = a straight grid)
  float waves;      // 0..1, how much the waves and breathing change brightness
  float heat;       // 0..1, bloom around a resting pointer (dots light up in full colour)
  float glow;       // 0..1, width of the pointer trail glow
  float glowStrength; // 0..1, how bright the trail glow is (0 = off)
  vec4 trail01;     // pointer trail, newest first: x0 y0 x1 y1 (logical px)
  vec4 trail23;
  vec4 trail45;
  vec4 trail67;
  vec4 trail89;
  vec4 trailAB;
  vec4 age0123;     // age of each trail point, 0 (now) .. 1 (gone)
  vec4 age4567;
  vec4 age89AB;
  float spacing;    // grid pitch in logical px (5 fine, 7 normal, 10 wide)
  vec2 size;        // item size, logical px
  vec2 mouse;       // pointer position in the item, logical px, top-left origin
  vec4 tint;        // the one dot colour (monochrome)
};

// The pointer's trail at s0, like smoke behind a meteor: x = how lit, y = how
// old the part of the trail lighting it is. Fresh parts are tight and bright;
// older parts spread wider and fainter, and (in main) thin out dot by dot.
vec2 trailAt(vec2 s0, float width) {
  vec2 pts[12] = vec2[12](trail01.xy, trail01.zw, trail23.xy, trail23.zw,
                          trail45.xy, trail45.zw, trail67.xy, trail67.zw,
                          trail89.xy, trail89.zw, trailAB.xy, trailAB.zw);
  float ages[12] = float[12](age0123.x, age0123.y, age0123.z, age0123.w,
                             age4567.x, age4567.y, age4567.z, age4567.w,
                             age89AB.x, age89AB.y, age89AB.z, age89AB.w);
  float lit = 0.0;
  float litAge = 1.0;
  for (int k = 0; k < 12; k++) {
    float age = ages[k];
    if (age >= 1.0) continue;
    float w = pow(1.0 - age, 1.3);
    float r = width * (0.65 + 0.9 * age);
    vec2 d = s0 - pts[k];
    float v = w * exp(-dot(d, d) / (2.0 * r * r));
    if (v > lit) { lit = v; litAge = age; }
  }
  return vec2(lit, litAge);
}

float hash(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

void main() {
  float gap = clamp(spacing, 4.0, 14.0);
  vec2 s = qt_TexCoord0 * size;             // logical px, top-left origin
  vec2 cell = floor(s / gap);
  vec2 d1 = vec2(0.94, 0.34), d2 = vec2(-0.51, 0.86), d3 = vec2(-0.89, -0.45);
  float r = 0.75 * (gap / 7.0) * dpr;      // dot radius, device px (scales with the pitch)
  float sg = max(0.48, r * 0.6);
  float edge = min(1.0, r * r / (sg * sg) * 0.8);
  float best = 0.0;
  float bestLit = 0.0;   // how lit by the trail the brightest dot here is
  float glowR = 110.0, pushR = 90.0, pushAmt = 14.0;
  // Near the pointer dots can be pushed up to ~3 cells, so search wider there.
  bool nearMouse = mouseK > 0.001 && length(s - mouse) < pushR + 3.0 * gap;
  // Trail width: `glow` (the size slider) sets it, `glowStrength` how bright.
  float coreR = (24.0 + 140.0 * glow) * 0.34;         // logical px
  float headR = 7.0 + 6.0 * glow;                     // the meteor's head, logical px

  for (int j = -3; j <= 3; j++) {
    for (int i = -3; i <= 3; i++) {
      if (!nearMouse && (abs(i) > 1 || abs(j) > 1)) continue;
      vec2 c = cell + vec2(float(i), float(j));
      vec2 s0 = (c + 0.5) * gap;
      float p1 = dot(s0, d1) * 0.016 - time * 0.85;
      float p2 = dot(s0, d2) * 0.011 - time * 0.55 + 1.7;
      float p3 = dot(s0, d3) * 0.023 - time * 1.2 + 4.1;
      float w = 0.5 * sin(p1) + 0.35 * sin(p2) + 0.25 * sin(p3);
      float a = 0.13 * max(0.0, 1.0 + 0.55 * w * waves);
      vec2 drift = d1 * 0.5 * cos(p1) + d2 * 0.35 * cos(p2) + d3 * 0.25 * cos(p3);
      vec2 ripple = vec2(-d1.y, d1.x) * 0.5 * sin(p1) + vec2(-d2.y, d2.x) * 0.35 * sin(p2)
                  + vec2(-d3.y, d3.x) * 0.25 * sin(p3);
      vec2 pos = s0 + (drift * 0.6 + ripple) * 3.5 * sway;
      float rnd = hash(c);
      a *= 1.0 - waves * (0.1 - 0.1 * sin(time * (0.7 + rnd * 0.9) + rnd * 40.0));

      // The pointer: a spotlight that brightens dots, and a push that clears a pocket.
      if (mouseK > 0.001) {
        vec2 dm = pos - mouse; float dd = length(dm);
        a += (0.42 - a) * mouseK * max(0.0, 1.0 - dd / glowR);
        if (dd < pushR && dd > 0.001) { float f = 1.0 - dd / pushR; pos += dm / dd * f * f * pushAmt * mouseK; }
      }
      // The glow is the dots themselves: along the pointer's trail they light
      // toward full colour, broken up like a scan line (every other row
      // dimmer, a little variation per dot) instead of a smooth round haze.
      // Lit dots also grow and run white-hot at the core, so the trail still
      // reads when the dots are already bright.
      // Meteor: a pinpoint head at the pointer burns fully lit and near white;
      // behind it a bright trail, broken into scan rows, that fades like smoke.
      float litScan = 0.0;
      if (glowStrength > 0.001) {
        vec2 tr = trailAt(s0, coreR * 1.1);
        if (tr.x > 0.002) {
          float scan = (mod(c.y, 2.0) < 1.0 ? 1.0 : 0.42) * (0.66 + 0.34 * hash(c + 17.0));
          // Smoke: as the trail ages, more dots drop out, at random per dot.
          float smoke = smoothstep(tr.y * 1.1 - 0.1, tr.y * 1.1 + 0.15, hash(c + 41.0));
          litScan = min(1.0, glowStrength * 1.7 * tr.x * scan * mix(1.0, smoke, tr.y));
        }
        vec2 dhd = s0 - mouse;
        float head = mouseK * exp(-dot(dhd, dhd) / (2.0 * headR * headR));
        litScan = max(litScan, min(1.0, head * (0.6 + 0.8 * glowStrength)));
        a += (0.98 - a) * litScan;
      }
      // Where the pointer rests a moment, the dots around it bloom into their colour.
      if (heat > 0.001) {
        float dh = length(s0 - mouse);
        float fall = max(0.0, 1.0 - dh / 150.0);
        a += (0.62 - a) * heat * fall * fall;
      }

      float px = length(s - pos) * dpr;
      float sgl = sg * (1.0 + 0.9 * litScan);
      float k = exp(-px * px / (2.0 * sgl * sgl)) * min(1.0, edge * (1.0 + litScan));
      if (a * k > best) { best = a * k; bestLit = litScan; }
    }
  }

  float alpha = clamp(best * intensity * qt_Opacity, 0.0, 1.0);
  vec3 color = mix(tint.rgb, vec3(1.0), 0.55 * clamp(bestLit, 0.0, 1.0));
  // Nano-glow: a tiny, intense neon halo around the head, so the pointer
  // reads from across the room. Only while the pointer moves.
  if (glowStrength > 0.001 && mouseK > 0.001) {
    vec2 dg = s - mouse;
    float g = mouseK * glowStrength * 0.65 * exp(-dot(dg, dg) / (2.0 * headR * headR * 2.2));
    vec3 neon = mix(tint.rgb, vec3(1.0), 0.35);
    float outA = alpha + g * (1.0 - alpha);
    color = (color * alpha + neon * g * (1.0 - alpha)) / max(0.001, outA);
    alpha = outA;
  }
  fragColor = vec4(color * alpha, alpha);
}
