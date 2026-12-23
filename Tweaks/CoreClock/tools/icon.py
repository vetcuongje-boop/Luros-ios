"""Draws Resources/icon*.png: a chip with a pulse across it."""
from pathlib import Path

from PIL import Image, ImageDraw

SIDE = 29 * 32
unit = SIDE / 29


def box(d, x0, y0, x1, y1, radius, **style):
    d.rounded_rectangle([x0 * unit, y0 * unit, x1 * unit, y1 * unit], radius * unit, **style)


image = Image.new("RGB", (SIDE, SIDE))
for y in range(SIDE):
    t = y / SIDE
    line = tuple(round(a + (b - a) * t) for a, b in zip((38, 196, 214), (98, 70, 214)))
    ImageDraw.Draw(image).line([(0, y), (SIDE, y)], fill=line)
d = ImageDraw.Draw(image)
for at in (10.5, 14.5, 18.5):
    box(d, at - 0.8, 4, at + 0.8, 25, 0.8, fill="white")
    box(d, 4, at - 0.8, 25, at + 0.8, 0.8, fill="white")
box(d, 6.5, 6.5, 22.5, 22.5, 3, fill="white")
pulse = [(8.6, 15), (11.4, 15), (13, 10.6), (15.6, 18.8), (17.2, 14.2), (18, 15), (20.4, 15)]
points = [(x * unit, y * unit) for x, y in pulse]
d.line(points, fill=(70, 80, 205), width=round(1.7 * unit), joint="curve")
for x, y in (points[0], points[-1]):
    r = 0.85 * unit
    d.ellipse([x - r, y - r, x + r, y + r], fill=(70, 80, 205))
mask = Image.new("L", (SIDE, SIDE))
box(ImageDraw.Draw(mask), 0, 0, 29, 29, 6.5, fill=255)
image.putalpha(mask)
folder = Path(__file__).resolve().parent.parent / "Resources"
for suffix, scale in (("", 1), ("@2x", 2), ("@3x", 3)):
    image.resize((29 * scale, 29 * scale), Image.LANCZOS).save(folder / f"icon{suffix}.png")
