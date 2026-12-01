#!/usr/bin/env python3
"""Generate the monochrome DSH brand mark and Android launcher icons.

Pure black/white, no third-party imaging deps beyond Pillow.
Run from the repository root:
    python tools/make-brand-assets.py
"""
from __future__ import annotations

import math
import os
import random
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
BRAND_DIR = ROOT / "app" / "assets" / "brand"
RES_DIR = ROOT / "app" / "android" / "app" / "src" / "main" / "res"
ICON_SIZES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}

CANVAS = 1024
CENTER = CANVAS / 2
RING_RADIUS = 380
RING_COUNT = 160
CORE_RADIUS = 150
CORE_COUNT = 110
SEED = 42


def _ring_points() -> list[tuple[float, float, float, int]]:
    rng = random.Random(SEED)
    points = []
    for _ in range(RING_COUNT):
        angle = rng.uniform(0, 2 * math.pi)
        radius = RING_RADIUS + rng.uniform(-10, 10)
        x = CENTER + math.cos(angle) * radius
        y = CENTER + math.sin(angle) * radius
        dot = rng.uniform(4, 9)
        alpha = rng.randint(130, 255)
        points.append((x, y, dot, alpha))
    return points


def _core_points() -> list[tuple[float, float, float, int]]:
    rng = random.Random(SEED + 1)
    points = []
    for _ in range(CORE_COUNT):
        angle = rng.uniform(0, 2 * math.pi)
        radius = (rng.random() ** 0.55) * CORE_RADIUS
        x = CENTER + math.cos(angle) * radius
        y = CENTER + math.sin(angle) * radius
        dot = rng.uniform(6, 14)
        alpha = rng.randint(170, 255)
        points.append((x, y, dot, alpha))
    return points


def render_mark(color: tuple[int, int, int]) -> Image.Image:
    image = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    for x, y, dot, alpha in _ring_points() + _core_points():
        draw.ellipse([x - dot, y - dot, x + dot, y + dot], fill=(*color, alpha))
    return image


def write_svg(path: Path) -> None:
    lines = [
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">',
        '  <g fill="#0B0B0B">',
    ]
    for x, y, dot, alpha in _ring_points() + _core_points():
        lines.append(f'    <circle cx="{x:.2f}" cy="{y:.2f}" r="{dot:.2f}" opacity="{alpha / 255:.3f}"/>')
    lines.append("  </g>")
    lines.append("</svg>")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def render_launcher() -> Image.Image:
    image = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle([0, 0, CANVAS - 1, CANVAS - 1], radius=230, fill=(11, 11, 11, 255))
    ring = [CENTER - RING_RADIUS, CENTER - RING_RADIUS, CENTER + RING_RADIUS, CENTER + RING_RADIUS]
    draw.ellipse(ring, outline=(255, 255, 255, 255), width=54)
    core = [CENTER - CORE_RADIUS, CENTER - CORE_RADIUS, CENTER + CORE_RADIUS, CENTER + CORE_RADIUS]
    draw.ellipse(core, fill=(255, 255, 255, 255))
    # A few cuts in the ring keep the particle feel at large icon sizes.
    rng = random.Random(SEED)
    for _ in range(10):
        angle = rng.uniform(0, 2 * math.pi)
        x = CENTER + math.cos(angle) * RING_RADIUS
        y = CENTER + math.sin(angle) * RING_RADIUS
        dot = rng.uniform(18, 30)
        draw.ellipse([x - dot, y - dot, x + dot, y + dot], fill=(11, 11, 11, 255))
    return image


def main() -> None:
    BRAND_DIR.mkdir(parents=True, exist_ok=True)
    black = render_mark((11, 11, 11))
    white = render_mark((255, 255, 255))
    black.save(BRAND_DIR / "mark-black.png")
    white.save(BRAND_DIR / "mark-white.png")
    write_svg(BRAND_DIR / "mark.svg")

    launcher = render_launcher()
    launcher.save(BRAND_DIR / "icon-1024.png")
    for density, size in ICON_SIZES.items():
        target = RES_DIR / f"mipmap-{density}" / "ic_launcher.png"
        target.parent.mkdir(parents=True, exist_ok=True)
        launcher.resize((size, size), Image.LANCZOS).save(target)

    print(f"brand marks: {BRAND_DIR}")
    print("launcher icons:", ", ".join(f"{d}/{s}" for d, s in ICON_SIZES.items()))


if __name__ == "__main__":
    main()
