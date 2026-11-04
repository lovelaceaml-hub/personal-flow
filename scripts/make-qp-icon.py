#!/usr/bin/env python3
"""Create the unmistakable Rule-11 quality-parity app icon.

Pure standard library: the source is reproducible and the generated catalog is suitable for
Xcode's synchronized app source group.
"""

from __future__ import annotations

import json
import math
import struct
import zlib
from pathlib import Path

SIZE = 1024
BACKGROUND = (255, 176, 0)
BLACK = (0, 0, 0)
BAND_WIDTH = 160
ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "ios" / "App" / "Assets.xcassets"
ICONSET = CATALOG / "AppIcon.appiconset"
PNG_PATH = ICONSET / "icon-1024.png"

FONT = {
    "Q": (
        "01110",
        "10001",
        "10001",
        "10001",
        "10101",
        "10010",
        "01101",
    ),
    "P": (
        "11110",
        "10001",
        "10001",
        "11110",
        "10000",
        "10000",
        "10000",
    ),
    "T": (
        "11111",
        "00100",
        "00100",
        "00100",
        "00100",
        "00100",
        "00100",
    ),
    "E": (
        "11111",
        "10000",
        "10000",
        "11110",
        "10000",
        "10000",
        "11111",
    ),
    "S": (
        "01111",
        "10000",
        "10000",
        "01110",
        "00001",
        "00001",
        "11110",
    ),
}


def png(raw: bytes) -> bytes:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    header = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )


def draw_letter(rows: list[bytearray], letter: str, x: int, y: int, scale: int) -> None:
    for row, pattern in enumerate(FONT[letter]):
        for column, bit in enumerate(pattern):
            if bit != "1":
                continue
            for dy in range(scale):
                target_y = y + row * scale + dy
                if not 0 <= target_y < SIZE:
                    continue
                start = x + column * scale
                rows[target_y][start * 3 : (start + scale) * 3] = bytes(BLACK) * scale


def build() -> bytes:
    rows = [bytearray(BACKGROUND * SIZE) for _ in range(SIZE)]
    band_distance = (BAND_WIDTH / 2) * math.sqrt(2)
    for y in range(SIZE):
        for x in range(SIZE):
            if abs((x + y) - (SIZE - 1)) <= band_distance:
                offset = x * 3
                rows[y][offset : offset + 3] = bytes(BLACK)

    qp_scale = 44
    qp_spacing = 28
    qp_width = 2 * 5 * qp_scale + qp_spacing
    qp_x = (SIZE - qp_width) // 2
    qp_y = 112
    draw_letter(rows, "Q", qp_x, qp_y, qp_scale)
    draw_letter(rows, "P", qp_x + 5 * qp_scale + qp_spacing, qp_y, qp_scale)

    test_scale = 24
    test_spacing = 14
    test_width = 4 * 5 * test_scale + 3 * test_spacing
    test_x = (SIZE - test_width) // 2
    test_y = 632
    for index, letter in enumerate("TEST"):
        draw_letter(rows, letter, test_x + index * (5 * test_scale + test_spacing), test_y, test_scale)

    raw = b"".join(b"\x00" + bytes(row) for row in rows)
    return png(raw)


def write_catalog() -> None:
    CATALOG.mkdir(parents=True, exist_ok=True)
    ICONSET.mkdir(parents=True, exist_ok=True)
    (CATALOG / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )
    (ICONSET / "Contents.json").write_text(
        json.dumps(
            {
                "images": [
                    {
                        "idiom": "universal",
                        "platform": "ios",
                        "size": "1024x1024",
                        "filename": "icon-1024.png",
                    }
                ],
                "info": {"author": "xcode", "version": 1},
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    write_catalog()
    PNG_PATH.write_bytes(build())
    print(f"wrote {PNG_PATH} ({PNG_PATH.stat().st_size} bytes)")
