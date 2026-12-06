#!/usr/bin/env python3
"""Dot Matrice pointer: a block of dots with a small crosshair, each dot with a dark rim so
it shows on light and dark pages alike.

  dot-cursor.py run [rrggbb]   show the dot pointer (white unless a color is given) until
                               SIGTERM, which puts the default pointer back

It writes one cursor theme into the user's icon folder (DotMatrice-Cursor-rest), asks Hyprland
to use it, and then just waits. It never polls, and never switches pointers while it runs, so
Hyprland can keep the pointer hidden while you type.
"""
import os, re, signal, struct, subprocess, sys, threading

DEFAULT_COLOR = "f4f4f5"           # white
RIM = (16, 16, 20)                  # the dark rim around every dot
SIZES = (24, 32, 40, 48, 64, 80)    # cursor sizes written into the theme (64 and up for scaled screens)
SET_SIZE = "28"                     # size asked of Hyprland
THEME = "DotMatrice-Cursor"
VERSION = "8"


def icons_dir():
    base = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(base, "icons")


def dots(size):
    """(x, y, brightness, radius, id) for the block and the crosshair arms."""
    c = (size - 1) / 2.0
    sp = size * 0.075
    out = []
    r = max(0.9, size * 0.04)
    for gy in (-1, 0, 1):
        for gx in (-1, 0, 1):
            out.append((c + gx * sp, c + gy * sp, 1.0, r, (gx, gy)))
    ar, k = max(0.6, size * 0.028), 2
    while k * sp / size <= 0.34:
        d = k * sp
        for i, (dx, dy) in enumerate(((d, 0), (-d, 0), (0, d), (0, -d))):
            out.append((c + dx, c + dy, 0.85, ar, (k, i)))
        k += 1
    return out


def coverage(px, py, cx, cy, r):
    hits = 0
    for sy in (0.25, 0.75):
        for sx in (0.25, 0.75):
            if (px + sx - cx) ** 2 + (py + sy - cy) ** 2 <= r * r:
                hits += 1
    return hits / 4.0


def render(size, centers, color):
    """Each dot over a dark rim one pixel wider."""
    rim = max(1.0, size * 0.035)
    rows = []
    for py in range(size):
        row = []
        for px in range(size):
            ink, edge = 0.0, 0.0
            for cx, cy, w, r, _ in centers:
                if w <= 0 or abs(px + 0.5 - cx) > r + rim + 1 or abs(py + 0.5 - cy) > r + rim + 1:
                    continue
                edge = max(edge, coverage(px, py, cx, cy, r + rim) * min(1.0, w * 2.5))
                ink = max(ink, coverage(px, py, cx, cy, r) * w)
            # Dot over rim: the color where the dot is, the dark rim around it.
            a = min(1.0, ink + edge * 0.85 * (1 - ink))
            if a <= 0:
                row.append((0, 0, 0, 0))
                continue
            mix = ink / a if a else 0
            row.append(tuple(RIM[i] * (1 - mix) + color[i] * mix for i in range(3)) + (a,))
        rows.append(row)
    return rows


def image(size, rows, hot, delay):
    head = struct.pack("<IIIIIIIII", 36, 0xFFFD0002, size, 1, size, size, hot, hot, delay)
    px = bytearray()
    for row in rows:
        for (r, g, b, a) in row:
            A = int(round(a * 255))
            px += struct.pack("<I", (A << 24) | (int(round(r * a)) << 16) | (int(round(g * a)) << 8) | int(round(b * a)))
    return head + bytes(px)


def write_cursor(path, images):
    """images: list of (size, rows, delay). One Xcursor file; several images of a size animate."""
    blobs = [(s, image(s, rows, s // 2, delay)) for s, rows, delay in images]
    offset = 16 + 12 * len(blobs)
    toc, body = b"", b""
    for s, data in blobs:
        toc += struct.pack("<III", 0xFFFD0002, s, offset)
        body += data
        offset += len(data)
    with open(path, "wb") as f:
        f.write(b"Xcur" + struct.pack("<III", 16, 0x00010000, len(blobs)) + toc + body)


def write_theme(name, hexcolor, images):
    theme_dir = os.path.join(icons_dir(), name)
    os.makedirs(os.path.join(theme_dir, "cursors"), exist_ok=True)
    for shape in ("default", "pointer", "text"):
        write_cursor(os.path.join(theme_dir, "cursors", shape), images)
    with open(os.path.join(theme_dir, "index.theme"), "w") as f:
        f.write(f"[Icon Theme]\nName={name}\nComment=Dot Matrice pointer\nVersion={VERSION}-{hexcolor}\n")


def generate(hexcolor):
    index = os.path.join(icons_dir(), f"{THEME}-rest", "index.theme")
    if os.path.exists(index) and f"Version={VERSION}-{hexcolor}" in open(index).read():
        return
    color = tuple(int(hexcolor[i:i + 2], 16) for i in (0, 2, 4))
    write_theme(f"{THEME}-rest", hexcolor, [(s, render(s, dots(s), color), 0) for s in SIZES])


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
