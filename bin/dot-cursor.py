#!/usr/bin/env python3
"""Dot Matrice pointer: a block of dots with a small crosshair, each dot with a dark rim so
it shows on light and dark pages alike.

  dot-cursor.py run [rrggbb]   show the dot pointer (white unless a color is given) until
                               SIGTERM or the end of its input, then put the default back

While it runs it reads lines on its input: "ping" switches to the twinkling pointer (its dots
and a few sparks around it twinkle, so you can find a resting pointer over any window), and
"rest" switches back. The wallpaper sends them when the pointer stops and moves again.

It writes two cursor themes into the user's icon folder (DotMatrice-Cursor-rest and
DotMatrice-Cursor-ping) and asks Hyprland to use them. It never polls.
"""
import math, os, re, signal, struct, subprocess, sys, threading

DEFAULT_COLOR = "f4f4f5"           # white
RIM = (16, 16, 20)                  # the dark rim around every dot
SIZES = (24, 32, 40, 48)            # cursor sizes written into the themes
SET_SIZE = "40"                     # size asked of Hyprland
THEME = "DotMatrice-Cursor"
VERSION = "5"
FRAMES = 12                         # twinkle frames
FRAME_MS = 90


def icons_dir():
    base = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(base, "icons")


def hash01(*v):
    """A fixed pseudo-random number in 0..1 for a dot, so every dot keeps its own rhythm."""
    x = math.sin(sum(a * b for a, b in zip(v, (12.9898, 78.233, 37.719)))) * 43758.5453
    return x - math.floor(x)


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


def sparks(size):
    """Spark dots in a loose ring around the pointer, lit only in the twinkle."""
    c = (size - 1) / 2.0
    r = max(0.6, size * 0.03)
    out = []
    for i in range(10):
        a = i / 10 * 2 * math.pi + hash01(i, 3) * 0.5
        d = size * (0.36 + 0.08 * hash01(i, 7))
        out.append((c + math.cos(a) * d, c + math.sin(a) * d, 0.0, r, ("s", i)))
    return out


def twinkle(dot_id, t):
    """0..1: how lit a dot is at time t (0..1 around the loop), each on its own phase."""
    ph = hash01(sum(ord(ch) * (n + 1) for n, ch in enumerate(repr(dot_id))) % 997, 11)
    v = 0.5 + 0.5 * math.sin(2 * math.pi * (t + ph))
    return max(0.0, min(1.0, (v - 0.55) / 0.4))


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
    stamp = f"Version={VERSION}-{hexcolor}"
    ready = True
    for kind in ("rest", "ping"):
        index = os.path.join(icons_dir(), f"{THEME}-{kind}", "index.theme")
        ready = ready and os.path.exists(index) and stamp in open(index).read()
    if ready:
        return
    color = tuple(int(hexcolor[i:i + 2], 16) for i in (0, 2, 4))
    write_theme(f"{THEME}-rest", hexcolor, [(s, render(s, dots(s), color), 0) for s in SIZES])
    frames = []
    for s in SIZES:
        for f in range(FRAMES):
            t = f / FRAMES
            lit = [(x, y, min(1.0, w * (0.8 + 0.4 * twinkle(i, t))), r, i) for x, y, w, r, i in dots(s)]
            lit += [(x, y, twinkle(i, t), r, i) for x, y, _, r, i in sparks(s)]
            frames.append((s, render(s, lit, color), FRAME_MS))
    write_theme(f"{THEME}-ping", hexcolor, frames)


def setcursor(name, size):
    subprocess.run(["hyprctl", "setcursor", name, size],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def run(hexcolor):
    generate(hexcolor)
    done = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: done.set())
    signal.signal(signal.SIGINT, lambda *_: done.set())

    def listen():
        shown = "rest"
        for line in sys.stdin:
            want = line.strip()
            if want in ("ping", "rest") and want != shown:
                shown = want
                setcursor(f"{THEME}-{want}", SET_SIZE)
        done.set()   # the wallpaper went away

    setcursor(f"{THEME}-rest", SET_SIZE)
    threading.Thread(target=listen, daemon=True).start()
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
