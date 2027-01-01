# Sherwani Manor

A native iPhone and iPad app for a house run by [Home Assistant](https://www.home-assistant.io), with the Home Assistant integrations it works with. It shows the house in 3D with who is in which room, and covers the front door, the alarm, cameras, shades, music, climate, pets, electricity, a shared shopping list, voice and widgets.

<img src="images/home.png" width="260" alt="Home, with the house in 3D"> <img src="images/floor.png" width="260" alt="A furnished floor">

**Everything in this repository is an invented example.** The house, its floor plan, the people, the devices and their entity ids are made up. Replace them with your own.

| Folder | What it is |
| --- | --- |
| [`app/`](app/) | The iOS app and its widgets (Swift and SwiftUI, iOS 26 and later) |
| [`homeassistant/`](homeassistant/) | Four custom integrations (presence, push notifications, voice, electricity costs) and the alert automations |
| [`floorplan-card/`](floorplan-card/) | A Home Assistant dashboard card with a live three-floor plan. It works on its own |
| [`design/`](design/) | The scripts that draw the floor plan, the 3D house and the app icon |

## Try it

The app has a demo mode that needs no Home Assistant. With Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
cd app && xcodegen generate && open SherwaniManor.xcodeproj
```

Run it in a simulator, then turn on Demo Data in Settings, or launch with the `-demo` argument.

## Make it your house

1. **Floor plan.** Edit the rooms, walls and doors in `design/floorplan/build_floorplan.py` (in feet) and run it. It rewrites the app's plan and the room list Home Assistant uses. Keep the room ids, or change them everywhere they are used.
2. **3D house.** `design/house3d/build_house3d.py` draws the outside and `node design/house3d/build_interiors.mjs` the furnished floors. Both follow the plan; the facade and the furniture are in the scripts.
3. **Devices and people.** List your entity ids in `HouseConfig.swift`.
4. **Home Assistant.** Follow [`homeassistant/README.md`](homeassistant/README.md).

## Keep your house private

Your own version of these files says where you live, how your home is laid out, what guards it and who is in it. Don't publish it.

- The app can take its settings from files git ignores: see [`app/private.example.yml`](app/private.example.yml).
- `homeassistant/deploy.sh` uses a settings file from `homeassistant/private/` before the example beside it. Git ignores that folder.
- The floor plan scripts write into tracked files, so keep a real plan in a private copy of this repository.
- Tokens stay out of files altogether: the app keeps them in the Keychain.

## Safety rules the code keeps

- Unlocking the front door always asks for Face ID or Touch ID. No widget, notification or voice command unlocks it.
- Turning the alarm off asks for Face ID, Touch ID or the alarm's code.
- The lock and the alarm panel are never exposed to Home Assistant's voice assistant, and a sensor warns when they are.

This is a hobby project, not a security product. Don't rely on it in place of a monitored alarm, smoke detectors or a working key.

## License

[MIT](LICENSE). Not affiliated with Home Assistant, Apple or the makers of the devices it names.
