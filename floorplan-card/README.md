# Home Floorplan Card

A custom Home Assistant dashboard card that draws a three-floor house,
shows who is in which room, lights up occupied
rooms from the Aqara FP2 sensors, and places live device markers on the plan.

- **Plan view:** one floor at a time, with tabs for floors 1, 2 and 3.
- **3D view:** all three floors stacked. Tap a floor to open it.
- **People:** colored avatars move between rooms. FP2 presence with no identified person shows a grey "?".
- **Devices:** locks, doorbell, cameras, shades, lights and the vacuum, colored by state. Tap to toggle (lights) or open the Home Assistant details dialog (everything else).
- **Clean rooms:** pick rooms on the plan and send the Roborock to clean just those.
- **Sidebar:** people, security (locks, doorbell, cameras), what's on right now, and a recent activity feed.

It has no dependencies or build step. It is one JavaScript file.

## Try the demo

The demo uses a fake Home Assistant with simulated people and devices.

```bash
cd floorplan-card
python3 -m http.server 8765
# open http://localhost:8765/demo/index.html
```

URL options: `?view=3d`, `?floor=2`, `?theme=dark`.

To get a single self-contained file you can open by double-clicking:
`node scripts/build-preview.mjs`, which writes `dist/preview.html`.

## Install in Home Assistant

1. Copy `home-floorplan-card.js` to `/config/www/floorplan/home-floorplan-card.js`
   (the File editor or Studio Code Server add-ons are the easiest way).
2. **Settings > Dashboards > ⋮ (top right) > Resources > Add resource**
   - URL: `/local/floorplan/home-floorplan-card.js?v=1` (bump `v` after each update to bust the cache)
   - Type: **JavaScript module**
3. Edit a dashboard, add a **Manual** card, and paste `examples/townhouse.yaml`.
   For a full-screen experience, put it in a view with the **Panel** view type.
4. Replace the placeholder entity IDs with yours.

## Room ids

Use these in `presence`, `vacuum.segments` and `room_aliases`. A person's area sensor can report either the id or the name (case and spacing are ignored).

| Floor | Room ids |
| --- | --- |
| 1 | `kitchen`, `powder_room`, `hall`, `dining_room`, `living_room`, `foyer` |
| 2 | `bathroom_2`, `bedroom_2`, `hall_2`, `primary_bathroom`, `primary_closet`, `primary_bedroom` |
| 3 | `bathroom_3`, `office`, `hall_3`, `laundry_room`, `stairwell`, `play_room`, `studio` |

Coordinates are in feet. `x` runs from the stair-side wall (0) to the opposite wall (24).
`y` runs from the rear wall (0) to the street facade (36). Negative `y` is the rear deck,
and `y` above 36 is the front stoop.

The built-in plan is an invented house. Pass your own as `layout`, in the shape of `TOWNHOUSE_LAYOUT` at the top of the source.

## Wiring up your devices

| Device | Integration | What the card uses |
| --- | --- | --- |
| Aqara FP2 | HomeKit Device (local) or Aqara | One `binary_sensor` per FP2 zone. Create a zone per room in the Aqara app, then map each zone to a room under `presence`. |
| Who is where | [Bermuda BLE Trilateration](https://github.com/agittins/bermuda) (HACS) with an ESP32 proxy per floor, or ESPresense | The `<phone> Area` sensor goes in each person's `area`. The FP2 can tell a room is occupied but not by whom. Bermuda adds the identity. |
| Yale Assure 2 | Yale / August | `lock.*` entity. Red when unlocked, green when locked. |
| Nest doorbell | Google Nest (Device Access) | `event.*_doorbell` entity for rings, plus `camera.*` so a tap opens the live view. |
| Nest cameras | Google Nest | `camera.*`. Add `motion: binary_sensor...` (or an event entity) to pulse on motion. |
| Roborock | Roborock | `vacuum.*`. For room cleaning, run the `roborock.get_maps` action in **Developer tools > Actions** to list the segment id for each room. |
| SmartWings shades | Matter (via a Thread border router) or Zigbee (ZHA or Zigbee2MQTT) | `cover.*`. Shows open/closed and position. |

## Configuration reference

| Option | Default | Notes |
| --- | --- | --- |
| `title` | `Home` | |
| `default_view` | `plan` | `plan` or `3d` |
| `default_floor` | `1` | |
| `orientation` | `auto` | `auto` uses landscape when the card is at least 640px wide, otherwise portrait |
| `show_sidebar` | `true` | |
| `presence` | `{}` | `room_id: entity` or `room_id: [entities]` |
| `people` | `[]` | `{ name, entity, area, color }` |
| `room_aliases` | `{}` | `room_id: [names]`, extra names an area sensor might report |
| `vacuum` | | `{ entity, segments: { room_id: segment_id }, repeat }` |
| `devices` | `[]` | `{ entity, name, type, floor, x, y, tap_action, camera, motion, ring_seconds }` |
| `layout` | townhouse | Override the whole floor plan (same shape as `TOWNHOUSE_LAYOUT` in the source) |
| `feed_size` | `8` | Number of activity entries to keep |

## Roadmap

1. **Now:** 2D plan plus a stacked 3D view, presence, people, devices, and room cleaning.
2. **Next:** Bermuda per-person tracking on every floor, live camera thumbnails in the sidebar, a "house check" button (everything locked, shades closed, nobody upstairs), and per-room scenes on long-press.
3. **Later:** a true 3D model (Three.js/glTF) with sun-angle shading, movement trails and room heatmaps from FP2 history, and presence-aware vacuum scheduling.
