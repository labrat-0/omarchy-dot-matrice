#!/usr/bin/env python3
"""Dot Matrice pointer: a white block of dots with a small crosshair. While the
pointer is still, a ring of dots pulses around it so it is easy to find.

  dot-cursor.py run [rrggbb]   keep the dot pointer on (white unless a color is given) until
                               SIGTERM, which restores the default pointer

It writes its cursor theme into the user's icon folder once (DotMatrice-Cursor-*),
then only asks Hyprland for the pointer position and changes the cursor when needed.
"""
import json, math, os, re, signal, socket, struct, subprocess, sys, time

DEFAULT_COLOR = "f4f4f5"           # white
SIZES = (24, 32, 48)                # cursor sizes written into the theme
SET_SIZE = "32"                     # size asked of Hyprland
THEME = "DotMatrice-Cursor"
VERSION = "2"
PULSES = (0.30, 0.42, 0.54, 0.66)   # ring radius, as a share of the cursor size
STILL_TICKS = 6                     # 6 x 0.25 s without movement before the pulse
TICK = 0.25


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


def ring(size, share, weight):
    c = (size - 1) / 2.0
    radius = share * size
    n = max(24, int(2 * 3.14159 * radius / 1.6))
    r = max(0.45, size * 0.018)
    return [(c + math.cos(2 * math.pi * k / n) * radius,
             c + math.sin(2 * math.pi * k / n) * radius, weight, r) for k in range(n)]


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
    rest_index = os.path.join(root, f"{THEME}-rest", "index.theme")
    stamp = f"Version={VERSION}-{hexcolor}"
    if os.path.exists(rest_index) and stamp in open(rest_index).read():
        return
    color = tuple(int(hexcolor[i:i + 2], 16) for i in (0, 2, 4))
    frames = {"rest": lambda s: block(s) + crosshair(s)}
    for i, share in enumerate(PULSES):
        weight = max(0.12, 0.5 - 0.1 * i)
        frames[f"pulse{i}"] = (lambda s, sh=share, w=weight: block(s) + crosshair(s) + ring(s, sh, w))
    for name, make in frames.items():
        theme_dir = os.path.join(root, f"{THEME}-{name}")
        os.makedirs(os.path.join(theme_dir, "cursors"), exist_ok=True)
        chunks = [(s, frame(s, make(s), color)) for s in SIZES]
        for shape in ("default", "pointer", "text"):
            write_theme(os.path.join(theme_dir, "cursors", shape), chunks)
        with open(os.path.join(theme_dir, "index.theme"), "w") as f:
            f.write(f"[Icon Theme]\nName={THEME}-{name}\nComment=Dot Matrice pointer\n{stamp}\n")


def cursorpos():
    runtime = os.environ["XDG_RUNTIME_DIR"]
    sig = os.environ["HYPRLAND_INSTANCE_SIGNATURE"]
    path = os.path.join(runtime, "hypr", sig, ".socket.sock")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(1.0)
        s.connect(path)
        s.sendall(b"j/cursorpos")
        data = b""
        while True:
            chunk = s.recv(4096)
            if not chunk:
                break
            data += chunk
    d = json.loads(data.decode())
    return (d["x"], d["y"])


def setcursor(name, size):
    subprocess.run(["hyprctl", "setcursor", name, size],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def run(hexcolor):
    generate(hexcolor)
    stop = False

    def halt(*_):
        nonlocal stop
        stop = True

    signal.signal(signal.SIGTERM, halt)
    signal.signal(signal.SIGINT, halt)
    last, still, step, mode = None, 0, 0, None
    try:
        while not stop:
            try:
                pos = cursorpos()
            except (OSError, ValueError, KeyError):
                pos = last
            if pos != last:
                last, still = pos, 0
                if mode != "rest":
                    setcursor(f"{THEME}-rest", SET_SIZE)
                    mode = "rest"
            else:
                still += 1
                if still >= STILL_TICKS:
                    setcursor(f"{THEME}-pulse{step}", SET_SIZE)
                    mode = "pulse"
                    step = (step + 1) % len(PULSES)
            time.sleep(TICK)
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
