#version 440

// Dot field: the background of mickdonahue.io, the author's own site (js/fx.js,
// the dots-gl grid; same author, MIT like this repository),
// ported to a fragment shader for Omarchy panels. A regular grid of soft
// monochrome dots, 7 px apart (in logical px), very dim and perfectly still.
// Like the site, the pointer brightens the dots near it and pushes them out
// of its way (scaled down for a panel). The site's waves, ripples and card
// frames are left out.
// Output is premultiplied alpha.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
  mat4 qt_Matrix;
  float qt_Opacity;
  float intensity;  // grid-to-effect contrast (fixed by the service)
  float dpr;        // device pixels per logical px
  float mouseK;     // 0..1, how present the pointer is (eases in on move, out after)
  float pulse;      // 0..1, a resting pointer breathing the dots around it, like movement
  float pulseT;     // seconds since the pointer came to rest (drives each dot's own flicker)
  float heat;       // 0..1, bloom around a resting pointer (dots light up in full color)
  float glowStrength; // 0..1.5, how bright the trail glow is (0 = off)
  float ringK;      // 0..1, how present the focused-window border is (0 = off)
  float level;      // 0.2..1, master brightness: scales grid and effects together
  float dotScale;   // dot size multiplier (1 = the original 0.75 px radius)
  float squareDots; // 0 = round dots, 1 = square dots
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
  vec4 tint;        // the one dot color (monochrome)
  vec4 winRect;     // focused window: x y w h in this screen's logical px (w = 0: none)
  vec4 usable;      // the screen minus what bars reserve: x y w h, logical px (the border stays inside)
  float pattern;    // the grid layout: 0 square, 1 honeycomb, 2 diamond (same distance between dots)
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
    float r = width * (0.9 + 0.35 * age);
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
  // Every layout is rows of dots: a column step, a row step, and every other
  // row shifted by `off` of a step. Square is the plain grid; honeycomb shifts
  // rows by half and packs them closer; diamond is the grid turned 45 degrees.
  vec2 stepXY = pattern < 0.5 ? vec2(gap) : (pattern < 1.5 ? vec2(gap, gap * 0.8660) : vec2(gap * 1.4142, gap * 0.7071));
  float off = pattern < 0.5 ? 0.0 : 0.5;
  float row = floor(s.y / stepXY.y);
  vec2 cell = vec2(floor(s.x / stepXY.x - off * mod(row, 2.0)), row);
  float r = 0.75 * dotScale * (gap / 7.0) * dpr;  // dot radius, device px (scales with the pitch)
  float sg = max(0.48, r * 0.6);
  float edge = min(1.0, r * r / (sg * sg) * 0.8);
  float best = 0.0;
  float bestLit = 0.0;   // how lit by the trail the brightest dot here is
  float ringBest = 0.0;  // strongest window-border dot shape here (0 away from the border)
  float glowR = 110.0, pushR = 64.0, pushAmt = 8.0;   // a small, fine pocket around the pointer
  // Near the pointer dots can be pushed up to ~3 cells, so search wider there.
  float push = max(mouseK, pulse);   // moving or resting-and-pulsing: the dots part around the pointer
  // Moving: the full pocket. Resting: a small one, just enough to find the pointer.
  float pr = mix(pushR * 0.45, pushR, mouseK);
  bool nearMouse = push > 0.001 && length(s - mouse) < pr + 3.0 * gap;
  // Trail width is fixed (a slim streak); `glowStrength` sets how bright.
  const float coreR = 4.5;                            // trail half-width, logical px (a slim streak)

  for (int j = -3; j <= 3; j++) {
    for (int i = -3; i <= 3; i++) {
      if (!nearMouse && (abs(i) > 1 || abs(j) > 1)) continue;
      vec2 c = cell + vec2(float(i), float(j));
      vec2 s0 = vec2((c.x + 0.5 + off * mod(c.y, 2.0)) * stepXY.x, (c.y + 0.5) * stepXY.y);
      float a = 0.13;
      vec2 pos = s0;

      // The pointer: a spotlight that brightens dots, and a push that clears a pocket.
      if (push > 0.001) {
        vec2 dm = pos - mouse; float dd = length(dm);
        // The round spotlight is the old look; with the trail on, the trail is the light.
        if (glowStrength <= 0.001) a += (0.42 - a) * mouseK * max(0.0, 1.0 - dd / glowR);
        if (dd < pr && dd > 0.001) { float f = 1.0 - dd / pr; pos += dm / dd * f * f * pushAmt * push; }
      }
      // The glow is the dots themselves: along the pointer's trail they light
      // toward full color, broken up like a scan line (every other row
      // dimmer, a little variation per dot) instead of a smooth round haze.
      // Lit dots also grow and run white-hot at the core, so the trail still
      // reads when the dots are already bright.
      // A slim, bright streak of dots behind the pointer, broken into scan rows,
      // fading like smoke. No round glow anywhere.
      float litScan = 0.0;
      if (glowStrength > 0.001) {
        vec2 tr = trailAt(s0, coreR);
        if (tr.x > 0.002) {
          float scan = (mod(c.y, 2.0) < 1.0 ? 1.0 : 0.42) * (0.66 + 0.34 * hash(c + 17.0));
          // Smoke: as the trail ages, more dots drop out, at random per dot.
          float smoke = smoothstep(tr.y * 1.1 - 0.1, tr.y * 1.1 + 0.15, hash(c + 41.0));
          // Strong on purpose: it has to show through see-through windows too.
          litScan = min(1.0, glowStrength * 5.0 * tr.x * scan * mix(1.0, smoke, tr.y));
        }
        a += (0.98 - a) * litScan;
      }
      // A resting pointer: dots near it light up at random, each on its own
      // phase, so a few glow at a time instead of all together.
      if (pulse > 0.001 && glowStrength > 0.001) {
        float near = max(0.0, 1.0 - length(s0 - mouse) / (pushR * 0.55));
        float twinkle = smoothstep(0.62, 0.98, 0.5 + 0.5 * sin(6.2832 * (pulseT * 1.3 + hash(c + 7.0))));
        float lit = min(1.0, glowStrength * 2.2 * pulse * near * twinkle * 3.5);
        a += (0.98 - a) * lit;
        litScan = max(litScan, lit);
      }
      // The focused window's border: the one row of grid dots just outside the
      // window lights up in the dot color, rounded at the corners.
      float ring = 0.0;
      if (ringK > 0.001 && winRect.z > 0.0) {
        vec2 q = abs(s0 - (winRect.xy + winRect.zw * 0.5)) - winRect.zw * 0.5;
        float out_ = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0);   // > 0 outside
        // Only inside the usable area, so the border never sits behind a bar's text.
        bool inside = s0.x >= usable.x && s0.y >= usable.y && s0.x <= usable.x + usable.z && s0.y <= usable.y + usable.w;
        if (out_ > 0.0 && out_ <= gap && inside) ring = ringK;
        a += (0.98 - a) * ring;
      }
      // Where the pointer rests a moment, the dots around it bloom into their color.
      if (heat > 0.001) {
        float dh = length(s0 - mouse);
        float fall = max(0.0, 1.0 - dh / 150.0);
        a += (0.62 - a) * heat * fall * fall;
      }

      vec2 dv = abs(s - pos) * dpr;
      float px = mix(length(dv), max(dv.x, dv.y), squareDots);   // round: distance; square: the larger axis
      float sgl = sg * (1.0 + 0.35 * litScan + 0.35 * ring);   // lit dots grow a little; brightness does the rest
      float soft = exp(-px * px / (2.0 * sgl * sgl));
      float hard = 1.0 - smoothstep(sgl * 1.0, sgl * 1.45, px);   // a small square with a soft edge
      float k = mix(soft, hard, squareDots) * min(1.0, edge * (1.0 + max(litScan, ring)));
      if (a * k > best) { best = a * k; bestLit = litScan; }
      ringBest = max(ringBest, ring * k);
    }
  }

  // Contrast first (grid dim, effects up to full), then the master level, like
  // a backlight: dimming keeps the trail just as distinct from the grid.
  float alpha = clamp(best * intensity, 0.0, 1.0) * clamp(level, 0.0, 1.0) * qt_Opacity;
  // The trail and the window border are highlights: their dots stay bright
  // whatever the master level is, and run a little whiter at the core.
  alpha = max(alpha, clamp(max(ringBest, bestLit * best * intensity * 1.6), 0.0, 1.0) * qt_Opacity);
  vec3 color = mix(tint.rgb, vec3(1.0), clamp(0.85 * bestLit + 0.55 * ringBest, 0.0, 0.9));   // white-hot cores
  fragColor = vec4(color * alpha, alpha);
}
