#!/usr/bin/env python3
"""Dot Matrice pointer: a block of dots with a small crosshair.

  dot-cursor.py run [rrggbb]   show the dot pointer (white unless a color is given) until
                               SIGTERM, which puts the default pointer back

It writes one cursor theme into the user's icon folder (DotMatrice-Cursor-rest), asks Hyprland
to use it, and then just waits. The pulse that helps you find a resting pointer is drawn by
the wallpaper, not here.
"""
import os, re, signal, struct, subprocess, sys, threading

DEFAULT_COLOR = "f4f4f5"           # white
SIZES = (24, 32, 48)                # cursor sizes written into the theme
SET_SIZE = "32"                     # size asked of Hyprland
THEME = "DotMatrice-Cursor"
VERSION = "3"


def icons_dir():
    base = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(base, "icons")


def block(size):
    c = (size - 1) / 2.0
    sp = size * 0.075
    r = max(0.9, size * 0.04)
    return [(c + gx * sp, c + gy * sp, 1.0, r) for gy in (-1, 0, 1) for gx in (-1, 0, 1)]


def crosshair(size):
    """Dots in a small plus through the block (the block is the center)."""
    c = (size - 1) / 2.0
    sp = size * 0.075
    r = max(0.6, size * 0.028)
    pts, k = [], 2
    while k * sp / size <= 0.34:
        d = k * sp
        pts += [(c + d, c, 0.8, r), (c - d, c, 0.8, r), (c, c + d, 0.8, r), (c, c - d, 0.8, r)]
        k += 1
    return pts


def frame(size, centers, color):
    rows = [[(0, 0, 0, 0)] * size for _ in range(size)]
    for py in range(size):
        for px in range(size):
            best = 0.0
            for cx, cy, w, r in centers:
                if abs(px + 0.5 - cx) > r + 1.5 or abs(py + 0.5 - cy) > r + 1.5:
                    continue
                hits = 0
                for sy in (0.25, 0.75):
                    for sx in (0.25, 0.75):
                        if (px + sx - cx) ** 2 + (py + sy - cy) ** 2 <= r * r:
                            hits += 1
                if hits:
                    best = max(best, w * hits / 4.0)
            if best:
                rows[py][px] = (*color, min(1.0, best))
    return rows


def xcursor(size, rows, hot):
    head = struct.pack("<IIIIIIIII", 36, 0xFFFD0002, size, 1, size, size, hot, hot, 0)
    px = bytearray()
    for row in rows:
        for (r, g, b, a) in row:
            A = int(round(a * 255))
            px += struct.pack("<I", (A << 24) | (int(round(r * a)) << 16) | (int(round(g * a)) << 8) | int(round(b * a)))
    return head + bytes(px)


def write_theme(path, chunks):
    """chunks: list of (size, rows). Writes one Xcursor file (the same for every shape)."""
    blobs = [(s, xcursor(s, rows, s // 2)) for s, rows in chunks]
    offset = 16 + 12 * len(blobs)
    toc, body = b"", b""
    for s, data in blobs:
        toc += struct.pack("<III", 0xFFFD0002, s, offset)
        body += data
        offset += len(data)
    with open(path, "wb") as f:
        f.write(b"Xcur" + struct.pack("<III", 16, 0x00010000, len(blobs)) + toc + body)


def generate(hexcolor):
    root = icons_dir()
    theme_dir = os.path.join(root, f"{THEME}-rest")
    index = os.path.join(theme_dir, "index.theme")
    stamp = f"Version={VERSION}-{hexcolor}"
    if os.path.exists(index) and stamp in open(index).read():
        return
    color = tuple(int(hexcolor[i:i + 2], 16) for i in (0, 2, 4))
    os.makedirs(os.path.join(theme_dir, "cursors"), exist_ok=True)
    chunks = [(s, frame(s, block(s) + crosshair(s), color)) for s in SIZES]
    for shape in ("default", "pointer", "text"):
        write_theme(os.path.join(theme_dir, "cursors", shape), chunks)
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
