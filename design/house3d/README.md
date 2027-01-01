# 3D house

Both scripts read the plan in `design/floorplan/` and write into `app/SherwaniManor/Resources`. They need Python 3 and Node, with no packages.

- `python3 design/house3d/build_house3d.py` draws the outside. It also writes `House3D.html`, a viewer for a browser.
- `node design/house3d/build_interiors.mjs` builds the three furnished floors. The furniture is listed room by room near the end.
