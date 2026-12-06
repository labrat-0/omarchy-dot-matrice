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
  float intensity;  // overall strength, 1 = the site's level
  float dpr;        // device pixels per logical px
  float mouseK;     // 0..1, how present the pointer is (eases in on move, out after)
  float heat;       // 0..1, bloom around a resting pointer (dots light up in full color)
  vec2 size;        // item size, logical px
  vec2 mouse;       // pointer position in the item, logical px, top-left origin
  vec4 tint;        // the one dot color (monochrome)
};

void main() {
  float gap = 7.0;
  vec2 s = qt_TexCoord0 * size;             // logical px, top-left origin
  vec2 cell = floor(s / gap);
  float r = 0.75 * dpr;                     // dot radius, device px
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
      float a = 0.13;
      vec2 pos = s0;

      // The pointer: a spotlight that brightens dots, and a push that clears a pocket.
      if (mouseK > 0.001) {
        vec2 dm = pos - mouse; float dd = length(dm);
        a += (0.42 - a) * mouseK * max(0.0, 1.0 - dd / glowR);
        if (dd < pushR && dd > 0.001) { float f = 1.0 - dd / pushR; pos += dm / dd * f * f * pushAmt * mouseK; }
      }
      // Where the pointer rests a moment, the dots around it bloom into their color.
      if (heat > 0.001) {
        float dh = length(s0 - mouse);
        float fall = max(0.0, 1.0 - dh / 150.0);
        a += (0.62 - a) * heat * fall * fall;
      }

      float px = length(s - pos) * dpr;
      float k = exp(-px * px / (2.0 * sg * sg)) * edge;
      best = max(best, a * k);
    }
  }

  float alpha = clamp(best * intensity * qt_Opacity, 0.0, 1.0);
  fragColor = vec4(tint.rgb * alpha, alpha);
}
