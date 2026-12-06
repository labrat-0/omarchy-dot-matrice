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
amber, soft violet, purple, rose, teal, mint, coral, steel, red, sand, dusk blue, butter, cobalt,
orchid and ash. Pick one with the background
switcher (`Super + Ctrl + W`) and the live dots take that color. Backgrounds you add yourself
keep the dots white unless their file name ends in one of those color names
(for example `12-rose.jpg`).

## The panel

Click the palette icon in the bar (the dots in your current color).

<p align="center"><img src="panel-demo.webp" alt="The Dot Matrice panel switching colors: the dot clusters, the panel accent and the whole wallpaper change together" width="420"></p>

The panel is a grid of small dot pictures, each with a one-word label, one per setting: dot color, spacing, brightness, dot
shape, grid pattern, workspace colors, the dot pointer, pointer color, glow, ping, window border and window
opacity. Click a picture to step it to its next value, right-click to step back, or scroll over it. Each
picture changes to show its value (denser or wider dots, round or square, a line, dotted or no
border, dimmer or brighter), and hovering one names it and its value. The lit dots glow, a change rebuilds the picture dot by
dot, and a slow dot-wave field in your dot color moves behind the tiles while the panel is open. The wallpaper changes at once.

Window opacity is one rule: the level applies to every open window and to every window you open
later, and 100% is solid. It needs OmaFade. Video apps and sites always stay solid.

The panel saves its settings in its own bar entry in `~/.config/omarchy/shell.json` a few seconds
after the last click, or when it closes, and puts them back when the shell starts. It talks to the
wallpaper and to OmaFade through their command targets, with a deadline on every command, and uses
no network.

## Settings

Everything below can be changed live, from [the panel](#the-panel) or the command line:

| Setting | Values | Default |
|---|---|---|
| Brightness | `0.2` to `1` | `1` |
| Trail glow | `0` (off), then `0.5` to `1.5` (the panel shows this as 0% to 100%) | `1` |
| Density | `fine` (5 px), `normal` (7 px), `wide` (10 px) | `normal` |
| Grid pattern | `square`, `honeycomb` (every other row shifted), `diamond` (the grid turned 45°) | `square` |
| Color per workspace | `on`, `off` | `off` |

```bash
omarchy-shell io.github.labrat-0.dot-matrice settings          # all of the above, as JSON
omarchy-shell io.github.labrat-0.dot-matrice setBrightness 0.8
omarchy-shell io.github.labrat-0.dot-matrice setGlowStrength 1.25
omarchy-shell io.github.labrat-0.dot-matrice setDensity wide
omarchy-shell io.github.labrat-0.dot-matrice setPattern honeycomb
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

The Window border tile picks the border: LINE (Hyprland's own), DOTS, or NONE.

DOTS replaces the window border with one made of dots: the single row of grid dots just outside
the focused window lights up in the dot color and follows the window as it moves and resizes. It
stays clear of the bar, so no dots sit behind its text. Fullscreen windows and empty desktops show
none. The window's place comes from Hyprland's socket about 12 times a second, only while DOTS is
on.

Hyprland's own border is set by the wallpaper: its width goes to 0 for DOTS and NONE, and back to
the width your theme sets for LINE (a config reload brings it back if that width was never seen).
It is always set, never toggled, and it comes back on its own if you switch to another theme. From
the command line: `setBorder line`, `setBorder dots` or `setBorder none`.

## Dot pointer

The Dot pointer tile turns your pointer into dots: a crosshair of dots around one precise center
dot, a slim beam of dots over text, and the crosshair with a ring of dots over links. Every dot has
a thin dark rim, so it shows on white pages as well as dark ones. Other pointers (resize arrows,
busy) stay your normal ones. It is one still picture, so it
never flickers and Hyprland can hide it while you type. When you stop moving, the dots of the
wallpaper around it breathe and glow where the wallpaper shows. Off, your normal pointer comes back.

The Ping tile sets how often the wallpaper's dots breathe around a resting pointer:
every 5, 7 or 10 seconds for as long as you leave it, or off.

The Pointer color tile sets its color: Match follows whichever dot color you pick, or step through
the colors for the pointer alone. From the command line: `setCursorColor teal` or
`setCursorColor match`.

It works through `bin/dot-cursor.py`, which runs only while the switch is on. It writes one small
cursor theme into your icon folder (`~/.local/share/icons/DotMatrice-Cursor-rest`), asks Hyprland
to use it, and then just waits; it never polls. Turning it off, reloading the shell, or stopping the helper puts
the default pointer back.

## Performance

It redraws at 30 fps only while the mouse is moving and for a moment after (and for about four
seconds of pulse when the dot pointer is on), then holds a still frame. The cursor position comes from Hyprland's own socket, so no process is spawned per frame.

## Works with OmaFade

The current dot color is written to `$XDG_RUNTIME_DIR/dot-matrice-color` (your private,
per-session runtime folder; empty under other themes). [OmaFade](https://github.com/labrat-0/omarchy-omafade)
reads it so its popup's dot backdrop matches your desktop, and other widgets are welcome to read it
too. Besides that file, the plugin writes only the dot pointer's cursor theme (see
[Dot pointer](#dot-pointer)) and its own settings in its bar entry.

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
