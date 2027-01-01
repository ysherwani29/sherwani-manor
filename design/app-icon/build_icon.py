#!/usr/bin/env python3
"""Draws the app icon: a brownstone as a flat orange shape on the app's dark background, simple
enough to read at the smallest sizes iOS shows it.

Writes app/SherwaniManor/Assets.xcassets/AppIcon.appiconset/AppIcon.png (1024 x 1024, no
transparency, which the App Store requires). Needs the Pillow package.

Run:  python3 design/app-icon/build_icon.py [preview.png]
With a path, the icon is written there instead of into the app.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
ICON = ROOT / "app" / "SherwaniManor" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"

SIZE = 1024
SS = 4                                    # drawn this many times larger, then reduced, for smooth edges
N = SIZE * SS

# --- Colors ---------------------------------------------------------------------------------
BACKGROUND = (0x17, 0x18, 0x1A)           # the app's background, Palette.background in Theme.swift
HOUSE_TOP, HOUSE_BOTTOM = (0xFF, 0xCF, 0x21), (0xFF, 0x8A, 0x1E)    # yellow at the cornice down to orange
STOOP = (0xFF, 0xE0, 0x8A)

# --- The house, in icon points: (left, top, right, bottom, corner radius) --------------------
CORNICE = (222, 138, 802, 206, 16)
BODY = (262, 222, 762, 886, 10)
COLUMNS = [372, 512, 652]                 # window centres; the front door is under the first
WINDOW_W = 100
FLOORS = [(292, 414), (460, 592), (638, 790)]        # top and bottom of the windows: third, second, parlor
TRANSOM = (638, 674)                      # the light over the front door
DOOR = (690, 812)
STEPS, STEP_H, STEP_W, STEP_GROW = 3, 25, 124, 28    # the stoop: each step is wider than the one above


def scaled(box):
    return [round(v * SS) for v in box]


def column(c, top, bottom, radius):
    return (COLUMNS[c] - WINDOW_W / 2, top, COLUMNS[c] + WINDOW_W / 2, bottom, radius)


def paint(image, fill, shapes):
    """Fills the shapes with a color, or with another image showing through them."""
    mask = Image.new("L", (N, N), 0)
    draw = ImageDraw.Draw(mask)
    for x0, y0, x1, y1, radius in shapes:
        draw.rounded_rectangle(scaled((x0, y0, x1, y1)), radius=radius * SS, fill=255)
    image.paste(fill if isinstance(fill, Image.Image) else Image.new("RGB", (N, N), fill), mask=mask)


# The gradient runs from the top of the cornice to the foot of the house.
strip = Image.new("RGB", (1, N))
for y in range(N):
    t = min(1, max(0, (y / SS - CORNICE[1]) / (BODY[3] - CORNICE[1])))
    strip.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(HOUSE_TOP, HOUSE_BOTTOM)))
gradient = strip.resize((N, N))

openings = [column(c, top, bottom, 10) for r, (top, bottom) in enumerate(FLOORS) for c in range(3) if (r, c) != (2, 0)]
openings += [column(0, *TRANSOM, 8), column(0, *DOOR, 8)]
steps = [(COLUMNS[0] - (STEP_W + i * STEP_GROW) / 2, DOOR[1] + i * STEP_H,
          COLUMNS[0] + (STEP_W + i * STEP_GROW) / 2, min(BODY[3], DOOR[1] + (i + 1) * STEP_H), 0) for i in range(STEPS)]

image = Image.new("RGB", (N, N), BACKGROUND)          # no alpha channel
paint(image, gradient, [CORNICE, BODY])
paint(image, BACKGROUND, openings)
paint(image, STOOP, steps)

dest = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ICON
image.resize((SIZE, SIZE), Image.LANCZOS).save(dest, optimize=True)
print("wrote %s" % dest)
