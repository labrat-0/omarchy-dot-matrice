<div align="center">

<a href="https://ratlabs.tech"><img src="https://raw.githubusercontent.com/labrat-0/omarchy-dot-matrice/main/.github/ratlabs-banner.svg?v=202612050800" alt="RatLabs · Dot Matrice" width="100%"></a>

![qml](https://img.shields.io/badge/qml-quickshell-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b&logo=qt&logoColor=7aa2f7)
![omarchy](https://img.shields.io/badge/omarchy-live_wallpaper-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b)
![license](https://img.shields.io/badge/license-MIT-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b)
[![ratlabs](https://img.shields.io/badge/ratlabs-lab-24283b?style=for-the-badge&labelColor=1a1b26&color=24283b)](https://ratlabs.tech)

</div>

# Dot Matrice

A live wallpaper for the [Dot Matrice](https://github.com/labrat-0/omarchy-dot-matrice-theme) Omarchy theme.

A still, straight grid of soft dots covers the desktop. Move the mouse and the dots near the
cursor glow and step aside, then settle back. Rest the pointer for a moment and the dots around
it bloom into the theme's colour. Nothing moves on its own.

![Dot Matrice: the dots part around the cursor](demo.webp)

[Watch the full-quality clip (demo.mp4)](demo.mp4)

## Install

The plugin draws the wallpaper; the theme supplies the colours and picks the dot colour.
Install both:

```bash
omarchy theme install https://github.com/labrat-0/omarchy-dot-matrice-theme
omarchy plugin add https://github.com/labrat-0/omarchy-dot-matrice.git --enable
omarchy theme set "Dot Matrice"
```

The wallpaper shows only while Dot Matrice is the active theme. Switch to any other theme and it
gets out of the way; your normal background comes back.

## Dot colours

Each of the theme's backgrounds is a still frame of the grid in one colour: white, ice blue, sage,
amber, soft violet, purple, rose, teal, mint, coral and steel. Pick one with the background
switcher (`Super + Ctrl + W`) and the live dots take that colour. Backgrounds you add yourself
keep the dots white unless their file name ends in one of those colour names
(for example `12-rose.jpg`).

## Performance

It redraws at 30 fps only while the mouse is moving and for a moment after, then holds a still
frame. The cursor position comes from Hyprland's own socket, so no process is spawned per frame.

## Works with OmaFade

The current dot colour is written to `$XDG_RUNTIME_DIR/dot-matrice-color` (your private,
per-session runtime folder; empty under other themes). It is the only file the plugin writes. [OmaFade](https://github.com/labrat-0/omarchy-omafade) reads it so its popup's dot
backdrop matches your desktop. Other widgets are welcome to read it too.

## Troubleshooting

```bash
omarchy-shell io.github.labrat-0.dot-matrice status
```

shows whether the theme is detected, the current background and dot colour.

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
