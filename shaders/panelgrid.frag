#version 440

// The panel's dot grid. `source` holds one pixel per grid cell (premultiplied
// color, alpha = how lit); every cell is drawn as one dot, round or square.
// Cells that are off show as faint unlit dots, like a powered-down LED panel.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
  mat4 qt_Matrix;
  float qt_Opacity;
  vec2 grid;        // cells across and down
  vec2 size;        // item size, logical px
  float dpr;        // device pixels per logical px
  float squareDots; // 0 = round dots, 1 = square dots
  vec4 unlit;       // an unlit dot, premultiplied
  vec4 base;        // the panel behind the dots
};

layout(binding = 1) uniform sampler2D source;

void main() {
  vec2 p = qt_TexCoord0 * grid;
  vec2 c = floor(p);
  vec4 s = texture(source, (c + 0.5) / grid);
  float cellPx = size.x / grid.x * dpr;
  vec2 d = abs(p - c - 0.5) * cellPx;
  float dist = mix(length(d), max(d.x, d.y), squareDots);
  float r = cellPx * mix(0.42, 0.36, squareDots);
  float k = 1.0 - smoothstep(r - 0.55, r + 0.55, dist);
  vec4 dot = s.a > 0.004 ? s : unlit;
  fragColor = vec4(base.rgb * (1.0 - dot.a * k) + dot.rgb * k, 1.0) * qt_Opacity;
}
