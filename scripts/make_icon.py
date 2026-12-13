#!/usr/bin/env python3
"""Generate a simple 1024x1024 app icon (stdlib only).

Design: dark charcoal background, four mint vertical bars (a sound
waveform) cut by a single diagonal slash in the background color —
"noiseless" in one geometric motif. Flat colors only, no gradients.
"""
import math
import os
import struct
import zlib

SIZE = 1024
BG = (16, 19, 18)         # #101312
ACCENT = (143, 208, 178)  # #8fd0b2

# Waveform bars: (center_x, half_height). Rounded caps via segment distance.
BAR_HALF_WIDTH = 46
BARS = [
    (272, 150),
    (432, 268),
    (592, 196),
    (752, 320),
]
CENTER_Y = SIZE / 2
SLASH_HALF_WIDTH = 40


def dist_to_segment(px, py, x1, y1, x2, y2):
    dx, dy = x2 - x1, y2 - y1
    length_sq = dx * dx + dy * dy
    t = max(0.0, min(1.0, ((px - x1) * dx + (py - y1) * dy) / length_sq))
    return math.hypot(px - (x1 + t * dx), py - (y1 + t * dy))


def pixel(x, y):
    # Diagonal slash (top-right to bottom-left) cuts through everything.
    if dist_to_segment(x, y, 800, 224, 224, 800) < SLASH_HALF_WIDTH:
        return BG
    for cx, half_h in BARS:
        if dist_to_segment(x, y, cx, CENTER_Y - half_h, cx, CENTER_Y + half_h) <= BAR_HALF_WIDTH:
            return ACCENT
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
