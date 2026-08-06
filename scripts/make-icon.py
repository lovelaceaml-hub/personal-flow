#!/usr/bin/env python3
"""Draw daemon/web/icon-180.png — the home-screen icon for the phone page.

Committed as a script rather than only as a PNG so the icon is reproducible and reviewable:
a binary blob in a repo that nobody can regenerate is a small mystery for later.

Pure standard library (zlib + struct). No Pillow, no build step — same rule as the web UI.

    daemon/.venv/bin/python scripts/make-icon.py
"""

from __future__ import annotations

import struct
import zlib
from pathlib import Path

SIZE = 180
BG = (16, 16, 20)        # matches --bg / theme-color in phone.css
ACCENT = (79, 140, 255)  # matches --accent
WHITE = (255, 255, 255)

OUT = Path(__file__).resolve().parents[1] / "daemon" / "web" / "icon-180.png"


def blend(under: tuple, over: tuple, alpha: float) -> tuple:
    return tuple(round(u + (o - u) * alpha) for u, o in zip(under, over))


def coverage(distance: float) -> float:
    """Antialiasing: 1 inside the shape, 0 outside, a soft pixel-wide edge between."""
    return max(0.0, min(1.0, 0.5 - distance))


def rounded_rect(x: float, y: float, cx: float, cy: float, hw: float, hh: float, r: float) -> float:
    """Signed distance to a rounded rectangle centred at (cx, cy)."""
    dx = abs(x - cx) - (hw - r)
    dy = abs(y - cy) - (hh - r)
    outside = ((max(dx, 0.0) ** 2 + max(dy, 0.0) ** 2) ** 0.5)
    return outside + min(max(dx, dy), 0.0) - r


def build() -> bytes:
    rows = []
    cx = SIZE / 2
    for y in range(SIZE):
        row = bytearray()
        for x in range(SIZE):
            px, py = x + 0.5, y + 0.5
            colour = BG

            # Accent disc.
            disc = ((px - cx) ** 2 + (py - cx) ** 2) ** 0.5 - SIZE * 0.44
            colour = blend(colour, ACCENT, coverage(disc))

            # Microphone capsule.
            capsule = rounded_rect(px, py, cx, SIZE * 0.42, SIZE * 0.088, SIZE * 0.155, SIZE * 0.088)
            colour = blend(colour, WHITE, coverage(capsule))

            # The stand: an open ring under the capsule, drawn as a thick arc, plus a stem.
            ring = abs((((px - cx) ** 2 + (py - SIZE * 0.47) ** 2) ** 0.5) - SIZE * 0.235) - SIZE * 0.026
            if py > SIZE * 0.47:
                colour = blend(colour, WHITE, coverage(ring))
            stem = rounded_rect(px, py, cx, SIZE * 0.735, SIZE * 0.026, SIZE * 0.06, SIZE * 0.026)
            colour = blend(colour, WHITE, coverage(stem))

            row.extend(colour)
        rows.append(bytes(row))

    raw = b"".join(b"\x00" + row for row in rows)  # filter byte 0 (None) per scanline
    return png(raw)


def png(raw: bytes) -> bytes:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    header = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)  # 8-bit RGB
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(raw, 9))
            + chunk(b"IEND", b""))


if __name__ == "__main__":
    OUT.write_bytes(build())
    print(f"wrote {OUT} ({OUT.stat().st_size} bytes)")
