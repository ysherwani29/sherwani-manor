#!/usr/bin/env python3
"""Draw the floor plans (FloorPlan.svg) and generate the app's copy of them.

The house here is invented. Replace the plan data below with your own rooms and run the script:
the app, its 3D model and the Home Assistant presence integration all follow it. Units are feet:

    x = 0 at the inside of the stair-side wall, W at the far wall
    y = 0 at the inside of the rear wall, D at the street facade

Run:  python3 design/floorplan/build_floorplan.py
"""
import math
from pathlib import Path

W, D = 24.0, 36.0          # interior clear width and depth (ft)
SIDE, END = 0.7, 1.0       # party wall and front/rear masonry thickness (ft)
WALL = 0.42                  # interior partition (5")
S = 16                       # pixels per foot on the board
LAP = 0.05                   # solid blocks overlap their neighbours slightly so no hairline seams show

INK = "#2B2B2E"
MUTED = "#6E6E73"
ACCENT = "#0A64D8"
SENSOR = "#DD5F2A"
FILL = {"room": "#FFFFFF", "minor": "#F6F6F8", "closet": "#FFF3D6"}

# ---------------------------------------------------------------------------
# Plan data. Each floor lists:
#   rooms:    (name, kind, polygon, label (x, y) or None, label rotation)
#   walls:    (x0, y0, x1, y1[, thickness])  partition centerlines
#   solids:   (x0, y0, x1, y1)  chimney breasts and masonry
#   chases:   (x0, y0, x1, y1)  furred-out chases and plumbing walls (drawn solid, like masonry)
#   fireboxes:(x0, y0, x1, y1)
#   fixtures: ("counter"|"island"|"vanity"|"shower", x0, y0, x1, y1)
#             ("appliance", x0, y0, x1, y1, label)   ("sink", x0, y0, x1, y1)
#             ("toilet", x, y, facing)  tank at (x, y), bowl pointing N/S/E/W
#             ("post", x0, y0, x1, y1)  ("glass", x0, y0, x1, y1)
#   doors:    (axis, at, from, to, hinge "a"|"b"|"double", swing +1|-1)
#             axis "v": wall runs along y at x=at.  axis "h": along x at y=at.
#             hinge "a" is the `from` jamb, "b" the `to` jamb. swing is the
#             side the leaf opens to, perpendicular to the wall.
#   sliders:  (axis, at, from, to, pocket "a"|"b"|"pair")  pocket/sliding doors
#   cased:    (axis, at, from, to)  cased openings, no door
#   openings: (axis, at, from, to)  plain doorways with no door and no casing marks
#   windows:  ("rear"|"front", from, to)
#   stairs:   (x0, y0, x1, y1, options)
#   sensors:  (name, id, x, y, facing)  presence sensors. facing is in degrees: 0 points at the far
#             wall (+x), 90 at the street (+y), 180 at the stair-side wall, 270 at the rear.
# ---------------------------------------------------------------------------

PARLOR = {
    "id": "parlor", "name": "Parlor Floor", "sheet": "Example house",
    "rooms": [
        ("Kitchen", "room", [(10.5, 22), (W, 22), (W, D), (7, D), (7, 26), (10.5, 26)], (15.0, 26.2), 0),
        ("Powder Room", "minor", [(7, 13), (12, 13), (12, 18), (7, 18)], (9.4, 14.3), 0),
        ("Dining Room", "room", [(12, 13), (W, 13), (W, 22), (7, 22), (7, 18), (12, 18)], (17.6, 15.2), 0),
        ("Entry Hallway", "minor", [(0, 13), (7, 13), (7, 30), (0, 30)], (5.1, 24.0), -90),
        ("Entry Closet", "closet", [(7, 22), (10.5, 22), (10.5, 26), (7, 26)], (9.0, 24.0), 0),
        ("Living Room", "room", [(0, 0), (W, 0), (W, 13), (0, 13)], (12.0, 9.6), 0),
        ("Vestibule", "minor", [(0, 30), (7, 30), (7, D), (0, D)], (3.5, 31.4), 0),
    ],
    "walls": [
        (0, 13, W, 13),                         # Living Room south
        (7, 13, 7, D),                          # Entry Hallway and Vestibule east
        (12, 13, 12, 18), (7, 18, 12, 18),      # Powder Room
        (7, 22, W, 22),                         # Dining Room / Kitchen
        (10.5, 22, 10.5, 26), (7, 26, 10.5, 26),  # Entry Closet
        (0, 30, 7, 30),                         # Vestibule north
    ],
    "solids": [(22.9, 3.6, W, 9.4)],            # chimney breast
    "chases": [],
    "fireboxes": [(22.9, 5.0, 23.5, 8.0)],
    "fixtures": [
        ("counter", 21.9, 22.3, W, 29.2),                # side wall run with the range
        ("counter", 7.3, 33.9, 16.6, D),   # street run with the sink
        ("sink", 11.2, 34.3, 12.8, 35.5),
        ("appliance", 21.6, 24.6, W, 27.2, "Range"),
        ("appliance", 7.3, 26.3, 9.9, 28.6, "Fridge"),
        ("island", 13.4, 28.2, 19.4, 31.0),
        ("vanity", 10.0, 13.3, 11.7, 15.3),
        ("toilet", 11.7, 16.6, "W"),
        ("counter", 9.3, 22.3, 10.3, 25.8),              # closet shelving
        ("counter", 0, 30.3, 1.3, 34.6),                 # vestibule bench
    ],
    "doors": [
        ("h", 0, 14.5, 17.5, "a", 1),           # rear door to the deck
        ("v", 7, 22.6, 25.4, "double", -1),     # Entry Closet, pair
        ("v", 7, 14.2, 16.7, "a", 1),           # Powder Room
        ("h", 30, 3.7, 6.5, "b", -1),           # vestibule inner door
        ("h", D, 2.5, 5.5, "a", -1),            # front door
    ],
    "sliders": [],
    "cased": [
        ("h", 13, 3.8, 6.5),                    # Entry Hallway to Living Room
        ("h", 13, 14.0, 21.5),                  # Living Room to Dining Room
        ("h", 22, 13.0, 19.0),                  # Dining Room to Kitchen
        ("v", 7, 18.6, 21.4),                   # Entry Hallway to Dining Room
    ],
    "openings": [("v", 7, 26.6, 29.4)],         # Entry Hallway to Kitchen
    "windows": [("rear", 2.5, 5.7), ("rear", 8.0, 11.2), ("rear", 19.0, 22.2), ("front", 10.4, 13.6), ("front", 17.8, 21.0)],
    "stairs": [
        (0, 14.8, 3.2, 20.4, {"labels": ["DN"]}),
        (0, 20.8, 3.2, 26.6, {"labels": ["UP"], "cut": True}),
    ],
    "deck": {"outline": [(11.0, -8.0), (22.5, -8.0), (22.5, -END), (11.0, -END)], "stair": (12.0, -17.0, 15.0, -8.0)},
    "stoop": (1.0, 7.0, 7.0),
    "sensors": [
        ("Kitchen", "01", 23.2, 31.5, 180),
        ("Parlor Hallway", "02", 6.5, 28.9, 250),
        ("Dining Room", "03", 23.2, 13.8, 140),
        ("Living Room", "04", 0.7, 0.8, 40),
    ],
}

BEDROOM = {
    "id": "bedroom", "name": "Second Floor", "sheet": "Example house",
    "rooms": [
        ("Guest En-suite", "minor", [(12.5, 13), (W, 13), (W, 19), (12.5, 19)], (16.6, 16.9), 0),
        ("Guest Bedroom", "room", [(9, 19), (W, 19), (W, D), (0, D), (0, 30), (9, 30)], (13.4, 28.6), 0),
        ("Hallway", "minor", [(0, 13), (9, 13), (9, 30), (0, 30)], (6.2, 20.6), -90),
        ("Primary\nEn-suite", "room", [(16, 0), (W, 0), (W, 7.5), (16, 7.5)], (19.2, 4.4), 0),
        ("Hall Closet", "closet", [(9, 13), (12.5, 13), (12.5, 19), (9, 19)], (10.4, 16.0), -90),
        ("Primary Closet", "closet", [(16, 7.5), (W, 7.5), (W, 13), (16, 13)], (19.6, 10.2), 0),
        ("Primary Bedroom", "room", [(0, 0), (16, 0), (16, 13), (0, 13)], (11.6, 10.4), 0),
    ],
    "walls": [
        (0, 13, W, 13),                         # Primary suite south
        (16, 0, 16, 13), (16, 7.5, W, 7.5),     # Primary En-suite and Primary Closet
        (9, 13, 9, 30),                         # Hallway east
        (12.5, 13, 12.5, 19), (9, 19, W, 19),   # Hall Closet and Guest En-suite
        (0, 30, 9, 30),                         # Hallway / Guest Bedroom
    ],
    "solids": [], "chases": [], "fireboxes": [],
    "fixtures": [
        ("vanity2", 16.3, 5.3, 20.6, 7.2),
        ("shower", 21.0, 3.6, W, 7.2),
        ("glass", 21.0, 3.6, 21.0, 7.2),
        ("toilet", 23.9, 1.6, "W"),
        ("counter", 22.0, 7.8, W, 12.8),                 # wardrobes
        ("counter", 10.9, 13.3, 12.2, 18.7),             # hall closet shelving
        ("shower", 20.6, 13.3, W, 18.7),
        ("glass", 20.6, 13.3, 20.6, 18.7),
        ("vanity", 16.2, 13.3, 18.8, 15.1),
        ("toilet", 14.3, 13.3, "S"),
    ],
    "doors": [
        ("h", 13, 4.2, 6.9, "a", -1),           # Primary Bedroom
        ("v", 9, 13.8, 17.2, "double", -1),     # Hall Closet, pair
        ("v", 9, 21.0, 23.7, "a", 1),           # Guest Bedroom
        ("h", 19, 13.4, 15.9, "a", -1),         # Guest En-suite
        ("v", 16, 1.6, 4.2, "a", 1),            # Primary En-suite
    ],
    "sliders": [("v", 16, 9.4, 11.9, "a")],     # Primary Closet pocket door
    "cased": [],
    "windows": [("rear", 2.5, 5.7), ("rear", 9.4, 12.6), ("rear", 18.0, 20.6),
                ("front", 2.6, 5.8), ("front", 10.4, 13.6), ("front", 17.8, 21.0)],
    "stairs": [(0, 14.8, 3.2, 26.6, {"labels": ["DN", "UP"], "rail": 3.5})],
    "sensors": [
        ("Guest Bedroom", "05", 23.2, 19.8, 130),
        ("Second Floor Hallway", "06", 8.4, 29.3, 235),
        ("Master Bedroom", "07", 0.7, 0.8, 45),          # in the Primary Bedroom
    ],
}

TOP = {
    "id": "top", "name": "Third Floor", "sheet": "Example house",
    "rooms": [
        ("Bathroom", "minor", [(13, 13), (W, 13), (W, 19), (13, 19)], (16.6, 16.9), 0),
        ("Office", "room", [(10.6, 19), (W, 19), (W, D), (0, D), (0, 27), (10.6, 27)], (11.4, 29.6), 0),
        ("Landing", "minor", [(0, 13), (8, 13), (8, 27), (0, 27)], (5.8, 22.6), -90),
        ("Laundry", "room", [(8, 13), (13, 13), (13, 19), (8, 19)], (10.1, 17.5), 0),
        ("Roof Stair", "minor", [(8, 19), (10.6, 19), (10.6, 27), (8, 27)], None, 0),
        ("Playroom", "room", [(0, 0), (13, 0), (13, 13), (0, 13)], (6.6, 9.8), 0),
        ("Studio", "room", [(13, 0), (W, 0), (W, 13), (13, 13)], (18.5, 6.6), 0),
    ],
    "walls": [
        (0, 13, W, 13),                         # Playroom and Studio south
        (13, 0, 13, 19),                        # Playroom / Studio, Laundry / Bathroom
        (8, 13, 8, 27), (8, 19, W, 19),         # Landing east, Laundry and Bathroom south
        (10.6, 19, 10.6, 27), (0, 27, 10.6, 27),  # Roof Stair and Office
    ],
    "solids": [], "chases": [], "fireboxes": [],
    "fixtures": [
        ("shower", 20.6, 13.3, W, 18.7),
        ("toilet", 19.4, 13.3, "S"),
        ("vanity", 14.6, 13.3, 17.4, 15.1),
        ("appliance", 8.4, 13.3, 10.5, 15.3, "W"),
        ("appliance", 10.6, 13.3, 12.7, 15.3, "D"),
    ],
    "doors": [
        ("v", 8, 15.7, 18.3, "a", 1),           # Laundry
        ("h", 13, 4.2, 6.9, "a", -1),           # Playroom
        ("h", 27, 4.4, 7.2, "a", 1),            # Office
        ("h", 19, 13.5, 16.1, "a", -1),         # Bathroom
    ],
    "sliders": [("v", 13, 4.0, 9.0, "pair")],   # Playroom / Studio pocket doors
    "openings": [("v", 8, 19.6, 22.2)],         # roof stair: open doorway
    "cased": [],
    "windows": [("rear", 2.5, 5.7), ("rear", 8.4, 11.6), ("rear", 17.0, 20.2),
                ("front", 2.6, 5.8), ("front", 10.4, 13.6), ("front", 17.8, 21.0)],
    "stairs": [
        (0, 14.8, 3.2, 26.6, {"labels": ["DN"], "rail": 3.5}),
        (8.3, 19.4, 10.3, 26.6, {"labels": ["UP"], "note": "to roof"}),
    ],
    "sensors": [
        ("Office", "08", 23.2, 35.2, 220),
        ("Third Floor Landing", "09", 7.4, 26.3, 235),
        ("Playroom", "10", 0.7, 0.8, 45),
    ],
}

FLOORS = [PARLOR, BEDROOM, TOP]


# ---------------------------------------------------------------------------
def f(v):
    return ("%.3f" % v).rstrip("0").rstrip(".")


def feet(v):
    """24.5 as 24'-6"."""
    inches = round(v * 12)
    return "%d'-%d\"" % divmod(inches, 12)


def poly(points):
    return " ".join("%s,%s" % (f(x), f(y)) for x, y in points)


def rect(x0, y0, x1, y1, fill, stroke=None, sw=0.05, extra=""):
    st = ' stroke="%s" stroke-width="%s"' % (stroke, f(sw)) if stroke else ""
    return '<rect x="%s" y="%s" width="%s" height="%s" fill="%s"%s%s/>' % (f(x0), f(y0), f(x1 - x0), f(y1 - y0), fill, st, extra)


def line(x0, y0, x1, y1, stroke=INK, sw=0.06, extra=""):
    return '<line x1="%s" y1="%s" x2="%s" y2="%s" stroke="%s" stroke-width="%s"%s/>' % (f(x0), f(y0), f(x1), f(y1), stroke, f(sw), extra)


def text(x, y, s, size=0.62, weight=500, color=INK, anchor="middle", rot=0, italic=False, halo=True):
    tr = ' transform="rotate(%s %s %s)"' % (rot, f(x), f(y)) if rot else ""
    st = ' font-style="italic"' if italic else ""
    hl = ' paint-order="stroke" stroke="#FFFFFF" stroke-opacity="0.85" stroke-width="%s" stroke-linejoin="round"' % f(size * 0.32) if halo else ""
    lines = s.split("\n")
    if len(lines) > 1:                           # stacked label, centred on (x, y)
        step = size * 1.15
        y0 = y - step * (len(lines) - 1) / 2
        s = "".join('<tspan x="%s" y="%s">%s</tspan>' % (f(x), f(y0 + i * step), ln) for i, ln in enumerate(lines))
    return ('<text x="%s" y="%s" font-size="%s" font-weight="%s" fill="%s" text-anchor="%s" '
            'dominant-baseline="central"%s%s%s>%s</text>' % (f(x), f(y), f(size), weight, color, anchor, tr, st, hl, s))


def is_shell(axis, at):
    return axis == "h" and (abs(at) < 0.01 or abs(at - D) < 0.01)


def gap(axis, at, a, b):
    """White rectangle that cuts an opening through a wall."""
    if is_shell(axis, at):
        y0 = -END - 0.02 if at < 1 else D - 0.02
        return rect(a, y0, b, y0 + END + 0.04, "#FFFFFF")
    t = WALL + 0.1
    if axis == "v":
        return rect(at - t / 2, a, at + t / 2, b, "#FFFFFF")
    return rect(a, at - t / 2, b, at + t / 2, "#FFFFFF")


def leaf(axis, at, hinge, width, swing, other):
    """One door leaf, drawn open at 90 degrees, with its swing arc."""
    if axis == "v":
        hx, hy, ex, ey, cx, cy = at, hinge, at + swing * width, hinge, at, other
    else:
        hx, hy, ex, ey, cx, cy = hinge, at, hinge, at + swing * width, other, at
    cross = (ex - hx) * (cy - hy) - (ey - hy) * (cx - hx)
    sweep = 1 if cross > 0 else 0
    return (line(hx, hy, ex, ey, INK, 0.1)
            + '<path d="M%s %s A%s %s 0 0 %d %s %s" fill="none" stroke="%s" stroke-width="0.05" stroke-dasharray="0.25 0.12"/>'
            % (f(ex), f(ey), f(width), f(width), sweep, f(cx), f(cy), ACCENT))


def door(d):
    axis, at, a, b, hinge, swing = d
    out = [gap(axis, at, a, b)]
    if hinge == "double":
        mid = (a + b) / 2
        out += [leaf(axis, at, a, mid - a, swing, mid), leaf(axis, at, b, b - mid, swing, mid)]
    elif hinge == "a":
        out.append(leaf(axis, at, a, b - a, swing, b))
    else:
        out.append(leaf(axis, at, b, b - a, swing, a))
    return "".join(out)


def slider(s):
    """Pocket or sliding door: the leaf is drawn half open, sliding into its pocket."""
    axis, at, a, b, pocket = s
    w = b - a
    out = [gap(axis, at, a, b)]
    if pocket == "pair":
        slots = [(a - w / 2, a), (b, b + w / 2)]
        leaves = [(a - w / 4, a + w / 4), (b - w / 4, b + w / 4)]
    elif pocket == "a":
        slots, leaves = [(a - w, a)], [(a - w / 2, a + w / 2)]
    else:
        slots, leaves = [(b, b + w)], [(b - w / 2, b + w / 2)]
    for p, q in slots:
        out.append(rect(at - 0.07, p, at + 0.07, q, "#FFFFFF") if axis == "v" else rect(p, at - 0.07, q, at + 0.07, "#FFFFFF"))
    for p, q in leaves:
        out.append(line(at, p, at, q, ACCENT, 0.09) if axis == "v" else line(p, at, q, at, ACCENT, 0.09))
    return "".join(out)


def cased(c):
    axis, at, a, b = c
    t = WALL + 0.1
    out = [gap(axis, at, a, b)]
    for p in (a, b):
        out.append(line(at - t / 2 - 0.14, p, at + t / 2 + 0.14, p, INK, 0.13) if axis == "v"
                   else line(p, at - t / 2 - 0.14, p, at + t / 2 + 0.14, INK, 0.13))
    dash = ' stroke-dasharray="0.35 0.2"'
    out.append(line(at, a, at, b, MUTED, 0.05, dash) if axis == "v" else line(a, at, b, at, MUTED, 0.05, dash))
    return "".join(out)


def window(w):
    side, a, b = w
    y0, y1 = (-END, 0) if side == "rear" else (D, D + END)
    out = [rect(a, y0, b, y1, "#FFFFFF")]
    for t in (0.38, 0.62):
        out.append(line(a, y0 + END * t, b, y0 + END * t, INK, 0.06))
    for x in (a, b):
        out.append(line(x, y0, x, y1, INK, 0.08))
    return "".join(out)


def stair(s):
    x0, y0, x1, y1, opt = s
    fill = "url(#stairhatch)" if opt.get("cut") else "#FFFFFF"
    out = [rect(x0, y0, x1, y1, fill, INK, 0.07)]
    top = y0
    if opt.get("winder"):
        top = y0 + (x1 - x0)                      # winders fill a square at the head of the flight
        px, py = x1, top
        for tx, ty in ((x0, top - 0.02), (x0, y0 + (top - y0) * 0.55), (x0 + (x1 - x0) * 0.12, y0 + (top - y0) * 0.12),
                       (x0 + (x1 - x0) * 0.55, y0)):
            out.append(line(px, py, tx, ty, MUTED, 0.04))
    y = top + 0.85
    while y < y1 - 0.1:
        out.append(line(x0, y, x1, y, MUTED, 0.04))
        y += 0.85
    if opt.get("rail"):
        out.append(rect(x1, top - 0.2, opt["rail"], y1 + 0.3, "#FFFFFF", INK, 0.05, ' rx="0.2"'))
    cx = (x0 + x1) / 2
    labels = opt.get("labels", [])
    span = y1 - top
    for i, lab in enumerate(labels):
        ly = top + span * (i + 0.5) / len(labels) if span > 4.5 or len(labels) > 1 else (top + y1) / 2
        out.append(text(cx, ly, lab, size=0.5, weight=700, rot=-90))
    if opt.get("note"):
        out.append(text(cx, y1 - 0.5, opt["note"], size=0.4, color=MUTED, italic=True, rot=-90, anchor="start"))
    return "".join(out)


def toilet(x, y, facing):
    dx, dy = {"E": (1, 0), "W": (-1, 0), "S": (0, 1), "N": (0, -1)}[facing]
    tw, td, bl = 1.5, 0.6, 1.3                    # tank width and depth, bowl length
    if dx:
        tank = rect(min(x, x + dx * td), y - tw / 2, max(x, x + dx * td), y + tw / 2, "#FFFFFF", INK, 0.05, ' rx="0.1"')
        bowl = '<ellipse cx="%s" cy="%s" rx="%s" ry="%s" fill="#FFFFFF" stroke="%s" stroke-width="0.06"/>' % (f(x + dx * (td + bl / 2)), f(y), f(bl / 2), f(0.55), INK)
    else:
        tank = rect(x - tw / 2, min(y, y + dy * td), x + tw / 2, max(y, y + dy * td), "#FFFFFF", INK, 0.05, ' rx="0.1"')
        bowl = '<ellipse cx="%s" cy="%s" rx="%s" ry="%s" fill="#FFFFFF" stroke="%s" stroke-width="0.06"/>' % (f(x), f(y + dy * (td + bl / 2)), f(0.55), f(bl / 2), INK)
    return tank + bowl


def basin(cx, cy):
    return '<ellipse cx="%s" cy="%s" rx="0.55" ry="0.42" fill="#FFFFFF" stroke="%s" stroke-width="0.05"/>' % (f(cx), f(cy), INK)


def fixture(fx):
    kind = fx[0]
    if kind == "toilet":
        return toilet(fx[1], fx[2], fx[3])
    x0, y0, x1, y1 = fx[1:5]
    if kind == "counter":
        return rect(x0, y0, x1, y1, "url(#hatch)", MUTED, 0.04)
    if kind == "island":
        vertical = (y1 - y0) > (x1 - x0)
        return (rect(x0, y0, x1, y1, "url(#hatch)", INK, 0.07)
                + text((x0 + x1) / 2, (y0 + y1) / 2, "Island", size=0.56, weight=600, rot=-90 if vertical else 0))
    if kind == "appliance":
        return (rect(x0, y0, x1, y1, "#FFFFFF", INK, 0.06)
                + text((x0 + x1) / 2, (y0 + y1) / 2, fx[5], size=0.46, weight=600, color=MUTED, halo=False))
    if kind == "sink":
        return rect(x0, y0, x1, y1, "#FFFFFF", INK, 0.05, ' rx="0.15"')
    if kind == "vanity":
        return rect(x0, y0, x1, y1, "url(#hatch)", MUTED, 0.04) + basin((x0 + x1) / 2, (y0 + y1) / 2)
    if kind == "vanity2":       # two basins side by side along x
        return (rect(x0, y0, x1, y1, "url(#hatch)", MUTED, 0.04)
                + basin(x0 + (x1 - x0) * 0.27, (y0 + y1) / 2) + basin(x0 + (x1 - x0) * 0.73, (y0 + y1) / 2))
    if kind == "vanity2v":      # two basins along y
        return (rect(x0, y0, x1, y1, "url(#hatch)", MUTED, 0.04)
                + basin((x0 + x1) / 2, y0 + (y1 - y0) * 0.25) + basin((x0 + x1) / 2, y0 + (y1 - y0) * 0.75))
    if kind == "shower":
        return rect(x0, y0, x1, y1, "url(#tile)", MUTED, 0.04)
    if kind == "post":
        return rect(x0, y0, x1, y1, INK)
    if kind == "glass":
        return line(x0, y0, x1, y1, ACCENT, 0.07) + line(x0 + 0.14, y0, x1 + 0.14, y1, ACCENT, 0.03)
    raise ValueError(kind)


def sensor(sn):
    """FP2 presence sensor: a ring where it is mounted and an arrow the way it faces."""
    name, tag, x, y, deg = sn
    ux, uy = math.cos(math.radians(deg)), math.sin(math.radians(deg))
    r, length, head, half = 0.23, 1.3, 0.5, 0.26
    bx, by = x + ux * (length - head), y + uy * (length - head)
    tip = (x + ux * length, y + uy * length)
    title = "<title>Aqara FP2: %s (%s)</title>" % (name, tag) if name else ""
    return ('<g>%s' % title
            + line(x + ux * r, y + uy * r, bx, by, SENSOR, 0.13, ' stroke-linecap="round"')
            + '<polygon points="%s" fill="%s"/>' % (poly([tip, (bx - uy * half, by + ux * half), (bx + uy * half, by - ux * half)]), SENSOR)
            + '<circle cx="%s" cy="%s" r="%s" fill="#FFFFFF" stroke="%s" stroke-width="0.11"/></g>' % (f(x), f(y), f(r), SENSOR))


def dim_line(x0, y0, x1, y1, label, horiz=True):
    out = [line(x0, y0, x1, y1, MUTED, 0.05)]
    for (x, y) in ((x0, y0), (x1, y1)):
        out.append(line(x - 0.3, y + 0.3, x + 0.3, y - 0.3, INK, 0.07))
    if horiz:
        out.append(text((x0 + x1) / 2, y0 + 0.55, label, size=0.55, color=MUTED, halo=False))
    else:
        out.append(text(x0 + 0.6, (y0 + y1) / 2, label, size=0.55, color=MUTED, rot=90, halo=False))
    return "".join(out)


def floor_svg(fl):
    out = []
    deck = fl.get("deck")
    if deck:
        out.append('<polygon points="%s" fill="#FAFAFA" stroke="%s" stroke-width="0.06"/>' % (poly(deck["outline"]), MUTED))
        sx0, sy0, sx1, sy1 = deck["stair"]
        out.append(rect(sx0, sy0, sx1, sy1, "#FAFAFA", MUTED, 0.06))
        y = sy0 + 0.9
        while y < sy1 - 0.1:
            out.append(line(sx0, y, sx1, y, MUTED, 0.04))
            y += 0.9
        ox = [p[0] for p in deck["outline"]]
        oy = [p[1] for p in deck["outline"]]
        out.append(text((min(ox) + max(ox)) / 2 + 1.2, (min(oy) + max(oy)) / 2, "Rear deck", size=0.55, color=MUTED, italic=True, halo=False))
        out.append(text(sx1 + 0.4, (sy0 + sy1) / 2, "stair down to garden", size=0.45, color=MUTED, italic=True, anchor="start", halo=False))
    stoop = fl.get("stoop")
    if stoop:
        x0, x1, depth = stoop
        y0 = D + END
        out.append(rect(x0, y0, x1, y0 + depth, "#FAFAFA", MUTED, 0.06))
        y = y0 + 2.2
        while y < y0 + depth - 0.1:
            out.append(line(x0 + 0.8, y, x1 - 0.8, y, MUTED, 0.04))
            y += 0.9
        out.append(text((x0 + x1) / 2, y0 + 1.1, "Stoop", size=0.5, color=MUTED, italic=True, halo=False))

    # masonry shell, then room fills
    out.append('<path d="M%s %s H%s V%s H%s Z M0 0 V%s H%s V0 Z" fill="%s" fill-rule="evenodd"/>'
               % (f(-SIDE), f(-END), f(W + SIDE), f(D + END), f(-SIDE), f(D), f(W), INK))
    for name, kind, pts, lab, rot in fl["rooms"]:
        out.append('<polygon points="%s" fill="%s"/>' % (poly(pts), FILL[kind]))
    for fx in fl["fixtures"]:
        if fx[0] in ("counter", "shower", "vanity", "vanity2", "vanity2v"):
            out.append(fixture(fx))
    for c in fl["chases"]:
        out.append(rect(c[0] - LAP, c[1] - LAP, c[2] + LAP, c[3] + LAP, INK))   # boxed-in cavities read as solid wall
    for s in fl["solids"]:
        out.append(rect(s[0] - LAP, s[1] - LAP, s[2] + LAP, s[3] + LAP, INK))
    for b in fl["fireboxes"]:
        out.append(rect(b[0], b[1], b[2], b[3], "#FFFFFF", INK, 0.06))
    for wl in fl["walls"]:
        t = wl[4] if len(wl) > 4 else WALL
        out.append(line(wl[0], wl[1], wl[2], wl[3], INK, t, ' stroke-linecap="square"'))
    for s in fl["stairs"]:
        out.append(stair(s))
    for w in fl["windows"]:
        out.append(window(w))
    for o in fl.get("openings", []):
        out.append(gap(*o))
    for c in fl["cased"]:
        out.append(cased(c))
    for s in fl["sliders"]:
        out.append(slider(s))
    for d in fl["doors"]:
        out.append(door(d))
    for fx in fl["fixtures"]:
        if fx[0] not in ("counter", "shower", "vanity", "vanity2", "vanity2v"):
            out.append(fixture(fx))
    for name, kind, pts, lab, rot in fl["rooms"]:
        if not lab:
            continue
        big = kind == "room"
        out.append(text(lab[0], lab[1], name, size=0.78 if big else 0.54, weight=600 if big else 500, rot=rot,
                        color="#8A5A00" if kind == "closet" else INK))
    for sn in fl.get("sensors", []):
        out.append(sensor(sn))
    yb = D + END + ((fl["stoop"][2] + 1.6) if stoop else 1.4)
    out.append(dim_line(0, yb, W, yb, feet(W)))
    out.append(dim_line(W + SIDE + 1.0, 0, W + SIDE + 1.0, D, feet(D), horiz=False))
    return "".join(out)


def legend(x, y):
    items = [
        ("Door and swing", 1.9, lambda: line(0, 0, 0, 1.5, INK, 0.1)
         + '<path d="M0 0 A1.5 1.5 0 0 1 1.5 1.5" fill="none" stroke="%s" stroke-width="0.05" stroke-dasharray="0.25 0.12"/>' % ACCENT),
        ("Cased opening", 2.0, lambda: line(0, 0.75, 1.6, 0.75, MUTED, 0.05, ' stroke-dasharray="0.35 0.2"')
         + line(0, 0.3, 0, 1.2, INK, 0.13) + line(1.6, 0.3, 1.6, 1.2, INK, 0.13)),
        ("Pocket or sliding door", 2.4, lambda: rect(0, 0.54, 0.9, 0.96, INK) + rect(0, 0.68, 0.9, 0.82, "#FFFFFF")
         + line(0.45, 0.75, 1.9, 0.75, ACCENT, 0.09)),
        ("Closet", 2.0, lambda: rect(0, 0.2, 1.6, 1.3, FILL["closet"], MUTED, 0.04)),
        ("Cabinets and built-ins", 2.0, lambda: rect(0, 0.2, 1.6, 1.3, "url(#hatch)", MUTED, 0.04)),
        ("Shower", 2.0, lambda: rect(0, 0.2, 1.6, 1.3, "url(#tile)", MUTED, 0.04)),
        ("Window", 2.0, lambda: rect(-0.25, 0.3, 1.85, 1.2, INK) + rect(0, 0.3, 1.6, 1.2, "#FFFFFF")
         + line(0, 0.64, 1.6, 0.64, INK, 0.06) + line(0, 0.86, 1.6, 0.86, INK, 0.06)),
        ("Chimney or masonry", 2.0, lambda: rect(0, 0.2, 1.6, 1.3, INK)),
        ("FP2 presence sensor and the way it faces", 1.8, lambda: sensor(("", "", 0.3, 0.75, 0))),
    ]
    out = ['<g transform="translate(%d %d) scale(%s)">' % (x, y, S)]
    lx = 0.0
    for label, width, draw in items:
        out.append('<g transform="translate(%s 0)">%s</g>' % (f(lx), draw()))
        out.append('<text x="%s" y="0.75" font-size="0.7" fill="%s" dominant-baseline="central">%s</text>' % (f(lx + width + 0.4), INK, label))
        lx += width + 0.4 + len(label) * 0.37 + 1.3
    out.append('</g>')
    return "".join(out)


def build():
    top_margin_ft = 17.6      # room above the rear wall for the deck and its stair
    floor_w = W + SIDE * 2 + 3.2
    gap_ft = 3.6
    left_px = 48
    plan_top_px = 130
    groups = []
    for i, fl in enumerate(FLOORS):
        ox = left_px + (i * (floor_w + gap_ft) + SIDE) * S
        oy = plan_top_px + top_margin_ft * S
        groups.append('<g transform="translate(%s %s) scale(%s)">%s</g>' % (f(ox), f(oy), S, floor_svg(fl)))
        groups.append(
            '<text x="%s" y="%s" font-size="20" font-weight="700" fill="%s">%s</text>'
            '<text x="%s" y="%s" font-size="12" fill="%s">%s</text>'
            % (f(ox - SIDE * S), plan_top_px + 6, INK, fl["name"], f(ox - SIDE * S), plan_top_px + 26, MUTED, fl["sheet"]))
    width = max(int(left_px * 2 + (3 * floor_w + 2 * gap_ft) * S), 1500)
    plan_bottom = plan_top_px + (top_margin_ft + D + END + 10.2) * S

    sb_y = plan_bottom + 24
    bar = ['<g transform="translate(%d %d)">' % (left_px, sb_y)]
    for i in range(10):
        bar.append('<rect x="%d" y="0" width="%d" height="8" fill="%s"/>' % (i * S, S, INK if i % 2 == 0 else "#FFFFFF"))
    bar.append('<rect x="0" y="0" width="%d" height="8" fill="none" stroke="%s" stroke-width="1"/>' % (10 * S, INK))
    for v in (0, 5, 10):
        bar.append('<text x="%d" y="24" font-size="11" fill="%s" text-anchor="middle">%d ft</text>' % (v * S, MUTED, v))
    bar.append('<text x="%d" y="8" font-size="11" fill="%s">1 ft = %d px on this board, all three floors at the same scale</text>' % (10 * S + 16, MUTED, S))
    bar.append('</g>')

    ny = sb_y + 96
    height = int(ny + 16)

    svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d" '
        'font-family="-apple-system, BlinkMacSystemFont, \'SF Pro Text\', Inter, system-ui, sans-serif">'
        '<defs>'
        '<pattern id="hatch" patternUnits="userSpaceOnUse" width="0.5" height="0.5" patternTransform="rotate(45)">'
        '<rect width="0.5" height="0.5" fill="#F2F2F4"/><line x1="0" y1="0" x2="0" y2="0.5" stroke="#A1A1A6" stroke-width="0.07"/></pattern>'
        '<pattern id="stairhatch" patternUnits="userSpaceOnUse" width="0.4" height="0.4" patternTransform="rotate(-45)">'
        '<rect width="0.4" height="0.4" fill="#FFFFFF"/><line x1="0" y1="0" x2="0" y2="0.4" stroke="#C7C7CC" stroke-width="0.05"/></pattern>'
        '<pattern id="tile" patternUnits="userSpaceOnUse" width="0.5" height="0.5">'
        '<rect width="0.5" height="0.5" fill="#EAF2FB"/><path d="M0 0H0.5M0 0V0.5" stroke="#B7CDE6" stroke-width="0.05" fill="none"/></pattern>'
        '</defs>'
        '<rect width="100%%" height="100%%" fill="#FFFFFF"/>'
        '<text x="%d" y="58" font-size="30" font-weight="700" fill="%s">Sherwani Manor floor plans</text>'
        '<text x="%d" y="86" font-size="14" fill="%s">An example house, to scale. Rear at the top, street at the bottom.</text>'
        '%s%s%s</svg>'
        % (width, height, width, height, left_px, INK, left_px, MUTED,
           "".join(groups), "".join(bar), legend(left_px, sb_y + 44)))
    return svg, width, height


def main():
    svg, width, height = build()
    here = Path(__file__).resolve().parent
    (here / "FloorPlan.svg").write_text(svg, encoding="utf-8")
    print("wrote FloorPlan.svg (%dx%d)" % (width, height))
    # Keep the app's floor plan in step with the drawing.
    import export_app_layout
    app_file = export_app_layout.write(FLOORS, W=W, D=D, SIDE=SIDE, END=END, WALL=WALL, LAP=LAP)
    print("wrote %s" % app_file.relative_to(here.parents[1]))


if __name__ == "__main__":
    main()
