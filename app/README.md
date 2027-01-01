# Sherwani Manor for iPhone and iPad

Swift and SwiftUI, iOS 26 and later, with Apple's Liquid Glass look. It talks only to Home Assistant, except that Music searches Spotify directly.

## Build it

1. Install Xcode and XcodeGen (`brew install xcodegen`).
2. `cd app && xcodegen generate && open SherwaniManor.xcodeproj`. The Xcode project is generated from `project.yml`: edit that, never the project.
3. For a real phone, set your Apple Developer team in `DEVELOPMENT_TEAM` and change `com.example` everywhere in `project.yml` and the code to an identifier of your own.

Your own team, entity ids and floor plan can stay out of git: see `private.example.yml`.

## What's here

| Folder | What it holds |
| --- | --- |
| `SherwaniManor/App` | The entry point, the tabs (Home, Security, Music, Climate) and links into the app |
| `SherwaniManor/Model` | The floor plan (`HouseLayoutData.swift`, generated), the entity ids and people (`HouseConfig.swift`), and the rules for each part of the house |
| `SherwaniManor/Services` | The Home Assistant WebSocket client, `HomeStore` (the app's state, demo mode included), the Keychain, Spotify and notifications |
| `SherwaniManor/Views` | The screens |
| `SherwaniManor/Resources` | The 3D house and its furnished floors, generated in `design/house3d/` |
| `SherwaniManorWidgets` | The Home Screen widgets |
| `SherwaniManorTests` | Unit tests |

## Demo mode

Demo Data in Settings, or the `-demo` launch argument, shows an invented house with simulated people and devices. Nothing done there reaches Home Assistant. More arguments start it in a given state: `-demoAlarm armed_away` (or `triggered`), `-demoWindowOpen`, `-demoLeak`, `-demoWeather rainy`, `-demoMatic stuck`, `-demoClimate trouble`, `-simulateDoorbell`.

## Connect it to Home Assistant

1. In Home Assistant, open your profile, then Security, and create a long-lived access token. Give each person their own Home Assistant user.
2. In the app, open Settings and enter Home Assistant's address and the token. Both are kept in the Keychain.
3. Put your entity ids in `SherwaniManor/Model/HouseConfig.swift`.

The app shows the house only while it is connected. It never shows old or made-up data as if it were live. The one exception is the shopping list, which the phone keeps a copy of so that it opens in a store with no signal.

## What each part expects

| Part | Home Assistant side |
| --- | --- |
| Who's home | The `sherwani_presence` integration in `homeassistant/`. Without it, Bermuda's trackers give home or away only |
| Front door | A Yale lock through the August integration, and over Bluetooth through Yale Access Bluetooth. The app reads whichever heard a change last (`Model/Readings.swift`) |
| Alarm | An `alarm_control_panel` that arms without a code and needs one to disarm, with its zones as `binary_sensor`s named `zone<number>_…`. |
| Cameras | Cameras that stream over WebRTC |
| Shades | Matter covers, with their battery entities |
| Music | Sonos speakers, and Home Assistant's Spotify integration |
| Climate | `climate` entities. Off, Heat or Cool is one setting for the whole house |
| Pets | Whisker's Litter-Robot and Feeder-Robot |
| Electricity | The Opower integration and `sherwani_energy` |
| Shopping list | `todo.shopping`, a Home Assistant to-do list |
| Notifications | The `sherwani_push` integration and an Apple push key |
| Voice | Assist, with the `sherwani_voice` integration. Speech becomes words on the phone |

Search on Spotify needs the client ID of an app you make at developer.spotify.com, with the redirect URI `sherwanimanor://spotify-callback`. Set it as `SPOTIFY_CLIENT_ID` in `project.yml`. Sign-in uses PKCE, so there is no client secret.

## Widgets and notifications

Widgets show the door, the alarm, who's home, shades and the camera's last picture. Lock and Arm run from a widget. Unlock, Turn Off and Cancel open the app, which asks for Face ID first where it should. Links that lead to Face ID carry a private key kept on the phone, so a link from anywhere else can't ask for it.

Notifications come from Home Assistant straight to Apple. Each phone chooses the kinds it wants.

## Tests

```bash
xcodebuild -project SherwaniManor.xcodeproj -scheme SherwaniManor -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test
```

Some tests check the example house itself (its rooms, zones and 3D furniture) and need changing with it.
