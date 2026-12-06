<div align="center">

<a href="https://ratlabs.tech"><img src="https://raw.githubusercontent.com/labrat-0/omarchy-dot-matrice/main/.github/ratlabs-banner.svg?v=202612050800" alt="RatLabs · Dot Matrice" width="100%"></a>

![qml](https://img.shields.io/badge/qml-quickshell-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b&logo=qt&logoColor=7aa2f7)
![omarchy](https://img.shields.io/badge/omarchy-live_wallpaper-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b)
![license](https://img.shields.io/badge/license-MIT-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b)
[![ratlabs](https://img.shields.io/badge/ratlabs-lab-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b)](https://ratlabs.tech)

</div>

# Dot Matrice

A live wallpaper for the [Dot Matrice](https://github.com/labrat-0/omarchy-dot-matrice-theme) Omarchy theme,
with its own bar panel for colors, brightness, the cursor trail and, with
[OmaFade](https://github.com/labrat-0/omarchy-omafade), see-through windows.

<p align="center"><img src="in-action.webp" alt="Dot Matrice in use: an editor and a browser at 70% opacity with the dot grid glowing through them, the cursor trail, and the Dot Matrice panel in teal" width="760"></p>

[Watch the 40-second reel (in-action.mp4)](in-action.mp4)

A still, straight grid of soft dots covers the desktop. Move the mouse and the dots near the
cursor step aside, and a slim streak of lit dots trails behind it and fades like smoke. Rest the pointer for a
moment and the dots around it bloom into the theme's color. Nothing moves on its own.

![Dot Matrice: a slim neon trail of dots follows the cursor and fades like smoke, shown in teal and purple](demo.webp)

[Watch the trail clip (demo.mp4)](demo.mp4)

## Install

The plugin draws the wallpaper; the theme supplies the colors and picks the dot color.
Install both:

```bash
omarchy theme install https://github.com/labrat-0/omarchy-dot-matrice-theme
omarchy plugin add https://github.com/labrat-0/omarchy-dot-matrice.git --enable
omarchy theme set "Dot Matrice"
```

For the window controls in the panel, add OmaFade too (optional):

```bash
omarchy plugin add https://github.com/labrat-0/omarchy-omafade.git --enable
```

The wallpaper shows only while Dot Matrice is the active theme. Switch to any other theme and it
gets out of the way; your normal background comes back.

## Dot colors

Each of the theme's backgrounds is a still frame of the grid in one color: white, ice blue, sage,
amber, soft violet, purple, rose, teal, mint, coral, steel, red, sand and dusk blue. Pick one with the background
switcher (`Super + Ctrl + W`) and the live dots take that color. Backgrounds you add yourself
keep the dots white unless their file name ends in one of those color names
(for example `12-rose.jpg`).

## The panel

Click the palette icon in the bar (the dots in your current color).

<p align="center"><img src="panel-demo.webp" alt="The Dot Matrice panel switching colors: the dot clusters, the panel accent and the whole wallpaper change together" width="420"></p>

The whole panel is drawn as one fine grid of dots: the letters, the meters, the frames and the small
picture at the top. The picture is the wallpaper in miniature, showing your colors, spacing,
brightness, a window with its border and opacity, and the pointer with its glow and twinkle. Under
it, each control is a row with its own label, meter and value:

- **DOTS:** COLOR (a row of dots, one per color; the lit one is yours), SPACING (fine, normal,
  wide), BRIGHT, and WORK (a different color per workspace).
- **POINTER:** CURSOR (the dot pointer), PTR (its color, or MAT to match the dots), GLOW and PING
  (twinkle again every seven seconds).
- **WINDOWS:** BORDER (normal, dots, none) and OPACITY. Opacity is one rule: the level you set
  applies to every open window and to every window you open later, and 100% is solid. It needs
  OmaFade and shows N/A without it. Video apps and sites always stay solid.

Hover a row to light it, then scroll over it to change it: up for more or the next choice, down for
less or the previous one. A mouse wheel and a two-finger trackpad swipe both work; left and right
do nothing. One notch is one step, and a scroll stays on the row it began on until you pause, so
drifting across rows does nothing. Dials stop at their ends and colors wrap around. A click flips
the switches (WORK, CURSOR, PING), and a click or drag on a meter or a color dot sets it directly.
Hovering a color dot previews it on the wallpaper. The two small icons at the top right switch the
dot shape, round or square, on the panel and on the wallpaper itself (`setShape round` or
`setShape block`). The panel saves its settings in its own bar entry in
`~/.config/omarchy/shell.json` and puts them back when the shell starts. It talks to the wallpaper
and to OmaFade through their command targets, with a deadline on every command, and uses no
network.

## Settings

Everything below can be changed live, from [the panel](#the-panel) or the command line:

| Setting | Values | Default |
|---|---|---|
| Brightness | `0.2` to `1` | `1` |
| Trail glow | `0` (off) to `1` | `0.5` |
| Density | `fine` (5 px), `normal` (7 px), `wide` (10 px) | `normal` |
| Color per workspace | `on`, `off` | `off` |

```bash
omarchy-shell io.github.labrat-0.dot-matrice settings          # all of the above, as JSON
omarchy-shell io.github.labrat-0.dot-matrice setBrightness 0.8
omarchy-shell io.github.labrat-0.dot-matrice setGlowStrength 0.6
omarchy-shell io.github.labrat-0.dot-matrice setDensity wide
omarchy-shell io.github.labrat-0.dot-matrice setWorkspaceColors on
omarchy-shell io.github.labrat-0.dot-matrice setColor teal      # switches the theme background
```

Out-of-range values are clamped and anything else is ignored. The plugin itself keeps no
settings file: values set here last until the shell restarts. The panel saves its own copy and
puts them back when the shell starts.

**Brightness** works like a backlight for the wallpaper: the grid and the trail are dimmed
together, so the trail stays just as distinct at any level.

**Color per workspace** gives workspace 1 the theme's color, workspace 2 the next color in
the palette, and so on; each monitor shows its own workspace's color.

## Window borders

One control picks the border: NORMAL (Hyprland's own), DOTS, or NONE.

DOTS replaces the window border with one made of dots: the single row of grid dots just outside
the focused window lights up in your dot color, a little brighter than the grid, rounded at the
corners, and it eases across to the next window when focus moves. It is drawn by the wallpaper, so
it shows in the gaps between windows and through see-through windows, not over a fullscreen window
or an opaque one. It asks Hyprland where the focused window is about 12 times a second, only while
DOTS is selected.

Hyprland's own border is switched through [OmaFade](https://github.com/labrat-0/omarchy-omafade)
(off for DOTS and NONE, on for NORMAL). Without OmaFade installed, only the dots change and the
plain border stays.

## Dot pointer

The CURSOR switch in the panel turns your pointer into a small block of dots with a crosshair.
When you stop moving it, the dots of the wallpaper around it breathe out and back for about four
seconds, the way they part when you move, and a random few of them glow at a time, so you can tell where it is; then the grid settles and
stays still. The pulse is drawn by the wallpaper, so you see it where the wallpaper shows (the
gaps, and through see-through windows). Off, your normal pointer comes back at once.

The **7s** chip beside it controls the ping: lit, a resting pointer twinkles again every seven
seconds for as long as you leave it, so you can find it without moving it; off, it twinkles once.

The swatch next to the switch sets the pointer's color. A ring of dots means "match my dots", so it
follows whichever dot color you pick; click it to step through the colors for the pointer alone
(right-click steps back). Scrolling over the swatch also steps: up for the next color, down for the previous. From the command line: `setCursorColor teal` or `setCursorColor match`.

It works through `bin/dot-cursor.py`, which runs only while the switch is on. It writes one small
cursor theme into your icon folder (`~/.local/share/icons/DotMatrice-Cursor-rest`), asks Hyprland
to use it, and then just waits. Turning it off, reloading the shell, or stopping the helper puts
the default pointer back.

## Performance

It redraws at 30 fps only while the mouse is moving and for a moment after (and for about four
seconds of pulse when the dot pointer is on), then holds a still frame. The cursor position comes from Hyprland's own socket, so no process is spawned per frame.

## Works with OmaFade

The current dot color is written to `$XDG_RUNTIME_DIR/dot-matrice-color` (your private,
per-session runtime folder; empty under other themes). It is the only file the plugin writes. [OmaFade](https://github.com/labrat-0/omarchy-omafade) reads it so its popup's dot
backdrop matches your desktop. Other widgets are welcome to read it too.

## Troubleshooting

```bash
omarchy-shell io.github.labrat-0.dot-matrice status
```

shows whether the theme is detected, the current background and dot color. If the wallpaper
service reloads on its own (for example after editing its files) while the panel keeps running,
saved settings come back on the next shell restart (`omarchy restart shell`).

The shader source is `shaders/dotfield.frag`. After editing it, rebuild the compiled copy:

```bash
/usr/lib/qt6/bin/qsb --glsl "100es,120,150" --hlsl 50 --msl 12 -o shaders/dotfield.frag.qsb shaders/dotfield.frag
```

## Remove

```bash
omarchy plugin remove io.github.labrat-0.dot-matrice
omarchy theme remove dot-matrice
```

## Requirements

Omarchy 4.x on Hyprland. No other dependencies.

## License

MIT

---

<div align="center">

<a href="https://github.com/labrat-0"><img src="https://raw.githubusercontent.com/labrat-0/omarchy-dot-matrice/main/.github/ratlabs-footer.svg?v=202612050800" alt="The universe is change; our life is what our thoughts make it. Marcus Aurelius" width="100%"></a>

<sub>Built by <a href="https://github.com/labrat-0">Mick Donahue</a> at <a href="https://ratlabs.tech">RatLabs</a> · <a href="https://mickdonahue.io">write-ups</a></sub>

</div>
