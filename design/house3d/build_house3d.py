#!/usr/bin/env python3
"""Build the 3D model of the house that the app draws as a white sketch (Resources/House3D.json).

Everything in plan (footprint, wall thickness, window and door positions, the stoop, the rear deck
and its stair) comes from design/floorplan/build_floorplan.py, so the model stays in step with the
floor plan. Units are feet, in the plan's system, with z up:

    x = 0 at the stair-side party wall, y = 0 at the rear wall, y = D at the street facade,
    z = 0 at the finished basement floor

The plan has no heights, so they are set here. This house is invented; put your own in.

Run:  python3 design/house3d/build_house3d.py

It also writes House3D.html from viewer.template.html, to look at the model in a browser.
"""
import json
import sys
from contextlib import contextmanager
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "floorplan"))
import build_floorplan as fp  # noqa: E402

W, D, SIDE, END = fp.W, fp.D, fp.SIDE, fp.END

# --- Levels (ft above the basement floor) ---------------------------------------------------
GARDEN_FLOOR = 0.0            # the basement, and the garden behind the house
PARLOR_FLOOR = 8.5
SECOND_FLOOR = 19.5
THIRD_FLOOR = 29.5
THIRD_CEILING = 38.0
ROOF_DECK = 39.5
ROOF_REAR = 40.5              # top of the rear wall
ROOF_FRONT = 43.0             # top of the cornice
SIDEWALK = 3.0
PARTY_WALL_TOP = 43.5
PARTY_WALL_REAR = 41.0
CEILING = {"garden": 7.5, "parlor": 18.5, "bedroom": 28.5, "top": THIRD_CEILING}
FLOOR = {"garden": GARDEN_FLOOR, "parlor": PARLOR_FLOOR, "bedroom": SECOND_FLOOR, "top": THIRD_FLOOR}

WINDOW_Z = {                  # frame sill and head
    "garden": (3.6, 7.0), "parlor": (10.8, 16.6), "bedroom": (21.8, 27.4), "top": (31.8, 36.8),
}
CORNICE = (39.6, 41.2, 41.6, 42.8)    # frieze bottom, frieze top, bed moulding top, crown top

# --- The front door, the stoop and the deck -------------------------------------------------
DOOR_TOP = 16.6               # the head of the opening, with its transom
DOOR_LEAF_TOP = 15.4
PILASTER = 0.8                # width of the pilaster each side of the door
STOOP_RISERS = 9
STOOP_LANDING = 1.5           # depth of the landing at the door
DECK = 8.3
DECK_RISERS = 14
RAIL = 3.0
RECESS = 0.5                  # how far the glass sits behind the face of the wall

# --- On the roof ----------------------------------------------------------------------------
SKYLIGHT = (0.5, 16.0, 4.5, 21.0)
VENT = (17.0, 8.0)

# --- The inside -----------------------------------------------------------------------------
# The two party walls are in the model but marked, so the viewer can take them away to show the
# rooms: it hides them as soon as you zoom in from the opening view.
DOOR_HEAD, CASED_HEAD = 7.0, 8.0
FIXTURE_HEIGHT = {"counter": 3.0, "island": 3.0, "vanity": 2.8, "vanity2": 2.8, "vanity2v": 2.8}
APPLIANCE_HEIGHT = {"Fridge": 6.0}    # any other appliance is counter height
TALL = 7.0                    # closet shelving, shower glass
STAIR_WIDTH = 3.2
# Where each flight starts and ends along the stair-side wall: (y, z, y, z).
FLIGHTS = [
    (26.6, GARDEN_FLOOR, 14.8, PARLOR_FLOOR),
    (26.6, PARLOR_FLOOR, 14.8, SECOND_FLOOR),
    (26.6, SECOND_FLOOR, 14.8, THIRD_FLOOR),
]
# The basement has no plan of its own: one open room under the house, with its rear windows.
GARDEN = {"id": "garden", "rooms": [], "walls": [(7, 0, 7, 13), (7, 13, W, 13)], "solids": [], "chases": [],
          "fireboxes": [], "fixtures": [], "doors": [("h", 13, 9.0, 11.8, "a", 1)]}
GARDEN_REAR_WINDOWS = [(2.5, 5.7), (19.0, 22.2)]
GARDEN_REAR_DOOR = (8.2, 11.0)

boxes, lines = [], []
# The street and garden walls are marked as well, with everything fixed to them (glass, sills,
# lintels, the cornice, the front door surround). The app takes them away when a floor is chosen,
# so the rooms show from the front and the back too. While this is on, box() and line() mark
# what they make.
marking = {"facade": False}


@contextmanager
def facade_parts():
    marking["facade"] = True
    try:
        yield
    finally:
        marking["facade"] = False


def box(x0, y0, z0, x1, y1, z1, kind="wall", edges=True, z1_rear=None, party=False):
    """A solid. With z1_rear its top slopes, from z1_rear at y0 up to z1 at y1."""
    b = {"a": [x0, y0, z0], "b": [x1, y1, z1], "k": kind, "e": edges}
    if z1_rear is not None:
        b["r"] = z1_rear
    if party:
        b["p"] = 1
    if marking["facade"]:
        b["f"] = 1
    boxes.append(b)


def line(a, b, long=False, party=False):
    item = [list(a), list(b), 1 if long else 0, 1 if party else 0]
    if marking["facade"]:
        item.append(1)
    lines.append(item)


def rect_y(x0, x1, z0, z1, y):
    """A rectangle in a facade plane (constant y)."""
    line((x0, y, z0), (x1, y, z0)); line((x1, y, z0), (x1, y, z1))
    line((x1, y, z1), (x0, y, z1)); line((x0, y, z1), (x0, y, z0))


def opening(x0, x1, z0, z1, kind="window", cols=3, rows=4, lintel=True, sill=True, bars=(), posts=()):
    """A hole in a facade. cols and rows are the panes; bars and posts are extra frame members
    at the given heights and x positions."""
    return dict(x0=x0, x1=x1, z0=z0, z1=z1, kind=kind, cols=cols, rows=rows, lintel=lintel, sill=sill,
                bars=bars, posts=posts)


def facade(side, bands, top, courses, brick_from=None):
    """One street or garden wall: solid pieces around the openings, glass, sills, lintels and lines.

    bands: (z_bottom, z_top, [opening, ...]) from the ground up. Bands from brick_from up are
    brick; anything lower is the smooth stone base.
    """
    with facade_parts():
        _facade(side, bands, top, courses, brick_from)


def _facade(side, bands, top, courses, brick_from):
    if side == "front":
        y_in, y_out, out = D, D + END, 1
    else:
        y_in, y_out, out = 0, -END, -1
    ya, yb = sorted((y_in, y_out))
    y_glass = y_out - out * RECESS
    for zb, zt, openings in bands:
        k = "brick" if brick_from is not None and zb >= brick_from - 0.01 else "wall"
        x = -SIDE
        for o in sorted(openings, key=lambda o: o["x0"]):
            x0, x1, z0, z1 = o["x0"], o["x1"], o["z0"], o["z1"]
            box(x, ya, zb, x0, yb, zt, kind=k, edges=False)         # pier
            if z0 > zb:
                box(x0, ya, zb, x1, yb, z0, kind=k, edges=False)    # below the opening
            box(x0, ya, z1, x1, yb, zt, kind=k, edges=False)        # above the opening
            g0, g1 = sorted((y_glass, y_glass - out * 0.1))
            box(x0, g0, z0, x1, g1, z1, kind="door" if o["kind"] == "door" else "glass", edges=False)
            rect_y(x0, x1, z0, z1, y_out)
            rect_y(x0, x1, z0, z1, y_glass)
            for cx in (x0, x1):
                for cz in (z0, z1):
                    line((cx, y_out, cz), (cx, y_glass, cz))
            zbar = max(o["bars"]) if o["bars"] else z1              # panes stop under a transom
            for i in range(1, o["cols"]):
                px = x0 + (x1 - x0) * i / o["cols"]
                line((px, y_glass, z0), (px, y_glass, zbar))
            for i in range(1, o["rows"]):
                pz = z0 + (zbar - z0) * i / o["rows"]
                line((x0, y_glass, pz), (x1, y_glass, pz))
            for pz in o["bars"]:
                line((x0, y_glass, pz), (x1, y_glass, pz))
            for px in o["posts"]:
                line((px, y_glass, z0), (px, y_glass, z1))
            if o["sill"]:
                s0, s1 = sorted((y_out, y_out + out * 0.3))
                box(x0 - 0.3, s0, z0 - 0.35, x1 + 0.3, s1, z0, kind="stone")
            if o["lintel"]:
                l0, l1 = sorted((y_out, y_out + out * 0.35))
                box(x0 - 0.4, l0, z1 + 0.15, x1 + 0.4, l1, z1 + 0.85, kind="stone")
            x = x1
        box(x, ya, zb, W + SIDE, yb, zt, kind=k, edges=False)       # last pier
    box(-SIDE, ya, bands[-1][1], W + SIDE, yb, top, kind="wall" if brick_from is None else "brick", edges=False)   # parapet
    for z in courses:
        line((-SIDE, y_out, z), (W + SIDE, y_out, z))


def slab(z0, z1, hole=None):
    """A floor, with a hole (y from, y to) against the stair-side wall where a stair comes through."""
    if not hole:
        return box(0, 0, z0, W, D, z1, kind="floor")
    box(STAIR_WIDTH, 0, z0, W, D, z1, kind="floor")
    box(0, 0, z0, STAIR_WIDTH, hole[0], z1, kind="floor")
    box(0, hole[1], z0, STAIR_WIDTH, D, z1, kind="floor")


def flight(x0, x1, ya, za, yb, zb):
    """Open treads from (ya, za) to (yb, zb), with a stringer each side."""
    n = max(2, round(abs(zb - za) / 0.63))
    for i in range(1, n + 1):
        z = za + (zb - za) * i / n
        y0, y1 = sorted((ya + (yb - ya) * (i - 1) / n, ya + (yb - ya) * i / n))
        box(x0, y0, z - 0.15, x1, y1, z, kind="deck")
    for x in (x0, x1):
        line((x, ya, za), (x, yb, zb))
        line((x, ya, za + RAIL), (x, yb, zb + RAIL))


def gaps_in(axis, at, a, b, fl):
    """The doorways that cut a wall running from a to b along the line `at`: (from, to, head)."""
    out = []
    for key, head in (("doors", DOOR_HEAD), ("sliders", DOOR_HEAD), ("openings", DOOR_HEAD), ("cased", CASED_HEAD)):
        for d in fl.get(key, []):
            if d[0] == axis and abs(d[1] - at) < 0.3 and d[3] > a and d[2] < b:
                out.append((max(d[2], a), min(d[3], b), head))
    return sorted(out)


def interior(fl):
    """One floor's partitions (with their doorways), chimney breasts, stairs and fixtures."""
    zf, zc = FLOOR[fl["id"]], CEILING[fl["id"]]
    for w in fl["walls"]:
        x0, y0, x1, y1 = w[:4]
        t = (w[4] if len(w) > 4 else fp.WALL) / 2
        axis = "v" if abs(x1 - x0) < 0.01 else "h"
        at, a, b = (x0, y0, y1) if axis == "v" else (y0, x0, x1)
        a, b = sorted((a, b))

        def piece(p, q, z0, z1):
            if q - p < 0.02:
                return
            if axis == "v":
                box(at - t, p, z0, at + t, q, z1, kind="partition")
            else:
                box(p, at - t, z0, q, at + t, z1, kind="partition")

        cursor = a
        for g0, g1, head in gaps_in(axis, at, a, b, fl):
            piece(cursor, g0, zf, zc)
            piece(g0, g1, zf + head, zc)                            # the wall over the doorway
            cursor = max(cursor, g1)
        piece(cursor, b, zf, zc)
    for x0, y0, x1, y1 in fl["solids"]:
        box(x0, y0, zf, x1, y1, zc, kind="chimney")                 # chimney breasts
    for x0, y0, x1, y1 in fl["chases"]:
        box(x0, y0, zf, x1, y1, zc, kind="partition")
    for x0, y0, x1, y1 in fl["fireboxes"]:
        box(x0 - 0.06, y0, zf, x0, y1, zf + 2.8, kind="door")
    closets = [r[2] for r in fl["rooms"] if r[1] == "closet"]

    def in_closet(x, y):
        return any(min(p[0] for p in c) <= x <= max(p[0] for p in c) and min(p[1] for p in c) <= y <= max(p[1] for p in c)
                   for c in closets)

    for fx in fl["fixtures"]:
        kind = fx[0]
        if kind == "toilet":
            x, y, facing = fx[1:]
            dx, dy = {"E": (1, 0), "W": (-1, 0), "N": (0, -1), "S": (0, 1)}[facing]
            xa, xb = sorted((x, x + dx * 2.0)) if dx else (x - 0.7, x + 0.7)
            ya, yb = sorted((y, y + dy * 2.0)) if dy else (y - 0.7, y + 0.7)
            box(xa, ya, zf, xb, yb, zf + 1.4, kind="stone")
            continue
        x0, y0, x1, y1 = fx[1:5]
        if kind == "glass":
            box(x0 - 0.03, y0, zf, x1 + 0.03, y1, zf + TALL, kind="glass")
        elif kind == "shower":
            box(x0, y0, zf, x1, y1, zf + 0.3, kind="stone")
            for cx, cy in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
                line((cx, cy, zf), (cx, cy, zf + TALL))
            for a, b in (((x0, y0), (x1, y0)), ((x1, y0), (x1, y1)), ((x1, y1), (x0, y1)), ((x0, y1), (x0, y0))):
                line((a[0], a[1], zf + TALL), (b[0], b[1], zf + TALL))
        elif kind == "post":
            box(x0, y0, zf, x1, y1, zc, kind="partition")
        elif kind == "appliance":
            box(x0, y0, zf, x1, y1, zf + APPLIANCE_HEIGHT.get(fx[5], 3.0), kind="stone")
        elif kind == "tall":
            box(x0, y0, zf, x1, y1, zf + TALL, kind="stone")
        elif kind in FIXTURE_HEIGHT:
            tall = kind == "counter" and in_closet((x0 + x1) / 2, (y0 + y1) / 2)
            box(x0, y0, zf, x1, y1, zf + (TALL if tall else FIXTURE_HEIGHT[kind]), kind="stone")


def build():
    plan = {fl["id"]: fl for fl in fp.FLOORS}

    def windows(fid, side):
        z0, z1 = WINDOW_Z[fid]
        return [opening(x0, x1, z0, z1) for s, x0, x1 in plan[fid]["windows"] if s == side]

    front_door_plan = next(d for d in plan["parlor"]["doors"] if d[0] == "h" and d[1] == D)
    rear_door = next(d for d in plan["parlor"]["doors"] if d[0] == "h" and d[1] == 0)
    door_x0, door_x1 = front_door_plan[2] - 0.4, front_door_plan[3] + 0.4

    # Street facade. The basement windows sit under the parlor windows, with plain surrounds.
    garden_front = [opening(o["x0"], o["x1"], *WINDOW_Z["garden"], lintel=False, sill=False)
                    for o in windows("parlor", "front")]
    facade("front", [
        (GARDEN_FLOOR, PARLOR_FLOOR, garden_front),
        (PARLOR_FLOOR, SECOND_FLOOR, windows("parlor", "front") + [
            opening(door_x0, door_x1, PARLOR_FLOOR, DOOR_TOP, kind="door", cols=1, rows=1, lintel=False, sill=False)]),
        (SECOND_FLOOR, THIRD_FLOOR, windows("bedroom", "front")),
        (THIRD_FLOOR, ROOF_DECK, windows("top", "front")),
    ], ROOF_FRONT, courses=[PARLOR_FLOOR], brick_from=PARLOR_FLOOR)

    # Garden facade.
    facade("rear", [
        (GARDEN_FLOOR, PARLOR_FLOOR, [opening(x0, x1, *WINDOW_Z["garden"]) for x0, x1 in GARDEN_REAR_WINDOWS] + [
            opening(*GARDEN_REAR_DOOR, GARDEN_FLOOR, DOOR_HEAD, kind="door", cols=1, rows=1, sill=False)]),
        (PARLOR_FLOOR, SECOND_FLOOR, windows("parlor", "rear") + [
            opening(rear_door[2], rear_door[3], PARLOR_FLOOR, WINDOW_Z["parlor"][1], kind="glassdoor", cols=1, rows=1,
                    sill=False, bars=(PARLOR_FLOOR + DOOR_HEAD,))]),
        (SECOND_FLOOR, THIRD_FLOOR, windows("bedroom", "rear")),
        (THIRD_FLOOR, ROOF_DECK, windows("top", "rear")),
    ], ROOF_REAR, courses=[ROOF_REAR - 1.2])

    # The body between the two facades, the party-wall parapets, and the outline of the block.
    yr, yf = -END, D + END
    for x0, x1 in ((-SIDE, 0), (W, W + SIDE)):                      # the party walls and their parapets
        box(x0, 0, GARDEN_FLOOR, x1, D, ROOF_DECK, edges=False, party=True)
        box(x0, yr, ROOF_DECK, x1, yf, PARTY_WALL_TOP, edges=False, z1_rear=PARTY_WALL_REAR, party=True)
    for x in (0, W):                                                # inside edge of the parapets
        line((x, 0, PARTY_WALL_REAR), (x, D, PARTY_WALL_TOP), party=True)
    for x in (-SIDE, W + SIDE):
        line((x, yf, SIDEWALK), (x, yf, ROOF_FRONT), long=True)
        line((x, yr, GARDEN_FLOOR), (x, yr, ROOF_REAR), long=True)
        line((x, yr, SIDEWALK), (x, yf, SIDEWALK), long=True)
        line((x, yr, PARTY_WALL_REAR), (x, yf, PARTY_WALL_TOP), long=True, party=True)
        line((x, yf, ROOF_FRONT), (x, yf, PARTY_WALL_TOP), party=True)
        line((x, yr, ROOF_REAR), (x, yr, PARTY_WALL_REAR), party=True)

    # Floors, with the stair openings, and everything on them.
    slab(GARDEN_FLOOR - 0.3, GARDEN_FLOOR)
    slab(CEILING["garden"], PARLOR_FLOOR, hole=(FLIGHTS[0][2], FLIGHTS[0][0]))
    slab(CEILING["parlor"], SECOND_FLOOR, hole=(FLIGHTS[1][2], FLIGHTS[1][0]))
    slab(CEILING["bedroom"], THIRD_FLOOR, hole=(FLIGHTS[2][2], FLIGHTS[2][0]))
    slab(CEILING["top"], ROOF_DECK)
    for fl in [GARDEN] + fp.FLOORS:
        interior(fl)
    for ya, za, yb, zb in FLIGHTS:
        flight(0, STAIR_WIDTH, ya, za, yb, zb)
    # The steep stair up to the roof hatch.
    roof_stair = next(st for st in plan["top"]["stairs"] if st[4].get("note") == "to roof")
    flight(roof_stair[0], roof_stair[2], roof_stair[1], THIRD_FLOOR, roof_stair[3], CEILING["top"])
    line((-SIDE, yf, SIDEWALK), (W + SIDE, yf, SIDEWALK), long=True)
    line((-SIDE, yr, GARDEN_FLOOR), (W + SIDE, yr, GARDEN_FLOOR), long=True)
    line((-SIDE, yr, ROOF_REAR), (W + SIDE, yr, ROOF_REAR), long=True)
    line((0, 0, ROOF_REAR), (W, 0, ROOF_REAR))

    with facade_parts():
        # Cornice: a panelled frieze, a bed moulding with brackets, and the crown.
        f0, f1, bed, crown = CORNICE
        box(0.6, yf, f0, W - 0.6, yf + 0.25, f1, kind="stone")
        box(-SIDE + 0.3, yf, f1, W + SIDE - 0.3, yf + 0.6, bed, kind="stone")
        box(-SIDE - 0.3, yf, bed, W + SIDE + 0.3, yf + 1.3, crown, kind="stone")
        n = 30
        for i in range(n):                                              # dentils
            bx = -SIDE + 0.5 + (W + 2 * SIDE - 1.3) * i / (n - 1)
            box(bx, yf + 0.6, f1 + 0.05, bx + 0.3, yf + 0.9, bed, kind="stone")

        # Front door surround: two pilasters carrying a plain entablature, and the door itself.
        for x0, x1 in ((door_x0 - PILASTER, door_x0), (door_x1, door_x1 + PILASTER)):
            box(x0, yf, PARLOR_FLOOR, x1, yf + 0.5, DOOR_TOP, kind="stone")
        for grow, z0, z1, out in ((0.1, 0, 0.7, 0.6), (0.3, 0.7, 1.0, 0.9), (0.15, 1.0, 1.8, 0.7), (0.6, 1.8, 2.1, 1.2)):
            box(door_x0 - PILASTER - grow, yf, DOOR_TOP + z0, door_x1 + PILASTER + grow, yf + out, DOOR_TOP + z1, kind="stone")
        yg = yf - RECESS + 0.06                                         # just proud of the door
        x0, x1 = front_door_plan[2:4]
        rect_y(x0, x1, PARLOR_FLOOR, DOOR_LEAF_TOP, yg)
        rect_y(x0 + 0.5, x1 - 0.5, PARLOR_FLOOR + 3.2, DOOR_LEAF_TOP - 0.5, yg)
        rect_y(x0 + 0.5, x1 - 0.5, PARLOR_FLOOR + 0.6, PARLOR_FLOOR + 2.6, yg)
        line((door_x0, yg, DOOR_LEAF_TOP + 0.3), (door_x1, yg, DOOR_LEAF_TOP + 0.3))

    # On the roof: skylight, the hatch over the roof stair, a flue over each chimney and the vent stack.
    x0, y0, x1, y1 = SKYLIGHT
    box(x0, y0, ROOF_DECK, x1, y1, ROOF_DECK + 0.8, kind="stone")
    apex = ((x0 + x1) / 2, (y0 + y1) / 2, ROOF_DECK + 2.2)
    for cx, cy in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
        line((cx, cy, ROOF_DECK + 0.8), apex)
    x0, y0, x1, y1 = roof_stair[:4]
    box(x0, y0, ROOF_DECK, x1, y1, ROOF_DECK + 1.0, kind="stone")
    for x0, y0, x1, y1 in plan["parlor"]["solids"]:
        mid = (y0 + y1) / 2
        box(W - 0.8, mid - 1.2, ROOF_DECK, W + SIDE, mid + 1.2, PARTY_WALL_TOP + 0.9, kind="chimney")
    vx, vy = VENT
    box(vx - 0.7, vy - 0.7, ROOF_DECK, vx + 0.7, vy + 0.7, ROOF_DECK + 3.4, kind="stone")
    box(vx - 1.0, vy - 1.0, ROOF_DECK + 3.4, vx + 1.0, vy + 1.0, ROOF_DECK + 3.9, kind="stone")

    # Stoop: a landing at the front door, then the steps down to the sidewalk between two low walls.
    x0, x1, depth = plan["parlor"]["stoop"]
    rise = (PARLOR_FLOOR - SIDEWALK) / STOOP_RISERS
    tread = (depth - STOOP_LANDING) / (STOOP_RISERS - 1)
    box(x0, yf, SIDEWALK, x1, yf + STOOP_LANDING, PARLOR_FLOOR, kind="stone")
    for i in range(1, STOOP_RISERS):
        y = yf + STOOP_LANDING + (i - 1) * tread
        box(x0, y, SIDEWALK, x1, y + tread, PARLOR_FLOOR - i * rise, kind="stone")
        for sx in (x0 - 0.5, x1):
            box(sx, y, SIDEWALK, sx + 0.5, y + tread, PARLOR_FLOOR - i * rise + 0.5, kind="stone")
    for rx in (x0 - 0.25, x1 + 0.25):                               # iron handrails
        y_top, y_end = yf + 0.2, yf + depth
        for down in (0, 0.3):
            line((rx, y_top, PARLOR_FLOOR + RAIL - down), (rx, yf + STOOP_LANDING, PARLOR_FLOOR + RAIL - down))
            line((rx, yf + STOOP_LANDING, PARLOR_FLOOR + RAIL - down), (rx, y_end, SIDEWALK + rise + RAIL - down))
        for i in range(STOOP_RISERS):
            y = yf + STOOP_LANDING + i * tread - 0.1
            z = PARLOR_FLOOR - i * rise
            line((rx, y, z), (rx, y, z + RAIL))

    # Rear deck at the parlor floor, with its stair down to the garden.
    deck = plan["parlor"]["deck"]
    dx = [p[0] for p in deck["outline"]]
    dy = [p[1] for p in deck["outline"]]
    dx0, dx1, dy0, dy1 = min(dx), max(dx), min(dy), max(dy)
    box(dx0, dy0, DECK - 0.6, dx1, dy1, DECK, kind="deck")
    for px in (dx0, dx1 - 0.4):
        box(px, dy0, GARDEN_FLOOR, px + 0.4, dy0 + 0.4, DECK - 0.6, kind="deck")
    sx0, sy0, sx1, sy1 = deck["stair"]                              # sy1 is the deck edge
    edge = [(dx0, dy1), (dx0, dy0), (sx0, dy0), None, (sx1, dy0), (dx1, dy0), (dx1, dy1)]
    for a, b in zip(edge, edge[1:]):
        if a and b:
            line((a[0], a[1], DECK + RAIL), (b[0], b[1], DECK + RAIL))
            line((a[0], a[1], DECK + 0.3), (b[0], b[1], DECK + 0.3))
            pickets = max(1, round((abs(b[0] - a[0]) + abs(b[1] - a[1])) / 0.6))
            for i in range(pickets + 1):
                px, py = a[0] + (b[0] - a[0]) * i / pickets, a[1] + (b[1] - a[1]) * i / pickets
                line((px, py, DECK + 0.3), (px, py, DECK + RAIL))
    run = (sy1 - sy0) / (DECK_RISERS - 1)
    drop = (DECK - GARDEN_FLOOR) / DECK_RISERS
    for i in range(1, DECK_RISERS):
        zt = DECK - i * drop
        box(sx0, sy1 - i * run, zt - 0.15, sx1, sy1 - (i - 1) * run, zt, kind="deck")
    for x in (sx0, sx1):
        line((x, sy1, DECK - 0.3), (x, sy0, GARDEN_FLOOR))          # stringers
        line((x, sy1, DECK + RAIL), (x, sy0, GARDEN_FLOOR + drop + RAIL))   # handrails
        line((x, sy0, GARDEN_FLOOR), (x, sy0, GARDEN_FLOOR + drop + RAIL))

    return {
        "boxes": boxes, "lines": lines,
        "footprint": [-SIDE, -END, W + SIDE, D + END],
        "sidewalk": SIDEWALK, "garden": GARDEN_FLOOR, "top": PARTY_WALL_TOP, "roof": ROOF_DECK,
    }


APP_MODEL = HERE.parents[1] / "app" / "SherwaniManor" / "Resources" / "House3D.json"


def round_all(value):
    """Rounds every number to a hundredth of an inch or so, which keeps the app's copy small."""
    if isinstance(value, float):
        return round(value, 3)
    if isinstance(value, list):
        return [round_all(v) for v in value]
    if isinstance(value, dict):
        return {k: round_all(v) for k, v in value.items()}
    return value


def write_app_model(model):
    """The app's copy: the same solids and lines, plus each floor's level and ceiling, so the app
    can lift off the floors above the one being looked at. Room outlines come from the app's own
    floor plan (HouseLayoutData.swift), which is in the same feet."""
    app = dict(model)
    app["floors"] = [{"id": fid, "level": FLOOR[fid], "ceiling": CEILING[fid]} for fid in ("parlor", "bedroom", "top")]
    APP_MODEL.parent.mkdir(parents=True, exist_ok=True)
    APP_MODEL.write_text(json.dumps(round_all(app), separators=(",", ":")), encoding="utf-8")


def main():
    model = build()
    write_app_model(model)
    data = json.dumps(model, separators=(",", ":"))
    html = (HERE / "viewer.template.html").read_text(encoding="utf-8").replace("/*MODEL*/null", data)
    (HERE / "House3D.html").write_text(html, encoding="utf-8")
    fx0, fy0, fx1, fy1 = model["footprint"]
    print("wrote House3D.html: %d solids, %d lines; %.2f x %.2f ft footprint; cornice %.1f ft above the sidewalk"
          % (len(boxes), len(lines), fx1 - fx0, fy1 - fy0, ROOF_FRONT - SIDEWALK))


if __name__ == "__main__":
    main()
