#!/usr/bin/env python3
"""Dot Matrice pointer: a small black hole. A fine grid of dots parts around a dark void, the
way the wallpaper's dots part around a resting pointer, with a tiny crosshair in the middle to
aim with. The void shows on light pages, the lit dots on dark ones.

  dot-cursor.py run [rrggbb]   show the pointer (white dots unless a color is given) until
                               SIGTERM, which puts the default pointer back

It writes one cursor theme into the user's icon folder (DotMatrice-Cursor-rest), asks Hyprland
to use it, and then just waits. It never polls, and never switches pointers while it runs, so
Hyprland can keep the pointer hidden while you type.
"""
import math, os, re, signal, struct, subprocess, sys, threading

DEFAULT_COLOR = "f4f4f5"           # white
VOID = (6, 6, 8)                    # the black hole
RIM = (16, 16, 20)                  # the dark edge around every dot
SIZES = (24, 32, 40, 48, 64, 80)    # cursor sizes written into the theme (64 and up for scaled screens)
SET_SIZE = "40"                     # size asked of Hyprland
THEME = "DotMatrice-Cursor"
VERSION = "7"


def icons_dir():
    base = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(base, "icons")


def field(size):
    """(x, y, brightness, radius): the grid, parted around the void, fading at the edges."""
    c = size / 2.0
    pitch = size * 0.1
    void = size * 0.2            # the void's radius
    reach = size * 0.33           # grid points closer than this are pushed out to the void's edge
    edge = size * 0.45            # the grid fades out by here
    r = max(0.55, size * 0.022)
    out = []
    n = int(edge / pitch) + 2
    for gy in range(-n, n + 1):
        for gx in range(-n, n + 1):
            x, y = gx * pitch, gy * pitch
            d = math.hypot(x, y)
            if d < 1e-6:
                continue
            if d < reach:   # pushed out: the inside of the grid is squeezed into a ring at the edge
                nd = void + (reach - void) * (d / reach) ** 0.6
                x, y, d = x / d * nd, y / d * nd, nd
            if d > edge:
                continue
            near = max(0.0, 1 - (d - void) / (edge - void))   # brighter close to the void
            fade = min(1.0, (edge - d) / (pitch * 1.5))       # soft outer edge
            out.append((c + x, c + y, (0.25 + 0.75 * near ** 1.5) * fade, r * (0.8 + 0.5 * near)))
    # The crosshair in the void: a center dot and four tiny ones, for aiming.
    k = size * 0.075
    out.append((c, c, 1.0, max(0.6, size * 0.028)))
    for dx, dy in ((k, 0), (-k, 0), (0, k), (0, -k)):
        out.append((c + dx, c + dy, 0.8, max(0.45, size * 0.018)))
    return out, void


def render(size, color):
    dots, void = field(size)
    c = size / 2.0
    # Layers per pixel: the void, then each dot's dark rim, then the dot.
    void_a = [[0.0] * size for _ in range(size)]
    rim_a = [[0.0] * size for _ in range(size)]
    ink_a = [[0.0] * size for _ in range(size)]
    for py in range(size):
        for px in range(size):
            d = math.hypot(px + 0.5 - c, py + 0.5 - c)
            void_a[py][px] = 0.9 * max(0.0, min(1.0, (void + 1.2 - d) / 2.4))
    rim = max(0.8, size * 0.025)
    for cx, cy, w, r in dots:
        x0, x1 = int(cx - r - rim - 1), int(cx + r + rim + 2)
        y0, y1 = int(cy - r - rim - 1), int(cy + r + rim + 2)
        for py in range(max(0, y0), min(size, y1)):
            for px in range(max(0, x0), min(size, x1)):
                inner = outer = 0
                for sy in (0.25, 0.75):
                    for sx in (0.25, 0.75):
                        dd = (px + sx - cx) ** 2 + (py + sy - cy) ** 2
                        inner += dd <= r * r
                        outer += dd <= (r + rim) ** 2
                ink_a[py][px] = max(ink_a[py][px], inner / 4 * w)
                rim_a[py][px] = max(rim_a[py][px], outer / 4 * w * w * 0.85)
    rows = []
    for py in range(size):
        row = []
        for px in range(size):
            # Void, then rim, then ink, each over what is below it.
            rgb, a = (0.0, 0.0, 0.0), 0.0
            for col, la in ((VOID, void_a[py][px]), (RIM, rim_a[py][px]), (color, ink_a[py][px])):
                if la <= 0:
                    continue
                na = la + a * (1 - la)
                rgb = tuple((col[i] * la + rgb[i] * a * (1 - la)) / na for i in range(3))
                a = na
            row.append(rgb + (a,))
        rows.append(row)
    return rows


def image(size, rows, hot):
    head = struct.pack("<IIIIIIIII", 36, 0xFFFD0002, size, 1, size, size, hot, hot, 0)
    px = bytearray()
    for row in rows:
        for (r, g, b, a) in row:
            A = int(round(a * 255))
            px += struct.pack("<I", (A << 24) | (int(round(r * a)) << 16) | (int(round(g * a)) << 8) | int(round(b * a)))
    return head + bytes(px)


def write_cursor(path, images):
    blobs = [(s, image(s, rows, s // 2)) for s, rows in images]
    offset = 16 + 12 * len(blobs)
    toc, body = b"", b""
    for s, data in blobs:
        toc += struct.pack("<III", 0xFFFD0002, s, offset)
        body += data
        offset += len(data)
    with open(path, "wb") as f:
        f.write(b"Xcur" + struct.pack("<III", 16, 0x00010000, len(blobs)) + toc + body)


def generate(hexcolor):
    theme_dir = os.path.join(icons_dir(), f"{THEME}-rest")
    index = os.path.join(theme_dir, "index.theme")
    stamp = f"Version={VERSION}-{hexcolor}"
    if os.path.exists(index) and stamp in open(index).read():
        return
    color = tuple(int(hexcolor[i:i + 2], 16) for i in (0, 2, 4))
    os.makedirs(os.path.join(theme_dir, "cursors"), exist_ok=True)
    images = [(s, render(s, color)) for s in SIZES]
    for shape in ("default", "pointer", "text"):
        write_cursor(os.path.join(theme_dir, "cursors", shape), images)
    with open(index, "w") as f:
        f.write(f"[Icon Theme]\nName={THEME}-rest\nComment=Dot Matrice pointer\n{stamp}\n")


def setcursor(name, size):
    subprocess.run(["hyprctl", "setcursor", name, size],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def run(hexcolor):
    generate(hexcolor)
    done = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: done.set())
    signal.signal(signal.SIGINT, lambda *_: done.set())
    setcursor(f"{THEME}-rest", SET_SIZE)
    try:
        while not done.wait(3600):
            pass
    finally:
        setcursor("default", "24")


if __name__ == "__main__":
    argv = sys.argv[1:]
    color = argv[1].lower() if len(argv) == 2 else DEFAULT_COLOR
    if argv[:1] == ["run"] and len(argv) <= 2 and re.fullmatch(r"[0-9a-f]{6}", color):
        run(color)
    else:
        print(__doc__, file=sys.stderr)
        sys.exit(2)
