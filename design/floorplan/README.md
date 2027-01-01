# Floor plan

`build_floorplan.py` holds the plan of an invented three-floor house, in feet: rooms, walls, doors, windows, fixtures and presence sensors. Edit it and run:

```bash
python3 design/floorplan/build_floorplan.py
```

It draws `FloorPlan.svg` and, through `export_app_layout.py`, writes `app/SherwaniManor/Model/HouseLayoutData.swift` and Home Assistant's `sherwani_presence/layout.json`. Never edit those two by hand.

`x` runs from the stair-side wall (0) to the far wall (24), `y` from the rear wall (0) to the street (36). `export_app_layout.py` holds what only the app needs: room ids, other names for each room, and where labels and people sit.
