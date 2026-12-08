#!/usr/bin/env python3
"""Generate FreeSign AppIcon PNGs without third-party image libraries.

The asset catalog (FreeSign/Assets.xcassets/AppIcon.appiconset) references
three 1024x1024 PNGs: default, dark, and tinted appearances. This script
writes simple branded gradient placeholders so the catalog compiles and the
app ships with a valid icon. Replace the PNGs with final artwork when
available and keep the same file names.
"""
from __future__ import annotations

import struct
import sys
import zlib
from pathlib import Path

SIZE = 1024

# (filename, top RGB, bottom RGB) -- placeholders derived from the app accent.
VARIANTS = [
    ("freesign.png", (10, 90, 220), (5, 45, 120)),      # any appearance
    ("freesign 1.png", (16, 34, 68), (6, 12, 26)),      # dark appearance
    ("freesign 2.png", (142, 142, 147), (72, 72, 78)),  # tinted appearance
]


def png_chunk(tag: bytes, payload: bytes) -> bytes:
    return (
        struct.pack(">I", len(payload))
        + tag
        + payload
        + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)
    )


def write_png(path: Path, top: tuple[int, int, int], bottom: tuple[int, int, int]) -> None:
    rows = bytearray()
    for y in range(SIZE):
        t = y / (SIZE - 1)
        r = round(top[0] + (bottom[0] - top[0]) * t)
        g = round(top[1] + (bottom[1] - top[1]) * t)
        b = round(top[2] + (bottom[2] - top[2]) * t)
        rows.append(0)  # filter type 0 (None) for this scanline
        rows.extend(bytes((r, g, b)) * SIZE)

    header = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)  # 8-bit truecolor RGB
    data = b"".join(
        [
            b"\x89PNG\r\n\x1a\n",
            png_chunk(b"IHDR", header),
            png_chunk(b"IDAT", zlib.compress(bytes(rows), 9)),
            png_chunk(b"IEND", b""),
        ]
    )
    path.write_bytes(data)


def main() -> int:
    icon_dir = (
        Path(__file__).resolve().parents[1]
        / "FreeSign"
        / "Assets.xcassets"
        / "AppIcon.appiconset"
    )
    icon_dir.mkdir(parents=True, exist_ok=True)
    for name, top, bottom in VARIANTS:
        out = icon_dir / name
        write_png(out, top, bottom)
        print(f"wrote {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
