# App icon

A brownstone as a flat orange shape on the app's dark background: cornice, three floors of windows, the front door and the stoop. It is kept this simple so it still reads at the smallest sizes iOS shows it.

`build_icon.py` draws it into the app at `app/SherwaniManor/Assets.xcassets/AppIcon.appiconset/AppIcon.png`. Change the colors and the layout at the top of the script.

```bash
python3 design/app-icon/build_icon.py
```

To try a change without touching the app, give it somewhere else to write: `python3 design/app-icon/build_icon.py preview.png`.

The script needs the Pillow package. The app uses one 1024 × 1024 image; iOS rounds the corners and makes the smaller sizes. The App Store rejects icons with transparency, so the script saves the PNG without an alpha channel.
