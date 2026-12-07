<div align="center">

<a href="https://ratlabs.tech"><img src="https://raw.githubusercontent.com/labrat-0/omarchy-dot-matrice/main/.github/ratlabs-banner.svg?v=202612050800" alt="RatLabs · Dot Matrice" width="100%"></a>

![qml](https://img.shields.io/badge/qml-quickshell-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b&logo=qt&logoColor=7aa2f7)
![omarchy](https://img.shields.io/badge/omarchy-live_wallpaper-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b)
![license](https://img.shields.io/badge/license-MIT-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b)
[![ratlabs](https://img.shields.io/badge/ratlabs-lab-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b)](https://ratlabs.tech)

</div>

# OmaDots

A live dot-grid wallpaper for the [Dot Matrice](https://github.com/labrat-0/omarchy-dot-matrice-theme)
Omarchy theme, with a pointer made of dots and one small panel of dot tiles for the whole look:
colors, spacing, grid patterns, the pointer, window borders and, with
[OmaFade](https://github.com/labrat-0/omarchy-omafade), see-through windows.

<p align="center"><img src="in-action.webp" alt="OmaDots: a slim trail of lit dots follows the pointer across the grid, then the color changes from teal to purple to amber and the grid turns from square to honeycomb to diamond" width="760"></p>

[Watch the clip (in-action.mp4)](in-action.mp4)

A still grid of soft dots covers the desktop. Move the mouse and the dots near the pointer step
aside, and a slim streak of lit dots trails behind it and fades like smoke. Rest the pointer and
the dots around it bloom into the theme's color and breathe now and then, so you can find it.
Otherwise nothing moves and nothing redraws.

## Install

The plugin draws the wallpaper; the theme supplies the colors. Install both:

```bash
omarchy theme install https://github.com/labrat-0/omarchy-dot-matrice-theme
omarchy plugin add https://github.com/labrat-0/omarchy-dot-matrice.git --enable
omarchy theme set "Dot Matrice"
```

For window opacity in the panel, add OmaFade too (optional):

```bash
omarchy plugin add https://github.com/labrat-0/omarchy-omafade.git --enable
```

The wallpaper shows only while Dot Matrice is the active theme. Switch to any other theme and it
gets out of the way: your normal background and window border come back.

## The panel

Click the OmaDots mark in the bar, a round halftone dot in your current color.

<p align="center"><img src="panel-demo.webp" alt="The OmaDots panel: twelve dot tiles with one-word labels; stepping the color, spacing, pattern and glow rebuilds the pictures dot by dot while the wallpaper changes with them" width="420"></p>

[Watch the panel clip (panel-demo.mp4)](panel-demo.mp4)

Twelve tiles, each a small dot picture with a one-word label. Click a tile to step it to its next
value, right-click to step back, or scroll over it. The picture changes to show the value, the
dots under it show which step you are on, and hovering a tile names it and its value at the
bottom. The wallpaper changes the moment you click.

| Tile | What it sets | Steps |
|---|---|---|
| COLOR | the dot color, and the theme background with it | 18 colors |
| SPACING | how far apart the dots are (dot size follows) | fine, normal, wide |
| BRIGHT | the whole wallpaper, like a backlight | 20% to 100% |
| SHAPE | round or square dots, on the wallpaper and the panel | round, square |
| PATTERN | the grid layout | square, honeycomb, diamond |
| SPACES | a different dot color on every workspace | off, on |
| POINTER | the dot pointer | off, on |
| PTR COLOR | the pointer's own color | match the dots, or any color |
| GLOW | how bright the trail and the ping glow | off, 25% to 100% |
| PING | how often a resting pointer breathes the dots around it | off, 5, 7 or 10 s |
| BORDER | the window border | line, dots, none |
| OPACITY | one rule for every window, new ones too (needs OmaFade) | 100% down to 50% |

The lit dots glow, a change rebuilds the picture dot by dot, and a slow dot-wave field in your
dot color moves behind the tiles while the panel is open.

The panel works on this plugin's wallpaper service directly, through the shell, and reaches
OmaFade through its command target, with a deadline on every command. It saves its settings in
its own bar entry in `~/.config/omarchy/shell.json` a few seconds after the last click, or when it
closes, and gives them back to the wallpaper when the shell starts. It uses no network.

## Grid patterns

<p align="center"><img src="patterns.png" alt="The three grid patterns side by side: square, honeycomb and diamond" width="760"></p>

Square is the plain grid. Honeycomb shifts every other row by half a step and packs the rows a
little closer. Diamond turns the grid 45 degrees. The dots stay the same distance apart in all
three, so spacing, the trail, the ping and the dot border work the same in each.

## Dot colors

Each of the theme's backgrounds is a still frame of the grid in one color: white, ice blue, sage,
amber, soft violet, purple, rose, teal, mint, coral, steel, red, sand, dusk blue, butter, cobalt,
orchid and ash. Pick one in the panel or with the background switcher (`Super + Ctrl + W`) and the
live dots take that color. A color picked in the panel shows at once; the background follows a
moment later. Backgrounds you add yourself keep the dots white unless their file name ends in one
of those color names (for example `12-rose.jpg`).

## Dot pointer

The POINTER tile turns your pointer into dots: a crosshair of dots around one precise center dot,
a slim beam of dots over text, and the crosshair with a ring of dots over links. Every dot has a
thin dark rim, so it shows on white pages as well as dark ones. Other pointers (resize arrows,
busy) stay your normal ones. It is one still picture, so it never flickers, and Hyprland can hide
it while you type.

When you stop moving, the wallpaper's dots around the pointer breathe and glow, every 5, 7 or 10
seconds as the PING tile says. It is skipped while a window covers the pointer, where the
wallpaper could not show it anyway.

It works through `bin/dot-cursor.py`, which runs only while the switch is on. It writes one small
cursor theme into your icon folder (`~/.local/share/icons/DotMatrice-Cursor-rest`), through
directory descriptors that never follow a link, asks Hyprland to use it, and then just waits; it
never polls. Turning it off, or the shell stopping for any reason, puts the default pointer back.

## Window borders

The BORDER tile picks the border: LINE (Hyprland's own), DOTS, or NONE.

DOTS replaces the window border with one made of dots: the single row of grid dots just outside the
focused window lights up in the dot color and follows the window as it moves and resizes. It stays
clear of the bar, so no dots sit behind its text; instead DOTS opens a top gap just tall enough for
one row of dots (it grows with the spacing), so the border shows above the window too. Fullscreen
windows and empty desktops show none.

Hyprland's own border and top gap are set by the wallpaper: the border width goes to 0 for DOTS
and NONE, the top gap opens for DOTS, and both go back to what your theme sets for LINE. They are
always set, never toggled, so they cannot fall out of step, and they come back on their own when
you switch to another theme. The theme's own values are noted in `$XDG_RUNTIME_DIR/dot-matrice-native`
so a restarted shell still knows them.

## Command line

Everything in the panel except opacity can be changed live from the command line:

```bash
omarchy-shell io.github.labrat-0.dot-matrice settings          # everything, as JSON
omarchy-shell io.github.labrat-0.dot-matrice setColor teal      # also switches the theme background
omarchy-shell io.github.labrat-0.dot-matrice setDensity wide    # fine, normal, wide
omarchy-shell io.github.labrat-0.dot-matrice setPattern honeycomb   # square, honeycomb, diamond
omarchy-shell io.github.labrat-0.dot-matrice setShape block     # round, block
omarchy-shell io.github.labrat-0.dot-matrice setBrightness 0.8  # 0.2 to 1
omarchy-shell io.github.labrat-0.dot-matrice setGlowStrength 1.25   # 0 (off), 0.5 to 1.5
omarchy-shell io.github.labrat-0.dot-matrice setWorkspaceColors on
omarchy-shell io.github.labrat-0.dot-matrice setCursor on
omarchy-shell io.github.labrat-0.dot-matrice setCursorColor match   # or a color name
omarchy-shell io.github.labrat-0.dot-matrice setPing 7          # off, 5, 7, 10
omarchy-shell io.github.labrat-0.dot-matrice setBorder dots     # line, dots, none
```

Out-of-range values are clamped and anything else is ignored. Values set here last until the
shell restarts; the panel keeps the saved copy.

## Performance

Nothing ticks while the desktop is still. The wallpaper redraws at 30 fps while the mouse moves and
for a moment after, and at 20 fps during a ping, then holds a still frame. The pointer position
comes from Hyprland's own socket (30 times a second while it moves, 10 while it rests), so no
process is spawned for it, and the panel's tiles cost nothing while it is closed.

## Works with OmaFade

The current dot color is written to `$XDG_RUNTIME_DIR/dot-matrice-color` (your private,
per-session runtime folder; empty under other themes). [OmaFade](https://github.com/labrat-0/omarchy-omafade)
reads it so its popup's dot backdrop matches your desktop, and other widgets are welcome to read it
too. Besides that file, the plugin writes only `dot-matrice-native` next to it (your theme's border
and gap, see [Window borders](#window-borders)), the dot pointer's cursor theme, and its own settings
in its bar entry.

## Troubleshooting

```bash
omarchy-shell io.github.labrat-0.dot-matrice status
```

shows whether the theme is detected, the current background and dot color. If the wallpaper
service reloads on its own (for example after editing its files) while the panel keeps running,
saved settings come back on the next shell restart (`omarchy restart shell`).

The shaders are built from `shaders/*.frag`; `shaders/BUILD.md` has the exact command, and
`tools/check-shader.sh` rebuilds each one and checks it matches the committed copy.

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
