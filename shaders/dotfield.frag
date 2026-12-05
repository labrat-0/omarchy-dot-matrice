#version 440

// Dot field: the background of mickdonahue.io (js/fx.js, the dots-gl grid),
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
  float glow;       // 0..1, size and strength of the soft neon halo around the pointer
  float spacing;    // grid pitch in logical px (5 fine, 7 normal, 10 wide)
  float clockOn;    // 0 or 1: draw the time in the grid
  float clockScale; // grid cells per font pixel
  float clockAlpha; // how bright a clock dot is (before intensity)
  vec2 clockOrigin; // top-left grid cell of the clock
  vec4 clockDigits; // HHMM, one digit per component (-1 hides a digit)
  vec2 size;        // item size, logical px
  vec2 mouse;       // pointer position in the item, logical px, top-left origin
  vec4 tint;        // the one dot colour (monochrome)
};

// 3x5 digits, bit (row * 3 + column) set where a font pixel is lit.
const int FONT[10] = int[10](31599, 29850, 29671, 31207, 18925, 31183, 31695, 18727, 31727, 31215);

// Whether grid cell c is lit by the clock: H H : M M, each digit 3 font px
// wide with a 1 px gap, the colon one column, 17 x 5 font px in all.
bool clockLit(vec2 c) {
  if (clockOn < 0.5) return false;
  vec2 f = floor((c - clockOrigin) / clockScale);
  if (f.x < 0.0 || f.y < 0.0 || f.x > 16.0 || f.y > 4.0) return false;
  int x = int(f.x), y = int(f.y);
  if (x == 8) return y == 1 || y == 3;                     // colon
  int slot = x < 8 ? x / 4 : 2 + (x - 9) / 4;              // which digit
  int col = x < 8 ? x - slot * 4 : (x - 9) - (slot - 2) * 4;
  if (col > 2) return false;                               // gap between digits
  float d = clockDigits[slot];
  if (d < 0.0) return false;
  return ((FONT[int(d)] >> (y * 3 + col)) & 1) == 1;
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
  float glowR = 110.0, pushR = 90.0, pushAmt = 14.0;
  // Near the pointer dots can be pushed up to ~3 cells, so search wider there.
  bool nearMouse = mouseK > 0.001 && length(s - mouse) < pushR + 3.0 * gap;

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
      bool lit = clockLit(c);
      if (lit) a = max(a, clockAlpha);
      float rnd = hash(c);
      a *= 1.0 - waves * (0.1 - 0.1 * sin(time * (0.7 + rnd * 0.9) + rnd * 40.0));

      // The pointer: a spotlight that brightens dots, and a push that clears a pocket.
      if (mouseK > 0.001) {
        vec2 dm = pos - mouse; float dd = length(dm);
        a += (0.42 - a) * mouseK * max(0.0, 1.0 - dd / glowR);
        if (dd < pushR && dd > 0.001) { float f = 1.0 - dd / pushR; pos += dm / dd * f * f * pushAmt * mouseK; }
      }
      // Where the pointer rests a moment, the dots around it bloom into their colour.
      if (heat > 0.001) {
        float dh = length(s0 - mouse);
        float fall = max(0.0, 1.0 - dh / 150.0);
        a += (0.62 - a) * heat * fall * fall;
      }

      float px = length(s - pos) * dpr;
      float sgc = lit ? sg * 1.4 : sg;           // clock dots are a little larger
      float k = exp(-px * px / (2.0 * sgc * sgc)) * edge;
      best = max(best, a * k);
    }
  }

  // Neon halo: a soft light in the dot colour under the pointer, present while
  // it moves (mouseK) and, more faintly, where it rests (heat). Off at glow 0.
  float halo = 0.0;
  if (glow > 0.001) {
    float present = max(mouseK, heat * 0.7);
    if (present > 0.001) {
      float hr = 36.0 + 110.0 * glow;                 // logical px
      float dh = length(s - mouse);
      halo = present * (0.10 + 0.22 * glow) * exp(-dh * dh / (2.0 * hr * hr));
    }
  }

  float dots = clamp(best * intensity * qt_Opacity, 0.0, 1.0);
  float h = clamp(halo * qt_Opacity, 0.0, 1.0);
  float alpha = clamp(dots + h * (1.0 - dots), 0.0, 1.0);
  fragColor = vec4(tint.rgb * alpha, alpha);
}
