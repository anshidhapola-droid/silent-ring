"""Generate the Silent Ring launcher icon: a white bell on Calm Care blue (#0D47A1).

Writes, under app/android/app/src/main/res/:
  drawable/ic_launcher_foreground.xml   adaptive-icon foreground (vector bell)
  mipmap-anydpi-v26/ic_launcher.xml     adaptive icon (Android 8+), with a monochrome layer for themed icons
  values/ic_launcher_background.xml     background colour
  mipmap-*/ic_launcher.png              legacy round icons for Android 7 and older launchers

The bell is the same Material "notifications" glyph as drawable/ic_notification.xml. The PNGs are
rasterised here with a small scanline filler, so only the standard library is needed:
  py -3.13 scripts/make_app_icon.py
"""

import re
import struct
import zlib
from pathlib import Path

RES = Path(__file__).resolve().parents[1] / "app/android/app/src/main/res"
BELL = (
    "M12,22c1.1,0 2,-0.9 2,-2h-4c0,1.1 0.89,2 2,2z"
    "M18,16v-5c0,-3.07 -1.64,-5.64 -4.5,-6.32V4c0,-0.83 -0.67,-1.5 -1.5,-1.5s-1.5,0.67 -1.5,1.5v0.68"
    "C7.63,5.36 6,7.92 6,11v5l-2,2v1h16v-1l-2,-2z"
)
BLUE = (0x0D, 0x47, 0xA1)
WHITE = (0xFF, 0xFF, 0xFF)

# Bell glyph spans roughly x 4..20, y 2.5..22 in its 24-unit viewport; centre it.
GLYPH_CX, GLYPH_CY = 12.0, 12.25


def parse_path(d: str) -> list[list[tuple[float, float]]]:
    """Flatten an SVG path (M L H V C S Z, absolute or relative) into closed polygons."""
    tokens = re.findall(r"[MLHVCSZmlhvcsz]|-?\d*\.?\d+(?:e-?\d+)?", d)
    polys: list[list[tuple[float, float]]] = []
    pts: list[tuple[float, float]] = []
    x = y = sx = sy = 0.0
    last_ctrl = None
    i = 0
    cmd = ""

    def num() -> float:
        nonlocal i
        v = float(tokens[i])
        i += 1
        return v

    def cubic(p0, p1, p2, p3, steps=16):
        for k in range(1, steps + 1):
            t = k / steps
            mt = 1 - t
            pts.append((
                mt**3 * p0[0] + 3 * mt * mt * t * p1[0] + 3 * mt * t * t * p2[0] + t**3 * p3[0],
                mt**3 * p0[1] + 3 * mt * mt * t * p1[1] + 3 * mt * t * t * p2[1] + t**3 * p3[1],
            ))

    while i < len(tokens):
        if re.fullmatch(r"[A-Za-z]", tokens[i]):
            cmd = tokens[i]
            i += 1
        rel = cmd.islower()
        c = cmd.upper()
        if c == "Z":
            if pts:
                polys.append(pts)
            pts = []
            x, y = sx, sy
            last_ctrl = None
            continue
        if c == "M":
            if pts:
                polys.append(pts)
            nx, ny = num(), num()
            x, y = (x + nx, y + ny) if rel else (nx, ny)
            sx, sy = x, y
            pts = [(x, y)]
            cmd = "l" if rel else "L"  # implicit lineto after moveto
            last_ctrl = None
        elif c == "L":
            nx, ny = num(), num()
            x, y = (x + nx, y + ny) if rel else (nx, ny)
            pts.append((x, y))
            last_ctrl = None
        elif c == "H":
            nx = num()
            x = x + nx if rel else nx
            pts.append((x, y))
            last_ctrl = None
        elif c == "V":
            ny = num()
            y = y + ny if rel else ny
            pts.append((x, y))
            last_ctrl = None
        elif c in "CS":
            if c == "C":
                x1, y1 = num(), num()
                if rel:
                    x1, y1 = x + x1, y + y1
            else:
                x1, y1 = (2 * x - last_ctrl[0], 2 * y - last_ctrl[1]) if last_ctrl else (x, y)
            x2, y2, nx, ny = num(), num(), num(), num()
            if rel:
                x2, y2, nx, ny = x + x2, y + y2, x + nx, y + ny
            cubic((x, y), (x1, y1), (x2, y2), (nx, ny))
            last_ctrl = (x2, y2)
            x, y = nx, ny
    if pts:
        polys.append(pts)
    return polys


def rasterise(size: int) -> bytes:
    """RGBA pixels: a blue circle with the white bell, anti-aliased (4 sub-rows, exact x coverage)."""
    scale = size * 0.62 / 24 * (24 / 19.5) * 0.85  # bell ~52% of the icon height
    polys = [
        [((px - GLYPH_CX) * scale + size / 2, (py - GLYPH_CY) * scale + size / 2) for px, py in poly]
        for poly in parse_path(BELL)
    ]
    edges = [(p[k], p[(k + 1) % len(p)]) for p in polys for k in range(len(p))]
    bell = [[0.0] * size for _ in range(size)]
    sub = 4
    for row in range(size):
        for s in range(sub):
            yy = row + (s + 0.5) / sub
            xs = sorted(
                x0 + (yy - y0) * (x1 - x0) / (y1 - y0)
                for (x0, y0), (x1, y1) in edges
                if (y0 <= yy < y1) or (y1 <= yy < y0)
            )
            for a, b in zip(xs[0::2], xs[1::2]):
                for col in range(max(0, int(a)), min(size, int(b) + 1)):
                    cover = min(b, col + 1) - max(a, col)
                    if cover > 0:
                        bell[row][col] += cover / sub

    out = bytearray()
    r = size / 2
    for row in range(size):
        out.append(0)  # PNG filter: none
        for col in range(size):
            # Circle coverage by 4x4 supersampling.
            inside = sum(
                ((col + (i + 0.5) / 4 - r) ** 2 + (row + (j + 0.5) / 4 - r) ** 2) <= (r - 0.5) ** 2
                for i in range(4)
                for j in range(4)
            ) / 16
            w = min(1.0, bell[row][col])
            rgb = [round(BLUE[k] * (1 - w) + WHITE[k] * w) for k in range(3)]
            out += bytes(rgb) + bytes([round(255 * inside)])
    return bytes(out)


def write_png(path: Path, size: int) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(rasterise(size), 9))
    png += chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


FOREGROUND = f"""<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by scripts/make_app_icon.py. Adaptive-icon foreground: the bell, inside the 66dp safe zone. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <group
        android:scaleX="2.3"
        android:scaleY="2.3"
        android:translateX="{54 - GLYPH_CX * 2.3:.2f}"
        android:translateY="{54 - GLYPH_CY * 2.3:.2f}">
        <path
            android:fillColor="#FFFFFFFF"
            android:pathData="{BELL}" />
    </group>
</vector>
"""

ADAPTIVE = """<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by scripts/make_app_icon.py. -->
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_foreground" />
</adaptive-icon>
"""

BACKGROUND = """<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by scripts/make_app_icon.py. Calm Care primary. -->
<resources>
    <color name="ic_launcher_background">#0D47A1</color>
</resources>
"""

DENSITIES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}


def main() -> None:
    (RES / "drawable/ic_launcher_foreground.xml").write_text(FOREGROUND, encoding="utf-8")
    (RES / "mipmap-anydpi-v26").mkdir(exist_ok=True)
    (RES / "mipmap-anydpi-v26/ic_launcher.xml").write_text(ADAPTIVE, encoding="utf-8")
    (RES / "values/ic_launcher_background.xml").write_text(BACKGROUND, encoding="utf-8")
    for name, size in DENSITIES.items():
        write_png(RES / f"mipmap-{name}/ic_launcher.png", size)
        print(f"mipmap-{name}/ic_launcher.png {size}px")


if __name__ == "__main__":
    main()
