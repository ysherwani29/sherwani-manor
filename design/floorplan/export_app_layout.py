"""Write the app's floor plan geometry from the plan data in build_floorplan.py.

build_floorplan.py calls write() every time it runs, so the app's floor plan
(app/SherwaniManor/Model/HouseLayoutData.swift) always matches the drawing.
Walls are cut at every door and opening here, so the app only has to fill rectangles.
"""
from pathlib import Path

APP_FILE = Path(__file__).resolve().parents[2] / "app" / "SherwaniManor" / "Model" / "HouseLayoutData.swift"
# The same floors and rooms (ids, names, aliases, in plan order) for the Home Assistant integration
# that works out who is home and where (homeassistant/custom_components/sherwani_presence).
PRESENCE_FILE = (Path(__file__).resolve().parents[2] / "homeassistant" / "custom_components"
                 / "sherwani_presence" / "layout.json")

# Home Assistant's names for the floors where they differ from the app's (Bermuda reads the Parlor
# Floor as the "First Floor"). Only the integration's layout carries these; the app keeps its own in
# HouseLayout.floorAliases.
FLOOR_ALIASES = {"parlor": ["First Floor"]}

# Room ids are the room name in snake_case, except for rooms renamed since their ids were set
# (ids never change, so saved settings and Home Assistant matching keep working).
ROOM_IDS = {
    ("parlor", "Entry Hallway"): "entry_hall",
    ("bedroom", "Guest En-suite"): "bath_2", ("bedroom", "Hallway"): "hall_2",
    ("bedroom", "Primary\nEn-suite"): "primary_bath",
    ("top", "Bathroom"): "bath_3", ("top", "Landing"): "hall_3",
}

# Other names for the same room: the presence sensors' names, and names Home Assistant may use.
ALIASES = {
    "entry_hall": ["Entry Hall", "Parlor Hallway"],
    "bath_2": ["Bath", "Guest Bath"],
    "primary_bath": ["Primary Bath", "Master Bath"],
    "bath_3": ["Bath", "Third Floor Bath"],
    "living_room": ["Front Room"],
    "guest_bedroom": ["Bedroom 2"],
    "hall_2": ["Hall", "Second Floor Hallway"],
    "primary_bedroom": ["Master Bedroom"],
    "office": ["Study"],
    "hall_3": ["Hall", "Third Floor Landing"],
}

# The app draws the plan on its side (street on the left) and much smaller than the drawing,
# so some labels move, shorten or turn. Anything not listed uses the drawing's label.
APP_LABELS = {              # room id -> (x, y) in feet
    "kitchen": (15.0, 26.0),
    "powder_room": (9.4, 15.4),
    "entry_hall": (5.1, 23.6),
    "vestibule": (3.9, 32.6),
    "bath_2": (16.6, 16.6),
    "primary_bath": (18.6, 2.8),
    "primary_closet": (19.0, 10.2),
    "bath_3": (16.6, 16.6),
    "laundry": (10.4, 17.2),
    "hall_2": (6.2, 21.6),
    "hall_3": (5.8, 21.6),
}
APP_LABEL_TEXT = {          # room id -> shorter or stacked label
    "powder_room": "Powder\nRoom",
    "entry_closet": "Closet",
    "hall_closet": "Closet",
    "primary_bath": "Primary\nEn-suite",
}
APP_LABEL_SIZE = {"primary_bath": 8.0}   # points, where the usual size does not fit
APP_LABEL_VERTICAL = set()               # room ids whose labels are turned to run across the house
APP_HIDDEN_ROOM_LABELS = {"vestibule"}   # rooms the app draws without a name
APP_SHOWS_CLOSET_LABELS = False          # closets are drawn (shaded) but not named
# Spaces that are in the plan and the 3D model but left out of the app's room lists.
APP_UNLISTED_ROOMS = {"entry_closet", "hall_closet", "roof_stair"}

# Where people markers go. By default they sit beside the label; these rooms need another spot.
APP_MARKERS = {
    "powder_room": (9.4, 17.0),
    "entry_hall": (5.1, 17.6),
    "entry_closet": (8.6, 24.0),
    "vestibule": (3.9, 34.4),
    "bath_2": (18.9, 16.6),
    "hall_2": (6.2, 16.2),
    "primary_bath": (18.6, 4.4),
    "hall_closet": (10.2, 16.0),
    "primary_closet": (20.8, 10.2),
    "bath_3": (18.9, 16.6),
    "hall_3": (5.8, 16.2),
    "laundry": (12.0, 17.2),
}
MARKER_OFFSET = 2.3         # feet toward the far wall, which is "below the label" on the app's plan

# Labels the drawing has but the app leaves off, to keep the small plan uncluttered.
APP_SHOWS_STAIR_LABELS = False                       # "UP" and "DN"
APP_HIDDEN_FIXTURE_LABELS = {"Island", "Range", "Fridge"}

# Doors the app treats specially, matched to the plan data by (floor id, axis, at, from).
#   id      names the door, so the app can tie a contact sensor and a lock to it (see HouseConfig.swift)
#   closed  drawn shut unless a sensor reports it open; the drawing itself shows every door open
#   badge   where the lock icon goes on the plan, in feet
APP_DOORS = [
    {"match": ("parlor", "h", 36.0, 2.5), "id": "front_door", "closed": True, "badge": (3.9, 33.4)},
    {"match": ("parlor", "h", 0.0, 14.5), "id": "deck_door", "closed": True},
    {"match": ("parlor", "v", 7, 22.6), "id": "entry_closet_door", "closed": True},
    {"match": ("bedroom", "v", 9, 13.8), "id": "hall_closet_door", "closed": True},
]

# The same for pocket and sliding doors. The drawing shows them half open.
APP_SLIDING_DOORS = [
    {"match": ("bedroom", "v", 16, 9.4), "id": "primary_closet_door", "closed": True},
]


def room_id(floor_id, name):
    if (floor_id, name) in ROOM_IDS:
        return ROOM_IDS[(floor_id, name)]
    out = "".join(ch.lower() if ch.isalnum() else "_" for ch in name)
    return "_".join(part for part in out.split("_") if part)


def n(v):
    s = ("%.3f" % v).rstrip("0")
    return s + "0" if s.endswith(".") else s


def pt(x, y):
    return "p(%s, %s)" % (n(x), n(y))


def rc(r):
    return "r(%s, %s, %s, %s)" % (n(r[0]), n(r[1]), n(r[2]), n(r[3]))


def quote(s):
    return '"%s"' % s.replace("\\", "\\\\").replace('"', '\\"')


def subtract(lo, hi, cuts):
    """The parts of [lo, hi] left after removing each (a, b) in cuts."""
    out, cur = [], lo
    for a, b in sorted((max(a, lo), min(b, hi)) for a, b in cuts if b > lo and a < hi):
        if a > cur:
            out.append((cur, a))
        cur = max(cur, b)
    if cur < hi:
        out.append((cur, hi))
    return out


def wall_rects(wall, gaps, WALL):
    x0, y0, x1, y1 = wall[:4]
    t = wall[4] if len(wall) > 4 else WALL
    vertical = abs(x0 - x1) < 1e-6
    at = x0 if vertical else y0
    lo, hi = (min(y0, y1), max(y0, y1)) if vertical else (min(x0, x1), max(x0, x1))
    axis = "v" if vertical else "h"
    cuts = [(a, b) for ax, at2, a, b in gaps if ax == axis and abs(at2 - at) < 0.25]
    rects = []
    for s, e in subtract(lo, hi, cuts):
        # Square off the real ends of the wall so corners join; leave door jambs flush.
        s2 = s - t / 2 if abs(s - lo) < 1e-6 else s
        e2 = e + t / 2 if abs(e - hi) < 1e-6 else e
        rects.append((at - t / 2, s2, at + t / 2, e2) if vertical else (s2, at - t / 2, e2, at + t / 2))
    return rects


def toilet_parts(x, y, facing):
    dx, dy = {"E": (1, 0), "W": (-1, 0), "S": (0, 1), "N": (0, -1)}[facing]
    tw, td, bl = 1.5, 0.6, 1.3
    if dx:
        tank = (min(x, x + dx * td), y - tw / 2, max(x, x + dx * td), y + tw / 2)
        cx = x + dx * (td + bl / 2)
        bowl = (cx - bl / 2, y - 0.55, cx + bl / 2, y + 0.55)
    else:
        tank = (x - tw / 2, min(y, y + dy * td), x + tw / 2, max(y, y + dy * td))
        cy = y + dy * (td + bl / 2)
        bowl = (x - 0.55, cy - bl / 2, x + 0.55, cy + bl / 2)
    return tank, bowl


def basin(cx, cy):
    return (cx - 0.55, cy - 0.42, cx + 0.55, cy + 0.42)


def fixtures(fl):
    out = []

    def add(kind, r, label=None):
        out.append("Fixture(kind: .%s, rect: %s%s)" % (kind, rc(r), ", label: %s" % quote(label) if label else ""))

    for fx in fl["fixtures"]:
        kind = fx[0]
        if kind == "toilet":
            tank, bowl = toilet_parts(fx[1], fx[2], fx[3])
            add("roundedBox", tank)
            add("ellipse", bowl)
            continue
        r = fx[1:5]
        x0, y0, x1, y1 = r
        if kind == "counter":
            add("cabinet", r)
        elif kind == "island":
            add("island", r, None if "Island" in APP_HIDDEN_FIXTURE_LABELS else "Island")
        elif kind == "appliance":
            add("appliance", r, None if fx[5] in APP_HIDDEN_FIXTURE_LABELS else fx[5])
        elif kind == "sink":
            add("roundedBox", r)
        elif kind == "shower":
            add("shower", r)
        elif kind == "glass":
            add("glass", r)
        elif kind == "vanity":
            add("cabinet", r)
            add("ellipse", basin((x0 + x1) / 2, (y0 + y1) / 2))
        elif kind == "vanity2":
            add("cabinet", r)
            add("ellipse", basin(x0 + (x1 - x0) * 0.27, (y0 + y1) / 2))
            add("ellipse", basin(x0 + (x1 - x0) * 0.73, (y0 + y1) / 2))
        elif kind == "vanity2v":
            add("cabinet", r)
            add("ellipse", basin((x0 + x1) / 2, y0 + (y1 - y0) * 0.25))
            add("ellipse", basin((x0 + x1) / 2, y0 + (y1 - y0) * 0.75))
        else:
            raise ValueError(kind)
    return out


def array(name, type_name, items, indent="    "):
    if not items:
        return "%sprivate static let %s: [%s] = []\n" % (indent, name, type_name)
    body = "".join("%s    %s,\n" % (indent, item) for item in items)
    return "%sprivate static let %s: [%s] = [\n%s%s]\n" % (indent, name, type_name, body, indent)


def write(floors, W, D, SIDE, END, WALL, LAP):
    axis = {"v": ".vertical", "h": ".horizontal"}
    hinge = {"a": ".from", "b": ".to", "double": ".pair"}
    pocket = {"a": ".from", "b": ".to", "pair": ".pair"}
    kinds = {"room": ".room", "minor": ".minor", "closet": ".closet"}
    out = [
        "// Generated by design/floorplan/build_floorplan.py. Do not edit by hand:\n"
        "// change the plan data there and run `python3 design/floorplan/build_floorplan.py`.\n"
        "import CoreGraphics\n\n"
        "private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }\n"
        "private func r(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {\n"
        "    CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)\n"
        "}\n\n"
        "/// To-scale geometry for every floor, in feet. See HouseLayout.swift for the types.\n"
        "enum HouseLayoutData {\n"
        "    static let width: CGFloat = %s       // interior, stair-side wall to far wall\n"
        "    static let depth: CGFloat = %s       // interior, rear wall to street facade\n"
        "    static let sideWall: CGFloat = %s     // party wall thickness\n"
        "    static let endWall: CGFloat = %s      // front and rear wall thickness\n"
        "    static let partition: CGFloat = %s    // interior wall thickness\n\n"
        "    static let floors: [Floor] = [%s]\n"
        % (n(W), n(D), n(SIDE), n(END), n(WALL), ", ".join(fl["id"] for fl in floors))
    ]
    for fl in floors:
        fid = fl["id"]
        gaps = ([(d[0], d[1], d[2], d[3]) for d in fl["doors"]] + [(s[0], s[1], s[2], s[3]) for s in fl["sliders"]]
                + list(fl["cased"]) + list(fl.get("openings", [])))

        rooms = []
        for name, kind, pts, lab, rot in fl["rooms"]:
            rid = room_id(fid, name)
            if rid in APP_LABELS:
                anchor = APP_LABELS[rid]
            elif lab:
                anchor = lab
            else:
                anchor = (sum(q[0] for q in pts) / len(pts), sum(q[1] for q in pts) / len(pts))
            parts = ["id: %s" % quote(rid), "name: %s" % quote(name.replace("\n", " "))]
            if rid in ALIASES:
                parts.append("aliases: [%s]" % ", ".join(quote(a) for a in ALIASES[rid]))
            parts.append("kind: %s" % kinds[kind])
            parts.append("points: [%s]" % ", ".join(pt(*q) for q in pts))
            parts.append("label: %s" % pt(*anchor))
            marker = APP_MARKERS.get(rid, (anchor[0] + MARKER_OFFSET, anchor[1]) if lab else anchor)
            parts.append("marker: %s" % pt(*marker))
            if rid in APP_LABEL_TEXT:
                parts.append("labelText: %s" % quote(APP_LABEL_TEXT[rid]).replace("\n", "\\n"))
            if rid in APP_LABEL_SIZE:
                parts.append("labelSize: %s" % n(APP_LABEL_SIZE[rid]))
            if rid in APP_LABEL_VERTICAL:
                parts.append("labelIsVertical: true")
            if not lab or rid in APP_HIDDEN_ROOM_LABELS or (kind == "closet" and not APP_SHOWS_CLOSET_LABELS):
                parts.append("showsLabel: false")
            if rid in APP_UNLISTED_ROOMS:
                parts.append("isListed: false")
            rooms.append("Room(%s)" % ", ".join(parts))

        # Masonry: the shell (cut at windows and outside doors), partitions (cut at doors), chimneys and chases.
        masonry = [(-SIDE, -END, 0, D + END), (W, -END, W + SIDE, D + END)]
        for rear in (True, False):
            y0, y1 = (-END, 0) if rear else (D, D + END)
            cuts = [(a, b) for side, a, b in fl["windows"] if (side == "rear") == rear]
            cuts += [(a, b) for ax, at, a, b in gaps if ax == "h" and abs(at - (0 if rear else D)) < 0.01]
            masonry += [(s, y0, e, y1) for s, e in subtract(-LAP, W + LAP, cuts)]
        for wall in fl["walls"]:
            masonry += wall_rects(wall, gaps, WALL)
        for s in list(fl["solids"]) + list(fl["chases"]):
            masonry.append((s[0] - LAP, s[1] - LAP, s[2] + LAP, s[3] + LAP))

        windows = [(a, -END, b, 0) if side == "rear" else (a, D, b, D + END) for side, a, b in fl["windows"]]
        def special(d):
            for entry in APP_DOORS:
                f, ax, at, start = entry["match"]
                if f == fid and ax == d[0] and abs(at - d[1]) < 0.01 and abs(start - d[2]) < 0.01:
                    return entry
            return None

        doors = []
        for d in fl["doors"]:
            parts = ["axis: %s" % axis[d[0]], "at: %s" % n(d[1]), "from: %s" % n(d[2]), "to: %s" % n(d[3]),
                     "hinge: %s" % hinge[d[4]], "swing: %s" % n(d[5])]
            entry = special(d)
            if entry:
                parts.append("id: %s" % quote(entry["id"]))
                if entry.get("closed"):
                    parts.append("closedByDefault: true")
                if entry.get("badge"):
                    parts.append("badge: %s" % pt(*entry["badge"]))
            doors.append("Door(%s)" % ", ".join(parts))
        assert sum(special(d) is not None for d in fl["doors"]) == sum(e["match"][0] == fid for e in APP_DOORS), \
            "a door in APP_DOORS no longer matches the plan data"
        def special_slider(d):
            for entry in APP_SLIDING_DOORS:
                f, ax, at, start = entry["match"]
                if f == fid and ax == d[0] and abs(at - d[1]) < 0.01 and abs(start - d[2]) < 0.01:
                    return entry
            return None

        sliders = []
        for d in fl["sliders"]:
            parts = ["axis: %s" % axis[d[0]], "at: %s" % n(d[1]), "from: %s" % n(d[2]), "to: %s" % n(d[3]),
                     "pocket: %s" % pocket[d[4]]]
            entry = special_slider(d)
            if entry:
                parts.append("id: %s" % quote(entry["id"]))
                if entry.get("closed"):
                    parts.append("closedByDefault: true")
            sliders.append("SlidingDoor(%s)" % ", ".join(parts))
        assert sum(special_slider(d) is not None for d in fl["sliders"]) == sum(e["match"][0] == fid for e in APP_SLIDING_DOORS), \
            "a door in APP_SLIDING_DOORS no longer matches the plan data"
        cased = ["CasedOpening(axis: %s, at: %s, from: %s, to: %s)" % (axis[c[0]], n(c[1]), n(c[2]), n(c[3]))
                 for c in fl["cased"]]
        stairs = []
        for x0, y0, x1, y1, opt in fl["stairs"]:
            parts = ["rect: %s" % rc((x0, y0, x1, y1))]
            if APP_SHOWS_STAIR_LABELS and opt.get("labels"):
                parts.append("labels: [%s]" % ", ".join(quote(s) for s in opt["labels"]))
            if opt.get("winder"):
                parts.append("hasWinders: true")
            if opt.get("cut"):
                parts.append("isCut: true")
            if opt.get("rail"):
                parts.append("railTo: %s" % n(opt["rail"]))
            stairs.append("Stair(%s)" % ", ".join(parts))
        sensors = ["PresenceSensor(id: %s, name: %s, at: %s, facing: %s)" % (quote(tag), quote(name), pt(x, y), n(deg))
                   for name, tag, x, y, deg in fl.get("sensors", [])]

        out.append("\n    // MARK: - %s\n\n" % fl["name"])
        out.append(array(fid + "Rooms", "Room", rooms))
        out.append(array(fid + "Masonry", "CGRect", [rc(m) for m in masonry]))
        out.append(array(fid + "Fireboxes", "CGRect", [rc(b) for b in fl["fireboxes"]]))
        out.append(array(fid + "Windows", "CGRect", [rc(w) for w in windows]))
        out.append(array(fid + "Doors", "Door", doors))
        out.append(array(fid + "SlidingDoors", "SlidingDoor", sliders))
        out.append(array(fid + "CasedOpenings", "CasedOpening", cased))
        out.append(array(fid + "Fixtures", "Fixture", fixtures(fl)))
        out.append(array(fid + "Stairs", "Stair", stairs))
        out.append(array(fid + "Sensors", "PresenceSensor", sensors))
        out.append(
            "    private static let %s = Floor(\n"
            "        id: %s, name: %s, rooms: %sRooms, masonry: %sMasonry, fireboxes: %sFireboxes,\n"
            "        windows: %sWindows, doors: %sDoors, slidingDoors: %sSlidingDoors, casedOpenings: %sCasedOpenings,\n"
            "        fixtures: %sFixtures, stairs: %sStairs, sensors: %sSensors)\n"
            % (fid, quote(fid), quote(fl["name"]), fid, fid, fid, fid, fid, fid, fid, fid, fid, fid))
    out.append("}\n")
    APP_FILE.write_text("".join(out), encoding="utf-8")
    write_presence_layout(floors)
    return APP_FILE


def write_presence_layout(floors):
    """Write layout.json for the presence integration: floors in order, each with its rooms."""
    import json
    layout = {"generated_by": "design/floorplan/build_floorplan.py; do not edit by hand", "floors": []}
    for fl in floors:
        rooms = []
        for name, _kind, _pts, _lab, _rot in fl["rooms"]:
            rid = room_id(fl["id"], name)
            rooms.append({"id": rid, "name": name.replace("\n", " "), "aliases": ALIASES.get(rid, [])})
        layout["floors"].append({"id": fl["id"], "name": fl["name"], "aliases": FLOOR_ALIASES.get(fl["id"], []),
                                 "rooms": rooms})
    PRESENCE_FILE.parent.mkdir(parents=True, exist_ok=True)
    PRESENCE_FILE.write_text(json.dumps(layout, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return PRESENCE_FILE
