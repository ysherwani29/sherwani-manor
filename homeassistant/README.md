# The Home Assistant side

| Integration | What it does | Settings |
| --- | --- | --- |
| `hearthside_presence` | Works out who is home and in which room | `hearthside_presence.yaml` |
| `hearthside_push` | Sends notifications to the app, straight to Apple | `hearthside_push.yaml` |
| `hearthside_voice` | Gives Assist the house's own sentences | `hearthside_voice.yaml` |
| `hearthside_energy` | Works out what electricity costs, where the utility gives only usage | `hearthside_energy.yaml` |

`hearthside_alerts.yaml` holds the alerts as Home Assistant automations. Every name and entity id in these files is an invented example.

## Install

1. Copy each settings file you will use to `private/` (git ignores it) and put your own entities and people in it.
2. Install the Terminal & SSH add-on, make a key for deploying at `~/.ssh/homeassistant_deploy`, and add its public half to the add-on's authorized keys.
3. Run `./deploy.sh --settings --restart`. It copies the integrations, the sentences and the settings to `/config`, adds their lines to `configuration.yaml` and checks the configuration. `HA_HOST` names another host than `homeassistant.local`.

Later, `./deploy.sh --settings` copies changed settings. Then run the integration's `reload` action (`hearthside_presence.reload` and so on), or `automation.reload` for the alerts. Code changes need `--restart`.

## Who's home and where

It reads [Bermuda](https://github.com/agittins/bermuda) (one Bluetooth proxy per floor), one presence sensor per room and the front door's Yale lock, and writes:

| Entity | State | Attributes |
| --- | --- | --- |
| `binary_sensor.<key>_home` | on while they are home | `since`, `by_door` |
| `sensor.<key>_place` | a room id, `home` when no room is known, or `away` | `floor_id`, `room_since`, `source` |
| `sensor.others_home` | how many people are home that it can't name | `rooms`, `guests`, `guest_since` |

The rules are written out at the top of `custom_components/hearthside_presence/engine.py`. The rooms come from `layout.json`, which `design/floorplan/build_floorplan.py` generates.

It also fires `hearthside_presence_front_door_unlocked` when someone opens the door from outside, with who and how. Yale's integration doesn't say whether it was a fingerprint or a code, so `door.py` reads that from the integration's memory, which a Home Assistant update may move.

## Notifications

Apple's push key is a `.p8` file made in your developer account. Put it in `/config` by hand: it is a secret, git ignores it and `deploy.sh` doesn't copy it. Name it, its key ID and your team in `hearthside_push.yaml`.

```yaml
action: hearthside_push.send
data:
  title: Front door
  message: Someone is at the door
  kind: doorbell          # the app picks the buttons from it; a person can turn a kind off
  link: camera            # where a tap opens the app: camera, door, shades or home
  urgency: time-sensitive # passive, active (the default) or time-sensitive
  expires: 120            # seconds Apple keeps trying a phone that is off
```

`to` names people by key; left out, everyone. The app registers each phone by itself.

The alerts cover the doorbell, unlocks, the alarm, leaks, cold and a reminder to arm at night. None of them arms the alarm or turns it off, and a test checks that. The doorbell alert listens to the Nest integration's event and to a helper, `input_boolean.doorbell_rang`, which a Google Home automation can turn on when Google doesn't send the event. Make that helper in Home Assistant if you use it.

## Voice

The sentences are in `custom_sentences/en/hearthside_voice.yaml`: "is the front door locked", "close the office blinds", "who's home", "arm the alarm", "good night", "play some jazz in the kitchen" and more. Three rules hold, and the tests check them:

1. Voice never unlocks the front door. It answers "Use the app to unlock the front door".
2. Voice never turns the alarm off, and won't run a routine that touches the lock or the alarm.
3. The lock and the alarm panel are never exposed to Assist. `binary_sensor.hearthside_voice_exposed` turns on if they are, or if anything else from the same integration that acts is.

Each reply carries a mark for the app in `response.speech.plain.extra_data`, described in `custom_components/hearthside_voice/__init__.py`.

**Claude for everything else.** Home Assistant's Anthropic integration can answer what the sentences don't match. Make an assistant with it as the conversation agent, and turn on "Prefer handling commands locally" so that the rules above come first. If you let it control the house, choose the "Device control" tool set, which reaches only what is exposed to Assist, and first make sure that nothing exposed can open the door or turn the alarm off: a panel's own switches and scenes may.

## Electricity costs

For a utility that reports usage through Opower but no cost. Put the rates from your bill in `hearthside_energy.yaml`, and choose `hearthside_energy:<key>_cost` as the cost in the Energy dashboard's settings. It is an estimate.

## Tests

```bash
uv run --no-project --python 3.13 --with pytest-homeassistant-custom-component --with pyyaml --with yalexs --with hassil==3.5.0 --with home-assistant-intents==2026.1.28 pytest tests
```

On Python 3.13 this installs an older Home Assistant, in which the two tests of Claude's music tool (`-k claude`) fail because it has no `llm` integration. They pass on Python 3.14 with `--with hassil==3.12.1 --with home-assistant-intents==2026.10.6 --with gazetteer-matcher==1.1.0 --with 'habluetooth<10'`, where about two dozen of the presence, energy and alert tests don't run cleanly yet.

Some tests compare the settings here with the app's `HouseConfig.swift`, so change the two together.
