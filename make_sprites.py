#!/usr/bin/env python3
"""Generate the sprites from 16x16 character maps (stdlib only)."""
import struct, zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent
OUT = ROOT / "sprites"
SCALE = 4
PALETTE = {
    ".": (0, 0, 0, 0),
    "O": (217, 119, 87, 255),   # body
    "K": (43, 26, 23, 255),     # eyes
    "M": (90, 58, 44, 255),     # lantern metal
    "D": (166, 128, 72, 255),   # lantern glass, off
    "Y": (255, 201, 77, 255),   # lantern glow
    "W": (255, 246, 214, 255),  # lantern core / eye whites
}
E = ["." * 16]

def lantern(glass, rows):
    """Fill the lantern (the G columns) of a character map with three glass rows."""
    glass = iter(glass)
    return [r.replace("GGG", next(glass)) if "GGG" in r else r for r in rows]


OFF = ["DDD", "DDD", "DDD"]
LIT = ["YYY", "YWY", "YYY"]
BRIGHT = ["YWY", "WWW", "YWY"]

AWAKE = E * 7 + [
    "...OOOOOOOOO....",
    "...OOOOOOOOOOOO.",
    "OOOOOKOOOKOOOOO.",
    "OOOOOKOOOKOO.MMM",
    "...OOOOOOOOO.GGG",
    "...OOOOOOOOO.GGG",
    "...OOOOOOOOO.GGG",
    "...O.O...O.O.MMM",
    "...O.O...O.O....",
]
BLINK = E * 7 + [
    "...OOOOOOOOO....",
    "...OOOOOOOOOOOO.",
    "OOOOOOOOOOOOOOO.",
    "OOOOKKOOOKKO.MMM",
    "...OOOOOOOOO.GGG",
    "...OOOOOOOOO.GGG",
    "...OOOOOOOOO.GGG",
    "...O.O...O.O.MMM",
    "...O.O...O.O....",
]
ASLEEP = E * 8 + [
    "...OOOOOOOOO....",
    "...OOOOOOOOOOOO.",
    "...OOOOOOOOOOOO.",
    "OOOOKKOOOKKO.MMM",
    "OOOOOOOOOOOO.GGG",
    "...OOOOOOOOO.GGG",
    "...OOOOOOOOO.GGG",
    "...O.O...O.O.MMM",
]
WAITING = E * 7 + [
    "...OOOOOOOOO....",
    "...OKWOOOKWOOOO.",
    "OOOOKKOOOKKOOOO.",
    "OOOOOOOOOOOO.MMM",
    "...OOOOKOOOO.GGG",
    "...OOOOOOOOO.GGG",
    "...OOOOOOOOO.GGG",
    "...O.O...O.O.MMM",
    "...O.O...O.O....",
]

SPRITES = {
    "sprite": lantern(OFF, AWAKE),
    "sprite-blink": lantern(OFF, BLINK),
    "sprite-asleep": lantern(OFF, ASLEEP),
    "sprite-busy": lantern(BRIGHT, AWAKE),
    "sprite-busy-blink": lantern(BRIGHT, BLINK),
    "sprite-waiting": lantern(LIT, WAITING),
}


def write_png(path, rows):
    raw = b"".join(b"\0" + b"".join(bytes(p) for p in r) for r in rows)
    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data)))
    path.write_bytes(b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", len(rows[0]), len(rows), 8, 6, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def read_png(path):
    """Decode the PNGs written above (RGBA8, filter 0) for verification."""
    b = path.read_bytes()
    w, h, depth, ctype = struct.unpack(">IIBB", b[16:26])
    assert (depth, ctype) == (8, 6), "not RGBA8"
    pos, idat = 8, b""
    while pos < len(b):
        n, tag = struct.unpack(">I4s", b[pos:pos + 8])
        if tag == b"IDAT":
            idat += b[pos + 8:pos + 8 + n]
        pos += n + 12
    raw, stride = zlib.decompress(idat), w * 4 + 1
    return [[tuple(raw[y * stride + 1 + x * 4:y * stride + 5 + x * 4])
             for x in range(w)] for y in range(h)]


def scale(grid, k):
    return [[p for p in row for _ in range(k)] for row in grid for _ in range(k)]


def check(name):
    px = read_png(OUT / f"{name}.png")
    assert len(px) == 64 and all(len(r) == 64 for r in px), "size"
    g = [r[::SCALE] for r in px[::SCALE]]
    assert scale(g, SCALE) == px, "not a clean 4x grid"
    assert {p[3] for r in px for p in r} == {0, 255}, "alpha"
    assert any(p[3] for p in g[15]), "feet off the bottom row"
    assert not any(g[y][x][3] for y in range(7) for x in range(12, 16)), "corner"
    cols = [x for x in range(16) if any(r[x][3] for r in g)]
    assert cols[0] == 15 - cols[-1], "not centred"
    print(f"{name}.png: 64x64 RGBA, alpha 0/255, feet on row 15, "
          f"corner empty, columns {cols[0]}-{cols[-1]}  OK")


def preview():
    """Each sprite at 12x on light and dark, with its 32px size underneath."""
    out = []
    for bg in ((236, 236, 240, 255), (30, 32, 40, 255)):
        cv = [[bg] * (len(SPRITES) * 208 + 16) for _ in range(264)]
        for i, m in enumerate(SPRITES.values()):
            g = [[PALETTE[c] for c in r] for r in m]
            for k, ox, oy in ((12, 16 + i * 208, 8), (2, 96 + i * 208, 216)):
                for y, row in enumerate(scale(g, k)):
                    for x, p in enumerate(row):
                        if p[3]:
                            cv[oy + y][ox + x] = p
        out += cv
    write_png(ROOT / "preview.png", out)


def icon():
    """The app icon: the busy sprite on a dark rounded tile, 1024x1024."""
    size, inset, radius, k = 1024, 100, 185, 40
    def inside(x, y):
        dx = max(inset + radius - x, x - (size - 1 - inset - radius), 0)
        dy = max(inset + radius - y, y - (size - 1 - inset - radius), 0)
        return dx * dx + dy * dy <= radius * radius
    cv = [[(30, 32, 40, 255) if inside(x, y) else (0, 0, 0, 0) for x in range(size)] for y in range(size)]
    art = scale([[PALETTE[c] for c in r] for r in SPRITES["sprite-busy"][7:]], k)
    ox, oy = (size - len(art[0])) // 2, (size - len(art)) // 2
    for y, row in enumerate(art):
        for x, p in enumerate(row):
            if p[3]:
                cv[oy + y][ox + x] = p
    write_png(ROOT / "icon.png", cv)


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    for name, m in SPRITES.items():
        assert len(m) == 16 and all(len(r) == 16 for r in m), name
        write_png(OUT / f"{name}.png", scale([[PALETTE[c] for c in r] for r in m], SCALE))
        check(name)
    preview()
    icon()
