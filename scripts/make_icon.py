#!/usr/bin/env python3
"""Generate a simple 1024x1024 app icon (stdlib only).

Dark charcoal background with a mint shield-ish ring and a diagonal slash,
matching the Noiseless default theme. No gradients, no emoji.
"""
import math
import os
import struct
import zlib

SIZE = 1024
BG = (16, 19, 18)        # #101312
ACCENT = (143, 208, 178)  # #8fd0b2
SURFACE = (32, 38, 35)


def pixel(x, y):
    cx, cy = SIZE / 2, SIZE / 2
    dx, dy = x - cx, y - cy
    dist = math.hypot(dx, dy)
    # Outer ring
    if 330 < dist < 392:
        return ACCENT
    # Inner disc
    if dist <= 330:
        # Diagonal slash (blocked / quiet motif)
        if abs(dx + dy) < 46 and dist < 330:
            return ACCENT
        return SURFACE
    return BG


def main():
    rows = []
    for y in range(SIZE):
        row = bytearray()
        row.append(0)  # filter type
        for x in range(SIZE):
            row.extend(pixel(x, y))
        rows.append(bytes(row))
    raw = b"".join(rows)

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        c += struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        return c

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 6))
    png += chunk(b"IEND", b"")

    out = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "Assets.xcassets", "AppIcon.appiconset", "icon-1024.png",
    )
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "wb") as f:
        f.write(png)
    print("wrote", out, len(png), "bytes")


if __name__ == "__main__":
    main()
